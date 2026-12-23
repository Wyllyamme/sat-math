-- STEP 12 OF 12: run the files in supabase/setup/ in number order, 01 to 12,
-- then 99_check_rules.sql. Works on an empty project and on an existing one;
-- safe to run again. Suggestions, version 2: replaces the mastery formula of
-- 10_suggestions.sql and moves the choice of skill into the database.
--
-- 1. SKILL LEVEL (skill_stats, recalculated on every attempt as in 10)
--    Item response theory, as standardized tests use:
--      chance of a right answer = c + (1 - c) / (1 + e^-(ability - difficulty))
--      difficulty: Easy -1, Medium 0, Hard +1
--      c (guessing): 0.25 for a 4-choice question, 0 for free response
--    For each skill the database finds the ability that best explains the
--    student's answers (Fisher scoring, a few quick steps), starting from the
--    student's overall ability, so few answers still give a sensible value.
--    Recency: all answers of one day weigh the same; each earlier day of
--    practice on that skill weighs 10% less (0.9, 0.81, ...).
--    skill_stats.mastery = chance of solving a Medium question = 1/(1+e^-ability).
--    skill_stats.ability and .sessions (days practised) are new.
--
-- 2. CHOICE (sat_pick_suggestion; my_suggestion for the student,
--    tutor_suggestion for their tutor)
--    a. a skill the tutor pinned, if open (3+ questions) to the student;
--    b. "lost" skills (under 30% after 6+ answers) are never suggested: the
--       tutor sees them as "needs you";
--    c. otherwise the open skill with the most SAT points to gain:
--         weight of the skill on the test x p x (1 - p), for p under 80%
--       (Algebra and Advanced Math about 35% of the test each, Problem-
--       Solving and Data Analysis and Geometry and Trigonometry about 15%
--       each, shared among their skills: table skill_info);
--       a not-yet-practised skill uses the student's overall level;
--    d. prerequisites first: if the chosen skill has an earlier skill
--       (skill_info.prereq) that is open, not lost and under 60% (or not
--       practised), that one is suggested instead (up to 3 steps back);
--    e. cooldown: if the last 2 submitted suggestions were the same skill,
--       the latest less than 2 days ago, and it gained less than 5 points,
--       another skill is suggested for now; a skill suggested 3+ times with
--       less than 5 points gained shows to the tutor as "no progress";
--    f. spaced review: a skill at 80%+ not practised for 21 days (42 after
--       one good review, 84 after two...: a review is good at 80%+ right)
--       gets a 5-question refresher. At most 1 suggestion in 4: only if none
--       of the last 3 submitted suggestions was a review, or if nothing else
--       is worth suggesting.
--    The student's function returns only the skill, its kind, a target
--    level (0 Easy, 1 Medium, 2 Hard), the number of questions and a skill
--    to praise: never a score. Students can no longer read skill_stats.

begin;

-- ---------------------------------------------------------------------
-- 1. Skill weights and prerequisites (fixed values, readable by signed-in users)
-- ---------------------------------------------------------------------
create table if not exists public.skill_info (
  skill  text primary key,
  domain text not null,
  weight numeric(6,4) not null,         -- share of SAT Math questions
  prereq text[] not null default '{}'   -- skills to master first
);
alter table public.skill_info enable row level security;
revoke all on public.skill_info from anon, authenticated;
grant select on public.skill_info to authenticated;
drop policy if exists skill_info_read on public.skill_info;
create policy skill_info_read on public.skill_info for select to authenticated using (true);

insert into public.skill_info (skill, domain, weight, prereq) values
  ('lin1',  'Algebra',                           0.0700, '{}'),
  ('lin2',  'Algebra',                           0.0700, '{lin1}'),
  ('linf',  'Algebra',                           0.0700, '{lin2}'),
  ('lineq', 'Algebra',                           0.0700, '{lin1}'),
  ('sys2',  'Algebra',                           0.0700, '{lin2}'),
  ('eqex',  'Advanced Math',                     0.1167, '{}'),
  ('nleq',  'Advanced Math',                     0.1167, '{eqex}'),
  ('nlfn',  'Advanced Math',                     0.1167, '{linf}'),
  ('rate',  'Problem-Solving and Data Analysis', 0.0214, '{}'),
  ('pct',   'Problem-Solving and Data Analysis', 0.0214, '{}'),
  ('var1',  'Problem-Solving and Data Analysis', 0.0214, '{}'),
  ('var2',  'Problem-Solving and Data Analysis', 0.0214, '{linf}'),
  ('prob',  'Problem-Solving and Data Analysis', 0.0214, '{}'),
  ('infer', 'Problem-Solving and Data Analysis', 0.0214, '{var1}'),
  ('claim', 'Problem-Solving and Data Analysis', 0.0214, '{}'),
  ('lat',   'Geometry and Trigonometry',         0.0375, '{}'),
  ('area',  'Geometry and Trigonometry',         0.0375, '{}'),
  ('circ',  'Geometry and Trigonometry',         0.0375, '{}'),
  ('trig',  'Geometry and Trigonometry',         0.0375, '{lat}')
