#!/usr/bin/env bash
# Runs the claude-md-nudge hook on sample payloads against throwaway repositories.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: claude-md-nudge-test.sh [-h|--help]

Checks when .claude/hooks/claude-md-nudge.py gives its reminder and when it
stays silent. Works in a temporary directory, which it removes. Prints one line
per case and exits 1 if any fails. Requires git, jq and python3.

Example:
  tests/claude-md-nudge-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

hook="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/hooks/claude-md-nudge.py"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
export XDG_CACHE_HOME="${work}/cache"

for repository in first second without; do
  git init -q -b main "${work}/${repository}"
done
touch "${work}/first/CLAUDE.md" "${work}/second/CLAUDE.md"
mkdir "${work}/first/sub dir"

failures=0
cases=0

check() {
  local label="$1" expected="$2" actual="$3"
  if [[ "${actual}" == "${expected}" ]]; then
    echo "ok    ${label}"
  else
    echo "FAIL  ${label}: expected ${expected}, got ${actual}"
    failures=$((failures + 1))
  fi
}

# Without a session, each case gets its own, so earlier cases cannot silence it.
expect() {
  local expected="$1" label="$2" command="$3"
  local directory="${4:-${work}/first}" session="${5:-}"
  cases=$((cases + 1))
  local payload output actual="silent"
  payload="$(jq -n --arg command "${command}" --arg cwd "${directory}" \
    --arg session "${session:-case-${cases}}" \
    '{session_id: $session, cwd: $cwd, tool_input: {command: $command}}')"
  output="$("${hook}" <<<"${payload}" 2>&1)" || actual="exit $?"
  if [[ -n "${output}" ]]; then
    actual="unexpected output"
    if jq -e '.hookSpecificOutput.additionalContext' <<<"${output}" >/dev/null 2>&1; then
      actual="fires"
    fi
  fi
  check "${label}" "${expected}" "${actual}"
}

expect_silent_on_malformed() {
  local payload="$1" output actual="silent"
  output="$("${hook}" <<<"${payload}" 2>/dev/null)" || actual="exit $?"
  [[ -z "${output}" ]] || actual="output"
  check "malformed input: '${payload}'" silent "${actual}"
}

expect fires "first commit" 'git commit -m x' "${work}/first" shared
expect silent "second commit on the branch" 'git commit -m x' "${work}/first" shared
expect fires "another repository" 'git commit -m x' "${work}/second" shared
git -C "${work}/first" switch -qc feature
expect fires "another branch" 'git commit -m x' "${work}/first" shared
expect fires "another session" 'git commit -m x'

mkdir -p "${XDG_CACHE_HOME}/claude-md-nudge"
touch -d '31 days ago' "${XDG_CACHE_HOME}/claude-md-nudge/old"
expect fires "with an old marker present" 'git commit -m x'
check "old marker removed" gone \
  "$([[ -e "${XDG_CACHE_HOME}/claude-md-nudge/old" ]] && echo present || echo gone)"

expect fires "git -C" "git -C ${work}/first commit -m x" "${work}/without"
expect fires "git -C with a quoted path" "git -C '${work}/first/sub dir' commit" "${work}/without"
expect fires "cd, then commit" "cd ${work}/first && git commit -m x" "${work}/without"
expect fires "git options and variables" 'GIT_EDITOR=true git -c user.name=x commit --amend'
expect fires "line continuation" $'git \\\n commit -m x'
expect fires "inside if and a subshell" 'if true; then (git commit -m x); fi'
expect fires "message from a heredoc" $'git commit -m "$(cat <<\'EOF\'\nfix: it\'s\nEOF\n)"'
expect fires "after a heredoc" $'cat > f <<EOF\nit\'s\nEOF\ngit commit -m x'
expect fires "after a comment" $'# don\'t\nls # x\ngit commit'
expect fires "after a redirect" 'make check 2>&1 && git commit -m x'

expect silent "no CLAUDE.md" 'git commit -m x' "${work}/without"
expect silent "git -C to no CLAUDE.md" "git -C ${work}/without commit -m x"
expect silent "cd to no CLAUDE.md" "cd ${work}/without && git commit -m x"
expect silent "not a repository" 'git commit -m x' "${work}"
expect silent "quoted in echo" 'echo "git commit -m x"'
expect silent "unquoted in echo" 'echo git commit'
expect silent "in a search" "grep -rn 'git commit' ."
expect silent "in a comment" "ls # don't git commit"
expect silent "in a heredoc body" $'cat > f <<\'EOF\'\nit\'s\ngit commit\nEOF'
expect silent "git log" 'git log --grep commit'
expect silent "git commit-tree" 'git commit-tree abc'

for payload in '' 'not json' '{}' '[]' '{"tool_input":{"command":5}}'; do
  expect_silent_on_malformed "${payload}"
done
for session in null 7; do
  expect_silent_on_malformed "$(jq -nc --argjson session "${session}" --arg cwd "${work}/first" \
    '{session_id: $session, cwd: $cwd, tool_input: {command: "git commit"}}')"
done

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
