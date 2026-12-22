#!/usr/bin/env bash
# Creates your own isolated copy of sat-math, on branch william-dev.
# Usage: bash setup-sat-math.sh https://github.com/YOUR-USERNAME/sat-math-dev.git
# It never writes to Thomas's repo and never contacts his database.
set -euo pipefail

SOURCE="${SAT_SOURCE:-https://github.com/fraisecorleone3/sat-math.git}"
MINE="${1:-}"
DIR="sat-math-dev"
BRANCH="william-dev"

if [ -z "$MINE" ]; then
  echo "Give your own empty private repo address, for example:"
  echo "  bash setup-sat-math.sh https://github.com/YOUR-USERNAME/sat-math-dev.git"
  exit 1
fi
case "$MINE" in
  *fraisecorleone3*) echo "STOP: that is Thomas's account. Use your own repo."; exit 1;;
  *YOUR-USERNAME*) echo "STOP: replace YOUR-USERNAME with your GitHub username."; exit 1;;
esac
if [ -e "$DIR" ]; then echo "STOP: the folder $DIR already exists here."; exit 1; fi

echo "1/5 Copying the code"
git clone --quiet "$SOURCE" "$DIR"
cd "$DIR"

echo "2/5 Blocking pushes to Thomas's repo"
git remote rename origin thomas >/dev/null 2>&1
git remote set-url --push thomas DISABLED
git remote add origin "$MINE"
git checkout --quiet -b "$BRANCH" --no-track
git branch --quiet -D main

echo "3/5 Disconnecting the live database"
cat > config.js <<'EOF'
// DEVELOPMENT COPY. Use only your own test Supabase project here.
// Supabase > Project Settings > API. Never paste a service_role or secret key.
window.SAT_CONFIG = {
  SUPABASE_URL: "https://VOTRE-PROJET.supabase.co",
  SUPABASE_ANON_KEY: "YOUR_TEST_PUBLIC_KEY",
  LOGIN_DOMAIN: "eleves.satmath.app",
  TUTOR_NAME: "William (test)"
};
EOF

echo "4/5 Adding the safety files"
mkdir -p scripts .githooks .claude supabase

