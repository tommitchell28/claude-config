#!/usr/bin/env bash
# Runs the plan file script in a throwaway project, with a stand-in for date.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: plan-path-test.sh [-h|--help]

Checks the file that .claude/skills/plan-with-triage/scripts/plan-path.sh creates and
the path it prints, and that it refuses a bad slug, a second argument and a file that
exists. A stand-in date gives a fixed time. Works in a temporary directory, which it
removes. Prints one line per case and exits 1 if any fails.

Example:
  tests/plan-path-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

plan_path="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/skills/plan-with-triage/scripts/plan-path.sh"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

# Answers only when asked for UTC in the format that the file name uses.
mkdir "${work}/bin" "${work}/project"
cat >"${work}/bin/date" <<'FAKE_DATE'
#!/usr/bin/env bash
[[ "$*" == "-u +%Y%m%d-%H%M%S" ]] && echo "20270102-030405"
FAKE_DATE
chmod +x "${work}/bin/date"
export PATH="${work}/bin:${PATH}"
cd "${work}/project"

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

# Leaves the script's stdout, stderr and exit status behind.
run_plan_path() {
  status=0
  output="$("${plan_path}" "$@" 2>"${work}/stderr")" || status=$?
  errors="$(<"${work}/stderr")"
}

plan_files() {
  find . -type f | LC_ALL=C sort
}

expect_created() {
  local label="$1" path="$2"
  shift 2
  rm -rf .claude
  run_plan_path "$@"
  check "${label}: exit status" 0 "${status}"
  check "${label}: prints the path" "${path}" "${output}"
  check "${label}: the one file created" "./${path}" "$(plan_files)"
}

expect_refused() {
  local label="$1" message="$2"
  shift 2
  rm -rf .claude
  run_plan_path "$@"
  check "${label}: exit status" 1 "${status}"
  check "${label}: message" "Error: ${message}" "$(head -n 1 <<<"${errors}")"
  check "${label}: no path printed" "" "${output}"
  check "${label}: no file created" "" "$(plan_files)"
}

expect_created "no slug" .claude/plans/plan-20270102-030405.md
expect_created "slug in capitals" .claude/plans/plan-20270102-030405-fix-issue-66.md Fix-Issue-66

for slug in "two words" ../escape double--hyphen trailing- under_score; do
  expect_refused "slug '${slug}'" "invalid slug '${slug}'" "${slug}"
done
expect_refused "two slugs" "expected at most one slug" first second

expect_created "before the same second again" .claude/plans/plan-20270102-030405-taken.md taken
echo "a plan" >"${output}"
run_plan_path taken
check "file exists: exit status" 1 "${status}"
check "file exists: no path printed" "" "${output}"
check "file exists: kept" "a plan" "$(<.claude/plans/plan-20270102-030405-taken.md)"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
