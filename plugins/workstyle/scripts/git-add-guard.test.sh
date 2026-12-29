#!/usr/bin/env bash
# Regression test for git-add-guard.sh: the 5 cases LLD_PORT.md §5.4 calls out.
# Usage: bash scripts/git-add-guard.test.sh
set -u
G="$(cd "$(dirname "$0")" && pwd)/git-add-guard.sh"
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "ok   $1"; }
bad() { fail=$((fail+1)); echo "FAIL $1"; }
expect() { [ "$2" = "$3" ] && ok "$1" || bad "$1 (expected rc $2, got $3)"; }

run() {
  printf '%s' "$1" | jq -Rs '{tool_name:"Bash", tool_input:{command: .}}' | bash "$G" >/dev/null 2>&1
  echo $?
}

expect "substring false-positive (echo mentioning git push) is not blocked" 0 "$(run 'echo "run git push after this"')"
expect "wrapped/env/bash-c invocation is caught" 2 "$(run 'bash -c "git add ."')"
expect "env-wrapped push-adjacent add is caught" 2 "$(run 'env X=1 bash -c "git add ."')"
expect "global-flag add . is caught" 2 "$(run 'git -C /tmp add .')"
expect "message-flag value is not scanned as a path" 0 "$(run 'git commit -m "add . to list"')"
expect "legitimate blocked case: git add ." 2 "$(run 'git add .')"

expect "git add -A is caught" 2 "$(run 'git add -A')"
expect "force push is caught" 2 "$(run 'git push --force origin ff/x')"
expect "-f push is caught" 2 "$(run 'git push -f origin ff/x')"
expect "force-with-lease is caught" 2 "$(run 'git push --force-with-lease origin ff/x')"
expect "+refspec push is caught" 2 "$(run 'git push origin +ff/x')"
expect "push to main is caught" 2 "$(run 'git push origin HEAD:main')"
expect "push to master is caught" 2 "$(run 'git -C . push origin master')"
expect "push of a feature branch is allowed" 0 "$(run 'git push -u origin ff/add-thing')"
expect "reset --hard is caught" 2 "$(run 'git reset --hard HEAD~1')"
expect "clean -fd is caught" 2 "$(run 'git clean -fd')"
expect "branch -D is caught" 2 "$(run 'git branch -D ff/old')"
expect "terraform apply is caught" 2 "$(run 'cd infra && terraform apply -auto-approve')"
expect "gh pr merge is caught" 2 "$(run 'gh pr merge 12 --squash')"
expect "wrapped publish is caught" 2 "$(run 'bash -c "npm publish"')"
expect "mentioning a forbidden command is not blocked" 0 "$(run 'echo "never run terraform apply"')"
expect "glob in a command is not expanded by the guard" 0 "$(run 'ls /*/*/*/*')"

# Push of an active run's branch needs passing gates on exactly what is committed.
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export CLAUDE_PROJECT_DIR="$T/r" CLAUDE_PLUGIN_DATA="$T/data"
gates() { bash "$(dirname "$G")/gates.sh" "$@" >/dev/null 2>&1; }
r() { git -C "$T/r" "$@" >/dev/null 2>&1; }
mkdir -p "$T/r/.workstyle/runs/r1"; r init; r config user.email t@t; r config user.name t
echo a > "$T/r/a.txt"; r add a.txt; r commit -m init; r switch -c ff/x
echo .workstyle/ >> "$T/r/.git/info/exclude"; echo mine > "$T/r/untracked-before.txt"
echo r1 > "$T/r/.workstyle/current"; echo 'test: test ! -f broken' > "$T/r/.workstyle/gates.conf"
printf 'base_sha: %s\n' "$(git -C "$T/r" rev-parse HEAD)" > "$T/r/.workstyle/runs/r1/status.md"
P='git push -u origin ff/x'
expect "push with no active run is allowed" 0 "$(run "$P")"
gates --baseline
expect "run branch push before any passing gates is blocked" 2 "$(run "$P")"
echo b >> "$T/r/a.txt"; echo n > "$T/r/new.txt"; gates --run
expect "push with uncommitted run changes is blocked" 2 "$(run "$P")"
r add a.txt new.txt; r commit -m work
expect "push of exactly what passed is allowed" 0 "$(run "$P")"
expect "another branch is not affected" 0 "$(r switch -c other; run 'git push origin other'; r switch ff/x)"
echo c >> "$T/r/a.txt"; r add a.txt; r commit -m late
expect "push of a commit made after the gates is blocked" 2 "$(run "$P")"
gates --run
expect "... until the gates pass again" 0 "$(run "$P")"
touch "$T/r/broken"; gates --run
expect "push after failing gates is blocked" 2 "$(run 'git push origin HEAD')"

echo; echo "$pass passed, $fail failed"; [ "$fail" -eq 0 ]
