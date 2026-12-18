#!/usr/bin/env bash
# Runs the reviewing-code snapshot check on a throwaway repository.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: check-snapshot-test.sh [-h|--help]

Checks that .claude/skills/reviewing-code/scripts/check-snapshot.sh passes when HEAD
and the reviewed files are as pinned, ignores files outside the manifest, and fails
when a reviewed file is edited or deleted or HEAD moves. Works in a temporary
directory, which it removes. Prints one line per case and exits 1 if any fails.
Requires git.

Example:
  tests/check-snapshot-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/skills/reviewing-code/scripts/check-snapshot.sh"
work="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${work}"' EXIT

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

value_of() {
  sed -n "s/^$1=//p" <<<"$2"
}

# Prints SNAPSHOT, CHANGED and the exit status on one line.
run_check() {
  local output status=0
  output="$("${script}" "${pinned}" "${work}/manifest.tsv")" || status=$?
  echo "$(value_of SNAPSHOT "${output}") $(value_of CHANGED "${output}") ${status}"
}

git init -q -b main "${work}/repo"
cd "${work}/repo"
mkdir src
printf 'one\n' >"src/a b.sh"
printf 'two\n' >src/c.sh
printf 'other\n' >other.txt
git add -A
git -c user.name=test -c user.email=test@example.com commit -qm init
pinned="$(git rev-parse HEAD)"
printf 'HEADER=shards/header.md\nsrc/a b.sh\nsrc/c.sh\n' >"${work}/manifest.tsv"

check "unchanged as pinned" "unchanged 0 0" "$(run_check)"
printf 'edit\n' >>other.txt
check "a file outside the manifest is ignored" "unchanged 0 0" "$(run_check)"
printf 'edit\n' >>"src/a b.sh"
check "an edited file is reported" "changed 1 1" "$(run_check)"
check "the edited file is named" "CHANGED	src/a b.sh" "$("${script}" "${pinned}" "${work}/manifest.tsv" | grep '^CHANGED	' || true)"
git checkout -q -- "src/a b.sh"
rm src/c.sh
check "a deleted file is reported" "changed 1 1" "$(run_check)"
git checkout -q -- src/c.sh

git add other.txt
git -c user.name=test -c user.email=test@example.com commit -qm later
output="$("${script}" "${pinned}" "${work}/manifest.tsv" || true)"
check "a moved HEAD is reported" "yes changed" "$(value_of HEAD_MOVED "${output}") $(value_of SNAPSHOT "${output}")"

printf 'SHARD\tsrc/c.sh\tshards/001.diff\n' >"${work}/manifest.tsv"
printf 'edit\n' >>src/c.sh
output="$("${script}" HEAD "${work}/manifest.tsv" || true)"
check "SHARD lines read for their path" "CHANGED	src/c.sh" "$(grep '^CHANGED	' <<<"${output}")"
printf 'HEADER=shards/header.md\nFILE\tsrc/c.sh\n' >"${work}/manifest.tsv"
output="$("${script}" HEAD "${work}/manifest.tsv" || true)"
check "FILE lines read for their path" "CHANGED	src/c.sh" "$(grep '^CHANGED	' <<<"${output}")"

status=0
"${script}" not-a-commit "${work}/manifest.tsv" >/dev/null 2>&1 || status=$?
check "a pinned HEAD that is not a commit is a usage error" 2 "${status}"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
