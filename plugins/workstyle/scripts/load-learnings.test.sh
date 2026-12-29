#!/usr/bin/env bash
# Regression test for load-learnings.sh. Runs only in throwaway dirs.
# Usage: bash scripts/load-learnings.test.sh
set -u
L="$(cd "$(dirname "$0")" && pwd)/load-learnings.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; fail=0
has()  { if grep -qF -- "$2" <<<"$out"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
hasnt() { if grep -qF -- "$2" <<<"$out"; then fail=$((fail+1)); echo "FAIL $1"; else pass=$((pass+1)); echo "ok   $1"; fi; }
run() { out=$(CLAUDE_PLUGIN_DATA="$T/data/workstyle-a" CLAUDE_PROJECT_DIR="$T/r" bash "$L"); }

mkdir -p "$T/data/workstyle-a" "$T/data/workstyle-b" "$T/r/.workstyle"; git -C "$T/r" init -q .
run; [ -z "$out" ] && { pass=$((pass+1)); echo "ok   silent with no rules"; } || { fail=$((fail+1)); echo "FAIL silent with no rules"; }
printf '## Active\r\n- [a] user rule\r\n## Watching\r\n- [w] unproven rule\r\n' > "$T/data/workstyle-a/learnings.md"
printf '## Active\n- [b] headless rule\n' > "$T/data/workstyle-b/learnings.md"
printf '## Active\n- [r] repo rule\n' > "$T/r/.workstyle/learnings.md"
run
has "loads user-wide rules" "user rule"
has "loads rules from sibling data dirs" "headless rule"
has "loads repo rules" "repo rule"
hasnt "watched rules are not applied" "unproven rule"
git -C "$T/r" add -f .workstyle/learnings.md 2>/dev/null; run
hasnt "a committed rules file is never loaded" "repo rule"
has "user-wide rules still load" "user rule"

echo; echo "$pass passed, $fail failed"; [ "$fail" -eq 0 ]
