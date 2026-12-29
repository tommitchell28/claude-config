# Change-Context Scripts

The scripts under `scripts/` turn "a code change" into one shared snapshot, so every agent in a review reads the same diff the same way. Call them as shown; never re-derive a diff with git by hand.

| Script                    | Job                                                                                                                      | Output                                                                                                                      |
| ------------------------- | ------------------------------------------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------- |
| `report-paths.sh`         | Create one timestamped run directory under `.claude/code-reviews/`.                                                      | `RUN_DIR`, `CONTEXT_FILE`, `SHARD_DIR`, `REPORT`, `AUDIT`, `REPO_ROOT` and the four `STAGING_*` paths as `KEY=VALUE` lines. |
| `store-staged.sh`         | Move staged discovery text, report and audit into the run directory.                                                     | `STORED=<path>` or `UNCHANGED=<path>` lines; staged files kept on failure.                                                  |
| `get-changes.sh`          | Resolve the change and write the context file (metadata, name-status, full unified diff). Diff goes to the file only.    | Compact `KEY=VALUE` summary plus the name-status list on stdout.                                                            |
| `requirements-context.sh` | Find the branch's GitHub pull request and linked issue (`detect`), and append their text to the context file (`append`). | `PR_NUMBER`, `ISSUE_REF`, `REQ_SLUG` and `REQ_STATUS` lines; never fails a review.                                          |
| `shard-context.sh`        | Split a context file into a header shard (everything but the diff) plus one diff shard per changed file.                 | Manifest: `HEADER=<path>` then one `SHARD<TAB><file><TAB><shard>` line per file.                                            |
| `group-files.sh`          | Pack the files under review into groups, one lens agent per group.                                                       | `GROUPS`, caps and `ENLARGED` lines, then one `GROUP` line per group; group files under `STAGING_RAW/groups/`.              |
| `check-coverage.sh`       | Check each launched lens and group against the lens output files.                                                        | `STATUS`, one `PAIR` line per launch, problem lines, then the `RELAUNCH` file list.                                         |
| `collect-findings.sh`     | Number raw findings (`collect`), merge repeats (`merge`), count merged findings and verdicts (`tally`).                  | `KEY=value` counts; from `collect` and `tally` also problem lines and markdown count tables.                                |
| `check-snapshot.sh`       | File-set mode: check that `HEAD` and the reviewed files still match the pinned commit.                                   | `SNAPSHOT`, `HEAD_MOVED` and `CHANGED` lines.                                                                               |

Every script answers `--help`. `CONTEXT_SCRIPTS` below is this skill's `scripts/` directory.

## `report-paths.sh` — Run Directory and Staging Paths

```bash
"$CONTEXT_SCRIPTS/report-paths.sh" pr-12   # optional slug: lowercase letters, digits, single hyphens
```

| Value               | Normal checkout                        | Linked worktree                                                  |
| ------------------- | -------------------------------------- | ---------------------------------------------------------------- |
| `RUN_DIR`           | `.claude/code-reviews/review-<ts>`     | Absolute, under the main worktree's `.claude/code-reviews/`      |
| `CONTEXT_FILE`      | `RUN_DIR/context.md`                   | Same                                                             |
| `SHARD_DIR`         | `RUN_DIR/context-shards`               | Same                                                             |
| `REPORT`, `AUDIT`   | `RUN_DIR/review/report.md`, `audit.md` | Same                                                             |
| `REPO_ROOT`         | Absolute top level of the checkout     | The worktree's own root, which holds the code under review       |
| `STAGING_REPORT`    | Equals `REPORT`                        | `REPO_ROOT/.claude/code-reviews/review-<ts>/review/report.md`    |
| `STAGING_AUDIT`     | Equals `AUDIT`                         | `REPO_ROOT/.claude/code-reviews/review-<ts>/review/audit.md`     |
| `STAGING_DISCOVERY` | `RUN_DIR/review/discovery.md`          | `REPO_ROOT/.claude/code-reviews/review-<ts>/review/discovery.md` |
| `STAGING_RAW`       | `RUN_DIR/review/raw`, created          | `REPO_ROOT/.claude/code-reviews/review-<ts>/review/raw`, created |

