-- FOR YOUR OWN TEST PROJECT ONLY. Run after schema.sql.
-- Rebuilt from what app.js uses, because Thomas's real migration is not in the repo.
-- Replace it with his version when you have it.
alter table public.questions
  add column if not exists cb_id text unique,
  add column if not exists tag text not null default 'Unclassified',
  add column if not exists image text,
  add column if not exists choice_images jsonb,
  add column if not exists methods jsonb;
alter table public.quizzes
  add column if not exists tag text,
  add column if not exists label text;
alter table public.settings
  add column if not exists by_tag boolean not null default true,
  add column if not exists min_tag int not null default 5;
