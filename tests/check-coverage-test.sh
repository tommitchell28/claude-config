#!/usr/bin/env bash
# Runs the reviewing-code coverage script on sample lens output in a throwaway directory.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: check-coverage-test.sh [-h|--help]

Checks how .claude/skills/reviewing-code/scripts/check-coverage.sh judges lens
output files against their groups: full coverage with format drift, a missing
output file, a missing closing block, refused and out-of-time skip reasons, paths
outside the group, passes that add up, output cut short by its reader, a capped
lens that wrote no LEFT_OUT line, and usage errors. Works in a temporary directory,
which it removes. Prints one line per case and exits 1 if any fails.

Example:
  tests/check-coverage-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/skills/reviewing-code/scripts/check-coverage.sh"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
raw="${work}/raw"
mkdir -p "${raw}/groups" "${raw}/lens"
printf '%s\tshard\t10\n' a.sh 'src/b c.sh' d.md e.sh >"${raw}/groups/g01.txt"
printf '%s\tshard\t10\n' x.sh >"${raw}/groups/g02.txt"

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
  output="$("${script}" "${raw}" "$@" 2>&1)" || status=$?
}

lines_starting() {
  grep "^$1	" <<<"${output}" || true
}

write_lens() {
  cat >"${raw}/lens/$1.md"
}

write_lens correctness-g01-p1 <<'EOF'
FINDING: NORMAL
LENS: correctness
FILE: a.sh
ISSUE:
- something
---

```
**EXAMINED:**
- `a.sh`
- ./src/b c.sh
**SKIPPED:**
- d.md — not relevant to this lens
- e.sh - deleted
**SKILLS:**
- none
```
EOF
write_lens correctness-g02-p1 <<'EOF'
NO FINDINGS
EXAMINED:
- x.sh
SKIPPED: none
SKILLS:
- writing-shell-scripts
EOF
run correctness:g
check "full coverage despite format drift" "0 STATUS=complete" "${status} $(head -n 1 <<<"${output}")"
check "pair counts" "PAIR	correctness	g01	4	4	0	1" "$(lines_starting PAIR | head -n 1)"

write_lens security-g01-p1 <"${raw}/lens/correctness-g01-p1.md"
run security:g
check "missing output file is a gap" 1 "${status}"
check "missing output file reported" "MISSING_OUTPUT	security	g02" "$(lines_starting MISSING_OUTPUT)"
check "missing output file re-launches its group" "RELAUNCH	security	g02	p1	x.sh" "$(lines_starting RELAUNCH)"

write_lens design-g02-p1 <<'EOF'
EXAMINED:
- x.sh
SKIPPED:
EOF
run design:g02
check "missing closing block reported" "MISSING_BLOCK	design	g02	${raw}/lens/design-g02-p1.md	SKILLS" "$(lines_starting MISSING_BLOCK)"
check "a pass missing a block is not counted" "RELAUNCH	design	g02	p2	x.sh" "$(lines_starting RELAUNCH)"

write_lens clean-code-g01-p1 <<'EOF'
EXAMINED:
- a.sh
- z.sh
SKIPPED:
- e.sh — too long to read
- d.md — out of time
SKILLS:
- writing-clean-code
EOF
run clean-code:g01
check "refused skip reason is a gap" 1 "${status}"
check "refused skip reason reported" "REFUSED	clean-code	g01	e.sh	too long to read" "$(lines_starting REFUSED)"
check "out of time kept apart from refused" "OUT_OF_TIME	clean-code	g01	d.md" "$(lines_starting OUT_OF_TIME)"
check "unlisted file reported" "UNLISTED	clean-code	g01	src/b c.sh" "$(lines_starting UNLISTED)"
check "path outside the group reported" "STRAY	clean-code	g01	${raw}/lens/clean-code-g01-p1.md	z.sh" "$(lines_starting STRAY)"
check "re-launch names exactly the unread files" "src/b c.sh|d.md|e.sh" "$(lines_starting RELAUNCH | cut -f5 | paste -sd '|' -)"
check "re-launch is the next pass" "p2" "$(lines_starting RELAUNCH | cut -f4 | sort -u)"

