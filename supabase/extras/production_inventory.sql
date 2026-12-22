-- READ-ONLY INVENTORY of a project's structure, to compare it with supabase/setup/.
-- Only SELECT statements: it changes nothing.
--
-- It returns NO personal data and NO question content: no names, usernames,
-- emails, answers, scores, question text or file names. Only structure
-- (tables, columns, rules, functions, triggers, permissions, buckets), counts,
-- and the SHAPE of image paths (folder and file type, never the file name).
-- Safe to copy the result and share it with the developer.
--
-- How: Supabase > SQL Editor > New query > paste > Run. Then click the
-- result's "Copy" or "Export > CSV" and send that.
with
sections(section, item, detail) as (

  -- 1. Postgres version and extensions
  select '01 version', 'postgres', version()
  union all
  select '01 extension', e.extname, e.extversion || ' in schema ' || n.nspname
    from pg_extension e join pg_namespace n on n.oid = e.extnamespace

  -- 2. Tables in public: row level security and number of rows
  union all
  select '02 table', c.relname,
         'rls=' || c.relrowsecurity || ', rows=' ||
         coalesce((xpath('/row/n/text()', query_to_xml(format('select count(*) as n from public.%I', c.relname), false, true, '')))[1]::text, '?')
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind in ('r', 'p')

  -- 3. Columns of every public table (names and types only)
  union all
  select '03 column', table_name || '.' || column_name,
         data_type || case when is_nullable = 'NO' then ' not null' else '' end
           || coalesce(' default ' || column_default, '')
           || case when is_identity = 'YES' then ' identity ' || coalesce(identity_generation, '') else '' end
    from information_schema.columns
   where table_schema = 'public'

  -- 4. Access rules (policies) on public tables and on storage.objects
  union all
  select '04 policy', schemaname || '.' || tablename || ' / ' || policyname,
         cmd || ' to ' || array_to_string(roles, ',')
           || coalesce(' using (' || qual || ')', '')
           || coalesce(' check (' || with_check || ')', '')
    from pg_policies
   where schemaname = 'public' or (schemaname = 'storage' and tablename = 'objects')

  -- 5. Functions in public, with their full definition (code, no data)
  union all
  select '05 function', p.oid::regprocedure::text,
         'definer=' || p.prosecdef
           || ', config=' || coalesce(array_to_string(p.proconfig, ' '), 'none')
           || ', anon=' || has_function_privilege('anon', p.oid, 'EXECUTE')
           || ', authenticated=' || has_function_privilege('authenticated', p.oid, 'EXECUTE')
           || E'\n' || pg_get_functiondef(p.oid)
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.prokind = 'f'

  -- 6. Triggers on public tables and on auth.users
  union all
  select '06 trigger', t.tgrelid::regclass::text || ' / ' || t.tgname,
         case when t.tgenabled = 'D' then 'DISABLED, ' else '' end || 'runs ' || t.tgfoid::regprocedure::text
    from pg_trigger t
   where not t.tgisinternal
     and (t.tgrelid = 'auth.users'::regclass
          or t.tgrelid in (select c.oid from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public'))

  -- 7. Table permissions of visitors (anon), signed-in users and the service role
  union all
  select '07 grant', r.rolname || ' on ' || c.relname,
         coalesce(nullif(concat_ws(',',
           case when has_table_privilege(r.oid, c.oid, 'SELECT') then 'SELECT' end,
           case when has_table_privilege(r.oid, c.oid, 'INSERT') then 'INSERT' end,
           case when has_table_privilege(r.oid, c.oid, 'UPDATE') then 'UPDATE' end,
           case when has_table_privilege(r.oid, c.oid, 'DELETE') then 'DELETE' end), ''), 'none')
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    cross join pg_roles r
   where n.nspname = 'public' and c.relkind in ('r', 'p')
     and r.rolname in ('anon', 'authenticated', 'service_role')

  -- 8. Storage buckets and what they hold (counts by file type, no names)
  union all
  select '08 bucket', b.id,
         'public=' || b.public
           || ', size limit=' || coalesce(b.file_size_limit::text, 'none')
           || ', types=' || coalesce(array_to_string(b.allowed_mime_types, ','), 'any')
           || ', files=' || (select count(*) from storage.objects o where o.bucket_id = b.id)
    from storage.buckets b
  union all
  select '08 bucket files', o.bucket_id || ' / ' || coalesce(lower(substring(o.name from '\.([A-Za-z0-9]+)$')), 'no extension'),
         count(*) || ' files, biggest ' || coalesce(max((o.metadata->>'size')::bigint), 0) || ' bytes'
    from storage.objects o
   group by o.bucket_id, coalesce(lower(substring(o.name from '\.([A-Za-z0-9]+)$')), 'no extension')

  -- 9. How questions point to images: folder pattern and file type only,
  --    never the file name
  union all
  select '09 image path', q.shape, count(*) || ' questions'
    from (select regexp_replace(regexp_replace(image, '^https?://[^/]+', '<web address>'),
                                '[^/]*?(\.[A-Za-z0-9]+)?$', '<file>\1') as shape
            from public.questions where image is not null) q
   group by q.shape
  union all
  select '09 choice images', coalesce(jsonb_typeof(choice_images), 'null'), count(*) || ' questions'
    from public.questions
   group by jsonb_typeof(choice_images)

  -- 10. Accounts by role (counts only)
  union all
  select '10 accounts', coalesce(role, '(no role)'), count(*)::text
    from public.profiles group by role
  union all
  select '10 accounts', 'auth.users total', count(*)::text from auth.users
  union all
  select '10 accounts', 'auth.users without profile', count(*)::text
    from auth.users u where not exists (select 1 from public.profiles p where p.id = u.id)
)
select section, item, detail from sections order by section, item;
