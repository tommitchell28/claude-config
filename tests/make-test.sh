#!/usr/bin/env bash
# Runs the make targets in a throwaway clone, with stand-ins for the tools that they run.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: make-test.sh [-h|--help]

Checks that `make check` runs every check and fails with each of them, which shell scripts
the targets cover, and that each target refuses to run without its tools. Stand-ins record
how they were called, and no real check runs, except that the pinned shfmt, which uv
installs in this checkout's .venv, finds the shell scripts. Works in a temporary directory,
which it removes. Prints one line per case and exits 1 if any fails. Requires git, make and
uv.

Example:
  tests/make-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

# Set when a git hook runs this test, and would point its git commands at the real repository.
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
export HOME="${work}/home" GIT_CONFIG_GLOBAL="${work}/gitconfig" GIT_CONFIG_NOSYSTEM=1
export WORK="${work}" RECORD="${work}/record" REAL_SHFMT="${repo}/.venv/bin/shfmt"
mkdir "${HOME}" "${work}/bin"

# Records its command, and fails if that starts with the words in FAULT.
put_stand_in() {
  mkdir -p "$(dirname "$1")"
  cat >"$1" <<'STAND_IN'
#!/usr/bin/env bash
command="${0#"${WORK}/"} $*"
echo "${command}" >>"${RECORD}"
if [[ "$*" == "run --locked shfmt -f=0 "* ]]; then
  shift 3
  exec "${REAL_SHFMT}" "$@"
fi
[[ -z "${FAULT:-}" || "${command} " != "${FAULT} "* ]]
STAND_IN
  chmod +x "$1"
}

main_clone="${work}/main clone"
worktree="${work}/worktree"
git init -q -b main "${main_clone}"
cd "${main_clone}"
cp "${repo}/Makefile" .
put_stand_in node_modules/.bin/prettier
put_stand_in scripts/run-tests.sh
mkdir -p .githooks tests .claude/skills/{one,two}/.claude-plugin
echo '{}' | tee .claude/skills/{one,two}/.claude-plugin/plugin.json >/dev/null
printf '%s\n' node_modules/ ignored.sh >.gitignore
echo '#!/usr/bin/env bash' | tee .githooks/hook tests/{a,b}-test.sh "with space.sh" deleted.sh ignored.sh >/dev/null
ln -s tests/a-test.sh link.sh
git add .
git -c user.name=test -c user.email=test@example.com commit -q -m "chore: start"
git worktree add -q -b linked "${worktree}"
rm deleted.sh
echo '#!/usr/bin/env bash' >new-script
shell_scripts="new-script .githooks/hook scripts/run-tests.sh tests/a-test.sh tests/b-test.sh with space.sh"

# Only these and the stand-ins are on PATH, so that a tool can be missing.
for tool in bash dirname env git make xargs; do
  ln -s "$(command -v "${tool}")" "${work}/bin/${tool}"
done
for tool in claude npm uv; do
  put_stand_in "${work}/bin/${tool}"
done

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

# Leaves the output, the exit status and the commands that ran behind.
run_make() {
  : >"${RECORD}"
  status=0
  output="$(PATH="${work}/bin" make "$1" 2>&1)" || status=$?
  commands="$(<"${RECORD}")"
}

run_make check
check "make check passes when every check does" 0 "${status}"
commands_of_check="${commands}"

for fault in "node_modules/.bin/prettier --check" "bin/uv run --locked shfmt -d" \
  "bin/uv run --locked ruff format --check" "bin/uv run --locked shellcheck" \
  "bin/uv run --locked ruff check" "bin/claude plugin validate .claude/skills" \
  "bin/claude plugin validate .claude/skills/one" "bin/claude plugin validate .claude/skills/two" \
  "bin/uv run --locked python scripts/check-config.py" \
  "bin/uv run --locked python scripts/check-references.py" \
  "scripts/run-tests.sh tests/a-test.sh tests/b-test.sh"; do
  FAULT="${fault}" run_make check
  check "make check fails with '${fault}', and still runs the rest" \
    "exit 2: ${commands_of_check}" "exit ${status}: ${commands}"
done

check "the format of every shell script is checked, a new one included" \
  "bin/uv run --locked shfmt -d -- ${shell_scripts}" \
  "$(grep " shfmt -d " <<<"${commands_of_check}")"
check "every shell script is linted, a new one included" \
  "bin/uv run --locked shellcheck --external-sources -- ${shell_scripts}" \
  "$(grep shellcheck <<<"${commands_of_check}")"

run_make format
check "make format runs each formatter" \
  "node_modules/.bin/prettier --write --no-config .
bin/uv run --locked shfmt -w -- ${shell_scripts}
bin/uv run --locked ruff format ." \
  "$(grep -v " -f=0 " <<<"${commands}")"

# Runs a target while the file at the given path, its tool, is away.
expect_refused_without() {
  local tool="$1" path="$2" install_command="$3" target
  shift 3
  mv "${path}" "${work}/set-aside"
  for target in "$@"; do
    run_make "${target}"
    check "make ${target} without ${tool}: says how to install it, and runs nothing" \
      "exit 2: ${tool} is not installed. Install it with:"$'\n'"  ${install_command}; ran: " \
      "exit ${status}: $(grep -A 1 "is not installed" <<<"${output}" || true); ran: ${commands}"
  done
  mv "${work}/set-aside" "${path}"
}

expect_refused_without prettier node_modules/.bin/prettier \
  "(cd $(printf '%q' "${main_clone}") && npm ci --ignore-scripts)" prettier-check test format
expect_refused_without uv "${work}/bin/uv" "curl -LsSf https://astral.sh/uv/install.sh | sh" \
  shfmt-check ruff-format-check shellcheck ruff-check config-check references-check test format hooks
expect_refused_without claude "${work}/bin/claude" "curl -fsSL https://claude.ai/install.sh | bash" \
  plugins-check

cd "${worktree}"
run_make prettier-check
check "a worktree without prettier uses the main clone's" \
  "main clone/node_modules/.bin/prettier --check --no-config ." "${commands}"
put_stand_in node_modules/.bin/prettier
run_make prettier-check
check "a worktree with prettier uses its own" \
  "node_modules/.bin/prettier --check --no-config ." "${commands}"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
