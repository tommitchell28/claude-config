#!/usr/bin/env bash
# Runs the status line hook on sample input, with a stand-in for ccstatusline.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: status-line-test.sh [-h|--help]

Checks what .claude/hooks/status-line.sh passes to ccstatusline, what it prints
when ccstatusline or node is missing, when it writes claude-usage-resets, that
it keeps newer saved figures, which folder it picks, and that the status line
still prints when the file cannot be written. Works in a temporary directory, which it removes. Prints one
line per case and exits 1 if any fails. Requires jq and node.

Example:
  tests/status-line-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
hook="${repo}/.claude/hooks/status-line.sh"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
export HOME="${work}/home"
export XDG_RUNTIME_DIR="${work}/runtime"
export TMPDIR="${work}/tmp"
mkdir "${HOME}" "${XDG_RUNTIME_DIR}" "${TMPDIR}"
runtime_file="${XDG_RUNTIME_DIR}/claude-usage-resets"
tmp_file="${TMPDIR}/claude-usage-resets"

# Prints a status line and records its arguments and stdin.
export RECORD="${work}/record"
mkdir "${RECORD}"
dist="${HOME}/.local/share/ccstatusline/node_modules/ccstatusline/dist"
mkdir -p "${dist}"
cat >"${dist}/ccstatusline.js" <<'FAKE_CCSTATUSLINE'
const fs = require("fs");
fs.writeFileSync(`${process.env.RECORD}/arguments`, process.argv.slice(2).join(" "));
fs.writeFileSync(`${process.env.RECORD}/stdin`, fs.readFileSync(0));
console.log("stand-in status line");
FAKE_CCSTATUSLINE

# Folders for PATH that lack one tool the hook looks for.
link_tools() {
  local folder="$1" tool
  shift
  mkdir "${folder}"
  for tool in "$@"; do
    ln -s "$(command -v "${tool}")" "${folder}/${tool}"
  done
}
link_tools "${work}/without-jq" bash cat dirname node
link_tools "${work}/without-node" bash cat dirname jq mktemp mv rm
mkdir "${work}/failing-mv"
printf '#!/bin/sh\nexit 1\n' >"${work}/failing-mv/mv"
chmod +x "${work}/failing-mv/mv"

five_hour='"five_hour":{"used_percentage":12.5,"resets_at":1738425600}'
seven_day='"seven_day":{"used_percentage":34,"resets_at":1738857600}'
both_windows="${five_hour},${seven_day}"
missing_message="No status line: ccstatusline or node is missing. Run setup.sh in claude-config."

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

sample_json() {
  echo "{\"model\":{\"display_name\":\"Claude Sample\"},\"rate_limits\":{$1}}"
}

# Prints "printed", or what went wrong: the exit code, any stderr or other output.
run_hook_on() {
  local json="$1" output status=0
  output="$("${hook}" <<<"${json}" 2>"${work}/stderr")" || status=$?
  if [[ "${status}" -ne 0 ]]; then
    echo "exit ${status}"
  elif [[ -s "${work}/stderr" ]]; then
    echo "stderr: $(<"${work}/stderr")"
  elif [[ "${output}" == "stand-in status line" ]]; then
    echo "printed"
  else
    echo "${output:-no output}"
  fi
}

run_hook() {
  run_hook_on "$(sample_json "$1")"
}

# The file's lines joined by "|", or "absent".
saved_usage() {
  if [[ -e "$1" ]]; then
    paste -sd '|' "$1"
  else
    echo "absent"
  fi
}

check "no usage: status line" printed "$(run_hook '')"
check "no usage: file" absent "$(saved_usage "${runtime_file}")"
check "only the 7-day window: status line" printed "$(run_hook "${seven_day}")"
check "only the 7-day window: file" absent "$(saved_usage "${runtime_file}")"

check "both windows: status line" printed "$(run_hook "${both_windows}")"
check "both windows: ccstatusline gets the JSON" "$(sample_json "${both_windows}")" "$(<"${RECORD}/stdin")"
check "both windows: ccstatusline gets this repo's config" \
  "--config ${repo}/.claude/ccstatusline.json" "$(<"${RECORD}/arguments")"
check "both windows: file" "1738425600|1738857600|12.5|34" "$(saved_usage "${runtime_file}")"
check "both windows: nothing in TMPDIR" absent "$(saved_usage "${tmp_file}")"
check "only the 5-hour window: status line" printed "$(run_hook "${five_hour}")"
check "only the 5-hour window: file, 7-day lines empty" "1738425600||12.5|" \
  "$(saved_usage "${runtime_file}")"
