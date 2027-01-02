#!/usr/bin/env bash
# Runs the notification hook on sample payloads, with a stand-in for notify-send.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: notify-input-needed-test.sh [-h|--help]

Checks the title and text that .claude/hooks/notify-input-needed.sh gives to
notify-send, the fallbacks for missing fields, and that a failing or missing
notify-send does not fail the hook. A stand-in notify-send comes first on PATH, so no
notification appears. Works in a temporary directory, which it removes. Prints one
line per case and exits 1 if any fails. Requires git and jq.

Example:
  tests/notify-input-needed-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

hook="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/hooks/notify-input-needed.sh"
work="$(realpath "$(mktemp -d)")"
trap 'rm -rf "${work}"' EXIT

# A git hook running this test, or a temporary directory inside a repository, would
# otherwise make every folder look like part of one.
unset GIT_DIR GIT_WORK_TREE
export GIT_CEILING_DIRECTORIES="${work}"

repository="${work}/harbour ledger"
plain="${work}/plain"
git init -q -b feature/tides "${repository}"
mkdir "${plain}"

# Records its arguments, one per line, and exits with the status it is told to.
export RECORD="${work}/notify-send-arguments"
mkdir "${work}/bin"
cat >"${work}/bin/notify-send" <<'FAKE_NOTIFY_SEND'
#!/usr/bin/env bash
printf '%s\n' "$@" >"${RECORD}"
exit "${NOTIFY_SEND_STATUS:-0}"
FAKE_NOTIFY_SEND
chmod +x "${work}/bin/notify-send"

mkdir "${work}/without-notify-send"
for tool in bash basename cat git jq rm; do
  ln -s "$(command -v "${tool}")" "${work}/without-notify-send/${tool}"
done
export PATH="${work}/bin:${PATH}"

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

# Leaves the hook's exit status in $status and the recorded arguments in $arguments.
run_hook() {
  local payload="$1"
  rm -f "${RECORD}"
  status=0
  "${hook}" <<<"${payload}" >"${work}/output" 2>&1 || status=$?
  arguments="not run"
  [[ ! -e "${RECORD}" ]] || arguments="$(<"${RECORD}")"
}

expect_notification() {
  local label="$1" payload="$2" title="$3" text="$4"
  run_hook "${payload}"
  check "${label}: exit status" 0 "${status}"
  check "${label}: notification" "--urgency=normal
--expire-time=5000
--app-name=Claude Code
${title}
${text}" "${arguments}"
}

payload() {
  local folder="$1" type="$2"
  jq -n --arg cwd "${folder}" --arg type "${type}" \
    '{cwd: $cwd, message: "May I run make?", notification_type: $type, session_id: "abc123def456"}'
}

full_payload="$(payload "${repository}" permission_prompt)"
text="May I run make? [session abc123]"
expect_notification "permission, in a repository" "${full_payload}" \
  "harbour ledger (feature/tides) — Permission needed" "${text}"
expect_notification "idle, in a plain folder" "$(payload "${plain}" idle_prompt)" "plain — Waiting for input" "${text}"
expect_notification "question, in a missing folder" "$(payload "${work}/gone" elicitation_dialog)" \
  "gone — Question for you" "${text}"
expect_notification "unknown type" "$(payload "${plain}" something_new)" "plain — Needs attention" "${text}"
expect_notification "no fields" '{}' "unknown — Needs attention" "Claude needs your input"

NOTIFY_SEND_STATUS=1 run_hook "${full_payload}"
check "notify-send fails: it ran" "${text}" "$(tail -n 1 <<<"${arguments}")"
check "notify-send fails: exit status" 0 "${status}"
PATH="${work}/without-notify-send" run_hook "${full_payload}"
check "notify-send missing: nothing recorded" "not run" "${arguments}"
check "notify-send missing: exit status" 0 "${status}"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
