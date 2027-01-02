# Working on This Repo

This repo is the source of a `~/.claude/` folder. `.claude/CLAUDE.md` is the global instructions file that it deploys. Instructions for working on the repo itself go here.

- **Run `make check` before pushing.** CI runs the same command.
- **Change or add a test with every change to a script.** Tests are in `tests/`.
- **An edit takes effect only after a deploy.** Sessions load the deployed copies, including sessions in this repo, which also use the checkout's own hooks, rules and agents. Where a change needs a deploy, say so in the pull request.
- **After renaming, moving or deleting a skill,** commit it and run `make check`, which names every reference that broke. Deploying never deletes the old copy, so list it in the pull request for the user to delete. The check does not look in `tests/`, or at paths outside the skills' Markdown, so search for the old name there.
