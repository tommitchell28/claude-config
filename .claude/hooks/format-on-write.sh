#!/usr/bin/env bash
# PostToolUse hook: formats a file of this repository after Claude edits or writes it.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: format-on-write.sh < event.json

PostToolUse hook for Edit and Write. Reads the hook event JSON on stdin and formats the
file it names: shell scripts with shfmt, Python files with ruff, and the file types that
prettier knows with prettier. If that changed the file, prints JSON that tells Claude so.

Uses the tools installed in the checkout that the file is in, or else in the main clone.
Exits 0 without a message, leaving the file alone, if the tool is installed in neither,
if it cannot parse the file, or if the file is not in this repository or one of its
worktrees.

Example:
  echo '{"tool_input":{"file_path":"/path/to/claude-config/setup.sh"}}' | format-on-write.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

file="$(jq -r '.tool_input.file_path // empty')"
if [[ ! -f "${file}" ]]; then
  exit 0
fi

print_git_folder() {
  git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null
}

file_folder="$(dirname "${file}")"
git_folder="$(print_git_folder "${file_folder}")" || exit 0
# Another repository has its own style, and the tools in its folders are not ours to run.
if [[ "${git_folder}" != "$(print_git_folder "$(dirname "${BASH_SOURCE[0]}")")" ]]; then
  exit 0
fi
checkout="$(git -C "${file_folder}" rev-parse --show-toplevel 2>/dev/null)" || exit 0
main_clone="$(dirname "${git_folder}")"

find_tool() {
  local path="$1" folder
  for folder in "${checkout}" "${main_clone}"; do
    if [[ -x "${folder}/${path}" ]]; then
      echo "${folder}/${path}"
      return
    fi
  done
  return 1
}

# Without shfmt, a shell script goes to prettier, which skips it as an unknown type.
if [[ "${file}" == *.py ]]; then
  formatter="ruff"
  tool="$(find_tool .venv/bin/ruff)" || exit 0
  format_command=("${tool}" format --no-cache)
elif tool="$(find_tool .venv/bin/shfmt)" && [[ -n "$("${tool}" -f -- "${file}")" ]]; then
  formatter="shfmt"
  format_command=("${tool}" -i 2 -ci -w)
else
  formatter="prettier"
  tool="$(find_tool node_modules/.bin/prettier)" || exit 0
  format_command=("${tool}" --write --no-config --ignore-unknown)
fi

before="$(cat "${file}")"
# Prettier skips what the .gitignore in the folder it runs in lists. The main clone's lists worktrees.
cd "${checkout}"
"${format_command[@]}" -- "${file}" >/dev/null 2>&1 || exit 0
after="$(cat "${file}")"

if [[ "${before}" != "${after}" ]]; then
  jq -n --arg file "${file}" --arg formatter "${formatter}" '{
    hookSpecificOutput: {
      hookEventName: "PostToolUse",
      additionalContext: ($formatter + " reformatted " + $file)
    }
  }'
fi
