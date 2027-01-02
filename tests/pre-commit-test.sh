#!/usr/bin/env bash
# Runs the pre-commit hook on real commits in a throwaway clone and its linked worktrees.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: pre-commit-test.sh [-h|--help]

Checks which commits .githooks/pre-commit refuses and which it lets through, and that
`make hooks` switches it on, in a main clone, a worktree under its .claude/worktrees/
and a worktree outside it. Works in a temporary directory, which it removes. Prints
one line per case and exits 1 if any fails. Requires git, make, node, the pinned
prettier, which it looks for in this checkout's node_modules, then in the main clone's,
and uv, with which it installs the pinned Python tools in this checkout's .venv.

Example:
  npm ci --ignore-scripts && tests/pre-commit-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

# Set when a git hook runs this test, and would point its git commands at the real repository.
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
# Prettier colours its output when CI is set, and the cases below read that output.
export NO_COLOR=1
unset FORCE_COLOR

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

find_prettier() {
  local main_clone folder
  main_clone="$(dirname "$(git -C "${repo}" rev-parse --path-format=absolute --git-common-dir)")"
  for folder in "${repo}" "${main_clone}"; do
    if [[ -x "${folder}/node_modules/.bin/prettier" ]]; then
      echo "${folder}/node_modules/.bin/prettier"
      return
    fi
  done
  {
    echo "Cannot test: prettier is not installed. Install it with:"
    printf '  (cd %q && npm ci --ignore-scripts)\n' "${repo}"
  } >&2
  return 1
}

real_prettier="$(find_prettier)"
if ! command -v uv >/dev/null; then
  {
    echo "Cannot test: uv is not installed. Install it with:"
    echo "  curl -LsSf https://astral.sh/uv/install.sh | sh"
  } >&2
  exit 1
fi
# Installed before HOME changes, since uv keeps its cache and its Pythons there.
uv sync --quiet --locked --project "${repo}"
real_python_tools="${repo}/.venv/bin"
work="$(realpath "$(mktemp -d)")"
trap 'rm -rf "${work}"' EXIT

export HOME="${work}/home"
export GIT_CONFIG_GLOBAL="${work}/gitconfig" GIT_CONFIG_NOSYSTEM=1
mkdir "${HOME}"
git config --global user.name test
git config --global user.email test@example.com
git config --global init.defaultBranch main

formatted=$'{\n  "port": 1\n}'
unformatted='{"port":1,   "host":"a"}'
# Right only with the settings in .editorconfig: 2-space indents, and indented case branches.
tidy_shell=$'#!/usr/bin/env bash
case "$1" in
  a) echo "first" ;;
  *) echo "other" ;;
esac'
unformatted_shell=$'#!/usr/bin/env bash\nif true;then echo hi;fi'
faulty_shell=$'#!/usr/bin/env bash\necho $1'
tidy_python='numbers = [1, 2]'
unformatted_python='numbers = [1,2]'
faulty_python='import os'
ones="$(printf '1, %.0s' {1..35})"
# 120 characters and 121, where pyproject.toml allows 120.
longest_python_line="numbers = [${ones}111]"
too_long_python_line="numbers = [${ones}1111]"

main_clone="${work}/main clone"
inside_worktree="${main_clone}/.claude/worktrees/inside"
outside_worktree="${work}/outside worktree"
installed_prettier="${main_clone}/node_modules/.bin/prettier"
installed_python_tools="${main_clone}/.venv/bin"

git init -q "${main_clone}"
mkdir -p "${main_clone}/.githooks" "${main_clone}/sub" "$(dirname "${installed_prettier}")" \
  "${installed_python_tools}"
cp "${repo}/.githooks/pre-commit" "${main_clone}/.githooks/"
cp "${repo}/Makefile" "${repo}/.editorconfig" "${repo}/pyproject.toml" "${main_clone}/"
ln -s "${real_prettier}" "${installed_prettier}"
for tool in shfmt shellcheck ruff; do
  ln -s "${real_python_tools}/${tool}" "${installed_python_tools}/${tool}"
