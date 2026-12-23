# Security review of the SQL files

Date: 2026-12-22. Scope: every SQL file in `supabase/`, plus the
`create-student` Edge Function where it touches the database.

The tables below describe the rules **when all files have been run in order**:
`supabase/setup/01` to `08`. The test
project matches this, except `2026-12-22_password_min_10.sql`, which has not
been run there yet. The live project was not inspected (CLAUDE.md rule 1).
`supabase/setup/99_check_rules.sql` lets Thomas compare it with these files.

**Result:** no student can become a tutor or read another student's data
through the database rules. Two findings are **High**: re-running `schema.sql`
silently undoes the new protections, and the live project probably still runs
the old, weaker rules.

**File names.** The files have since moved to `supabase/setup/`; this review
uses the old names: `schema.sql` = `01_tables_and_rules.sql`,
`dev_migration.sql` = `02_extra_columns.sql`, `2026-12-22_close_public_signup`
= `03`, `_service_role_grants` = `04`, `_figures_storage` = `05`,
`_hide_answers` = `06`, `_password_min_10` = `07`, `_hardening` = `08`,
`check_live_rules.sql` = `99_check_rules.sql`.

## Status of the fixes (2026-12-22)

Findings 1 and 3 to 8 are fixed in the files and applied to the test project
`wasdzigsabcpgyqjubio`. There, the check (now `supabase/setup/99_check_rules.sql`) passes all 67
checks, also after re-running `schema.sql` and `dev_migration.sql` on purpose,
and the five test scripts pass. Finding 2 (the live project) needs Thomas.

| # | Fix | Where |
| --- | --- | --- |
| 1 | `schema.sql` only creates functions and access rules that are missing; re-running it no longer downgrades anything. `dev_migration.sql` no longer adds `methods` back. | `schema.sql`, `dev_migration.sql` |
| 3 | Through the API, a profile's role, id, username and created_at never change (trigger). The first-tutor sign-up closes for good once a tutor has existed (`settings.tutor_created`, which the API cannot turn off). | `2026-12-22_hardening.sql`, `2026-12-22_close_public_signup.sql` |
| 4 | `is_tutor`, `set_student_password`, `delete_student`: signed-in users only. Trigger functions: nobody. | `2026-12-22_hardening.sql` |
| 5 | `submit_attempt`: answers max 32 kB, flags 8 kB, only the attempt's own questions kept, max 20 attempts per student in 10 minutes. | `2026-12-22_hide_answers.sql` |
| 6 | A password reset deletes the student's sessions and refresh tokens. | `2026-12-22_password_min_10.sql` |
| 7 | Supabase's own minimum password length set to 10 (pushed with `npx supabase config push`). | `supabase/config.toml` |
| 8 | All access rules apply `to authenticated` only. | `schema.sql`, `2026-12-22_hardening.sql`, `2026-12-22_hide_answers.sql` |

Tests for these fixes: `scripts/test-security.mjs`.

The tables below already describe the fixed rules, except where a finding
says otherwise.

## Since then: suggestions version 2 (2026-12-23)

`supabase/setup/12_suggestions_v2.sql`: students can no longer read
`skill_stats` (tutor of the student only). They get `my_suggestion()`, which
returns only the skill, its kind, a target level, a number of questions and a
skill to praise. `tutor_suggestion()` checks `is_my_student`.
`suggestion_for`, `sat_student_answers` and `sat_overall_ability` cannot be
called through the API. `sat_ability` and `sat_pick_suggestion` are pure
calculations on their arguments (and the public `skill_info` weights),
callable by signed-in users for the tests; they read no student data.

## Since then: suggestions (2026-12-23)

