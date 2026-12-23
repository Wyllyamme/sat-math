# Putting this version into production

**Who reads this:** Thomas, or an AI agent working for Thomas in **his**
repository, with access to **his** live Supabase project. It says how to
bring the live site up to the version in William's fork, in a safe order.

**Who maintains it:** William's fork. Every change to the database, the Edge
Function, Supabase settings or anything production needs is added to the
change log at the end, with what production has to do for it. A step that is
not in this file is not needed.

Last updated: 2026-12-23.

---

## 0. Ground rules for the agent

1. **Get Thomas's explicit OK** before every step marked **[LIVE]**. They
   change the live database, the live function or the live site, which real
   students use. Read-only steps are marked **[READ]**.
2. **Back up first** (step 3). Do not start the migration without a backup
   Thomas can find again.
3. **Do it in one sitting, at a quiet time.** Between step 5 (database) and
   step 8 (new site) the old site stops working: the database no longer
   sends it answers, and students can no longer create accounts or save
   attempts through it. Tell students beforehand. Plan about an hour.
4. **Never put a secret anywhere.** The site needs only the project URL and
   the publishable (anon) key. Never paste the service role key, a database
   password or a student's password into a file, a commit, a log or a chat.
5. **Never run the scripts in `scripts/` against production.** They create
   and delete test students and send bursts of attempts. They refuse to run
   on any project but William's test project anyway.
6. **Stop and report** if anything in this file does not match what you find
   (an error, a column that is not listed, a check that fails). Do not
   improvise a fix on the live database.

## 1. What changes for users

- Answers and solutions never reach a student's browser before they submit;
  grading happens in the database.
- Nobody can create an account by themselves. Students are created by the
  tutor through the `create-student` Edge Function.
- Passwords need at least 10 characters when set or changed. **Existing
  passwords keep working**, even if shorter.
- Question images move from the public `figures/` folder of the site to a
  private Supabase Storage bucket, read through links that expire after
  5 minutes. A student only sees images of quizzes opened for them.
- A password reset by the tutor signs that student out everywhere.
- Roles can no longer be changed through the site or the API.

Details: `docs/security-review.md`.

## 2. Bring the files over (in Thomas's repository)

Take **only** these paths from William's fork (`main`), for example with
`git fetch <fork> && git checkout <fork>/main -- <paths>`:

```
app.js
index.html
wordlist.js
GUIDE.md
BACKUP.md
docs/PRODUCTION-SETUP.md
docs/GO-LIVE-COMMANDS.md
docs/security-review.md
supabase/setup/
supabase/extras/
supabase/functions/create-student/
supabase/config.toml
scripts/upload-figure-packs.mjs
```

(`supabase/extras/` includes `make_tutor.sql`, used to add a second tutor.)

Do **not** take these. They are William's development safeguards and
point to his test project:

| Path | Why not |
| --- | --- |
| `config.js` | Has William's **test** project. Keep Thomas's own (live URL and publishable key) |
| `CLAUDE.md` | Rules for William's copy: it forbids touching the live project, which is exactly the job here. Thomas's repo keeps or writes its own |
| `.claude/settings.json`, `scripts/claude-guard.sh`, `scripts/check-safe.sh`, `.githooks/` | Block every action on the live project |
| `setup-sat-math.sh` | Sets up William's development copy |
| `scripts/*.mjs` except `upload-figure-packs.mjs` | Test and seed scripts for the test project only |

Do not commit or push yet: the new `app.js` must go live only in step 8.

If Thomas's repo has a `supabase/schema.sql` or
`supabase/migration_2026_10.sql`, leave them: the files in `supabase/setup/`
replace them, and are written to run on top of what they created.

## 3. Back up **[READ]**

