---
name: batch
description: Runs an approved batch plan unattended, one ticket at a time with a fresh agent for each, merges the tickets the plan marks merged, and keeps one GitHub issue as the run's record. Run on a plan it already started, it resumes that run. Use when the user types /orchestrate:batch with the path of a plan. Invoked only by the user. NOT for one ticket with no plan, and NOT for choosing the tickets or writing the plan.
argument-hint: "path-to-plan"
disable-model-invocation: true
---

# Running a Batch

**The plan:** `$ARGUMENTS`

The argument is the plan's path and nothing else, as in `/orchestrate:batch plans/my-batch.md`. With no path, or one that names no file, say so and stop: do not choose a plan for the user.

## Run

Read `${CLAUDE_PLUGIN_ROOT}/procedures/batch.md` in full and follow it as the main session.

- **A plan that already has a pointer** in its run's folder is resumed, not started again. The procedure says how.
- **After a compaction or a continue,** do what its section "After a Compaction or a Continue" says before acting on anything.
- **Permission to merge:** typing this skill with a plan that records `merged` for a ticket is the user's instruction to merge that ticket's pull request, to the level the plan records. Any other pull request, a fix one included, needs the plan to cover it in words. The permission is given to the main session: no subagent merges.
- **Settings come from the plan** and the user's own messages. This page sets none.

## Locations

| File                                            | Holds                                                 | Read by                                      |
| ----------------------------------------------- | ----------------------------------------------------- | -------------------------------------------- |
| `${CLAUDE_PLUGIN_ROOT}/procedures/batch.md`     | The run, from the plan to the closing report          | You                                          |
| `${CLAUDE_PLUGIN_ROOT}/procedures/finish.md`    | One ticket, from its open pull request past its merge | You, for each ticket the plan marks `merged` |
| `${CLAUDE_PLUGIN_ROOT}/procedures/ticket.md`    | One ticket, from its issue to an open pull request    | Each ticket's agent                          |
| `${CLAUDE_PLUGIN_ROOT}/references/run-issue.md` | The run issue's format, states and commands           | You and each ticket's agent                  |

Copy the absolute paths of the last two from this page into each ticket agent's brief. The Bash tool's environment does not hold the plugin's variables.