- The run directory sits in the main worktree so the review outlives `git worktree remove`.
- A session isolated to a worktree may not write into the main worktree with the Write tool, so it writes to the `STAGING_*` paths and `store-staged.sh` moves the files.
- Read the changed files as they now stand from `REPO_ROOT`; the shard folder holds diffs, not source.
- `STAGING_DISCOVERY` never equals `CONTEXT_FILE`: the discovery text is appended to the existing context file, not written over it.

## `store-staged.sh` — Store Staged Files

```bash
"$CONTEXT_SCRIPTS/store-staged.sh" discovery "$STAGING_DISCOVERY" "$CONTEXT_FILE"
"$CONTEXT_SCRIPTS/store-staged.sh" review "$STAGING_REPORT" "$REPORT" "$STAGING_AUDIT" "$AUDIT" "$STAGING_RAW"
```

- Pass only values `report-paths.sh` printed; never build a path by hand.
- `discovery`:
  - appends a `## Discovery` heading to the context file, then the staged text byte for byte;
  - removes the staged file.
- `review`:
  - copies the report and audit to their final paths;
  - copies the `STAGING_RAW` folder, when given, to `raw/` beside the final report, refusing if that folder exists;
  - then removes the staged copies and the staging folders left empty;
  - leaves alone a pair whose staging and final paths match (a normal checkout), printing `UNCHANGED`.
- On failure the staged files stay, their paths go to stderr, and the exit status is non-zero.
- Warns on stderr when git does not ignore a staging path, since the files would show as untracked and be lost with the worktree.

## `get-changes.sh` — Pick the Change

```bash
# Auto-detect from the checked-out state: branch, working-tree, last-commit, initial-commit or unborn-branch.
"$CONTEXT_SCRIPTS/get-changes.sh" "$CONTEXT_FILE"                         # optional 2nd arg overrides the base branch
"$CONTEXT_SCRIPTS/get-changes.sh" "$CONTEXT_FILE" --exclude TODO.md --exclude 'docs/*'   # leave paths out (tracked and untracked)

# Explicit range: diff a PR while another branch (e.g. main) is checked out.
git fetch origin "$BASE_BRANCH" "$HEAD_BRANCH"                        # fetched branches resolve only as origin/<branch>
"$CONTEXT_SCRIPTS/get-changes.sh" "$CONTEXT_FILE" --range "origin/$BASE_BRANCH..origin/$HEAD_BRANCH"   # or SHAs
```