done
printf '%s\n' '#!/usr/bin/env bash' 'greeting="hello"' 'export greeting' >"${main_clone}/sub/library.sh"
printf '%s\n' node_modules/ .venv/ .claude/worktrees/ >"${main_clone}/.gitignore"
printf '%s\n' "${formatted}" >"${main_clone}/first.json"
printf '%s\n' "${formatted}" >"${main_clone}/sub/second.json"
ln -s first.json "${main_clone}/link.json"
# Faults from before the hook was there.
printf '%s\n' "${unformatted}" >"${main_clone}/old.json"
printf '%s\n' "${unformatted_shell}"$'\necho $1' >"${main_clone}/old.sh"
printf '%s\n' "${faulty_python}"$'\n\n'"${unformatted_python}" >"${main_clone}/old.py"
# Long enough for git to see a rename once a line is edited.
{
  echo "{"
  printf '  "key-%s": 1,\n' {1..8}
  printf '  "key-9": 1\n}\n'
} >"${main_clone}/long.json"
git -C "${main_clone}" add .
git -C "${main_clone}" commit -q -m "chore: start"
start_commit="$(git -C "${main_clone}" rev-parse HEAD)"
git -C "${main_clone}" config core.hooksPath .githooks
git -C "${main_clone}" worktree add -q -b inside "${inside_worktree}"
git -C "${main_clone}" worktree add -q -b outside "${outside_worktree}"

# Stands in for npm and uv, to show where the install commands would run them, and how.
mkdir "${work}/bin"
cat >"${work}/bin/npm" <<'FAKE_INSTALLER'
#!/usr/bin/env bash
echo "$(basename "$0") $* in ${PWD}"
FAKE_INSTALLER
chmod +x "${work}/bin/npm"
cp "${work}/bin/npm" "${work}/bin/uv"

# Stand in for other versions of the tools, which find no fault, elsewhere on the machine.
mkdir "${work}/other-tools"
for tool in prettier shfmt shellcheck ruff; do
  printf '#!/usr/bin/env bash\n' >"${work}/other-tools/${tool}"
  chmod +x "${work}/other-tools/${tool}"
done

# Configs that no commit here contains, in a folder above the hook's temporary one.
mkdir "${work}/tmp-with-config"
echo '{ "tabWidth": 8 }' >"${work}/tmp-with-config/.prettierrc"
echo 'line-length = 40' >"${work}/tmp-with-config/ruff.toml"
printf '%s\n' 'root = true' '[*]' 'indent_size = 8' >"${work}/tmp-with-config/.editorconfig"
git init -q "${work}/tmp-in-repository"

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

# The cases below run inside the checkout being tested.
reset_checkout() {
  git reset -q --hard "${start_commit}"
  git clean -fdq
}

write_file() {
  local file="$1" content="$2"
  mkdir -p "$(dirname "${file}")"
  printf '%s\n' "${content}" >"${file}"
}

stage_file() {
  write_file "$@"
  git add --force -- "$1"
}

# Commits with the given arguments; leaves the output and what became of the commit behind.
run_commit() {
  local head_before status=0
  head_before="$(git rev-parse HEAD)"
  output="$(git commit -m "test: commit" "$@" 2>&1)" || status=$?
  if [[ "${status}" -eq 0 && "$(git rev-parse HEAD)" != "${head_before}" ]]; then
    outcome="goes through"
  elif [[ "${status}" -ne 0 && "$(git rev-parse HEAD)" == "${head_before}" ]]; then
    outcome="refused"
  else
    outcome="exit ${status}, HEAD was ${head_before}"
  fi
}

# Prints the files that the output names as unformatted, broken or faulty, one per line,
# after the name of the tool unless that is prettier.
named_files() {
  sed -nE -e '/^\[warn\] Code style issues/d' -e 's/^\[warn\] //p' \
    -e 's/^\[error\] (.*): SyntaxError: .*/\1/p' \
    -e 's/^diff (.*)\.orig .*/shfmt: \1/p' \
    -e 's/^In (.*) line [0-9]+:$/ShellCheck: \1/p' \
    -e '/^unformatted:/{n;s/^ *--> (.*):[0-9]+:[0-9]+$/ruff format: \1/p;}' \
    -e '/^[A-Z]+[0-9]+ /{n;s/^ *--> (.*):[0-9]+:[0-9]+$/ruff check: \1/p;}' <<<"${output}"
}

