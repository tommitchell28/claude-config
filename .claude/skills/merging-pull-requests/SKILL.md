---
name: merging-pull-requests
description: >-
  Merges a GitHub pull request as the repo's own instructions say, then
  writes the manual steps left for the user so they can be followed with no
  further question. Use when the user says "merge it", "merge the PR", "merge
  when ready", "land this", "ship it", or any phrasing that ends in merging a
  pull request.
---

# Merging pull requests

## Merge

Merge as the repo's instructions say. Where they are silent on something the merge needs, ask.

## Find the manual steps before merging

Look in the linked issue, the pull request body, the docs and code the change touched, and what the merge starts (such as a deploy). Show the user any hazard, or any step that must come first, before merging.

## Write the steps

- Read what a step runs (script source, command `--help`) before describing it. A step copied from an issue is a claim, not a fact.
- Hazard first, above the steps, naming what it would destroy (for example: leaving a flag off deletes and recreates the user).
- One numbered step per action, in order, prerequisites included: which checkout, pulling the merge, signing in.
- Every command copy-pasteable in a code block, with its working directory. No placeholder left to guess.
- What success looks like: the exact line printed, or the state to look for.
- What the step:
    - changes
    - leaves alone
    - does if run twice (safe or not)
- A table of failures: message, meaning, what to do.
- How to record that it is done, where the repo wants a record.
- An optional check afterwards, where one exists.

## No assumptions

- Each fact says where it came from: script, issue, doc, or measured in this session.
- Say what was not verified.
- Find each unknown. If you can't, give the command that finds it, or state it as unknown.
- When there are no manual steps, say so and list the places checked.

## Closing message

In this order:

1. Outcome of the merge.
2. Hazard.
3. Manual steps.
4. What the merge started and how to watch it.
5. What was left on disk or the remote.

End with a one-line offer to post the steps on the linked issue. Post without asking only where the repo's instructions say records are kept there.