- Auto-detect is for reviewing what is checked out; `--range` is for a PR's `base..head` from any checkout.
- Both write the same file shape.
- The range path diffs exactly `merge-base(base,head)..head` and ignores the working tree.
- Read the printed `MODE`, `BASE`, `HEAD`, `FILE_COUNT` and the name-status; `FILE_COUNT=0` means nothing to work on.
- `--exclude <pathspec>` (repeatable) drops matching paths from the change — the way to honour "that file isn't part of this" when the user says so, or when an `unattended` run drops obvious non-review files.
- `BASE_IS_LOCAL=yes` means the detected base is not a remote-tracking ref and may be stale (the file's metadata carries the same warning); suggest `git fetch` in that case (an `unattended` run records it as an audit warning instead).
- Untracked files in the context file's own directory are never counted as part of the change, so earlier context files, shards and reports stay out of the diff.
- `--files <pathspec>...` (file-set mode) lists the tracked files at `HEAD` that match, with no diff: `MODE=file-set`, a `## Files under review` list in the context file, and `NO_MATCH` and `EXCLUDED` lines. [file-set-mode.md](file-set-mode.md) has the cases.

## `check-snapshot.sh` — File-Set Snapshot

```bash
"$CONTEXT_SCRIPTS/check-snapshot.sh" "$HEAD" "$STAGING_RAW/manifest.tsv"
```

- Compares the pinned `HEAD` with `HEAD` now, and each listed file on disk with the pinned commit.
- Prints `SNAPSHOT=unchanged` (exit 0) or `SNAPSHOT=changed` (exit 1), with `HEAD_MOVED` and one `CHANGED` line per file that differs.

## `requirements-context.sh` — the Pull Request and Issue

```bash
"$CONTEXT_SCRIPTS/requirements-context.sh" detect                                  # current branch
"$CONTEXT_SCRIPTS/requirements-context.sh" append "$CONTEXT_FILE" --pr 12 --issue 7     # either flag alone is fine
"$CONTEXT_SCRIPTS/requirements-context.sh" issues "$CONTEXT_FILE"                       # file-set mode: open issues
```

- `detect` finds the open pull request for the current branch, then its linked issue: the PR's closing references first, else the first `Closes`/`Fixes`/`Resolves`/`Refs #N` in the PR body.
- An issue in another repository comes back as its URL; `--issue` takes a number or a URL.
- `append` adds a `## Requirements context` section holding each title, URL and body, all quoted; an empty `--pr` or `--issue` value is ignored.
  - After an issue's body come its comments by the repository's owner, members and collaborators, oldest first, quoted and uncut. With no such comment that part is left out; when the lookup fails, one unquoted line says that the body may be out of date. The status is `PASS` either way.
  - A pull request's comments are never fetched.
- `issues` appends an `## Open issues` section: each open issue's number, title and first 12 body lines, bounded and quoted, and prints `ISSUES_STATUS=`.
- Confirm what `detect` found with the user before running `append`; an `unattended` run accepts it without asking.
- When `gh` is missing or not logged in, the repository has no remote, or nothing is found, the script prints `REQ_STATUS=SKIP: <reason>` and exits 0.

## `shard-context.sh` — Slice One Context Into Per-File Shards

```bash
"$CONTEXT_SCRIPTS/shard-context.sh" "$CONTEXT_FILE" "$SHARD_DIR"           # prints HEADER= then SHARD lines
```

- Run it **after** every appended section (requirements context, discovered standards, requirements) is in the context file, so the header shard carries the full shared context.
- Writes `$SHARD_DIR/header.md` and `$SHARD_DIR/files/NNN_<path>.diff`, removing earlier shards first; the diff bytes are copied exactly as `get-changes.sh` wrote them.
- Give each agent only what it needs: a verifier reads the header plus its findings' shards; a lens reads the header plus its group's shards.
- A file-set context has no diff: the header is the whole file, no shard is written, and the manifest lists each file as `FILE<TAB><repo path>`, which `group-files.sh --root "$REPO_ROOT"` reads whole. The prefix keeps a file named `HEADER=x` from passing for the header line.

## Raw Folder

Agents write to named files under `STAGING_RAW`, so the scripts below judge files, never an agent's reply. `store-staged.sh review` moves the folder to `RUN_DIR/review/raw`.

| Path under raw                   | Written by                  | Content                                                                                                                    |
| -------------------------------- | --------------------------- | -------------------------------------------------------------------------------------------------------------------------- |
| `manifest.tsv`                   | `shard-context.sh`          | The `HEADER=` line, then one `SHARD` line per changed file, or one `FILE` line per file in file-set mode                   |
| `groups-<prefix>.txt`            | `group-files.sh` via `tee`  | Each grouping's summary (`g`, `w`, `d`): group count, caps used, `ENLARGED`                                                |
| `groups/<id>.txt`                | `group-files.sh`            | `<repo path><TAB><path to read><TAB><lines>` per file; IDs `g01`, `g02`…, `w01` for the whole change, `d01`… for docs      |
| `lens/<lens>-<group>-p<pass>.md` | lens agent                  | Finding blocks (optional `KNOWN_ISSUE: #<n>`) or `NO FINDINGS`, then `EXAMINED`, `SKIPPED`, `SKILLS`; pass 1 is the launch |
| `findings.md`                    | `collect-findings.sh`       | Every raw finding with `ID: F001`…, `SOURCE`, `GROUP`, `PASS`, `FINDING`, `LENS`                                           |
| `merged.md`                      | `collect-findings.sh merge` | Merged findings: `ID: M01`…, `SOURCES: F001, F007`, `LENSES:`, `FINDING: <severity>`                                       |
| `verify/batches.tsv`             | orchestrator                | `<verifier id><TAB><model><TAB><merged IDs, comma separated>`                                                              |
| `verify/<verifier id>.md`        | verifier                    | One block per finding: `ID: M01`, `VERDICT`, `SEVERITY`, `LINE`, `REASON`, `BASIS`, `FIX`                                  |

In `lite`, `<lens>` is the bundle name, `behaviour-safety` or `craft-fit`. Passes add up, never replace. Each agent replies with one line naming its file; the scripts read the files, never the replies.

## `group-files.sh` — Split the Review Into Groups

```bash
"$CONTEXT_SCRIPTS/shard-context.sh" "$CONTEXT_FILE" "$SHARD_DIR" >"$STAGING_RAW/manifest.tsv"
grep -F -e $'\tREADME.md\t' "$STAGING_RAW/manifest.tsv" | "$CONTEXT_SCRIPTS/group-files.sh" --prefix d "$STAGING_RAW/groups" | tee "$STAGING_RAW/groups-d.txt"   # documents, for docs
"$CONTEXT_SCRIPTS/group-files.sh" "$STAGING_RAW/groups" "$STAGING_RAW/manifest.tsv" | tee "$STAGING_RAW/groups-g.txt"                                         # every file
printf '%s\n' README.md docs/setup.md | "$CONTEXT_SCRIPTS/group-files.sh" --prefix d --root "$REPO_ROOT" "$STAGING_RAW/groups"   # whole files
```

- Takes the `SHARD` manifest (counts shard lines), the file-set manifest's `FILE<TAB><repo path>` lines or plain repo paths (both count whole-file lines under `--root`), from a file or stdin.
- `tee` keeps each summary, caps included, in the raw folder for the audit.
- Packs in path order, so neighbours stay together, up to 2,000 lines or 40 files per group; both caps are constants at the top of the script.
- A file over the line cap gets a group of its own and an `OVERSIZED` line.
- `--max-groups <n>` raises both caps a quarter at a time until the count fits, then prints `ENLARGED=yes` with the caps used, for the report and audit.
  - SKILL.md Step 5 derives it from the `unattended` ceiling on lens agents: 12 in `standard`, 40 in `deep`.
  - `--max-groups 1` gives one group holding every file: `g01` for both `lite` bundles, and with `--prefix w`, `w01` for the `standard` lenses that do not split.
- Feed only some lines (the documents) with `--prefix d` to group them for the `docs` lens alone.
- Prints `GROUP_DIR`, `GROUPS`, `FILES`, `LINES`, `LINE_CAP`, `FILE_CAP`, `ENLARGED`, then `GROUP<TAB><id><TAB><files><TAB><lines><TAB><group file>` per group.
- An empty list gives `GROUPS=0`; an unreadable file exits 1.

## `check-coverage.sh` — Find Files a Lens Did Not Read

```bash
"$CONTEXT_SCRIPTS/check-coverage.sh" "$STAGING_RAW" correctness:g security:g clean-code:g docs:d
"$CONTEXT_SCRIPTS/check-coverage.sh" --capped clean-code,docs "$STAGING_RAW" correctness:g clean-code:w docs:d   # standard: capped lenses
"$CONTEXT_SCRIPTS/check-coverage.sh" "$STAGING_RAW" behaviour-safety:g01 craft-fit:g01            # lite bundles
"$CONTEXT_SCRIPTS/check-coverage.sh" --files "$STAGING_RAW" correctness:g security:g docs:d       # plus the per-file table
```

- Name every launched pair: `<lens>:<group id>`, or `<lens>:<prefix>` for every group with that prefix. In `lite` the lens is the bundle name.
  - A pair with no output file is then reported (`MISSING_OUTPUT`) rather than passed over.
- A file is covered when any pass examined it, or skipped it as `deleted` or `not relevant to this lens`.
- A pass missing `EXAMINED`, `SKIPPED` or `SKILLS` is reported (`MISSING_BLOCK`) and its lists are not counted.
- Uncovered files are reported by cause:
  - `OUT_OF_TIME`: an allowed reason, but the file is still unread;
  - `REFUSED`: a reason a lens may not use, with the reason;
  - `UNLISTED`: in neither list.
- A listed path outside the group is reported as `STRAY` and not counted.
- `FILES=` counts the files in the named groups once each, and `FILES_EXAMINED=` those at least one lens examined: the report's **Files reviewed** count.
- `PAIR<TAB><lens><TAB><group><TAB><files><TAB><covered><TAB><to re-launch><TAB><passes read>` per pair feeds the coverage table: files in the group, files examined or skipped for an allowed reason, the rest, and pass files found.
- A skip reason may hold a separator of its own (`not relevant to this lens — prose only`): the line splits at the leftmost separator whose path is in the group.
- `RELAUNCH<TAB><lens><TAB><group><TAB>p<next pass><TAB><path>` names exactly the files each re-launch must read.
- `--capped <lens>[,<lens>...]` names the lenses told to write at most 5 NORMAL findings, since the script cannot tell. A pass of theirs with 5 or more and no line that starts with `LEFT_OUT:` and a number, in whatever markup, gets `NO_LEFT_OUT<TAB><lens><TAB><group><TAB><pass file>`: a warning, not a gap, so `STATUS`, the `RELAUNCH` lines and the exit status do not change. A named lens that is in no pair is ignored.
- Both options go before the raw folder, in either order.
- `--files` adds one `FILE<TAB><path><TAB><examined by><TAB><skipped by><TAB><unread by>` line per file, each a lens list or `-`, for the report's and audit's file tables.
- Exit 0 means every file is covered, 1 means gaps, 2 a usage error.

## `collect-findings.sh` — Number Findings, Merge Them, Count Verdicts

```bash
"$CONTEXT_SCRIPTS/collect-findings.sh" collect "$STAGING_RAW"                       # before merging
"$CONTEXT_SCRIPTS/collect-findings.sh" merge "$STAGING_RAW" F006,F015 F018,F002     # one argument per group; no groups when nothing repeats
"$CONTEXT_SCRIPTS/collect-findings.sh" tally "$STAGING_RAW"                         # after verifying
"$CONTEXT_SCRIPTS/collect-findings.sh" tally "$STAGING_RAW" --unverified            # lite or no-verify
```

- `collect` writes `findings.md` with IDs `F001`… in lens-file order, for the merge to cite as `SOURCES`.
  - It tolerates blank lines, code fences, quote marks, bold labels and a missing closing `---`.
  - A block with no valid severity, `FILE` or `ISSUE`, or a finding field outside any block, is reported as `UNPARSED` with its file and line.
  - A lens file named off the pattern is reported as `BAD_NAME`; its findings still count.
  - `RAISED<TAB><lens><TAB><group><TAB><pass><TAB><n>` per lens file gives the audit's **Findings raised**.
- `merge` writes `merged.md` from `findings.md`, in its order: one block per group, and one for every finding in no group.
  - The first finding named gives the block its text, so name the clearest first. The block has the highest `FINDING` and `CONFIDENCE` of the group and any `KNOWN_ISSUE`.
  - Every other finding adds `- Also raised at <FILE>:<LINE> (<F ID>)` under `ISSUE`, with no `:<LINE>` when it gave none.
  - An unknown ID, an ID named twice or a group of one exits 2 and leaves `merged.md` as it was.
  - It prints `MERGED_FILE=` and `MERGED=`.
- `tally` counts verdicts against `merged.md`:
  - a finding is `DROPPED` if any verifier dropped it, else upheld at the lowest severity a verifier gave;
  - reports `MISSING_VERIFIER`, `NO_VERDICT`, `UNBATCHED`, `UNKNOWN_ID` and `EXTRA_VERIFIER`;
  - prints `SURVIVING_BLOCKER`, `SURVIVING_CRITICAL` and `SURVIVING_NORMAL` for the completion message;
  - prints `SURVIVING_IN<TAB><file><TAB><n>` per file with a surviving finding, for the file tables' findings column (a file with none has no line: 0).
- `collect` and `tally` print markdown tables after `--- markdown ---`, ready to paste: findings by lens and severity, and from `tally` also verdicts by severity raised and by `BASIS`.
- Exit 0 means complete, 1 that something listed needs attention, 2 a usage error, a refused merge or missing input.

## Context File Shape

`get-changes.sh` writes `# Change context` with three sections — `## Metadata` (table), `## Changed files` (name-status in a code fence) and `## Unified diff` (a `diff` fence). In file-set mode it writes `## Metadata` and `## Files under review` (paths in a code fence) instead. Later sections are appended after the diff; `shard-context.sh` keeps them in the header shard and out of the per-file shards.
