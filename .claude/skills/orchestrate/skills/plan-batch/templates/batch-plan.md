<!-- For the session filling this in: replace every {{…}} slot and delete every comment like this one. -->

# Batch Plan: {{the goal in a few words}}

- **Approved by the user:** {{YYYY-MM-DD}}
- **Repo:** `{{owner/name}}`

## Goal

{{the user's goal, in a sentence}}

## Defaults and Limits

- **Default depth:** `{{full or light}}`
- **Default finish line:** `{{pull request or merged}}`
- **Limits:** {{each limit on this run, such as a time with its time zone after which no ticket starts, and any of the repo's "never" rules that bears on these tickets; or "None"}}

## Tickets

<!-- One row per ticket, in the order they run. "Depends on" holds issue numbers of earlier rows, or "None"; a dependency outside the plan goes in the ticket's block. No cell is empty. -->

| Order | Group | Issue       | Depth               | Finish line                  | Model                          | Review tier | Depends on                     |
| ----- | ----- | ----------- | ------------------- | ---------------------------- | ------------------------------ | ----------- | ------------------------------ |
| {{1}} | {{1}} | #{{number}} | `{{full or light}}` | `{{pull request or merged}}` | `{{sonnet, opus or as asked}}` | `{{tier}}`  | {{#number of each, or "None"}} |

<!-- One block per row, in the same order. The run copies it word for word into the brief of the ticket's agent. -->

### #{{number}}: {{title}}

- **What the run does:** {{what is built, and what is left alone}}
- **Your decisions:** {{each design choice the user settled, in full; or "None"}}
- **Overruled:** {{what the planner recommended, then the user's own words in quotes; or "None"}}
- **After the merge:** {{each step the user does by hand, and any earlier ticket whose merge may make this one need a rebase; or "None"}}

## Prepared by You

{{each sign-in, account, file or service the user has made ready, by its name and never its value, and for which ticket; or "None"}}

## Choices for Merging

<!-- Asked only where a row says `merged`. In a plan with no such row, every answer is "No" and the last is "None". -->

| Choice                                                                | Answer                                                      |
| --------------------------------------------------------------------- | ----------------------------------------------------------- |
| Merge a ticket when the repo runs no checks on its pull request       | {{No, or Yes for each issue number, with the user's words}} |
| Merge a fix pull request, opened when the checks after a merge failed | {{No, or Yes, with the user's words}}                       |
| Revert a merge whose checks still fail                                | {{No, or Yes, with the user's words}}                       |
| Manual steps already done                                             | {{each step, and the issue it belongs to; or "None"}}       |

## Repo Facts

| Fact                              | Answer                                                                                                           | Found in               |
| --------------------------------- | ---------------------------------------------------------------------------------------------------------------- | ---------------------- |
| Check command                     | {{command}}                                                                                                      | {{file, or "default"}} |
| What a fresh worktree needs first | {{commands and files, or "Nothing"}}                                                                             | {{file, or "default"}} |
| Merge rule                        | {{who, method and any tool, or "None stated"}}                                                                   | {{file, or "default"}} |
| Checks after a merge              | {{each by name, how to watch it, and any condition on when it runs, such as the paths that start it; or "None"}} | {{file, or "default"}} |
| A ticket the run skips            | {{what to do with it}}                                                                                           | {{file, or "default"}} |
| Text written to GitHub            | {{the rules in a line or two}}                                                                                   | {{file, or "default"}} |
| The run issue's label             | {{`batch-run`, or the repo's own name for it}}                                                                   | {{file, or "default"}} |

## Left Out

<!-- For the reader only: the run does not use it. Replace the table with "None." if nothing was left out. -->

| Issue       | Why                                                    |
| ----------- | ------------------------------------------------------ |
| #{{number}} | {{the reason, with the user's words if they chose it}} |