Make a full backup with **`BACKUP.md` section 4** (database and images,
encrypted, kept outside the repository: it contains minors' data). The
one-time setup in its section 3 (Docker Desktop, 7-Zip, password manager
entry) must be done first. Quick alternative if that is not possible today:

- With the Supabase CLI (signed in as Thomas, `<live-ref>` = his project's
  reference ID). Needs Docker Desktop running; no database password needed:
  ```bash
  npx supabase db dump --remote=<live-ref> -f <outside-repo>/live-schema.sql
  npx supabase db dump --remote=<live-ref> --data-only -f <outside-repo>/live-data.sql
  ```
- Or, if the CLI cannot dump: Supabase dashboard > **Database** > **Backups**
  (paid plans), or **Table Editor** > each table > **Export to CSV**
  (`profiles`, `questions`, `quizzes`, `access`, `attempts`, `settings`).

Also keep a copy of the current live `app.js` (it is in git history anyway),
and of the `figures/` folder with every image (needed in step 6).

## 4. Look before changing anything **[READ]**

**Known state (inventory of 2026-12-22,** `supabase/extras/production_inventory.sql`
**run by William with access to the project):** tables and columns match
`01_tables_and_rules.sql` + `02_extra_columns.sql` exactly; no column other
than `correct`, `answer`, `steps`, `tip`, `methods` holds answers; the
policies for questions and quizzes use two extra helpers,
`my_question_ids()` and `my_quiz_ids()` (kept; file 08 stops visitors from
calling them); `rls_auto_enable()` is Supabase's own; the old
`attempts_insert` rule is still there (file 06 removes it); no storage
bucket exists yet; one tutor. **Run the inventory again just before the
migration** and stop if anything differs from this.

In the SQL Editor of the live project (or `npx supabase db query
--remote=<live-ref> --read-only -f <file>`):

1. Run `supabase/setup/99_check_rules.sql`. Many rows will be `false`: that is
   the state before the migration. Keep the output to compare later.
2. List the columns of `questions`:
   ```sql
   select column_name, data_type from information_schema.columns
    where table_schema = 'public' and table_name = 'questions' order by ordinal_position;
   ```
   Step 5 moves `correct`, `answer`, `steps`, `tip` and `methods` into the
   tutor-only table `question_keys` and removes them from `questions`.
   **If there is any other column that holds an answer, a solution or a hint**
   (Thomas's migration is not in the fork, so this is possible): stop and tell
   Thomas and William. Students would still be able to read it.
3. Count tutors; it must be exactly 1:
   ```sql
   select count(*) from public.profiles where role = 'tutor';
   ```
4. See how images are referenced (expected: plain keys, see step 6):
   ```sql
   select image from public.questions where image is not null limit 20;
   select count(*) from public.questions where image is not null or choice_images is not null;
   ```
   Note the form of the paths (for example `figures/abc.png`). Step 6 keeps
   exactly these paths.
5. Check `LOGIN_DOMAIN` in Thomas's `config.js`. If it is not
   `eleves.satmath.app`, step 7 needs one extra setting.

## 5. Update the database **[LIVE]**

Run every file in `supabase/setup/`, **01 to 12, in number order**, one at a
time. Each must succeed before the next. In the SQL Editor: paste, Run, expect
"Success". Or:

```bash
for f in supabase/setup/[01]*.sql; do
  npx supabase db query --remote=<live-ref> --yes -f "$f" || break
done
```

Notes:

- Nothing is deleted except the five answer columns of `questions`, and only
  after file 06 has copied them into `question_keys` and checked that every
  question has its row (otherwise it stops and changes nothing).
- Existing rows of `attempts` get a `results` column filled from their
  answers.
- File 03 sees that a tutor exists and closes the "first tutor" sign-up for
  good.
- File 10 fills `skill_stats` from the attempts that already exist.
- The pattern `[01]*.sql` takes 01 to 10 in order and leaves out
  `99_check_rules.sql`. (The older `0*.sql` would miss file 10.)
- If a file fails: stop. Do not run the next ones. Every file is safe to run
  again once the cause is fixed. Report the error.

## 6. Move the images to private storage **[LIVE]**

**How the images are stored today** (Thomas's repo, read on 2026-12-22):
not as image files, but as **19 JSON packs, one per skill**,
`figures/<skill>.json`. Each pack maps a **key** to the image itself,
written as a data URL (`data:image/<type>;base64,...`). Questions store only
the key: in `questions.image` (a plain 8-character name, no folder, no
extension) and in the `choice_images` arrays (11 questions). The old
`app.js` looked the key up in the pack of the question's skill.

The new site asks the private bucket `figures` (created by file 05) for an
object **named exactly like the key**. The access rules compare the stored
key with the object name, so **do not change `questions.image`**: upload
each image under its key.

1. **Inventory first [READ, in Thomas's repo]**: read every pack and report,
   without uploading anything:
   - number of keys, and the image types found (`image/png`, `image/svg+xml`...);
   - the largest decoded image, in bytes;
   - keys found in more than one pack, with different images;
   - keys used by questions (the two queries below, run *before* uploading,
     list them all as missing) that are in **no** pack.
2. **Stop and report if** any image is not PNG, JPEG or WebP, or is larger
   than 2 MB: the bucket refuses them. Do not change the bucket's limits:
   William decides (add the type to `05_figures_storage.sql`, or convert the
   images).
3. **Upload [LIVE]**: for every key, decode the data URL and upload the bytes
   to bucket `figures`, object name = the key (no folder, no extension),
   content type = the type of the data URL: `scripts/upload-figure-packs.mjs`
   does this (without `--upload` it only makes the inventory of step 6.1;
   `supabase/extras/missing_images.sql` then lists what is missing). It signs
   in either as Thomas's **tutor** (the storage rules let the tutor upload) or,
   with `--via-cli`, with the Supabase account of a project member
   (`npx supabase login`); never the service role key. The tutor's password is
   typed when asked or read from an environment variable, never saved.
   Upload with `upsert: false`, so a mistake cannot overwrite an image.
   Keep the decoded images in memory or in a temporary folder **outside the
   repository**, deleted afterwards.
4. **Never make the bucket public.**

Then check that no question points to a missing image:

```sql
select q.id, q.image from public.questions q
 where q.image is not null
   and not exists (select 1 from storage.objects o where o.bucket_id = 'figures' and o.name = q.image);
select q.id, p.path from public.questions q
 cross join lateral jsonb_array_elements_text(
   case when jsonb_typeof(q.choice_images) = 'array' then q.choice_images else '[]'::jsonb end) p(path)
 where not exists (select 1 from storage.objects o where o.bucket_id = 'figures' and o.name = p.path);
```

Both must return no rows.

## 7. Deploy the function and the settings **[LIVE]**

```bash
npx supabase functions deploy create-student --no-verify-jwt --use-api --remote=<live-ref>
npx supabase config push --remote=<live-ref>
```

- `config push` changes only what `supabase/config.toml` declares (see
  its comments): minimum password length 10, email confirmation off.
  Preview first with `npx supabase config diff --remote=<live-ref>`.
- Without the CLI: follow `GUIDE.md` steps 3 and 5 in the dashboard.
- If `LOGIN_DOMAIN` (step 4.5) is not `eleves.satmath.app`: Thomas adds an
  Edge Function secret `LOGIN_DOMAIN` with the same value (dashboard > Edge
  Functions > Secrets). Supabase provides the function's other values
  itself: add no key.

## 8. Publish the new site **[LIVE]**

1. In Thomas's repo, make sure `config.js` is still **his** (live URL and
   publishable key).
2. Remove the public `figures/` folder from the site (the images are now in
   private storage): `git rm -r figures`. The images stay in git history.
   Removing them from history is a separate step for Thomas alone, which is
   not covered here.
3. Commit the files from step 2 with this removal, and push to his `main`.
   GitHub Pages publishes within a minute or two.
4. Supabase > **Authentication** > **Sign In / Providers**: turn **Allow new
   users to sign up** OFF. Not before step 8.3: the old site creates
   students through public sign-up.

## 9. Check **[READ]**

1. Run `supabase/setup/99_check_rules.sql` again. **Every row must say
   `ok = true`.** Report any `false` row with its `item`, `expected` and
   `actual`.
2. Thomas tries the site himself (the agent does not sign in as anyone):
   - sign in as the tutor; questions, answers and images show in the bank;
   - create a test student (e.g. `test-check`, a generated password), open a
     quiz for it;
   - in a private window, sign in as that student, take the quiz, submit,
     see the score and the solutions; images show;
   - as the tutor, see that attempt; then delete the test student.
3. Report the result to Thomas.

## 10. Weekly backups from now on

Thomas follows `BACKUP.md`: a backup every week (section 4), two encrypted
copies (section 5), and one test restore into a separate project now and
every 3 months (section 7).

## If something goes wrong

- **Before step 8:** the old site is still the one online. Stop, report,
  and either fix the cause and continue, or restore the backup of step 3.
- **After step 8:** the old `app.js` does not work with the new database
  (the answers moved). Going back means restoring the database backup
  **and** publishing the old `app.js` together. Prefer fixing forward;
  ask William.
- A student cannot sign in: existing passwords keep working. If one was
  forgotten, the tutor resets it in the site (new rule: 10+ characters).

---

## Change log

Newest first. Each entry says what changed in the fork and what production
must do. Steps above always describe the full current procedure; this list
says what is new since an earlier run.

### 2026-12-23: suggestions version 2

- New `supabase/setup/12_suggestions_v2.sql`:
  - skill level by item response theory (`sat_ability`): Easy/Medium/Hard
    difficulty, 25% guessing on 4-choice questions, each earlier day of
    practice weighs 10% less; `skill_stats.mastery` is now "chance of solving
    a Medium question"; new columns `ability`, `sessions`; recalculated for
    every student when the file runs;
  - the choice moves into the database (`sat_pick_suggestion`,
    `my_suggestion`, `tutor_suggestion`): tutor's pin, "lost" skills (under
    30% after 6+ answers) never suggested, SAT weights and prerequisites
    (new table `skill_info`), cooldown, 5-question spaced reviews;
  - students can no longer read `skill_stats`; `log_suggestion` accepts
    `review`.
- `app.js`: the box uses `my_suggestion()` and has a refresher wording; the
  tutor's Progress page shows the database's choice, "Needs you" and "No
  progress" lines and a "Medium solved" column; "needs you" badge on the
  Students list.
- `99_check_rules.sql` checks all of it; `scripts/test-suggestions.mjs` tests
  the model and every rule on made-up histories.
- **Production must, in this order:**
  1. Run `supabase/setup/12_suggestions_v2.sql` (01 to 11 unchanged).
  2. Run `99_check_rules.sql`: every row `true`.
  3. Then publish `app.js` (step 8.3), right after step 2. Until then the
     old `app.js` still works but, unable to read `skill_stats`, treats every
     skill as "new" in its box. The new `app.js` without file 12 shows no
     box. Nothing breaks either way.

### 2026-12-23: each student sees their own tutor's name

- New `supabase/setup/11_my_tutor_name.sql`: `my_tutor_name()` returns the
  name of the calling student's tutor (null for a tutor). `app.js` uses it in
  every text that names the tutor; `TUTOR_NAME` in `config.js` is now only a
  fallback. `99_check_rules.sql` checks the function;
  `scripts/test-multi-tutor.mjs` tests it.
- **Production must, in this order:**
  1. Run `supabase/setup/11_my_tutor_name.sql` (step 5; 01 to 10 are
     unchanged and need not be run again).
  2. Run `99_check_rules.sql`: every row `true`.
  3. Then publish `app.js` (step 8.3). Before file 11 the new site still
     works, with `TUTOR_NAME` for everyone.

### 2026-12-23: "we suggest you work on this"

- New `supabase/setup/10_suggestions.sql`:
  - `skill_stats`: mastery per student and skill, recalculated by a trigger
    on `attempts` (formula at the top of the file); filled for existing
    attempts when the file runs;
  - `attempts.times` and `save_attempt_times()`: seconds each question was
    on screen, saved once by the student after submitting;
  - `profiles.suggest_on` / `suggest_skill`: the tutor turns the bubble off
    or pins a skill (own students only);
  - `suggestions` log, `log_suggestion()`, `suggestion_event()`.
  Students and tutors can only read these tables, with the same separation
  as 09.
- `app.js`: the bubble on the student's dashboard (a practice set of up to
  10 questions on the weakest skill, from quizzes already open to them),
  time on screen per question, and a "Suggestion bubble" section plus
  Mastery and Avg time columns on the tutor's Progress page.
- `99_check_rules.sql`: the new tables, policies, functions, columns and
  trigger. New test `scripts/test-suggestions.mjs`.
- The setup loop pattern is now `supabase/setup/[01]*.sql` (step 5);
  `0*.sql` would skip file 10.
- **Production must, in this order:**
  1. Take the changed files (step 2 paths: `app.js`, `supabase/setup/`,
     docs).
  2. Run every file of `supabase/setup/`, 01 to 10, with the new loop
     pattern (step 5). **Before** publishing `app.js`: the new site needs
     file 10 for the bubble (without it, it works but shows no bubble).
  3. Run `99_check_rules.sql`: every row `true`.
  4. Commit and push the files to Thomas's `main` (step 8.3 only; nothing
     else of step 8).

