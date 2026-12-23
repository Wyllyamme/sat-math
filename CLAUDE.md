# sat-math: development copy

SAT Math practice site for a tutor and their students. This is William's
development copy. The original belongs to Thomas and is **live with real students**.

## Hard rules

1. **Never contact the live database.** Its Supabase project ID is
   `ewsgzxjwaeglswioqhiu`. No reads, writes, tests, SQL, API calls or MCP tools.
2. **Never open or test on the live site** (`fraisecorleone3.github.io`).
3. **Never push to the `thomas` remote** or re-enable its push address.
   Push only to `origin` (William's fork).
4. **Never put the live URL or key in any file.** After merging from `thomas`,
   keep our version of `config.js`.
5. **Never disable, edit or work around** `scripts/check-safe.sh`,
   `scripts/claude-guard.sh`, `.githooks/` or `.claude/settings.json`.
   If one blocks you, stop and tell William.
6. **Never use a `service_role` or secret key** in this repo.
7. **Never run SQL yourself.** Write it to a file in `supabase/setup/` and let William
   run it in his own test project.
8. Use made-up students only. Never copy real student data.
9. Do not read, copy, rewrite or generate from College Board questions or the
   images that were in `figures/` (removed, but still in git history: never
   restore or open them). New questions and images must be original.

If you are unsure which database something uses, stop and ask.

## Before running the site

```bash
bash scripts/check-safe.sh
python -m http.server 8000
```

Continue only if the first command says `SAFE`. Then open http://localhost:8000

## Project

- Plain HTML, CSS and JavaScript. No build step or framework.
- `index.html`: page and styles
- `app.js`: all app logic (login, quizzes, tutor admin, question import)
- `config.js`: Supabase URL and public key, **test project only**
- `GUIDE.md`: setting up a new project from zero, for non-developers
- `BACKUP.md`: weekly database and image backups, where to keep them, restore
  test checklist. Backups hold minors' data: **never** put one in this repo,
  never read or open a real backup, never restore one into a project you use
- `docs/GO-LIVE-COMMANDS.md`: the exact commands William runs himself to go
  live (never run by the assistant). Keep it in step with `PRODUCTION-SETUP.md`
- `scripts/upload-figure-packs.mjs`: moves images from Thomas's old JSON packs
  into the bucket. Runs only in Thomas's repo; never run it here or open the packs
- `supabase/extras/production_inventory.sql`, `missing_images.sql`: read-only
- `supabase/extras/backup_counts.sql`: read-only row counts to compare a
  backup with its restore
- `docs/PRODUCTION-SETUP.md`: how Thomas (or his agent) puts this version into
  production, step by step, with a change log. **Keep it current** (see below)
- `supabase/setup/`: **every** database change, run in number order (01 to 12)
  on an empty or existing project, each safe to re-run:
  - `01_tables_and_rules.sql`: tables, first access rules, helper functions
    (creates only what is missing: never downgrades the later files)
  - `02_extra_columns.sql`: columns app.js needs; stands in for Thomas's
    `migration_2026_10.sql`, which is not in the repo
  - `03_close_public_signup.sql`: closes public sign-up (`signup_tickets`,
    first-tutor-only, `settings.tutor_created`)
  - `04_service_role_grants.sql`: lets the Edge Function read `profiles`
  - `05_figures_storage.sql`: private image bucket
  - `06_hide_answers.sql`: answers and solutions in `question_keys` (tutor
    only), grading in the database (`submit_attempt`, with size and rate
    limits), solutions after submission (`attempt_solutions`)
  - `07_password_min_10.sql`: 10-character minimum for password resets,
    signs the student out everywhere
  - `08_hardening.sql`: role changes blocked, function permissions, access
    rules for signed-in users only
  - `09_multi_tutor.sql`: several tutors; `profiles.tutor_id`, each tutor sees
    and manages only their own students (`is_my_student()`); questions,
    quizzes, answers, images and settings stay shared. It holds the final
    versions of `handle_new_user`, `set_student_password`, `delete_student`
    and `attempt_solutions`: change them there, not in 01/03/06/07
  - `10_suggestions.sql`: "we suggest you work on this". `skill_stats`
    (mastery per student and skill, recalculated by a trigger on `attempts`;
    the formula lives only there, `app.js` just reads it), `attempts.times`
    (`save_attempt_times`), `profiles.suggest_on`/`suggest_skill` (tutor
    controls), `suggestions` log. Read-only for students and tutors. The
    setup loop pattern is `supabase/setup/[01]*.sql` (`0*` misses 10)
  - `11_my_tutor_name.sql`: `my_tutor_name()`, the student's own tutor's
    name for the site's texts (`TUTOR` in `app.js`; `TUTOR_NAME` in
    `config.js` is only the fallback)
  - `12_suggestions_v2.sql`: suggestions v2. Skill level by item response
    theory (`sat_ability`, 0.9 per earlier day, guessing 0.25 on 4-choice),
    choice in the database (`sat_pick_suggestion`: pinned, lost under 30%
    after 6+, SAT weights and prerequisites in `skill_info`, cooldown, spaced
    review). Students get only `my_suggestion()` (no score) and can no longer
    read `skill_stats`; tutors get `tutor_suggestion()`. Holds the final
    `refresh_skill_stats` and `log_suggestion`: change them there, not in 10.
    `SUG_LOST`/`SUG_LOST_N` in `app.js` must match it
  - `99_check_rules.sql`: read-only check that a project's rules match the
    files: every row must say `ok = true`. Update it whenever a file changes
    the rules
