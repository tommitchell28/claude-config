#!/usr/bin/env bash
# Runs the status line hook on sample input and checks the usage reset times it saves.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: status-line-test.sh [-h|--help]

Checks when .claude/hooks/status-line.sh writes claude-usage-resets, which folder
it picks, and that the status line still prints when the file cannot be written.
Works in a temporary directory, which it removes. Prints one line per case and
exits 1 if any fails. Requires git and jq.

Example:
  tests/status-line-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

hook="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/hooks/status-line.sh"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
export XDG_RUNTIME_DIR="${work}/runtime"
export TMPDIR="${work}/tmp"
mkdir "${XDG_RUNTIME_DIR}" "${TMPDIR}"
runtime_file="${XDG_RUNTIME_DIR}/claude-usage-resets"
tmp_file="${TMPDIR}/claude-usage-resets"

five_hour='"five_hour":{"used_percentage":12,"resets_at":1738425600}'
seven_day='"seven_day":{"used_percentage":34,"resets_at":1738857600}'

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

# Prints "printed", or what went wrong: the exit code, a missing line or any stderr.
run_hook() {
  local rate_limits="$1" output status=0
  output="$("${hook}" <<<"{\"model\":{\"display_name\":\"Claude Sample\"},\"rate_limits\":{${rate_limits}}}" \
    2>"${work}/stderr")" || status=$?
  if [[ "${status}" -ne 0 ]]; then
    echo "exit ${status}"
  elif [[ -s "${work}/stderr" ]]; then
    echo "stderr: $(<"${work}/stderr")"
  elif [[ "${output}" != *Sample*Session:* ]]; then
    echo "no status line"
  else
    echo "printed"
  fi
}

# The file's lines joined by "|", or "absent".
saved_times() {
  if [[ -e "$1" ]]; then
    paste -sd '|' "$1"
  else
    echo "absent"
  fi
}

check "times missing: status line" printed "$(run_hook '')"
check "times missing: file" absent "$(saved_times "${runtime_file}")"
check "only the 7-day time: status line" printed "$(run_hook "${seven_day}")"
check "only the 7-day time: file" absent "$(saved_times "${runtime_file}")"

check "both times: status line" printed "$(run_hook "${five_hour},${seven_day}")"
check "both times: file" "1738425600|1738857600" "$(saved_times "${runtime_file}")"
check "both times: nothing in TMPDIR" absent "$(saved_times "${tmp_file}")"
check "only the 5-hour time: status line" printed "$(run_hook "${five_hour}")"
check "only the 5-hour time: file, second line empty" "1738425600|" "$(saved_times "${runtime_file}")"

check "XDG_RUNTIME_DIR unset: status line" printed \
  "$(unset XDG_RUNTIME_DIR && run_hook "${five_hour},${seven_day}")"
check "XDG_RUNTIME_DIR unset: file in TMPDIR" "1738425600|1738857600" "$(saved_times "${tmp_file}")"

check "folder missing: status line" printed \
  "$(XDG_RUNTIME_DIR="${work}/missing" run_hook "${five_hour},${seven_day}")"
check "folder missing: not created" absent "$(saved_times "${work}/missing")"
mkdir "${work}/locked"
chmod a-w "${work}/locked"
check "folder not writable: status line" printed \
  "$(XDG_RUNTIME_DIR="${work}/locked" run_hook "${five_hour},${seven_day}")"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