write_lens clean-code-g01-p2 <<'EOF'
EXAMINED:
- src/b c.sh
- d.md
- e.sh
SKIPPED:
SKILLS:
- writing-clean-code
EOF
run clean-code:g01
check "passes add up" "0 PAIR	clean-code	g01	4	4	0	2" "${status} $(lines_starting PAIR)"

status=0
output="$("${script}" --files "${raw}" correctness:g01 clean-code:g01 security:g01 2>&1)" || status=$?
check "file table joins lenses per file" "FILE	d.md	clean-code	correctness, security	-" "$(lines_starting FILE | grep '	d.md	')"
check "file table keeps group order" "a.sh|src/b c.sh|d.md|e.sh" "$(lines_starting FILE | cut -f2 | paste -sd '|' -)"
run correctness:g01
check "file table only with --files" "" "$(lines_starting FILE)"
run security:g01
check "files counted once, and those examined" "4 2" "$(sed -n 's/^FILES=//p' <<<"${output}") $(sed -n 's/^FILES_EXAMINED=//p' <<<"${output}")"
run security:g01 correctness:g01 clean-code:g01
check "a file in several pairs counts once" "4 4" "$(sed -n 's/^FILES=//p' <<<"${output}") $(sed -n 's/^FILES_EXAMINED=//p' <<<"${output}")"

write_lens docs-g02-p1 <<'EOF'
EXAMINED:
SKIPPED:
- x.sh — not relevant to this lens — prose only
SKILLS:
EOF
run docs:g02
check "a skip reason holding a separator still covers its file" "0 PAIR	docs	g02	1	1	0	1" "${status} $(lines_starting PAIR)"

: >"${raw}/lens/contracts-g02-p1.md"
run contracts:g02
check "an empty pass file is missing every block" "MISSING_BLOCK	contracts	g02	${raw}/lens/contracts-g02-p1.md	EXAMINED,SKIPPED,SKILLS" "$(lines_starting MISSING_BLOCK)"
check "an empty pass file is a pass read" "PAIR	contracts	g02	1	0	1	1" "$(lines_starting PAIR)"

printf '%s\tshard\t10\n' d.md >"${raw}/groups/d01.txt"
run correctness:g
check "a prefix takes only its own groups" "g01|g02" "$(lines_starting PAIR | cut -f3 | paste -sd '|' -)"
rm "${raw}/groups/d01.txt"

# Runs the script with options before the raw folder: run_with <option>... -- <pair>...
run_with() {
  local -a options=()
  while [[ "$1" != "--" ]]; do
    options+=("$1")
    shift
  done
  shift
  status=0
  output="$("${script}" "${options[@]}" "${raw}" "$@" 2>&1)" || status=$?
}

# Writes a pass on group g02 holding the given number of findings, each opened by the given
# line, then standard input, then the closing blocks.
write_findings() {
  local name="$1" count="$2" opening="$3" i
  {
    for ((i = 0; i < count; i++)); do
      printf '%s\nFILE: x.sh\nISSUE:\n- something\n---\n' "${opening}"
    done
    cat
    printf 'EXAMINED:\n- x.sh\nSKIPPED:\nSKILLS:\n- none\n'
  } >"${raw}/lens/${name}-g02-p1.md"
}

no_left_out() {
  printf 'NO_LEFT_OUT\t%s\tg02\t%s/lens/%s-g02-p1.md' "$1" "${raw}" "$1"
}

