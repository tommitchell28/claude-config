#!/usr/bin/env bash
# Runs the reviewing-code findings script on sample lens and verifier output in a throwaway directory.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: collect-findings-test.sh [-h|--help]

Checks .claude/skills/reviewing-code/scripts/collect-findings.sh: numbering raw
findings despite format drift, reporting blocks it cannot parse, merging groups of
findings and refusing a bad group, counting verdicts against merged findings, and
reporting a missing verifier file, a finding with no verdict and an empty input.
Works in a temporary directory, which it removes.
Prints one line per case and exits 1 if any fails.

Example:
  tests/collect-findings-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/skills/reviewing-code/scripts/collect-findings.sh"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
raw="${work}/raw"
mkdir -p "${raw}/lens" "${raw}/verify"

failures=0

check() {
  local label="$1" expected="$2" actual="$3"
  if [[ "${actual}" == "${expected}" ]]; then
    echo "ok    ${label}"
  else
    echo "FAIL  ${label}: expected ${expected}, got ${actual}"
    failures=$((failures + 1))
  fi
}

# Runs the script, leaving its output in $output and its exit status in $status.
run() {
  status=0
  output="$("${script}" "$@" 2>&1)" || status=$?
}

value_of() {
  sed -n "s/^$1=//p" <<<"${output}"
}

lines_starting() {
  grep "^$1	" <<<"${output}" || true
}

run collect "${raw}"
check "no lens files is complete" "0 0 complete" "${status} $(value_of FINDINGS) $(value_of STATUS)"

cat >"${raw}/lens/correctness-g01-p1.md" <<'EOF'
```
FINDING: CRITICAL
LENS: correctness
FILE: src/a b.sh
LINE: 12

CONTEXT: Parses input.
ISSUE:
- breaks on spaces
SUGGESTION:
- quote it
CONFIDENCE: high
---
**FINDING:** NORMAL
**FILE:** src/c.sh
**ISSUE:**
- unused variable
```
EXAMINED:
- src/a b.sh
SKIPPED:
SKILLS:
- none
EOF
cat >"${raw}/lens/security-g01-p1.md" <<'EOF'
> FINDING: BLOCKER
> FILE: src/a b.sh
> ISSUE:
> - injection
---
FINDING: HIGH
FILE: src/c.sh
ISSUE:
- something
---
FINDING: NORMAL
FILE: src/d.sh
SUGGESTION:
- no issue given
---
FILE: src/e.sh
ISSUE:
- a finding with no FINDING line
EXAMINED:
- src/a b.sh
SKIPPED:
SKILLS:
EOF
run collect "${raw}"
check "parsed findings are numbered" "3" "$(value_of FINDINGS)"
check "unparsed blocks make a gap" "1 gaps" "${status} $(value_of STATUS)"
check "a block with a bad severity is reported" "UNPARSED	security-g01-p1.md	6	finding block: severity \"HIGH\" is not BLOCKER, CRITICAL or NORMAL" "$(lines_starting UNPARSED | sed -n 1p)"
check "a block with no ISSUE is reported" "UNPARSED	security-g01-p1.md	11	finding block: no ISSUE" "$(lines_starting UNPARSED | sed -n 2p)"
check "fields outside a block are reported" "UNPARSED	security-g01-p1.md	16	FILE outside a FINDING block" "$(lines_starting UNPARSED | sed -n 3p)"
check "a block with no closing separator is kept" "F002 NORMAL src/c.sh" \
  "$(awk '/^ID:/ { id = $2 } /^FINDING:/ { s = $2 } /^FILE:/ && id == "F002" { print id, s, $2 }' "${raw}/findings.md")"
check "findings carry source, group and pass" "SOURCE: security-g01-p1.md|GROUP: g01|PASS: 1" \
  "$(grep -A3 '^ID: F003' "${raw}/findings.md" | tail -n 3 | paste -sd '|' -)"