on conflict (skill) do update
  set domain = excluded.domain, weight = excluded.weight, prereq = excluded.prereq;

-- ---------------------------------------------------------------------
-- 2. Skill level
-- ---------------------------------------------------------------------
alter table public.skill_stats add column if not exists ability  numeric(6,3);
alter table public.skill_stats add column if not exists sessions int;

-- Ability that best explains the answers (weighted), with a normal prior.
-- Pure calculation: reads no table.
create or replace function public.sat_ability(
  p_y boolean[], p_b float8[], p_c float8[], p_w float8[], p_mu float8, p_var float8)
returns float8 language plpgsql immutable set search_path = public as $$
declare
  th   float8 := coalesce(p_mu, 0);
  n    int    := coalesce(array_length(p_y, 1), 0);
  g    float8; inf float8; s float8; pr float8; d float8; step float8;
begin
  if p_var is null or p_var <= 0 then raise exception 'Bad prior.'; end if;
  for it in 1..40 loop
    g   := -(th - coalesce(p_mu, 0)) / p_var;
    inf := 1 / p_var;
    for i in 1..n loop
      s  := 1 / (1 + exp(-(th - p_b[i])));
      s  := least(greatest(s, 1e-9), 1 - 1e-9);
      pr := p_c[i] + (1 - p_c[i]) * s;
      d  := (1 - p_c[i]) * s * (1 - s);
      g   := g   + p_w[i] * ((case when p_y[i] then 1 else 0 end) - pr) * d / (pr * (1 - pr));
      inf := inf + p_w[i] * d * d / (pr * (1 - pr));
    end loop;
    step := g / inf;
    th := least(4, greatest(-4, th + step));
    exit when abs(step) < 1e-7;
  end loop;
  return th;
end $$;
revoke execute on function public.sat_ability(boolean[], float8[], float8[], float8[], float8, float8) from public, anon;
grant execute on function public.sat_ability(boolean[], float8[], float8[], float8[], float8, float8) to authenticated;

-- Every graded answer of one student, ready for sat_ability. Internal.
create or replace function public.sat_student_answers(p_student uuid)
returns table (skill text, ok boolean, b float8, c float8, secs numeric, day date, created_at timestamptz)
language sql stable set search_path = public as $$
  select q.skill,
         (a.results ->> u.x::text)::boolean,
         case q.difficulty when 'Easy' then -1.0 when 'Hard' then 1.0 else 0.0 end,
         case when q.type = 'mcq' then 0.25 else 0.0 end,
         case when jsonb_typeof(a.times -> u.x::text) = 'number' then (a.times ->> u.x::text)::numeric end,
         (a.created_at at time zone 'UTC')::date,
         a.created_at
    from public.attempts a
    cross join lateral unnest(a.question_ids) as u(x)
    join public.questions q on q.id = u.x
   where a.student_id = p_student
     and a.results ? u.x::text;
$$;
revoke execute on function public.sat_student_answers(uuid) from public, anon, authenticated;

-- The student's overall ability (all skills), the starting point per skill.
create or replace function public.sat_overall_ability(p_student uuid)
returns float8 language sql stable set search_path = public as $$
  select coalesce(public.sat_ability(array_agg(z.ok), array_agg(z.b), array_agg(z.c),
                                     array_agg(power(0.9, z.rk)::float8), 0, 1), 0)
    from (select x.ok, x.b, x.c, dense_rank() over (order by x.day desc) - 1 as rk
            from public.sat_student_answers(p_student) x) z;
$$;
revoke execute on function public.sat_overall_ability(uuid) from public, anon, authenticated;