expect_refused() {
  local label="$1" expected_files="$2"
  shift 2
  run_commit "$@"
  local actual="${outcome}: ${output}"
  if [[ "${outcome}" == "refused" && "$(named_files)" == "${expected_files}" ]]; then
    actual="as expected"
  fi
  check "${checkout_name}: refused: ${label}" "as expected" "${actual}"
}

expect_goes_through() {
  local label="$1"
  shift
  run_commit "$@"
  local actual="${outcome}"
  [[ "${outcome}" == "goes through" ]] || actual+=": ${output}"
  check "${checkout_name}: goes through: ${label}" "goes through" "${actual}"
}

check_refused_commits() {
  reset_checkout
  stage_file ".claude/settings.json" "${unformatted}"
  stage_file "with space.json" "${unformatted}"
  stage_file "tidy.json" "${formatted}"
  expect_refused "unformatted files, one with a space and one in .claude/" \
    $'.claude/settings.json\nwith space.json'

  reset_checkout
  stage_file first.json "${unformatted}"
  write_file first.json "${formatted}"
  expect_refused "fixed only in the working copy" first.json

  reset_checkout
  stage_file broken.json '{ "port": '
  expect_refused "syntax error" broken.json

  reset_checkout
  rm link.json
  stage_file link.json "${unformatted}"
  expect_refused "symlink replaced by an unformatted file" link.json

  reset_checkout
  git mv long.json renamed.json
  stage_file renamed.json "$(sed 's/"key-1": /"key-1":    /' renamed.json)"
  expect_refused "renamed file with an unformatted edit" renamed.json

  reset_checkout
  stage_file ignored.json "${unformatted}"
  stage_file .gitignore ignored.json
  expect_refused "file that the staged .gitignore lists" ignored.json

  reset_checkout
  write_file first.json "${unformatted}"
  expect_refused "git commit -a" first.json -a

  reset_checkout
  write_file first.json "${unformatted}"
  expect_refused "git commit <path>" first.json first.json

  reset_checkout
  stage_file first.json "${unformatted}"
  cd sub
  expect_refused "commit run from a subfolder" first.json
  cd ..

  reset_checkout
  stage_file first.json "${unformatted}"
  stage_file both.sh "${unformatted_shell}"$'\necho $1'
  stage_file both.py "${faulty_python}"$'\n\n'"${unformatted_python}"
  expect_refused "a fault for every tool, all named at once" \
    $'first.json\nshfmt: both.sh\nShellCheck: both.sh\nruff format: both.py\nruff check: both.py'
}