check "lens comes from the file name when missing" "LENS: security" "$(grep -A5 '^ID: F003' "${raw}/findings.md" | grep '^LENS')"
check "counts by lens are a markdown table" "| correctness | 0 | 1 | 1 | 2 |" "$(grep '^| correctness' <<<"${output}")"
check "findings raised per lens file" "RAISED	correctness	g01	1	2|RAISED	security	g01	1	1" "$(lines_starting RAISED | paste -sd '|' -)"

cat >"${raw}/merged.md" <<'EOF'
ID: M01
SOURCES: F001, F003
LENSES: correctness, security
FINDING: BLOCKER
FILE: src/a b.sh
---
ID: M02
SOURCES: F002
LENSES: correctness
FINDING: NORMAL
FILE: src/c.sh
---
ID: M03
SOURCES: F004
LENSES: security
FINDING: NORMAL
---
EOF
printf 'v1\topus\tM01\nv2\tsonnet\tM02,M03\n' >"${raw}/verify/batches.tsv"
cat >"${raw}/verify/v1.md" <<'EOF'
ID: M01
VERDICT: UPHELD
SEVERITY: CRITICAL
REASON: reproduced
BASIS: ran
EOF
run tally "${raw}"
check "a missing verifier file is a gap" "1 gaps" "${status} $(value_of STATUS)"
check "a missing verifier file is reported" "MISSING_VERIFIER	v2	${raw}/verify/v2.md" "$(lines_starting MISSING_VERIFIER)"
check "findings with no verdict are reported" "NO_VERDICT	M02	-|NO_VERDICT	M03	-" "$(lines_starting NO_VERDICT | paste -sd '|' -)"
check "verdicts counted against merged findings" "3 1 1 0" "$(value_of MERGED) $(value_of VERDICTS) $(value_of UPHELD) $(value_of DROPPED)"
check "upheld at the verifier's severity" "0 1" "$(value_of SURVIVING_BLOCKER) $(value_of SURVIVING_CRITICAL)"
check "a merged finding counts under each lens" "| correctness | 0 | 1 | 0 | 1 ||| security | 0 | 1 | 0 | 1 |" \
  "$(grep -e '^| correctness' -e '^| security' <<<"${output}" | paste -sd '|' -)"

cat >"${raw}/verify/v2.md" <<'EOF'
**ID:** M02
**VERDICT:** DROPPED
**SEVERITY:** n/a
**BASIS:** read

ID: M03
VERDICT: UPHELD
SEVERITY: NORMAL
BASIS: read
EOF
printf 'ID: M09\nVERDICT: UPHELD\nSEVERITY: NORMAL\nBASIS: recall\n' >"${raw}/verify/v3.md"
run tally "${raw}"
check "every verdict in: counts" "3 1 2 1" "$(value_of VERDICTS) $(value_of DROPPED) $(value_of UPHELD) $(value_of SURVIVING_NORMAL)"
check "a verifier outside the batches is reported" "EXTRA_VERIFIER	v3" "$(lines_starting EXTRA_VERIFIER)"
check "a verdict for an unknown finding is reported" "UNKNOWN_ID	v3	M09" "$(lines_starting UNKNOWN_ID)"
rm "${raw}/verify/v3.md"
run tally "${raw}"
check "every verdict in is complete" "0 complete" "${status} $(value_of STATUS)"
check "surviving findings per file" "SURVIVING_IN	src/a b.sh	1|SURVIVING_IN	-	1" "$(lines_starting SURVIVING_IN | paste -sd '|' -)"
check "verdicts by severity raised" "| NORMAL | 1 | 1 | 0 | 0 | 2 |" "$(grep '^| NORMAL' <<<"${output}")"
check "verdicts by BASIS" "| ran | 1 ||| read | 2 |" "$(grep -e '^| ran' -e '^| read' <<<"${output}" | paste -sd '|' -)"

run tally "${raw}" --unverified
check "unverified counts every merged finding" "0 1 0 2" \
  "${status} $(value_of SURVIVING_BLOCKER) $(value_of SURVIVING_CRITICAL) $(value_of SURVIVING_NORMAL)"

