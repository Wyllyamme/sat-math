-- STEP 6 OF 10: run the files in supabase/setup/ in number order, 01 to 10,
-- then 99_check_rules.sql. Works on an empty project and on an existing one;
-- safe to run again. Answers hidden from students, grading in the database.
--
-- 09_multi_tutor.sql later replaces attempt_solutions() (each tutor: own students only).
--
-- Needs the matching app.js:
-- the old app.js reads answers from public.questions and breaks once they move.
--
-- What it does:
--   1. Moves correct, answer, steps, tip and methods out of public.questions
--      into public.question_keys, which only the tutor can read. Existing data
--      is copied first and checked before the old columns are dropped.
--   2. Grades quizzes in the database (submit_attempt), so the browser never
--      needs the answers before submission. Students can no longer insert
--      attempts directly (that also stops faked scores).
--   3. Stores per-question results in attempts.results, filled in for old
--      attempts too, so review pages and "My mistakes" work without answers.
--   4. attempt_solutions(id): solutions only for the questions of an attempt
--      that belongs to the caller (the tutor: any attempt).

begin;

-- ---------------------------------------------------------------------
-- 1. Answer keys, tutor only
-- ---------------------------------------------------------------------
create table if not exists public.question_keys (
  question_id bigint primary key references public.questions(id) on delete cascade,
  correct     int,                              -- mcq: index of the right choice
  answer      text,                             -- spr: accepted answers, ";"-separated
  steps       jsonb not null default '[]'::jsonb,
  tip         text  not null default '',
  methods     jsonb
);
alter table public.question_keys enable row level security;
revoke all on public.question_keys from anon;
grant select, insert, update, delete on public.question_keys to authenticated;
drop policy if exists question_keys_tutor on public.question_keys;
create policy question_keys_tutor on public.question_keys for all to authenticated
  using (public.is_tutor()) with check (public.is_tutor());

-- Copy existing answers, then drop the old columns (only if they still exist).
do $$
begin
  if exists (select 1 from information_schema.columns
              where table_schema = 'public' and table_name = 'questions' and column_name = 'correct') then
    execute $q$
      insert into public.question_keys (question_id, correct, answer, steps, tip, methods)
      select id, correct, answer, coalesce(steps, '[]'::jsonb), coalesce(tip, ''), methods
        from public.questions
      on conflict (question_id) do update
        set correct = excluded.correct, answer = excluded.answer, steps = excluded.steps,
            tip = excluded.tip, methods = excluded.methods
    $q$;
    if exists (select 1 from public.questions q
                where not exists (select 1 from public.question_keys k where k.question_id = q.id)) then
      raise exception 'Copy incomplete: nothing was changed.';
    end if;
  end if;
end $$;

-- Always drop, also when a re-run of 02_extra_columns.sql has added an empty
-- methods column again (its data is already in question_keys).
alter table public.questions
  drop column if exists correct,
  drop column if exists answer,
  drop column if exists steps,
  drop column if exists tip,
  drop column if exists methods;

-- ---------------------------------------------------------------------
-- 2. Grading: an exact copy of toNum(), sprMatch(), sprCorrect() and
--    isRight() in app.js. Numbers are double precision (float8), like
--    JavaScript, so results match even at the rounding tolerance.
--    [0-9] instead of \d, because Postgres' \d can match non-ASCII digits.
--    Overflow gives +-Infinity and underflow 0, as in JavaScript, instead of
--    an error. scripts/test-submit-attempt.mjs compares both, case by case.
-- ---------------------------------------------------------------------

-- An earlier draft returned numeric; a return type cannot be changed in place.
drop function if exists public.sat_to_num(text);

-- parseFloat() of an already validated decimal string
create or replace function public.sat_f8(s text)
returns double precision language plpgsql immutable set search_path = public as $$
begin
  return s::float8;
exception when others then
  if s ~ '^-?0*\.' or s ~ '^-?0+$' then return 0; end if;               -- underflow -> 0
  return case when left(s, 1) = '-' then '-Infinity' else 'Infinity' end::float8;
end $$;

-- a / b with JavaScript's overflow and underflow
create or replace function public.sat_div(a double precision, b double precision)
returns double precision language plpgsql immutable set search_path = public as $$
begin
  return a / b;
exception when others then
  if abs(a) < abs(b) then return 0; end if;
  return case when (a < 0) <> (b < 0) then '-Infinity' else 'Infinity' end::float8;
end $$;

-- toNum()
create or replace function public.sat_to_num(v text)
returns double precision language plpgsql immutable set search_path = public as $$
declare
  t text := regexp_replace(coalesce(v, ''), '\s+', '', 'g');
  m text[];
  d double precision;
begin
  if t ~ '^-?[0-9]{1,3}(,[0-9]{3})+(\.[0-9]+)?$' then t := replace(t, ',', ''); end if;  -- 2,048 -> 2048
  t := regexp_replace(t, ',', '.');                                                       -- first comma only
  if t = '' then return null; end if;
  m := regexp_match(t, '^(-?[0-9]*\.?[0-9]+)/(-?[0-9]*\.?[0-9]+)$');
  if m is not null then
    d := public.sat_f8(m[2]);
    if d = 0 then return null; end if;
    return public.sat_div(public.sat_f8(m[1]), d);
  end if;
  if t !~ '^-?[0-9]*\.?[0-9]+$' then return null; end if;
  return public.sat_f8(t);
