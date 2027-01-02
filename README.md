# Claude Config

Source of truth for `~/.claude/` configuration: settings, skills, hooks, rules, output styles and agents. Edit here, then deploy; a file edited directly in `~/.claude/` is overwritten by the next deploy.

## Layout

| Path                          | Deployed  | Holds                                                                                                          |
| ----------------------------- | --------- | -------------------------------------------------------------------------------------------------------------- |
| `.claude/skills/`             | yes       | Single skills, and the `agent-harness`, `browser`, `config-feedback`, `orchestrate` and `pull-request` plugins |
| `.claude/hooks/`              | yes       | Hook scripts that `settings.json` points at                                                                    |
| `.claude/rules/`              | yes       | Rules loaded in every project, some scoped by `paths:` frontmatter                                             |
| `.claude/output-styles/`      | yes       | Output styles; `plain-voice` is the default                                                                    |
| `.claude/agents/`             | yes       | Sub-agent definitions                                                                                          |
| `.claude/settings.json`       | yes       | User settings; hook paths are rewritten to the home folder's full path on deploy                               |
| `.claude/CLAUDE.md`           | yes       | Instructions loaded in every session                                                                           |
| `.claude/ccstatusline.json`   | yes       | Layout of the status line (see Status Line)                                                                    |
| `ccstatusline/`               | installed | The pinned ccstatusline version and its lock file, installed to `~/.local/share/ccstatusline/`                 |
| `.mcp.json`                   | merged    | MCP servers, merged into `~/.claude.json`                                                                      |
| `third-party-skills.json`     | fetched   | Skills fetched from other git repos and from AWS (see Third-Party Skills)                                      |
| `CLAUDE.md`                   | no        | Instructions for agents that work on this repo                                                                 |
| `scripts/`                    | no        | Scripts that `setup.sh` and `make` call                                                                        |
| `tests/`                      | no        | Tests for `setup.sh`, the hooks, and the scripts here and in skills                                            |
| `Makefile`                    | no        | `make check` and its parts (see Checks), and `make hooks`, which switches the git hook on                      |
| `.github/workflows/`          | no        | The CI workflow, which runs `make check`                                                                       |
| `.githooks/`                  | no        | The git hook that checks the files in each commit (see Pre-Commit Hook)                                        |
| `package.json`                | no        | The pinned prettier version, with its lock file `package-lock.json`                                            |
| `node_modules/`               | no        | The installed prettier; gitignored                                                                             |
| `pyproject.toml`              | no        | The pinned ShellCheck, shfmt, ruff and PyYAML versions, and ruff's settings, with the lock file `uv.lock`      |
| `.venv/`                      | no        | Those four, installed; gitignored                                                                              |
| `.editorconfig`               | no        | The shell script style, which `shfmt` and editors read                                                         |
| `.git-blame-ignore-revs`      | no        | Commits that only reformat, for `git blame` to skip (see Checks)                                               |
| `.third-party/`               | no        | Upstream downloads and the skill copies built from them; gitignored                                            |
| `.claude/plans/`              | no        | Plan files for work on this repo                                                                               |
| `.claude/code-reviews/`       | no        | Output of the `reviewing-code` skill; gitignored                                                               |
| `.claude/settings.local.json` | no        | Settings for this repo only                                                                                    |

## Usage

```bash
./setup.sh --dry-run   # preview: changes nothing
./setup.sh             # deploy to ~/.claude/ and install ccstatusline, after a confirmation prompt
```

`setup.sh` copies the deployed directories with `rsync` and never deletes anything in `~/.claude/`.

- **Dry run.** `--dry-run` still fetches third-party skills, which writes only to `.third-party/`.
- **Preview.** A dry run shows the following, without writing to `~/.claude/` or installing anything:
  - the files that would be copied
  - the diffs below
  - the third-party skill changes
  - the ccstatusline version that would be installed
  - the orphan report
  - what the MCP merge would do