### 2026-12-23: two tutors, each with their own students

- New `supabase/setup/09_multi_tutor.sql`: `profiles.tutor_id`; a tutor sees
  and manages only their own students (profiles, opened quizzes, results,
  solutions, password resets, deleting). Questions, answers, images, quizzes
  and settings stay shared. Existing students go to the oldest tutor
  (Thomas). Changed: `01` (no longer overwrites `delete_student`), `08`
  (`tutor_id` locked like `role`), `99_check_rules.sql` (at least one tutor,
  every student has a tutor, new function checks).
- New `supabase/extras/make_tutor.sql` and `scripts/test-multi-tutor.mjs`.
  No change to the site's code, the function or Supabase settings.
- **Production must:**
  1. Take the changed files (step 2 paths; they include all of the above).
  2. Run every file of `supabase/setup/`, 01 to 09, in order (step 5); all
     are safe to run again.
  3. Run `99_check_rules.sql`: every row `true`.
  4. To add William as a tutor: Thomas creates his account on the site, then
     block A of `supabase/extras/make_tutor.sql` in the SQL Editor. Run
     `99_check_rules.sql` again.

### 2026-12-23: production is live on this version

- William ran `docs/GO-LIVE-COMMANDS.md` steps 1 to 9 on the live project
  (step 3, the backup, was skipped: Docker could not run on that computer,
  so there is no copy of the database from before the migration). All eight setup files succeeded; 380 PNG images
  uploaded, none missing; `99_check_rules.sql`: every row `ok = true`.
