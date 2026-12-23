-- STEP 10 OF 12: run the files in supabase/setup/ in number order, 01 to 12,
-- then 99_check_rules.sql. Works on an empty project and on an existing one;
-- safe to run again. "We suggest you work on this": skill mastery, time per
-- question, the tutor's controls and a log of what was suggested.
--
-- 12_suggestions_v2.sql later replaces the mastery formula, the read rule of
-- skill_stats (tutor only) and log_suggestion(), and adds the choice of skill.
--
-- What it adds:
--   * attempts.times: seconds each question was on screen, saved once by the
--     student right after submitting (save_attempt_times).
--   * skill_stats: one row per student and skill, recalculated by the
--     database every time an attempt is saved, changed or deleted. Nobody
--     writes it by hand. How the mastery score works:
--       - each answer counts 1 if right, 0 if wrong;
--       - Medium answers weigh 1.5, Hard answers 2 (Easy 1);
--       - recent answers count more: within a skill, each older answer
--         weighs 10% less than the one after it;
--       - 3 imaginary answers at the student's overall accuracy are added, so
--         a skill with one wrong answer is not called "weakest" at once.
--     mastery = (weighted right + 3 x overall accuracy) / (weights + 3).
--   * profiles.suggest_on (bubble on/off) and profiles.suggest_skill (a skill
--     the tutor pins): changed by the student's own tutor only (09's rules).
--   * suggestions: what the bubble showed each student, on which day, and
--     whether they started it or dismissed it (log_suggestion,
--     suggestion_event). Used later to see whether suggestions help.
--   Read: the student their own rows, a tutor their own students' rows
--   (is_my_student from 09). No one may write these tables directly.

begin;

-- ---------------------------------------------------------------------
-- 1. New columns
-- ---------------------------------------------------------------------
alter table public.attempts add column if not exists times jsonb;
alter table public.profiles add column if not exists suggest_on boolean not null default true;
alter table public.profiles add column if not exists suggest_skill text;
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'profiles_suggest_skill_len') then
    alter table public.profiles add constraint profiles_suggest_skill_len
      check (suggest_skill is null or length(suggest_skill) between 1 and 40);
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 2. Mastery per student and skill
-- ---------------------------------------------------------------------
create table if not exists public.skill_stats (
  student_id  uuid not null references public.profiles(id) on delete cascade,
  skill       text not null,
  answered    int  not null,              -- answers counted (repeats included)
  correct     int  not null,
  mastery     numeric(4,3) not null,      -- 0 to 1, see the top of this file
  avg_seconds numeric(7,1),               -- average time on screen, when known
  last_at     timestamptz not null,       -- last time this skill was practised
  updated_at  timestamptz not null default now(),
  primary key (student_id, skill)
);
alter table public.skill_stats enable row level security;
revoke all on public.skill_stats from anon, authenticated;
grant select on public.skill_stats to authenticated;
drop policy if exists skill_stats_read on public.skill_stats;
create policy skill_stats_read on public.skill_stats for select to authenticated
  using (student_id = (select auth.uid()) or public.is_my_student(student_id));

