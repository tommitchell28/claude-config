---
name: ticket
description: Runs one issue unattended as an orchestrator, from reading it to an open pull request, and on through its merge when asked. Use when the user types /orchestrate:ticket with an issue. Takes the words light (the main session does the work itself) and merged (merge the pull request and wait for the checks after it), then free text for the run. Invoked only by the user. NOT for several tickets in one run, which are planned and run as a batch.
argument-hint: "issue-number-or-url [light] [merged] [instructions for the run]"
disable-model-invocation: true
---

# Running One Ticket

**Arguments:** `$ARGUMENTS`

## Settings

Read the arguments in this order:

1. **The issue:** the number or URL at the start, up to the first space and without trailing punctuation.
2. **The setting words,** straight after the issue, in either order:

   | Setting     | Default        | Word that changes it |
   | ----------- | -------------- | -------------------- |
   | Depth       | `full`         | `light`              |
   | Finish line | `pull request` | `merged`             |

3. **Free text:** everything from the first word that is neither. It is the user's instructions for this run.
   - A setting word that is plainly the start of a sentence belongs to the free text: "merged work in #12 is the base" sets nothing. Where that is unclear for `merged`, do not merge.
   - Free text never sets a setting: only its word does, in its place straight after the issue.
   - Where free text asks for a merge and `merged` was not typed there, do not merge. The closing message says that `merged` has to be typed straight after the issue.

Record the settings, and the free text word for word, in the notes file when the procedure has you start it.

## Run

1. Read `${CLAUDE_PLUGIN_ROOT}/procedures/ticket.md` in full and follow it as the main session, not in a batch, with the depth above.
2. **Where the finish line is `merged`,** read `${CLAUDE_PLUGIN_ROOT}/procedures/finish.md` at step 12 of the ticket procedure and follow it, before the closing message.
3. Send the closing message once, at the end. After a `merged` run it also gives what the finish procedure's "Record" section lists, and leads with a stop if there was one.

- **Permission to merge:** typing this skill with `merged` is the user's instruction to merge this ticket's pull request, and no other. It is given to the main session: no subagent merges.
- **Procedure locations:** copy the absolute path from this page into the brief of any agent that needs a procedure. The Bash tool's environment does not hold the plugin's variables.
- **One record:** open no issue to track the run. The pull request is its record.

## Examples

| Typed                                                 | Depth   | Finish line    | Free text                   |
| ----------------------------------------------------- | ------- | -------------- | --------------------------- |
| `/orchestrate:ticket 42`                              | `full`  | `pull request` | None                        |
| `/orchestrate:ticket 42 light merged`                 | `light` | `merged`       | None                        |
| `/orchestrate:ticket 42 light leave the schema alone` | `light` | `pull request` | "leave the schema alone"    |
| `/orchestrate:ticket 42 merge it when CI is green`    | `full`  | `pull request` | "merge it when CI is green" |
