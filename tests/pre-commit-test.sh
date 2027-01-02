#!/usr/bin/env bash
# Runs the pre-commit hook on real commits in a throwaway clone and its linked worktrees.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: pre-commit-test.sh [-h|--help]

Checks which commits .githooks/pre-commit refuses and which it lets through, and that
`make hooks` switches it on, in a main clone, a worktree under its .claude/worktrees/
and a worktree outside it. Works in a temporary directory, which it removes. Prints
one line per case and exits 1 if any fails. Requires git, make, node and the pinned
prettier, which it looks for in this checkout's node_modules, then in the main clone's.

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

main_clone="${work}/main clone"
inside_worktree="${main_clone}/.claude/worktrees/inside"
outside_worktree="${work}/outside worktree"
installed_prettier="${main_clone}/node_modules/.bin/prettier"

git init -q "${main_clone}"
mkdir -p "${main_clone}/.githooks" "${main_clone}/sub" "$(dirname "${installed_prettier}")"
cp "${repo}/.githooks/pre-commit" "${main_clone}/.githooks/"
cp "${repo}/Makefile" "${main_clone}/"
ln -s "${real_prettier}" "${installed_prettier}"
printf '%s\n' node_modules/ .claude/worktrees/ >"${main_clone}/.gitignore"
printf '%s\n' "${formatted}" >"${main_clone}/first.json"
printf '%s\n' "${formatted}" >"${main_clone}/sub/second.json"
ln -s first.json "${main_clone}/link.json"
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

# A config that no commit here contains, in a folder above the hook's temporary one.
mkdir "${work}/tmp-with-config"
echo '{ "tabWidth": 8 }' >"${work}/tmp-with-config/.prettierrc"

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

# Prints the files that prettier's output names as unformatted or broken, one per line.
named_files() {
  sed -nE -e '/^\[warn\] Code style issues/d' -e 's/^\[warn\] //p' \
    -e 's/^\[error\] (.*): SyntaxError: .*/\1/p' <<<"${output}"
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
  stage_file script.sh 'if   true;then echo  hi;fi'
  expect_goes_through "only a type prettier does not know"

  reset_checkout
  git rm -q first.json
  expect_goes_through "only a deletion"

  reset_checkout
  expect_goes_through "empty commit" --allow-empty

  reset_checkout
  stage_file new.json "${formatted}"
  TMPDIR="${work}/tmp-with-config" \
    expect_goes_through "formatted file, with a prettier config above the temporary folder"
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

check_without_prettier() {
  reset_checkout
  stage_file new.json "${formatted}"
  mv "${installed_prettier}" "${work}/prettier-set-aside"
  run_commit
  mv "${work}/prettier-set-aside" "${installed_prettier}"
  check "${checkout_name}: refused: prettier not installed" refused "${outcome}"

  local install_command
  install_command="$(grep "npm ci" <<<"${output}" || true)"
  check "${checkout_name}: the printed command installs in the main clone" \
    "npm ci --ignore-scripts in ${main_clone}" \
    "$(PATH="${work}/bin:${PATH}" bash -c "${install_command}" 2>&1)"
}

check_make_hooks() {
  reset_checkout
  git config --unset core.hooksPath
  check "${checkout_name}: make hooks installs in the main clone" \
    "npm ci --ignore-scripts in ${main_clone}"$'\n'"uv sync --locked in ${main_clone}" \
    "$(PATH="${work}/bin:${PATH}" make --silent --no-print-directory hooks 2>&1)"
  check "${checkout_name}: make hooks switches the hook on" .githooks \
    "$(git -C "${main_clone}" config core.hooksPath)"
  git config core.hooksPath .githooks
}

check_checkout() {
  checkout_name="$1"
  cd "$2"
  check_refused_commits
  check_accepted_commits
  check_temporary_folders
  check_without_prettier
  check_make_hooks
}

check_checkout "main clone" "${main_clone}"
check_checkout "worktree inside the clone" "${inside_worktree}"
check_checkout "worktree outside the clone" "${outside_worktree}"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
