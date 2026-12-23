# Backups

How to back up the SAT Math database and its private images **every week**,
where to keep the copies, and how to restore them into a **separate test
project** to prove they work.

> **Backups contain minors' personal data**: names, usernames, password
> hashes, every answer and score. Treat each copy like a student file:
> encrypted, private, deleted on schedule. **Never put a backup in this
> repository**, in a GitHub issue, in an email, in a chat (including with an
> AI assistant) or in a shared folder.

Checked against Supabase's documentation on 2026-12-22:
[Database Backups](https://supabase.com/docs/guides/platform/backups),
[Backup and Restore using the CLI](https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore).

---

## 1. What Supabase does and does not do for you

| | Free plan | Pro plan |
| --- | --- | --- |
| Automatic daily database backups | **None.** Supabase recommends exporting regularly with the CLI and keeping off-site copies | Yes, last **7 days**, restorable from **Database > Backups** |
| Can you download them? | Nothing to download | Not directly (they are physical backups); export with the CLI instead |
| Images in Storage | **Not included** | **Not included**: database backups hold only the images' metadata |
| If the project is deleted | Everything is gone | Everything is gone, **including** its backups |

Check your plan in Supabase: **Organization settings > Billing**.

So **on every plan**, the weekly backup below is needed: it is the only copy
you hold yourself, the only one that survives the project being deleted,
and the only one that includes the images. On Pro, the daily backups are a
useful extra for "undo yesterday", not a replacement.

## 2. What a backup is made of

| File | Contains | Made with |
| --- | --- | --- |
| `roles.sql` | Database roles | `supabase db dump --role-only` |
| `schema.sql` | Tables, functions and rules of the `public` schema | `supabase db dump` |
| `data.sql` | All rows: students, accounts (password **hashes**, never the passwords), questions, answers, quizzes, attempts | `supabase db dump --data-only` |
| `images/` | Every file of the private bucket `figures` | `supabase storage cp` |
| `counts.txt` | Row counts at backup time (no personal data) | `supabase/extras/backup_counts.sql` |

Not in a backup, and rebuilt from this repository on restore: the sign-up
trigger and image rules (`supabase/setup/`), the `create-student` function,
the Auth settings (`supabase/config.toml` and the dashboard).

## 3. One-time setup (about 30 minutes)

On the computer that makes the backups (the tutor's own, not a shared one):

1. **Supabase CLI**: nothing to install; `npx supabase` runs it (needs
   Node.js). Sign in once: `npx supabase login`.
2. **Docker Desktop** (https://www.docker.com/products/docker-desktop/):
   `supabase db dump` runs `pg_dump` inside Docker. Install, start it once.
3. **PostgreSQL client** (`psql`, version 17), only for restoring (section 6):
   https://www.postgresql.org/download/ (on Windows, the installer's
   "Command Line Tools" are enough; add its `bin` folder to PATH).
4. **7-Zip** (https://www.7-zip.org/) for encrypted archives. On a Mac, use
   Keka or `7zz` the same way.
5. In your **password manager**, create an entry "SAT Math backup password"
   with a long random password. Every backup archive uses it. Without it the
   backups cannot be opened: make sure a second trusted person can reach it
   (for example a shared emergency-access entry).
6. Create a working folder **outside this repository and outside any synced
   folder**, for example `C:\SAT-backups\work` or `~/SAT-backups/work`.
7. Find your project's **reference ID** (`<ref>`): Supabase > Project
   Settings > General, or the part before `.supabase.co` in the project URL.

## 4. The weekly backup (about 10 minutes)

Pick a fixed day (for example Sunday evening) and put a weekly reminder in
your calendar. Open a terminal **in the working folder** (step 3.6), make
sure Docker Desktop is running, then:

```bash
DAY=$(date +%Y-%m-%d)          # PowerShell: $DAY = Get-Date -Format yyyy-MM-dd
REF=<ref>                      # your project's reference ID
mkdir "sat-$DAY" && cd "sat-$DAY"

npx supabase db dump --remote=$REF -f roles.sql --role-only
npx supabase db dump --remote=$REF -f schema.sql
npx supabase db dump --remote=$REF -f data.sql --use-copy --data-only \
  -x "storage.objects" -x "storage.buckets_vectors" -x "storage.vector_indexes"
npx supabase --experimental storage cp -r ss:///figures images --remote=$REF
npx supabase db query --remote=$REF --read-only \
  -f <path-to-this-repo>/supabase/extras/backup_counts.sql > counts.txt
cd ..
```

(`storage.objects` is left out of `data.sql` on purpose: the image files are
in `images/` and get their records back when they are uploaded.)

Check, before encrypting:

- [ ] `roles.sql`, `schema.sql`, `data.sql` exist and are not empty
      (`data.sql` should be the biggest).
- [ ] The number of files under `images/` equals "images in bucket figures"
      in `counts.txt`.
- [ ] No command printed an error.

Encrypt, then delete the unencrypted folder:

```bash
7z a -t7z -mhe=on -p "sat-$DAY.7z" "sat-$DAY"   # asks for the backup password
7z t "sat-$DAY.7z"                               # asks again; must say "Everything is Ok"
rm -r "sat-$DAY"                                 # PowerShell: Remove-Item -Recurse "sat-$DAY"
```

`-mhe=on` also hides the file names. Type the password when asked; never put
it on the command line or in a script.

## 5. Where to keep the copies

Keep **two** copies of each archive, in two different places:

1. **Offline**: an external drive or USB stick used only for this, kept at
   home, not at school or in a shared office.
2. **Off-site**: a **private** folder of your personal cloud storage (Google
   Drive, OneDrive, iCloud...), never shared with anyone. Upload only the
   encrypted `.7z` file.

Never: this repository or any GitHub repository, email attachments, chat
apps, shared or school computers, unencrypted copies anywhere.

**How long to keep them**: the last **4 weekly** backups, plus the first
backup of each of the last **3 months**. Delete older archives from **both**
places. A student whose account is deleted disappears from the backups at the
latest after 3 months, when the last archive containing them is deleted;
say so in your privacy information if asked.

## 6. Restoring into a separate test project

Use this to **test** your backups (section 7), or to look at old data. Never
restore into the live project to test: it would overwrite real students'
work. Restoring the live project itself after a disaster is a separate
decision; do it only after a successful test restore, with a fresh backup of
the live project first.

1. **Create a new project** in Supabase (for example *SAT restore test*).
   Save its database password in your password manager. Note its `<new-ref>`.
2. **Decrypt** the archive into the working folder:
   `7z x sat-YYYY-MM-DD.7z` (asks for the backup password).
3. **Load the database** (from inside the decrypted folder). Get the
   connection string from the new project's **Connect** button (Session
   pooler if your network has no IPv6), **without** the password: `psql`
   asks for it.
   ```bash
   psql --single-transaction --variable ON_ERROR_STOP=1 \
     --file roles.sql --file schema.sql \
     --command 'SET session_replication_role = replica' \
     --file data.sql \
     --dbname "postgresql://postgres.<new-ref>@<pooler-host>:5432/postgres"
   ```
   If it fails with `supabase_admin` or `cli_login_postgres` errors, see the
   "Troubleshooting notes" in Supabase's
   [restore guide](https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore).
4. **Rebuild what backups do not hold**: run every file of
   `supabase/setup/`, 01 to 12, in order, on the new project (`GUIDE.md`
   step 2, or `npx supabase db query --remote=<new-ref> --yes -f <file>`).
   They are safe on restored data and put back the sign-up trigger, the
   image bucket and its rules.
5. **Upload the images** (from inside the decrypted folder):
   ```bash
   npx supabase --experimental storage cp -r images/figures ss:///figures --remote=<new-ref>
   ```
   Then run the "missing images" queries of `docs/PRODUCTION-SETUP.md`
   step 6 on the new project: both must return no rows. If paths came out
   one folder too deep or too shallow, delete the uploaded files and upload
   again from the right folder level.
6. **Function and settings**: `GUIDE.md` steps 3 and 5 (or
   `npx supabase functions deploy create-student --no-verify-jwt --use-api --remote=<new-ref>`
   and `npx supabase config push --remote=<new-ref>`), then turn **Allow new
   users to sign up** off.
7. **Delete the decrypted folder** as soon as the restore is done.

## 7. Checklist: test one full restore

Do this **once now**, then **every 3 months**, and after any change to
`supabase/setup/`. Write the date and result at the end of this file.

**Prepare**
- [ ] A recent encrypted backup made with section 4, and its `counts.txt`.
- [ ] The backup password opens it (`7z t` says "Everything is Ok").
- [ ] A new, empty Supabase project, separate from the live one; its name
      makes clear it is a restore test.

**Restore** (section 6, steps 2 to 6)
- [ ] `psql` finished without an error.
- [ ] Setup files 01 to 12 all succeeded.
- [ ] Images uploaded; both "missing images" queries return no rows.
- [ ] Function deployed, settings pushed, sign-up turned off.

**Verify**
- [ ] `supabase/setup/99_check_rules.sql` on the restored project: every row
      `ok = true`.
- [ ] `supabase/extras/backup_counts.sql` on the restored project gives
      **the same numbers** as the backup's `counts.txt`.
- [ ] On your computer only, make a copy of the site whose `config.js`
      points to the restored project (URL and publishable key from its
      **Connect** button), and run it locally (`python -m http.server 8000`).
      **Do not commit or publish that `config.js`.**
- [ ] The tutor signs in with their usual password; students, questions with
      answers, quizzes and past results are there; images show.
- [ ] A real student's account is **not** used for the test. Create a test
      student, open a quiz, sign in as them in a private window, submit, see
      the score and solutions.

**Clean up**
- [ ] Delete the restored project (Project Settings > General > Delete
      project): it holds real students' data.
- [ ] Delete the decrypted folder and the local `config.js` copy.
- [ ] Write the result below.

### Restore tests

| Date | Backup tested | Result | By |
| --- | --- | --- | --- |
| | | | |
