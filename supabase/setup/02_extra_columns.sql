-- STEP 2 OF 11: run the files in supabase/setup/ in number order, 01 to 11,
-- then 99_check_rules.sql. Works on an empty project and on an existing one;
-- safe to run again. Extra columns.
--
-- Columns app.js needs that 01 does not create: question ids from the source
-- bank (cb_id), topic tags, images, quiz labels, grouping settings.
-- Stands in for Thomas's supabase/migration_2026_10.sql, which is not in the
-- repo: rebuilt from what app.js reads and writes. If his file turns up,
-- compare the two and add anything missing here.
alter table public.questions
  add column if not exists cb_id text unique,
  add column if not exists tag text not null default 'Unclassified',
  add column if not exists image text,
  add column if not exists choice_images jsonb;
-- methods (worked solutions) belongs with the answers: once
-- 06_hide_answers.sql has moved them to question_keys, never add it back.
do $$
begin
  if to_regclass('public.question_keys') is null then
    alter table public.questions add column if not exists methods jsonb;
  end if;
end $$;
alter table public.quizzes
  add column if not exists tag text,
  add column if not exists label text;
alter table public.settings
  add column if not exists by_tag boolean not null default true,
  add column if not exists min_tag int not null default 5;
