#!/usr/bin/env bash
# Runs the reviewing-code run-folder scripts in a throwaway repository and linked worktree.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: store-staged-test.sh [-h|--help]

Checks that .claude/skills/reviewing-code/scripts/report-paths.sh prints and creates
STAGING_RAW, and that store-staged.sh review moves the raw folder into the run folder
from a linked worktree, leaves everything staged when it fails, and changes nothing
in a normal checkout. Works in a temporary directory, which it removes. Prints one
line per case and exits 1 if any fails. Requires git.

Example:
  tests/store-staged-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

scripts="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/skills/reviewing-code/scripts"
work="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${work}"' EXIT

main_checkout="${work}/main"
linked_worktree="${work}/linked"
git init -q -b main "${main_checkout}"
printf '.claude/code-reviews/\n' >"${main_checkout}/.gitignore"
git -C "${main_checkout}" add .gitignore
git -C "${main_checkout}" -c user.name=test -c user.email=test@example.com commit -qm init
git -C "${main_checkout}" worktree add -q -b feature "${linked_worktree}"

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

exists() {
  [[ -e "$1" ]] && echo yes || echo no
}

# Runs report-paths.sh in a checkout and loads its KEY=value lines as shell variables.
new_run() {
  local checkout="$1" slug="$2" line
  while IFS= read -r line; do
    printf -v "${line%%=*}" '%s' "${line#*=}"
  done < <(cd "${checkout}" && "${scripts}/report-paths.sh" "${slug}")
}

stage_review_files() {
  mkdir -p "${STAGING_RAW}/lens" "${STAGING_RAW}/groups"
  echo report >"${STAGING_REPORT}"
  echo audit >"${STAGING_AUDIT}"
  echo finding >"${STAGING_RAW}/lens/correctness-g01-p1.md"
  echo note >"${STAGING_RAW}/lens/a note with spaces.md"
}

# Runs store-staged.sh review in a checkout, leaving output in $output and status in $status.
store_review() {
  local checkout="$1"
  shift
  status=0
  output="$(cd "${checkout}" && "${scripts}/store-staged.sh" review "$@" 2>&1)" || status=$?
}

new_run "${linked_worktree}" linked
check "linked worktree: STAGING_RAW in the worktree" "${linked_worktree}/.claude/code-reviews/$(basename "${RUN_DIR}")/review/raw" "${STAGING_RAW}"
check "linked worktree: STAGING_RAW created" yes "$(exists "${STAGING_RAW}")"
stage_review_files
store_review "${linked_worktree}" "${STAGING_REPORT}" "${REPORT}" "${STAGING_AUDIT}" "${AUDIT}" "${STAGING_RAW}"
check "linked worktree: stored" 0 "${status}"
check "linked worktree: raw folder reported" "STORED=${RUN_DIR}/review/raw" "$(grep raw <<<"${output}")"
check "linked worktree: raw files in the run folder" "finding note" \
  "$(cat "${RUN_DIR}/review/raw/lens/correctness-g01-p1.md" "${RUN_DIR}/review/raw/lens/a note with spaces.md" | paste -sd ' ' -)"
check "linked worktree: report in the run folder" report "$(cat "${REPORT}")"
check "linked worktree: staging folders removed" no "$(exists "${linked_worktree}/.claude/code-reviews")"

new_run "${linked_worktree}" refused
stage_review_files
mkdir -p "${RUN_DIR}/review/raw"
store_review "${linked_worktree}" "${STAGING_REPORT}" "${REPORT}" "${STAGING_AUDIT}" "${AUDIT}" "${STAGING_RAW}"
check "existing final raw folder: refused" 1 "${status}"
check "existing final raw folder: everything left staged" "yes yes yes" \
  "$(exists "${STAGING_REPORT}") $(exists "${STAGING_AUDIT}") $(exists "${STAGING_RAW}/lens/a note with spaces.md")"
check "existing final raw folder: nothing copied" "no no" "$(exists "${REPORT}") $(exists "${RUN_DIR}/review/raw/lens")"
check "existing final raw folder: staged raw named" yes "$(grep -q "^  ${STAGING_RAW}$" <<<"${output}" && echo yes || echo no)"

new_run "${linked_worktree}" missing
stage_review_files
rm "${STAGING_AUDIT}"
store_review "${linked_worktree}" "${STAGING_REPORT}" "${REPORT}" "${STAGING_AUDIT}" "${AUDIT}" "${STAGING_RAW}"
check "missing staged file: refused, nothing copied, rest left staged" "1 no no yes yes" \
  "${status} $(exists "${REPORT}") $(exists "${RUN_DIR}/review/raw") $(exists "${STAGING_REPORT}") $(exists "${STAGING_RAW}/lens")"

new_run "${linked_worktree}" final-dir
stage_review_files
mkdir -p "${AUDIT}"
store_review "${linked_worktree}" "${STAGING_REPORT}" "${REPORT}" "${STAGING_AUDIT}" "${AUDIT}" "${STAGING_RAW}"
check "final path a directory: refused, nothing copied, all left staged" "1 no yes yes" \
  "${status} $(exists "${REPORT}") $(exists "${STAGING_REPORT}") $(exists "${STAGING_AUDIT}")"

new_run "${linked_worktree}" outside
stage_review_files
mkdir -p "${linked_worktree}/src"
echo keep >"${linked_worktree}/src/keep.sh"
store_review "${linked_worktree}" "${STAGING_REPORT}" "${REPORT}" "${STAGING_AUDIT}" "${AUDIT}" "${linked_worktree}/src"
check "staged path outside code-reviews: refused and kept" "1 keep no" \
  "${status} $(cat "${linked_worktree}/src/keep.sh") $(exists "${RUN_DIR}/review/raw")"
store_review "${linked_worktree}" "${linked_worktree}/.claude/code-reviews/../../src/keep.sh" "${REPORT}" "${STAGING_AUDIT}" "${AUDIT}"
check "staged path climbing out of code-reviews: refused" "1 keep" "${status} $(cat "${linked_worktree}/src/keep.sh")"

store_review "${linked_worktree}" "${STAGING_REPORT}" "${REPORT}" "${STAGING_AUDIT}"
check "review with three arguments: usage error" 1 "${status}"
status=0
"${scripts}/store-staged.sh" publish >/dev/null 2>&1 || status=$?
check "unknown subcommand: usage error" 1 "${status}"

new_run "${linked_worktree}" without-raw
stage_review_files
store_review "${linked_worktree}" "${STAGING_REPORT}" "${REPORT}" "${STAGING_AUDIT}" "${AUDIT}"
check "without STAGING_RAW: report and audit stored as before" "0 2" "${status} $(grep -c '^STORED=' <<<"${output}")"

new_run "${main_checkout}" normal
check "normal checkout: STAGING_RAW in the run folder" "${RUN_DIR}/review/raw" "${STAGING_RAW}"
check "normal checkout: STAGING_RAW created" yes "$(exists "${main_checkout}/${STAGING_RAW}")"
(cd "${main_checkout}" && stage_review_files)
store_review "${main_checkout}" "${STAGING_REPORT}" "${REPORT}" "${STAGING_AUDIT}" "${AUDIT}" "${STAGING_RAW}"
check "normal checkout: no-op" "0 3" "${status} $(grep -c '^UNCHANGED=' <<<"${output}")"
check "normal checkout: raw files untouched" finding "$(cat "${main_checkout}/${STAGING_RAW}/lens/correctness-g01-p1.md")"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
