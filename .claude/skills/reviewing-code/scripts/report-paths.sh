#!/usr/bin/env bash
# Create one timestamped directory for a review and print its artifact paths.
set -euo pipefail

readonly REVIEWS_SUBDIR=".claude/code-reviews"

usage() {
  cat <<'USAGE'
Usage: report-paths.sh [slug]

Creates .claude/code-reviews/review-YYYYMMDD-HHMMSS[-slug]/ using UTC and prints:
  RUN_DIR=<run directory>
  CONTEXT_FILE=<run directory>/context.md
  SHARD_DIR=<run directory>/context-shards
  REPORT=<run directory>/review/report.md
  AUDIT=<run directory>/review/audit.md
  REPO_ROOT=<absolute top level of the checkout this runs in: the reviewed tree>
  STAGING_REPORT=<where to write the report with the Write tool>
  STAGING_AUDIT=<where to write the audit with the Write tool>
  STAGING_DISCOVERY=<where the discovery agent writes its sections>
  STAGING_RAW=<folder, created, for the groups and the agents' raw output files>

Paths are relative to the reviewed repo's root. In a linked worktree, the run directory goes
under the main worktree's .claude/code-reviews/ instead and the paths are absolute, so the
review outlives the worktree.

Staging paths are where a session may write before store-staged.sh moves the files into the
run directory. In a linked worktree they are absolute paths in the worktree's own
.claude/code-reviews/<run>/review/, because a session isolated to the worktree cannot write
into the main worktree. In a normal checkout STAGING_REPORT and STAGING_AUDIT equal REPORT
and AUDIT, STAGING_DISCOVERY is <run directory>/review/discovery.md and STAGING_RAW is
<run directory>/review/raw.

The optional slug is a short label such as pr-12 or issue-7: letters, digits and single
hyphens, converted to lowercase. Fails if the run exists.

Example:
  report-paths.sh pr-12
USAGE
}

fail_with_usage() {
  echo "Error: $*" >&2
  usage >&2
  exit 1
}

parse_args() {
  case "${1:-}" in
    -h | --help)
      usage
      exit 0
      ;;
  esac
  [ $# -le 1 ] || fail_with_usage "expected at most one slug"
  slug="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')"
  [[ -z "$slug" || "$slug" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || fail_with_usage "invalid slug '$slug'"
}

# Print the main worktree's path when the current directory is a linked worktree, else nothing.
main_worktree_if_linked() {
  local git_dir common_dir
  git_dir="$(git rev-parse --path-format=absolute --git-dir 2>/dev/null)" || return 0
  common_dir="$(git rev-parse --path-format=absolute --git-common-dir)"
  [ "$git_dir" != "$common_dir" ] || return 0
  git worktree list --porcelain | sed -n '1s/^worktree //p'
}

repo_root() {
  git rev-parse --show-toplevel 2>/dev/null || pwd
}

main() {
  parse_args "$@"
  local main_worktree root run_name reviews_dir run_dir staging_dir staging_report staging_audit
  main_worktree="$(main_worktree_if_linked)"
  root="$(repo_root)"
  run_name="review-$(date -u +%Y%m%d-%H%M%S)${slug:+-$slug}"
  reviews_dir="${main_worktree:+$main_worktree/}$REVIEWS_SUBDIR"
  run_dir="$reviews_dir/$run_name"
  mkdir -p "$reviews_dir"
  mkdir "$run_dir"
  mkdir "$run_dir/context-shards" "$run_dir/review"
  if [ -n "$main_worktree" ]; then
    staging_dir="$root/$REVIEWS_SUBDIR/$run_name/review"
    mkdir -p "$staging_dir"
    staging_report="$staging_dir/report.md"
    staging_audit="$staging_dir/audit.md"
  else
    staging_dir="$run_dir/review"
    staging_report="$run_dir/review/report.md"
    staging_audit="$run_dir/review/audit.md"
  fi
  mkdir "$staging_dir/raw"
  printf 'RUN_DIR=%s\nCONTEXT_FILE=%s/context.md\nSHARD_DIR=%s/context-shards\nREPORT=%s/review/report.md\nAUDIT=%s/review/audit.md\n' \
    "$run_dir" "$run_dir" "$run_dir" "$run_dir" "$run_dir"
  printf 'REPO_ROOT=%s\nSTAGING_REPORT=%s\nSTAGING_AUDIT=%s\nSTAGING_DISCOVERY=%s/discovery.md\nSTAGING_RAW=%s/raw\n' \
    "$root" "$staging_report" "$staging_audit" "$staging_dir" "$staging_dir"
}

main "$@"