end $$;

-- sprMatch()
create or replace function public.sat_spr_match(given text, answer text)
returns boolean language plpgsql immutable set search_path = public as $$
declare
  g  text := regexp_replace(coalesce(given, ''),  '^\s+|\s+$', '', 'g');
  a  text := regexp_replace(coalesce(answer, ''), '^\s+|\s+$', '', 'g');
  gn double precision; an double precision; dec int;
begin
  if g = '' then return false; end if;
  if lower(regexp_replace(g, '\s+', '', 'g')) = lower(regexp_replace(a, '\s+', '', 'g')) then return true; end if;
  gn := public.sat_to_num(g); an := public.sat_to_num(a);
  if gn is null or an is null then return false; end if;
  begin
    if abs(gn - an) < 1e-9 then return true; end if;
    -- SAT accepts a decimal that fills the grid, e.g. .3333 or .3334 for 1/3
    dec := coalesce(length((regexp_match(g, '\.([0-9]+)$'))[1]), 0);
    return dec >= 3 and abs(gn - an) < power(10::float8, -dec);
  exception when others then
    return false;              -- overflow: in JavaScript the difference is Infinity or NaN
  end;
end $$;

-- sprCorrect(): several accepted answers separated by ";"
create or replace function public.sat_spr_correct(given text, answer text)
returns boolean language plpgsql immutable set search_path = public as $$
declare a text;
begin
  foreach a in array string_to_array(coalesce(answer, ''), ';') loop
    a := regexp_replace(a, '^\s+|\s+$', '', 'g');
    if a <> '' and public.sat_spr_match(given, a) then return true; end if;
  end loop;
  return false;
end $$;