`supabase/setup/10_suggestions.sql` adds `skill_stats` and `suggestions`:
readable by the student (own rows) and by their own tutor, writable by
nobody through the API (only the database's trigger and the functions
`save_attempt_times`, `log_suggestion`, `suggestion_event`, which act only on
the caller's own rows). `profiles.suggest_on` and `suggest_skill` follow the
existing profile rules (own tutor only). Time per question is saved once,
within 30 minutes, only for the attempt's questions, 0 to 7200 s. Tested by
`scripts/test-suggestions.mjs`.

## Since then: several tutors (2026-12-23)

`supabase/setup/09_multi_tutor.sql` narrows every "Tutor" cell below that
concerns students: a tutor now reads and manages **only their own students**
(`profiles.tutor_id`): their profiles, opened quizzes (`access`), results
(`attempts`), solutions (`attempt_solutions`), password resets and account
deletion. Questions, answer keys, images, quizzes and settings stay shared by
all tutors. `tutor_id`, like `role`, cannot be changed through the API.
Tested by `scripts/test-multi-tutor.mjs`.

## Who can do what

"Visitor" = signed out (public key only). "Student" and "tutor" = signed in.
"Change" = update. Nobody can do what is not listed.

| Data | Visitor | Student | Tutor |
| --- | --- | --- | --- |
| `profiles` | nothing | read own row | read all; change `name` and `mix_enabled` only (role, id, username: SQL Editor only) |
| `questions` (no answers) | nothing | read questions of quizzes opened for them | read, create, change, delete |
| `question_keys` (answers, solutions) | nothing | nothing (solutions only through `attempt_solutions`, after submitting) | read, create, change, delete |
| `quizzes` | nothing | read quizzes opened for them | read, create, change, delete |
| `access` (opened quizzes) | nothing | read own rows | read, create, change, delete |
| `attempts` | nothing | read own; create only through `submit_attempt` (graded in the database) | read all; delete. No change for anyone |
| `settings` | nothing | read | read, change (except `tutor_created`) |
| `signup_tickets` | nothing | nothing | nothing (service role only) |
| Storage bucket `figures` | nothing | read images used by their opened quizzes (signed URL, 5 min) | read, upload, replace, delete all |
| Accounts (`auth.users`) | create the **first** tutor only, while no tutor exists or ever existed | change own password (10+ in the site) and own metadata, which never changes the role | create students (function), reset student passwords, delete students |

## Functions

| Function | Runs as | Who can call it | Checks the caller |
| --- | --- | --- | --- |
| `is_tutor()` | definer | signed-in users | answers only for the caller |
| `tutor_exists()` | definer | visitors and users | returns yes/no only |
| `handle_new_user()` | definer | sign-up trigger only | ticket or first tutor; everyone else refused |
| `set_student_password(uuid, text)` | definer | signed-in users | tutor only; target must be a student; 10 to 72 characters; bcrypt hash; signs the student out |
| `delete_student(uuid)` | definer | signed-in users | tutor only; target must be a student |
| `can_read_figure(text)` | definer | signed-in users | tutor, or image used by the caller's opened quizzes |
| `attempt_solutions(bigint)` | definer | signed-in users | attempt must be the caller's (or tutor) |
| `submit_attempt(...)` | definer | signed-in users | every question must be in a quiz opened for the caller; score computed inside |
| `sat_*` (grading helpers) | invoker | signed-in users | pure calculations, read no data |
| Edge Function `create-student` | service role | anyone | signed-in tutor only (401 / 403) |

Every security definer function sets `search_path`. Every table has row level
security turned on. Visitors (`anon`) have no table permissions at all.

## Findings, by severity

### High

1. **Re-running `schema.sql` silently undoes protections.** Its header says it
   is safe to re-run, but it redefines `handle_new_user` (public sign-up opens
   again), recreates `attempts_insert` (students can again save any score and
   any results), and puts the password-reset minimum back to 6. Nothing warns.
   *Fix:* make `schema.sql` contain the current versions, or stop it from
   redefining them, and correct its header.
2. **The live project probably still runs the old rules** (not verified). Until
   Thomas runs the new files, students' browsers receive every answer and
   solution, students can insert attempts with any score, anyone with the
   public key can create accounts, and the images in `figures/` are public.
   *Fix:* Thomas runs `check_live_rules.sql`, then the migrations, in the
   order in `GUIDE.md` ("Updating an existing project"), together with the new `app.js`.

### Medium

3. **The tutor can change any profile column through the API, including
   `role`, and the "first tutor" door reopens whenever no tutor exists.** If the
   tutor demotes themselves by mistake, or the tutor account is removed, the
   next visitor who signs up asking for the tutor role becomes tutor and can
   read every student's data. The site only ever changes `mix_enabled`.
   *Fix:* let the API change only `name` and `mix_enabled`; once a tutor has
   existed, close the first-tutor door for good (a flag in `settings`).

### Low

4. **Default execute grants.** `is_tutor`, `set_student_password`,
   `delete_student` and `handle_new_user` keep Postgres' default "anyone may
   execute". They all check the caller, so this is not exploitable today.
   *Fix:* revoke from `public` and `anon`, grant to `authenticated` only.
5. **`submit_attempt` has no size or rate limit.** A student can store very
   large `answers` or `flags`, or submit thousands of attempts, filling the
   database and the tutor's activity view. *Fix:* cap the size, keep only
   answers for the attempt's own questions.
6. **Resetting a password does not sign the student out** of devices where
   they are already signed in. *Fix:* also end that student's sessions.
7. **Supabase's own minimum password length is still 6** (a dashboard
   setting, not in the files). The site and the SQL require 10, but Supabase's
   sign-up and "change my password" endpoints accept 6 if called directly.
   *Fix:* set it to 10 in Authentication settings.
8. **Policies apply to every role** (no `to authenticated`). Visitors have no
   table permissions, so there is no effect today. *Fix:* scope policies to
   `authenticated`, as the storage policies already are.

### Information (accepted by design)

9. A student can submit a blank attempt to see solutions, then retake the
   quiz. The blank attempt stays visible to the tutor.
10. A signed image link can be shared for up to 5 minutes.
11. `tutor_exists()` tells anyone whether a tutor exists (needed for the
    first-launch screen).
12. Every signed-in user can read `settings` (quiz size and grouping only).

## Checks that passed

- Row level security is on for all 8 tables, including `question_keys` and
  `signup_tickets`.
- No path lets a student become tutor: the sign-up trigger gives the tutor role
  only to the first tutor, accounts made with a ticket are always students,
  only the tutor can update `profiles`, and changing one's own metadata does
  not touch `role`.
- No path shows a student another student's data: `profiles`, `access` and
  `attempts` are own-rows-only; `attempt_solutions` checks the owner;
  `submit_attempt` checks the caller's own access; images are limited to the
  caller's opened quizzes.
- Every security definer function sets `search_path` and checks the caller
  where it matters.
- Passwords are stored only as bcrypt hashes; tickets are single-use, secret
  and expire after 5 minutes.
