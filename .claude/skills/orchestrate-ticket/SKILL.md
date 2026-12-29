---
name: orchestrate-ticket
description: Run one issue unattended as an orchestrator, from reading it to an open pull request. Subagents build and verify; the main session briefs and judges. Stops at the pull request.
argument-hint: "issue-number-or-url [instructions for the run]"
disable-model-invocation: true
---

# orchestrate-ticket

Take one issue from reading it to an open pull request, **unattended**, as an **orchestrator**.

**Arguments:** `$ARGUMENTS`. The issue, `<n>` below, is the number or URL they start with, up to the first space and without trailing punctuation: `requirements-context.sh --issue` refuses anything else. Text after it is the user's instructions for this run: follow them, and record in the notes file how.

- **Unattended:** ask the user nothing.
  - Make each decision the user would have been asked for.
  - Record it in the notes file, and show it in the pull request.
- **The repo's rules win.**
  - This skill fixes the sequence.
  - Checks, review tier and what a pull request shows come from the repo's `CLAUDE.md` files and the issue.
  - The defaults below apply where the repo is silent.
- **Every run works in its own worktree.** Another session may switch the checkout's branch.
- **Stop early only for a deliberate blocker:** a hook or guardrail that cannot be satisfied, or access that was withheld. Say what is done and what is not.

## Steps

### 1. Load `delegating-work`

It sets every subagent's brief, model and report.

### 2. Read the requirements

Read the issue yourself, and every document it names. Use `gh issue view <n> --json number,title,body,labels,comments` (off a terminal, `--comments` prints no body), or the form the repo's issue tracker document gives.

- **If the working tree has uncommitted changes, stop** and report them. They are someone's work.
- **Enter a worktree** for a branch off the up-to-date default branch before reading code. Use the harness's worktree tool, so the session itself is isolated, not only its agents. Name it for the issue; the branch becomes `worktree-<name>`, which is accepted.
  - A session already in a clean worktree at the default branch's tip uses it, and records that as a decision.
  - A session in any other worktree, behind the default branch or on a branch with commits, leaves it as it is and makes a new one: `git fetch origin`, then `git worktree add --no-track -b worktree-<name> <main checkout>/.claude/worktrees/<name> origin/<default branch>`, each in its own call, then the harness's worktree tool with that `path`. This is the one git command that may name a path in another checkout. Record it as a decision, and stop only if this fails too.
- **Install dependencies** before the first check, as the repo's documents say; a fresh worktree has none.
- **Check that the ports the checks need are free.** Where one is held, leave its process alone, choose spare ports, and put them in every brief.
- **Start the notes file** with the acceptance criteria. Write and append it with the Write or Edit tool.
- **Where the issue has no acceptance criteria,** derive them from its body, its comments by the repository's owner, members and collaborators, and the documents it names, and record that as a decision.

Done when every acceptance criterion is listed with how it will be measured.

### 3. Scout

Launch read-only agents in parallel, before any edit but never before step 2's worktree: an agent's working directory is fixed at launch.

- **A map of the code** for each area the issue touches.
- **The state before the change,** in whatever form the issue's checks will compare against, kept where no later step writes.
- **Open issues** that already cover something this run might raise, with the acceptance criteria of each sibling issue (same milestone or parent).

**A ticket that changes no code** (research, a write-up, a review of existing code) launches scouts only where they save you work:

- Your own reading replaces the map.
- The commit hash you start from is the state before.
- The open-issues check still applies.

Done when the map (or your reading), the state before and the list of open issues are in the notes file, and you have opened one item of the state before yourself and found it usable, or recorded the commit hash. Then make the capture's folder read-only (`chmod -R a-w`; `u+w` before deleting it), so that no later run of its script overwrites it. The capture cannot be retaken from the working tree once building starts; the base's code can still be served from a scratch copy (`delegating-work`, "In a Worktree") if a fix reaches something it does not cover.

### 4. Split

Cut the work into slices that one builder can finish and report on, shared pieces first. A requirement found only in a document enters a slice only once the siblings' criteria show no other issue owns it.