-- Number() for an answer to a multiple-choice question (numbers, numeric
-- strings, '' = 0, booleans; anything else is NaN, so never right)
create or replace function public.sat_js_number(given jsonb)
returns double precision language plpgsql immutable set search_path = public as $$
declare s text;
begin
  case jsonb_typeof(given)
    when 'number'  then return public.sat_f8(given #>> '{}');
    when 'boolean' then return case when given = 'true'::jsonb then 1 else 0 end;
    when 'string'  then
      s := regexp_replace(given #>> '{}', '^\s+|\s+$', '', 'g');
      if s = '' then return 0; end if;
      if s ~ '^[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?$' then
        begin return s::float8;
        exception when others then
          return case when s ~ '[eE]-' then 0 when left(s, 1) = '-' then '-Infinity' else 'Infinity' end::float8;
        end;
      end if;
      if s in ('Infinity', '+Infinity') then return 'Infinity'::float8; end if;
      if s = '-Infinity' then return '-Infinity'::float8; end if;
      return 'NaN'::float8;
    else return 'NaN'::float8;
  end case;
end $$;

-- isRight(): an absent or null answer is never right
create or replace function public.sat_is_right(qtype text, correct int, answer text, given jsonb)
returns boolean language plpgsql immutable set search_path = public as $$
declare n double precision;
begin
  if given is null or jsonb_typeof(given) = 'null' then return false; end if;
  if qtype = 'mcq' then
    n := public.sat_js_number(given);
    return correct is not null and n <> 'NaN'::float8 and n = correct;
  end if;
  return public.sat_spr_correct(given #>> '{}', answer);
end $$;

-- Pure functions, no data: signed-in users may call them (the tests do).
revoke all on function public.sat_f8(text), public.sat_div(double precision, double precision),
  public.sat_to_num(text), public.sat_spr_match(text, text), public.sat_spr_correct(text, text),
  public.sat_js_number(jsonb), public.sat_is_right(text, int, text, jsonb) from public, anon;
grant execute on function public.sat_f8(text), public.sat_div(double precision, double precision),
  public.sat_to_num(text), public.sat_spr_match(text, text), public.sat_spr_correct(text, text),
  public.sat_js_number(jsonb), public.sat_is_right(text, int, text, jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 3. Per-question results on attempts (filled in for old attempts)
-- ---------------------------------------------------------------------
alter table public.attempts add column if not exists results jsonb;

update public.attempts a
   set results = coalesce((
         select jsonb_object_agg(x::text, public.sat_is_right(q.type, k.correct, k.answer, a.answers -> x::text))
           from unnest(a.question_ids) x
           join public.questions q on q.id = x
           left join public.question_keys k on k.question_id = x), '{}'::jsonb)
 where a.results is null;

-- Students no longer insert attempts themselves: submit_attempt does it.
drop policy if exists attempts_insert on public.attempts;

-- ---------------------------------------------------------------------
-- 4. Solutions of one attempt, for its owner (or the tutor)
-- ---------------------------------------------------------------------
create or replace function public.attempt_solutions(p_attempt_id bigint)
returns table (question_id bigint, correct int, answer text, steps jsonb, tip text, methods jsonb)
language sql stable security definer set search_path = public as $$
  select k.question_id, k.correct, k.answer, k.steps, k.tip, k.methods
    from public.attempts a
    join public.question_keys k on k.question_id = any (a.question_ids)
   where a.id = p_attempt_id
     and (a.student_id = auth.uid() or public.is_tutor());
$$;
revoke all on function public.attempt_solutions(bigint) from public, anon;
grant execute on function public.attempt_solutions(bigint) to authenticated;

-- ---------------------------------------------------------------------
-- 5. Submit: check, grade, save, return the attempt and its solutions.
--    Receives a quiz ID and/or question IDs, answers, flags and timed.
--    The score is always computed here: there is no way to send one.
--    Limits: answers and flags keep only the attempt's own questions,
--    answers at most 32 kB and flags 8 kB, at most 20 attempts per student
--    in 10 minutes.
-- ---------------------------------------------------------------------
create or replace function public.submit_attempt(
  p_quiz_id bigint, p_title text, p_question_ids bigint[],
  p_answers jsonb, p_flags jsonb, p_timed boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  ids bigint[] := p_question_ids;
  n   int;
  res jsonb := '{}'::jsonb;
  sc  int := 0;
  ok  boolean;
  r   record;
  att public.attempts;
begin
  if uid is null then raise exception 'Sign in first.'; end if;
  -- Only a quiz ID given: take that quiz's questions.
  if coalesce(cardinality(ids), 0) = 0 and p_quiz_id is not null then
    select z.question_ids into ids from public.quizzes z where z.id = p_quiz_id;
  end if;
  n := coalesce(cardinality(ids), 0);
  if n = 0 or n > 200 then raise exception 'An attempt needs 1 to 200 questions.'; end if;
  if (select count(distinct x) from unnest(ids) x) <> n then
    raise exception 'The same question appears twice.';
  end if;
  if p_answers is not null and jsonb_typeof(p_answers) <> 'object' then raise exception 'Bad answers.'; end if;
  if p_flags   is not null and jsonb_typeof(p_flags)   <> 'object' then raise exception 'Bad flags.';   end if;
  if octet_length(coalesce(p_answers, '{}'::jsonb)::text) > 32768 then raise exception 'Answers are too long.'; end if;
  if octet_length(coalesce(p_flags,   '{}'::jsonb)::text) > 8192  then raise exception 'Too many flags.'; end if;
  if (select count(*) from public.attempts
       where student_id = uid and created_at > now() - interval '10 minutes') >= 20 then
    raise exception 'Too many submissions in a short time. Wait a few minutes and try again.';
  end if;
  -- Keep only answers and flags for this attempt's questions.
  p_answers := coalesce((select jsonb_object_agg(e.key, e.value) from jsonb_each(coalesce(p_answers, '{}'::jsonb)) e
                          where e.key in (select x::text from unnest(ids) x)), '{}'::jsonb);
  p_flags   := coalesce((select jsonb_object_agg(e.key, e.value) from jsonb_each(coalesce(p_flags, '{}'::jsonb)) e
                          where e.key in (select x::text from unnest(ids) x)), '{}'::jsonb);

  -- Every question must belong to a quiz opened for this student.
  if exists (
    select 1 from unnest(ids) x
     where not exists (
       select 1 from public.access a join public.quizzes z on z.id = a.quiz_id
        where a.student_id = uid and x = any (z.question_ids))) then
    raise exception 'Some of these questions are not open to you any more. Ask your tutor.';
  end if;
  if p_quiz_id is not null
     and not exists (select 1 from public.access where student_id = uid and quiz_id = p_quiz_id) then
    raise exception 'This quiz is not open to you any more. Ask your tutor.';
  end if;

  for r in
    select q.id, q.type, k.correct, k.answer
      from unnest(ids) x
      join public.questions q on q.id = x
      left join public.question_keys k on k.question_id = q.id
  loop
    ok  := public.sat_is_right(r.type, r.correct, r.answer, p_answers -> r.id::text);
    res := res || jsonb_build_object(r.id::text, ok);
    if ok then sc := sc + 1; end if;
  end loop;

  insert into public.attempts (student_id, quiz_id, title, question_ids, answers, flags,
                               score, total, timed, results)
  values (uid, p_quiz_id, left(coalesce(nullif(p_title, ''), 'Quiz'), 200), ids,
          coalesce(p_answers, '{}'::jsonb), coalesce(p_flags, '{}'::jsonb),
          sc, n, coalesce(p_timed, false), res)
  returning * into att;

  return jsonb_build_object(
    'attempt',   to_jsonb(att),
    'solutions', coalesce((select jsonb_agg(to_jsonb(s)) from public.attempt_solutions(att.id) s), '[]'::jsonb));
end $$;
revoke all on function public.submit_attempt(bigint, text, bigint[], jsonb, jsonb, boolean) from public, anon;
grant execute on function public.submit_attempt(bigint, text, bigint[], jsonb, jsonb, boolean) to authenticated;

commit;
