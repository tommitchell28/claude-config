#!/usr/bin/env bash
# Runs the reviewing-code grouping script on sample file lists in a throwaway directory.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: group-files-test.sh [-h|--help]

Checks how .claude/skills/reviewing-code/scripts/group-files.sh packs files into
groups: the caps, an oversized file, enlarging groups to fit a maximum, names with
spaces, a shard manifest and an empty list. Works in a temporary directory, which it
removes. Prints one line per case and exits 1 if any fails.

Example:
  tests/group-files-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/skills/reviewing-code/scripts/group-files.sh"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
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

# Prints the value of KEY=value from a summary.
value_of() {
  sed -n "s/^$1=//p" <<<"$2"
}

make_file() {
  local path="$1" lines="$2"
  mkdir -p "$(dirname "${path}")"
  seq 1 "${lines}" >"${path}"
}

# Every file in a list once, in path order: the sorted list of group file contents.
files_in_groups() {
  cut -f1 "$1"/g*.txt | LC_ALL=C sort
}

for i in $(seq -w 1 30); do make_file "lines/f ${i}.txt" 300; done
ls lines/* >lines.list
summary="$("${script}" groups lines.list)"
check "groups stop at the line cap" 5 "$(value_of GROUPS "${summary}")"
check "a full group holds 1800 lines" "1800" "$(awk -F '\t' '{ n += $3 } END { print n }' groups/g01.txt)"
check "names with spaces kept whole" "lines/f 01.txt	lines/f 01.txt	300" "$(head -n 1 groups/g01.txt)"
check "every file in exactly one group" "$(LC_ALL=C sort lines.list)" "$(files_in_groups groups)"
check "not enlarged without a maximum" no "$(value_of ENLARGED "${summary}")"

for i in $(seq -w 1 45); do make_file "many/f${i}" 1; done
ls many/* >many.list
summary="$("${script}" groups many.list)"
check "groups stop at the file cap" "40 5" "$(grep '^GROUP	' <<<"${summary}" | cut -f3 | tr '\n' ' ' | sed 's/ $//')"
check "earlier group files removed" "g01.txt g02.txt" "$(cd groups && echo g*.txt)"

make_file "mixed/a.txt" 100
make_file "mixed/b.txt" 2500
make_file "mixed/c.txt" 100
ls mixed/* >mixed.list
summary="$("${script}" groups mixed.list)"
check "an oversized file gets its own group" "1 1 1" "$(grep '^GROUP	' <<<"${summary}" | cut -f3 | tr '\n' ' ' | sed 's/ $//')"
check "an oversized file is reported" "OVERSIZED	mixed/b.txt	2500" "$(grep '^OVERSIZED' <<<"${summary}")"

cat lines.list mixed.list >both.list
summary="$("${script}" --max-groups 3 groups both.list)"
check "groups enlarged to fit the maximum" "yes 3" "$(value_of ENLARGED "${summary}") $(value_of GROUPS "${summary}")"
check "enlarged caps reported" "4000 80" "$(value_of LINE_CAP "${summary}") $(value_of FILE_CAP "${summary}")"
check "every file in one group after enlarging" "$(LC_ALL=C sort both.list)" "$(files_in_groups groups)"
summary="$("${script}" --max-groups 40 groups both.list)"
check "not enlarged when the count fits" "no 7" "$(value_of ENLARGED "${summary}") $(value_of GROUPS "${summary}")"

make_file "shards/001_x.diff" 12
printf 'HEADER=shards/header.md\nSHARD\tsrc/x y.sh\tshards/001_x.diff\n' >manifest
summary="$("${script}" --prefix d groups manifest)"
check "a shard manifest counts the shard's lines" "src/x y.sh	shards/001_x.diff	12" "$(cat groups/d01.txt)"

make_file "HEADER=x.sh" 5
printf 'HEADER=shards/header.md\nFILE\tHEADER=x.sh\n' >manifest
summary="$("${script}" groups manifest)"
check "a FILE line named like the header is still grouped" "HEADER=x.sh	HEADER=x.sh	5" "$(cat groups/g01.txt)"

summary="$(printf 'f 01.txt\n' | "${script}" --root lines groups)"
check "plain paths read under --root" "f 01.txt	lines/f 01.txt	300" "$(cat groups/g01.txt)"

summary="$("${script}" groups </dev/null)"
check "an empty list makes no groups" "0 0" "$(value_of GROUPS "${summary}") $(value_of FILES "${summary}")"
check "an empty list leaves no group files" "g*.txt" "$(cd groups && echo g*.txt)"

status=0
printf 'missing.txt\n' | "${script}" groups 2>/dev/null >/dev/null || status=$?
check "an unreadable file fails" 1 "${status}"
status=0
"${script}" --max-groups 0 groups </dev/null 2>/dev/null >/dev/null || status=$?
check "a maximum of 0 is a usage error" 2 "${status}"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
