#!/usr/bin/env bash
# Runs a copy of the jargon hook on sample payloads, with a small ban list of its own.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: check-jargon-test.sh [-h|--help]

Checks that .claude/hooks/check-jargon.sh names each banned term in the text just
written to a prose file, with its alternative, and says nothing about code files,
clean text or a missing ban list. One case uses the repository's own ban list. Works
in a temporary directory, which it removes. Prints one line per case and exits 1 if
any fails. Requires jq.

Example:
  tests/check-jargon-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

mkdir -p "${work}/hooks" "${work}/skills/simplify-response/references"
hook="${work}/hooks/check-jargon.sh"
cp "${repo}/.claude/hooks/check-jargon.sh" "${hook}"
ban_list="${work}/skills/simplify-response/references/jargon-banlist.json"
# The first entry has no pattern, and an empty one would match any text.
cat >"${ban_list}" <<'BAN_LIST'
{
  "autoMatched": [
    { "avoid": "no pattern", "prefer": "nothing" },
    { "avoid": "widgetise", "prefer": "\"make a widget\"", "pattern": "widgeti[sz]e" },
    { "avoid": "gronk", "prefer": "say \"read\"", "pattern": "\\bgronk\\w*" }
  ]
}
BAN_LIST
widgetise_advice='  - widgetise → "make a widget"'
gronk_advice='  - gronk → say "read"'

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

# Leaves the hook's stdout and stderr in $output and its exit status in $status.
run_hook() {
  local payload="$1"
  status=0
  output="$("${hook}" <<<"${payload}" 2>&1)" || status=$?
}

# Builds the payload of a Write (text field "content") or an Edit ("new_string").
payload() {
  local file="$1" text_field="$2" text="$3"
  jq -n --arg file "${file}" --arg field "${text_field}" --rawfile text <(printf '%s' "${text}") \
    '{tool_input: {file_path: $file, ($field): $text}}'
}

expect_advisory() {
  local label="$1" file="$2" text_field="$3" text="$4" advice="$5"
  run_hook "$(payload "${file}" "${text_field}" "${text}")"
  check "${label}: exit status" 2 "${status}"
  check "${label}: names the file" "Plain-voice advisory (not blocking) for ${file} " \
    "$(head -n 1 <<<"${output}" | grep -o '^.* for [^ ]* ' || true)"
  check "${label}: terms listed" "${advice}" "$(grep '^  - ' <<<"${output}" || true)"
}

expect_silence() {
  local label="$1" payload="$2"
  run_hook "${payload}"
  check "${label}" "exit 0, no output" "exit ${status}, ${output:-no output}"
}

for extension in md mdx markdown txt; do
  expect_advisory "written .${extension} file" "notes.${extension}" content "We widgetise it." "${widgetise_advice}"
done
expect_advisory "edit" notes.md new_string "We widgetise it." "${widgetise_advice}"
expect_advisory "two terms, in capitals" notes.md content "WIDGETIZE, then Gronking." \
  "${widgetise_advice}"$'\n'"${gronk_advice}"
expect_advisory "term on the first of many lines" notes.md content \
  "gronk$(printf '\nplain words%.0s' {1..50000})" "${gronk_advice}"

expect_silence "clean text" "$(payload notes.md content "We make a widget.")"
expect_silence "code file" "$(payload notes.sh content "widgetise")"
expect_silence "empty text" "$(payload notes.md content "")"
expect_silence "no text in the payload" '{"tool_input": {"file_path": "notes.md"}}'
expect_silence "no file in the payload" '{"tool_input": {"content": "widgetise"}}'

run_hook "not JSON"
check "malformed JSON: exit status" 0 "${status}"

banned="$(payload notes.md content "widgetise")"
echo "not JSON" >"${ban_list}"
expect_silence "malformed ban list" "${banned}"
rm "${ban_list}"
expect_silence "missing ban list" "${banned}"

hook="${repo}/.claude/hooks/check-jargon.sh"
real_term="$(jq -r '.autoMatched[0].avoid' "${repo}/.claude/skills/simplify-response/references/jargon-banlist.json")"
run_hook "$(payload notes.md content "${real_term}")"
check "the repository's ban list: exit status" 2 "${status}"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
