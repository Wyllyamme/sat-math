# create-student: how student accounts are made

Students are created only by the `create-student` Edge Function, called from
`createStudent()` in `app.js`. Public sign-up with the public key is closed,
because anyone holding that key could otherwise create an account.

## How it works

1. The tutor fills in the "new student" form. `app.js` calls
   `sb.functions.invoke('create-student', {body: {name, username, password}})`.
2. The function (`index.ts`):
   - checks the caller's access token (401 if signed out);
   - checks in `profiles` that the caller is the tutor (403 otherwise);
   - checks the input (400): name up to 80 characters, username matching
     `slug()` in `app.js` (`a-z 0-9 . _ -`), password 10 to 72 characters;
   - refuses a username already in `profiles` (409, `code: "username_taken"`);
   - writes a one-time ticket in `signup_tickets` (login address + random
     secret; only the service role can write it);
   - creates the account with `auth.admin.createUser`, already confirmed, with
     the same secret in its user metadata.
3. The trigger in `supabase/2026-12-22_close_public_signup.sql` accepts a new
   account only with a matching ticket under 5 minutes old (and uses it up), or
   if it is the very first tutor. Everything else is refused, even if the
   Supabase "Allow new users to sign up" setting is on.
   (Not `app_metadata`: the admin API writes it after the trigger has run.)

## Secrets

- The function reads `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` from its
  environment. Supabase provides both to every hosted function automatically:
  nothing to set.
- Never write the service role key's value in the repo, in browser code or in
  chat. If a secret ever has to be set, William sets it himself in the
  dashboard (Edge Functions > Secrets).
- Optional secret `LOGIN_DOMAIN`: only if `LOGIN_DOMAIN` in `config.js` changes
  (default `eleves.satmath.app`).

## The first tutor

Use the site's first-launch screen ("Create the tutor account"). It appears
only while no tutor exists, and the trigger allows exactly that one public
sign-up. If sign-up is turned off in Supabase, turn on "Allow new users to sign
up" briefly, create the tutor, then turn it off again.

## Deploying (test project first)

Each step that reaches a hosted project needs William's OK. Never deploy to,
or run SQL on, the live project (see CLAUDE.md rules 1 and 7).

1. Run `supabase/2026-12-22_close_public_signup.sql` and
   `supabase/2026-12-22_service_role_grants.sql` (the function reads `profiles`
   with the service role, which needs that grant). Re-run them whenever
   `schema.sql` is re-run.
2. William signs in to the CLI: `npx supabase login` (opens the browser).
3. Deploy:
   ```bash
   npx supabase functions deploy create-student --no-verify-jwt --use-api --remote=wasdzigsabcpgyqjubio
   ```
   - `--no-verify-jwt`: the function checks the token itself; the built-in
     check does not always work with `sb_publishable_` keys.
   - `--use-api`: bundles without Docker.
4. Run the tests (below).
5. Only then turn off **Authentication > Sign In / Providers > Allow new users
   to sign up**. Turning it off before the new `app.js` and the function are in
   use would break the old student creation.

For the live site later, Thomas does the same in his project and in this
order: SQL, then the function, then the new `app.js`, then the setting.

## Tests

```bash
TUTOR_USERNAME=admin TUTOR_PASSWORD='<test tutor password>' node scripts/test-create-student.mjs
```

The script reads `config.js` and refuses to run unless its URL is a project
listed in `TEST_PROJECT_REFS`. It checks:

| Case | Expected |
| --- | --- |
| Signed-out visitor, and the public key alone | 401 |
| Tutor creates a student | 200, profile role `student` |
| Invalid username | 400 |
| Student tries to create a student | 403 |
| Duplicate username | 409 `username_taken` |
| Public sign-up with the public key | refused |

It deletes every account it created (through `delete_student`).

## Status

As of 2026-12-22: deployed to the test project `wasdzigsabcpgyqjubio`; all 8
tests pass. Not deployed to the live project. "Allow new users to sign up" is
still on in the test project (the trigger refuses public sign-ups anyway).