cat > .gitattributes <<'EOF'
*.sh text eol=lf
.githooks/* text eol=lf
EOF

cat > scripts/check-safe.sh <<'EOF'
#!/usr/bin/env bash
# Fails if any app file points to the live database, or if Thomas's repo is pushable.
cd "$(dirname "$0")/.." || exit 1
LIVE='ewsgzxjwaeglswioqhiu|V3c2d6eGp3YWVnbHN3aW9xaGl1'
bad=0
hits=$(find . \( -name .git -o -name node_modules -o -name figures \) -prune -o -type f \
  \( -name '*.js' -o -name '*.mjs' -o -name '*.ts' -o -name '*.html' -o -name '*.json' -o -name '*.toml' -o -name '.env*' \) \
  -exec grep -lE "$LIVE" {} + 2>/dev/null)
if [ -n "$hits" ]; then
  echo "UNSAFE: these files point to the LIVE database:"; echo "$hits"
  echo "Put your own test project in config.js before doing anything else."; bad=1
fi
if git remote | grep -qx thomas && [ "$(git remote get-url --push thomas)" != "DISABLED" ]; then
  echo "UNSAFE: pushing to Thomas's repo is enabled."; bad=1
fi
if git remote get-url --push origin 2>/dev/null | grep -qi fraisecorleone3; then
  echo "UNSAFE: origin is Thomas's repo."; bad=1
fi
[ "$bad" -eq 0 ] && echo "SAFE: not connected to the live database or Thomas's repo."
exit "$bad"
EOF

cat > scripts/claude-guard.sh <<'EOF'
#!/usr/bin/env bash
# Runs before every Claude Code tool call. Exit code 2 blocks the call.
input=$(cat)
here="$(cd "$(dirname "$0")" && pwd)"
if printf '%s' "$input" | grep -qE 'ewsgzxjwaeglswioqhiu|V3c2d6eGp3YWVnbHN3aW9xaGl1|fraisecorleone3\.github\.io'; then
  echo "BLOCKED: this touches the live site or live database, used by real students." >&2; exit 2
fi
if printf '%s' "$input" | grep -qE 'git[^"|;&]* push[^"|;&]*(thomas|fraisecorleone3)|remote set-url[^"|;&]*thomas'; then
  echo "BLOCKED: never push to Thomas's repo." >&2; exit 2
fi
if printf '%s' "$input" | grep -qE 'git[^"|;&]* (checkout|switch|reset|worktree)[^"|;&]* (thomas/)?main([^A-Za-z0-9_-]|$)'; then
  echo "BLOCKED: main is Thomas's live version. Stay on william-dev." >&2; exit 2
fi
if printf '%s' "$input" | grep -qE '"tool_name" *: *"(Bash|PowerShell)"'; then
  if ! out=$(bash "$here/check-safe.sh" 2>&1); then
    echo "BLOCKED until fixed. $out" >&2; exit 2
  fi
fi
exit 0
EOF

for h in pre-commit pre-push; do
  printf '#!/usr/bin/env bash\nexec bash "$(git rev-parse --show-toplevel)/scripts/check-safe.sh"\n' > ".githooks/$h"
done
for h in post-merge post-checkout; do
  printf '#!/usr/bin/env bash\ns="$(git rev-parse --show-toplevel)/scripts/check-safe.sh"\nif [ -f "$s" ]; then bash "$s"; else echo "WARNING: safety files missing here. This version may use the LIVE database."; fi\nexit 0\n' > ".githooks/$h"
done
chmod +x scripts/*.sh .githooks/*
# Installed inside .git so they stay active on every branch
cp .githooks/* .git/hooks/
chmod +x .git/hooks/pre-commit .git/hooks/pre-push .git/hooks/post-merge .git/hooks/post-checkout
git config core.hooksPath "$(git rev-parse --absolute-git-dir)/hooks"

cat > .claude/settings.json <<'EOF'
{
  "permissions": {
    "deny": [
      "Bash(git push thomas:*)",
      "Bash(git push --force:*)",
      "Read(./figures/**)"
    ]
  },
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "*",
        "hooks": [
          { "type": "command", "command": "bash \"$CLAUDE_PROJECT_DIR/scripts/claude-guard.sh\"" }
        ]
      }
    ]
  }
}
EOF

cat > CLAUDE.md <<'EOF'
# sat-math: development copy

SAT Math practice site for a tutor and their students. This is William's
development copy. The original belongs to Thomas and is **live with real students**.

## Hard rules

1. **Never contact the live database.** Its Supabase project ID is
   `ewsgzxjwaeglswioqhiu`. No reads, writes, tests, SQL, API calls or MCP tools.
2. **Never open or test on the live site** (`fraisecorleone3.github.io`).
3. **Never push to the `thomas` remote** or re-enable its push address.
   Push only to `origin`, on `william-dev` or a branch made from it.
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
- Commit to the current branch. Do not merge into `main`.
EOF

cat > supabase/dev_migration.sql <<'EOF'
-- FOR YOUR OWN TEST PROJECT ONLY. Run after schema.sql.
-- Rebuilt from what app.js uses, because Thomas's real migration is not in the repo.
-- Replace it with his version when you have it.
alter table public.questions
  add column if not exists cb_id text unique,
  add column if not exists tag text not null default 'Unclassified',
  add column if not exists image text,
  add column if not exists choice_images jsonb,
  add column if not exists methods jsonb;
alter table public.quizzes
  add column if not exists tag text,
  add column if not exists label text;
alter table public.settings
  add column if not exists by_tag boolean not null default true,
  add column if not exists min_tag int not null default 5;
EOF

echo "5/5 Checking, committing and pushing to your repo"
bash scripts/check-safe.sh
git add -A
git commit --quiet -m "Isolate development copy from live site and database"
git push --quiet -u origin "$BRANCH"
echo
echo "Done. Your copy is in: $(pwd)"
echo "Next: put your own Supabase URL and public key in config.js."
