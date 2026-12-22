-- FOR YOUR OWN TEST PROJECT FIRST. Safe to run again.
--
-- The create-student Edge Function uses the service role. The service role
-- skips row level security, but still needs table permissions, and schema.sql
-- grants tables only to "authenticated". The function only reads profiles
-- (is the caller the tutor? is the username taken?), so that is all it gets.
grant usage on schema public to service_role;
grant select on public.profiles to service_role;
