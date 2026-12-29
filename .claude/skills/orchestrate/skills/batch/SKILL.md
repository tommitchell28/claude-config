---
name: batch
description: Runs an approved batch plan unattended, one ticket at a time with a fresh agent for each, merges the tickets the plan marks merged, and keeps one GitHub issue as the run's record. Run on a plan it already started, it resumes that run. Use when the user types /orchestrate:batch with the path of a plan. Invoked only by the user. NOT for one ticket with no plan, and NOT for choosing the tickets or writing the plan.
argument-hint: "path-to-plan"
disable-model-invocation: true
---

# Running a Batch

**The plan:** `$ARGUMENTS`

The argument is the plan's path and nothing else. With no path, or one that names no file, say so and stop: do not choose a plan for the user.

## Run

1. Read `${CLAUDE_PLUGIN_ROOT}/procedures/batch.md` in full and follow it as the main session.
2. **A plan that already has a pointer** in its run's folder is resumed, not started again. The procedure says how.
3. **After a compaction,** go first to that file's "After a Compaction or a Continue".

- **Permission to merge:** typing this skill with a plan that records `merged` for a ticket is the user's instruction to merge that ticket's pull request, to the level the plan records, and no other. It is given to the main session: no subagent merges.
- **The user's settings are the plan's.** This page adds none.

## Locations

| File                                            | Used by                                      |
| ----------------------------------------------- | -------------------------------------------- |
| `${CLAUDE_PLUGIN_ROOT}/procedures/batch.md`     | You                                          |
| `${CLAUDE_PLUGIN_ROOT}/procedures/finish.md`    | You, for each ticket the plan marks `merged` |
| `${CLAUDE_PLUGIN_ROOT}/procedures/ticket.md`    | Each ticket's agent                          |
| `${CLAUDE_PLUGIN_ROOT}/references/run-issue.md` | You and each ticket's agent                  |

Copy the absolute paths from this page into each agent's brief. The Bash tool's environment does not hold the plugin's variables.
