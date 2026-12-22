-- FOR YOUR OWN TEST PROJECT FIRST. Run after schema.sql and dev_migration.sql.
-- Run it again whenever you re-run schema.sql, which would undo it.
--
-- Closes public sign-up at the database level, even if "Allow new users to
-- sign up" is still on in Supabase. A new account is accepted only if:
--   * it was made by the create-student Edge Function (app_metadata.created_by
--     is set; a public sign-up cannot set app_metadata), or
--   * it is the very first tutor (asks for role 'tutor' and no tutor exists).
-- Anything else (a visitor calling signUp with the public key) is refused.
-- Existing accounts are not touched.

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  made_by_tutor boolean := coalesce(new.raw_app_meta_data->>'created_by', '') <> '';
  wants_tutor   boolean := coalesce(new.raw_user_meta_data->>'role', '') = 'tutor';
  first_tutor   boolean := false;
begin
  if not made_by_tutor and wants_tutor then
    -- one first-tutor sign-up at a time, so two cannot both become tutor
    perform pg_advisory_xact_lock(hashtext('satm_first_tutor'));
    first_tutor := not exists (select 1 from public.profiles where role = 'tutor');
  end if;

  if not made_by_tutor and not first_tutor then
    raise exception 'Public sign-up is closed: ask your tutor for an account.';
  end if;

  insert into public.profiles (id, name, username, role)
  values (
    new.id,
    coalesce(nullif(new.raw_user_meta_data->>'name', ''), split_part(new.email, '@', 1)),
    lower(split_part(new.email, '@', 1)),
    case when first_tutor then 'tutor' else 'student' end
  );
  return new;
end $$;
