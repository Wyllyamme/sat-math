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
if printf '%s' "$input" | grep -qE 'git[^"|;&]* (checkout|switch|reset|worktree)[^"|;&]* thomas/main([^A-Za-z0-9_-]|$)'; then
  echo "BLOCKED: thomas/main is Thomas's live version. Do not switch to it." >&2; exit 2
fi
if printf '%s' "$input" | grep -qE '"tool_name" *: *"(Bash|PowerShell)"'; then
  if ! out=$(bash "$here/check-safe.sh" 2>&1); then
    echo "BLOCKED until fixed. $out" >&2; exit 2
  fi
fi
exit 0
