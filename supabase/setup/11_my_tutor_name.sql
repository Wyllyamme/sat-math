-- STEP 11 OF 11: run the files in supabase/setup/ in number order, 01 to 11,
-- then 99_check_rules.sql. Works on an empty project and on an existing one;
-- safe to run again. A student sees their OWN tutor's name.
--
-- The site wrote the same name (TUTOR_NAME in config.js) for every student:
-- "Flag for ...", "... picked this for you", "... will unlock them soon".
-- With several tutors (09_multi_tutor.sql) each student should see the name
-- of their own tutor. Students cannot read tutors' profiles (and should not),
-- so this function returns that one name and nothing else. For a tutor, or a
-- student without a tutor, it returns null and the site falls back to
-- TUTOR_NAME.

create or replace function public.my_tutor_name()
returns text language sql stable security definer set search_path = public as $$
  select t.name
    from public.profiles s
    join public.profiles t on t.id = s.tutor_id and t.role = 'tutor'
   where s.id = auth.uid() and s.role = 'student';
$$;
revoke execute on function public.my_tutor_name() from public, anon;
grant execute on function public.my_tutor_name() to authenticated;
