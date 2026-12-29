#!/usr/bin/env bash
# feature-factory deterministic gates.
#   --baseline     start a run: freeze gates.conf, base_sha and the untracked-file list
#                  outside the repo, and record each already-failing gate's failure lines
#                  (gates-baseline.md); an interrupted --baseline can be re-run
#   --arm          turn the Stop/SubagentStop hook on for this session's run (before builders);
#                  refuses on a gates-failed run, or while another live session holds the run
#   --pause        turn the hook off while the run waits for the user; --arm turns it back on.
#                  A gates-failed run stays gates-failed
#   --run          run every gate, write gates-latest.md; exit 1 on any failure
#   --hook         Stop/SubagentStop hook: no-op unless a run is armed in this repo, or while a
#                  background subagent still runs; exit 2 (stderr fed back to the model) blocks
#                  the stop on failure. After 3 blocks it re-runs once more, then releases the
#                  stop and marks the run gates-failed if the gates still fail
#   --end <state>  finish the run: done (only if gates pass and needs_human is unset) | failed |
#                  aborted | handed-off. --arm/--snapshot/--baseline then refuse on that run
#   --snapshot     print a hash of the working tree's changes since base_sha (for resume)
#   --changed      list the files the run changed since base_sha, both sides of renames and
#                  deletions included (what to stage at commit)
# What the hook trusts lives in <state dir>/runs/<repo key>/, outside the repo, so editing
# .workstyle/ (gates.conf, status.md, current) can't switch the gates off. The state dir is
# $CLAUDE_PLUGIN_DATA in hooks; skills pass it as a leading --state-dir=<dir> (an argument, not
# an env-var prefix, so a `Bash(bash …/gates.sh *)` allow rule matches it in headless runs);
# WORKSTYLE_STATE_DIR still works for tests.
# Gate commands: one `name: command` per line. `audit: <cmd>` runs only when a lockfile
# changed; `max_diff_lines: <n>` asks for a human when the diff is bigger.
# Built in, always on: a secret scan, a block on newly skipped tests and on edits to the
# tests-first tests, and a human is asked for when a test file is deleted or data is destroyed.
# Each gate gets WORKSTYLE_GATE_TIMEOUT s (600), all gates together WORKSTYLE_GATES_BUDGET s
# (1500, under the hook's 1800 s timeout: a hook the harness times out lets the stop through).
# A gate that times out or never runs for lack of budget blocks.
set -u
case "${1:-}" in --state-dir=*) WORKSTYLE_STATE_DIR="${1#--state-dir=}"; shift ;; esac
mode="${1:---run}"
input=""; [ "$mode" = "--hook" ] && input=$(cat)

root=$(git -C "${CLAUDE_PROJECT_DIR:-$PWD}" rev-parse --show-toplevel 2>/dev/null) || exit 0
ws="$root/.workstyle"
data="${CLAUDE_PLUGIN_DATA:-${WORKSTYLE_STATE_DIR:-}}"
if [ -z "$data" ]; then
  [ "$mode" = "--hook" ] && exit 0
  echo "workstyle gates: run as bash gates.sh --state-dir=\${CLAUDE_PLUGIN_DATA} $mode" >&2
  exit 1
fi
fz="$data/runs/$(printf %s "$root" | git hash-object --stdin)"

if [ "$mode" = "--hook" ]; then
  [ -f "$fz/armed" ] || exit 0
  # An armed run gates every session in this repo (they share the tree). One that saw no
  # stop for 24 h was abandoned by a crash; it stops gating instead of nagging forever.
  [ -n "$(find "$fz/armed" -mmin -1440 2>/dev/null)" ] || exit 0
  touch "$fz/armed"
  # The main turn can stop while a background builder still edits; its SubagentStop gates it.
  # Not on SubagentStop: a builder's own stop gates even while a sibling builder runs.
  # shortcut: grep, not a JSON parser; a `]` or `}` inside a task's text makes it gate (the safe side)
  printf '%s' "$input" | grep -qE '"hook_event_name"[[:space:]]*:[[:space:]]*"SubagentStop"' || {
    printf '%s' "$input" | tr -d '\n' | grep -o '"background_tasks"[[:space:]]*:[[:space:]]*\[[^]]*\]' | tr '}' '\n' \
      | grep '"type"[[:space:]]*:[[:space:]]*"subagent"' | grep -qE '"status"[[:space:]]*:[[:space:]]*"(running|pending)"' && exit 0; }
