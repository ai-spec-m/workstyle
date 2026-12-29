# my-workstyle-marketplace

A personal Claude Code marketplace holding `workstyle`: an autonomous,
language- and framework-agnostic SDLC pipeline that runs unattended
(`claude -p`) and stops with a truthful exit code instead of asking.

## Layout

```
.claude-plugin/marketplace.json       <- marketplace manifest (workstyle + pinned ponytail)
.github/workflows/ci.yml              <- validate --strict + script tests on every push
plugins/workstyle/
  .claude-plugin/plugin.json
  skills/init/                        <- /workstyle:init — one-time per-repo setup
  skills/feature-factory/             <- /workstyle:feature-factory [--gated] — the pipeline
  skills/lld/                         <- design doc from the real diff (end of every run)
  skills/adr/                         <- record an architecture decision in docs/adr/
  skills/capture-learning/            <- saves how you like work done as a rule; the only writer of the rules files
  skills/task-observer/               <- background look-back after each task; adapts the rules by itself
  agents/codebase-researcher.md       <- read-only map of existing code + rated precedent
  agents/story-writer.md              <- story + source-tagged TARGET GOAL
  agents/spec-writer.md               <- technical spec, shaped by ARCHITECTURE
  agents/backend-builder.md           <- one server-side task per worker; every task in a single-codebase repo
  agents/frontend-builder.md          <- one client-side task per worker, built against what backend actually built
  agents/test-verifier.md             <- tests per acceptance criterion / Xray scenario
  agents/implementation-validator.md  <- judges the diff against the goal (not the builders' claims)
  agents/advisor.md                   <- read-only second opinion: spec, validator findings, stuck loop, final diff
  rules/chat-tasks.md                 <- SessionStart: goal + loop rule for tasks asked for in chat
  hooks/hooks.json                    <- guards (PreToolUse) + gates (Stop/SubagentStop)
  scripts/gates.sh                    <- deterministic gates: gates.conf commands, secret scan, weakened tests,
                                         irreversible changes, diff size
  scripts/git-add-guard.sh            <- blocks force-push, push to default branch, reset --hard,
                                         clean -f, branch -D, deploy/publish/IaC, `git add .`/-A
  scripts/protected-file-guard.sh     <- opt-in: .workstyle/protected-files.conf
  scripts/type-safety-guard.sh        <- opt-in: TypeScript `any` ban (init enables it for TS repos)
  scripts/load-learnings.sh           <- SessionStart: loads the learned rules
  scripts/factory-run.sh              <- headless entry point
  scripts/*.test.sh                   <- regression tests for every script (no model calls)
  evals/headless-python-feature/      <- `claude plugin eval` case: a headless run must end `done`
```

## Install

```
claude plugin marketplace add <your-github-user>/<your-repo>
claude plugin install workstyle@my-workstyle-marketplace
```

Needs `bash` ≥ 4, `git`, `jq` and GNU coreutils (Linux or WSL). Without `jq` the
guards block every Bash/Edit/Write call rather than silently letting them through.
`gh` is needed only for the `draft-pr` finish policy.

Local testing without installing: `claude --plugin-dir ./plugins/workstyle`.

## Per repo, once: `/workstyle:init`

Detects everything from the repo's own files, never from a framework name:
- **Gate commands** (`.workstyle/gates.conf`): the typecheck/lint/test/build commands
  the repo's CI and manifests actually use, whatever the stack (npm, pytest, go,
  cargo, make, …). Each must be a single command.
- **Architecture** (`bff | fullstack | separate | single`) and **finish policy**
  (`local | draft-pr`) as two lines in `CLAUDE.md`.
- Optional: CodeGraph index, the matching LSP plugin, per-layer pattern docs in
  `coding-patterns.local/`, a `.workstyle/debt.md` of defects found.

Init never waits for an answer: unclear choices take the documented default and are
listed in its report. `.workstyle/`, `coding-patterns.local/`, `architecture.local/`
and `.codegraph/` go in `.git/info/exclude`, never `.gitignore`.

## Per feature: `/workstyle:feature-factory <ticket or request>`

Pipeline, on its own `ff/<slug>` branch: researcher → story → spec with
design pattern decision and build tasks (advisor check) → tests first (fix/refactor only)
→ **gates armed** → one fresh worker per task (backend, then frontend) → tests → validator (≤ 3 builder passes,
advisor on a stuck loop) → advisor final check → commit → finish policy → LLD.

- **Autonomous by default.** It never asks. The story is auto-approved (assumed lines
  go to Out of scope), the advisor's verdict is the spec gate, and every assumption is
  listed in the summary. `--gated` adds human approval after the story and the spec.