- `supabase/extras/make_tutor.sql`: make an account a tutor, or move a student
  to another tutor (SQL Editor, project owner only)
- `scripts/test-suggestions.mjs`: mastery formula, time per question, the
  tutor's suggestion controls and who can read or write what (test project only)
- `scripts/test-multi-tutor.mjs`: two test tutors cannot see or touch each
  other's students (test project only)
- `supabase/extras/import_keep_ids.sql`: optional, only for importing tables
  by CSV with their original ids
- `supabase/functions/create-student/`: Edge Function that creates students
- `supabase/config.toml`: Supabase settings pushed with `npx supabase config push`
  (only the declared ones: minimum password length 10, email confirmation off)
- `wordlist.js`: 1,295 EFF words for generated passwords (`genPw()`)
- `docs/security-review.md`: who can do what, findings by severity
- `scripts/test-security.mjs`: tests for the security-review fixes
- `scripts/seed-test-data.mjs`: original test questions, three `[Test]` quizzes and
  `test-student` (test project only; its password comes from `STUDENT_PASSWORD`)
- `scripts/test-hidden-answers.mjs`: proves a student cannot read answers before
  submitting (test project only)
- `scripts/test-submit-attempt.mjs`: grading and `submit_attempt` tests; compares
  the database's grading with `toNum()`/`sprCorrect()` in `app.js`. If you change
  either one, change the other (`sat_*` functions) and run this test
- `scripts/test-create-student.mjs`: tests for that function (test project only)
- Question images: private Storage bucket `figures`, read through short-lived
  signed URLs (`signFigs()` / `loadFigs()` in `app.js`). Access rules in
  `supabase/setup/05_figures_storage.sql`: tutor sees all, a student only
  images of quizzes opened for them. Never make the bucket public.
- `docs/for-thomas-remove-figures-from-history.md`: steps for Thomas only;
  never rewrite history or touch his repo yourself

## Answers stay hidden from students

Never send `correct`, `answer`, `steps`, `tip` or `methods` to a student's
browser before they submit. They live only in `question_keys` (tutor only).
Students submit through `submit_attempt`, which grades in the database; review
pages get solutions from `attempt_solutions`. Use `attemptOk()` in `app.js`, not
`isRight()`, for a student's results. Never add a policy that lets students read
`question_keys` or insert into `attempts` directly.

## Passwords

At least 10 characters wherever a password is set (`PW_MIN` in `app.js`, the
create-student function, `set_student_password`). Generated passwords use
`crypto.getRandomValues`, never `Math.random`. Never log, print, save or commit
a password, including test passwords: scripts read them from environment
variables.

## Student accounts

Students are created only by the `create-student` Edge Function, never by
public `signUp`. Read `supabase/functions/create-student/README.md` before
touching account creation, deploying the function or changing sign-up
settings. Deploying and changing Supabase settings need William's OK, on his
test project only.

## Working style

- Make small changes and explain them in plain language.
- Keep row level security on for every table. Students may see only their own
  results and the quizzes opened for them.
- Put each database change in a new file in `supabase/setup/` with the next
  number (`09_name.sql`, ...). It must work on an empty project and on an
  existing one and be safe to re-run. Update `GUIDE.md` (step 2) and
  `99_check_rules.sql` with it. Never delete columns or data without asking.
- Work and commit on `main` of William's fork. Never push to `thomas`.
- **Every change that production needs goes into `docs/PRODUCTION-SETUP.md`
  in the same commit**: a new or changed file in `supabase/setup/`, the Edge
  Function, `supabase/config.toml` or a dashboard setting, a new file the site
  needs, a step Thomas must do by hand, or a change to which files he should
  take. Update the steps so they always describe the full procedure, add a
  dated entry at the top of its change log saying what production must do,
  and update "Last updated". Never write the live URL, key or project ID in
  it: use `<live-ref>`.