fi
ended() { [ -f "$fz.ended" ] && awk -F '\t' -v r="$1" '$1==r{s=$2} END{printf "%s", s}' "$fz.ended"; }

if [ "$mode" = "--baseline" ]; then
  [ -f "$ws/current" ] || { echo "workstyle gates: $ws/current is missing" >&2; exit 1; }
  run_name=$(cat "$ws/current")
  st=$(ended "$run_name")
  [ -n "$st" ] && { echo "workstyle gates: run $run_name already ended ($st); start fresh" >&2; exit 1; }
  if [ "$(cat "$fz/run" 2>/dev/null)" = "$run_name" ]; then
    echo "workstyle gates: run $run_name already has a baseline; on resume use --arm, never --baseline" >&2; exit 1
  fi
  base=$(sed -n 's/^base_sha: *//p' "$ws/runs/$run_name/status.md" 2>/dev/null | head -1)
  git -C "$root" rev-parse -q --verify "${base:-x}^{commit}" >/dev/null \
    || { echo "workstyle gates: base_sha '$base' in status.md isn't a commit" >&2; exit 1; }
  [ -f "$ws/gates.conf" ] || { echo "workstyle gates: $ws/gates.conf is missing — run /workstyle:init" >&2; exit 1; }
  if git -C "$root" ls-files --error-unmatch .workstyle/gates.conf >/dev/null 2>&1; then
    echo "workstyle gates: .workstyle/gates.conf is committed to this repo, so its commands weren't written by /workstyle:init here. Review it, then run /workstyle:init." >&2; exit 1
  fi
  rm -rf "$fz"; mkdir -p "$fz/baseline"
  cp "$ws/gates.conf" "$fz/gates.conf"; echo "$base" > "$fz/base_sha"
  # Frozen like base_sha: the commit holding the tests written before the builders (fix/refactor).
  tsha=$(sed -n 's/^tests_sha: *//p' "$ws/runs/$run_name/status.md" | head -1)
  tsha=$(git -C "$root" rev-parse -q --verify "${tsha:-x}^{commit}") && echo "$tsha" > "$fz/tests_sha"
  git -C "$root" symbolic-ref -q --short HEAD > "$fz/branch"
  git -C "$root" ls-files --others --exclude-standard -- . ':(exclude).workstyle' > "$fz/untracked.txt"
fi

# $fz/run is written only when --baseline completes.
if [ "$mode" != "--baseline" ] && [ ! -f "$fz/run" ]; then
  [ "$mode" = "--hook" ] && exit 0
  r=$(cat "$ws/current" 2>/dev/null || tail -n 1 "$fz.ended" 2>/dev/null | cut -f1); st=$(ended "$r")
  [ -n "$st" ] && { echo "workstyle gates: run $r already ended ($st); start fresh" >&2; exit 1; }
  echo "workstyle gates: no run started in $root — run --baseline first" >&2; exit 1
fi
run="$ws/runs/${run_name:-$(cat "$fz/run")}"; status="$run/status.md"; mkdir -p "$run"
base=$(cat "$fz/base_sha")
put() { { grep -v "^$1:" "$status" 2>/dev/null; echo "$1: $2"; } > "$status.tmp" && mv "$status.tmp" "$status"; }
finish() {
  put state "$1"
  # One line per run, outside the repo, so run outcomes survive and can be reviewed.
  printf '%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(basename "$run")" "$1" \
    "$(grep -E '^(builder_passes|gates|needs_human):' "$status" 2>/dev/null | tr '\n' ' ')" >> "$data/history.log"
  printf '%s\t%s\n' "$(basename "$run")" "$1" >> "$fz.ended"; rm -rf "$fz"
  [ "$(cat "$ws/current" 2>/dev/null)" = "$(basename "$run")" ] && rm -f "$ws/current"
  exit 0
}

