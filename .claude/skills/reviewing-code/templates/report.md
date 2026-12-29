<!--
Report template. Written to STAGING_REPORT, then moved to RUN_DIR/review/report.md (the REPORT path) by store-staged.sh. Fill every <placeholder>; delete sections marked optional when they don't apply. Findings are numbered CONTINUOUSLY across severity sections, starting at 1 in the highest-severity section that has any — e.g. 2 BLOCKER (1,2), 0 CRITICAL (omitted), 3 NORMAL (3,4,5). Omit any severity section with no findings.
-->

# Code Review Report

|                   |                                                                                         |
| ----------------- | --------------------------------------------------------------------------------------- |
| Generated         | `<ISO 8601 timestamp>`                                                                  |
| Branch            | `<branch name>`                                                                         |
| Review target     | `<MODE from get-changes.sh>` — `<merge-base or HEAD short SHA>`                         |
| Snapshot          | `<file-set only: pinned HEAD; unchanged \| changed — what>`                             |
| Requirements      | `<authoritative \| inferred \| none>`                                                   |
| Standards applied | `<skills/standards the lenses discovered and applied>`                                  |
| Lenses            | `<comma-separated lenses run>`                                                          |
| Tier              | `<lite \| standard \| deep>`                                                            |
| Verification      | `<on \| BLOCKER and CRITICAL only (standard) \| skipped (lite) \| skipped (no-verify)>` |

## Summary

<!-- Copy every count from the scripts' output, never tallied by hand: Files reviewed is check-coverage.sh's FILES=, the severities tally's SURVIVING_ lines, unverified tally's UNVERIFIED, reading the BASIS table's read + recall. Left out is each capped lens's LEFT_OUT lines summed, or "not stated" for a lens with a NO_LEFT_OUT line from check-coverage.sh. -->

| Metric                      | Count                                                        |
| --------------------------- | ------------------------------------------------------------ |
| Files reviewed              | X                                                            |
| BLOCKER                     | X                                                            |
| CRITICAL                    | X                                                            |
| NORMAL                      | X                                                            |
| NORMAL not verified         | `<UNVERIFIED> of <NORMAL>` (omit when unverified, or 0)      |
| NORMAL left out by the cap  | `<lens: N, per capped lens>` (standard only; omit when none) |
| Verdicts resting on reading | `<read + recall> of <all verdicts>` (omit when unverified)   |

<!--
COVERAGE — include only when something went unexamined or groups were enlarged; omit the block
entirely otherwise. Name each required lens the user dropped (with the concrete cost), any file an
unattended run excluded, any changed file a lens left unread after its re-launches (with the
SKIPPED reason), and groups enlarged to fit the agent ceiling (with the caps used).
-->

> **Coverage:** `<e.g. test-quality not run — 3 new source files landed untested; src/legacy/foo.ts left unread by security after two re-launches (out of time); groups enlarged to 3,000 lines / 60 files to fit 12 agents.>`

<!-- OPTIONAL — include only when Step 3 appended a Requirements context (a pull request, a linked issue, or both). Drop the row that does not apply.
FILE-SET MODE: there is no pull request. Use an "Open issues" row with the ISSUES_STATUS line, and an "Issue" row only for a design-source issue named at Step 2; the alignment paragraph judges the files against the design claims instead. -->

<!-- Diff review: -->

## Requirements context

