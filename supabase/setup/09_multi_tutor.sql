-- STEP 9 OF 12: run the files in supabase/setup/ in number order, 01 to 12,
-- then 99_check_rules.sql. Works on an empty project and on an existing one;
-- safe to run again. Several tutors, each with their own students.
--
-- What it does:
--   * every student belongs to one tutor: profiles.tutor_id. The
--     create-student function's one-time ticket already records which tutor
--     made the account; the sign-up trigger now copies it into tutor_id.
--     Students that exist without one go to the OLDEST tutor (on the live
--     project: Thomas, the only tutor when this file was written).
--   * a tutor sees and manages ONLY their own students: profiles, opened
--     quizzes (access), results (attempts), solutions of their attempts,
--     password resets, deleting accounts.
--   * shared by all tutors, as before: questions, answer keys, images,
--     quizzes, settings.
--   * nobody can change tutor_id through the site or the API (08's trigger);
--     moving a student to another tutor is one SQL line in the SQL Editor.
--   * making an account a tutor: supabase/extras/make_tutor.sql, in the SQL
--     Editor, by the project owner. Never possible through the site.
--
-- It replaces four functions defined earlier (03, 06, 07, 01): run it after
-- them, as always. 99_check_rules.sql notices if an older version is back.

begin;

-- ---------------------------------------------------------------------
-- 1. Who each student belongs to
-- ---------------------------------------------------------------------
alter table public.profiles
  add column if not exists tutor_id uuid references public.profiles(id) on delete set null;
create index if not exists profiles_tutor_idx on public.profiles(tutor_id);

-- Existing students without a tutor: the oldest tutor (only if one exists).
update public.profiles s
   set tutor_id = (select t.id from public.profiles t where t.role = 'tutor' order by t.created_at, t.id limit 1)
 where s.role = 'student' and s.tutor_id is null
   and exists (select 1 from public.profiles t where t.role = 'tutor');
-- Tutors belong to nobody.
update public.profiles set tutor_id = null where role = 'tutor' and tutor_id is not null;

-- ---------------------------------------------------------------------
-- 2. "Is this one of MY students?" (the caller must be a tutor)
-- ---------------------------------------------------------------------
create or replace function public.is_my_student(p_student uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.profiles s
     where s.id = p_student and s.role = 'student' and s.tutor_id = auth.uid()
  ) and public.is_tutor();
$$;
revoke execute on function public.is_my_student(uuid) from public, anon;
grant execute on function public.is_my_student(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 3. Access rules for student data: own rows, or the student's own tutor
--    (questions, question_keys, quizzes and settings stay shared by tutors)
-- ---------------------------------------------------------------------
drop policy if exists profiles_read on public.profiles;
create policy profiles_read on public.profiles for select to authenticated
  using (id = (select auth.uid()) or (tutor_id = (select auth.uid()) and (select public.is_tutor())));

drop policy if exists profiles_write on public.profiles;
create policy profiles_write on public.profiles for update to authenticated
  using ((select public.is_tutor()) and (id = (select auth.uid()) or tutor_id = (select auth.uid())))
  with check ((select public.is_tutor()) and (id = (select auth.uid()) or tutor_id = (select auth.uid())));

drop policy if exists access_read on public.access;
create policy access_read on public.access for select to authenticated
  using (student_id = (select auth.uid()) or public.is_my_student(student_id));

drop policy if exists access_write on public.access;
create policy access_write on public.access for all to authenticated
  using (public.is_my_student(student_id)) with check (public.is_my_student(student_id));

drop policy if exists attempts_read on public.attempts;
create policy attempts_read on public.attempts for select to authenticated
  using (student_id = (select auth.uid()) or public.is_my_student(student_id));

drop policy if exists attempts_delete on public.attempts;
create policy attempts_delete on public.attempts for delete to authenticated
  using (public.is_my_student(student_id));

-- ---------------------------------------------------------------------
-- 4. Functions that act on one student: only that student's tutor
-- ---------------------------------------------------------------------

-- Sign-up: a ticket from the create-student function makes a student of the
-- tutor who asked for it; otherwise only the very first tutor (as in 03).
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  ticket_tutor uuid;
  wants_tutor  boolean := coalesce(new.raw_user_meta_data->>'role', '') = 'tutor';
  first_tutor  boolean := false;
begin
  delete from public.signup_tickets t
   where t.email = lower(new.email)
     and t.secret::text = coalesce(new.raw_user_meta_data->>'signup_ticket', '')
     and t.created_at > now() - interval '5 minutes'
  returning t.created_by into ticket_tutor;
  -- the ticket counts only if it was written for a tutor
  if ticket_tutor is not null
     and not exists (select 1 from public.profiles p where p.id = ticket_tutor and p.role = 'tutor') then
    raise exception 'This account request was not made by a tutor.';
  end if;

  if ticket_tutor is null and wants_tutor then
    -- one first-tutor sign-up at a time, so two cannot both become tutor
    perform pg_advisory_xact_lock(hashtext('satm_first_tutor'));
    first_tutor := not exists (select 1 from public.profiles where role = 'tutor')
               and not coalesce((select s.tutor_created from public.settings s where s.id = 1), false);
  end if;

  if ticket_tutor is null and not first_tutor then
    raise exception 'Public sign-up is closed: ask your tutor for an account.';
  end if;

  insert into public.profiles (id, name, username, role, tutor_id)
  values (
    new.id,
    coalesce(nullif(new.raw_user_meta_data->>'name', ''), split_part(new.email, '@', 1)),
    lower(split_part(new.email, '@', 1)),
    case when first_tutor then 'tutor' else 'student' end,
    ticket_tutor
  );
  if first_tutor then
    update public.settings set tutor_created = true where id = 1;
  end if;
  return new;
end $$;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'supabase_auth_admin') then
    grant execute on function public.handle_new_user() to supabase_auth_admin;
  end if;
end $$;

-- Password reset (rules of 07, plus: only your own student).
create or replace function public.set_student_password(student uuid, new_password text)
returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.is_tutor() then raise exception 'Réservé au tuteur'; end if;
  if not public.is_my_student(student) then raise exception 'Élève introuvable'; end if;
  if length(coalesce(new_password, '')) < 10 then
    raise exception 'Mot de passe trop court (10 caractères minimum)';
  end if;
  if length(new_password) > 72 then
    raise exception 'Mot de passe trop long (72 caractères maximum)';
  end if;
  update auth.users
     set encrypted_password = extensions.crypt(new_password, extensions.gen_salt('bf')),
         updated_at = now()
   where id = student;
  delete from auth.sessions       where user_id = student;          -- also removes their refresh tokens
  delete from auth.refresh_tokens where user_id = student::text;    -- tokens from before sessions existed
end $$;
revoke execute on function public.set_student_password(uuid, text) from public, anon;
grant execute on function public.set_student_password(uuid, text) to authenticated;

-- Deleting an account: only your own student.
create or replace function public.delete_student(student uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_tutor() then raise exception 'Réservé au tuteur'; end if;
  if not public.is_my_student(student) then raise exception 'Élève introuvable'; end if;
  delete from auth.users where id = student;
end $$;
revoke execute on function public.delete_student(uuid) from public, anon;
grant execute on function public.delete_student(uuid) to authenticated;

-- Solutions of an attempt: its student, or that student's tutor.
create or replace function public.attempt_solutions(p_attempt_id bigint)
returns table (question_id bigint, correct int, answer text, steps jsonb, tip text, methods jsonb)
language sql stable security definer set search_path = public as $$
  select k.question_id, k.correct, k.answer, k.steps, k.tip, k.methods
    from public.attempts a
    join public.question_keys k on k.question_id = any (a.question_ids)
   where a.id = p_attempt_id
     and (a.student_id = auth.uid() or public.is_my_student(a.student_id));
$$;
revoke all on function public.attempt_solutions(bigint) from public, anon;
grant execute on function public.attempt_solutions(bigint) to authenticated;

commit;
