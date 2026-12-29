#!/usr/bin/env bash
# Runs the format-on-write hook on sample payloads, with a stand-in for npx.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: format-on-write-test.sh [-h|--help]

Checks that .claude/hooks/format-on-write.sh formats and reports a file in a git
repository, and leaves a file outside one alone. A stand-in npx does the
formatting, so prettier is never run or downloaded. Works in a temporary
directory, which it removes. Prints one line per case and exits 1 if any fails,
or if the temporary directory is itself inside a git repository. Requires git
and jq.

Example:
  tests/format-on-write-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

hook="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/hooks/format-on-write.sh"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

# Set when a git hook runs this test, and would make every folder look like a repository.
unset GIT_DIR GIT_WORK_TREE

if enclosing="$(git -C "${work}" rev-parse --show-toplevel 2>/dev/null)"; then
  echo "Cannot test: the temporary directory ${work} is inside the git repository ${enclosing}." >&2
  echo "Set TMPDIR to a directory outside any git repository." >&2
  exit 1
fi

repository="${work}/repository"
plain="${work}/plain folder"
git init -q -b main "${repository}"
mkdir "${repository}/sub dir" "${plain}"

# Records its arguments and changes the file, which is the last one.
export RECORD="${work}/npx-arguments"
mkdir "${work}/bin"
cat >"${work}/bin/npx" <<'FAKE_NPX'
#!/usr/bin/env bash
echo "$*" >"${RECORD}"
echo "formatted" >"${!#}"
FAKE_NPX
chmod +x "${work}/bin/npx"
export PATH="${work}/bin:${PATH}"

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

# Prints what the hook reported to Claude, "silent", or what went wrong.
run_hook() {
  local file="$1" output status=0
  rm -f "${RECORD}"
  output="$(jq -n --arg file "${file}" '{tool_input: {file_path: $file}}' | "${hook}" 2>&1)" || status=$?
  if [[ "${status}" -ne 0 ]]; then
    echo "exit ${status}: ${output}"
  elif [[ -z "${output}" ]]; then
    echo "silent"
  else
    jq -r '.hookSpecificOutput.additionalContext' <<<"${output}" 2>/dev/null || echo "not JSON: ${output}"
  fi
}

npx_arguments() {
  if [[ -e "${RECORD}" ]]; then
    cat "${RECORD}"
  else
    echo "not run"
  fi
}

expect_formatted() {
  local label="$1" file="$2"
  echo "original" >"${file}"
  check "${label}: reported" "prettier reformatted ${file}" "$(run_hook "${file}")"
  check "${label}: the stand-in npx ran" \
    "--yes prettier --write --ignore-unknown ${file}" "$(npx_arguments)"
  check "${label}: file" formatted "$(<"${file}")"
}

expect_left_alone() {
  local label="$1" file="$2"
  echo "original" >"${file}"
  check "${label}: no output" silent "$(run_hook "${file}")"
  check "${label}: npx" "not run" "$(npx_arguments)"
  check "${label}: file" original "$(<"${file}")"
}

expect_formatted "in a repository" "${repository}/notes.md"
expect_formatted "in a repository's subfolder" "${repository}/sub dir/notes.md"
expect_left_alone "in a plain folder" "${plain}/notes.md"

# The hook must look at the file's folder, not at the one it runs in.
cd "${repository}"
expect_left_alone "in a plain folder, run from a repository" "${plain}/notes.md"
cd "${plain}"
expect_formatted "in a repository, run from a plain folder" "${repository}/notes.md"

check "missing file: no output" silent "$(run_hook "${repository}/missing.md")"
check "missing file: npx" "not run" "$(npx_arguments)"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
