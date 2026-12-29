# Finish Procedure

Take one ticket from its open pull request to a merge whose checks have passed, or that has none, **unattended**. Checks decide each step, and time passing never does: no pull request is merged because a wait was long.

**Contents:** [Readers and Settings](#readers-and-settings), [Permission](#permission), [Steps](#steps), [A Failed Check Before the Merge](#a-failed-check-before-the-merge), [A Failed Check After the Merge](#a-failed-check-after-the-merge), [Stops](#stops), [Record](#record)

## Readers and Settings

"You" is the main session, and only the main session. Follow this file only for a ticket whose finish line is `merged` and that has a pull request. A ticket that ended "skipped" or "stopped" has nothing to finish.

| Term below         | A single ticket                                                          | A ticket of a batch                                                                             |
| ------------------ | ------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------- |
| The user's choices | The run's free text                                                      | The plan: its "Choices for Merging", its limits, its repo facts, and the ticket's row and block |
| The report         | Your own notes file and the review's audit                               | The ticket agent's report                                                                       |
| The fixer          | The builder of the code at fault, resumed; you yourself at depth `light` | The ticket's agent, resumed                                                                     |
| The worktree       | The one you are in                                                       | The path in the ticket agent's report                                                           |
| The record         | The closing message                                                      | The ticket's comment on the run issue, and that issue's body                                    |

- **Plugin files** are named by their path from the plugin's root, the parent of the `procedures/` folder that holds this file.
- **Unattended:** ask the user nothing. Take the option you would recommend on an open choice, and record it with the alternative turned down.
- **The repo's rules win** on how to merge and what proves a merge good.
  - This file fixes the sequence and the stops.
  - A batch's plan already gives those rules.
  - For a single ticket, find them as `references/repo-rules.md` says, but read each file from the default branch, since your worktree holds the ticket's own edits: `git fetch origin`, then `git show origin/<default branch>:<path>`.
  - Before a single ticket's merge, compare those files with `git diff origin/<default branch>...HEAD -- <path>`. Where the ticket's branch changes a rule on who may merge, how, or which checks must pass before or after, stop at the pull request and say which. A workflow file counts where it is what answers that.
- **Resume a fixer with SendMessage.** It keeps its context and its worktree. If it cannot be resumed, launch a new agent in its place, with a brief that names the branch, the pull request and the notes file. In a batch it starts in a worktree of its own, as a ticket's agent does:
  - it merges the pull request's branch into its own, and pushes with `git push origin HEAD:<pull request's branch>`;
  - its branch, worktree and report are the ones this file means from then on, and the earlier worktree is kept and listed.
- **Where you are the fixer,** do its work yourself, and record what it would have reported.

## Permission

- **What gives it:** the user typed the `ticket` skill with `merged`, or the `batch` skill with a plan that records `merged` for this ticket. That is their instruction to merge this ticket's pull request.
- **What it reaches:** that one pull request. Any other, a fix pull request included, needs the user's choices to cover it in words.
- **Who holds it:** you. No subagent merges, and no brief or message asks one to.
- **A repo rule that reserves merging for the user** is met by that instruction.
- **A repo rule that forbids an agent to merge whatever the user typed** is not: stop at the pull request and say so.

## Steps

### 1. Wait for CI

Look at the pull request first: `gh pr view <pr> --json state,headRefOid,mergeCommit`.

- **`MERGED`** (a resumed run): record the merge if it is not recorded yet, then go to step 4.
- **`CLOSED`:** stop at the pull request.
- **`OPEN`:** keep `headRefOid` for step 3. It must be the branch's last commit, as `git rev-parse <branch>` gives it, so that you do not read an older commit's checks. If it differs, look again, then have the fixer push what is missing. A commit this run did not make is a stop at the pull request.

Then run `timeout <limit> gh pr checks <pr> --watch` with the Bash tool's `run_in_background`. The harness wakes you when the command exits, so do not poll.

**Every watch in this file has a limit,** since `gh` goes on watching a check that waits for a person or a runner:

- **Its length** is twice the longest time the same checks took before, at least 10 minutes, and one hour where there are no earlier runs. Read the earlier times from:
  - the repo's last few merged pull requests: `gh pr checks <pr> --json name,startedAt,completedAt`;
  - in step 4, its last few merges: `gh run list --workflow <name> --json createdAt,updatedAt`.
- **Exit code 124 means the limit was reached,** not that a check failed. Read the state, then apply the table.
- **Where the machine has no `timeout`,** start the watch without it and a background `sleep` of that length beside it. If the `sleep` ends first, stop the watch with `TaskStop` and go on as for 124.

Afterwards read the result with `gh pr checks <pr> --json name,state,bucket,workflow,link`, and take the first row that applies:

| Result                                                          | What to do                                                                     |
| --------------------------------------------------------------- | ------------------------------------------------------------------------------ |
| Any `bucket` is `fail` or `cancel`                              | [A Failed Check Before the Merge](#a-failed-check-before-the-merge)            |
| Any has the `state` `WAITING`                                   | It needs a person's approval, which is the user's: stop at the pull request    |
| Any other is `pending`                                          | Watch once more. If that watch reaches its limit too, stop at the pull request |
| "no checks reported", or every one `skipping`                   | Find out below whether checks are late or do not exist                         |
| A check that should run on this pull request is not in the list | It is late: go by "Checks should run and have not appeared" below              |
| The rest are `pass`, or `pass` and `skipping`                   | CI is green: go to step 2                                                      |

**Late or none:** read which workflows the repo runs on a pull request, and look at `gh pr checks` on its last few merged ones.

- **Checks should run and have not appeared:** look again until they do. If they still have not started after far longer than on those pull requests, stop at the pull request.
- **None run on this pull request:** merge only where the user's choices record that this ticket may merge without them. The results of the ticket procedure's step 7 on the hash you kept then stand in for CI. All must have passed, and a check that could not run did not pass. Otherwise stop at the pull request and say that the repo ran no checks on it.

Done when CI is green on the hash you kept, or the user's recorded choice and passing step 7 results stand in.

### 2. Check the Review

Read the report for BLOCKER and CRITICAL findings. A disputed one counts as unfixed.

- **Any unfixed:** stop at the pull request.
- **The report does not say:** ask the ticket's agent, or read the review's audit. Never take silence as none.
- **A review was due and did not run, or its report could not be read:** stop at the pull request.
- **No review ran because the repo's rules say this change needs none:** go on, and record it.

Done when the report shows none unfixed, or shows the rule that made a review unnecessary.

### 3. Merge

Use the `merging-pull-requests` skill, with these answers to what it would ask:

- **Method:** the first of these that gives one.
  1. The repo's rules.
  2. The merge rule in the user's choices.
  3. The method most of the repo's last five merged pull requests used, recorded as a choice. List them with `gh pr list --state merged --limit 5 --json number,mergeCommit`, and read each merge commit with `gh api repos/{owner}/{repo}/commits/<sha>`:
     - two `parents`: a merge commit;
     - one, with a headline that ends in `(#<number>)`: a squash;
     - one, with any other headline: a rebase.
  4. With no merged pull request to copy, a method the repo allows (`gh repo view --json mergeCommitAllowed,squashMergeAllowed,rebaseMergeAllowed`), a merge commit first. Record it as a choice.
- **The commit:** where you merge with `gh pr merge`, add `--match-head-commit <the hash from step 1>`, so that only what CI checked is merged.
- **A manual step that must come before the merge:** stop at the pull request, unless the user's choices say it is done.
- **Its closing offer** to post the manual steps on the issue is skipped. The steps go in the record.

Do not pass:

- `--admin`, which goes past the repo's requirements;
- `--auto`, which merges later with nobody checking;
- `--delete-branch`, unless the repo's rules ask for it: it also deletes the local branch, which the worktree has checked out.

If GitHub refuses the merge:

- **A conflict, or a branch that must be up to date:**
  - Have the fixer merge the default branch in, repeat the ticket procedure's steps 6 and 7 for what a conflict touched, push, and report as after a fix.
  - Start again at step 1.
  - Do this once per pull request. It does not use up the one fix. Refused again, stop at the pull request.
- **Anything else,** such as a required approval, or a hook or permission check that refuses the command: stop at the pull request, with the refusal's exact text.

**In a repo with a merge queue,** the merge comes later than the command, so look again until it does, for no longer than twice step 1's limit. One still in the queue after that stops at the pull request. A pull request the queue removes for a conflict takes the first path above. One removed for a failed check goes to [A Failed Check Before the Merge](#a-failed-check-before-the-merge), and the run to read is the queue's own (`gh run list --event merge_group`).

Done when `gh pr view <pr> --json state,mergeCommit` shows `MERGED`. Keep the merge commit's hash, and record the merge now.

### 4. Wait for the Checks After the Merge

**Find what should run,** from the first of these that says:

1. The plan's repo facts, in a batch.
2. The repo's rules.
3. The repo's workflows that start on a push to the default branch, or after another workflow.

**Narrow that list to this merge,** since it may name checks for the whole repo that this change does not start:

- List the files the pull request changed: `gh pr diff <pr> --name-only`.
- For each check on the list, read its workflow's triggers, path filters and conditions, and any condition the plan or the repo's rules give for it.
- Drop a check that this merge does not start, and record why. Where you cannot tell, keep it.
- What is left is what this step calls expected. With none left, nothing is expected.

**Find what did run:** `gh run list --commit <merge commit> --json databaseId,workflowName,event,status,conclusion,url`.

- Leave out runs the merge did not start, such as those whose `event` is `schedule` or `issues`.
- For checks from outside GitHub Actions, read `gh api repos/{owner}/{repo}/commits/<merge commit>/check-runs` and `.../status`. A `status` with a `total_count` of 0 says `pending` and means none.

**Wait for each run:** `timeout <limit> gh run watch <run-id> --exit-status` with `run_in_background`, one command per run, with the limit of step 1.

- **Where the token cannot use it** (a fine-grained one cannot), run this in the background instead: `timeout <limit> bash -c 'until [ "$(gh run view <run-id> --json status --jq .status)" = completed ]; do sleep 30; done'`.
- **After exit code 124,** read the run with `gh run view <run-id> --json status,conclusion`, then apply the table. A `status` of `waiting` means it waits for a person's approval.
- **A check from outside GitHub Actions** is watched the way the repo's rules say, with the same limit.

**List again after the last one ends,** since a deploy can start its smoke tests as a new run. Repeat until a list shows nothing new and everything expected has run, or a wait has reached its limit. Then take the first row that applies:

| Result                                                                                      | What to do                                                                                     |
| ------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------- |
| A run waits for a person's approval                                                         | Stop the whole run: the approval is the user's                                                 |
| One was cancelled because a newer push to the default branch replaced it                    | Wait for the newer commit's run instead, and record it: a re-run could deploy the older commit |
| Any other ended in something other than `success`, `skipped` or `neutral`                   | [A Failed Check After the Merge](#a-failed-check-after-the-merge)                              |
| Something expected has not started, or any run has not finished                             | Wait once more, for the length of a limit; if that is still so, stop the whole run             |
| An expected one ended `neutral`, or `skipped` with no condition of its own that explains it | It proved nothing, and nothing failed that a fix could mend: stop the whole run                |
| Nothing is expected, and two looks a minute or more apart find nothing                      | Record "none found", with where you looked, and go to step 5                                   |
| Every run ended in `success`, `skipped` or `neutral`                                        | They pass: record each expected one that its own condition skipped, and go to step 5           |

**In a batch, the next ticket's reading may start meanwhile.** Its agent does steps 1 to 4 of the ticket procedure, then holds until you message it. Nothing but a permitted fix or revert is merged until these checks pass.

Done when every check the merge started has passed, or "none found" is recorded.

### 5. Remove the Worktree

Remove it only after step 4 is done. `git worktree remove` itself refuses a worktree with modified or untracked files.

- **In a batch:** first copy the ticket's notes, and any review files that could not be stored, beside the plan again as `procedures/batch.md` "Take Its Report" says, since removing the worktree deletes them. Once the copies exist, `git worktree remove <path>`, alone in its own call.
- **A single ticket:** leave the worktree first with the harness's worktree tool (`ExitWorktree` with `action: "keep"`), then run `git worktree remove <path>`, alone in its own call. The tool's own `remove` also deletes the branch, and refuses while the branch has commits that a squash left out of the default branch.
- **Keep the worktree and list it with the reason** in any of these cases, and never use `--force`:
  - it holds uncommitted files;
  - a command above refuses;
  - in a batch, one of those copies could not be made;
  - for a single ticket, the session did not enter it with the harness's worktree tool, and so cannot leave it.

The local branch stays, and the record names it.

Done when `git worktree list` no longer shows it, or the record lists it as kept.

## A Failed Check Before the Merge

The ticket's pull request gets one re-run and one fix in all, not one for each check. Read the failure first: `gh run view <run-id> --log-failed`.

1. **Re-run, only if the failure is outside the change,** such as a network fault or a test that the change cannot reach: `gh run rerun <run-id> --failed`, then step 1 again. Record why you judged it outside. In a batch, where the log does not settle it, ask the ticket's agent, who knows the change. A failure inside the change goes straight to the fix.
2. **One fix.** Send the fixer the check's name, its link and the lines of the log that show the failure. It fixes the cause on the same branch, repeats the ticket procedure's steps 6 and 7 for what the fix touched, pushes, and reports the new commit and whether any BLOCKER or CRITICAL finding is now unfixed. Then go back to step 1.
3. **Stop** at the pull request if a check still fails.

## A Failed Check After the Merge

Nothing but a permitted fix or revert is merged from here until the checks pass. Where a step sends a fix or revert pull request to "stop at the pull request", leave that one open instead: an open fix goes to item 4 below, and an open revert ends the whole run.

1. **One re-run:** `gh run rerun <run-id> --failed`, then wait as in step 4. A check from outside GitHub Actions is re-run the way the repo's rules say. Where there is no way, or the rules forbid it, go to the fix.
2. **One fix pull request,** from the fixer, in the same worktree:
   - branch from the fetched default branch;
   - fix the cause;
   - do the ticket procedure's steps 6, 7 and 9 for the fix, its review included;
   - open a pull request that refers to the ticket with `Refs`, its body holding the sections of the ticket procedure's step 10, the table of choices to confirm or change included;
   - in a batch, name the run issue in its Summary with no closing keyword;
   - report as for a ticket.
3. **Wait for the fix's CI,** as in step 1. It gets one re-run, and no fix of its own.
   - **Where the user's choices say in words that a fix pull request may be merged,** take it through steps 2 to 5.
   - **Otherwise leave it open:** the permission covers the ticket's pull request only.
4. **Where the fix is left open, cannot be made, or fails a check before or after its own merge,** the checks still fail:
   - **The user's choices say in words that a merge may be reverted:** do [The Revert](#the-revert), then stop the whole run, whatever came of it.
   - **Otherwise make no revert** and stop the whole run. Name a revert in the record as an option the user has.

### The Revert

The recorded choice covers the ticket's merge, and the fix's where that was merged too. Revert the fix first, then the ticket, each by steps 1 to 3, and do step 4 once, after the last.

1. **Open the revert pull request:** `gh pr revert <pr> --title "<title>" --body-file <file>`.
   - The body names the ticket with `Refs`, the check that failed with its link, and the user's choice in their words. In a batch it also names the run issue with no closing keyword.
   - Where `gh pr --help` does not list `revert`, have the fixer make it: a branch from the fetched default branch, `git revert` of what the merge added (`-m 1` for a merge commit; each commit, newest first, for a rebase), a push, and a pull request with that body.
   - Where the revert conflicts or is refused, go no further.
2. **Wait for its CI,** as in step 1 of [Steps](#steps).
   - A revert that GitHub made has no local branch, so keep its `headRefOid` as it stands.
   - Where no checks run on it, that step's rule for "None run on this pull request" applies, with the fixer running the ticket procedure's step 7 on that commit.
   - It gets one re-run and no fix. If a check still fails, leave it open and go no further.
3. **Merge it,** as in step 3 of [Steps](#steps). It gets no review of its own unless the repo's rules ask for one.
4. **Wait for the checks after it,** as in step 4 of [Steps](#steps), but start no re-run, fix or further revert if they fail.

**Record** each revert's pull request, merge commit and checks, or how far it got and why. Name for the user a fix pull request that is still open, and the ticket's issue if the merge closed it, since its change is no longer on the default branch.

## Stops

A stop ends the waiting and the merging, never the record. Every stop keeps the worktree.

| Stop                | What it leaves behind                                                                                                                                          | What goes on                                                                                                           |
| ------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| At the pull request | The pull request unmerged, and open unless someone closed it; the default branch untouched                                                                     | In a batch, the next ticket that does not depend on this one. A single ticket run ends                                 |
| The whole run       | The default branch with a merge whose checks failed, or did not start or finish, or with that merge reverted, and any unmerged fix or revert pull request open | Nothing. A next ticket's agent that is holding is not resumed, and its worktree is listed as kept if it is still there |

**Record for either:** the check or rule that stopped it, its link, what was tried, and what the user has to do next. In a batch it goes in the ticket's comment and the run issue's body. In a single ticket run the closing message leads with it.

## Record

In a batch, write each item when it happens, in the formats of `references/run-issue.md`. In a single ticket run, keep them in the notes file until the closing message.

- **The merge:** its method, the merge commit, and what stood in for CI if nothing ran.
- **The checks after it:** each with its result and link, or "none found" and where you looked.
- **Re-runs, fixes and reverts,** each with its reason.
- **Choices made in the user's place,** each with the alternative turned down.
- **Manual steps for the user,** from `merging-pull-requests`: a batch repeats them in its closing report.
- **The worktree:** removed, or kept and why, and the branch's name. Paths on this machine never go on GitHub: a batch keeps them beside the plan.
- **Lessons for the config:** in a batch they join the run's one filing at its end. In a single ticket run, where step 11 has already filed, name them in the closing message.