**Where the ticket asks for a selection,** split by decision too. The builder gathers a longlist with its evidence, edits nothing, and stops. You choose from the evidence, record that as a decision, and resume the same builder by SendMessage, so it keeps its measurements.

Done when the notes file lists the slices in order, each with the acceptance criteria it carries.

### 5. Build

Run the slices in order, one builder at a time. Judge each report before the next slice:

- Does it meet the acceptance criteria its slice carries?
- Does each departure from a default come with evidence you have looked at?

Done when every slice is built, its report judged, and its commits are on the branch.

### 6. Verify independently

An agent that built nothing measures every acceptance criterion and reports pass or fail with the measurement. A failure goes back to its builder, and the verifier measures again. After two rounds of fixing, one that still fails is a gap.

- **Every rule the issue states that decides what is shown, refused or computed is broken once at each place it is wired** (each route, each command), "a test covers X" criteria included. The verifier reports which breaks a test caught and which none did.
  - It works in a scratch copy, one break at a time, and runs the tests there unbroken first: a test that fails unbroken is listed apart, and never counts as catching a break.
  - Where a copy would need its own install, it breaks one file at a time in the worktree instead, with no other agent in it, restores the file, and shows a clean `git status` after.
  - An uncaught break goes to its builder for a test where the repo's rule on tests allows one; otherwise it is a gap.
- **A criterion met in name only is a gap,** even when its box can be ticked.

Done when every criterion passes, or is in the notes file as a gap with its reason.

### 7. Run the repo's checks

After measuring, the step 6 verifier runs the repo's full check command and reports the failures; a builder fixes them. Give the check its own agent only when it would crowd the verifier's time budget. Where the repo names no single command, run its tests, linter and type check.

- **A failure in a file the branch did not touch** is run once more, to a log of its own, before it goes to a builder.
- **Where a check cannot run in a worktree,** even by the table below, run the nearest one that can, and record the gap.

Done when the checks pass, or each remaining failure is shown to fail on the default branch too and is raised as out of scope.

### 8. Write the lessons down

A lesson is anything this run learned that the next run would need: a tool's quirk, a missing rule, a failed step and its workaround.

- **A lesson about the repo, its tools or its own skills** goes into the document or skill that describes that tool or step, committed on this branch. These edits are part of the ticket, not out-of-scope findings.
- **A lesson about config deployed from `claude-config`** (this or any other skill, hook, rule, output style, agent or the global `CLAUDE.md`), whichever repo the run is in, goes under a "Lessons for the config" heading in the pull request body, and step 11 files it. Do not change the config for it: the user decides.
- **A lesson about a third-party skill** is named in the closing message only.
- **A lesson learned later** is written down the same way before the pull request opens.

Done when each lesson is committed or in the notes file.

### 9. Review

Run the `reviewing-code` skill with `unattended`, at the tier the repo's rules give this change (`standard` where they give none). Skip this step where those rules say the change needs no review. Run it once; its own re-launch of a lens is part of that run.

- **Supply the issue:** pass `issue <n>`, since no pull request exists yet to give the requirements, and say in the pull request that you did.
- **Fix each finding,** by delegation, unless you can give a concrete reason it is wrong or out of scope. Brief the builder only once the review has stored its files, and give it the stored path, `raw/merged.md` beside `REPORT`, and the IDs to fix.
- **Keep a list** of the findings you dispute, each with that reason, and of any fix that changes scope or behaviour.
- **Repeat steps 6 and 7** for whatever the fixes touched. The verifier also:
  - runs again every check an acceptance criterion names, and any check the default branch's deploy runs that CI does not;
  - repeats each break that a test caught, where a fix deleted or narrowed that test;
  - compares with the base's code, served from a scratch copy, where a fix reaches code the state before did not cover.

**A ticket that asks for a review of existing code** makes that review its build, at step 5: run `reviewing-code` with `unattended` and `files <pathspec>...` for the files the ticket names, at the tier it gives.

