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
   images in `figures/`. New questions must be original.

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
- `figures/`: question images, off limits (rule 9)

## Working style

- Make small changes and explain them in plain language.
- Keep row level security on for every table. Students may see only their own
  results and the quizzes opened for them.
- Put each database change in a new file, `supabase/YYYY-MM-DD_name.sql`, and
  never delete columns or data without asking.
- Work and commit on `main` of William's fork. Never push to `thomas`.
