# Working on This Repo

This repo is the source of a `~/.claude/` folder. `.claude/CLAUDE.md` is the global instructions file that it deploys. Instructions for working on the repo itself go here.

- **Run `make check` before pushing.** CI runs the same command.
- **Change or add a test with every change to a script.** Tests are in `tests/`.
- **An edit reaches other projects only after a deploy.** Sessions in this repo load the deployed copies too, beside the checkout's own hooks, rules and agents. Where a change needs a deploy, say so in the pull request.