create or replace function public.refresh_skill_stats(p_student uuid)
returns void language plpgsql security definer set search_path = public as $$
declare mu float8;
begin
  delete from public.skill_stats where student_id = p_student;
  -- the student may be being deleted (their attempts go with them)
  if not exists (select 1 from public.profiles where id = p_student and role = 'student') then
    return;
  end if;
  mu := public.sat_overall_ability(p_student);
  insert into public.skill_stats (student_id, skill, answered, correct, mastery, ability, sessions, avg_seconds, last_at)
  select p_student, z.skill, z.n, z.k,
         round((1 / (1 + exp(-z.th)))::numeric, 3), round(z.th::numeric, 3),
         z.sess, round(z.av, 1), z.la
    from (select y.skill, count(*) as n, count(*) filter (where y.ok) as k,
                 public.sat_ability(array_agg(y.ok), array_agg(y.b), array_agg(y.c),
                                    array_agg(power(0.9, y.rk)::float8), mu, 1) as th,
                 count(distinct y.day) as sess, avg(y.secs) as av, max(y.created_at) as la
            from (select x.*, dense_rank() over (partition by x.skill order by x.day desc) - 1 as rk
                    from public.sat_student_answers(p_student) x) y
           group by y.skill) z;
end $$;
revoke execute on function public.refresh_skill_stats(uuid) from public, anon, authenticated;

-- Only the student's own tutor reads skill_stats now (not the student).
drop policy if exists skill_stats_read on public.skill_stats;
create policy skill_stats_read on public.skill_stats for select to authenticated
  using (public.is_my_student(student_id));

-- ---------------------------------------------------------------------
-- 3. The suggestions log accepts reviews
-- ---------------------------------------------------------------------
alter table public.suggestions drop constraint if exists suggestions_source_check;
alter table public.suggestions add constraint suggestions_source_check
  check (source in ('auto', 'tutor', 'new', 'review'));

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
  if p_source not in ('auto', 'tutor', 'new', 'review') then raise exception 'Bad source.'; end if;
  if p_skill is null or not exists (select 1 from public.questions where skill = p_skill) then
    raise exception 'Unknown skill.';
  end if;
  if (select count(*) from public.suggestions where student_id = uid and shown_on = current_date) >= 20 then
    raise exception 'Too many suggestions today.';
  end if;
  insert into public.suggestions (student_id, skill, source, mastery)
  values (uid, p_skill, p_source,
          (select s.mastery from public.skill_stats s where s.student_id = uid and s.skill = p_skill))
  on conflict (student_id, shown_on, skill) do update set shown_at = now(), source = excluded.source
  returning id into sid;
  return sid;
end $$;
revoke execute on function public.log_suggestion(text, text) from public, anon;
grant execute on function public.log_suggestion(text, text) to authenticated;

-- ---------------------------------------------------------------------
-- 4. The choice. Pure: everything comes in as arguments (and skill_info).
--    p_stats: [{skill, p, answered, last_at}]   p_open: {skill: questions open}
--    p_log:   [{skill, source, shown_at, mastery, submitted, ratio}]
--    p_prior: chance of a Medium question for a skill not practised yet
-- ---------------------------------------------------------------------
create or replace function public.sat_pick_suggestion(
  p_stats jsonb, p_open jsonb, p_pinned text, p_log jsonb, p_prior float8, p_now timestamptz)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  v_lost   text[];
  v_stuck  text[];
  v_cool   text;
  c_skill  text; c_n int; c_first float8; c_last timestamptz;
  v_main   text;
  v_kind   text;
  v_rev    text;
  v_slot   boolean;
  v_pre    text;
  v_skill  text;
  v_p      float8;
  v_praise text;