check_refused_scripts() {
  reset_checkout
  stage_file ".claude/with space.sh" "${unformatted_shell}"
  stage_file without-extension "${unformatted_shell}"
  stage_file tidy.sh "${tidy_shell}"
  expect_refused "unformatted shell scripts, one without an extension" \
    $'shfmt: .claude/with space.sh\nshfmt: without-extension'

  reset_checkout
  stage_file script.sh "${tidy_shell//$'\n'  /$'\n'}"
  expect_refused "shell script whose case branches are not indented" "shfmt: script.sh"

  reset_checkout
  stage_file ".claude/with space.sh" "${faulty_shell}"
  stage_file without-extension "${faulty_shell}"
  stage_file tidy.sh "${tidy_shell}"
  expect_refused "shell scripts with a lint fault, one without an extension" \
    $'ShellCheck: .claude/with space.sh\nShellCheck: without-extension'

  reset_checkout
  stage_file script.sh $'#!/usr/bin/env bash\n. ./sub/library.sh\necho "${greeting}" "${unassigned}"'
  expect_refused "shell script with a fault beside what it sources" "ShellCheck: script.sh"

  reset_checkout
  stage_file script.sh $'#!/usr/bin/env bash\n. ./sub/missing.sh'
  expect_refused "shell script that sources a file that is not there" "ShellCheck: script.sh"

  reset_checkout
  stage_file ".claude/with space.py" "${unformatted_python}"
  stage_file tidy.py "${tidy_python}"
  expect_refused "unformatted Python file" "ruff format: .claude/with space.py"

  reset_checkout
  stage_file ".claude/with space.py" "${faulty_python}"
  stage_file tidy.py "${tidy_python}"
  expect_refused "Python file with a lint fault" "ruff check: .claude/with space.py"

  reset_checkout
  stage_file script.py "${too_long_python_line}"
  expect_refused "Python line of 121 characters" "ruff format: script.py"

  reset_checkout
  stage_file script.sh "${faulty_shell}"
  stage_file script.py "${unformatted_python}"
  write_file script.sh "${tidy_shell}"
  write_file script.py "${tidy_python}"
  expect_refused "scripts fixed only in the working copy" $'ShellCheck: script.sh\nruff format: script.py'

  reset_checkout
  stage_file pyproject.toml "$(sed 's/^line-length = .*/line-length = 100/' pyproject.toml)"
  git show HEAD:pyproject.toml >pyproject.toml
  stage_file script.py "${longest_python_line}"
  expect_refused "Python line longer than the staged settings allow" "ruff format: script.py"

  reset_checkout
  stage_file .editorconfig "$(sed 's/^indent_size = .*/indent_size = 4/' .editorconfig)"
  git show HEAD:.editorconfig >.editorconfig
  stage_file script.sh "${tidy_shell}"
  expect_refused "shell script indented less than the staged settings ask for" "shfmt: script.sh"

  reset_checkout
  stage_file ignored.sh "${unformatted_shell}"
  stage_file ignored.py "${faulty_python}"$'\n\n'"${unformatted_python}"
  stage_file .gitignore 'ignored.*'
  TMPDIR="${work}/tmp-in-repository" \
    expect_refused "scripts that the staged .gitignore lists, with the temporary folder in a repository" \
    $'shfmt: ignored.sh\nruff format: ignored.py\nruff check: ignored.py'
}

print_checkout_state() {
  git diff --cached
  git diff
  git status --porcelain --ignored
}

check_nothing_changed() {
  reset_checkout
  stage_file script.sh "${unformatted_shell}"
  stage_file script.py "${faulty_python}"$'\n\n'"${unformatted_python}"
  stage_file new.json "${unformatted}"
  write_file script.sh "${faulty_shell}"
  local before
  before="$(print_checkout_state)"
  run_commit
  check "${checkout_name}: a refused commit changes no file, staged or not" \
    "refused: ${before}" "${outcome}: $(print_checkout_state)"
}

check_accepted_commits() {
  reset_checkout
  stage_file new.json "${unformatted}"
  expect_refused "unformatted file, before it is formatted" new.json
  stage_file new.json "${formatted}"
  expect_goes_through "the same file, once formatted"

  reset_checkout
  stage_file new.json "${formatted}"
  write_file first.json "${unformatted}"
  expect_goes_through "formatted file, with unformatted changes left unstaged"

  reset_checkout
  stage_file notes.txt "${unformatted_shell#*$'\n'}"
  expect_goes_through "only a type that no tool knows"

  reset_checkout
  stage_file script.sh "${tidy_shell}"
  stage_file without-extension "${tidy_shell}"
  stage_file script.py "${longest_python_line}"
  expect_goes_through "tidy scripts, with a Python line of 120 characters, and old faults in other files"

  reset_checkout
  stage_file script.sh $'#!/usr/bin/env bash\n. ./sub/library.sh\necho "${greeting}"'
  expect_goes_through "shell script that sources a file outside the commit"

  reset_checkout
  stage_file script.sh "${tidy_shell}"
  stage_file script.py "${longest_python_line}"
  write_file script.sh "${faulty_shell}"
  write_file script.py "${unformatted_python}"
  write_file pyproject.toml "$(sed 's/^line-length = .*/line-length = 100/' pyproject.toml)"
  write_file .editorconfig "$(sed 's/^indent_size = .*/indent_size = 4/' .editorconfig)"
  expect_goes_through "tidy scripts, with faults and other settings left unstaged"

  reset_checkout
  git rm -q first.json
  expect_goes_through "only a deletion"

  reset_checkout
  expect_goes_through "empty commit" --allow-empty

  reset_checkout
  stage_file new.json "${formatted}"
  stage_file script.sh "${tidy_shell}"
  stage_file script.py "${longest_python_line}"
  TMPDIR="${work}/tmp-with-config" \
    expect_goes_through "formatted files, with other configs above the temporary folder"
}

