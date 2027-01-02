#!/usr/bin/env bash
# Move a review's staged files into its run directory, so a session isolated to a linked
# worktree (which may not write into the main worktree) still ends with one run directory.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  store-staged.sh discovery <STAGING_DISCOVERY> <CONTEXT_FILE>
  store-staged.sh review <STAGING_REPORT> <REPORT> <STAGING_AUDIT> <AUDIT> [<STAGING_RAW>]

Pass the values report-paths.sh printed; never build a path by hand.

  discovery  Appends a "## Discovery" heading and then the staged text, byte for byte, to
             the context file, and removes the staged file.
  review     Copies the staged report and audit to their final paths and, when given, the
             STAGING_RAW folder to raw/ beside the final report. Then removes the staged
             copies and the staging folders they leave empty, up to .claude/code-reviews.
             A final report or audit path that is a directory is refused, and so are a final
             raw folder that already exists and a staged path outside .claude/code-reviews.
             A pair whose staging and final paths are the same (a normal checkout) is left
             alone.

On failure the staged files stay where they are, their paths go to stderr, and the exit
status is non-zero. A warning goes to stderr when git does not ignore a staging path.

Examples:
  store-staged.sh discovery "$STAGING_DISCOVERY" "$CONTEXT_FILE"
  store-staged.sh review "$STAGING_REPORT" "$REPORT" "$STAGING_AUDIT" "$AUDIT" "$STAGING_RAW"
USAGE
}

fail() {
  echo "Error: $*" >&2
  exit 1
}

fail_with_usage() {
  echo "Error: $*" >&2
  usage >&2
  exit 1
}

fail_leaving_staged() {
  local reason="$1"
  shift
  echo "Error: $reason" >&2
  local -a still_staged=()
  local file
  for file in "$@"; do
    if [ -e "$file" ]; then still_staged+=("$file"); fi
  done
  if [ ${#still_staged[@]} -gt 0 ]; then
    echo "Staged files left in place:" >&2
    printf '  %s\n' "${still_staged[@]}" >&2
  fi
  exit 1
}

same_path() {
  [ "$1" = "$2" ] || [ "$1" -ef "$2" ]
}

# Staged files are git-ignored only by the reviewed repo's rule; without it they show up as
# untracked changes and are lost when the worktree is removed.
warn_if_not_ignored() {
  local staged="$1" status=0
  git -C "$(dirname "$staged")" check-ignore -q "$(basename "$staged")" 2>/dev/null || status=$?
  if [ "$status" -eq 1 ]; then
    echo "Warning: git does not ignore $staged; add .claude/code-reviews/ to .gitignore" >&2
  fi
}

store_discovery() {
  [ $# -eq 2 ] || fail_with_usage "discovery expects <STAGING_DISCOVERY> <CONTEXT_FILE>"
  local staged="$1" context_file="$2"
  [ -f "$staged" ] || fail "staged discovery not found: $staged"
  [ -f "$context_file" ] || fail_leaving_staged "context file not found: $context_file" "$staged"
  warn_if_not_ignored "$staged"
  # Not "if ! { ...; } >>file": bash ignores the "!" when the redirect itself fails.
  if { printf '\n## Discovery\n\n' && cat "$staged"; } >>"$context_file"; then
    rm -f "$staged"
    echo "STORED=$context_file"
  else
    fail_leaving_staged "could not append to $context_file" "$staged"
  fi
}

# Stops at .claude/code-reviews: .claude itself holds the worktree's other files.
remove_empty_staging_folders() {
  local review_dir run_dir reviews_dir
  review_dir="$(dirname "$1")"
  run_dir="$(dirname "$review_dir")"
  reviews_dir="$(dirname "$run_dir")"
  rmdir "$review_dir" 2>/dev/null || return 0
  rmdir "$run_dir" 2>/dev/null || return 0
  if [ "$(basename "$reviews_dir")" = "code-reviews" ]; then
    rmdir "$reviews_dir" 2>/dev/null || true
  fi
}

store_review() {
  [ $# -eq 4 ] || [ $# -eq 5 ] ||
    fail_with_usage "review expects <STAGING_REPORT> <REPORT> <STAGING_AUDIT> <AUDIT> [<STAGING_RAW>]"
  local -a pairs=("$1" "$2" "$3" "$4") staged_paths=() final_paths=()
  local i
  [ $# -eq 4 ] || pairs+=("$5" "$(dirname "$2")/raw")
  for ((i = 0; i < ${#pairs[@]}; i += 2)); do
    if same_path "${pairs[$i]}" "${pairs[$((i + 1))]}"; then
      echo "UNCHANGED=${pairs[$((i + 1))]}"
    else
      staged_paths+=("${pairs[$i]}")
      final_paths+=("${pairs[$((i + 1))]}")
    fi
  done
  [ ${#staged_paths[@]} -gt 0 ] || return 0

  for i in "${!staged_paths[@]}"; do
    check_staged_pair "${staged_paths[$i]}" "${final_paths[$i]}" "${staged_paths[@]}"
  done
  for i in "${!staged_paths[@]}"; do
    copy_staged "${staged_paths[$i]}" "${final_paths[$i]}" "${staged_paths[@]}"
  done
  for i in "${!staged_paths[@]}"; do
    rm -rf -- "${staged_paths[$i]}"
    remove_empty_staging_folders "${staged_paths[$i]}"
    echo "STORED=${final_paths[$i]}"
  done
}

# Only a path inside a .claude/code-reviews folder is ever copied and then removed, so a
# mistyped staging path (the repo root, say) is refused rather than deleted.
is_review_path() {
  case "$1" in
    */../* | ../* | */.. | ..) return 1 ;;
    .claude/code-reviews/?* | */.claude/code-reviews/?*) return 0 ;;
    *) return 1 ;;
  esac
}

# Usage: check_staged_pair <staged> <final> <every staged path, for the failure message>...
# The raw folder is copied whole, so its final path must not exist yet: cp -R into an
# existing folder would nest it one level down.
check_staged_pair() {
  local staged="$1" final="$2"
  shift 2
  is_review_path "$staged" || fail_leaving_staged "staged path is not inside .claude/code-reviews: $staged" "$@"
  if [ -d "$staged" ]; then
    [ ! -e "$final" ] || fail_leaving_staged "final raw folder already exists: $final" "$@"
  else
    [ -f "$staged" ] || fail_leaving_staged "staged file not found: $staged" "$@"
    [ ! -d "$final" ] || fail_leaving_staged "final path is a directory: $final" "$@"
  fi
  warn_if_not_ignored "$staged"
}

# Usage: copy_staged <staged> <final> <every staged path, for the failure message>...
# A failed cp -R leaves a partial raw folder, which would make a retry fail as "already
# exists", so it is removed before stopping.
copy_staged() {
  local staged="$1" final="$2"
  shift 2
  cp -R -- "$staged" "$final" && return 0
  [ ! -d "$staged" ] || rm -rf -- "$final"
  fail_leaving_staged "could not copy $staged to $final" "$@"
}

main() {
  case "${1:-}" in
    -h | --help)
      usage
      exit 0
      ;;
    discovery)
      shift
      store_discovery "$@"
      ;;
    review)
      shift
      store_review "$@"
      ;;
    *)
      fail_with_usage "expected a subcommand: discovery or review"
      ;;
  esac
}

main "$@"
