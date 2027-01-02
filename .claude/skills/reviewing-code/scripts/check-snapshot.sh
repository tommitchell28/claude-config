#!/usr/bin/env bash
# Check, at the end of a file-set review, that HEAD is still the pinned commit and that no
# reviewed file differs from it on disk, so the report can say what the lenses truly read.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: check-snapshot.sh <pinned-head> <manifest>

<pinned-head> is the HEAD that get-changes.sh printed at the start of the review.
<manifest> lists the files reviewed: shard-context.sh's manifest (HEADER= lines ignored,
SHARD and FILE lines read for their repo path) or plain repo paths, one per line.

Compares each listed file on disk, staged or not, with the pinned commit, and HEAD now
with the pinned commit. Prints:
  PINNED_HEAD=<sha>
  HEAD_NOW=<sha>
  HEAD_MOVED=<no | yes>
  FILES=<files listed>
  CHANGED=<files that differ from the pinned commit, deleted ones included>
  SNAPSHOT=<unchanged | changed>
  CHANGED<TAB><path>     one per file that differs

Exit status: 0 unchanged, 1 changed (HEAD moved or a file differs), 2 usage error or a
pinned HEAD that is not a commit.

Example:
  check-snapshot.sh "$HEAD" "$STAGING_RAW/manifest.tsv"
USAGE
}

fail_with_usage() {
  echo "Error: $*" >&2
  usage >&2
  exit 2
}

parse_args() {
  case "${1:-}" in
    -h | --help)
      usage
      exit 0
      ;;
  esac
  [ $# -eq 2 ] || fail_with_usage "expected <pinned-head> <manifest>"
  pinned_head="$1"
  manifest="$2"
  [ -f "$manifest" ] || fail_with_usage "manifest not found: $manifest"
  git rev-parse --verify --quiet "$pinned_head^{commit}" >/dev/null ||
    fail_with_usage "not a commit: $pinned_head"
}

# Prints one repo path per manifest line that names a file.
listed_paths() {
  awk -F '\t' '
		$0 == "" || /^HEADER=/ { next }
		$1 == "SHARD" { print $2; next }
		$1 == "FILE" { sub(/^FILE\t/, ""); print; next }
		{ print }
	' "$manifest"
}

main() {
  parse_args "$@"
  local head_now is_head_moved="no" changed_list="" path
  local -a literal_paths=()
  head_now="$(git rev-parse HEAD)"
  [ "$head_now" = "$(git rev-parse "$pinned_head^{commit}")" ] || is_head_moved="yes"
  while IFS= read -r path; do
    literal_paths+=(":(top,literal)$path")
  done < <(listed_paths)
  if [ "${#literal_paths[@]}" -gt 0 ]; then
    changed_list="$(git -c core.quotePath=false diff --name-only --no-renames "$pinned_head" -- "${literal_paths[@]}")"
  fi
  local changed_count
  changed_count="$(printf '%s\n' "$changed_list" | grep -c . || true)"
  local snapshot="unchanged"
  if [ "$is_head_moved" = "yes" ] || [ "$changed_count" -gt 0 ]; then
    snapshot="changed"
  fi
  printf 'PINNED_HEAD=%s\nHEAD_NOW=%s\nHEAD_MOVED=%s\nFILES=%d\nCHANGED=%d\nSNAPSHOT=%s\n' \
    "$pinned_head" "$head_now" "$is_head_moved" "${#literal_paths[@]}" "$changed_count" "$snapshot"
  [ -z "$changed_list" ] || printf '%s\n' "$changed_list" | awk '{ print "CHANGED\t" $0 }'
  [ "$snapshot" = "unchanged" ]
}

main "$@"
