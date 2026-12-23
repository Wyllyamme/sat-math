# Setting up SAT Math from zero

This guide sets up a complete, working copy of the site: its own database, its
own tutor account, its own web address. No programming needed: you copy,
paste and click. Allow about 30 minutes.

You need:

- a free **Supabase** account (https://supabase.com): the database and logins;
- a free **GitHub** account (https://github.com): to put the site online;
- a copy of this repository in your GitHub account (on its GitHub page:
  **Fork**, or **Use this template** if it is offered).

Two rules that matter all the way through:

- **Never copy a "secret" or "service_role" key anywhere.** The site only ever
  needs the *publishable* key (it starts with `sb_publishable_`), which is
  safe to make public.
- **Each project is separate.** Doing these steps for a new project changes
  nothing in any other project. When a step says "your project", check the
  project name at the top of the Supabase page before you click.

---

## Step 1. Create the Supabase project

1. Sign in at https://supabase.com/dashboard and click **New project**.
2. Pick a name (for example *SAT Math*), set a database password (save it in
   your password manager: the site never needs it) and the region closest to
   your students.
3. Click **Create new project** and wait until it says the project is ready
   (a minute or two).

## Step 2. Create the database (12 files, in order)

The database is built by the files in the folder **`supabase/setup/`** of the
repository. Run them **one at a time, in number order**:

| # | File | What it does |
| --- | --- | --- |
| 1 | `01_tables_and_rules.sql` | Tables (students, questions, quizzes, results, settings) and the first access rules |
| 2 | `02_extra_columns.sql` | Extra columns the site uses (topic tags, images, labels) |
| 3 | `03_close_public_signup.sql` | Nobody can create an account by themselves, except the very first tutor |
| 4 | `04_service_role_grants.sql` | Lets the "create student" function (step 5) look up usernames |
| 5 | `05_figures_storage.sql` | Private storage for question images |
| 6 | `06_hide_answers.sql` | Answers stay hidden until a student submits; grading happens in the database |
| 7 | `07_password_min_10.sql` | Passwords need at least 10 characters |
| 8 | `08_hardening.sql` | Locks roles and permissions |
| 9 | `09_multi_tutor.sql` | Several tutors possible, each seeing only their own students |
| 10 | `10_suggestions.sql` | Mastery per skill and the "we suggest you work on this" bubble |
| 11 | `11_my_tutor_name.sql` | Each student sees their own tutor's name |
| 12 | `12_suggestions_v2.sql` | Better suggestions: skill level model, SAT weights, prerequisites, reviews |

For **each** file, 1 to 12:

1. On GitHub, open the file and click the **Copy raw file** button (two
   overlapping squares, top right of the file).
2. In Supabase, click **SQL Editor** in the left menu, then **New query**
   (the **+**).
3. Paste, then click **Run** (or press Ctrl+Enter / Cmd+Enter).
4. You should see **Success. No rows returned**. Then go on to the next file.

If Supabase asks you to confirm a "destructive operation", that is expected
(some files replace old versions of rules): click **Run this query**.

If a file shows an **error**: stop, do not skip it. Check that you ran the
earlier files in order, then run the same file again (every file is safe to
run again). If it still fails, copy the error message for whoever maintains
the site.

## Step 3. Login settings

In Supabase: **Authentication** (left menu) > **Sign In / Providers**.

1. **Allow new users to sign up**: leave it **ON** for now (you need it once
   in step 7; the database already refuses everyone else).
2. Open **Email**:
   - **Confirm email**: turn **OFF**. Students sign in with a username; there
     is no real mailbox behind it, so no confirmation email could arrive.
   - **Minimum password length**: set to **10**.
   - Click **Save**.

## Step 4. Connect the site to your project

1. In Supabase, click **Connect** at the top of the page (or **Project
   Settings** > **API Keys**) and find:
   - the **Project URL**, like `https://abcdefghijkl.supabase.co`;
   - the **Publishable key**, starting with `sb_publishable_`.
     (Older projects call it the **anon public** key. Never the secret one.)
2. On GitHub, in **your** copy of the repository, open `config.js` and click
   the pencil (**Edit**). Replace the values between the quotes:

   ```js
   window.SAT_CONFIG = {
     SUPABASE_URL: "https://abcdefghijkl.supabase.co",
     SUPABASE_ANON_KEY: "sb_publishable_...",
     LOGIN_DOMAIN: "eleves.satmath.app",
     TUTOR_NAME: "Your name"
   };
   ```

   Leave `LOGIN_DOMAIN` as it is. Click **Commit changes**.

## Step 5. The "create student" function

Students are created by a small program that runs inside Supabase.

1. In Supabase: **Edge Functions** (left menu) > **Deploy a new function** >
   **Via Editor**.
2. Name it exactly **`create-student`**.
3. Delete the sample code. On GitHub open
   `supabase/functions/create-student/index.ts`, **Copy raw file**, and
   paste it into the editor.
4. Click **Deploy function** and wait for it to finish.
5. Open the function's **Details** (or settings) and turn **OFF** the JWT
   check (called **Verify JWT**, **Enforce JWT Verification** or **Verify JWT
   with legacy secret**, depending on the dashboard version). The function
   checks the tutor's sign-in itself. Save.

Nothing else to set: Supabase gives the function what it needs
automatically. Do not add any key yourself.

## Step 6. Put the site online

On GitHub, in your copy of the repository:

1. **Settings** > **Pages**.
2. **Source**: *Deploy from a branch*; **Branch**: `main`, folder `/ (root)`.
   Click **Save**.
3. After a minute or two the page shows the address of your site, like
   `https://your-name.github.io/sat-math/`. Open it.

If it says **Site not connected yet**, `config.js` still has the wrong values
(step 4). After editing it, wait a minute and reload.

## Step 7. Create the tutor account

1. Open your site. Because no tutor exists yet, it shows **Create the tutor
   account**.
2. Fill in your name, a username (for example `thomas`) and a password of at
   least 10 characters. Click **Create tutor account**.
3. You are signed in as the tutor. This page never appears again: from now on
   only you can create accounts, and they are always student accounts.
4. Back in Supabase, **Authentication** > **Sign In / Providers**: turn
   **Allow new users to sign up** **OFF** and save.

## Step 8. Check that everything is right

1. In the repository open `supabase/setup/99_check_rules.sql`,
   **Copy raw file**, paste it into a **New query** in the SQL Editor and click
   **Run**. It only reads; it changes nothing.
2. Look at the `ok` column. Rows that are not right come first, with
   `ok = false`. **Every row should say `true`.**
3. If a row is `false`: its `item` and `expected` columns say what is missing.
   Usually one of the files in step 2 was skipped; run it (and the files after
   it) again, then run the check again.

## Step 9. Start using it

As the tutor, on your site:

- **Questions.** In **Question bank**, click **Import JSON files** to load
  question files, or add questions one by one. Use only questions you wrote
  yourself or have the right to use. A question file looks like this:

  ```json
  [
    {
      "skill": "lin1",
      "difficulty": "Easy",
      "type": "spr",
      "stem": "If 3x + 4 = 19, what is the value of x?",
      "answer": "5",
      "steps": ["Subtract 4 from both sides: 3x = 15.", "Divide by 3: x = 5."],
      "tip": "Undo the operations in reverse order."
    },
    {
      "skill": "lin1",
      "difficulty": "Medium",
      "type": "mcq",
      "stem": "Which value of x satisfies 2(x - 1) = x + 3?",
      "choices": ["2", "4", "5", "7"],
      "correct": 2,
      "steps": ["Expand: 2x - 2 = x + 3.", "Subtract x and add 2: x = 5."]
    }
  ]
  ```

  `correct` counts from 0 (here `2` means the third choice, "5"). Importing
  creates the quizzes automatically.
- **Images.** In **Question bank**, **Upload images**, or **Set figure** on a
  question. Images are private: a student only sees the images of quizzes
  opened for them.
- **Students.** Create each student with a username and a password (the site
  can generate one). Give the student their username and password yourself.
- **Quizzes.** Open quizzes for each student. Students see only the quizzes
  you opened for them, and only their own results.

### A second tutor (optional)

Several tutors can share the site. They share the **questions, answers,
images, quizzes and settings**, but each tutor sees and manages **only their
own students** (and those students' results).

1. On the site, the current tutor creates an account for the new tutor like a
   student (**Students** > **Add student**).
2. In Supabase > **SQL Editor**, open `supabase/extras/make_tutor.sql`, put
   that username in block A, and click **Run**. Only the project owner does
   this; nothing in the site can make someone a tutor.
3. The new tutor signs out and in again. Students they create are theirs.

Moving a student to another tutor is block B of the same file.

---

## Updating an existing project

When the files in `supabase/setup/` change (a new file is added, or one is
updated):

1. Run **every** file in `supabase/setup/`, in number order, again. Each is
   safe to run again: nothing is deleted and no rule goes back to an older
   version. Do it **at the same time** as you publish the new `app.js`
   (step 6 publishes automatically when the repository changes), because the
   site and the database must match.
2. If `supabase/functions/create-student/index.ts` changed, repeat step 5
   (open the function, paste the new code, deploy).
3. Run the check (step 8). Every row should say `true`.

## If something goes wrong

| What you see | What to do |
| --- | --- |
| "Site not connected yet" | `config.js` (step 4): URL and publishable key of **your** project |
| "No profile found for this account" | Files of step 2 were not all run before the account was created. Run them, then delete the account (Authentication > Users) and create it again |
| "Sign-up is turned off in Supabase" on the tutor page | Step 7: turn **Allow new users to sign up** ON, create the tutor, turn it OFF |
| "Account created but not signed in" | Step 3: **Confirm email** must be OFF |
| "Public sign-up is closed" when creating the tutor | A tutor already exists or existed in this project. Sign in with that account |
| Creating a student fails | Step 5: the function must be named `create-student`, deployed, with the JWT check OFF; and step 2 file 4 must have run |
| An error that mentions a column (`cb_id`, `tag`, `choice_images`...) | A file of step 2 is missing: run them all again, in order |
| A check row is `false` | Run the files of step 2 again in order, then the check |

## For developers

The same setup from a terminal, with the Supabase CLI signed in
(`npx supabase login`) and `<ref>` the project's reference ID:

```bash
for f in supabase/setup/[01]*.sql; do
  npx supabase db query --remote=<ref> --yes -f "$f" || break
done
npx supabase functions deploy create-student --no-verify-jwt --use-api --remote=<ref>
npx supabase config push --remote=<ref>    # password length 10, email confirmation off (supabase/config.toml)
npx supabase db query --remote=<ref> --read-only -f supabase/setup/99_check_rules.sql
```

Run the site locally with `python -m http.server 8000` and open
http://localhost:8000. Test scripts are in `scripts/` (see `CLAUDE.md`).

A new database change goes in a **new** file with the next number
(`09_...sql`). It must work on an empty project and on an existing one, be
safe to run again, and keep row level security on every table. Update
`99_check_rules.sql` if it changes the rules.