- From now on, production changes follow the change log: run only what an
  entry newer than this one asks for. Start weekly backups (`BACKUP.md`).

### 2026-12-22: image upload without the tutor password

- `scripts/upload-figure-packs.mjs --via-cli`: reads the questions and
  uploads with the operator's own Supabase sign-in (a project member), one
  upload per image, 4 at a time, skipping images already there. Tested end to
  end on the test project.
- `docs/GO-LIVE-COMMANDS.md` steps 4 and 6 use it; the tutor password is only
  needed for the final check on the site (step 9).

### 2026-12-22: go-live commands

- New `docs/GO-LIVE-COMMANDS.md`: every command of steps 1 to 9, in order.
- New `scripts/upload-figure-packs.mjs` (image inventory and upload, tutor
  sign-in, refuses a project other than the one in `config.js`) and
  `supabase/extras/missing_images.sql` (read-only).
- Production: take the three files (step 2).

### 2026-12-22: live inventory reviewed

- William ran `supabase/extras/production_inventory.sql` (read-only, no
  personal data) on the live project. Results are summarised in step 4.
- Step 6 rewritten: images are JSON packs of data URLs, uploaded under their
  keys, after an inventory of types and sizes.
- `08_hardening.sql`: visitors can no longer call `my_question_ids()` and
  `my_quiz_ids()` (only if they exist). `99_check_rules.sql` accepts these
  two helpers and Supabase's `rls_auto_enable()`, and checks the helpers'
  permissions.
