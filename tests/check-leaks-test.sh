#!/usr/bin/env bash
# Runs the config-feedback leak check on sample text against throwaway repositories.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: check-leaks-test.sh [-h|--help]

Checks which text .claude/skills/config-feedback/scripts/check-leaks.sh refuses and
which it lets through. Works in a temporary directory, which it removes. Prints one
line per case and exits 1 if any fails. Requires git.

Example:
  tests/check-leaks-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

check_leaks="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/skills/config-feedback/scripts/check-leaks.sh"
work="$(realpath "$(mktemp -d)")"
trap 'rm -rf "${work}"' EXIT

export HOME="${work}/home/robin"
export GIT_CONFIG_GLOBAL="${work}/gitconfig" GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR
mkdir -p "${HOME}/plain-notes"
git config --global user.name "Robin Quill"
git config --global user.email "robin@quill.example"
git config --global init.defaultBranch main

make_project() {
  local folder="$1" remote_url="$2"
  git init -q "${folder}"
  git -C "${folder}" commit -q --allow-empty -m "chore: start"
  [[ -z "${remote_url}" ]] || git -C "${folder}" remote add origin "${remote_url}"
}

project="${HOME}/code/harbour-ledger"
make_project "${project}" "git@github.com:acme-boats/harbour-ledger.git"
git -C "${project}" branch develop
git -C "${project}" branch feat/tide-tables
git -C "${project}" branch fix/docs
git -C "${project}" branch robin/gh-pages
git -C "${project}" update-ref refs/remotes/origin/berth-prices HEAD
linked_worktree="${work}/trees/side"
git -C "${project}" worktree add -q -b side-work "${linked_worktree}"

https_project="${HOME}/code/checkout-a"
make_project "${https_project}" "https://token@github.com/acme-boats/harbour-ledger"
unpublished_project="${HOME}/code/lantern-shop"
make_project "${unpublished_project}" ""
target_project="${HOME}/code/config-checkout"
make_project "${target_project}" "git@github.com:tommitchell28/claude-config.git"
mixed_project="${HOME}/code/mixed"
make_project "${mixed_project}" "git@github.com:acme-boats/harbour-ledger.git"
git -C "${mixed_project}" remote add upstream "https://github.com/tommitchell28/claude-config.git"
push_elsewhere_project="${HOME}/code/push-elsewhere"
make_project "${push_elsewhere_project}" "https://github.com/tommitchell28/claude-config.git"
git -C "${push_elsewhere_project}" remote set-url --push origin "git@github.com:acme-boats/harbour-ledger.git"
same_owner_project="${HOME}/code/tide-clock"
make_project "${same_owner_project}" "https://github.com/tommitchell28/tide-clock.git"
camel_case_project="${HOME}/code/checkout-b"
make_project "${camel_case_project}" "git@github.com:acme-boats/HarbourLedger.git"
git -C "${camel_case_project}" remote add fork "git@github.com:XMLDock/HarbourLedger.git"
dot_named_project="${HOME}/code/profile"
make_project "${dot_named_project}" "git@github.com:acme-boats/.github.git"
azure_project="${HOME}/code/azure"
make_project "${azure_project}" "https://dev.azure.com/acme-boats/fleet/_git/harbour-ledger"
azure_ssh_project="${HOME}/code/azure-ssh"
make_project "${azure_ssh_project}" "git@ssh.dev.azure.com:v3/acme-boats/fleet/harbour-ledger"
mkdir "${HOME}/.claude"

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

# Runs the check on a body in a folder; leaves its output and exit status behind.
run_check() {
  local folder="$1" body="$2"
  shift 2
  printf '%s\n' "${body}" >"${work}/body.md"
  status=0
  output="$(cd "${folder}" && "${check_leaks}" "$@" "${work}/body.md" 2>&1)" || status=$?
}

# A refusal counts only when the hit names the kind the case is about.
expect_hit() {
  local label="$1" expected_hit="$2" folder="$3" body="$4"
  run_check "${folder}" "${body}" "${@:5}"
  local actual="exit ${status}: ${output}"
  if [[ "${status}" -eq 3 && $'\n'"${output}" == *$'\n'"${expected_hit}"* ]]; then
    actual="${expected_hit}"
  fi
  check "refused: ${label}" "${expected_hit}" "${actual}"
}

expect_pass() {
  local label="$1" folder="$2" body="$3"
  run_check "${folder}" "${body}" "${@:4}"
  local actual="passes"
  [[ "${status}" -eq 0 && "${output}" == "Leak check passed"* ]] || actual="exit ${status}: ${output}"
  check "passes: ${label}" passes "${actual}"
}

