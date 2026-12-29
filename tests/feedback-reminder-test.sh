#!/usr/bin/env bash
# Runs the config-feedback plugin's reminder hook on sequences of sample events.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: feedback-reminder-test.sh [-h|--help]

Checks when the config-feedback plugin's feedback-reminder.py gives its reminder
and when it stays silent, that hooks.json runs it on its three events, which
typed commands hooks.json lets through, and that the orchestrate plugin has each
skill the reminder names. Works in a temporary directory, which it removes.
Prints one line per case and exits 1 if any fails. Requires jq and python3.

Example:
  tests/feedback-reminder-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

plugin="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/skills/config-feedback"
hook="${plugin}/scripts/feedback-reminder.py"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
export XDG_CACHE_HOME="${work}/cache"
export CLAUDE_CODE_ENTRYPOINT=cli
records="${XDG_CACHE_HOME}/config-feedback"

running_shell='{"id":"b1","type":"shell","status":"running","description":"Serve","command":"sleep 45"}'
running_agent='{"id":"a1","type":"subagent","status":"running","description":"Scout","agent_type":"Explore"}'
running_workflow='{"id":"w1","type":"workflow","status":"running","description":"Review","name":"review"}'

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

called_event() {
  jq -n --arg session "$1" --arg skill "$2" \
    '{session_id: $session, cwd: "/work", hook_event_name: "PreToolUse", tool_name: "Skill",
      tool_input: {skill: $skill, args: "some words"}}'
}

typed_event() {
  jq -n --arg session "$1" --arg command "$2" \
    '{session_id: $session, cwd: "/work", hook_event_name: "UserPromptExpansion",
      expansion_type: "slash_command", command_name: $command, command_args: "14",
      command_source: "userSettings", prompt: "/\($command) 14"}'
}

stop_event() {
  local session="$1" tasks="${2:-}" is_continued="${3:-false}"
  jq -n --arg session "${session}" --argjson tasks "[${tasks}]" --argjson continued "${is_continued}" \
    '{session_id: $session, cwd: "/work", hook_event_name: "Stop", stop_hook_active: $continued,
      last_assistant_message: "Done.", background_tasks: $tasks, session_crons: []}'
}

# Prints "silent", the reminder's text, or what went wrong.
run_hook() {
  local payload="$1" output status=0
  output="$("${hook}" <<<"${payload}" 2>/dev/null)" || status=$?
  if [[ "${status}" -ne 0 ]]; then
    echo "exit ${status}"
  elif [[ -z "${output}" ]]; then
    echo "silent"
  else
    jq -er 'select(.hookSpecificOutput.hookEventName == "Stop") | .hookSpecificOutput.additionalContext' \
      <<<"${output}" 2>/dev/null || echo "unexpected output"
  fi
}

record() {
  check "recording prints nothing: $1" silent "$(run_hook "$2")"
}

expect_silent() {
  check "$1" silent "$(run_hook "$2")"
}

expect_reminder() {
  local label="$1" text
  text="$(run_hook "$2")"
  [[ "${text}" != *"config-feedback:file-issue"* ]] || text="reminder"
  check "${label}" reminder "${text}"
}

expect_phrase() {
  local expected="$1" phrase="$2" kind="$3" text="$4" actual="absent"
  [[ "${text}" != *"${phrase}"* ]] || actual="present"
  check "${kind} reminder, '${phrase}'" "${expected}" "${actual}"
}

record "reviewing-code called" "$(called_event reviewed reviewing-code)"
expect_reminder "first stop after reviewing-code" "$(stop_event reviewed)"
expect_silent "second stop" "$(stop_event reviewed)"
record "reviewing-code called again" "$(called_event reviewed reviewing-code)"
expect_silent "stop after a second use" "$(stop_event reviewed)"

record "delegating-work called" "$(called_event delegated delegating-work)"
expect_reminder "stop after delegating-work" "$(stop_event delegated)"
record "orchestrate-ticket typed" "$(typed_event orchestrated orchestrate-ticket)"
expect_reminder "stop after a typed orchestrate-ticket" "$(stop_event orchestrated)"

record "another skill called" "$(called_event other grill-me)"
record "another skill typed" "$(typed_event other simplify-response)"
expect_silent "only skills it does not remind about" "$(stop_event other)"
expect_silent "no skill used at all" "$(stop_event nothing)"

record "reviewing-code called" "$(called_event filed reviewing-code)"
record "file-issue called" "$(called_event filed config-feedback:file-issue)"
expect_silent "file-issue has run" "$(stop_event filed)"
record "reviewing-code typed" "$(typed_event filed-typed reviewing-code)"
record "file-issue typed" "$(typed_event filed-typed config-feedback:file-issue)"
expect_silent "file-issue was typed" "$(stop_event filed-typed)"

record "reviewing-code called in one of two sessions" "$(called_event one reviewing-code)"
expect_silent "the session that did not use it" "$(stop_event two)"
expect_reminder "the session that used it" "$(stop_event one)"

record "reviewing-code called" "$(called_event continued reviewing-code)"
expect_silent "stop_hook_active" "$(stop_event continued '' true)"
expect_reminder "the next ordinary stop" "$(stop_event continued)"

record "delegating-work called" "$(called_event waiting delegating-work)"
expect_silent "a subagent and a shell still running" "$(stop_event waiting "${running_shell},${running_agent}")"
expect_silent "a workflow still running" "$(stop_event waiting "${running_workflow}")"
expect_reminder "only the shell still running" "$(stop_event waiting "${running_shell}")"
expect_silent "the stop after that" "$(stop_event waiting)"

