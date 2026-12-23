-- STEP 7 OF 12: run the files in supabase/setup/ in number order, 01 to 12,
-- then 99_check_rules.sql. Works on an empty project and on an existing one;
-- safe to run again. 10-character minimum for password resets.
--
-- 09_multi_tutor.sql later replaces set_student_password() (each tutor: own students only).
--
-- The tutor's "Reset password" now requires at least 10 characters, like the
-- site (PW_MIN in app.js) and the create-student function. Existing passwords
-- are not touched and still sign in: length is only checked when a password is
-- set. The new password is stored only as a bcrypt hash, never in plain text.
-- It also signs the student out everywhere: their sessions and refresh tokens
-- are deleted, so a device that was signed in must sign in again (at the
-- latest when its current access token expires, within an hour).
create or replace function public.set_student_password(student uuid, new_password text)
returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.is_tutor() then raise exception 'Réservé au tuteur'; end if;
  if length(coalesce(new_password, '')) < 10 then
    raise exception 'Mot de passe trop court (10 caractères minimum)';
  end if;
  if length(new_password) > 72 then
    raise exception 'Mot de passe trop long (72 caractères maximum)';
  end if;
  if not exists (select 1 from public.profiles where id = student and role = 'student') then
    raise exception 'Élève introuvable';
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