# The lock holds the owner's Claude session id and is refreshed by each of its gates.sh calls and
# stops. A PID can't be used: this script's own exits at once. An hour of silence means a dead owner.
sid="${CLAUDE_CODE_SESSION_ID:-}"
[ "$mode" = "--hook" ] && sid=$(printf '%s' "$input" | sed -nE 's/.*"session_id"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1/p' | head -1)
owner=$(cat "$fz/lock" 2>/dev/null)
[ -n "$sid" ] && [ "$owner" = "$sid" ] && touch "$fz/lock"

ending=""
case "$mode" in
  --arm)
    [ -f "$fz/gates-failed" ] && { echo "workstyle gates: run $(basename "$run") is gates-failed; start a fresh run" >&2; exit 1; }
    # A run-level lock: two instances (two terminals/sessions) arming the same run_name
    # would otherwise race gates.sh's shared state with no coordination.
    if [ -n "$sid" ] && [ -n "$owner" ] && [ "$owner" != "$sid" ] && [ -n "$(find "$fz/lock" -mmin -60 2>/dev/null)" ]; then
      echo "workstyle gates: run $(basename "$run") is in use by another session ($owner), active in the last hour. Wait for it to --pause/--end; if it crashed, it frees itself after an hour." >&2
      exit 1
    fi
    printf '%s\n' "$sid" > "$fz/lock"
    echo 0 > "$fz/blocks"; : > "$fz/armed"; put state running; exit 0 ;;
  --pause) rm -f "$fz/armed" "$fz/lock"; [ -f "$fz/gates-failed" ] || put state paused; exit 0 ;;
  --end)
    case "${2:-}" in
      done) ending=done; mode=--run ;;
      failed|aborted|handed-off) finish "$2" ;;
      *) echo "usage: gates.sh --end done|failed|aborted|handed-off" >&2; exit 1 ;;
    esac ;;
  --snapshot)
    cd "$root" && { git diff --binary "$base" -- . ':(exclude).workstyle'
      git ls-files -z --others --exclude-standard -- . ':(exclude).workstyle' | xargs -0 -r sha1sum; } \
      | git hash-object --stdin; exit 0 ;;
  --baseline|--run|--hook|--changed) ;;
  *) echo "usage: gates.sh --baseline|--arm|--pause|--run|--hook|--end <state>|--snapshot|--changed" >&2; exit 1 ;;
esac

if [ "$mode" = "--hook" ]; then
  # Counted before the gates run, so a hook the harness cancels on timeout still counts.
  blocks=$(( $(tr -cd '0-9' < "$fz/blocks" 2>/dev/null | sed 's/^$/0/') + 1 ))
  echo "$blocks" > "$fz/blocks"
fi

