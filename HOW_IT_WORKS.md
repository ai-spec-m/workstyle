# How workstyle works (plain English)

workstyle is your own set of Claude Code habits, packed so every repo gets them.
You install it once per machine, set up each repo once, then ask it to build features.

## The big picture

```mermaid
flowchart TD
    A[Install the plugin once per machine] --> B["/workstyle:init<br/>once per repo"]
    B --> B1[Learns how this repo is built<br/>and writes notes for Claude]
    B1 --> C["/workstyle:feature-factory &lt;ticket&gt;<br/>feature, bug fix or refactor"]

    C --> D[Reads the Jira ticket, tests and Figma design]
    D --> E[Looks at existing code]
    E --> F[Uses the Jira story as-is,<br/>or drafts one if missing]
    F --> G{Default: auto-approved<br/>--gated: you approve}
    G -- changes --> F
    G -- yes --> H[Writes the technical plan]
    G -- yes, bug with unclear cause --> G1[Several read-only agents each test<br/>one possible cause in parallel]
    G1 -- cause confirmed --> H
    G1 -- none after 2 rounds --> X
    H --> H1[Decides if a design pattern helps:<br/>apply, not now or none]
    H1 --> H2[Splits the plan into small build tasks]
    H2 --> I{Default: advisor check approves<br/>--gated: you approve}
    I -- changes --> H
    I -- yes, feature --> J[Writes a short brief for the next task,<br/>picks a model by difficulty,<br/>a fresh worker builds it, reports, is thrown away]
    I -- yes, fix or refactor --> T[Writes tests first:<br/>reproduce the bug or pin behaviour]
    T -- tests do their job --> J
    T -- otherwise --> X
    J --> J1{Task passes<br/>the checks?}
    J1 -- no, same worker fixes it --> J
    J1 -- still failing after 3 blocked stops --> X
    J1 -- yes, more tasks --> J
    J1 -- yes, last task --> K[Writes tests and proves<br/>they fail on broken code]
    K --> L[Runs all checks again<br/>types, lint, tests, build, no secrets]
    L --> M{Final review: failed checks<br/>or gaps against the goal?}
    M -- yes --> V{Second agent agrees<br/>the gaps are real?}
    V -- yes, fresh workers fix them,<br/>up to 3 rounds --> J
    V -- no, reviewer looks again --> M
    M -- no --> N[Commit + draft PR<br/>a human merges]
    N --> O[Writes the design doc LLD<br/>into architecture.local/]

    M -- still failing after 3 rounds --> X[Stops and explains why<br/>nothing is pushed]
    X --> O
    O --> P[Observer looks back at the run<br/>and updates your learned rules]
    P -. next session follows them .-> C
```

## The commands

| Command | When | What it does |
|---|---|---|
| `/workstyle:init` | Once per repo | Indexes the code, finds its layers and test commands, writes notes into `coding-patterns.local/` and `CLAUDE.md`. |
| `/workstyle:feature-factory <ticket>` | Per feature, fix or refactor | The full pipeline above, hands-off (the default). Anything risky stops the run instead of guessing. |
| `/workstyle:feature-factory --gated <ticket>` | Per feature, fix or refactor, with you | Same pipeline, but asks you to approve the story and the plan. |
| `/workstyle:lld` | Any time | Writes a design doc for work you just did into `architecture.local/`. |
| `scripts/factory-run.sh "<ticket>"` | Unattended | Runs the default pipeline with nobody at the keyboard; its exit code says done (0), handed off (3) or never started (4). |

## What happens on its own

- **Checks can't be skipped.** A hook (not Claude's judgement) blocks "done" while types, lint, tests or the build fail, or when a test was switched off to get there.
- **It decides on design patterns.** If a known pattern would clearly improve the code being changed, the plan uses it and says why. Bigger redesigns are only suggested.
- **Workers are disposable.** For features, bug fixes and refactors, each small build task gets a fresh worker with a one-page brief. It writes down what it did and is then thrown away, so no worker gets long and muddled.
- **It works on its own branch** (`ff/<ticket>`) and never touches a dirty working tree.
- **It never merges.** The best case is a draft PR that you review and merge.
- **Ordinary chat tasks get a goal too.** Ask for a multi-step feature, fix or refactor without the pipeline, and Claude first says what "done" means, then works and checks for up to 3 rounds. This is a rule it follows, not a hook that blocks it.
- **It adapts to you.** Your corrections become rules it follows from the next session. After each task a background observer also notes what went wrong; it acts on a pattern once it has seen it twice. Say "forget that rule" to undo one.
- **It can't do anything irreversible.** Force-push, pushing to the main branch, deleting history, deploying and publishing are blocked by a hook.
- **Everything it writes for itself stays local.** `.workstyle/`, `coding-patterns.local/`, `architecture.local/` and `.codegraph/` are never committed.

## When it stops instead of guessing (default mode)

- The plan needs a big design choice that is hard to undo.
- The advisor check says "block".
- A bug fix whose test can't reproduce the bug first.
- The change is bigger than the repo's size limit.
- It deletes a test file, or destroys data for good (drops a table or column, bulk delete).
- Checks still fail after 3 build attempts.

In each case it saves the work locally, writes `failure.md` with the reason, and pushes nothing.

## Where to look afterwards

| Folder | What's in it |
|---|---|
| `.workstyle/runs/<run>/` | Every step's output, the check report, `failure.md` if it stopped |
| `architecture.local/` | One design doc (LLD) per task, plus an index `README.md` |
| `coding-patterns.local/` | How this repo is built, one file per layer |
| The draft PR | Story, plan summary, check results, known issues |