check_temporary_folders() {
  local hook_tmp="${work}/hook-tmp"
  mkdir -p "${hook_tmp}"

  reset_checkout
  stage_file new.json "${unformatted}"
  TMPDIR="${hook_tmp}" run_commit
  local outcomes="${outcome}"
  stage_file new.json "${formatted}"
  TMPDIR="${hook_tmp}" run_commit
  outcomes+=", ${outcome}"

  # Node keeps its compile cache there.
  check "${checkout_name}: no temporary folder left by a refused and an accepted commit" \
    "refused, goes through, left: " \
    "${outcomes}, left: $(find "${hook_tmp}" -mindepth 1 -maxdepth 1 ! -name node-compile-cache)"
}

# Commits while one tool is not installed in the main clone, though the machine has it elsewhere.
expect_refused_without() {
  local tool="$1" installed="$2" install_command="$3"
  reset_checkout
  stage_file new.json "${formatted}"
  mv "${installed}" "${work}/set-aside"
  PATH="${work}/other-tools:${PATH}" run_commit
  mv "${work}/set-aside" "${installed}"
  check "${checkout_name}: refused: ${tool} not installed" \
    "refused: Commit refused: ${tool} is not installed in the main clone. Install it with:" \
    "${outcome}: $(head -n 1 <<<"${output}")"

  local printed_command
  printed_command="$(grep "^  (cd" <<<"${output}" || true)"
  check "${checkout_name}: the command printed for ${tool} installs in the main clone" \
    "${install_command} in ${main_clone}" \
    "$(PATH="${work}/bin:${PATH}" bash -c "${printed_command}" 2>&1)"
}

check_without_tools() {
  expect_refused_without prettier "${installed_prettier}" "npm ci --ignore-scripts"
  local tool
  for tool in shfmt shellcheck ruff; do
    expect_refused_without "${tool}" "${installed_python_tools}/${tool}" \
      "uv sync --locked --reinstall"
  done

  reset_checkout
  stage_file new.json "${unformatted}"
  stage_file script.sh "${unformatted_shell}"$'\necho $1'
  stage_file script.py "${unformatted_python}"
  PATH="${work}/other-tools:${PATH}" \
    expect_refused "faults, with other versions of the tools on PATH" \
    $'new.json\nshfmt: script.sh\nShellCheck: script.sh\nruff format: script.py'
}

check_make_hooks() {
  reset_checkout
  git config --unset core.hooksPath
  check "${checkout_name}: make hooks installs in the main clone" \
    "npm ci --ignore-scripts in ${main_clone}"$'\n'"uv sync --locked --reinstall in ${main_clone}" \
    "$(PATH="${work}/bin:${PATH}" make --silent --no-print-directory hooks 2>&1)"
  check "${checkout_name}: make hooks switches the hook on" .githooks \
    "$(git -C "${main_clone}" config core.hooksPath)"
  git config core.hooksPath .githooks
}

check_checkout() {
  checkout_name="$1"
  cd "$2"
  check_refused_commits
  check_refused_scripts
  check_nothing_changed
  check_accepted_commits
  check_temporary_folders
  check_without_tools
  check_make_hooks
}

check_checkout "main clone" "${main_clone}"
check_checkout "worktree inside the clone" "${inside_worktree}"
check_checkout "worktree outside the clone" "${outside_worktree}"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
