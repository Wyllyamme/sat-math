-- STEP 3 OF 10: run the files in supabase/setup/ in number order, 01 to 10,
-- then 99_check_rules.sql. Works on an empty project and on an existing one;
-- safe to run again. Closes public sign-up.
--
-- 09_multi_tutor.sql later replaces handle_new_user() (each tutor: own students only).
--
-- Closes public sign-up at the database level, even if "Allow new users to
-- sign up" is still on in Supabase. A new account is accepted only if:
--   * the create-student Edge Function made it: just before creating the
--     account, the function writes a one-time ticket (login address + random
--     secret) that only it can write, and passes the same secret in the new
--     account's user metadata. The ticket must match and be under 5 minutes
--     old, and is used up; or
--   * it is the very first tutor: asks for role 'tutor', no tutor exists AND
--     no tutor ever existed (settings.tutor_created). Once a tutor has been
--     created this door stays closed, even if that tutor is later removed.
--     To appoint a new tutor then, the project owner sets profiles.role in
--     the SQL Editor.
-- Anything else (a visitor calling signUp with the public key) is refused.
-- Existing accounts are not touched.
--
-- Why a ticket and not app_metadata: Supabase's admin API writes app_metadata
-- in a second step, after this trigger has already run.

-- 1. One-time tickets: nobody but the service role can read or write them.
create table if not exists public.signup_tickets (
  email      text primary key,
  secret     uuid not null,
  created_by uuid not null,
  created_at timestamptz not null default now()
);
alter table public.signup_tickets enable row level security;   -- no policies: closed to the API
revoke all on public.signup_tickets from anon, authenticated;
grant usage on schema public to service_role;
grant select, insert, update, delete on public.signup_tickets to service_role;

-- 2. "A tutor has been created": closes the first-tutor door for good.
alter table public.settings add column if not exists tutor_created boolean not null default false;
update public.settings
   set tutor_created = true
 where not tutor_created and exists (select 1 from public.profiles where role = 'tutor');

-- 3. The sign-up rule.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  ticket_ok   boolean := false;
  wants_tutor boolean := coalesce(new.raw_user_meta_data->>'role', '') = 'tutor';
  first_tutor boolean := false;
begin
  delete from public.signup_tickets t
   where t.email = lower(new.email)
     and t.secret::text = coalesce(new.raw_user_meta_data->>'signup_ticket', '')
     and t.created_at > now() - interval '5 minutes'
  returning true into ticket_ok;
  ticket_ok := coalesce(ticket_ok, false);

  if not ticket_ok and wants_tutor then
    -- one first-tutor sign-up at a time, so two cannot both become tutor
    perform pg_advisory_xact_lock(hashtext('satm_first_tutor'));
    first_tutor := not exists (select 1 from public.profiles where role = 'tutor')
               and not coalesce((select s.tutor_created from public.settings s where s.id = 1), false);
  end if;

  if not ticket_ok and not first_tutor then
    raise exception 'Public sign-up is closed: ask your tutor for an account.';
  end if;

  insert into public.profiles (id, name, username, role)
  values (
    new.id,
    coalesce(nullif(new.raw_user_meta_data->>'name', ''), split_part(new.email, '@', 1)),
    lower(split_part(new.email, '@', 1)),
    case when first_tutor then 'tutor' else 'student' end
  );
  if first_tutor then
    update public.settings set tutor_created = true where id = 1;
  end if;
  return new;
end $$;

-- Old tickets are harmless (5-minute limit) but need not pile up.
delete from public.signup_tickets where created_at < now() - interval '1 day';
