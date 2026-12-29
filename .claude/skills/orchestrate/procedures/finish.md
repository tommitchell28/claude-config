# Finish Procedure

Take one ticket from its open pull request to a merge whose checks have passed, **unattended**. Checks decide each step, and time passing never does: no pull request is merged because a wait was long.

**Contents:** [Readers and Settings](#readers-and-settings), [Permission](#permission), [Steps](#steps), [A Failed Check Before the Merge](#a-failed-check-before-the-merge), [A Failed Check After the Merge](#a-failed-check-after-the-merge), [Stops](#stops), [Record](#record)

## Readers and Settings

"You" is the main session, and only the main session. Follow this file only for a ticket whose finish line is `merged` and whose pull request is open. A ticket that ended "skipped" or "stopped" has nothing to finish.

| Term below         | A single ticket                                                          | A ticket of a batch                                          |
| ------------------ | ------------------------------------------------------------------------ | ------------------------------------------------------------ |
| The user's choices | The run's free text                                                      | The plan: its limits, its repo facts and the ticket's row    |
| The report         | Your own notes file and the review's audit                               | The ticket agent's report                                    |
| The fixer          | The builder of the code at fault, resumed; you yourself at depth `light` | The ticket's agent, resumed                                  |
| The worktree       | The one you are in                                                       | The path in the ticket agent's report                        |
| The record         | The closing message                                                      | The ticket's comment on the run issue, and that issue's body |

- **Plugin files** are named by their path from the plugin's root, the parent of the `procedures/` folder that holds this file.
- **Unattended:** ask the user nothing. Take the option you would recommend on an open choice, and record it with the alternative turned down.
- **The repo's rules win** on how to merge and what proves a merge good. This file fixes the sequence and the stops.
- **Resume a fixer with SendMessage.** It keeps its context and its worktree. If it cannot be resumed, launch a new agent in its place, with a brief that names the branch, the pull request and the notes file.

## Permission

- **What gives it:** the user typed the `ticket` skill with `merged`, or the `batch` skill with a plan that records `merged` for this ticket. That is their instruction to merge this ticket's pull request.
- **What it reaches:** that one pull request. Any other, a fix pull request included, needs the user's choices to cover it in words.
- **Who holds it:** you. No subagent merges, and no brief or message asks one to.
- **A repo rule that reserves merging for the user** is met by that instruction.
- **A repo rule that forbids an agent to merge whatever the user typed** is not: stop at the pull request and say so.

## Steps

### 1. Wait for CI

Look at the pull request first: `gh pr view <pr> --json state,headRefOid,baseRefName,mergeCommit`.

- **`MERGED`** (a resumed run): go to step 4.
- **`CLOSED`:** stop.
- **`OPEN`:** check that `headRefOid` is the last commit the fixer or the report gave, so that you do not read an older commit's checks. Keep the hash for step 3.

Then run `gh pr checks <pr> --watch` with the Bash tool's `run_in_background`. The harness wakes you when the command exits, so do not poll. Afterwards read the result with `gh pr checks <pr> --json name,bucket,workflow,link`:

| Result                                                      | What to do                                                          |
| ----------------------------------------------------------- | ------------------------------------------------------------------- |
| Every `bucket` is `pass` or `skipping`, at least one `pass` | CI is green: go to step 2                                           |
| Any is `fail` or `cancel`                                   | [A Failed Check Before the Merge](#a-failed-check-before-the-merge) |
| Any is `pending`                                            | Watch again                                                         |
| "no checks reported", or all `skipping`                     | Find out below whether checks are late or do not exist              |

**Late or none:** read which workflows the repo runs on a pull request, and look at `gh pr checks` on its last few merged ones.

- **Checks should run and have not appeared:** look again until they do. If they still have not started after far longer than on those pull requests, stop.
- **None run on this pull request:** merge only where the user's choices record that this ticket may merge without them. The ticket procedure's step 7 results then stand in for CI, and must all have passed. Otherwise stop at the pull request and say that the repo ran no checks on it.

Done when CI is green on the hash you kept, or the user's recorded choice and passing step 7 results stand in.

### 2. Check the Review

Read the report for BLOCKER and CRITICAL findings. A disputed one counts as unfixed.

- **Any unfixed:** stop at the pull request.
- **The report does not say:** ask the ticket's agent, or read the review's audit. Never take silence as none.
- **No review ran because the repo's rules say this change needs none:** go on, and record it.

Done when the report shows none unfixed, or shows the rule that made a review unnecessary.

### 3. Merge

Use the `merging-pull-requests` skill, with these answers to what it would ask:

- **Method:** the first of these that gives one.
  1. The repo's rules.
  2. The merge rule in the user's choices.
  3. The method of the repo's most recently merged pull requests, recorded as a choice. Take the merge commits from `gh pr list --state merged --limit 5 --json number,mergeCommit`, then read each with `gh api repos/{owner}/{repo}/commits/<sha>`: two `parents` is a merge commit; one is a squash where the headline ends in `(#<number>)`, and otherwise a rebase.
  4. With no merged pull request to copy, a method the repo allows (`gh repo view --json mergeCommitAllowed,squashMergeAllowed,rebaseMergeAllowed`), a merge commit first. Record it as a choice.
- **The commit:** where you merge with `gh pr merge`, add `--match-head-commit <the hash from step 1>`, so that only what CI checked is merged.
- **A manual step that must come before the merge:** stop, unless the user's choices say it is done.
- **Its closing offer** to post the manual steps on the issue is skipped. The steps go in the record.

Do not pass:

- `--admin`, which goes past the repo's requirements;
- `--auto`, which merges later with nobody checking;
- `--delete-branch`, unless the repo's rules ask for it: it also deletes the local branch, which the worktree has checked out.

If GitHub refuses the merge:

- **A conflict, or a branch that must be up to date:** have the fixer merge the default branch in, repeat the ticket procedure's step 7 and push. Then start again at step 1. Do this once per pull request; it does not use up the one fix. If the merge is refused again, stop.
- **Anything else,** such as a required approval, or a hook or permission check that refuses the command: stop, with the refusal's exact text.

Done when `gh pr view <pr> --json state,mergeCommit` shows `MERGED`. In a repo with a merge queue that comes later than the command, so look again until it does, and treat a removal from the queue as a failed check before the merge. Keep the merge commit's hash, and record the merge now.

### 4. Wait for the Checks After the Merge

**Find what should run,** from the first of these that says: the plan's repo facts, the repo's rules, then the workflows that start on a push to the default branch or after another workflow.

**Find what did run:** `gh run list --commit <merge commit> --json databaseId,workflowName,event,status,conclusion,url`.

- Leave out runs the merge did not start, such as those whose `event` is `schedule` or `issues`.
- For checks from outside GitHub Actions, read `gh api repos/{owner}/{repo}/commits/<merge commit>/check-runs` and `.../status`. A `status` with a `total_count` of 0 says `pending` and means none.

**Wait for each run:** `gh run watch <run-id> --exit-status` with `run_in_background`, one command per run. Where the token cannot use it (a fine-grained one cannot), start a background command that ends when `gh run view <run-id> --json status` gives `completed`. Watch a check from outside GitHub Actions the way the repo's rules say.

**List again after the last one ends,** since a deploy can start its smoke tests as a new run. Repeat until a list shows nothing new and everything expected has run.

| Result                                                                                   | What to do                                                                            |
| ---------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------- |
| Every run ended in `success`, `skipped` or `neutral`, and each expected one in `success` | They pass: go to step 5                                                               |
| Any ended otherwise                                                                      | [A Failed Check After the Merge](#a-failed-check-after-the-merge)                     |
| Something expected has not started                                                       | Look again; if it still has not after far longer than on earlier merges, stop the run |
| Nothing is expected, and two looks a minute or more apart find nothing                   | Record "none found", with where you looked, and go to step 5                          |
| A run waits for a person's approval                                                      | Stop the run: the approval is the user's                                              |

**In a batch, the next ticket's reading may start meanwhile.** Its agent does steps 1 to 4 of the ticket procedure, then holds until you message it. Nothing more is merged until these checks pass.

Done when every check the merge started has passed, or "none found" is recorded.

### 5. Remove the Worktree

Remove it only after step 4 is done. `git worktree remove` itself refuses a worktree with modified or untracked files.

- **In a batch:** `git worktree remove <path>`, alone in its own call.
- **A single ticket:** leave the worktree first with the harness's worktree tool (`ExitWorktree` with `action: "keep"`), then run `git worktree remove <path>`, alone in its own call. The tool's own `remove` also deletes the branch, and refuses while the branch has commits that a squash left out of the default branch.
- **Keep the worktree and list it with the reason** when it holds uncommitted files, when either step refuses, or when you are still inside it because the session did not enter it with that tool. Never use `--force`.

The local branch stays, and the record names it.

Done when `git worktree list` no longer shows it, or the record lists it as kept.

## A Failed Check Before the Merge

Each pull request gets one re-run and one fix in all, not one for each check. Read the failure first: `gh run view <run-id> --log-failed`.

1. **Re-run, only if the failure is outside the change,** such as a network fault or a test that the change cannot reach: `gh run rerun <run-id> --failed`, then step 1 again. Record why you judged it outside. A failure inside the change goes straight to the fix.
2. **One fix.** Send the fixer the check's name, its link and the lines of the log that show the failure. It fixes the cause on the same branch, repeats the ticket procedure's steps 6 and 7 for what the fix touched, pushes, and reports the new commit and whether any BLOCKER or CRITICAL finding is now unfixed. Then go back to step 1.
3. **Stop** at the pull request if a check still fails.

## A Failed Check After the Merge

Nothing else is merged from here until the checks pass.

1. **One re-run:** `gh run rerun <run-id> --failed`, unless the repo's rules forbid repeating that run. If everything then passes, go on with step 4.
2. **One fix pull request.** The fixer branches from the fetched default branch in the same worktree, fixes the cause, repeats the ticket procedure's steps 6 and 7 for what it touched, and opens a pull request that refers to the ticket with `Refs`. Wait for its CI, as in step 1.
   - **Where the user's choices say in words that a fix pull request may be merged,** take it through steps 1 to 4, with its own report. If its checks pass, go to step 5.
   - **Otherwise leave it open:** the permission covers the ticket's pull request only.
3. **Stop the whole run** if the fix is left open, cannot be made, or does not pass.

**No revert,** unless the user's choices say so. Name it in the record as an option the user has.

## Stops

A stop ends the waiting and the merging, never the record. Every stop keeps the worktree.

| Stop                | What it leaves behind                                                                                | What goes on                                                                                      |
| ------------------- | ---------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------- |
| At the pull request | The pull request open and unmerged, the default branch untouched                                     | In a batch, the next ticket that does not depend on this one. A single ticket run ends            |
| The whole run       | The default branch with a merge whose checks failed or did not finish, and any fix pull request open | Nothing. A next ticket's agent that is holding is not resumed, and its worktree is listed as kept |

**Record for either:** the check or rule that stopped it, its link, what was tried, and what the user has to do next. In a batch it goes in the ticket's comment and the run issue's body. In a single ticket run the closing message leads with it.

## Record

In a batch, write each item when it happens, in the formats of `references/run-issue.md`. In a single ticket run, keep them in the notes file until the closing message.

- **The merge:** its method, the merge commit, and what stood in for CI if nothing ran.
- **The checks after it:** each with its result and link, or "none found" and where you looked.
- **Re-runs and fixes,** each with its reason.
- **Choices made in the user's place,** each with the alternative turned down.
- **Manual steps for the user,** from `merging-pull-requests`: a batch repeats them in its closing report.
- **The worktree:** removed, or kept and why, and the branch's name. Paths on this machine never go on GitHub: a batch keeps them beside the plan.
- **Lessons for the config:** in a batch they join the run's one filing at its end. In a single ticket run, where step 11 has already filed, name them in the closing message.