silent="${work}/silent"
mkdir -p "${silent}/verify"
printf 'ID: M01\nLENSES: correctness\nFINDING: NORMAL\n---\n' >"${silent}/merged.md"
printf 'v1\tsonnet\tM01\n' >"${silent}/verify/batches.tsv"
printf 'nothing judged\n' >"${silent}/verify/v1.md"
run tally "${silent}"
check "a verifier that gave no verdict is named once" "NO_VERDICT	M01	v1" "$(lines_starting NO_VERDICT)"

# standard verifies only BLOCKER and CRITICAL, so a NORMAL finding in no batch is unverified.
serious_only="${work}/serious-only"
mkdir -p "${serious_only}/verify"
cat >"${serious_only}/merged.md" <<'EOF'
ID: M01
LENSES: correctness
FINDING: CRITICAL
FILE: src/a.sh
---
ID: M02
LENSES: clean-code
FINDING: NORMAL
FILE: src/b.sh
---
EOF
printf 'v1\topus\tM01\n' >"${serious_only}/verify/batches.tsv"
printf 'ID: M01\nVERDICT: UPHELD\nSEVERITY: CRITICAL\nBASIS: ran\n' >"${serious_only}/verify/v1.md"
run tally "${serious_only}"
check "a NORMAL finding in no batch is unverified, not a gap" "0 complete 1 1 0" \
  "${status} $(value_of STATUS) $(value_of UNVERIFIED) $(value_of UPHELD) $(value_of NO_VERDICT)"
check "an unverified NORMAL finding survives" "1 1" "$(value_of SURVIVING_CRITICAL) $(value_of SURVIVING_NORMAL)"
check "unverified findings have a table column" "| NORMAL | 0 | 0 | 0 | 1 | 1 |" "$(grep '^| NORMAL' <<<"${output}")"
check "an unverified finding counts for its file" "SURVIVING_IN	src/a.sh	1|SURVIVING_IN	src/b.sh	1" "$(lines_starting SURVIVING_IN | paste -sd '|' -)"

printf 'ID: M03\nLENSES: security\nFINDING: BLOCKER\n---\n' >>"${serious_only}/merged.md"
run tally "${serious_only}"
check "a BLOCKER in no batch is still a gap" "1 UNBATCHED	M03 1" "${status} $(lines_starting UNBATCHED) $(value_of UNVERIFIED)"

rm "${raw}/verify/batches.tsv"
run tally "${raw}"
check "no batches file without --unverified is a usage error" 2 "${status}"
run tally
check "no raw folder is a usage error" 2 "${status}"

# File-set mode: a finding an open issue already covers carries KNOWN_ISSUE.
known="${work}/known"
mkdir -p "${known}/lens" "${known}/verify"
cat >"${known}/lens/docs-d01-p1.md" <<'EOF'
FINDING: NORMAL
FILE: README.md
ISSUE:
- stale command
SUGGESTION:
- update it
CONFIDENCE: high
KNOWN_ISSUE: #12
---
FINDING: NORMAL
FILE: docs/a.md
KNOWN_ISSUE: #7
---
EXAMINED:
- README.md
SKIPPED:
SKILLS:
EOF
run collect "${known}"
check "a KNOWN_ISSUE line is kept with its finding" "1 KNOWN_ISSUE: #12" "$(value_of FINDINGS) $(grep '^KNOWN_ISSUE' "${known}/findings.md")"
check "KNOWN_ISSUE is not an ISSUE" "UNPARSED	docs-d01-p1.md	10	finding block: no ISSUE" "$(lines_starting UNPARSED)"
printf 'ID: M01\nSOURCES: F001\nLENSES: docs\nFINDING: NORMAL\nKNOWN_ISSUE: #12\n---\n' >"${known}/merged.md"
run tally "${known}" --unverified
check "a merged KNOWN_ISSUE is tallied" "0 1" "${status} $(value_of SURVIVING_NORMAL)"