write_findings capped-silent 5 'FINDING: NORMAL' </dev/null
write_findings capped-zero 5 'FINDING: NORMAL' <<<'LEFT_OUT: 0'
write_findings capped-four 4 'FINDING: NORMAL' </dev/null
write_findings capped-critical 5 'FINDING: CRITICAL' <<<'FINDING: NORMAL'
run_with --capped capped-silent -- capped-silent:g02
check "a capped lens at its cap with no LEFT_OUT line is warned about" "$(no_left_out capped-silent)" "$(lines_starting NO_LEFT_OUT)"
check "the warning is not a gap" "0 STATUS=complete" "${status} $(head -n 1 <<<"${output}")"
run_with --capped capped-zero,capped-four,capped-critical -- capped-zero:g02 capped-four:g02 capped-critical:g02
check "LEFT_OUT: 0, 4 NORMAL findings, or 5 of another severity raise no warning" "0 " "${status} $(lines_starting NO_LEFT_OUT)"
run_with --capped capped-zero -- capped-zero:g02 capped-silent:g02
check "a lens not named in --capped raises no warning" "0 " "${status} $(lines_starting NO_LEFT_OUT)"
run capped-silent:g02
check "no warning without --capped" "0 " "${status} $(lines_starting NO_LEFT_OUT)"
run_with --capped docs,capped-silent -- capped-silent:g02
check "a capped lens that was not launched is ignored" "0 $(no_left_out capped-silent)" "${status} $(lines_starting NO_LEFT_OUT)"

write_findings drift-bold 5 '**FINDING:** NORMAL' </dev/null
write_findings drift-ticks 5 "> FINDING: \`NORMAL\` (inferred)" </dev/null
run_with --capped drift-bold,drift-ticks -- drift-bold:g02 drift-ticks:g02
check "bold and quoted NORMAL findings are counted" "$(no_left_out drift-bold)
$(no_left_out drift-ticks)" "$(lines_starting NO_LEFT_OUT)"
write_findings left-bold 5 'FINDING: NORMAL' <<<'**LEFT_OUT:** 2'
write_findings left-quoted 5 'FINDING: NORMAL' <<<'> LEFT_OUT: 2'
write_findings left-fenced 5 'FINDING: NORMAL' <<<$'```\nLEFT_OUT: 2\n```'
run_with --capped left-bold,left-quoted,left-fenced -- left-bold:g02 left-quoted:g02 left-fenced:g02
check "a bold, quoted or fenced LEFT_OUT line is found" "0 " "${status} $(lines_starting NO_LEFT_OUT)"