- **Hands off instead of guessing** on a one-way architecture decision, an advisor
  `BLOCK`, a failed tests-first check, a diff over `max_diff_lines`, a deleted test file, an
  irreversible change (dropped table or column, bulk delete), or `NEEDS HUMAN
  DECISION`. Work in progress is committed locally, `failure.md` says what a human must
  decide, and nothing is pushed.
- **Parallel hypothesis search.** For a bug whose cause isn't proven, 2-4 read-only agents
  each try to disprove one possible cause at the same time, before the spec is written.
- **Decides on design patterns.** For features, fixes and refactors, the spec says
  whether a design pattern would improve the code being touched and decides: apply,
  not now, or none. The advisor checks it, and the summary gives the reason. Large
  restructures are only suggested.
- **Disposable workers.** Every feature, fix or refactor is split into small build tasks. Each one
  goes to a fresh builder with a one-page brief (goal, files, changes, tests). It must
  pass the gates, writes its report to the run dir and is never reused. Fix rounds get fresh workers too. More tasks mean
  more dispatches and gate runs, so raise the headless budget for large specs.
- **Model by difficulty.** Easy tasks go to a cheaper model and hard ones to a stronger
  one; a task that fails moves up a level. Reviewers never use a cheaper model.
- **Agents check each other.** The validator judges the code without seeing the builders'
  claims, and the advisor tries to disprove its critical findings before a fix round.
- **Gates are hooks, not prompts.** Once armed (always before the first builder), a
  builder can't finish while any `gates.conf` command fails, a secret appears in the
  diff, a test is newly skipped, or the dependency audit fails. The hook trusts a copy of the config frozen
  outside the repo at run start. After 3 blocked stops the run is `gates-failed`.
- **Never merges, never force-pushes, never deploys.** `git-add-guard.sh` blocks it.
  Add your own forbidden commands in `.workstyle/forbidden-commands.conf`.
- No Jira writes. Jira/Xray/Figma are read once if their MCP tools are present; their
  text is fenced as untrusted data.

## Ordinary chat tasks

A multi-step feature, fix or refactor asked for in plain chat also gets a goal and a
loop: Claude states "done when" lines, works and runs the repo's checks for up to 3
rounds, then marks each line met or NOT MET. This is an instruction loaded at session
start (`rules/chat-tasks.md`), not enforced by the gate hooks; use the pipeline for that.

## Headless

```
cd <repo> && bash <plugin>/scripts/factory-run.sh "<ticket or request>" [budget-usd]
```

Runs `claude -p --permission-mode dontAsk` with an allowlist built from the repo's
`gates.conf`, logs to `.workstyle/factory-runs/<stamp>.jsonl`, and exits with the
run's real outcome. Each run also adds a line to `.workstyle/factory-runs/costs.tsv`: cost,
time, turns, builder rounds and workers used:

| Exit | Meaning |
|---|---|
| 0 | `state: done`: gates passed, committed (and draft PR if `draft-pr`) |
| 3 | handed off / failed / gates-failed: `failure.md` printed to stderr |
| 4 | the pipeline never started (no init, dirty tree, or skipped) |
| 5 | Claude stopped mid-run (budget, crash) |

## Learning

workstyle adapts to you by itself. After each multi-step task or pipeline run,
`task-observer` has a background agent look back at how it went and update up to 3
rules (the pipeline waits for it). `capture-learning` saves your corrections as you make
them. Rules load at the start of every session and go to every pipeline agent:

- `.workstyle/learnings.md`: rules for this repo, never committed. A committed copy is ignored.
- `${CLAUDE_PLUGIN_DATA}/learnings.md`: your preferences in every repo; survives plugin updates.

What you say yourself applies from the next session. A pattern the observer only noticed
waits under `## Watching` until a second task shows it again. Rules are told never to
weaken gates, guards, tests or approvals, and the hooks enforce those regardless. To undo
one, say "forget that rule" or delete its line. The plugin's own files are never edited.

## Developing the plugin

```
bash plugins/workstyle/scripts/gates.test.sh
bash plugins/workstyle/scripts/git-add-guard.test.sh
bash plugins/workstyle/scripts/edit-guards.test.sh
bash plugins/workstyle/scripts/factory-run.test.sh
bash plugins/workstyle/scripts/load-learnings.test.sh
claude plugin validate . --strict && claude plugin validate plugins/workstyle --strict
```

See `plugins/workstyle/evals/README.md` for the end-to-end eval.
