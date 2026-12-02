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

Merge as the repo's instructions say; ask where they are silent.

Before merging, find any manual steps the merge leaves for the user: check the linked issue, the pull request body, the changed docs and code, and anything the merge starts. Raise hazards and steps that must come before the merge first.

Write the steps so the user can follow them without asking a follow-up question. Verify each step against what it runs, not against the issue. Lead with any hazard, and say what you did not verify. If there are none, say so and name where you looked.

Close with the outcome, the steps, and what the merge started. Offer to post the steps on the linked issue.
