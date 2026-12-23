# Go-live: the commands, in order

The exact commands to bring the live site up to this version. They follow
`docs/PRODUCTION-SETUP.md`, which explains each step: read it once first.
Run everything **yourself**, in **Git Bash** (Start menu > "Git Bash"),
**not PowerShell**: PowerShell does not understand `export`, `<...>` or
`rm -r`. Work in a folder **outside** this development copy. Replace each
`<PLACEHOLDER>` with the real value, **without** the `< >`. The assistant in the development copy never runs these
(its `CLAUDE.md` forbids touching the live project).

Placeholders, never written into any file:

- `<LIVE_REF>`: the live project's reference ID (Supabase > **sat-math** >
  Project Settings > General > Project ID).
- `<THOMAS_REPO_URL>`: the clone address of Thomas's GitHub repository.
- The tutor's password is needed only for the final check on the site
  (step 9): Thomas types it himself. The images go up with **your** Supabase
  sign-in (`npx supabase login`), not the tutor's.

Every step that changes something is marked **[CHANGES LIVE]**. If any command
prints an error or a check fails: **stop**, keep the output, and do not run
the next step.

---

## 0. Before you start (in the development copy)

Everything must be committed and pushed to the fork, because step 2 takes the
files from there:

```bash
cd "<path to the development copy>"
git status                    # must say "nothing to commit"
git log origin/main -1        # must be your latest commit
```

Tell Thomas you are starting.

## 1. Set up the working folder

```bash
export LIVE_REF=<LIVE_REF>
export WORK="$HOME/sat-golive"          # outside every repository and synced folder
mkdir -p "$WORK" && cd "$WORK"
npx supabase login                       # if not signed in yet
npx supabase projects list               # sat-math must be listed
```

Docker Desktop must be running (for step 3). 7-Zip must be installed; if
`7z` is not found, use `"/c/Program Files/7-Zip/7z.exe"` instead.

## 2. Get Thomas's repository with the new files

```bash
cd "$WORK"
git clone <THOMAS_REPO_URL> thomas-site
cd thomas-site
git remote add fork https://github.com/Wyllyamme/sat-math.git
git fetch fork
git switch -c go-live
git checkout fork/main -- \
  app.js index.html wordlist.js GUIDE.md BACKUP.md \
  docs/PRODUCTION-SETUP.md docs/GO-LIVE-COMMANDS.md docs/security-review.md \
  supabase/setup supabase/extras supabase/functions/create-student supabase/config.toml \
  scripts/upload-figure-packs.mjs
git status
```

`git status` must list only those files, and **not** `config.js`: the live
site keeps Thomas's `config.js`. Nothing is committed yet.

## 3. Back up the live database

```bash
mkdir -p "$WORK/backup-before" && cd "$WORK/backup-before"
npx supabase db dump --remote=$LIVE_REF -f roles.sql --role-only
npx supabase db dump --remote=$LIVE_REF -f schema.sql
npx supabase db dump --remote=$LIVE_REF -f data.sql --use-copy --data-only \
  -x "storage.objects" -x "storage.buckets_vectors" -x "storage.vector_indexes"
ls -l                                    # three files, data.sql the biggest
cd "$WORK"
7z a -t7z -mhe=on -p backup-before-go-live.7z backup-before   # asks for the backup password
7z t backup-before-go-live.7z                                  # must say "Everything is Ok"
rm -r backup-before
```

