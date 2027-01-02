#!/usr/bin/env bash
# Runs test scripts in parallel, and shows the output of only those that fail.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: run-tests.sh [-h|--help] TEST...

Runs each test script, as many at once as there are processors. Prints one line for
each as it ends, then the full output of each that failed. Exits 1 if any failed, and 2
if it was given none.

Example:
  scripts/run-tests.sh tests/*-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

if [[ $# -eq 0 ]]; then
  show_help >&2
  exit 2
fi

# `make` sets these, and a test that runs `make` itself would inherit its flags.
unset MAKEFLAGS MFLAGS MAKELEVEL

results="$(mktemp -d)"
export results
trap 'rm -rf "${results}"' EXIT

run_test() {
  local number="$1" test="$2"
  if "${test}" >"${results}/${number}.log" 2>&1; then
    touch "${results}/${number}.passed"
    echo "ok    ${test}"
  else
    echo "FAIL  ${test}"
  fi
}
export -f run_test

tests=()
for test in "$@"; do
  # A bare name would be looked up in PATH.
  [[ "${test}" == */* ]] || test="./${test}"
  tests+=("${test}")
done

# xargs starts no more tests once a shell that it started is killed. So each test runs in a
# subshell of that shell, and one that is killed has no .passed file, which is reported below.
for number in "${!tests[@]}"; do
  printf '%s\0' "${number}" "${tests[number]}"
done | xargs -0 -n 2 -P "$(getconf _NPROCESSORS_ONLN)" bash -c '(run_test "$@") || true' run_test || true

failures=0
for number in "${!tests[@]}"; do
  [[ ! -e "${results}/${number}.passed" ]] || continue
  failures=$((failures + 1))
  printf '\n== %s\n' "${tests[number]}"
  cat "${results}/${number}.log" || true
done

printf '\n%s of %s tests failed\n' "${failures}" "${#tests[@]}"
[[ "${failures}" -eq 0 ]]