# merge writes merged.md from groups of finding IDs, so no finding is retyped.
grouped="${work}/grouped"
mkdir -p "${grouped}/lens" "${grouped}/verify"
cat >"${grouped}/lens/correctness-g01-p1.md" <<'EOF'
FINDING: NORMAL
FILE: src/a.sh
LINE: 12
CONTEXT: Parses input.
ISSUE:
- breaks on spaces
- drops \n and "quotes"

SUGGESTION:
- quote it
CONFIDENCE: low
---
FINDING: CRITICAL
FILE: src/b.sh
LINE: n/a
ISSUE:
- never closed
SUGGESTION:
- close it
CONFIDENCE: medium
---
FINDING: NORMAL
FILE: src/c.sh
ISSUE:
- unused variable
CONFIDENCE: medium
---
EXAMINED:
- src/a.sh
SKIPPED:
SKILLS:
EOF
cat >"${grouped}/lens/security-g01-p1.md" <<'EOF'
FINDING: BLOCKER
FILE: src/a.sh
LINE: 30-32
ISSUE:
- injection
CONFIDENCE: high
KNOWN_ISSUE: #12
---
FINDING: NORMAL
FILE: src/d.sh
LINE: 7
ISSUE: left open
CONFIDENCE: high
---
EXAMINED:
- src/a.sh
SKIPPED:
SKILLS:
EOF
run collect "${grouped}"

# Without the space that collect leaves after an empty label, which an editor would strip here.
merged_block() {
  sed -n "/^ID: $1\$/,/^---\$/p" "${grouped}/merged.md" | sed 's/ $//'
}

merged_sources() {
  sed -n 's/^SOURCES: //p' "${grouped}/merged.md" | paste -sd '|' -
}

run merge "${grouped}" F005,F002 F001,F004
check "merge prints the file and the count" "0 MERGED_FILE=${grouped}/merged.md|MERGED=3" "${status} $(paste -sd '|' - <<<"${output}")"
check "merged blocks follow findings.md, each group's named order kept" "F001, F004|F005, F002|F003" "$(merged_sources)"
check "a group across two lenses takes the first finding's text and the highest ratings" \
  'ID: M01
SOURCES: F001, F004
LENSES: correctness, security
FINDING: BLOCKER
FILE: src/a.sh
LINE: 12
CONTEXT: Parses input.
ISSUE:
- breaks on spaces
- drops \n and "quotes"
- Also raised at src/a.sh:30-32 (F004)

SUGGESTION:
- quote it
CONFIDENCE: high
KNOWN_ISSUE: #12
---' "$(merged_block M01)"
check "a place with no line is named by its file" \
  "ISSUE: left open|- Also raised at src/b.sh (F002)" "$(merged_block M02 | grep -A1 '^ISSUE' | paste -sd '|' -)"
check "a finding left alone keeps its text" \
  "ID: M03|SOURCES: F003|LENSES: correctness|FINDING: NORMAL|FILE: src/c.sh|ISSUE:|- unused variable|CONFIDENCE: medium|---" \
  "$(merged_block M03 | paste -sd '|' -)"

printf 'v1\topus\tM01\nv2\topus\tM02\n' >"${grouped}/verify/batches.tsv"
printf 'ID: M01\nVERDICT: UPHELD\nSEVERITY: BLOCKER\nBASIS: ran\n' >"${grouped}/verify/v1.md"
printf 'ID: M02\nVERDICT: DROPPED\nSEVERITY: n/a\nBASIS: ran\n' >"${grouped}/verify/v2.md"
run tally "${grouped}"
check "tally accepts what merge wrote" "0 complete 3 2 1 0 1" \
  "${status} $(value_of STATUS) $(value_of MERGED) $(value_of VERDICTS) $(value_of SURVIVING_BLOCKER) $(value_of SURVIVING_CRITICAL) $(value_of SURVIVING_NORMAL)"
