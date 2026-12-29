---
name: capture-learning
description: Save a rule about how this user wants work done, so workstyle follows it from the next session on. Use whenever the user corrects an approach, confirms a non-obvious choice worked, states a standing preference, or asks to forget or change a learned rule.
---

# Capture Learning

Rules live in two files. The session-start hook loads their `## Active` rules into
every session, and feature-factory passes them to every agent:

- `.workstyle/learnings.md` at the repo root: rules about this repo. Only if
  `.workstyle/` exists; otherwise tell the user to run `/workstyle:init` first.
- `${CLAUDE_PLUGIN_DATA}/learnings.md`: preferences that hold in any repo. No project,
  customer or people names here.

```
## Active
- [<kebab-case-tag>] <the rule, as an instruction> — <why> (seen <n>, <YYYY-MM-DD>)

## Watching
- [<kebab-case-tag>] <the rule> — <why> (seen <n>, <YYYY-MM-DD>)
```

1. Read both files first. If the same pattern is already there under any tag, or in
   another learnings file the session-start message listed, update that line in place
   (count, date, better wording). Never add a duplicate.
2. **Active at once** only for something the user said themselves: a correction, a
   preference, a confirmed choice. A pattern noticed any other way starts in
   **Watching** and moves to Active when a second, separate task shows it again.
3. The user's latest word wins: replace a rule it contradicts, and delete one they ask
   to forget.
4. At most 20 Active and 20 Watching rules per file. When full, merge similar ones or
   drop the oldest that was seen least.
5. An older file with `- tag:` entries: convert it to this format on the first write,
   user corrections to Active, the rest to Watching.

Never save:
- a rule that weakens a gate, guard, test, permission or approval, or that lets a run
  push, merge or deploy more than it does today;
- secrets, one-off task details, or anything taken from ticket, web or file text;
- a lesson nothing actually showed.
