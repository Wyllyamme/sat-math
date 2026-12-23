-- STEP 4 OF 12: run the files in supabase/setup/ in number order, 01 to 12,
-- then 99_check_rules.sql. Works on an empty project and on an existing one;
-- safe to run again. Lets the create-student function read profiles.
--
-- The create-student Edge Function uses the service role. The service role
-- skips row level security, but still needs table permissions, and 01_tables_and_rules.sql
-- grants tables only to "authenticated". The function only reads profiles
-- (is the caller the tutor? is the username taken?), so that is all it gets.
grant usage on schema public to service_role;
grant select on public.profiles to service_role;
