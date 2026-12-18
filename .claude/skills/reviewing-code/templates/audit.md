<!--
Audit template. Written to STAGING_AUDIT, then moved beside the report to RUN_DIR/review/audit.md (the AUDIT path) by store-staged.sh. This is the reproducibility record: what ran, what each step decided, what was inferred vs given, and which findings survived verification. Fill every <placeholder>; keep it terse.
-->

# Code Review Audit Trail

|              |                                                                         |
| ------------ | ----------------------------------------------------------------------- |
| Generated    | `<ISO 8601 timestamp>`                                                  |
| Branch       | `<branch name>`                                                         |
| Context file | `<path to the review-context file — the exact snapshot every lens saw>` |
| Report       | `<path to the report>`                                                  |

## Run configuration

| Field          | Value                                                                                                                                              |
| -------------- | -------------------------------------------------------------------------------------------------------------------------------------------------- |
| Tier           | `<lite \| standard \| deep>`                                                                                                                       |
| Verify         | `<on \| off (lite) \| off (no-verify)>`                                                                                                            |
| Unattended     | `<no \| yes — both confirmation stops skipped; nobody confirmed target or lenses>`                                                                 |
| Groups         | `<from each groups-<prefix>.txt: GROUPS, LINE_CAP / FILE_CAP, ENLARGED>`                                                                           |
| Agents         | `<lite: 2 bundles \| standard: 1 per group for correctness and security, 1 per other lens \| deep: 1 per lens and group; N total + N re-launches>` |
| Estimate       | `<the Step 5 estimate: N lens agents × ~120k tokens, plus ~70k per skeptic>`                                                                       |
| Per-agent read | `<lenses: header shard + their group's shards; verifiers: header shard + their findings' shards>`                                                  |
| Shard dir      | `<SHARD_DIR path; N per-file shards>`                                                                                                              |
| Models         | `<discovery; lenses by name; merge; verifiers by severity; deep second opinion>`                                                                   |

## Execution summary

| Step                 | Status                | Details                                                                                                                                                         |
| -------------------- | --------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Resolve paths        | `<PASS/FAIL>`         | `<report-paths.sh output>`                                                                                                                                      |
| Resolve changes      | `<PASS/FAIL>`         | `<mode; N files>`                                                                                                                                               |
| Target gate          | `<PASS>`              | `<proceeded as detected \| base changed \| range \| PR/issue corrected/skipped \| unattended: accepted without asking — mode, base, PR, issue; files excluded>` |
| Requirements context | `<PASS/SKIP/FAIL>`    | `<PR and issue numbers, or reason for skip; file-set: the ISSUES_STATUS line, and any design-source issue>`                                                     |
| Discovery            | `<PASS/FAIL>`         | `<N standards found; requirements: given/inferred>`                                                                                                             |
| Lens confirmation    | `<PASS>`              | `<lenses confirmed; any REQUIRED lens dropped \| unattended: lenses run without asking>`                                                                        |
| Shard + launch       | `<PASS/PARTIAL/FAIL>` | `<N shards; M agents ran; any that errored>`                                                                                                                    |
| Merge                | `<PASS/FAIL>`         | `<N raw findings → M merged; by orchestrator or opus agent>`                                                                                                    |
| Verification         | `<PASS/SKIP>`         | `<N in → M upheld (+ deep second-opinion); or reason skipped>`                                                                                                  |
| Report + audit       | `<PASS/FAIL>`         | `<report path>`                                                                                                                                                 |

## Review target

| Field              | Value                                                                       |
| ------------------ | --------------------------------------------------------------------------- |
| Mode               | `<MODE from get-changes.sh>`                                                |
| Base branch        | `<base or (none)>`                                                          |
| Merge base         | `<SHA or n/a>`                                                              |
| HEAD               | `<SHA>`                                                                     |
| Working tree dirty | `<yes/no>`                                                                  |
| Pathspecs          | `<file-set only: as given; NO_MATCH and EXCLUDED lines>`                    |
| Snapshot           | `<file-set only: check-snapshot.sh SNAPSHOT, HEAD_MOVED and CHANGED lines>` |

## Discovery result

**Applicable standards found:** `<list each authority discovered and its source path — e.g. CLAUDE.md, a constitution, linter config>`

