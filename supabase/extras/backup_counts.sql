-- READ-ONLY. Counts what a backup should contain, without showing any data.
-- Run it on the original project when you make a backup, and on the restored
-- test project after a restore: the numbers must be the same.
-- See BACKUP.md.
select 'students' as what, count(*)::text as how_many from public.profiles where role = 'student'
union all select 'tutors', count(*)::text from public.profiles where role = 'tutor'
union all select 'accounts (auth.users)', count(*)::text from auth.users
union all select 'questions', count(*)::text from public.questions
union all select 'answer keys (question_keys)', count(*)::text from public.question_keys
union all select 'quizzes', count(*)::text from public.quizzes
union all select 'opened quizzes (access)', count(*)::text from public.access
union all select 'attempts', count(*)::text from public.attempts
union all select 'latest attempt', coalesce(max(created_at)::text, 'none') from public.attempts
union all select 'images in bucket figures', count(*)::text from storage.objects where bucket_id = 'figures';
