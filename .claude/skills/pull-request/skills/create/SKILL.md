---
name: create
description: Opens a GitHub pull request for the current branch, linked to the issue it resolves. Pushes the branch if needed. Use when work is ready to go up for review.
---

# Opening a Pull Request

**Every pull request body says which issue it resolves,** under `## Linked issue`. Where there is none, the section says `None`.

## Linked Issue

- **Find it** in what the caller gave you, the conversation, the branch name or the commits.
- **Check every number** with `gh issue view <number> --json title,state,url`, adding `--repo owner/repo` for another repository. The command also succeeds for a pull request, and a mistyped number can be a real issue, so check that the URL contains `/issues/` and that the title fits the work.
- **Choose the keyword on purpose,** unless the caller gave one:
  - `Closes` when merging finishes everything the issue asks for. GitHub then closes the issue, but only if the pull request targets the default branch.
  - `Refs` when something is left to do, or when you are not sure.
- **Give each issue its own keyword and line.** `Closes #12, #13` leaves #13 open. For another repository, write `Closes owner/repo#12`.

Ask the user only when you find no issue, or when the number does not fit the work. "None" is a complete answer. In an unattended run, ask nothing: write `None` where no issue fits, and report it.

## Branch

- **On the default branch,** create a branch for the work and carry on.
- **Target the default branch** unless told otherwise.
- **Commit changes that belong to the work,** and leave any others alone.
- **Push before creating the pull request.**

## Title and Body

Follow the repository's convention for titles. Where it has none, write a plain imperative summary of under 70 characters.

```markdown
## Linked issue

Closes #12

## Summary

- What changes, and why

## Test plan

- [x] A check that was run and passed
- [ ] A check still to do
```

- **Put any other sections** between the Summary and the Test plan.
- **Tick a check only if you ran it** on the change as it now stands.
- **Write the body to a file** outside the repository with the Write tool, and pass it with `--body-file`. Run each git command in a call of its own. A session isolated in a worktree may refuse a compound command that mentions git, even in the body's text.

## Finishing

Open it ready for review, unless the user asked for a draft. Then stop: watching CI, commenting, labelling, assigning and merging are not part of this skill.

Report the link, and anything the user should know: a keyword you were unsure of, an issue to close by hand because the base is not the default branch, no linked issue, failing tests, debug code left in the change, or changes you left uncommitted.