**Skills applied:** `<the skills each lens actually discovered and loaded — recorded, not prescribed>`

**Requirements:**

- Authoritative: `<list, each with its source: issue / tests added / commit / PR description / spec>`
- Inferred (fenced): `<list, each with what it was inferred from — or "none">`
- File-set: `<number of design claims (authoritative / inferred) and accepted risks, in place of the two lines above>`

## Lenses run

<!-- One row per pass: lens, group and pass, as in the lens output file name. Tool uses, duration and tokens come from each agent's completion notice; a pass that ran on a handful of tool uses in seconds is a thin pass worth a warning row. Files and covered are the PAIR line's 4th and 5th fields from check-coverage.sh; Findings raised is the pass's RAISED line from collect-findings.sh collect; never counted by hand. -->

| Lens     | Group   | Pass  | Model     | Tool uses | Duration | Tokens | Files / covered (PAIR) | Findings raised | Left out                    |
| -------- | ------- | ----- | --------- | --------- | -------- | ------ | ---------------------- | --------------- | --------------------------- |
| `<lens>` | `<g01>` | `<1>` | `<model>` | `<N>`     | `~Xs`    | `<N>k` | `<N> / <N>`            | `<count>`       | `<its LEFT_OUT line, or —>` |

## Verification outcomes

<!-- Paste the tables printed after "--- markdown ---" by collect-findings.sh tally (verdicts by severity raised, surviving findings by lens, verdicts by BASIS); never count by hand. Then one row per merged finding that entered verification. A standard run has no row for a NORMAL finding: tally counts those as Unverified. Omit the rows if verify was skipped (lite, or no-verify). For deep, note a second-opinion result in the Reason (e.g. "upheld twice"). A serious finding's Reason says what its skeptic ran and printed, or why it could not. -->

`<tally tables>`

| Finding              | Lenses     | Verifier                                         | Tokens | Verdict              | Basis                     | Reason                                   |
| -------------------- | ---------- | ------------------------------------------------ | ------ | -------------------- | ------------------------- | ---------------------------------------- |
| `<M01: short label>` | `<lenses>` | `<v01: sonnet \| opus \| opus (second opinion)>` | `<N>k` | `<UPHELD / DROPPED>` | `<ran \| read \| recall>` | `<why the skeptic upheld or refuted it>` |

## Files processed

<!-- From the FILE lines of check-coverage.sh --files: which lenses examined each file, skipped it, or left it unread. A changed file no lens examined is recorded as `not examined` — the coverage gap, made visible. Change is the name-status letter; in file-set mode, `—` (no diff). Findings is the file's SURVIVING_IN count from tally, 0 when it has no line. -->

| File           | Change | Examined by             | Findings |
| -------------- | ------ | ----------------------- | -------- |
| `path/to/file` | M      | correctness, clean-code | 2        |
| `path/to/miss` | M      | `not examined`          | 0        |
| `path/to/gone` | D      | `skipped (deleted)`     | 0        |

## Warnings and errors

<!-- List anything degraded: a REQUIRED lens the user dropped (with the cost), a changed file no
lens examined, an unattended run on a local-ref base (may be stale), the pull request or issue unreachable, a lens agent that errored, a standard skill not available, scratch
files excluded, an untracked file skipped. "None." if clean. -->

| Type              | Context  | Message     |
| ----------------- | -------- | ----------- |
| `<WARNING/ERROR>` | `<step>` | `<message>` |

## Tokens

<!-- Each agent's tokens from its completion notice, summed per stage; re-launches count in their stage. Estimated is the Step 5 figure. -->

| Stage        | Agents     | Tokens                   |
| ------------ | ---------- | ------------------------ |
| Discovery    | 1          | `<N>k`                   |
| Lenses       | `<N>`      | `<N>k`                   |
| Merge        | `<0 \| 1>` | `<N>k`                   |
| Verification | `<N>`      | `<N>k`                   |
| **Total**    | `<N>`      | `<N>k`, estimated `<N>k` |

## Timing

| Phase               | Duration |
| ------------------- | -------- |
| Resolve + discovery | ~Xs      |
| Lens run            | ~Xs      |
| Verification        | ~Xs      |
| Aggregate + write   | ~Xs      |
| **Total**           | ~Xs      |
