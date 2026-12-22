-- MAKE AN ACCOUNT A TUTOR, or MOVE A STUDENT TO ANOTHER TUTOR.
-- Run in Supabase > SQL Editor, by the project owner only, after agreeing it
-- with the other tutor: a tutor sees all of THEIR students' data. Nothing in
-- the site can do this (roles and tutors are locked, see 08 and 09).
--
-- Replace the usernames between quotes, then run ONE of the two blocks.

-- A. Make an existing account a tutor.
--    First create the account on the site like a student (Students > Add
--    student), then run this. The new tutor starts with no students; the
--    students they create from now on are theirs.
update public.profiles
   set role = 'tutor', tutor_id = null
 where username = 'new-tutor-username';

-- B. Move a student to another tutor (uncomment to use).
-- update public.profiles
--    set tutor_id = (select id from public.profiles where username = 'tutor-username' and role = 'tutor')
--  where username = 'student-username' and role = 'student'
--    and exists (select 1 from public.profiles where username = 'tutor-username' and role = 'tutor');

-- Check: every tutor, and how many students each has (no student names).
select t.username as tutor, count(s.id) as students
  from public.profiles t
  left join public.profiles s on s.tutor_id = t.id and s.role = 'student'
 where t.role = 'tutor'
 group by t.username
 order by t.username;