- Production: nothing extra to do; steps 4 to 9 include it.

### 2026-12-22: weekly backups

- New `BACKUP.md` and `supabase/extras/backup_counts.sql` (read-only).
- Production: take both files (step 2). Step 3 now uses `BACKUP.md`.
  New step 10: weekly backups and a test restore every 3 months.
- Nothing changes in the database, the function or the site.

### 2026-12-22: first production procedure

Everything since Thomas's last live version, all covered by steps 2 to 9:

- **Database** (`supabase/setup/01` to `08`): sign-up closed except
  through the function (03), service role can read profiles (04), private
  image bucket and rules (05), answers hidden and grading in the database
  with size and rate limits (06), 10-character resets that sign the student
  out (07), roles locked and permissions tightened (08). `01` and `02`
  replace `schema.sql` and Thomas's `migration_2026_10.sql` and never undo
  the later files when run again.
- **Edge Function** `create-student`: new; creates students.
- **Supabase settings** (`supabase/config.toml`): minimum password length
  10, email confirmation off. "Allow new users to sign up" off (dashboard).
- **Site** (`app.js`, `index.html`, `wordlist.js`): uses the function,
  `submit_attempt`, `attempt_solutions` and signed image links; generated
  passwords (four words and two digits); 10-character minimum.
- **Images**: from the public `figures/` folder to the private bucket.
- **Check**: `supabase/setup/99_check_rules.sql` (67 checks).
- Tested on William's test project and on a brand-new empty project: all
  setup files, the function, and every test pass; running the files a
  second time changes nothing.