|              |                                   |
| ------------ | --------------------------------- |
| Pull request | [#<N> <PR title>](<PR URL>)       |
| Issue        | [#<N> <issue title>](<issue URL>) |

**Requirements alignment:** `<one paragraph: do the changes satisfy what the pull request and issue ask for? flag anything unrelated to them, or a stated requirement that appears unmet.>`

---

## Findings

<!-- Group by severity, highest first. Omit a section with no findings. Each finding: -->

<!--
Each finding leads with one plain-language Context line, then terse bullets. The header
folds in file:LINE, lens, and confidence. Context is one plain sentence — what the code does and
why the issue bites — so a reader who doesn't know the code can judge the finding without
reverse-engineering it. Issue and Fix stay terse: bullet lists, one idea per bullet, consequence
folded into an Issue bullet. A finding raised by two lenses lists both after the first `·` (e.g.
`· correctness, test-quality`). The trailing `· <confidence>` is the lens's own high/medium/low,
corrected down by the verify pass if overstated — it lets the author triage a wall of findings
(chase the high-confidence ones first).
-->

### BLOCKER

#### 1. `path/to/file:XX` · `<correctness \| clean-code \| security \| contracts \| requirements-alignment \| test-quality \| design \| docs>` · `<high \| medium \| low>`

**Context:** `<one plain sentence: what this code does and why the issue matters>`

**Issue:**

- `<what's wrong>`
- `<consequence, concretely>`

**Fix:**

- `<specific, actionable fix>`

---

### CRITICAL

#### 2. `path/to/file:XX-YY` · `<lens>` · `<confidence>`

**Context:** `<one plain sentence>`

**Issue:**

- `<…>`
- `<…>`

**Fix:**

- `<…>`

---

### NORMAL

<!--
For a finding that rests on an INFERRED requirement, keep the fence visible: cap at NORMAL,
say so in a bullet, and frame it as a question. Example body:

**Context:** `<what the code does and why the inferred contract might matter>`

**Issue:**

- (inferred requirement) Should `foo` also handle the empty-list case?
- Inferred from the sibling handlers in `bar.ts`, which all guard it; no AC or test pins it down.

**Fix:**

- Confirm the intended contract; if empty is valid input, add the guard and a test.
-->

#### 3. `path/to/file:XX` · `<lens>` · `<confidence>`

**Context:** `<one plain sentence>`

**Issue:**

- `<…>`
- `<…>`

**Fix:**

- `<…>`

---

<!--
FILE-SET MODE ONLY — both sections below are standard in a file-set review. Lens coverage replaces "Files reviewed"; drop both in a diff review. It is not the Coverage note near the top, which records gaps.
Lens coverage: one row per file under review, one column per lens run, from check-coverage.sh --files. A cell is examined, not relevant or unread.
Proposed issues: surviving findings grouped by the work that would fix them, one row per proposed issue; a finding whose KNOWN_ISSUE you confirmed goes in a "Covered by #<n>" row. Every surviving finding number appears in exactly one row, and the numbers count to the SURVIVING_ total. The skill files nothing; the caller files these.
-->

## Lens coverage

| File           | correctness | security | clean-code   |
| -------------- | ----------- | -------- | ------------ |
| `path/to/file` | examined    | examined | examined     |
| `path/to/doc`  | examined    | unread   | not relevant |

## Proposed issues

| Proposed issue              | Work that fixes it               | Findings | Highest severity |
| --------------------------- | -------------------------------- | -------- | ---------------- |
| `<short issue title>`       | `<the one change that fixes it>` | 1, 4     | `<severity>`     |
| Covered by #`<n>` `<title>` | —                                | 3        | `<severity>`     |

## Files reviewed

<!--
Diff review only. Built from the FILE lines of check-coverage.sh --files — real coverage, not assumed. "Examined by"
names the lenses that actually scrutinised the file. A changed file no lens examined is called out
explicitly ("(not examined)"), never implied as reviewed. Deleted files are skipped by design.
Change is the name-status letter from get-changes.sh, spelled out. Issues is the file's SURVIVING_IN
count from tally; a file with no SURVIVING_IN line has 0.
-->

| File           | Change   | Examined by             | Issues |
| -------------- | -------- | ----------------------- | ------ |
| `path/to/file` | modified | correctness, clean-code | 2      |
| `path/to/new`  | added    | correctness, security   | 0      |
| `path/to/miss` | modified | **(not examined)**      | 0      |
| `path/to/gone` | deleted  | (skipped — deleted)     | 0      |

<!--
NO-ISSUES VARIANT — replace the Findings section with this when nothing survived verification:

## No issues found

No issues found. The change meets every applicable standard and requirement reviewed.

**Files reviewed:** X · **Lenses:** `<list>` · **Standards:** `<list>`
-->