check "tally counts a merged finding under each lens" "| correctness | 1 | 0 | 1 | 2 ||| security | 1 | 0 | 0 | 1 |" \
  "$(grep -e '^| correctness' -e '^| security' <<<"${output}" | paste -sd '|' -)"

run merge "${grouped}"
check "no groups leaves every finding its own block" "0 5 F001|F002|F003|F004|F005" "${status} $(value_of MERGED) $(merged_sources)"
check "no groups adds no place" "" "$(grep 'Also raised' "${grouped}/merged.md" || true)"

check_refusal() {
  local label="$1" reason="$2"
  shift 2
  printf 'kept\n' >"${grouped}/merged.md"
  run merge "${grouped}" "$@"
  check "${label} is refused" "2 Error: ${reason}" "${status} ${output}"
  check "${label} writes nothing" "kept" "$(cat "${grouped}/merged.md")"
}
check_refusal "an unknown ID" "no finding \"F009\" in findings.md" F001,F009
check_refusal "an ID in two groups" "F001 is named twice" F001,F002 F003,F001
check_refusal "an ID twice in one group" "F001 is named twice" F001,F001
check_refusal "a group of one" "group \"F003\" names fewer than two findings; leave out a finding that repeats no other" F001,F002 F003
check_refusal "an empty group" "group \"\" names fewer than two findings; leave out a finding that repeats no other" ""

# Text lines that look like fields: collect gives them the form of a field, so place alone tells.
lookalike="${work}/lookalike"
mkdir -p "${lookalike}/lens"
cat >"${lookalike}/lens/correctness-g01-p1.md" <<'EOF'
FINDING: NORMAL
FILE: src/a.sh
LINE: 1
ISSUE: the header holds
Confidence: a value the parser never checks
CONFIDENCE: low
File: decoy.sh
LINE: 99
Lenses: decoy
Known_issue: #99
Suggestion: retry
Suggestion:
> quoted advice
> > ---
ID: M09
LENSES: decoy
Note: so it breaks
SUGGESTION:
- check it
Confidence: high-level text
CONFIDENCE: low
---
FINDING: CRITICAL
FILE: src/b.sh
LINE: 2
ISSUE: same
Line: 77 is where it shows
SUGGESTION: s
CONFIDENCE: High
---
FINDING: NORMAL
FILE: src/c.sh
ISSUE:
- no rating given
SUGGESTION:
- s
---
EXAMINED:
SKIPPED:
SKILLS:
EOF
run collect "${lookalike}"
run merge "${lookalike}" F001,F002
check "merge changes no text that looks like a field" \
  'ID: M01
SOURCES: F001, F002
LENSES: correctness
FINDING: CRITICAL
FILE: src/a.sh
LINE: 1
ISSUE: the header holds
CONFIDENCE: a value the parser never checks
CONFIDENCE: low
FILE: decoy.sh
LINE: 99
LENSES: decoy
KNOWN_ISSUE: #99
SUGGESTION: retry
SUGGESTION:
quoted advice
> ---
ID: M09
LENSES: decoy
NOTE: so it breaks
- Also raised at src/b.sh:2 (F002)
SUGGESTION:
- check it
CONFIDENCE: high-level text
CONFIDENCE: High
---' "$(sed -e 's/ $//' -e '/^$/,$d' "${lookalike}/merged.md")"
run tally "${lookalike}" --unverified
check "tally reads past text that looks like a field" "0 complete 2 SURVIVING_IN	src/a.sh	1|SURVIVING_IN	src/c.sh	1" \
  "${status} $(value_of STATUS) $(value_of MERGED) $(lines_starting SURVIVING_IN | paste -sd '|' -)"
check "tally counts no lens named in text" "| correctness | 0 | 1 | 1 | 2 |" "$(sed -n '/^| Lens/,$p' <<<"${output}" | tail -n +3)"

