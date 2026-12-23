-- READ-ONLY CHECK: compares a project's security rules with the files in supabase/setup/.
-- Only SELECT statements: it changes nothing and reads no student data (one
-- count of tutors). Paste it into Supabase > SQL Editor and click Run.
--
-- Every row is one check. Rows with ok = false come first and are the ones to
-- look at. It describes the state after files 01 to 12 have been run.
-- On a project where some files were never run it still works: what is
-- missing shows up as failed rows instead of an error.
-- Update it whenever a file in supabase/setup/ changes the rules.
with
expected_tables(t) as (values
  ('public.profiles'), ('public.questions'), ('public.quizzes'), ('public.access'),
  ('public.attempts'), ('public.settings'), ('public.question_keys'), ('public.signup_tickets'),
  ('public.skill_stats'), ('public.suggestions'), ('public.skill_info')
),
expected_policies(sch, tbl, pol, cmd) as (values
  ('public',  'profiles',      'profiles_read',       'SELECT'),
  ('public',  'profiles',      'profiles_write',      'UPDATE'),
  ('public',  'questions',     'questions_read',      'SELECT'),
  ('public',  'questions',     'questions_write',     'ALL'),
  ('public',  'quizzes',       'quizzes_read',        'SELECT'),
  ('public',  'quizzes',       'quizzes_write',       'ALL'),
  ('public',  'access',        'access_read',         'SELECT'),
  ('public',  'access',        'access_write',        'ALL'),
  ('public',  'attempts',      'attempts_read',       'SELECT'),
  ('public',  'attempts',      'attempts_delete',     'DELETE'),
  ('public',  'settings',      'settings_read',       'SELECT'),
  ('public',  'settings',      'settings_write',      'UPDATE'),
  ('public',  'question_keys', 'question_keys_tutor', 'ALL'),
  ('public',  'skill_stats',   'skill_stats_read',    'SELECT'),
  ('public',  'suggestions',   'suggestions_read',    'SELECT'),
  ('public',  'skill_info',    'skill_info_read',     'SELECT'),
  ('storage', 'objects',       'figures_read',        'SELECT'),
  ('storage', 'objects',       'figures_insert',      'INSERT'),
  ('storage', 'objects',       'figures_update',      'UPDATE'),
  ('storage', 'objects',       'figures_delete',      'DELETE')
),
-- sig, security definer?, anon may execute? (null = not checked),
-- authenticated may execute? (null = not checked), text the body must contain
-- (several texts separated by ' && ': all must be there)
expected_functions(sig, definer, anon_exec, auth_exec, marker) as (values
  ('public.is_tutor()',                              true,  false::boolean, true, 'role = ''tutor'''),
  ('public.tutor_exists()',                          true,  true,          true,  null),
  ('public.handle_new_user()',                       true,  false,         false, 'tutor_created && ticket_tutor'),
  ('public.set_student_password(uuid,text)',         true,  false,         true,  'auth.sessions && is_my_student'),
  ('public.delete_student(uuid)',                    true,  false,         true,  'is_my_student'),
  ('public.is_my_student(uuid)',                     true,  false,         true,  'tutor_id = auth.uid()'),
  ('public.protect_profile_columns()',               false, false,         false, 'new.role is distinct from old.role && tutor_id'),
  ('public.protect_settings_columns()',              false, false,         false, 'tutor_created'),
  ('public.can_read_figure(text)',                   true,  false,         true,  'public.access'),
  ('public.attempt_solutions(bigint)',               true,  false,         true,  'is_my_student'),
  ('public.submit_attempt(bigint,text,bigint[],jsonb,jsonb,boolean)', true, false, true, '10 minutes'),
  ('public.sat_is_right(text,integer,text,jsonb)',   false, false,         true,  'sat_spr_correct'),
  ('public.refresh_skill_stats(uuid)',               true,  false,         false, 'sat_ability && sat_overall_ability'),
  ('public.skill_stats_on_attempt()',                true,  false,         false, 'refresh_skill_stats'),
  ('public.save_attempt_times(bigint,jsonb)',        true,  false,         true,  'student_id = uid && times is null'),
  ('public.log_suggestion(text,text)',               true,  false,         true,  'auth.uid() && role = ''student'' && ''review'''),
  ('public.suggestion_event(bigint,text,bigint)',    true,  false,         true,  'student_id = uid'),
  ('public.my_tutor_name()',                         true,  false,         true,  'auth.uid() && s.tutor_id'),
  ('public.sat_ability(boolean[],double precision[],double precision[],double precision[],double precision,double precision)',
                                                     false, false,         true,  'p_c[i]'),
  ('public.sat_student_answers(uuid)',               false, false,         false, 'question_ids'),
  ('public.sat_overall_ability(uuid)',               false, false,         false, 'sat_ability'),
  ('public.sat_pick_suggestion(jsonb,jsonb,text,jsonb,double precision,timestamp with time zone)',
                                                     false, false,         true,  '0.30 && 0.60 && 0.80 && 21 days'),
  ('public.suggestion_for(uuid)',                    true,  false,         false, 'sat_pick_suggestion'),
  ('public.my_suggestion()',                         true,  false,         true,  'suggestion_for(auth.uid())'),
  ('public.tutor_suggestion(uuid)',                  true,  false,         true,  'is_my_student')
),
checks(area, item, expected, actual, ok) as (

  -- 1. Expected tables exist
  select 'Table', t, 'exists',
         case when to_regclass(t) is null then 'MISSING' else 'exists' end,
         to_regclass(t) is not null
    from expected_tables

  -- 2. Row level security on EVERY table in public (also tables not in the files)
  union all
  select 'RLS', c.oid::regclass::text, 'on',
         case when c.relrowsecurity then 'on' else 'OFF' end,
         c.relrowsecurity
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind in ('r', 'p')

  -- 3. Visitors (anon) have no permission on any public table
  union all
  select 'Grant', 'anon on ' || c.oid::regclass::text, 'none',
         coalesce(nullif(concat_ws(',',
           case when has_table_privilege('anon', c.oid, 'SELECT') then 'SELECT' end,
           case when has_table_privilege('anon', c.oid, 'INSERT') then 'INSERT' end,
           case when has_table_privilege('anon', c.oid, 'UPDATE') then 'UPDATE' end,
           case when has_table_privilege('anon', c.oid, 'DELETE') then 'DELETE' end), ''), 'none'),
         not (has_table_privilege('anon', c.oid, 'SELECT') or has_table_privilege('anon', c.oid, 'INSERT')
           or has_table_privilege('anon', c.oid, 'UPDATE') or has_table_privilege('anon', c.oid, 'DELETE'))
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind in ('r', 'p')

  -- 4. Signed-in users have no permission on signup_tickets; the service role can read profiles
  union all
  select 'Grant', 'authenticated on public.signup_tickets', 'none',
         case when coalesce(has_table_privilege('authenticated', to_regclass('public.signup_tickets'), 'SELECT')
                         or has_table_privilege('authenticated', to_regclass('public.signup_tickets'), 'INSERT'), false)
              then 'HAS ACCESS' else 'none' end,
         not coalesce(has_table_privilege('authenticated', to_regclass('public.signup_tickets'), 'SELECT')
                   or has_table_privilege('authenticated', to_regclass('public.signup_tickets'), 'INSERT'), false)
  union all
  select 'Grant', 'service_role SELECT on public.profiles', 'yes',
         case when coalesce(has_table_privilege('service_role', to_regclass('public.profiles'), 'SELECT'), false)
              then 'yes' else 'NO' end,
         coalesce(has_table_privilege('service_role', to_regclass('public.profiles'), 'SELECT'), false)

  -- 5. Expected policies exist, with the expected command, for signed-in users only
  union all
  select 'Policy', e.sch || '.' || e.tbl || ' / ' || e.pol, e.cmd || ' to authenticated',
         coalesce(p.cmd || ' to ' || array_to_string(p.roles, ','), 'MISSING'),
         p.cmd is not distinct from e.cmd and p.roles = array['authenticated']::name[]
    from expected_policies e
    left join pg_policies p on p.schemaname = e.sch and p.tablename = e.tbl and p.policyname = e.pol

  -- 6. Policies that are NOT in the files (for example the old attempts_insert)
  union all
  select 'Policy', p.schemaname || '.' || p.tablename || ' / ' || p.policyname, 'not in the files',
         p.cmd || ' for ' || array_to_string(p.roles, ','), false
    from pg_policies p
   where (p.schemaname = 'public' or (p.schemaname = 'storage' and p.tablename = 'objects'))
     and (p.schemaname, p.tablename, p.policyname) not in (select sch, tbl, pol from expected_policies)

  -- 7a. Each student belongs to a tutor (09_multi_tutor.sql)
  union all
  select 'Column', 'public.profiles.tutor_id', 'present',
         case when exists (select 1 from information_schema.columns
                            where table_schema = 'public' and table_name = 'profiles' and column_name = 'tutor_id')
              then 'present' else 'MISSING' end,
         exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'profiles' and column_name = 'tutor_id')

  -- 7b. Suggestions (10_suggestions.sql): new columns
  union all
  select 'Column', c, 'present',
         case when exists (select 1 from information_schema.columns
                            where table_schema = 'public' and table_name = split_part(c, '.', 2) and column_name = split_part(c, '.', 3))
              then 'present' else 'MISSING' end,
         exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = split_part(c, '.', 2) and column_name = split_part(c, '.', 3))
    from unnest(array['public.attempts.times', 'public.profiles.suggest_on', 'public.profiles.suggest_skill',
                      'public.skill_stats.ability', 'public.skill_stats.sessions']) c

  -- 7c. Signed-in users may only READ skill_stats and suggestions (the database writes them)
  union all
  select 'Grant', 'authenticated on ' || t, 'SELECT only',
         case when to_regclass(t) is null then 'MISSING'
              else coalesce(nullif(concat_ws(',',
                case when has_table_privilege('authenticated', to_regclass(t), 'SELECT') then 'SELECT' end,
                case when has_table_privilege('authenticated', to_regclass(t), 'INSERT') then 'INSERT' end,
                case when has_table_privilege('authenticated', to_regclass(t), 'UPDATE') then 'UPDATE' end,
                case when has_table_privilege('authenticated', to_regclass(t), 'DELETE') then 'DELETE' end), ''), 'none') end,
         to_regclass(t) is not null
           and has_table_privilege('authenticated', to_regclass(t), 'SELECT')
           and not (has_table_privilege('authenticated', to_regclass(t), 'INSERT')
                 or has_table_privilege('authenticated', to_regclass(t), 'UPDATE')
                 or has_table_privilege('authenticated', to_regclass(t), 'DELETE'))
    from unnest(array['public.skill_stats', 'public.suggestions', 'public.skill_info']) t

  -- 7d. Students cannot read their own levels (12): the policy names is_my_student only
  union all
  select 'Policy', 'public.skill_stats / skill_stats_read', 'tutor of the student only',
         coalesce((select case when p.qual like '%is_my_student%' and p.qual not like '%auth.uid()%'
                               then 'tutor of the student only' else 'ALSO OTHERS: ' || p.qual end
                     from pg_policies p where p.schemaname = 'public' and p.tablename = 'skill_stats' and p.policyname = 'skill_stats_read'), 'MISSING'),
         coalesce((select p.qual like '%is_my_student%' and p.qual not like '%auth.uid()%'
                     from pg_policies p where p.schemaname = 'public' and p.tablename = 'skill_stats' and p.policyname = 'skill_stats_read'), false)

  -- 7. Answer columns are gone from questions; attempts has results
  union all
  select 'Column', 'public.questions.' || col, 'absent (moved to question_keys)',
         case when exists (select 1 from information_schema.columns
                            where table_schema = 'public' and table_name = 'questions' and column_name = col)
              then 'PRESENT' else 'absent' end,
         not exists (select 1 from information_schema.columns
                      where table_schema = 'public' and table_name = 'questions' and column_name = col)
    from unnest(array['correct', 'answer', 'steps', 'tip', 'methods']) col
  union all
  select 'Column', 'public.attempts.results', 'present',
         case when exists (select 1 from information_schema.columns
                            where table_schema = 'public' and table_name = 'attempts' and column_name = 'results')
              then 'present' else 'MISSING' end,
         exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'attempts' and column_name = 'results')

  -- 8. Functions: exist, definer or not, search_path set, who may execute, key text in the body
  union all
  select 'Function', f.sig,
         'definer=' || f.definer
           || coalesce(', anon=' || f.anon_exec, '') || coalesce(', authenticated=' || f.auth_exec, '')
           || coalesce(', contains "' || f.marker || '"', ''),
         case when p.oid is null then 'MISSING' else
           'definer=' || p.prosecdef
           || case when p.prosecdef and not coalesce(exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%'), false)
                   then ', NO search_path' else '' end
           || coalesce(', anon=' || case when f.anon_exec is not null then has_function_privilege('anon', p.oid, 'EXECUTE') end, '')
           || coalesce(', authenticated=' || case when f.auth_exec is not null then has_function_privilege('authenticated', p.oid, 'EXECUTE') end, '')
           || coalesce(', contains "' || f.marker || '"=' || (select bool_and(position(m in pg_get_functiondef(p.oid)) > 0) from unnest(string_to_array(f.marker, ' && ')) m), '')
         end,
         p.oid is not null
           and p.prosecdef = f.definer
           and (not p.prosecdef or coalesce(exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%'), false))
           and (f.anon_exec is null or has_function_privilege('anon', p.oid, 'EXECUTE') = f.anon_exec)
           and (f.auth_exec is null or has_function_privilege('authenticated', p.oid, 'EXECUTE') = f.auth_exec)
           and (f.marker is null or (select bool_and(position(m in pg_get_functiondef(p.oid)) > 0) from unnest(string_to_array(f.marker, ' && ')) m))
    from expected_functions f
    left join pg_proc p on p.oid = to_regprocedure(f.sig)

  -- 9. Security definer functions in public that are NOT in the files
  union all
  select 'Function', p.oid::regprocedure::text, 'not in the files', 'SECURITY DEFINER', false
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.prosecdef
     and p.oid not in (select to_regprocedure(sig) from expected_functions where to_regprocedure(sig) is not null)
     and p.proname not in ('sat_f8', 'sat_div', 'sat_to_num', 'sat_spr_match', 'sat_spr_correct', 'sat_js_number',
                           'my_question_ids', 'my_quiz_ids',   -- optional helpers, checked in 9c
                           'rls_auto_enable')                  -- Supabase's own "enable RLS on new tables" event trigger

  -- 9c. Optional helpers (the live project has them): visitors must not run them,
  --     signed-in users must (the questions and quizzes rules call them)
  union all
  select 'Function', p.oid::regprocedure::text, 'optional helper: anon=false, authenticated=true',
         'anon=' || has_function_privilege('anon', p.oid, 'EXECUTE')
           || ', authenticated=' || has_function_privilege('authenticated', p.oid, 'EXECUTE'),
         not has_function_privilege('anon', p.oid, 'EXECUTE') and has_function_privilege('authenticated', p.oid, 'EXECUTE')
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname in ('my_question_ids', 'my_quiz_ids')

  -- 9b. Triggers that stop role changes and reopening the first-tutor sign-up
  union all
  select 'Trigger', e.tbl || ' / ' || e.trg, 'enabled, runs ' || e.fn,
         coalesce((select case when t.tgenabled = 'D' then 'DISABLED' else 'enabled' end
                          || ', runs ' || t.tgfoid::regprocedure::text
                     from pg_trigger t where t.tgrelid = to_regclass(e.tbl) and t.tgname = e.trg), 'MISSING'),
         coalesce((select t.tgenabled <> 'D' and t.tgfoid = to_regprocedure(e.fn)
                     from pg_trigger t where t.tgrelid = to_regclass(e.tbl) and t.tgname = e.trg), false)
    from (values ('public.profiles', 'protect_profile_columns', 'public.protect_profile_columns()'),
                 ('public.settings', 'protect_settings_columns', 'public.protect_settings_columns()'),
                 ('public.attempts', 'skill_stats_on_attempt', 'public.skill_stats_on_attempt()')) e(tbl, trg, fn)

  -- 10. Sign-up trigger
  union all
  select 'Trigger', 'auth.users / on_auth_user_created', 'enabled, runs public.handle_new_user',
         coalesce((select case when t.tgenabled = 'D' then 'DISABLED' else 'enabled' end
                          || ', runs ' || t.tgfoid::regprocedure::text
                     from pg_trigger t
                    where t.tgrelid = 'auth.users'::regclass and t.tgname = 'on_auth_user_created'), 'MISSING'),
         coalesce((select t.tgenabled <> 'D' and t.tgfoid = to_regprocedure('public.handle_new_user()')
                     from pg_trigger t
                    where t.tgrelid = 'auth.users'::regclass and t.tgname = 'on_auth_user_created'), false)

  -- 11. Storage: figures bucket private and limited; no public bucket at all
  union all
  select 'Storage', 'bucket figures', 'private, image/png+image/jpeg+image/webp only, max 2097152 bytes',
         coalesce((select case when b.public then 'PUBLIC' else 'private' end || ', '
                          || coalesce(array_to_string(b.allowed_mime_types, '+'), 'any type') || ', max '
                          || coalesce(b.file_size_limit::text, 'no limit')
                     from storage.buckets b where b.id = 'figures'), 'MISSING'),
         coalesce((select not b.public
                          and b.allowed_mime_types is not null
                          and b.allowed_mime_types <@ array['image/png', 'image/jpeg', 'image/webp']
                          and b.file_size_limit is not null and b.file_size_limit <= 2097152
                     from storage.buckets b where b.id = 'figures'), false)
  union all
  select 'Storage', 'public buckets', '0',
         (select count(*)::text from storage.buckets where public),
         (select count(*) = 0 from storage.buckets where public)

  -- 12. First-tutor sign-up closed for good once a tutor exists
  union all
  select 'Data', 'settings.tutor_created', 'true',
         coalesce(tc.v, 'MISSING'),
         coalesce(tc.v = 'true', false)
    from (select case when to_regclass('public.settings') is not null then
            (xpath('/row/v/text()', query_to_xml(
              'select to_jsonb(s) ->> ''tutor_created'' as v from public.settings s where s.id = 1', false, true, '')))[1]::text
          end as v) tc

  -- 13. At least one tutor, and every student belongs to one (counts only, no names)
  union all
  select 'Data', 'number of tutors', 'at least 1',
         coalesce(nt.v, 'MISSING (no profiles table)'),
         coalesce(nt.v::int >= 1, false)
    from (select case when to_regclass('public.profiles') is not null then
            (xpath('/row/v/text()', query_to_xml(
              'select count(*) as v from public.profiles where role = ''tutor''', false, true, '')))[1]::text
          end as v) nt
  union all
  select 'Data', 'students without a tutor', '0',
         coalesce(ns.v, 'MISSING (no tutor_id column)'),
         coalesce(ns.v = '0', false)
    from (select case when exists (select 1 from information_schema.columns
                                    where table_schema = 'public' and table_name = 'profiles' and column_name = 'tutor_id') then
            (xpath('/row/v/text()', query_to_xml(
              'select count(*) as v from public.profiles s where s.role = ''student'' and not exists
                 (select 1 from public.profiles t where t.id = s.tutor_id and t.role = ''tutor'')', false, true, '')))[1]::text
          end as v) ns
)
select area, item, expected, actual, ok
  from checks
 order by ok, area, item;
