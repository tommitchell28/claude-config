#!/usr/bin/env bash
# Runs the format-on-write hook on sample payloads in a throwaway clone and its worktree.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: format-on-write-test.sh [-h|--help]

Checks which files .claude/hooks/format-on-write.sh formats and reports, with which
installed copy of which tool, and which files it leaves alone without a message.
Stand-ins for the tools show which of them ran; the last cases run the real shfmt and
ruff, which uv installs in this checkout's .venv. Works in a temporary directory, which
it removes. Prints one line per case and exits 1 if any fails, or if the temporary
directory is itself inside a git repository. Requires git, jq and uv.

Example:
  tests/format-on-write-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

# Set when a git hook runs this test, and would make every folder look like a repository.
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if ! command -v uv >/dev/null; then
  {
    echo "Cannot test: uv is not installed. Install it with:"
    echo "  curl -LsSf https://astral.sh/uv/install.sh | sh"
  } >&2
  exit 1
fi
# Installed before HOME changes, since uv keeps its cache and its Pythons there.
uv sync --quiet --locked --project "${repo}"

work="$(realpath "$(mktemp -d)")"
trap 'rm -rf "${work}"' EXIT

if enclosing="$(git -C "${work}" rev-parse --show-toplevel 2>/dev/null)"; then
  echo "Cannot test: the temporary directory ${work} is inside the git repository ${enclosing}." >&2
  echo "Set TMPDIR to a directory outside any git repository." >&2
  exit 1
fi

export HOME="${work}/home" GIT_CONFIG_GLOBAL="${work}/gitconfig" GIT_CONFIG_NOSYSTEM=1
mkdir "${HOME}"

main_clone="${work}/main clone"
worktree="${main_clone}/.claude/worktrees/linked"
other_repository="${work}/other repository"
plain="${work}/plain folder"
mkdir -p "${main_clone}/.claude/hooks" "${main_clone}/sub dir" "${other_repository}" "${plain}"
cp "${repo}/.claude/hooks/format-on-write.sh" "${main_clone}/.claude/hooks/"
cp "${repo}/.editorconfig" "${repo}/pyproject.toml" "${main_clone}/"
printf '%s\n' node_modules/ .venv/ .claude/worktrees/ >"${main_clone}/.gitignore"
git init -q -b main "${other_repository}"
git init -q -b main "${main_clone}"
git -C "${main_clone}" add .
git -C "${main_clone}" -c user.name=test -c user.email=test@example.com commit -q -m "chore: start"
git -C "${main_clone}" worktree add -q -b linked "${worktree}"