run merge "${lookalike}" F003,F002
check "two findings of one lens name it once" "LENSES: correctness" "$(grep -A2 '^SOURCES: F003' "${lookalike}/merged.md" | grep '^LENSES')"
check "a rating is added when only another finding has one" "- s|CONFIDENCE: High|---" \
  "$(sed -n '/^SOURCES: F003/,/^---$/p' "${lookalike}/merged.md" | tail -n 3 | paste -sd '|' -)"

# Lenses drift from the format in how they write a rating and a known issue, and where.
drifted="${work}/drifted"
mkdir -p "${drifted}/lens"
cat >"${drifted}/lens/docs-d01-p1.md" <<'EOF'
FINDING: NORMAL
FILE: a.md
ISSUE:
- one
Note: more of it
- two
CONFIDENCE: `Low`
---
FINDING: NORMAL
FILE: b.md
ISSUE:
- same
KNOWN_ISSUE: issue #5
SUGGESTION:
- s
CONFIDENCE: High confidence
---
FINDING: NORMAL
FILE: c.md
ISSUE:
- same
CONFIDENCE: `Medium`
KNOWN_ISSUE: `#6`
---
FINDING: NORMAL
FILE: d.md
ISSUE:
- same
CONFIDENCE: high (reproduced)
LEFT_OUT: 2
EXAMINED:
SKIPPED:
SKILLS:
EOF
run collect "${drifted}"

issue_onwards() {
  sed -n '/^SOURCES: F001/,/^---$/p' "${drifted}/merged.md" | sed '1,/^ISSUE/d' | paste -sd '|' -
}

run merge "${drifted}" F001,F002
check "a rating with words after it raises the group, and a known issue before SUGGESTION is kept" \
  "- one|NOTE: more of it|- two|- Also raised at b.md (F002)|CONFIDENCE: High confidence|KNOWN_ISSUE: issue #5|---" "$(issue_onwards)"
run merge "${drifted}" F001,F003
check "a rating and a known issue in backticks count" \
  "- one|NOTE: more of it|- two|- Also raised at c.md (F003)|CONFIDENCE: \`Medium\`|KNOWN_ISSUE: \`#6\`|---" "$(issue_onwards)"
run merge "${drifted}" F001,F004
check "a rating with a reason counts, ahead of LEFT_OUT in a block left open" \
  "- one|NOTE: more of it|- two|- Also raised at d.md (F004)|CONFIDENCE: high (reproduced)|---" "$(issue_onwards)"

indented="${work}/indented"
mkdir -p "${indented}"
printf 'ID: M01\n  LENSES: docs\n  FINDING: NORMAL\n  FILE: a.md\nID: M02\n  LENSES: design\n  FINDING: CRITICAL\n  FILE: b.md\n  ---\n' >"${indented}/merged.md"
run tally "${indented}" --unverified
check "merged blocks with indented fields are read" "0 2 SURVIVING_IN	a.md	1|SURVIVING_IN	b.md	1" \
  "${status} $(value_of MERGED) $(lines_starting SURVIVING_IN | paste -sd '|' -)"

# Written by hand, the separator between two merged blocks may be missing.
by_hand="${work}/by-hand"
mkdir -p "${by_hand}"
printf 'ID: M01\nLENSES: docs\nFINDING: NORMAL\nFILE: a.md\nISSUE:\n- x\n\n**ID:** M02\n**LENSES:** design\n**FINDING:** CRITICAL\n**FILE:** b.md\n' >"${by_hand}/merged.md"
run tally "${by_hand}" --unverified
check "merged blocks with no separator are both read" "0 2 SURVIVING_IN	a.md	1|SURVIVING_IN	b.md	1" \
  "${status} $(value_of MERGED) $(lines_starting SURVIVING_IN | paste -sd '|' -)"

rm "${grouped}/findings.md" "${grouped}/merged.md"
run merge "${grouped}" F001,F002
check "a missing findings.md is refused" "2 Error: raw findings not found: ${grouped}/findings.md (run collect first)" "${status} $(head -n 1 <<<"${output}")"
check "a missing findings.md writes nothing" "no" "$([[ -e "${grouped}/merged.md" ]] && echo yes || echo no)"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