Keep `backup-before-go-live.7z` as `BACKUP.md` section 5 says (it contains
former students' data). The images need no backup here: they are in the
repository's `figures/` packs and its history.

## 4. Look before changing anything

```bash
cd "$WORK/thomas-site"
npx supabase db query --remote=$LIVE_REF --read-only -o csv \
  -f supabase/extras/production_inventory.sql > "$WORK/inventory-before.csv"
npx supabase db query --remote=$LIVE_REF --read-only -o csv \
  -f supabase/setup/99_check_rules.sql > "$WORK/check-before.csv"
```

Compare `inventory-before.csv` with "Known state" in
`docs/PRODUCTION-SETUP.md` step 4 (or send it to William). Stop if it differs.
Many `false` rows in `check-before.csv` are normal at this point.

Then the image inventory (reads only, with your Supabase sign-in):

```bash
node scripts/upload-figure-packs.mjs --project-ref=$LIVE_REF --via-cli
```

It must show **0** for "Same key, different image" and **0** for "Used but
refused by the bucket". Otherwise stop (`docs/PRODUCTION-SETUP.md` step 6.2).

## 5. Update the database **[CHANGES LIVE]**

From here the old site stops working until step 8.

```bash
cd "$WORK/thomas-site"
for f in supabase/setup/[01]*.sql; do
  echo "== $f"
  npx supabase db query --remote=$LIVE_REF --yes -f "$f" || { echo "STOP: $f failed"; break; }
done
```

Every file must succeed. If one fails, do not go on: keep the message.

## 6. Upload the images **[CHANGES LIVE]**

```bash
node scripts/upload-figure-packs.mjs --project-ref=$LIVE_REF --via-cli --upload
npx supabase db query --remote=$LIVE_REF --read-only -o csv -f supabase/extras/missing_images.sql
```

About 7 seconds per image, 4 at a time: roughly 10 minutes for 330 images.
If it stops halfway, run the same command again: images already uploaded are
kept and skipped. The upload must end with "Failed: 0". The query must return no rows, except
keys the inventory listed as "In no pack" (those were already missing on the
old site).

## 7. Function and settings **[CHANGES LIVE]**

```bash
grep LOGIN_DOMAIN config.js
```

If it shows anything other than `eleves.satmath.app`:
`npx supabase secrets set LOGIN_DOMAIN=<that value> --remote=$LIVE_REF`

```bash
npx supabase functions deploy create-student --no-verify-jwt --use-api --remote=$LIVE_REF
npx supabase config diff --remote=$LIVE_REF     # declared changes: minimum_password_length, enable_confirmations
npx supabase config push --remote=$LIVE_REF
```

## 8. Publish the new site **[CHANGES LIVE]**

```bash
cd "$WORK/thomas-site"
git rm -r -q figures                    # images now live in the private bucket
git add -A
git status                              # config.js must NOT be listed
git commit -m "Go live: hidden answers, private images, student accounts by the tutor"
git push -u origin go-live
```

On GitHub, open a pull request from `go-live` into `main` of Thomas's
repository, check its file list (no `config.js`, no `CLAUDE.md`, no
`.claude/`, no `.githooks/`), and merge it. GitHub Pages publishes within a
minute or two.

Then in Supabase > **Authentication** > **Sign In / Providers**: turn
**Allow new users to sign up** OFF and save.

## 9. Check

```bash
cd "$WORK/thomas-site"
npx supabase db query --remote=$LIVE_REF --read-only -o csv -f supabase/setup/99_check_rules.sql | head -20
```

The `ok` column of the first rows must say `true` (failed rows come first,
so one `true` at the top means all are). Then on the live site, with
**Thomas** typing the tutor password:

- [ ] Sign in as the tutor: questions, answers and images show in the bank.
- [ ] Create a test student `test-golive` (generated password), open one quiz.
- [ ] In a private window, sign in as `test-golive`, take the quiz, submit:
      score and solutions show, images show.
- [ ] As the tutor, see that attempt, then delete `test-golive`.

Send the result (and any error) to William.

## If something goes wrong

- **Before step 8:** the live site still runs the old code. Stop and send
  the error to William. The backup of step 3 restores the database
  (`BACKUP.md` section 6, run against the live project only with Thomas's
  OK).
- **After step 8:** the old code no longer works with the new database. Fix
  forward with William; going back means restoring the backup **and**
  reverting the merge, together.