# SKILL.md, step 8, reads the counts with a grep of its own, so the two must agree on every line.
skill="${script%/scripts/*}/SKILL.md"
left_out_pattern="$(sed -n "s/.*grep -HE '\([^']*LEFT_OUT[^']*\)'.*/\1/p" "${skill}")"
check "SKILL.md, step 8, and the script hold the same LEFT_OUT pattern" yes \
  "$([[ -n "${left_out_pattern}" ]] && grep -qF -- "/${left_out_pattern}/" "${script}" && echo yes)"

check_left_out_form() {
  local expected="$1" line="$2" by_script=count by_grep=none
  write_findings left-form 5 'FINDING: NORMAL' <<<"${line}"
  run_with --capped left-form -- left-form:g02
  [[ -z "$(lines_starting NO_LEFT_OUT)" ]] || by_script=none
  ! grep -qE -- "${left_out_pattern}" "${raw}/lens/left-form-g02-p1.md" || by_grep=count
  check "script and SKILL.md read as ${expected}: ${line}" "${expected} ${expected}" "${by_script} ${by_grep}"
}
check_left_out_form count "\`LEFT_OUT: 2\`"
check_left_out_form count "\`LEFT_OUT\`: 2"
check_left_out_form count '- LEFT_OUT: 2'
check_left_out_form count "\`\`\`LEFT_OUT: 2\`\`\`"
check_left_out_form count 'LEFT_OUT: 2 (minor naming)'
check_left_out_form none 'LEFT_OUT:'
check_left_out_form none '- the brief asks for LEFT_OUT: 0 here'
check_left_out_form none '- LEFT_OUT is never read'
check_left_out_form none "- \`LEFT_OUT: <n>\` is missing from the brief"

write_findings two-pass 5 'FINDING: NORMAL' <<<'LEFT_OUT: 1'
write_findings two-pass-later 5 'FINDING: NORMAL' </dev/null
mv "${raw}/lens/two-pass-later-g02-p1.md" "${raw}/lens/two-pass-g02-p2.md"
run_with --capped two-pass -- two-pass:g02
check "each pass is judged on its own" "NO_LEFT_OUT	two-pass	g02	${raw}/lens/two-pass-g02-p2.md" "$(lines_starting NO_LEFT_OUT)"

write_findings under-cap 3 'FINDING: NORMAL' </dev/null
cp "${raw}/lens/under-cap-g02-p1.md" "${raw}/lens/under-cap-g02-p2.md"
run_with --capped under-cap -- under-cap:g02
check "findings do not add up across passes" "0 " "${status} $(lines_starting NO_LEFT_OUT)"

# A run with a gap: the pass has no closing blocks, so its file must be read again.
for _ in 1 2 3 4 5; do printf 'FINDING: NORMAL\n---\n'; done >"${raw}/lens/capped-gap-g02-p1.md"
for pair in capped-silent:g02 capped-gap:g02; do
  run "${pair}"
  plain="${status} ${output}"
  run_with --capped "${pair%:*}" -- "${pair}"
  check "--capped adds only its warning to ${pair}" "${plain}" "${status} $(grep -v '^NO_LEFT_OUT	' <<<"${output}")"
  check "${pair} is warned about" "$(no_left_out "${pair%:*}")" "$(lines_starting NO_LEFT_OUT)"
done
check "the run with a gap still exits 1" 1 "${status}"

run_with --capped capped-silent --files -- capped-silent:g02
capped_first="${status} ${output}"
check "--capped before --files" "0 $(no_left_out capped-silent) FILE	x.sh	capped-silent	-	-" "${status} $(lines_starting NO_LEFT_OUT) $(lines_starting FILE)"
run_with --files --capped capped-silent -- capped-silent:g02
check "--files before --capped prints the same" "${capped_first}" "${status} ${output}"

first_line() { head -n 1 <<<"${output}"; }
needs_value="2 Error: --capped needs a comma-separated list of lenses"
run_with --capped --files -- capped-silent:g02
check "--capped followed by another option is a usage error" "${needs_value}, got '--files'" "${status} $(first_line)"
run_with --capped -- capped-silent:g02
check "--capped followed by the raw folder is a usage error" "${needs_value}, got '${raw}'" "${status} $(first_line)"
run_with --capped '' -- capped-silent:g02
check "an empty --capped value is a usage error" "${needs_value}, got ''" "${status} $(first_line)"
status=0
output="$("${script}" --capped 2>&1)" || status=$?
check "--capped as the last argument is a usage error" "${needs_value}, got ''" "${status} $(first_line)"

run Correctness:g
check "a malformed pair is a usage error" 2 "${status}"
run correctness:
check "a pair with no group is a usage error" 2 "${status}"
status=0
"${script}" "${work}/no-such-raw" correctness:g >/dev/null 2>&1 || status=$?
check "a missing groups folder is a usage error" 2 "${status}"

# The output must outgrow the pipe's buffer, or the script ends before it meets the closed pipe.
seq -f 'src/file-%g.sh	shard	10' 3000 >"${raw}/groups/big01.txt"
mkdir "${work}/tmp"
TMPDIR="${work}/tmp" "${script}" --files "${raw}" correctness:big01 2>"${work}/stderr" | head -3 >"${work}/first-lines" || true
check "output cut short still starts as usual" "STATUS=gaps|PAIRS=1|FILES=3000" "$(paste -sd '|' "${work}/first-lines")"
check "output cut short raises no unbound variable" "" "$(grep 'unbound variable' "${work}/stderr" || true)"
check "output cut short leaves no temp files" "" "$(ls -A "${work}/tmp")"
rm "${raw}/groups/big01.txt"

run
check "no pairs is a usage error" 2 "${status}"
run correctness:g09
check "an unknown group is a usage error" 2 "${status}"
run docs:d
check "a prefix with no groups is a usage error" 2 "${status}"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