expect_exit() {
  local label="$1" expected_status="$2" expected_text="$3" folder="$4" body="$5"
  run_check "${folder}" "${body}" "${@:6}"
  local actual="exit ${status}: ${output}"
  if [[ "${status}" -eq "${expected_status}" && "${output}" == *"${expected_text}"* ]]; then
    actual="as expected"
  fi
  check "${label}" "as expected" "${actual}"
}

expect_hit "repository name" 'body line 1: repository name "harbour-ledger"' "${project}" "the harbour-ledger run"
expect_hit "repository name in capitals" 'body line 1: repository name' "${project}" "HARBOUR-LEDGER"
expect_hit "repository name with spaces" 'body line 1: repository name' "${project}" "the Harbour Ledger app"
expect_hit "repository name with an underscore" 'body line 1: repository name' "${project}" "harbour_ledger.py"
expect_hit "repository name with an escaped underscore" 'body line 1: repository name' "${project}" 'harbour\_ledger'
expect_hit "repository name run together" 'body line 1: repository name' "${project}" "class HarbourLedger:"
expect_hit "camel-case name as it is" 'body line 1: repository name "HarbourLedger"' "${camel_case_project}" "HarbourLedger"
expect_hit "camel-case name with a hyphen" 'body line 1: repository name "HarbourLedger"' "${camel_case_project}" "harbour-ledger"
expect_hit "camel-case name with a space" 'body line 1: repository name "HarbourLedger"' "${camel_case_project}" "the Harbour Ledger app"
expect_hit "camel-case name that starts with an acronym" 'body line 1: owner "XMLDock"' "${camel_case_project}" "xml_dock"
expect_hit "folder name of a project with no remote" 'body line 1: repository name "lantern-shop"' "${unpublished_project}" "in lantern-shop"
expect_hit "owner" 'body line 1: owner "acme-boats"' "${project}" "a repo of acme-boats"
expect_hit "ssh URL, from an ssh remote" 'body line 1: remote URL' "${project}" "git@github.com:acme-boats/harbour-ledger.git"
expect_hit "https URL, from an ssh remote" 'body line 1: remote URL' "${project}" "https://github.com/acme-boats/harbour-ledger/pull/4"
expect_hit "ssh URL, from an https remote" 'body line 1: remote URL' "${https_project}" "git@github.com:acme-boats/harbour-ledger.git"
expect_hit "ssh URL with a port, from an https remote" 'body line 1: remote URL' "${https_project}" "ssh://git@github.com:22/acme-boats/harbour-ledger"
expect_hit "https URL, from an https remote" 'body line 1: remote URL' "${https_project}" "https://github.com/acme-boats/harbour-ledger"
expect_hit "name over a line break" 'body, over a line break: repository name "harbour-ledger"' "${project}" $'a run in the Harbour\nLedger app'
expect_hit "name broken after its hyphen" 'body, over a line break: repository name' "${project}" $'in harbour-\nledger'
expect_hit "user name over a line break in a quote" 'body, over a line break: git user name "Robin Quill"' "${project}" $'> asked Robin\n> Quill to look'
expect_hit "name over a line break in a list item" 'body, over a line break: repository name' "${project}" $'- a run in Harbour  \n  Ledger'
expect_hit "whole name just before a broken one" 'body, over a line break: repository name' "${project}" $'harbour-ledger\nHarbour\nLedger'
expect_hit "name after an escaped newline" 'body line 1: repository name' "${project}" '{"log": "failed\nharbour-ledger stopped"}'
expect_hit "owner after an escaped tab" 'body line 1: owner' "${project}" '"\tacme-boats"'
expect_hit "name after a percent escape" 'body line 1: repository name' "${project}" "acme%2Fharbour-ledger"
expect_hit "user name after a terminal colour code" 'body line 1: git user name' "${project}" $'\e[1;32mRobin Quill\e[0m'
expect_hit "email after an escaped newline" 'body line 1: git user email' "${project}" 'by\nrobin@quill.example'
expect_hit "branch after a terminal erase code" 'body line 1: branch name "berth-prices"' "${project}" $'\e[Kberth-prices'
expect_hit "local branch" 'body line 1: branch name "feat/tide-tables"' "${project}" "pushed feat/tide-tables"
expect_hit "branch with its slash as a hyphen" 'body line 1: branch name "feat/tide-tables"' "${project}" "in trees/feat-tide-tables"
expect_hit "branch with its hyphen as an underscore" 'body line 1: branch name "feat/tide-tables"' "${project}" "feat_tide_tables.log"
expect_hit "branch with an escaped underscore" 'body line 1: branch name "feat/tide-tables"' "${project}" 'feat/tide\_tables'
expect_hit "last part of a branch" 'body line 1: branch name "tide-tables"' "${project}" "the tide-tables work"
expect_hit "last part of a branch with an underscore" 'body line 1: branch name "tide-tables"' "${project}" "tide_tables.py"
expect_hit "branch whose last part is a plain word" 'body line 1: branch name "fix/docs"' "${project}" "pushed fix/docs"
expect_hit "remote branch" 'body line 1: branch name "berth-prices"' "${project}" "on berth-prices"
expect_hit "checkout path" 'body line 1: checkout path' "${project}" "cd ${project}/src"
expect_hit "checkout path as a Claude Code folder name" 'body line 1: checkout path' "${project}" "/tmp/claude/${project//\//-}/tasks"
expect_hit "home path" "body line 1: home path \"${HOME}\"" "${project}" "see ${HOME}/other"
expect_hit "user name" 'body line 1: git user name "Robin Quill"' "${project}" "asked Robin Quill's view"
expect_hit "email" 'body line 1: git user email "robin@quill.example"' "${project}" "from <robin@quill.example>"
expect_hit "a hit on a later line" 'body line 3: owner' "${project}" $'one\ntwo\nacme-boats'
expect_hit "a hit in the title" 'title line 1: repository name' "${project}" "clean" --title "Lessons from harbour-ledger"
expect_hit "a worktree: its own path" "body line 1: checkout path \"${linked_worktree}\"" "${linked_worktree}" "in ${linked_worktree}"
expect_hit "a worktree: the main checkout's path" "body line 1: checkout path \"${project}\"" "${linked_worktree}" "in ${project}"
expect_hit "a worktree: its branch" 'body line 1: branch name "side-work"' "${linked_worktree}" "on side-work"
expect_hit "the run's owner alone, when it is the target's too" 'body line 1: owner "tommitchell28"' "${same_owner_project}" "by tommitchell28"
expect_hit "a longer name that starts with the target's" 'body line 1: owner' "${same_owner_project}" "tommitchell28/claude-config-private"
expect_hit "a project with the target as one of two remotes" 'body line 1: repository name' "${mixed_project}" "harbour-ledger"
expect_hit "a project that only fetches from the target" 'body line 1: repository name "harbour-ledger"' "${push_elsewhere_project}" "harbour-ledger"
GIT_DIR="${target_project}/.git" GIT_WORK_TREE="${target_project}" \
  expect_hit "the folder's project, when the caller set GIT_DIR to another" 'body line 1: owner "acme-boats"' "${project}" "acme-boats"

