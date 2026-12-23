-- STEP 1 OF 12: run the files in supabase/setup/ in number order, 01 to 12,
-- then 99_check_rules.sql. Works on an empty project and on an existing one;
-- safe to run again. Tables, first access rules, helper functions.
--
-- =====================================================================
--  SAT Math — schéma Supabase
--  À coller en entier dans Supabase > SQL Editor > New query > Run.
--  Peut être relancé sans risque : il ne supprime aucune donnée et ne remplace
--  plus les fonctions ni les règles d'accès déjà installées (il crée seulement
--  ce qui manque). Les versions à jour sont dans les fichiers 02 à 08 de
--  supabase/setup/, à lancer ensuite dans l'ordre. Re-running this file never
--  downgrades them: it only creates what is missing.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------------
--  TABLES
-- ---------------------------------------------------------------------

-- Un profil par compte (créé automatiquement à l'inscription, voir trigger)
create table if not exists public.profiles (
  id          uuid primary key references auth.users(id) on delete cascade,
  name        text not null,
  username    text unique not null,
  role        text not null default 'student' check (role in ('tutor','student')),
  mix_enabled boolean not null default true,
  created_at  timestamptz not null default now()
);

-- La banque de questions
create table if not exists public.questions (
  id          bigint generated always as identity primary key,
  skill       text not null,
  difficulty  text not null check (difficulty in ('Easy','Medium','Hard')),
  type        text not null check (type in ('mcq','spr')),
  stem        text not null,
  choices     jsonb,            -- QCM : liste des choix
  correct     int,              -- QCM : index de la bonne réponse
  answer      text,             -- réponse libre (spr)
  steps       jsonb not null default '[]'::jsonb,
  tip         text not null default '',
  created_at  timestamptz not null default now()
);
create index if not exists questions_skill_idx on public.questions(skill, difficulty);

-- Les quiz (séries de questions)
create table if not exists public.quizzes (
  id           bigint generated always as identity primary key,
  skill        text not null,
  level        text not null default 'All',   -- Easy / Medium / Hard / All
  seq          int  not null default 1,
  title        text not null,
  question_ids bigint[] not null default '{}',
  auto         boolean not null default true,
  created_at   timestamptz not null default now()
);
create index if not exists quizzes_skill_idx on public.quizzes(skill, level, seq);

-- Quels quiz chaque élève peut ouvrir
create table if not exists public.access (
  student_id uuid   not null references public.profiles(id) on delete cascade,
  quiz_id    bigint not null references public.quizzes(id)  on delete cascade,
  granted_at timestamptz not null default now(),
  primary key (student_id, quiz_id)
);

-- Les tentatives (résultats)
create table if not exists public.attempts (
  id           bigint generated always as identity primary key,
  student_id   uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  quiz_id      bigint references public.quizzes(id) on delete set null,
  title        text not null,
  question_ids bigint[] not null,
  answers      jsonb not null default '{}'::jsonb,
  flags        jsonb not null default '{}'::jsonb,
  score        int not null,
  total        int not null,
  timed        boolean not null default false,
  created_at   timestamptz not null default now()
);
create index if not exists attempts_student_idx on public.attempts(student_id, created_at desc);

-- Réglages du tuteur (une seule ligne)
create table if not exists public.settings (
  id             int primary key default 1 check (id = 1),
  quiz_size      int not null default 10,
  split_by_level boolean not null default true
);
insert into public.settings (id) values (1) on conflict (id) do nothing;

-- ---------------------------------------------------------------------
--  FONCTIONS UTILITAIRES
-- ---------------------------------------------------------------------

create or replace function public.is_tutor()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'tutor');
$$;

-- Le site l'appelle avant connexion pour savoir s'il faut proposer
-- la création du compte tuteur (premier lancement).
create or replace function public.tutor_exists()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles where role = 'tutor');
$$;
grant execute on function public.tutor_exists() to anon, authenticated;

-- Création automatique du profil à chaque nouveau compte.
-- Le tout premier compte qui demande le rôle tuteur le reçoit ; tous les
-- autres comptes sont élèves (sans aucun quiz ouvert par défaut).
-- Version de départ, créée seulement si elle n'existe pas encore :
-- 03_close_public_signup.sql la remplace (inscription publique fermée).
do $do$
begin
  if to_regprocedure('public.handle_new_user()') is null then
    execute $f$
create function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, name, username, role)
  values (
    new.id,
    coalesce(nullif(new.raw_user_meta_data->>'name',''), split_part(new.email,'@',1)),
    lower(split_part(new.email,'@',1)),
    case
      when coalesce(new.raw_user_meta_data->>'role','') = 'tutor'
       and not exists (select 1 from public.profiles where role = 'tutor')
      then 'tutor' else 'student'
    end
  );
  return new;
end $$;
    $f$;
  end if;
end $do$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Le tuteur change le mot de passe d'un élève
-- Version de départ, créée seulement si elle n'existe pas encore :
-- 07_password_min_10.sql la remplace.
do $do$
begin
  if to_regprocedure('public.set_student_password(uuid,text)') is null then
    execute $f$
create function public.set_student_password(student uuid, new_password text)
returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.is_tutor() then raise exception 'Réservé au tuteur'; end if;
  if length(coalesce(new_password, '')) < 10 then raise exception 'Mot de passe trop court (10 caractères minimum)'; end if;
  if not exists (select 1 from public.profiles where id = student and role = 'student') then
    raise exception 'Élève introuvable';
  end if;
  update auth.users
     set encrypted_password = extensions.crypt(new_password, extensions.gen_salt('bf')),
         updated_at = now()
   where id = student;