create or replace function public.refresh_skill_stats(p_student uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from public.skill_stats where student_id = p_student;
  -- the student may be being deleted (their attempts go with them)
  if not exists (select 1 from public.profiles where id = p_student and role = 'student') then
    return;
  end if;
  insert into public.skill_stats (student_id, skill, answered, correct, mastery, avg_seconds, last_at)
  with ans as (
    select q.skill,
           (a.results ->> u.x::text)::boolean as ok,
           case when jsonb_typeof(a.times -> u.x::text) = 'number'
                then (a.times ->> u.x::text)::numeric end as secs,
           case q.difficulty when 'Hard' then 2.0 when 'Medium' then 1.5 else 1.0 end as dw,
           a.created_at, a.id as att, u.ord
      from public.attempts a
      cross join lateral unnest(a.question_ids) with ordinality as u(x, ord)
      join public.questions q on q.id = u.x
     where a.student_id = p_student
       and a.results ? u.x::text
  ),
  ranked as (
    select ans.*,
           row_number() over (partition by skill order by created_at desc, att desc, ord) - 1 as rk
      from ans
  ),
  prior as (
    select coalesce(avg(case when ok then 1.0 else 0.0 end), 0.6) as p from ans
  )
  select p_student, r.skill, count(*), count(*) filter (where r.ok),
         round(((sum(power(0.9, r.rk) * r.dw * case when r.ok then 1 else 0 end) + 3 * pr.p)
                / (sum(power(0.9, r.rk) * r.dw) + 3))::numeric, 3),
         round(avg(r.secs), 1),
         max(r.created_at)
    from ranked r cross join prior pr
   group by r.skill, pr.p;
end $$;
revoke execute on function public.refresh_skill_stats(uuid) from public, anon, authenticated;

create or replace function public.skill_stats_on_attempt()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' then
    perform public.refresh_skill_stats(old.student_id);
    return old;
  end if;
  perform public.refresh_skill_stats(new.student_id);
  if tg_op = 'UPDATE' and old.student_id is distinct from new.student_id then
    perform public.refresh_skill_stats(old.student_id);
  end if;
  return new;
end $$;
revoke execute on function public.skill_stats_on_attempt() from public, anon, authenticated;
drop trigger if exists skill_stats_on_attempt on public.attempts;
create trigger skill_stats_on_attempt
  after insert or delete or update of results, times, question_ids, student_id on public.attempts
  for each row execute function public.skill_stats_on_attempt();

-- Fill it in for the attempts that already exist.
do $$
declare s uuid;
begin
  for s in select id from public.profiles where role = 'student' loop
    perform public.refresh_skill_stats(s);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 3. Time per question, saved once by the student after submitting
-- ---------------------------------------------------------------------
create or replace function public.save_attempt_times(p_attempt_id bigint, p_times jsonb)
returns boolean language plpgsql security definer set search_path = public as $$
declare
  uid  uuid := auth.uid();
  ids  bigint[];
  kept jsonb;
begin
  if uid is null then raise exception 'Sign in first.'; end if;
  if p_times is null or jsonb_typeof(p_times) <> 'object' then raise exception 'Bad times.'; end if;
  if octet_length(p_times::text) > 8192 then raise exception 'Too many times.'; end if;
  select a.question_ids into ids
    from public.attempts a
   where a.id = p_attempt_id and a.student_id = uid
     and a.times is null and a.created_at > now() - interval '30 minutes';
  if ids is null then return false; end if;   -- not yours, too old, or already saved
  -- keep whole seconds from 0 to 2 hours, for this attempt's questions only
  select coalesce(jsonb_object_agg(e.key, round((e.value #>> '{}')::numeric)), '{}'::jsonb)
    into kept
    from jsonb_each(p_times) e
   where e.key in (select x::text from unnest(ids) x)
     and jsonb_typeof(e.value) = 'number'
     and (e.value #>> '{}')::numeric between 0 and 7200;
  update public.attempts set times = kept where id = p_attempt_id and student_id = uid and times is null;
  return true;
end $$;
revoke execute on function public.save_attempt_times(bigint, jsonb) from public, anon;
grant execute on function public.save_attempt_times(bigint, jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 4. Log of suggestions shown
-- ---------------------------------------------------------------------
create table if not exists public.suggestions (
  id           bigint generated always as identity primary key,
  student_id   uuid not null references public.profiles(id) on delete cascade,
  skill        text not null,
  source       text not null check (source in ('auto', 'tutor', 'new')),
  mastery      numeric(4,3),               -- the score when it was shown
  shown_on     date not null default current_date,
  shown_at     timestamptz not null default now(),
  started_at   timestamptz,
  dismissed_at timestamptz,
  attempt_id   bigint references public.attempts(id) on delete set null,
  unique (student_id, shown_on, skill)
);
create index if not exists suggestions_student_idx on public.suggestions(student_id, shown_on desc);
alter table public.suggestions enable row level security;
revoke all on public.suggestions from anon, authenticated;
grant select on public.suggestions to authenticated;
drop policy if exists suggestions_read on public.suggestions;
create policy suggestions_read on public.suggestions for select to authenticated
  using (student_id = (select auth.uid()) or public.is_my_student(student_id));

-- The student's page records that it showed a suggestion (once per skill and day).
create or replace function public.log_suggestion(p_skill text, p_source text)
returns bigint language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  sid bigint;
begin
  if uid is null then raise exception 'Sign in first.'; end if;
  if not exists (select 1 from public.profiles where id = uid and role = 'student') then
    raise exception 'Only students get suggestions.';
  end if;
  if p_source not in ('auto', 'tutor', 'new') then raise exception 'Bad source.'; end if;
  if p_skill is null or not exists (select 1 from public.questions where skill = p_skill) then
    raise exception 'Unknown skill.';
  end if;
  if (select count(*) from public.suggestions where student_id = uid and shown_on = current_date) >= 20 then
    raise exception 'Too many suggestions today.';
  end if;
  insert into public.suggestions (student_id, skill, source, mastery)
  values (uid, p_skill, p_source,
          (select s.mastery from public.skill_stats s where s.student_id = uid and s.skill = p_skill))
  on conflict (student_id, shown_on, skill) do update set shown_at = now()
  returning id into sid;
  return sid;
end $$;
revoke execute on function public.log_suggestion(text, text) from public, anon;
grant execute on function public.log_suggestion(text, text) to authenticated;

-- The student started the suggested set (with its attempt, once submitted) or dismissed it.
create or replace function public.suggestion_event(p_id bigint, p_event text, p_attempt_id bigint default null)
returns void language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'Sign in first.'; end if;
  if p_event = 'started' then
    update public.suggestions set started_at = coalesce(started_at, now())
     where id = p_id and student_id = uid;
  elsif p_event = 'dismissed' then
    update public.suggestions set dismissed_at = coalesce(dismissed_at, now())
     where id = p_id and student_id = uid;
  elsif p_event = 'submitted' then
    update public.suggestions s set attempt_id = coalesce(s.attempt_id, p_attempt_id)
     where s.id = p_id and s.student_id = uid
       and exists (select 1 from public.attempts a where a.id = p_attempt_id and a.student_id = uid);
  else
    raise exception 'Bad event.';
  end if;
end $$;
revoke execute on function public.suggestion_event(bigint, text, bigint) from public, anon;
grant execute on function public.suggestion_event(bigint, text, bigint) to authenticated;

commit;