git -C "${unpublished_project}" config user.email "robin@work.example"
expect_hit "global email behind a project's own" 'body line 1: git user email "robin@quill.example"' "${unpublished_project}" "robin@quill.example"
expect_hit "a project's own email" 'body line 1: git user email "robin@work.example"' "${unpublished_project}" "robin@work.example"

lesson_text="Two lessons from one unattended \`/orchestrate-ticket\` run, in a private repository.

> make a scratch copy of \`<package>/\` under your folder, and stop the server by process id.

- The builder ran \`git push -u origin worktree-<name>\` from \`main\`, then from \`develop\`.
- See #4, and \`~/.claude/skills/\`. The ledger of the harbour is not a name."
expect_pass "a lesson with its project detail removed" "${project}" "${lesson_text}"
expect_pass "the target's name" "${same_owner_project}" "tommitchell28/claude-config, https://github.com/tommitchell28/claude-config/issues/4 and git@github.com:tommitchell28/claude-config.git."
expect_pass "the target's name, twice in a row" "${same_owner_project}" "tommitchell28/claude-config tommitchell28/claude-config"
expect_pass "the target's name after an escaped newline" "${same_owner_project}" 'see\ntommitchell28/claude-config'
expect_pass "generic branch names" "${project}" "merge develop into main"
expect_pass "a name's words in two paragraphs" "${project}" $'at the harbour\n\nLedger entries'
expect_pass "a name's words in two list items" "${project}" $'- harbour\n- ledger'
expect_pass "a name's words in two quoted paragraphs" "${project}" $'> the harbour\n>\n> ledger entries'
expect_pass "a branch's words in prose" "${project}" "read the tide tables, a feat"
expect_pass "a branch's last part that is a plain word" "${project}" "the docs need a fix"
expect_pass "a branch's last part that is a generic name" "${project}" "deployed from gh-pages"
expect_pass "part of a longer word" "${project}" "harbour-ledgers, robin, sidework"

expect_hit "a name that starts with a dot" 'body line 1: repository name ".github"' "${dot_named_project}" "acme/.github"
expect_pass "the bare word of a name that starts with a dot" "${dot_named_project}" "the GitHub CLI, https://github.com/tommitchell28/claude-config/issues/4"
expect_hit "owner in an Azure URL" 'body line 1: owner "fleet"' "${azure_project}" "the fleet project"
expect_pass "the fixed part of an Azure URL" "${azure_project}" "a legit git command, and store_git"
expect_hit "owner in an Azure ssh URL" 'body line 1: owner "acme-boats"' "${azure_ssh_project}" "acme-boats"
expect_pass "the fixed part of an Azure ssh URL" "${azure_ssh_project}" "the v3 API"
expect_pass "config paths, from a folder called .claude" "${HOME}/.claude" "the global CLAUDE.md, ~/.claude/skills/delegating-work/SKILL.md and claude-config" --no-git-project
expect_hit "a path, from a folder called .claude" 'body line 1: folder path' "${HOME}/.claude" "${HOME}/.claude/skills" --no-git-project

expect_exit "passes: project detail when the project is the target" 0 "passed for credentials only" "${target_project}" "${HOME}"

# Made up, and put together here so that no secret scanner takes this file for a leak.
random_text="Ab1Cd2Ef3Gh4Ij5Kl6Mn"
upper_text="AB1CD2EF3GH4IJ5K"
expect_credential() {
  local kind="$1" body="$2" folder
  for folder in "${project}" "${target_project}"; do
    expect_hit "${kind}, in $(basename "${folder}")" "body line 1: ${kind}" "${folder}" "${body}"
    check "${kind}: value not printed" hidden \
      "$([[ "${output}" == *"${random_text}"* || "${output}" == *"${upper_text}"* ]] && echo printed || echo hidden)"
  done
}
expect_credential "GitHub token" "ghp""_${random_text}${upper_text}"
expect_credential "GitHub token" "TOKEN=github""_pat_${random_text}"
expect_credential "AWS access key" "id AK""IA${upper_text}"
expect_credential "Slack token" "xox""b-123456789012-${random_text}"
expect_credential "API key" "key s""k-proj-${random_text}"
expect_credential "API key" "\\ns""k_live_${random_text}"
expect_credential "access token" "gl""pat-${random_text}"
expect_credential "access token" "ey""J${random_text}.ey""J${random_text}.x"
expect_credential "private key" "-----BEGIN RSA ""PRIVATE KEY----- ${random_text}"
expect_credential "authorisation header" "sent Bearer ${random_text}"
expect_credential "authorisation header" "Authorization: Basic cm9iaW46cXVpbGw="
expect_credential "URL with a password" "postgres://admin:""${random_text}@db.example/fleet"
expect_credential "URL with a password" "redis://:""opensesame@cache.example"
expect_credential "URL with a token" "https://${random_text}@git.example/fleet"
expect_credential "secret given to a name" "AWS_SECRET_ACCESS_KEY=${random_text}/${random_text}"
expect_credential "secret given to a name" "\"password\": \"${random_text}\""
expect_hit "a credential in the title" 'title line 1: GitHub token' "${target_project}" "clean" --title "ghp""_${random_text}"
expect_hit "a credential beside project detail: the detail" 'body line 1: owner' "${project}" "acme-boats ghp""_${random_text}"

credential_prose="The brief said \"send a bearer token\", and the log had \"Authorization: Bearer <token>\".
It named sk-style keys, a sk-something-that-reads-as-words, and Authorization: Bearer undefined.
The skill says \`postgres://user:<password>@host\`, \`://user:pass@\`, \`https://x:\$TOKEN@github.com\` and http://localhost:3000/a@b.
Token: 118k in all. password: your-password-goes-here. Basic authentication, a private key, ghp_ and AKIA.
See git@github.com:tommitchell28/claude-config.git and actions/checkout@v4."
expect_pass "words about credentials" "${project}" "${credential_prose}"
expect_pass "words about credentials, in the target" "${target_project}" "${credential_prose}"

expect_exit "refused: no git project" 2 "not inside a git repository" "${HOME}/plain-notes" "clean"
expect_exit "refused: --no-git-project inside a project" 2 "inside a git repository" "${project}" "clean" --no-git-project
expect_exit "refused: a body that is not UTF-8" 2 "not valid UTF-8" "${project}" $'\xffacme-boats'

expect_pass "a clean body with no git project" "${HOME}/plain-notes" "clean" --no-git-project
expect_hit "no git project: folder name" 'body line 1: folder name "plain-notes"' "${HOME}/plain-notes" "in Plain Notes" --no-git-project
expect_hit "no git project: folder path" 'body line 1: folder path' "${HOME}/plain-notes" "${HOME}/plain-notes" --no-git-project
expect_hit "no git project: home path" 'body line 1: home path' "${HOME}/plain-notes" "${HOME}" --no-git-project
expect_hit "no git project: user name" 'body line 1: git user name' "${HOME}/plain-notes" "robin quill" --no-git-project
expect_hit "no git project: email" 'body line 1: git user email' "${HOME}/plain-notes" "robin@quill.example" --no-git-project

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