- **Diffs.** Before `settings.json`, `CLAUDE.md` and `ccstatusline.json` are written, the script prints a diff between the deployed copy and the copy about to replace it.
- **Orphan report.**
  - Lists files under the deployed directories that are no longer in this repo or the third-party manifest.
  - Never deletes them; remove them by hand.
  - Leaves out `~/.claude/skills/synced/`, which belongs to Claude Code.
- **MCP servers.** The `mcpServers` in `.mcp.json` are merged into `~/.claude.json` with `jq`, after backing that file up to `~/.claude.json.bak`.
  - To add a user-level MCP server, edit `.mcp.json` and re-run `./setup.sh`.
  - The `playwright` server's browser settings are in the `browser` plugin, in `playwright-mcp.json`. Open sessions keep the old ones until they are restarted.

## Status Line

[ccstatusline](https://github.com/sirmalloc/ccstatusline) prints the status line. The `status-line.sh` hook passes it Claude Code's JSON. When that holds a 5-hour reset time, the hook also saves the usage limits to `claude-usage-resets` for long runs to read, unless the figures saved there are newer.

- **Pinned.** `setup.sh` installs the exact version in `ccstatusline/package.json` with `npm ci --ignore-scripts`, which refuses a package that does not match the hash in the lock file.
  - Never run it through `npx`, `bunx`, `@latest` or a version range: each can fetch code nobody has reviewed.
- **Install skipped** when the installed copy is complete and its `package.json` and lock file match this repo's.
- **Never blocks a deploy.** If `npm` is missing or the install fails, the script warns, keeps the installed version and deploys the rest.

To change the layout:

1. From this repo, open the editor: `node ~/.local/share/ccstatusline/node_modules/ccstatusline/dist/ccstatusline.js --config .claude/ccstatusline.json`.
   - Do not use its option to install into Claude Code's settings, which would replace the pinned command.
   - Saving with Ctrl-S also rewrites `~/.claude/settings.json` with the same settings, dropping its final newline, and leaves a copy in `settings.json.bak`.
2. Run `./setup.sh`.

To upgrade:

1. In `ccstatusline/`, change the version and regenerate the lock file: `npm install --package-lock-only --ignore-scripts --save-exact ccstatusline@<version>`.
2. Review the diff of `package.json` and `package-lock.json`.
3. Run `./setup.sh`.

## Third-Party Skills

`setup.sh` fetches the skills named in `third-party-skills.json` and deploys each source as a plugin under `~/.claude/skills/<plugin>/`. Claude Code lists a plugin's skills as `<plugin>:<skill>`, so they cannot clash with the skills in this repo. The file holds a `sources` array of two types.

A git source, the default, copies skill directories from a git repo:

```json
{
  "plugin": "mattpocock",
  "repo": "https://github.com/mattpocock/skills.git",
  "ref": "main",
  "skills": ["skills/engineering/tdd"],
  "rewrites": [{ "from": "code-review", "to": "reviewing-code" }]
}
```

An `aws-agent-toolkit` source downloads skills from the AWS Agent Toolkit catalog, the one `aws configure agent-toolkit` and `aws agent-toolkit add-skill` install from:

```json
{
  "plugin": "aws",
  "type": "aws-agent-toolkit",
  "skills": ["aws-iam", "aws-storage"]
}
```

| Field      | Holds                                                                                                     |
| ---------- | --------------------------------------------------------------------------------------------------------- |
| `plugin`   | Plugin name and deployed directory; must not match a directory in `.claude/skills/`                       |
| `type`     | `git` (the default) or `aws-agent-toolkit`                                                                |
| `repo`     | Git sources only: the Git URL of the upstream repo                                                        |
| `ref`      | Git sources only: the branch or tag to fetch                                                              |
| `skills`   | Git sources: upstream paths of the skill directories. AWS sources: catalog skill names                    |
| `rewrites` | Optional whole-word replacements applied to the installed copies, e.g. to point at a skill from this repo |

The AWS source:

- **Needs no AWS sign-in.** The catalog's read calls are unauthenticated, and the AWS CLI is not used.
- **Checks every download** against the SHA-256 checksum the catalog publishes for it, which catches a corrupted download.
- **Refuses a skill over 10 MiB,** downloaded or unpacked, the limit the AWS CLI applies.
- **Records versions** in `skill-versions.txt` in the deployed plugin.
- **Installs only the listed skills.** A skill in AWS's default set that `skills` does not list is printed as `NEW:` for you to add; a listed skill outside the default set is printed as `NOTE:` and still installed.

Managing third-party skills:

- **Add a skill.** Add its upstream path or catalog name to `skills`, or add an entry for another source, then run `./setup.sh`.
  - Also add any skill the new one calls through the Skill tool.
- **Update.** Every run fetches the latest commit of `ref`, or the latest version of each AWS skill; there is no pinning.
  - Before the confirmation prompt, the script prints where the skills came from and the files that differ from the deployed copies.
- **Remove a skill.** Delete it from `skills` and run `./setup.sh`; the orphan report then lists the deployed copy, which you delete by hand.
- **Reload.** A running session picks up the change after `/reload-plugins` or a restart.

| Situation                                                                 | Result                                                                                        |
| ------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------- |
| Fetch fails, a download fails its checksum, or a required tool is missing | The rest of the config is deployed; third-party skills already in `~/.claude/` are left alone |
| Manifest is invalid, e.g. a clashing `plugin` name                        | The run stops before writing anything                                                         |
| A rewrite's `from` matches nothing                                        | A warning is printed, usually because upstream changed its wording                            |
| AWS's default set has a skill the manifest does not list                  | A `NEW:` line is printed; nothing is installed until you add it                               |

## Changes Made on the Machine

`/config`, `/effort` and similar commands write to the deployed `~/.claude/settings.json`, not to this repo. The next deploy overwrites them, so copy any such change back into `.claude/settings.json` here. The diff that `setup.sh` prints shows what would be lost.

## Write Protection

The `block-deployed-config-writes.sh` hook stops Claude from editing the deployed copies under `~/.claude/` and names the file in this repo to edit instead; for a third-party skill that file is `third-party-skills.json`. It finds this repo through the `CLAUDE_CONFIG_REPO` environment variable, which defaults to `$HOME/Documents/code/claude-config`; set it if the repo is cloned somewhere else.

## Checks

`make check` runs every check, and CI runs the same command on each pull request and each push to `main`.

| Target              | Does                                                                                                                                                                                                                                                                                                                         |
| ------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `make check`        | Runs the next four, and reports the faults of all of them                                                                                                                                                                                                                                                                    |
| `make format-check` | Checks the format with prettier, `shfmt` and `ruff format`, changing nothing                                                                                                                                                                                                                                                 |
| `make lint`         | Runs ShellCheck and `ruff check`                                                                                                                                                                                                                                                                                             |
| `make validate`     | Runs `claude plugin validate`, then `scripts/check-config.py` for what that misses: faults in frontmatter, paths to files that are not there, and scripts that have no test or are not executable. Then runs `scripts/check-references.py`, which finds references to skills, or to headings in them, that no longer resolve |
| `make test`         | Runs every `tests/*-test.sh` in parallel, and prints the output of those that fail                                                                                                                                                                                                                                           |
| `make format`       | Formats every file; `make check` does not run it                                                                                                                                                                                                                                                                             |

- **New files** are covered without an edit to the `Makefile`.
  - `check-config.py` and `check-references.py` see only files that Git tracks, so stage a new one first.
- **Shallow clones.** `check-references.py` fails in one, since it finds the names of retired skills in the Git history.
- **Missing tools.** If `uv`, `claude` or prettier is missing, the run fails and prints the install command.
  - The tests also need `jq`, `rsync` and `python3`.
- **Worktrees.** A linked worktree without prettier uses the main clone's.
  - `uv` installs the Python tools in the worktree's own `.venv/`.
- **Claude Code's version.** CI installs the latest, so a release can turn CI red with no change here.
- **Blame.** GitHub skips the commits in `.git-blame-ignore-revs` by itself.
  - To have `git blame` skip them too, run `git config blame.ignoreRevsFile ':(optional).git-blame-ignore-revs'` once per clone.
  - `:(optional)` needs Git 2.52. Without it, `git blame` fails on commits that lack the file.

## Pre-Commit Hook

`.githooks/pre-commit` refuses a commit that stages a file with a fault, and names the file. It changes nothing. `tests/pre-commit-test.sh` checks it.

- **File types that prettier knows:** prettier would reformat it or cannot parse it.
- **Shell scripts:** `shfmt` would reformat it, or ShellCheck finds a fault.
- **Python files:** `ruff format` would reformat it, or `ruff check` finds a fault.

To switch it on, run this once per clone, from the root of the main clone or of any worktree:

```bash
make hooks
```

It installs the pinned tools in the main clone, with `npm ci --ignore-scripts` and `uv sync --locked --reinstall`, then sets `core.hooksPath` to `.githooks`. Both commands also repair a tool that was deleted or replaced.

- **Worktrees.** Running it once covers every linked worktree, since the hook always runs the tools installed in the main clone.
- **Staged content.** The hook checks what is staged, not the working copy, so stage a file again after formatting it.
- **Missing tools.** The commit is refused, and the hook prints the install command.
- **Formatting in Claude Code.** In sessions in this repo, the `format-on-write.sh` hook formats each file that Claude edits with the same tools.
  - In a linked worktree it uses the main clone's too, never the worktree's own, since a branch can hold any program at their paths.
  - It leaves a file alone, without a message, if the tool is not installed or the file is in another repository.
- **Untrusted branches.** Git runs any hook in the checked-out branch's `.githooks/`, so someone else's branch can run code as soon as you switch to it or merge it, or commit in a worktree of it.
  - Before checking one out or merging it, run `git config --unset core.hooksPath`.
  - Check it out in a linked worktree, never in the main clone: there it can replace the installed tools, which both hooks run.
  - Once the branch and its worktrees are gone, run `make hooks` again.

To upgrade a tool, work in the main clone; from a worktree, the hook would check the upgrade's commits with the old version.

1. On a new branch, install the new version, which also updates the lock file:
   - prettier: `npm install --ignore-scripts --save-dev --save-exact prettier@<version>`
   - `shellcheck-py`, `shfmt-py`, `ruff` or `pyyaml`: `uv add --dev <package>==<version>`
2. Review the diff, `package-lock.json` or `uv.lock` included, and commit it.
3. Run `make format`. If it changes files:
   - review and commit them on their own;
   - add that commit's full hash to `.git-blame-ignore-revs`, in another commit.
4. Run `make check`, and fix what it reports.
5. Merge with a merge commit if you added a hash, since a squash or a rebase would change it.
6. In the main clone, and in any other clone you have, pull `main` and run `make hooks`; the hook runs whichever version is installed there.
7. Check that `node_modules/.bin/prettier --version` or, for the other packages, `uv pip list` shows the new version. `shfmt --version` would not: the package has its own version number.

Commits the hook does not check, though CI checks their branch once it has a pull request:

- **Branches without `.githooks/`.** A commit there goes through with no check and no warning.
- **Merge commits.** Git does not run `pre-commit` for the commit `git merge` makes, and GitHub runs no hook for its merges.
- **Replayed commits.** Git does not run `pre-commit` for the commits `git rebase` and `git am` make, nor for those of `git cherry-pick` and `git revert` unless they stop on a conflict.
- **Bypassed commits.** `git commit --no-verify` skips the hook.

## CLAUDE.md Reminder

The `claude-md-nudge.py` hook reminds Claude, at a branch's first `git commit`, to check that the repository's `CLAUDE.md` files are still accurate. It fires once per session, repository and branch, stays silent where the root has no `CLAUDE.md`, and never blocks a commit. Its record of past reminders is in `claude-md-nudge/` under `$XDG_CACHE_HOME` (default `~/.cache`), and entries older than 30 days are removed. `tests/claude-md-nudge-test.sh` checks it.

## Config Feedback

The `config-feedback` plugin turns what a session learned about the deployed config into issues in this repo, labelled `config-feedback`.

- **`config-feedback:file-issue`** files a session's lessons, from any repository and without asking: at most one new issue, and a comment on any open issue that already holds one of them.
- **`config-feedback:plan-batch`,** which only you can start, turns the open issues into one plan for one pull request.
- **Reminder.** The `feedback-reminder.py` hook reminds a session once to consider filing, if it used `orchestrate:ticket`, `orchestrate:batch`, `reviewing-code` or `delegating-work` and has not run `file-issue`. Its record is in `config-feedback/` under `$XDG_CACHE_HOME` (default `~/.cache`), and entries older than 30 days are removed.
- **Leak check.** This repo is public, so text that holds a credential, or the session's project name, owner, branches, paths or git user, is refused. When that project is this repo, only credentials are checked for.
- **Trying an edit.** Claude Code loads the deployed plugin in place of this repo's copy, so an edit takes effect only after a deploy; `claude --plugin-dir <path>`, given the plugin's folder here, tries one out before that.
- **Naming a plugin.** Claude Code reserves names that start with `claude-`. Run `claude plugin validate <path>` before the first deploy, since `setup.sh` leaves a renamed plugin's old folder for you to delete.

## Orchestrate

The `orchestrate` plugin runs GitHub issues unattended, each as far as an open pull request or as far as its merge. Only you can start its three skills:

| Typed                                                       | Does                                                              |
| ----------------------------------------------------------- | ----------------------------------------------------------------- |
| `/orchestrate:ticket <issue> [light] [merged] [free text]`  | Runs one ticket                                                   |
| `/orchestrate:plan-batch [issue numbers, or a pool's name]` | Agrees the tickets and their settings with you, and writes a plan |
| `/orchestrate:batch <plan>`                                 | Runs the plan in a fresh session, or resumes a run that stopped   |

A pool is a set of issues that the repo's own rules define, such as its backlog.

Each ticket has two settings, which a batch's plan records:

| Setting     | Value                    | Meaning                                                                           |
| ----------- | ------------------------ | --------------------------------------------------------------------------------- |
| Depth       | `full` (default)         | The agent running the ticket hands reading, building and checking to other agents |
| Depth       | `light`                  | That agent does the same steps itself                                             |
| Finish line | `pull request` (default) | The run stops when the pull request is open                                       |
| Finish line | `merged`                 | The run merges it, then waits for whatever checks the repo runs after a merge     |

- **Permission to merge.** Either of these is your permission to merge the ticket's pull request:
  - typing `/orchestrate:ticket` with `merged`
  - typing `/orchestrate:batch` with a plan that records `merged` for the ticket
- **Run issue.** Each batch run keeps its state and closing report in one GitHub issue, labelled `batch-run`.
  - It stays open for you to close once you have looked.
- **The repo's rules.** A run finds them by reading the repo's instruction files.
  - They win over the plugin's defaults.
  - To save that search, a repo can name a file that says where each rule is, with this line in its root `CLAUDE.md`, or in `.claude/CLAUDE.md` where it keeps that file there:

    ```markdown
    Rules for unattended runs: `docs/unattended-runs.md` says where each one is.
    ```

- **Reminder.** The `config-feedback` reminder also covers `/orchestrate:ticket` and `/orchestrate:batch`.
  - It leaves out `/orchestrate:plan-batch`, since planning writes nothing to GitHub.
- **Editing a step.** The steps are in the plugin's `procedures/` folder (`ticket.md`, `finish.md` and `batch.md`).
  - The skills point at them, so one fix reaches single tickets and batches alike.
- **Trying an edit.** As with `config-feedback`, `claude --plugin-dir <path>`, given the plugin's folder here, tries an edit out before a deploy.
