#!/usr/bin/env bash
# Runs the config-feedback filing wrapper against a stand-in gh, so nothing reaches GitHub.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: file-feedback-test.sh [-h|--help]

Checks what .claude/skills/config-feedback/scripts/file-feedback.sh files, with which gh
arguments, and what it refuses. A fake gh comes first on PATH. Works in a temporary
directory, which it removes. Prints one line per case and exits 1 if any fails.
Requires git and jq.

Example:
  tests/file-feedback-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

file_feedback="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/skills/config-feedback/scripts/file-feedback.sh"
work="$(realpath "$(mktemp -d)")"
trap 'rm -rf "${work}"' EXIT

export HOME="${work}/home/robin"
export GIT_CONFIG_GLOBAL="${work}/gitconfig" GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR
mkdir -p "${HOME}/plain-notes" "${work}/bin"
git config --global user.name "Robin Quill"
git config --global user.email "robin@quill.example"

project="${HOME}/code/harbour-ledger"
git init -q -b main "${project}"
git -C "${project}" remote add origin "git@github.com:acme-boats/harbour-ledger.git"
target_project="${HOME}/code/config-checkout"
git init -q -b main "${target_project}"
git -C "${target_project}" remote add origin "https://github.com/tommitchell28/claude-config.git"

# Logs its arguments, one call per line, and answers `issue view` from a JSON file named
# after the issue's number.
export GH_LOG="${work}/gh.log" GH_ISSUES="${work}/issues"
cat >"${work}/bin/gh" <<'FAKE_GH'
#!/usr/bin/env bash
set -euo pipefail
printf '%q ' "$@" | sed 's/ $//' >>"${GH_LOG}"
echo >>"${GH_LOG}"
[[ "${FAILING_GH_CALL:-}" != "$1 $2" ]] || exit 1
case "$1 $2" in
"issue view")
  number="${3##*/}"
  answer="$(<"${GH_ISSUES}/${number}.json")"
  # The real gh follows a URL into its own repository, whatever --repo says.
  if [[ "$3" != "https://github.com/tommitchell28/claude-config/"* ]]; then
    answer="$(jq --arg url "$3" '.url = $url' <<<"${answer}")"
  fi
  while [[ "$1" != "--jq" ]]; do shift; done
  jq -r "$2" <<<"${answer}"
  ;;
"issue create") echo "https://github.com/tommitchell28/claude-config/issues/99" ;;
"issue comment") echo "$3#issuecomment-1" ;;
*) exit 1 ;;
esac
FAKE_GH
chmod +x "${work}/bin/gh"
export PATH="${work}/bin:${PATH}"

issues_url="https://github.com/tommitchell28/claude-config/issues"
mkdir "${GH_ISSUES}"
write_issue() {
  local number="$1" url="$2" state="$3" label="$4"
  jq -n --arg url "${url}" --arg state "${state}" --arg label "${label}" \
    '{url: $url, state: $state, labels: [{name: "bug"}, {name: $label}]}' >"${GH_ISSUES}/${number}.json"
}
write_issue 7 "${issues_url}/7" OPEN config-feedback
write_issue 8 "${issues_url}/8" CLOSED config-feedback
write_issue 9 "${issues_url}/9" OPEN enhancement
write_issue 10 "https://github.com/tommitchell28/claude-config/pull/10" OPEN config-feedback

body="${work}/body.md"
printf '%s\n' "One lesson about delegating-work." "" "Second paragraph." >"${body}"
leaking_body="${work}/leaking.md"
echo "Learned in harbour-ledger." >"${leaking_body}"
echo "  " >"${work}/blank.md"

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

# Leaves the wrapper's stdout, stderr, exit status and gh calls behind.
run_wrapper() {
  local folder="$1"
  shift
  : >"${GH_LOG}"
  status=0
  output="$(cd "${folder}" && "${file_feedback}" "$@" 2>"${work}/stderr")" || status=$?
  errors="$(<"${work}/stderr")"
  gh_calls="$(<"${GH_LOG}")"
}

expect_refusal() {
  local label="$1" expected_status="$2" expected_text="$3"
  shift 3
  run_wrapper "$@"
  local actual="exit ${status}: ${errors}"
  [[ "${status}" -ne "${expected_status}" || "${errors}" != *"${expected_text}"* ]] || actual="refused"
  check "${label}" refused "${actual}"
  check "${label}: nothing written" none "$(grep -E '^issue (create|comment)' <<<"${gh_calls}" || echo none)"
}

quoted_body="$(printf '%q' "${body}")"
target_flags="--repo github.com/tommitchell28/claude-config"
create_call="issue create ${target_flags} --title Lessons\\ for\\ delegating-work --label config-feedback --body-file ${quoted_body}"
view_call_start="issue view ${issues_url}/7 ${target_flags} --json url\\,state\\,labels --jq "
comment_call="issue comment ${issues_url}/7 ${target_flags} --body-file ${quoted_body}"

run_wrapper "${project}" --title "Lessons for delegating-work" --body-file "${body}"
check "create: exit status" 0 "${status}"
check "create: prints the link" "${issues_url}/99" "${output}"
check "create: the one gh call" "${create_call}" "${gh_calls}"

