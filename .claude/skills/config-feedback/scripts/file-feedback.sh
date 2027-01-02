#!/usr/bin/env bash
# The one way config feedback reaches GitHub: always to claude-config, and only after the
# leak check has passed.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  file-feedback.sh [--dry-run] [--no-git-project] --title <text> --body-file <file>
  file-feedback.sh [--dry-run] [--no-git-project] --comment <number|issue URL> --body-file <file>

Files a new issue labelled config-feedback in tommitchell28/claude-config, or adds a
comment to an open one there that carries the label. Prints the link.

The body, and the title, go through check-leaks.sh first. On a hit its findings are
printed and nothing is filed. Run this from the run's own project folder: that is the
project the leak check looks for.

Options:
  --title <text>       File a new issue with this title
  --comment <ref>      Comment on this issue instead. A URL of another repository is refused
  --body-file <file>   Markdown file holding the body
  --no-git-project     The run had no git project; see check-leaks.sh --help
  --dry-run            Do every check, then print what would be filed and file nothing
  -h, --help           Show this help

Exit status:
  0  filed, or a dry run that would have been
  2  refused: wrong arguments, an issue that cannot take the comment, or a leak check that
     could not be done
  3  refused: the leak check found a credential or project detail, listed one hit per line
  4  gh failed, so it may or may not have been filed

Examples:
  file-feedback.sh --dry-run --title "Lessons for delegating-work" --body-file /tmp/body.md
  file-feedback.sh --title "Lessons for delegating-work" --body-file /tmp/body.md
  file-feedback.sh --comment 13 --body-file /tmp/comment.md
USAGE
}

# Keep these three in step with check-leaks.sh.
readonly EXIT_REFUSED=2
readonly EXIT_LEAK=3
readonly TARGET_REPO="tommitchell28/claude-config"

readonly EXIT_GH_FAILED=4
# With the host, so that neither GH_REPO nor GH_HOST can redirect a call.
readonly GH_TARGET="github.com/$TARGET_REPO"
readonly ISSUE_URL_PREFIX="https://$GH_TARGET/issues/"
readonly LABEL="config-feedback"

refuse() {
  echo "Error: $*" >&2
  exit "$EXIT_REFUSED"
}

fail_with_usage() {
  echo "Error: $*" >&2
  usage >&2
  exit "$EXIT_REFUSED"
}

fail_on_gh() {
  echo "Error: gh failed to $*" >&2
  exit "$EXIT_GH_FAILED"
}

refuse_on_leak() {
  local status=0
  "$(dirname "${BASH_SOURCE[0]}")/check-leaks.sh" "$@" >&2 || status=$?
  case "$status" in
    0) ;;
    "$EXIT_LEAK")
      echo "Error: the leak check found what is listed above. Nothing was filed" >&2
      exit "$EXIT_LEAK"
      ;;
    *) refuse "the leak check could not be done. Nothing was filed" ;;
  esac
}

# gh also resolves a pull request's number, and follows an issue moved to another
# repository, so the URL it answers with is checked too.
require_open_feedback_issue() {
  local issue_url="$1" answer found_url state has_label
  answer="$(gh issue view "$issue_url" --repo "$GH_TARGET" --json url,state,labels \
    --jq "[.url, .state, (any(.labels[]; .name == \"$LABEL\") | tostring)] | @tsv")" ||
    fail_on_gh "read $issue_url. Nothing was filed"
  IFS=$'\t' read -r found_url state has_label <<<"$answer"
  [ "$found_url" = "$issue_url" ] || refuse "$issue_url is not an issue of $TARGET_REPO: gh found $found_url"
  [ "$state" = OPEN ] || refuse "$issue_url is not open"
  [ "$has_label" = true ] || refuse "$issue_url does not carry the $LABEL label"
}

print_dry_run() {
  local destination="$1" body_file="$2"
  printf 'Dry run: nothing was filed\nTarget: %s\n%s\n\n' "$TARGET_REPO" "$destination"
  cat "$body_file"
}

main() {
  local is_dry_run=no title="" comment_ref="" body_file=""
  local leak_check_options=()
  while [ $# -gt 0 ]; do
    case "$1" in
      -h | --help)
        usage
        exit 0
        ;;
      --dry-run)
        is_dry_run=yes
        shift
        ;;
      --no-git-project)
        leak_check_options+=(--no-git-project)
        shift
        ;;
      --title | --comment | --body-file)
        [ $# -ge 2 ] && [ -n "$2" ] || fail_with_usage "$1 needs a value"
        case "$1" in
          --title) title="$2" ;;
          --comment) comment_ref="$2" ;;
          --body-file) body_file="$2" ;;
        esac
        shift 2
        ;;
      *) fail_with_usage "unknown argument '$1'" ;;
    esac
  done

  [ -z "$title" ] || [ -z "$comment_ref" ] || fail_with_usage "give --title or --comment, not both"
  [ -n "$title$comment_ref" ] || fail_with_usage "give --title or --comment"
  [[ "$title" != *$'\n'* ]] || fail_with_usage "the title must be one line"
  [ -n "$body_file" ] || fail_with_usage "give --body-file"
  [ -f "$body_file" ] || fail_with_usage "body file not found: $body_file"
  grep -q '[^[:space:]]' "$body_file" || fail_with_usage "the body is empty: $body_file"

  local issue_url=""
  if [[ "$comment_ref" =~ ^[0-9]+$ ]]; then
    issue_url="$ISSUE_URL_PREFIX$comment_ref"
  elif [ -n "$comment_ref" ]; then
    [[ "$comment_ref" == "$ISSUE_URL_PREFIX"* && "${comment_ref#"$ISSUE_URL_PREFIX"}" =~ ^[0-9]+$ ]] ||
      refuse "not an issue of $TARGET_REPO: $comment_ref"
    issue_url="$comment_ref"
  fi

  refuse_on_leak ${leak_check_options[@]+"${leak_check_options[@]}"} --title "$title" "$body_file"

  if [ -n "$issue_url" ]; then
    require_open_feedback_issue "$issue_url"
    if [ "$is_dry_run" = yes ]; then
      print_dry_run "Comment on: $issue_url" "$body_file"
      return
    fi
    gh issue comment "$issue_url" --repo "$GH_TARGET" --body-file "$body_file" ||
      fail_on_gh "comment on $issue_url"
    return
  fi

  if [ "$is_dry_run" = yes ]; then
    print_dry_run "Label: $LABEL"$'\n'"Title: $title" "$body_file"
    return
  fi
  gh issue create --repo "$GH_TARGET" --title "$title" --label "$LABEL" --body-file "$body_file" ||
    fail_on_gh "create the issue"
}

main "$@"
