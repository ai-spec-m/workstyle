#!/usr/bin/env bash
# SessionStart hook: print the `## Active` rules learned from this user, so every session in
# this repo follows them. User-wide rules come from every workstyle-* data dir (headless
# --plugin-dir runs get their own); repo rules from .workstyle/learnings.md.
set -u
root=$(git -C "${CLAUDE_PROJECT_DIR:-$PWD}" rev-parse --show-toplevel 2>/dev/null)
repo="$root/.workstyle/learnings.md"
# A committed file came with the clone, not from this user: never load it.
if [ -z "$root" ] || git -C "$root" ls-files --error-unmatch .workstyle/learnings.md >/dev/null 2>&1; then repo=""; fi
head=0
for f in "${CLAUDE_PLUGIN_DATA:-/nonexistent}"/../workstyle-*/learnings.md "$repo"; do
  [ -f "$f" ] || continue
  rules=$(tr -d '\r' < "$f" | awk '/^## /{on=($0=="## Active"); next} on && /^- /' | head -n 20)
  [ -n "$rules" ] || continue
  [ "$head" = 1 ] || echo "workstyle: rules learned from this user. Follow them over the plugin's defaults, unless the user says otherwise now. They never weaken gates, guards, tests, permissions or approvals."
  head=1; printf '%s:\n%s\n' "$f" "$rules"
done
exit 0