check "no percentages: status line" printed "$(run_hook '"five_hour":{"resets_at":1738425600}')"
check "no percentages: file, last three lines empty" "1738425600|||" "$(saved_usage "${runtime_file}")"

# Sets the saved file's text, runs the hook on a 5-hour window and checks the file after.
expect_saved() {
  local label="$1" saved="$2" reset="$3" used="$4" expected="$5"
  printf '%b' "${saved}" >"${runtime_file}"
  check "${label}: status line" printed \
    "$(run_hook "\"five_hour\":{\"resets_at\":${reset},\"used_percentage\":${used}}")"
  check "${label}: file" "${expected}" "$(saved_usage "${runtime_file}")"
}

newer='2000\n9000\n90.5\n40\n'
expect_saved "older percentage, same window" "${newer}" 2000 20 "2000|9000|90.5|40"
expect_saved "percentage lower by a fraction" "${newer}" 2000 90.4 "2000|9000|90.5|40"
expect_saved "older percentage with fewer digits" "${newer}" 2000 9.7 "2000|9000|90.5|40"
expect_saved "older window, higher percentage" "${newer}" 1000 95 "2000|9000|90.5|40"
expect_saved "newer percentage, same window" "${newer}" 2000 90.6 "2000||90.6|"
expect_saved "new window, lower percentage" "${newer}" 3000 1 "3000||1|"
expect_saved "no percentage in the JSON" "${newer}" 2000 null "2000|||"
expect_saved "saved file empty" "" 2000 20 "2000||20|"
expect_saved "saved file garbage" 'not\na usage\nfile\n' 2000 20 "2000||20|"
expect_saved "saved file with two lines" '2000\n9000\n' 2000 20 "2000||20|"

check "after the saves: no other file in the folder" claude-usage-resets "$(ls -A "${XDG_RUNTIME_DIR}")"
check "rename fails: status line" printed \
  "$(PATH="${work}/failing-mv:${PATH}" run_hook "${both_windows}")"
check "rename fails: saved file kept" "2000||20|" "$(saved_usage "${runtime_file}")"
check "rename fails: no other file in the folder" claude-usage-resets "$(ls -A "${XDG_RUNTIME_DIR}")"
mkdir -p "${work}/blocked/claude-usage-resets"
check "a folder has the file's name: status line" printed \
  "$(XDG_RUNTIME_DIR="${work}/blocked" run_hook "${both_windows}")"
check "a folder has the file's name: nothing left behind" "${work}/blocked/claude-usage-resets" \
  "$(find "${work}/blocked" -mindepth 1)"

check "XDG_RUNTIME_DIR unset: status line" printed \
  "$(unset XDG_RUNTIME_DIR && run_hook "${both_windows}")"
check "XDG_RUNTIME_DIR unset: file in TMPDIR" "1738425600|1738857600|12.5|34" \
  "$(saved_usage "${tmp_file}")"

check "folder missing: status line" printed \
  "$(XDG_RUNTIME_DIR="${work}/missing" run_hook "${both_windows}")"
check "folder missing: not created" absent "$(saved_usage "${work}/missing")"
mkdir "${work}/locked"
chmod a-w "${work}/locked"
check "folder not writable: status line" printed \
  "$(XDG_RUNTIME_DIR="${work}/locked" run_hook "${both_windows}")"

rm "${runtime_file}"
check "malformed JSON: ccstatusline still runs" printed "$(run_hook_on '{"rate_limits":')"
check "malformed JSON: ccstatusline gets it unchanged" '{"rate_limits":' "$(<"${RECORD}/stdin")"
check "malformed JSON: file" absent "$(saved_usage "${runtime_file}")"
check "jq missing: status line" printed "$(PATH="${work}/without-jq" run_hook "${both_windows}")"
check "jq missing: file" absent "$(saved_usage "${runtime_file}")"

check "node missing: says so and exits 0" "${missing_message}" \
  "$(PATH="${work}/without-node" run_hook "${both_windows}")"
rm -r "${dist}"
rm "${runtime_file}"
check "ccstatusline missing: says so and exits 0" "${missing_message}" "$(run_hook "${both_windows}")"
check "ccstatusline missing: usage is still saved" "1738425600|1738857600|12.5|34" \
  "$(saved_usage "${runtime_file}")"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