begin
  -- b. lost skills
  select coalesce(array_agg(s.skill order by s.skill), '{}') into v_lost
    from jsonb_to_recordset(coalesce(p_stats, '[]')) as s(skill text, p float8, answered int, last_at timestamptz)
   where s.p < 0.30 and s.answered >= 6;

  -- e. no progress after 3+ submitted suggestions
  select coalesce(array_agg(x.skill order by x.skill), '{}') into v_stuck
    from (select l.skill, count(*) as n, (array_agg(l.mastery order by l.shown_at))[1] as first_m
            from jsonb_to_recordset(coalesce(p_log, '[]')) as l(skill text, source text, shown_at timestamptz, mastery float8, submitted boolean, ratio float8) where l.submitted group by l.skill) x
    join jsonb_to_recordset(coalesce(p_stats, '[]')) as s(skill text, p float8, answered int, last_at timestamptz) on s.skill = x.skill
   where x.n >= 3 and s.p - coalesce(x.first_m, s.p) < 0.05;

  -- e. cooldown: last 2 submitted suggestions on one skill, latest < 2 days, little gain
  select min(z.skill), count(distinct z.skill)::int + 10 * (count(*)::int - 2),
         (array_agg(z.mastery order by z.shown_at))[1], max(z.shown_at)
    into c_skill, c_n, c_first, c_last
    from (select l.* from jsonb_to_recordset(coalesce(p_log, '[]')) as l(skill text, source text, shown_at timestamptz, mastery float8, submitted boolean, ratio float8) where l.submitted order by l.shown_at desc limit 2) z;
  if c_n = 1 and c_last > p_now - interval '2 days'
     and coalesce((select s.p from jsonb_to_recordset(coalesce(p_stats, '[]')) as s(skill text, p float8, answered int, last_at timestamptz) where s.skill = c_skill), 0) - coalesce(c_first, 0) < 0.05 then
    v_cool := c_skill;
  end if;

  -- f. a review is allowed if none of the last 3 submitted suggestions was one
  select not coalesce(bool_or(z.source = 'review'), false) into v_slot
    from (select l.source from jsonb_to_recordset(coalesce(p_log, '[]')) as l(skill text, source text, shown_at timestamptz, mastery float8, submitted boolean, ratio float8) where l.submitted order by l.shown_at desc limit 3) z;

  if p_pinned is not null and exists (select 1 from (select key as skill, value::int as n from jsonb_each_text(coalesce(p_open, '{}')) where value::int >= 3) o where o.skill = p_pinned) then
    -- a. pinned by the tutor
    v_skill := p_pinned; v_kind := 'tutor';
  else
    -- c. most SAT points to gain: weight x p x (1 - p), p under 80%
    select o.skill into v_main
      from (select key as skill, value::int as n from jsonb_each_text(coalesce(p_open, '{}')) where value::int >= 3) o
      left join jsonb_to_recordset(coalesce(p_stats, '[]')) as s(skill text, p float8, answered int, last_at timestamptz) on s.skill = o.skill
      left join public.skill_info i on i.skill = o.skill
     where not (o.skill = any (v_lost)) and o.skill is distinct from v_cool
       and coalesce(s.p, p_prior) < 0.80
     order by coalesce(i.weight, 0.03) * coalesce(s.p, p_prior) * (1 - coalesce(s.p, p_prior)) desc, o.skill
     limit 1;
    -- d. prerequisites first (up to 3 steps back)
    for step in 1..3 loop
      exit when v_main is null;
      v_pre := null;
      select pr.pre into v_pre
        from public.skill_info i
        cross join lateral unnest(i.prereq) as pr(pre)
        join (select key as skill, value::int as n from jsonb_each_text(coalesce(p_open, '{}')) where value::int >= 3) o on o.skill = pr.pre
        left join jsonb_to_recordset(coalesce(p_stats, '[]')) as s(skill text, p float8, answered int, last_at timestamptz) on s.skill = pr.pre
       where i.skill = v_main and not (pr.pre = any (v_lost)) and pr.pre is distinct from v_cool
         and coalesce(s.p, 0) < 0.60
       order by pr.pre limit 1;
      exit when v_pre is null;
      v_main := v_pre;
    end loop;
    -- f. spaced review: 80%+, not practised for 21 days x 2^(good reviews)
    select s.skill into v_rev
      from jsonb_to_recordset(coalesce(p_stats, '[]')) as s(skill text, p float8, answered int, last_at timestamptz)
      join (select key as skill, value::int as n from jsonb_each_text(coalesce(p_open, '{}')) where value::int >= 3) o on o.skill = s.skill
     where s.p >= 0.80 and s.answered >= 3 and s.skill is distinct from v_cool
       and s.last_at < p_now - interval '21 days' * power(2, (
             select count(*) from jsonb_to_recordset(coalesce(p_log, '[]')) as l(skill text, source text, shown_at timestamptz, mastery float8, submitted boolean, ratio float8)
              where l.skill = s.skill and l.source = 'review' and l.submitted and l.ratio >= 0.8))
     order by s.last_at, s.skill limit 1;
    if v_rev is not null and (v_slot or v_main is null) then
      v_skill := v_rev; v_kind := 'review';
    elsif v_main is not null then
      v_skill := v_main;
      v_kind := case when exists (select 1 from jsonb_to_recordset(coalesce(p_stats, '[]')) as s(skill text, p float8, answered int, last_at timestamptz) where s.skill = v_main) then 'auto' else 'new' end;
    end if;
  end if;

  if v_skill is null then
    return jsonb_build_object('skill', null, 'lost', to_jsonb(v_lost), 'stuck', to_jsonb(v_stuck));
  end if;
  select s.p into v_p from jsonb_to_recordset(coalesce(p_stats, '[]')) as s(skill text, p float8, answered int, last_at timestamptz) where s.skill = v_skill;
  v_p := coalesce(v_p, p_prior);
  select s.skill into v_praise from jsonb_to_recordset(coalesce(p_stats, '[]')) as s(skill text, p float8, answered int, last_at timestamptz)
   where s.answered >= 3 and s.p >= 0.70 and s.skill <> v_skill
   order by s.p desc, s.last_at desc limit 1;
  return jsonb_build_object(
    'skill', v_skill, 'kind', v_kind,
    'level', case when v_p < 0.5 then 0 when v_p < 0.75 then 1 else 2 end,
    'n', case when v_kind = 'review' then 5 else 10 end,
    'praise', case when v_kind = 'review' then v_skill else v_praise end,
    'lost', to_jsonb(v_lost), 'stuck', to_jsonb(v_stuck));
