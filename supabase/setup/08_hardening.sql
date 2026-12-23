-- STEP 8 OF 10: run the files in supabase/setup/ in number order, 01 to 10,
-- then 99_check_rules.sql. Works on an empty project and on an existing one;
-- safe to run again. Roles locked, function permissions.
--
-- See docs/security-review.md (findings 3, 4 and 8).

-- ---------------------------------------------------------------------
-- 1. Roles cannot be changed through the API (finding 3)
--    Through the site or the API, a profile's id, username, role and
--    created_at never change; only name and mix_enabled can (tutor only, as
--    before). The project owner can still change a role in the SQL Editor.
--    Also, nobody can turn settings.tutor_created back off through the API,
--    which would reopen the "first tutor" sign-up.
-- ---------------------------------------------------------------------
create or replace function public.protect_profile_columns()
returns trigger language plpgsql set search_path = public as $$
begin
  if current_user in ('authenticated', 'anon')
     and (new.id is distinct from old.id
          or new.role is distinct from old.role
          or new.username is distinct from old.username
          or new.created_at is distinct from old.created_at
          -- tutor_id (09_multi_tutor.sql): compared as JSON so this works before 09 adds it
          or to_jsonb(new) -> 'tutor_id' is distinct from to_jsonb(old) -> 'tutor_id') then
    raise exception 'Only name and mix_enabled can be changed here. A role or a student''s tutor is changed by the project owner in the SQL Editor.';
  end if;
  return new;
end $$;
drop trigger if exists protect_profile_columns on public.profiles;
create trigger protect_profile_columns
  before update on public.profiles
  for each row execute function public.protect_profile_columns();

create or replace function public.protect_settings_columns()
returns trigger language plpgsql set search_path = public as $$
begin
  if current_user in ('authenticated', 'anon')
     and (new.id is distinct from old.id
          or to_jsonb(new) -> 'tutor_created' is distinct from to_jsonb(old) -> 'tutor_created') then
    raise exception 'tutor_created can only be changed by the project owner in the SQL Editor.';
  end if;
  return new;
end $$;
drop trigger if exists protect_settings_columns on public.settings;
create trigger protect_settings_columns
  before update on public.settings
  for each row execute function public.protect_settings_columns();

-- ---------------------------------------------------------------------
-- 2. Only signed-in users may call the functions meant for them (finding 4)
--    Postgres lets anyone execute a new function by default. They all check
--    the caller already; this removes the default for defense in depth.
--    tutor_exists() stays open to visitors: the first-launch screen needs it.
-- ---------------------------------------------------------------------
revoke execute on function public.is_tutor()                         from public, anon;
revoke execute on function public.set_student_password(uuid, text)   from public, anon;
revoke execute on function public.delete_student(uuid)               from public, anon;
grant  execute on function public.is_tutor()                         to authenticated;
grant  execute on function public.set_student_password(uuid, text)   to authenticated;
grant  execute on function public.delete_student(uuid)               to authenticated;

-- Helpers some projects have (the live one does): its access rules for
-- questions and quizzes call my_question_ids() and my_quiz_ids(). They only
-- ever return the caller's own ids, but visitors need not call them. Signed-in
-- users must keep EXECUTE: the rules run as them.
do $$
declare
  f text;
begin
  foreach f in array array['public.my_question_ids()', 'public.my_quiz_ids()'] loop
    if to_regprocedure(f) is not null then
      execute format('revoke execute on function %s from public, anon', f);
      execute format('grant execute on function %s to authenticated', f);
    end if;
  end loop;
end $$;

-- Trigger functions: nobody calls them directly.
revoke execute on function public.handle_new_user()          from public, anon, authenticated;
revoke execute on function public.protect_profile_columns()  from public, anon, authenticated;
revoke execute on function public.protect_settings_columns() from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'supabase_auth_admin') then
    grant execute on function public.handle_new_user() to supabase_auth_admin;   -- runs the sign-up trigger
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 3. Access rules apply to signed-in users only (finding 8)
--    Visitors have no table permissions anyway; this makes the rules say so.
-- ---------------------------------------------------------------------
do $$
declare
  p record;
begin
  for p in
    select schemaname, tablename, policyname
      from pg_policies
     where schemaname = 'public'
       and policyname in ('profiles_read', 'profiles_write', 'quizzes_read', 'quizzes_write',
                          'questions_read', 'questions_write', 'access_read', 'access_write',
                          'attempts_read', 'attempts_delete', 'settings_read', 'settings_write',
                          'question_keys_tutor')
       and roles <> array['authenticated']::name[]
  loop
    execute format('alter policy %I on %I.%I to authenticated', p.policyname, p.schemaname, p.tablename);
  end loop;
end $$;
