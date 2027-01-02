#!/usr/bin/env bash
# Runs the test runner on throwaway test scripts that pass, fail, or cannot run.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: run-tests-test.sh [-h|--help]

Checks what scripts/run-tests.sh prints for tests that pass and tests that fail, its
exit status, and that it runs tests side by side. Works in a temporary directory, which
it removes. Prints one line per case and exits 1 if any fails.

Example:
  tests/run-tests-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

runner="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/run-tests.sh"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
mkdir "${work}/with space"
cd "${work}"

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

# Writes stdin to an executable test script.
put_test() {
  {
    echo '#!/usr/bin/env bash'
    cat
  } >"$1"
  chmod +x "$1"
}

run_tests() {
  status=0
  output="$("${runner}" "$@" 2>&1)" || status=$?
}

put_test "with space/good-test.sh" <<<'echo "detail of a pass"'
put_test bad-test.sh <<'TEST'
echo "first detail"
echo "last detail" >&2
exit 3
TEST
put_test killed-test.sh <<'TEST'
echo "before the kill"
kill -KILL "${PPID}"
TEST
put_test make-test.sh <<'TEST'
echo "flags: ${MAKEFLAGS-none} ${MFLAGS-none} ${MAKELEVEL-none}"
exit 1
TEST
put_test stdin-test.sh <<'TEST'
input="$(cat)"
[[ -z "${input}" ]]
TEST
echo 'echo "never runs"' >not-executable-test.sh
# Each of the two ends only once the other has started.
put_test meets-b-test.sh <<<'touch a-started; for _ in {1..100}; do [[ ! -e b-started ]] || exit 0; sleep 0.1; done; exit 1'
put_test meets-a-test.sh <<<'touch b-started; for _ in {1..100}; do [[ ! -e a-started ]] || exit 0; sleep 0.1; done; exit 1'

run_tests "with space/good-test.sh"
check "a pass: one line, without the test's output" \
  $'0: ok    with space/good-test.sh\n\n0 of 1 tests failed' "${status}: ${output}"

run_tests bad-test.sh
check "a failure: all of the test's output" \
  $'1: FAIL  ./bad-test.sh\n\n== ./bad-test.sh\nfirst detail\nlast detail\n\n1 of 1 tests failed' \
  "${status}: ${output}"

run_tests bad-test.sh "with space/good-test.sh"
check "a failure among passes: exit status" 1 "${status}"
check "a failure among passes: count" "1 of 2 tests failed" "$(tail -n 1 <<<"${output}")"

# More tests than can start before the kill.
processors="$(getconf _NPROCESSORS_ONLN)"
passing_tests=()
for ((i = 0; i < 4 * processors; i++)); do
  passing_tests+=("with space/good-test.sh")
done
run_tests killed-test.sh "${passing_tests[@]}"
check "a test whose shell is killed: the others still run" \
  "1: 1 of $((4 * processors + 1)) tests failed" "${status}: $(tail -n 1 <<<"${output}")"
check "a test whose shell is killed: its output" "before the kill" "$(grep "before the kill" <<<"${output}")"

run_tests stdin-test.sh <<<"input meant for the runner"
check "a test that reads stdin finds it empty" 0 "${status}"

run_tests not-executable-test.sh
check "a test that is not executable" "1: 1 of 1 tests failed" "${status}: $(tail -n 1 <<<"${output}")"

run_tests missing-test.sh
check "a test that is not there" "1: 1 of 1 tests failed" "${status}: $(tail -n 1 <<<"${output}")"

MAKEFLAGS=k MFLAGS=-k MAKELEVEL=1 run_tests make-test.sh
check "make's variables do not reach a test" "flags: none none none" "$(grep "flags:" <<<"${output}")"

if [[ "${processors}" -gt 1 ]]; then
  run_tests meets-a-test.sh meets-b-test.sh
  check "tests run side by side" 0 "${status}"
fi

run_tests
check "no tests: exit status" 2 "${status}"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