# Record their path, folder and arguments, and change the file, which is the last argument.
export RECORD="${work}/record"
put_stand_ins() {
  local folder="$1" tool
  mkdir -p "${folder}/node_modules/.bin" "${folder}/.venv/bin"
  for tool in node_modules/.bin/prettier .venv/bin/ruff .venv/bin/shfmt; do
    cat >"${folder}/${tool}" <<'STAND_IN'
#!/usr/bin/env bash
if [[ "$(basename "$0")" == "shfmt" && "$1" == "-f" ]]; then
  [[ "${!#}" != *.sh && "$(head -n 1 "${!#}")" != '#!'*sh ]] || echo "${!#}"
  exit
fi
echo "$0 in ${PWD}: $*" >>"${RECORD}"
echo "formatted" >"${!#}"
STAND_IN
    chmod +x "${folder}/${tool}"
  done
}

# The hook must use none of these: npx may download another version of prettier, and a tool
# on PATH may be another version too.
mkdir "${work}/bin"
for tool in npx prettier ruff shfmt; do
  cat >"${work}/bin/${tool}" <<'FAKE_TOOL'
#!/usr/bin/env bash
echo "$0 $*" >>"${RECORD}"
FAKE_TOOL
  chmod +x "${work}/bin/${tool}"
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

# Prints what the hook reported to Claude, "silent", or what went wrong.
run_hook() {
  local file="$1" output status=0
  rm -f "${RECORD}"
  output="$(jq -n --arg file "${file}" '{tool_input: {file_path: $file}}' |
    "${main_clone}/.claude/hooks/format-on-write.sh" 2>&1)" || status=$?
  if [[ "${status}" -ne 0 ]]; then
    echo "exit ${status}: ${output}"
  elif [[ -z "${output}" ]]; then
    echo "silent"
  else
    jq -r '.hookSpecificOutput.additionalContext' <<<"${output}" 2>/dev/null || echo "not JSON: ${output}"
  fi
}

print_record() {
  if [[ -e "${RECORD}" ]]; then
    cat "${RECORD}"
  else
    echo "nothing ran"
  fi
}

# The tool is its path in a checkout, and the command is the tool's arguments before the file.
expect_formatted() {
  local label="$1" file="$2" checkout="$3" tool="$4" arguments="$5" content="${6:-original}"
  echo "${content}" >"${file}"
  check "${label}: reported" "$(basename "${tool}") reformatted ${file}" "$(run_hook "${file}")"
  check "${label}: only the main clone's tool ran" \
    "${main_clone}/${tool} in ${checkout}: ${arguments} -- ${file}" "$(print_record)"
  check "${label}: file" formatted "$(<"${file}")"
}

expect_left_alone() {
  local label="$1" file="$2"
  echo "original" >"${file}"
  check "${label}: no output" silent "$(run_hook "${file}")"
  check "${label}: what ran" "nothing ran" "$(print_record)"
  check "${label}: file" original "$(<"${file}")"
}

prettier=node_modules/.bin/prettier
prettier_arguments="--write --no-config --ignore-unknown"
shfmt=.venv/bin/shfmt
shfmt_arguments="-w"
ruff=.venv/bin/ruff
ruff_arguments="format"

check_files_in() {
  local label="$1" checkout="$2"
  expect_formatted "${label}: Markdown" "${checkout}/notes.md" \
    "${checkout}" "${prettier}" "${prettier_arguments}"
  expect_formatted "${label}: shell script in a subfolder" "${checkout}/sub dir/script.sh" \
    "${checkout}" "${shfmt}" "${shfmt_arguments}"
  expect_formatted "${label}: shell script without an extension" "${checkout}/script" \
    "${checkout}" "${shfmt}" "${shfmt_arguments}" '#!/usr/bin/env bash'
  expect_formatted "${label}: Python file" "${checkout}/script.py" \
    "${checkout}" "${ruff}" "${ruff_arguments}"
}

mkdir "${worktree}/sub dir"
cd "${main_clone}"

for file in notes.md script.sh script.py; do
  expect_left_alone "tools not installed: ${file}" "${main_clone}/${file}"
  expect_left_alone "tools not installed, in a worktree: ${file}" "${worktree}/${file}"
done

# The branch in a worktree may be someone else's, with any program at the tools' paths.
put_stand_ins "${worktree}"
for file in notes.md script.sh script.py; do
  expect_left_alone "tools only in the worktree: ${file}" "${worktree}/${file}"
done
put_stand_ins "${main_clone}"
check_files_in "worktree with tools of its own" "${worktree}"
rm -r "${worktree}/node_modules" "${worktree}/.venv"
check_files_in "worktree without tools" "${worktree}"
check_files_in "main clone" "${main_clone}"

# The hook must look at the file's folder, not at the one it runs in.
cd "${plain}"
expect_formatted "run from a plain folder" "${main_clone}/notes.md" \
  "${main_clone}" "${prettier}" "${prettier_arguments}"
cd "${main_clone}"

put_stand_ins "${other_repository}"
put_stand_ins "${plain}"
for file in notes.md script.sh script.py; do
  expect_left_alone "another repository: ${file}" "${other_repository}/${file}"
  expect_left_alone "plain folder: ${file}" "${plain}/${file}"
done

check "missing file: no output" silent "$(run_hook "${main_clone}/missing.md")"
check "missing file: what ran" "nothing ran" "$(print_record)"

for tool in shfmt ruff; do
  ln -sf "${repo}/.venv/bin/${tool}" "${main_clone}/.venv/bin/${tool}"
done

expect_result() {
  local label="$1" file="$2" original="$3" report="$4" expected="$5"
  printf '%s\n' "${original}" >"${file}"
  check "${label}: output" "${report}" "$(run_hook "${file}")"
  check "${label}: file" "${expected}" "$(<"${file}")"
}

script="${main_clone}/real.sh"
tidy_shell=$'case "$1" in\n  a) echo "first" ;;\nesac'
expect_result "real shfmt" "${script}" $'case "$1" in\na) echo "first";;\nesac' \
  "shfmt reformatted ${script}" "${tidy_shell}"
expect_result "real shfmt, tidy script" "${script}" "${tidy_shell}" silent "${tidy_shell}"
expect_result "real shfmt, script that does not parse" "${script}" "if true; then" silent "if true; then"

printf 'echo hi' >"${script}"
check "real shfmt, only the final newline missing: output" "shfmt reformatted ${script}" \
  "$(run_hook "${script}")"

script="${main_clone}/real-script"
expect_result "real shfmt, script without an extension" "${script}" \
  $'#!/usr/bin/env bash\nif true;then echo hi;fi' "shfmt reformatted ${script}" \
  $'#!/usr/bin/env bash\nif true; then echo hi; fi'

# Here shfmt is the real one and prettier the stand-in.
expect_formatted "real shfmt leaves Markdown to prettier" "${main_clone}/notes.md" \
  "${main_clone}" "${prettier}" "${prettier_arguments}"

script="${main_clone}/real.py"
# 119 characters once formatted: on one line only with the length that pyproject.toml sets.
ones="$(printf '1, %.0s' {1..35})"
expect_result "real ruff" "${script}" "numbers=[${ones}11]" \
  "ruff reformatted ${script}" "numbers = [${ones}11]"
expect_result "real ruff, file that does not parse" "${script}" "def (" silent "def ("

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