GH_REPO="acme-boats/harbour-ledger" GH_HOST="git.quill.example" \
  run_wrapper "${project}" --title "Lessons for delegating-work" --body-file "${body}"
check "create: GH_REPO and GH_HOST change nothing" "${create_call}" "${gh_calls}"

for reference in 7 "${issues_url}/7"; do
  run_wrapper "${project}" --comment "${reference}" --body-file "${body}"
  check "comment on ${reference}: exit status" 0 "${status}"
  check "comment on ${reference}: prints the link" "${issues_url}/7#issuecomment-1" "${output}"
  check "comment on ${reference}: looks the issue up first" "${view_call_start}" \
    "$(head -n 1 <<<"${gh_calls}" | cut -c "1-${#view_call_start}")"
  check "comment on ${reference}: the write" "${comment_call}" "$(tail -n +2 <<<"${gh_calls}")"
done

run_wrapper "${project}" --dry-run --title "Lessons for delegating-work" --body-file "${body}"
check "dry run of an issue: exit status" 0 "${status}"
check "dry run of an issue: output" "Dry run: nothing was filed
Target: tommitchell28/claude-config
Label: config-feedback
Title: Lessons for delegating-work

$(<"${body}")" "${output}"
check "dry run of an issue: no gh call" "" "${gh_calls}"

run_wrapper "${project}" --dry-run --comment 7 --body-file "${body}"
check "dry run of a comment: output" "Dry run: nothing was filed
Target: tommitchell28/claude-config
Comment on: ${issues_url}/7

$(<"${body}")" "${output}"
check "dry run of a comment: only the look-up" "issue view" "$(cut -d ' ' -f 1,2 <<<"${gh_calls}")"

expect_refusal "leak in the body" 3 'body line 1: repository name "harbour-ledger"' \
  "${project}" --title "Lessons" --body-file "${leaking_body}"
expect_refusal "leak in the title" 3 'title line 1: owner "acme-boats"' \
  "${project}" --title "Lessons from acme-boats" --body-file "${body}"
expect_refusal "leak in a comment" 3 'body line 1: repository name' \
  "${project}" --comment 7 --body-file "${leaking_body}"
expect_refusal "leak in a dry run" 3 'body line 1: repository name' \
  "${project}" --dry-run --title "Lessons" --body-file "${leaking_body}"

for foreign_repo in acme-boats/harbour-ledger tommitchell28/claude-config-private; do
  expect_refusal "comment on an issue of ${foreign_repo}" 2 "not an issue of tommitchell28/claude-config" \
    "${project}" --comment "https://github.com/${foreign_repo}/issues/7" --body-file "${body}"
  check "comment on an issue of ${foreign_repo}: gh not called" "" "${gh_calls}"
done
expect_refusal "comment on a closed issue" 2 "is not open" "${project}" --comment 8 --body-file "${body}"
expect_refusal "comment on an issue without the label" 2 "does not carry the config-feedback label" \
  "${project}" --comment 9 --body-file "${body}"
expect_refusal "comment on a pull request" 2 "gh found" "${project}" --comment 10 --body-file "${body}"

expect_refusal "no git project" 2 "not inside a git repository" \
  "${HOME}/plain-notes" --title "Lessons" --body-file "${body}"
run_wrapper "${HOME}/plain-notes" --no-git-project --title "Lessons for delegating-work" --body-file "${body}"
check "no git project, with the flag: files" "${create_call}" "${gh_calls}"
run_wrapper "${target_project}" --title "Lessons for delegating-work" --body-file "${body}"
check "project is the target: files" "${create_call}" "${gh_calls}"

expect_refusal "neither title nor comment" 2 "give --title or --comment" "${project}" --body-file "${body}"
expect_refusal "both title and comment" 2 "not both" "${project}" --title x --comment 7 --body-file "${body}"
expect_refusal "no body file" 2 "give --body-file" "${project}" --title "Lessons"
expect_refusal "missing body file" 2 "body file not found" "${project}" --title x --body-file "${work}/none.md"
expect_refusal "blank body" 2 "the body is empty" "${project}" --title "Lessons" --body-file "${work}/blank.md"

FAILING_GH_CALL="issue create" run_wrapper "${project}" --title "Lessons" --body-file "${body}"
check "gh fails to create: exit status" 4 "${status}"
FAILING_GH_CALL="issue comment" run_wrapper "${project}" --comment 7 --body-file "${body}"
check "gh fails to comment: exit status" 4 "${status}"
check "gh fails to comment: does not say that nothing was filed" "" \
  "$(grep "Nothing was filed" <<<"${errors}" || true)"
FAILING_GH_CALL="issue view" run_wrapper "${project}" --comment 7 --body-file "${body}"
check "gh fails to look the issue up: exit status" 4 "${status}"
check "gh fails to look the issue up: says that nothing was filed" "Nothing was filed" \
  "$(grep -o "Nothing was filed" <<<"${errors}" || true)"
check "gh fails to look the issue up: no write" "issue view" "$(cut -d ' ' -f 1,2 <<<"${gh_calls}")"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