cd "$root" || exit 1
report="$run/gates-latest.md"
gate_timeout="${WORKSTYLE_GATE_TIMEOUT:-600}"; budget="${WORKSTYLE_GATES_BUDGET:-1500}"; t0=$SECONDS
tmo() { if command -v timeout >/dev/null; then timeout "$@"; else shift; "$@"; fi; }
# Lines that look like failures (a multiset: a repeat is a new failure), with every number blanked
# except failure counts, so timings, line:col and pass counts don't make them "new".
sig() { grep -iE 'fail|error|✗|✕|●' | sed -E 's/(^|[^0-9.:])([0-9]+)( (failed|errors?|problems?|warnings?))/\1#\2#\3/g
  s/(^|[^#0-9])[0-9]+([.:][0-9]+)*/\1N/g; s/#([0-9]+)#/\1/g; s/[[:space:]]+/ /g' | sort; }

# The run's own files never count as feature changes (reports quote secrets, add lines).
skip=':(exclude).workstyle'
# shortcut: files untracked before the run are never scanned, even if a builder edits them; snapshot their hashes if that matters
untracked() { git ls-files -z --others --exclude-standard -- . "$skip" | tr '\0' '\n' | grep -vxF -f "$fz/untracked.txt" | tr '\n' '\0'; }
changed_names() { git diff --name-only --no-renames "$base" -- . "$skip" 2>/dev/null; untracked | tr '\0' '\n'; }
[ "$mode" = "--changed" ] && { changed_names | sort -u; exit 0; }
# The git tree a commit of exactly the --changed files would have. git-add-guard.sh lets the run
# branch be pushed only while its tree equals the one recorded at the last passing run.
run_tree() {
  local idx; idx=$(mktemp) && rm -f "$idx" || return 1
  GIT_INDEX_FILE=$idx git read-tree HEAD \
    && { git diff -z --name-only --no-renames "$base" -- . "$skip"; untracked; } 2>/dev/null \
      | GIT_INDEX_FILE=$idx git update-index -z --add --remove --stdin 2>/dev/null \
    && GIT_INDEX_FILE=$idx git write-tree
  rm -f "$idx"
}
rm -f "$fz/passed_tree"
lockfile_re='(^|/)(package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml|bun\.lockb?|poetry\.lock|Pipfile\.lock|uv\.lock|requirements[^/]*\.txt|go\.sum|Cargo\.lock|Gemfile\.lock|composer\.lock)$'

failed=""; tails=""; max_diff=""
{ echo "# Gates — $(date -u +%Y-%m-%dT%H:%M:%SZ) @ $(git rev-parse --short HEAD)"; echo; } > "$report.tmp"
fail() { # fail <name> <report line> <output for the model>
  failed="$failed $1"; printf '%s\n' "$2" >> "$report.tmp"
  tails="$tails
--- $1
$3"
}

if [ "$mode" != "--baseline" ] && ! cmp -s "$fz/gates.conf" "$ws/gates.conf"; then
  fail gates-config "- gates-config: FAIL — .workstyle/gates.conf differs from the copy frozen at run start" \
    ".workstyle/gates.conf was changed or deleted during the run. Gates still run from the copy frozen at run start; undo your change to .workstyle/gates.conf"
fi

while IFS= read -r line; do
  case "$line" in ''|'#'*) continue ;; esac
  name=$(printf '%s' "${line%%:*}" | tr -cd 'A-Za-z0-9_-')
  cmd=$(printf '%s' "${line#*:}" | sed 's/^[[:space:]]*//')
  [ -n "$name" ] && [ -n "$cmd" ] || continue
  if [ "$name" = "max_diff_lines" ]; then max_diff=$cmd; continue; fi
  if [ "$name" = "audit" ] && [ "$mode" != "--baseline" ] && ! changed_names | grep -qE "$lockfile_re"; then
    echo "- audit: skipped (no lockfile changed)" >> "$report.tmp"; continue
  fi
  left=$((budget - SECONDS + t0)); t=$gate_timeout; [ "$left" -lt "$t" ] && t=$left
  if [ "$t" -le 0 ]; then
    [ "$mode" = "--baseline" ] && { echo "- $name: not run, gates budget exhausted" >> "$report.tmp"; continue; }
    fail "$name" "- $name: FAIL — not run, gates budget exhausted" "$name: not run, the gates budget ($budget s) ran out: $cmd"; continue
  fi
  out=$(tmo "$t" bash -c "$cmd" </dev/null 2>&1); rc=$?
  if [ $rc -eq 0 ]; then echo "- $name: pass" >> "$report.tmp"; continue; fi
  tail_out=$(printf '%s\n' "$out" | tail -n 40)
  # A timeout hides how the gate would have ended, so it never counts as a pre-existing failure.
  if [ $rc -eq 124 ]; then
    [ "$mode" = "--baseline" ] && { echo "- $name: timed out after ${t}s — no baseline" >> "$report.tmp"; continue; }
    fail "$name" "- $name: FAIL — timed out after ${t}s" "$name: timed out after ${t}s: $cmd"; continue
  fi
  if [ "$mode" = "--baseline" ]; then
    printf '%s\n' "$out" | sig > "$fz/baseline/$name"
    failed="$failed $name"; echo "- $name: pre-existing failure (exit $rc) — baseline" >> "$report.tmp"; continue
  fi
  # A baseline with no failure-looking lines can't be compared, so that gate still blocks.
  if [ -s "$fz/baseline/$name" ]; then
    # A failure count that only went down (old failures fixed) isn't a new failure.
    new=$(printf '%s\n' "$out" | sig | comm -13 "$fz/baseline/$name" - | awk '{ k = $0; gsub(/[0-9]+/, "N", k) }
      NR == FNR { b[k] = b[k] "\n" $0; next }
      /[0-9]/ { n = split($0, x, /[^0-9]+/); m = split(b[k], L, "\n")
        for (i = 2; i <= m; i++) { split(L[i], y, /[^0-9]+/); up = 0; down = 0
          for (j = 1; j <= n; j++) { if (x[j] + 0 > y[j] + 0) up = 1; if (x[j] + 0 < y[j] + 0) down = 1 }
          if (down && !up) next } }
      { print }' "$fz/baseline/$name" -)
    if [ -z "$new" ]; then
      echo "- $name: pre-existing failures only (exit $rc) — not blocking" >> "$report.tmp"; continue
    fi
    tail_out="New failures (not present before the run):
$(printf '%s\n' "$new" | head -n 40)"
  fi
  fail "$name" "$(printf -- '- %s: FAIL (exit %s) — `%s`\n```\n%s\n```' "$name" "$rc" "$cmd" "$tail_out")" \
    "$name (exit $rc): $cmd
$tail_out"
done < "$fz/gates.conf"

if [ "$mode" = "--baseline" ]; then
  mv "$report.tmp" "$run/gates-baseline.md"; echo "$run_name" > "$fz/run"
  put gates "baseline recorded (already failing:${failed:- none})"
  exit 0
fi

# Built-in secret scan over lines added since base_sha, plus new untracked files.
# A line containing `workstyle:allow-secret` is ignored (for deliberate test fixtures).
# Hits are reported as file:line only, so the value never reaches the model or the report.
# Lines arrive as file:line:text. A key=value hit is skipped when the value is a reference
# (process.env, ${X}, $X, <placeholder>...). An unquoted value counts only when it ends the line
# (.env, YAML), so code like `token: accessToken,` or `password = hash(x)` doesn't.
key_re='(api[_-]?key|secret|passw(or)?d|token)'
token_re='AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{36}|xox[abprs]-[A-Za-z0-9-]{10,}|(^|[^a-z0-9])(sk-ant-[a-z0-9_-]{20,}|sk_live_[a-z0-9]{16,}|sk-[a-z0-9_-]{32,})'
kv_re="$key_re[\"']?[[:space:]]*[:=][[:space:]]*[\"'][^\"'[:space:]]{12,}|^[^:]*:[0-9]+:[[:space:]]*(export[[:space:]]+)?[a-z0-9_.-]*$key_re[a-z0-9_-]*[[:space:]]*[:=][[:space:]]*[^\"'[:space:],;()]{12,}[[:space:]]*\$"
ref_re="$key_re[a-z0-9_-]*[\"']?[[:space:]]*[:=][[:space:]]*[\"']?(process\\.env|os\\.environ|[a-z_.]*getenv|\\\$|env\\[|<)"
added_lines=$( { git diff -U0 --no-color --no-renames "$base" -- . "$skip" 2>/dev/null \
            | awk '/^\+\+\+ /{f=substr($0,7); next} /^@@/{split($3,a,","); n=substr(a[1],2)+0; next} /^\+/{print f":"n":"substr($0,2); n++}'
          untracked | xargs -0 -r grep -nIH -- '' 2>/dev/null; } | grep -v 'workstyle:allow-secret')
hits=$( { printf '%s\n' "$added_lines" | grep -iE "$token_re"
          printf '%s\n' "$added_lines" | grep -iE "$kv_re" | grep -viE "$ref_re"; } \
        | cut -d: -f1,2 | sort -t: -k1,1 -k2,2n -u | head -n 10)
if [ -n "$hits" ]; then
  fail secret-scan "$(printf -- '- secret-scan: FAIL (values not shown)\n```\n%s\n```' "$hits")" \
    "possible secrets added at (values not shown):
$hits"
else
  echo "- secret-scan: pass" >> "$report.tmp"
fi

# Weakened tests. Compared as trees, so a moved test file counts as a rename, not a deletion.
# A loosened assertion can't be told apart here; the validator looks for those.
code_ext='\.([cm]?[jt]sx?|py|go|rb|java|kt|cs|php|swift|scala|rs|exs?|dart|sh)$'
is_test() { awk -v ext="$code_ext" '{ p = $0; sub(/^.*\t/, "", p); q = "/" p }
  (q ~ /\/(tests?|specs?|__tests__|e2e|cypress)\// && p ~ ext) || q ~ /\/test_[^\/]*\.py$/ ||
  p ~ /_(test|spec)\.[a-z]+$/ || p ~ /\.(test|spec|cy|e2e)\.[cm]?[jt]sx?$/ || p ~ /Tests?\.(java|kt|cs|swift|php|scala)$/'; }
tree=$(run_tree)
[ -n "$tree" ] || fail test-checks "- test-checks: FAIL — couldn't read the changed files" "gates.sh couldn't build a tree of the changed files, so weakened tests can't be ruled out"
tdiff() { git -c core.quotepath=off diff --no-color --no-ext-diff -M "$@" "$base" "$tree" -- . "$skip" 2>/dev/null; }
skip_re='(^|[^a-z0-9_.])(it|test|describe|context|suite)(\.[a-z]+)*\.(skip|only|fixme)([^a-z0-9_]|$)|(^|[^a-z0-9_.])x(it|describe|test|context|specify)[[:space:]]*\(|@(unittest\.|pytest\.mark\.)?(skip|xfail|ignore|disabled)([^a-z0-9_]|$)|pytest\.skip[[:space:]]*\(|\.skiptest[[:space:]]*\(|(^|[^a-z0-9_])t\.skip(f|now)?[[:space:]]*\(|#\[ignore|\[(fact|theory)[[:space:]]*\([[:space:]]*skip'
# "-<TAB>text" for a removed line, "+<TAB>file:line<TAB>text" for an added one.
skips=$(tdiff -U0 | awk '/^\+\+\+ /{f=substr($0,7); next} /^--- /{next} /^@@/{split($3,a,","); n=substr(a[1],2)+0; next}
    /^-/{print "-\t" substr($0,2)} /^\+/{print "+\t" f ":" n "\t" substr($0,2); n++}' | grep -iE "$skip_re" \
  | awk -F '\t' '{ t = $0; sub(/^-\t|^\+\t[^\t]*\t/, "", t); gsub(/[[:space:]]+/, "", t) }
    $1 == "-" { gone[t]++; next } { loc[++k] = $2; txt[k] = t }
    END { for (i = 1; i <= k; i++) if (gone[txt[i]]-- <= 0) print loc[i] }' \
  | while IFS= read -r l; do printf '%s\n' "${l%:*}" | is_test | grep -q . && printf '%s\n' "$l"; done | head -n 10)
if [ -n "$skips" ]; then
  fail skipped-tests "$(printf -- '- skipped-tests: FAIL\n```\n%s\n```' "$skips")" \
    "tests newly skipped, or others silenced by .only, at:
$skips
Make the test pass instead. If the test itself is wrong, leave it as it was and report it."
else
  echo "- skipped-tests: pass" >> "$report.tmp"
fi
if [ -f "$fz/tests_sha" ]; then
  tsha=$(cat "$fz/tests_sha")
  edited=$(git diff --name-only --no-renames "$base" "$tsha" -- . "$skip" | while IFS= read -r f; do
    git diff --quiet "$tsha" "$tree" -- ":(top,literal)$f" || printf '%s\n' "$f"; done)
  if [ -n "$edited" ]; then
    fail tests-first "$(printf -- '- tests-first: FAIL\n```\n%s\n```' "$edited")" \
      "the tests written before the build were changed. Restore them from $tsha and fix the code instead:
$edited"
  else
    echo "- tests-first: pass" >> "$report.tmp"
  fi
fi

# These may be right, so they never block a builder; they ask for a human instead.
ask=""
deleted=$(tdiff --name-status --diff-filter=D | is_test | cut -f2 | head -n 5 | tr '\n' ' ')
[ -n "$deleted" ] && ask="tests-deleted ${deleted% }"
# Data destroyed for good, outside tests, docs and a migration's own down/rollback part.
drop_re='drop[[:space:]]+(table|column|database|schema)[^a-z]|truncate[[:space:]]+table[^a-z]|delete[[:space:]]+from[[:space:]]+(["`]?[a-z0-9_.]+["`]?[[:space:]]*;|[a-z0-9_.]+["'"'"'`)])|(drop_table|drop_column|droptable|dropcolumn|dropschema|dropdatabase|remove_column|removecolumn|deletemodel|removefield)[[:space:]]*\(|remove_column[[:space:]]+:|drop_table[[:space:]]+:|deletemany[[:space:]]*\([[:space:]]*(\{[[:space:]]*\})?[[:space:]]*\)|flushall|flushdb'
destroys=$(printf '%s\n' "$added_lines" | grep -iE "^[^:]*:[0-9]+:.*($drop_re)" | grep -viE '^[^:]*(\.(md|mdx|txt|rst)|[._]down\.sql|/down\.sql):' \
  | grep -vE '^[^:]*:[0-9]+:[[:space:]]*(--|#|//|/?\*)' | cut -d: -f1,2 | while IFS=: read -r f n; do
    printf '%s\n' "$f" | is_test | grep -q . && continue
    awk -v n="$n" '{ l = tolower($0) }
      l ~ /(def|function|async|void|exports\.|const)[[:space:]]+(downgrade|down)([^a-z0-9_]|$)|exports\.down|^[[:space:]]*down[[:space:]]*[:(]|migrate:down|\+goose[[:space:]]+down/ { down = 1 }
      l ~ /(def|function|async|void|const)[[:space:]]+(upgrade|up)([^a-z0-9_]|$)|exports\.up|^[[:space:]]*up[[:space:]]*[:(]|migrate:up|\+goose[[:space:]]+up/ { down = 0 }
      NR == n { exit down }' "$f" && printf '%s:%s\n' "$f" "$n"; done | head -n 5 | tr '\n' ' ')
[ -n "$destroys" ] && ask="${ask:+$ask; }irreversible ${destroys% }"
[ -n "$ask" ] && echo "- needs a human: $ask" >> "$report.tmp"

# Same for diff size: a builder can't fix that by itself.
added=$(git diff --numstat --no-renames "$base" -- . "$skip" 2>/dev/null | awk '{a+=$1+$2} END{print a+0}')
new_lines=$(untracked | xargs -0 -r cat 2>/dev/null | wc -l | tr -d ' ')
diff_lines=$((added + new_lines))
echo "- diff size: $diff_lines lines${max_diff:+ (max $max_diff)}" >> "$report.tmp"
if [ -n "$max_diff" ] && [ "$diff_lines" -gt "$max_diff" ] 2>/dev/null; then
  ask="diff-size $diff_lines > $max_diff${ask:+; $ask}"
fi
own='^needs_human: (diff-size|tests-deleted|irreversible) '
if grep '^needs_human:' "$status" 2>/dev/null | grep -qvE "$own"; then
  : # set by someone else: it already stops the run, so never replace or clear it
elif [ -n "$ask" ]; then
  put needs_human "$ask"
elif grep -qE "$own" "$status" 2>/dev/null; then
  grep -vE "$own" "$status" > "$status.tmp" && mv "$status.tmp" "$status"
fi

mv "$report.tmp" "$report"
sha=$(git rev-parse --short HEAD)
if [ -z "$failed" ]; then
  put gates "pass @ $sha"; echo 0 > "$fz/blocks"; run_tree > "$fz/passed_tree"
  if [ "$ending" = done ]; then
    # Checked after the run, which may have just set needs_human.
    nh=$(sed -n 's/^needs_human: *//p' "$status" | head -1)
    [ -n "$nh" ] && { echo "workstyle gates: can't end the run as done while needs_human is set: $nh" >&2; exit 1; }
    finish done
  fi
  exit 0
fi
put gates "FAIL ($(echo $failed)) @ $sha"
if [ "$mode" = "--hook" ] && [ "$blocks" -gt 3 ]; then
  rm -f "$fz/armed"; : > "$fz/gates-failed"; put state gates-failed
  echo "workstyle gates still failing after 3 blocked stops; run marked gates-failed — see $report" >&2
  exit 0
fi
if [ "$mode" = "--run" ]; then
  [ "$ending" = done ] && echo "workstyle gates: can't end the run as done while gates fail — see $report" >&2
  exit 1
fi
{
  echo "workstyle gates FAILED:${failed} (attempt $blocks of 3). Fix these before finishing."
  echo "Don't weaken, skip or delete tests or checks to get past this. Full report: $report"
  printf '%s\n' "$tails" | tail -n 120
} >&2
exit 2