end $$;
    $f$;
  end if;
end $do$;
grant execute on function public.set_student_password(uuid, text) to authenticated;

-- Le tuteur supprime un élève (compte + résultats)
-- Version de départ, créée seulement si elle n'existe pas encore :
-- 09_multi_tutor.sql la remplace (seulement les élèves du tuteur).
do $do$
begin
  if to_regprocedure('public.delete_student(uuid)') is null then
    execute $f$
create function public.delete_student(student uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_tutor() then raise exception 'Réservé au tuteur'; end if;
  if not exists (select 1 from public.profiles where id = student and role = 'student') then
    raise exception 'Élève introuvable';
  end if;
  delete from auth.users where id = student;
end $$;
    $f$;
  end if;
end $do$;
grant execute on function public.delete_student(uuid) to authenticated;

-- ---------------------------------------------------------------------
--  DROITS DE L'API
--  Explicites, pour fonctionner même si « Automatically expose new tables »
--  est décoché à la création du projet. Les visiteurs non connectés (anon)
--  n'ont accès à aucune table ; les règles RLS ci-dessous filtrent le reste.
-- ---------------------------------------------------------------------
grant usage on schema public to anon, authenticated;
revoke all on public.profiles, public.questions, public.quizzes,
              public.access, public.attempts, public.settings from anon;
grant select, insert, update, delete
   on public.profiles, public.questions, public.quizzes,
      public.access, public.attempts, public.settings
   to authenticated;
grant usage, select on all sequences in schema public to authenticated;
grant execute on function public.is_tutor() to authenticated;

-- ---------------------------------------------------------------------
--  SÉCURITÉ (Row Level Security)
-- ---------------------------------------------------------------------

alter table public.profiles  enable row level security;
alter table public.questions enable row level security;
alter table public.quizzes   enable row level security;
alter table public.access    enable row level security;
alter table public.attempts  enable row level security;
alter table public.settings  enable row level security;

-- Règles d'accès : créées seulement si elles manquent. Les fichiers
-- fichiers 06 et 08 les modifient (par exemple « to authenticated ») et un
-- nouveau passage de ce fichier ne doit pas les remettre à l'ancienne version.
-- Policies are created only if missing, so a re-run never downgrades them.
do $do$
declare
  p record;
begin
  for p in
    select * from (values
      ('profiles',  'profiles_read',   $q$create policy profiles_read  on public.profiles for select to authenticated using (id = auth.uid() or public.is_tutor())$q$),
      ('profiles',  'profiles_write',  $q$create policy profiles_write on public.profiles for update to authenticated using (public.is_tutor()) with check (public.is_tutor())$q$),
      -- quizzes : l'élève ne voit que les quiz qui lui sont ouverts
      ('quizzes',   'quizzes_read',    $q$create policy quizzes_read on public.quizzes for select to authenticated using (public.is_tutor() or exists (select 1 from public.access a where a.quiz_id = quizzes.id and a.student_id = auth.uid()))$q$),
      ('quizzes',   'quizzes_write',   $q$create policy quizzes_write on public.quizzes for all to authenticated using (public.is_tutor()) with check (public.is_tutor())$q$),
      -- questions : l'élève ne voit que les questions de ses quiz ouverts
      ('questions', 'questions_read',  $q$create policy questions_read on public.questions for select to authenticated using (public.is_tutor() or exists (select 1 from public.access a join public.quizzes q on q.id = a.quiz_id where a.student_id = auth.uid() and questions.id = any (q.question_ids)))$q$),
      ('questions', 'questions_write', $q$create policy questions_write on public.questions for all to authenticated using (public.is_tutor()) with check (public.is_tutor())$q$),
      -- access
      ('access',    'access_read',     $q$create policy access_read  on public.access for select to authenticated using (student_id = auth.uid() or public.is_tutor())$q$),
      ('access',    'access_write',    $q$create policy access_write on public.access for all to authenticated using (public.is_tutor()) with check (public.is_tutor())$q$),
      -- attempts : l'élève lit les siennes ; le tuteur voit tout et peut supprimer
      ('attempts',  'attempts_read',   $q$create policy attempts_read   on public.attempts for select to authenticated using (student_id = auth.uid() or public.is_tutor())$q$),
      ('attempts',  'attempts_delete', $q$create policy attempts_delete on public.attempts for delete to authenticated using (public.is_tutor())$q$),
      -- settings
      ('settings',  'settings_read',   $q$create policy settings_read  on public.settings for select to authenticated using (auth.uid() is not null)$q$),
      ('settings',  'settings_write',  $q$create policy settings_write on public.settings for update to authenticated using (public.is_tutor()) with check (public.is_tutor())$q$)
    ) as t(tbl, pol, ddl)
  loop
    if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = p.tbl and policyname = p.pol) then
      execute p.ddl;
    end if;
  end loop;

  -- Ancienne règle : l'élève enregistrait lui-même sa tentative (et son score).
  -- Seulement tant que submit_attempt (06_hide_answers.sql) n'existe pas.
  if to_regprocedure('public.submit_attempt(bigint,text,bigint[],jsonb,jsonb,boolean)') is null
     and not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'attempts' and policyname = 'attempts_insert') then
    execute $q$create policy attempts_insert on public.attempts for insert to authenticated with check (student_id = auth.uid())$q$;
  end if;
end $do$;
