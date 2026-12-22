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