- Its findings are the deliverable, not faults to fix on this branch.
- File one issue per row of the report's **Proposed issues** table only when the ticket says to; otherwise list them in the pull request.
- This step still reviews the branch whenever it has commits.

Done when every finding is fixed or on the disputed list, and steps 6 and 7 pass again.

### 10. Open the pull request

**Fetch the default branch first.** If it has moved, merge it into the branch, send conflicts to a builder, and repeat step 7 on the result. Say in the pull request which checks ran before the merge and which after.

Use the `creating-pull-requests` skill. Give it issue `<n>` with the closing keyword `Closes` (or `Refs` where the issue or the repo says the issue stays open after the merge, or where an output the issue lists is still owed when the pull request opens), and tell it the run is unattended, so it asks nothing. Write the body from the notes file, copying every review count from the review's audit, never from memory, with these as sections after its Summary:

- **What the issue or the repo's documents say a pull request shows.**
- **Each decision made in the user's place,** with where it is recorded.
- **Gaps:** criteria not met or met in name only, checks that could not run, and cases no rule covered.
- **Disputed review findings,** each with the reason.
- **Out-of-scope findings** and the issue raised for each.
- **Lessons for the config.**

Done when `gh pr view` shows the pull request with each item above in its body.

### 11. File the config lessons

Run the `config-feedback:file-issue` skill on step 8's config lessons. It applies its own bar, so it may file fewer, or none.

**Where the user's instructions for this run rule out other GitHub writes,** file nothing.

Done when the skill has reported what it filed or why nothing, or those instructions rule filing out.

### 12. Stop

Merging and cleanup are the user's: leave the worktree on disk. The closing message leads with anything only the user can give, then has:

- the pull request link;
- the worktree's path;
- the review's `REPORT` and `AUDIT` paths;
- the decisions that departed from the issue's defaults or earlier decisions;
- the issues opened;
- the link of what step 11 filed, or why it filed nothing;
- the lessons step 11 did not file, and any about a third-party skill;
- anything left undone.

## Throughout

- **Out-of-scope findings are raised, and left unfixed.**
  - Follow the repo's rule for raising them; where it has none, list them in the pull request.
  - Check step 3's list of open issues first, and add to one that covers the finding.
- **Hooks run on every commit.** When a hook changes files, stage them and commit again.

## When Something Goes Wrong

| Situation                                                                                          | What to do                                                                                                                                                                                                                                                                                                                                                   |
| -------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| The arguments start with no issue number or URL, no issue matches, or two match                    | Stop and say so                                                                                                                                                                                                                                                                                                                                              |
| The review refuses to run on a dirty tree                                                          | The tree was clean at step 2, so the files are this run's: commit or remove them, and re-run                                                                                                                                                                                                                                                                 |
| A shared tool is held by another session (a browser profile)                                       | Work round it, and record how as a lesson in step 8                                                                                                                                                                                                                                                                                                          |
| A subagent broke a rule its brief stated                                                           | Undo what can be undone, and name it in the pull request                                                                                                                                                                                                                                                                                                     |
| Step 2 cannot make a worktree                                                                      | Stop and say so                                                                                                                                                                                                                                                                                                                                              |
| A repo document says to ask the user, but does not reserve the decision                            | Take the option that leaves the user's files and processes untouched, and record it as a decision                                                                                                                                                                                                                                                            |
| The issue lists an output, a stop or a decision that only the user can give                        | Build everything that does not depend on it. Where the repo lets an agent decide, decide it and record it as a recommendation they have not accepted. Where the repo reserves it, do not build on it: write the options and a recommendation into the deliverable. Either way list what is owed under Gaps, use `Refs`, and lead the closing message with it |
| A check needs untracked files that only the main checkout holds, or the issue says to run it there | Stay in the worktree and read them through the repo's own setting for its root, or a scratch folder of links to them. Make a real copy of every folder that the check, or a step it runs, can write. Compare the main checkout's file count, and a hash of what must not change, before and after. Record it as a decision                                   |
