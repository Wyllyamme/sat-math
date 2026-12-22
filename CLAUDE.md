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
7. **Never run SQL yourself.** Write it to a file in `supabase/` and let William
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
- `supabase/schema.sql`: tables and access rules
- `supabase/dev_migration.sql`: extra columns for the test project
- `supabase/2026-12-22_close_public_signup.sql`: closes public sign-up (re-run after `schema.sql`)
- `supabase/2026-12-22_service_role_grants.sql`: lets the Edge Function read `profiles`
- `supabase/functions/create-student/`: Edge Function that creates students
- `supabase/2026-12-22_password_min_10.sql`: 10-character minimum for password resets
- `wordlist.js`: 1,295 EFF words for generated passwords (`genPw()`)
- `supabase/2026-12-22_hardening.sql`: role changes blocked, function permissions,
  access rules for signed-in users only
- `supabase/config.toml`: Supabase settings pushed with `npx supabase config push`
  (only the declared ones: minimum password length 10)
- `scripts/test-security.mjs`: tests for the security-review fixes
- SQL order on a new project: `schema.sql`, `dev_migration.sql`,
  `2026-12-22_close_public_signup.sql`, `2026-12-22_service_role_grants.sql`,
  `2026-12-22_figures_storage.sql`, `2026-12-22_hide_answers.sql`,
  `2026-12-22_password_min_10.sql`, `2026-12-22_hardening.sql`; then
  `check_live_rules.sql` must show no failed row. Re-running any of them is safe
- `docs/security-review.md`: who can do what, findings by severity
- `supabase/check_live_rules.sql`: read-only check that a project's rules match the
  files; update it whenever a SQL file changes the rules
- `scripts/seed-test-data.mjs`: original test questions, three `[Test]` quizzes and
  `test-student` (test project only; its password comes from `STUDENT_PASSWORD`)
- `supabase/2026-12-22_hide_answers.sql`: answers and solutions in `question_keys`
  (tutor only), grading in the database (`submit_attempt`), solutions after
  submission (`attempt_solutions`). Re-run after `schema.sql` or
  `dev_migration.sql`, which would undo parts of it
- `scripts/test-hidden-answers.mjs`: proves a student cannot read answers before
  submitting (test project only)
- `scripts/test-submit-attempt.mjs`: grading and `submit_attempt` tests; compares
  the database's grading with `toNum()`/`sprCorrect()` in `app.js`. If you change
  either one, change the other (`sat_*` functions) and run this test
- `scripts/test-create-student.mjs`: tests for that function (test project only)
- Question images: private Storage bucket `figures`, read through short-lived
  signed URLs (`signFigs()` / `loadFigs()` in `app.js`). Access rules in
  `supabase/2026-12-22_figures_storage.sql`: tutor sees all, a student only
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
- Put each database change in a new file, `supabase/YYYY-MM-DD_name.sql`, and
  never delete columns or data without asking.
- Work and commit on `main` of William's fork. Never push to `thomas`.