end $$;
revoke execute on function public.sat_pick_suggestion(jsonb, jsonb, text, jsonb, float8, timestamptz) from public, anon;
grant execute on function public.sat_pick_suggestion(jsonb, jsonb, text, jsonb, float8, timestamptz) to authenticated;

-- Gathers one student's data and asks sat_pick_suggestion. Internal.
create or replace function public.suggestion_for(p_student uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  prof public.profiles;
  v_open jsonb; v_stats jsonb; v_log jsonb;
begin
  select * into prof from public.profiles where id = p_student and role = 'student';
  if not found then return null; end if;
  if prof.suggest_on is false then return jsonb_build_object('off', true); end if;
  select jsonb_object_agg(o.skill, o.n) into v_open
    from (select q.skill, count(distinct q.id) as n
            from public.access a
            join public.quizzes z on z.id = a.quiz_id
            join public.questions q on q.id = any (z.question_ids)
           where a.student_id = p_student
           group by q.skill) o;
  select jsonb_agg(jsonb_build_object('skill', s.skill, 'p', s.mastery, 'answered', s.answered, 'last_at', s.last_at))
    into v_stats from public.skill_stats s where s.student_id = p_student;
  select jsonb_agg(jsonb_build_object('skill', s.skill, 'source', s.source, 'shown_at', s.shown_at,
                                      'mastery', s.mastery, 'submitted', s.attempt_id is not null,
                                      'ratio', a.score::float8 / nullif(a.total, 0)))
    into v_log
    from public.suggestions s left join public.attempts a on a.id = s.attempt_id
   where s.student_id = p_student;
  return public.sat_pick_suggestion(v_stats, v_open, prof.suggest_skill, v_log,
                                    1 / (1 + exp(-public.sat_overall_ability(p_student))), now());
end $$;
revoke execute on function public.suggestion_for(uuid) from public, anon, authenticated;

-- For the student: the skill, its kind, a level, a number of questions, a
-- skill to praise. No score, no list of weak skills.
create or replace function public.my_suggestion()
returns jsonb language plpgsql security definer set search_path = public as $$
declare r jsonb;
begin
  if auth.uid() is null then raise exception 'Sign in first.'; end if;
  r := public.suggestion_for(auth.uid());
  if r is null or r ->> 'skill' is null then return null; end if;
  return jsonb_build_object('skill', r -> 'skill', 'kind', r -> 'kind', 'level', r -> 'level',
                            'n', r -> 'n', 'praise', r -> 'praise');
end $$;
revoke execute on function public.my_suggestion() from public, anon;
grant execute on function public.my_suggestion() to authenticated;

-- For the student's own tutor: everything, with the lost and stuck skills.
create or replace function public.tutor_suggestion(p_student uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.is_my_student(p_student) then raise exception 'Élève introuvable'; end if;
  return public.suggestion_for(p_student);
end $$;
revoke execute on function public.tutor_suggestion(uuid) from public, anon;
grant execute on function public.tutor_suggestion(uuid) to authenticated;

-- Recalculate every student's levels with the new formula.
do $$
declare s uuid;
begin
  for s in select id from public.profiles where role = 'student' loop
    perform public.refresh_skill_stats(s);
  end loop;
end $$;

commit;
