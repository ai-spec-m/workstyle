# Changelog

What changed in each `workstyle` version, and why.

## 0.17.0 (2026-12-29)

### Added
- **Weakened tests are caught by the gates.** Newly skipped tests, `.only`, and edits to
  the tests written before a fix or refactor block the builder. A deleted test file asks
  for a human. *Why:* only the validator looked for this, and an agent can miss it.
  Loosened assertions are still the validator's job.
- **Irreversible changes ask for a human.** A dropped table or column, `TRUNCATE`, or a
  delete without a filter stops the run before it pushes. A migration's own rollback part
  doesn't count. *Why:* only a one-way architecture decision did, so a destructive
  migration that followed precedent went through. It matches text, so it can miss one or
  stop for a harmless one.
- **Must pass tests are proven able to fail.** The test-verifier briefly breaks the code
  and checks that the test notices. *Why:* feature tests are written after the code, so
  one that checks nothing would pass.
- **"Check these first" in the PR.** Changes to auth, money, migrations and similar are
  listed at the top. *Why:* the reviewer should look there before anything else.

### Fixed
- **Scripts broke in WSL or Linux when cloned on Windows**, because Git gave them Windows
  line endings. `.gitattributes` now keeps `.sh` files on LF.

## 0.16.0 (2026-12-29)

### Added
- **Model by difficulty.** The spec rates each task easy, normal or hard, and the worker's
  model follows. Failures move up a level. *Why:* simple edits don't need the most
  expensive model, and risky ones shouldn't get the cheapest.
- **Cross-check of review findings.** The advisor tries to disprove the validator's
  critical findings before a fix round; the validator keeps the final say. *Why:* one
  false alarm costs a whole build round.

## 0.15.0 (2026-12-29)

### Added
- **Disposable workers.** The spec is split into small build tasks, and each one goes to
  a fresh builder that reports to disk and is never reused. This covers features, fixes
  and refactors. *Why:* one builder carrying a whole spec in a single long session loses
  focus, and a crash loses more work.
- **Task briefs.** Just before each worker starts, the orchestrator writes it a design of
  at most 40 lines: goal, files, changes, context, tests. *Why:* workers spent their
  first steps re-reading the full spec, research and every earlier report.
- **Parallel hypothesis search** for bugs whose cause isn't proven: 2-4 read-only agents
  each try to disprove one cause before the spec is written. *Why:* fixing the first
  plausible cause wastes build rounds when it is the wrong one.
- **Design pattern decision.** The spec records apply, not now or none, with evidence,
  and the advisor checks it. *Why:* better designs were noted but never decided on.
- **`task-observer` skill.** After a multi-step task, a background agent looks back and
  updates the learned rules. *Why:* lessons were only saved when something obvious broke.
- **Learned rules load automatically** (`load-learnings.sh`), per repo and per user.
  A pattern the observer only noticed must be seen in two tasks before it applies, and a
  rules file committed to a repo is ignored. *Why:* the plugin should adapt to its user
  without a manual step, and without one bad run or a cloned repo steering it.
- **Goal and loop for ordinary chat tasks** (`rules/chat-tasks.md`): "done when" lines,
  then up to 3 rounds of work and checks. *Why:* only the pipeline had a goal. This is an
  instruction, not enforced by a hook.
- **Push check.** While a run is active, its branch can be pushed only if the gates
  passed on exactly what is committed. *Why:* this was only a rule in the prompt.
- **Cost log.** `factory-run.sh` adds cost, time, turns, rounds and workers per run to
  `.workstyle/factory-runs/costs.tsv`. *Why:* without it, nobody can tell whether a
  pipeline change saves money.

### Changed
- **Builder helpers are limited** to the same mechanical change across 5 or more files,
  with no shared files and at most 3 helpers. *Why:* parallel edits in one folder can
  clash, and small tasks rarely need them.
- **`capture-learning`** keeps short Active and Watching rule lists instead of an
  append-only log. Entries in the old format are converted at the next save and don't
  load until then.

### Fixed
- **The run lock never worked.** It stored the ID of a script that exits at once, so two
  sessions could arm the same run. It now stores the Claude session ID and expires after
  an hour of silence.
- **The design doc could be skipped** at the end of a run, because it needed
  `gates.sh --changed`, which stops working once the run has ended. It is now written first.
- **A gate test looked in the wrong folder on Windows**, because Git reports a different
  path there than the shell does.

### Removed
- **`review-learnings` skill.** *Why:* rules now apply by themselves. Say "forget that
  rule" to undo one.

### Known limits
- The new pipeline steps are prompt changes and haven't been through an end-to-end run.
- More tasks mean more dispatches and gate runs; the default $15 budget may be too low for
  large specs.
- A run that crashes in the middle of a task still can't resume by itself.