record "reviewing-code called" "$(called_event wording reviewing-code)"
record "orchestrate-ticket typed" "$(typed_event wording orchestrate-ticket)"
interactive="$(run_hook "$(stop_event wording)")"
expect_phrase present "used orchestrate-ticket and reviewing-code." interactive "${interactive}"
expect_phrase present "rule out GitHub writes, only name the lesson" interactive "${interactive}"
expect_phrase present "stop without comment" interactive "${interactive}"
expect_phrase absent "closing message" interactive "${interactive}"
record "orchestrate:plan-batch typed" "$(typed_event planned orchestrate:plan-batch)"
expect_silent "stop after a typed orchestrate:plan-batch" "$(stop_event planned)"
for skill in orchestrate:ticket orchestrate:batch; do
  record "${skill} typed" "$(typed_event "typed ${skill}" "${skill}")"
  expect_phrase present "This session used ${skill}." "typed ${skill}:" \
    "$(run_hook "$(stop_event "typed ${skill}")")"
  record "${skill} called" "$(called_event "called ${skill}" "${skill}")"
  expect_phrase present "This session used ${skill}." "called ${skill}:" \
    "$(run_hook "$(stop_event "called ${skill}")")"
done
expect_closing_message_again() {
  local kind="$1" text="$2"
  expect_phrase present "closing message again, in full" "${kind}" "${text}"
  expect_phrase absent "stop without comment" "${kind}" "${text}"
}
for entrypoint in sdk-cli some-new-value; do
  record "reviewing-code called" "$(called_event "${entrypoint}" reviewing-code)"
  expect_closing_message_again "entrypoint ${entrypoint}:" \
    "$(CLAUDE_CODE_ENTRYPOINT="${entrypoint}" run_hook "$(stop_event "${entrypoint}")")"
done
record "reviewing-code called" "$(called_event unset reviewing-code)"
expect_closing_message_again "entrypoint unset:" \
  "$(unset CLAUDE_CODE_ENTRYPOINT && run_hook "$(stop_event unset)")"

for payload in '' 'not json' '{}' '[]' '"text"' '5' 'null' \
  '{"hook_event_name":"Stop"}' \
  '{"hook_event_name":"Stop","session_id":5}' \
  '{"hook_event_name":"PreToolUse","session_id":"s","tool_input":{}}' \
  '{"hook_event_name":"PreToolUse","session_id":"s","tool_input":{"skill":["reviewing-code"]}}'; do
  expect_silent "malformed input: '${payload}'" "${payload}"
done

touch "${work}/file"
check "cache folder cannot be made: recording" silent \
  "$(XDG_CACHE_HOME="${work}/file" run_hook "$(called_event unwritable reviewing-code)")"
check "cache folder cannot be made: stop" silent \
  "$(XDG_CACHE_HOME="${work}/file" run_hook "$(stop_event unwritable)")"
record "reviewing-code called" "$(called_event locked reviewing-code)"
chmod a-w "${records}"
# Without a record of it, the reminder would come back at every stop.
expect_silent "reminder that cannot be recorded" "$(stop_event locked)"
chmod u+w "${records}"
expect_reminder "once it can be recorded" "$(stop_event locked)"

touch -d '31 days ago' "${records}/old"
touch -d '29 days ago' "${records}/recent"
record "reviewing-code called with old records present" "$(called_event pruning reviewing-code)"
check "record of 31 days ago removed" gone "$([[ -e "${records}/old" ]] && echo present || echo gone)"
check "record of 29 days ago kept" present "$([[ -e "${records}/recent" ]] && echo present || echo gone)"

hooks_json="${plugin}/hooks/hooks.json"
check "hooks.json: events" "PreToolUse Stop UserPromptExpansion" \
  "$(jq -r '.hooks | keys | join(" ")' "${hooks_json}")"
check "hooks.json: PreToolUse matcher" Skill "$(jq -r '.hooks.PreToolUse[].matcher' "${hooks_json}")"
for event in PreToolUse UserPromptExpansion Stop; do
  command="$(jq -r --arg event "${event}" --arg plugin "${plugin}" \
    '.hooks[$event][]?.hooks[].command | sub("\\$\\{CLAUDE_PLUGIN_ROOT\\}"; $plugin)' "${hooks_json}")"
  check "hooks.json: ${event} runs an executable file" yes \
    "$([[ -f "${command}" && -x "${command}" ]] && echo yes || echo "no: ${command}")"
done

matcher="$(jq -r '.hooks.UserPromptExpansion[0].matcher' "${hooks_json}")"
expect_match() {
  local expected="$1" command="$2" actual
  actual="$(jq -n --arg command "${command}" --arg matcher "${matcher}" '$command | test($matcher)')"
  check "hooks.json passes on a typed ${command}" "${expected}" "${actual}"
}
for command in orchestrate-ticket reviewing-code delegating-work config-feedback:file-issue \
  orchestrate:ticket orchestrate:batch; do
  expect_match true "${command}"
done
for command in simplify-response config-feedback:plan-batch other:reviewing-code orchestrate:plan-batch; do
  expect_match false "${command}"
done
for command in orchestrate:ticket orchestrate:plan-batch orchestrate:batch; do
  expect_match false "x${command}"
  expect_match false "${command}x"
done

orchestrate_plugin="$(dirname "${plugin}")/orchestrate"
check "orchestrate's manifest: name" orchestrate \
  "$(jq -r '.name' "${orchestrate_plugin}/.claude-plugin/plugin.json")"
known_orchestrate_skills="$(grep -o '"orchestrate:[^"]*"' "${hook}" | tr -d '"')"
for name in ${known_orchestrate_skills}; do
  skill_file="skills/${name#orchestrate:}/SKILL.md"
  check "${name} has a skill folder" yes \
    "$([[ -f "${orchestrate_plugin}/${skill_file}" ]] && echo yes || echo "no ${skill_file}")"
done

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
