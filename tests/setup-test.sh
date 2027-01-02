#!/usr/bin/env bash
# Deploys a temporary copy of this repo into a temporary home folder with setup.sh.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: setup-test.sh [-h|--help]

Checks that setup.sh deploys this repo's own plugin with its scripts executable
and the status line and Playwright configs, which the write-protection hook must
then guard, that the merged Playwright MCP server points at its config, and
which stale files the orphan report names when the third-party fetch works and
when it fails. Checks that hook paths in settings.json, in each spelling of the
project folder, deploy as full paths in the home folder, also when its name holds
special characters, and that other uses of the project folder are left alone.
Also checks when ccstatusline is installed, and that a failed install keeps the
working version and still deploys the rest, while an interrupted one keeps the
working version and stops. Runs a copy of setup.sh, with stand-ins for the fetch
and npm, in a temporary directory that also holds the home folders it writes to,
and removes that directory. The real ~/.claude/ is never read or written. Prints
one line per case and exits 1 if any fails. Requires rsync, jq, setsid and GNU
env.

Example:
  tests/setup-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(realpath "$(mktemp -d)")"
trap 'rm -rf "${work}"' EXIT

repo_copy="${work}/repo"
export HOME="${work}/home"
deployed_skills="${HOME}/.claude/skills"
mkdir -p "${HOME}" "${repo_copy}/.claude" "${repo_copy}/scripts"
cp "${repo}/setup.sh" "${repo}/.mcp.json" "${repo_copy}/"
cp -R "${repo}/.claude/skills" "${repo}/.claude/hooks" "${repo}/.claude/settings.json" \
  "${repo}/.claude/CLAUDE.md" "${repo}/.claude/ccstatusline.json" "${repo_copy}/.claude/"
echo '{"sources": []}' >"${repo_copy}/third-party-skills.json"

# Pairs: a hook command, then how it deploys, where HOME_DIR stands for the home folder.
# The commands go into the repo copy's settings.json, where jq writes each " as \".
# shellcheck disable=SC2016 # setup.sh must find the variable names unexpanded
hook_command_pairs=(
  '$CLAUDE_PROJECT_DIR/.claude/hooks/x.sh'     'HOME_DIR/.claude/hooks/x.sh'
  '${CLAUDE_PROJECT_DIR}/.claude/hooks/x.sh'   'HOME_DIR/.claude/hooks/x.sh'
  '"$CLAUDE_PROJECT_DIR"/.claude/hooks/x.sh'   '"HOME_DIR"/.claude/hooks/x.sh'
  '"${CLAUDE_PROJECT_DIR}/.claude/hooks/x.sh"' '"HOME_DIR/.claude/hooks/x.sh"'
  'cd "$CLAUDE_PROJECT_DIR" && make lint'      'cd "$CLAUDE_PROJECT_DIR" && make lint'
  '$CLAUDE_PROJECT_DIR/.claude/hooks/x.sh && "${CLAUDE_PROJECT_DIR}/.claude/hooks/y.sh"'
  'HOME_DIR/.claude/hooks/x.sh && "HOME_DIR/.claude/hooks/y.sh"'
)
jq '.hooks.Stop = [{hooks: [$ARGS.positional as $pairs | range(0; $pairs | length; 2)
    | {type: "command", command: $pairs[.]}]}]' \
  "${repo}/.claude/settings.json" --args "${hook_command_pairs[@]}" \
  >"${repo_copy}/.claude/settings.json"

cat >"${repo_copy}/scripts/fetch-third-party-skills.sh" <<'FAKE_FETCH'
#!/usr/bin/env bash
set -euo pipefail
staged="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.third-party/skills"
rm -rf "${staged}"
[[ -z "${FETCH_FAILS:-}" ]] || exit 1
mkdir -p "${staged}/vendor/.claude-plugin" "${staged}/vendor/skills/tool"
echo '{"name": "vendor"}' >"${staged}/vendor/.claude-plugin/plugin.json"
echo "A tool." >"${staged}/vendor/skills/tool/SKILL.md"
FAKE_FETCH
chmod +x "${repo_copy}/scripts/fetch-third-party-skills.sh"

cp -R "${repo}/ccstatusline" "${repo_copy}/"
pinned_version="$(jq -r '.dependencies.ccstatusline' "${repo}/ccstatusline/package.json")"
ccstatusline_install="${HOME}/.local/share/ccstatusline"
export NPM_LOG="${work}/npm.log"
touch "${NPM_LOG}"

# NPM_RESULT: "fails" writes the whole package and exits 1; "empty" exits 0 having installed nothing.
# NPM_SIGNAL: sent to setup.sh's process group mid-install, as Ctrl-C does. Like
# npm, the stand-in catches it and exits 1.
mkdir "${work}/bin"
cat >"${work}/bin/npm" <<'FAKE_NPM'
#!/usr/bin/env bash
set -euo pipefail
echo "${PWD##*/}: $*" >>"${NPM_LOG}"
[[ "${NPM_RESULT:-}" != empty ]] || exit 0
package=node_modules/ccstatusline
rm -rf node_modules
mkdir -p "${package}/dist"
if [[ -n "${NPM_SIGNAL:-}" ]]; then
  trap 'exit 1' INT TERM
  kill -s "${NPM_SIGNAL}" 0
fi
jq '{name: "ccstatusline", version: .dependencies.ccstatusline}' package.json >"${package}/package.json"
echo "// stand-in" >"${package}/dist/ccstatusline.js"
[[ "${NPM_RESULT:-}" != fails ]] || exit 1
FAKE_NPM

REAL_MV="$(command -v mv)"
export REAL_MV
mkdir "${work}/failing-swap"
cat >"${work}/failing-swap/mv" <<'FAKE_MV'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" != */new ]] || exit 1
exec "${REAL_MV}" "$@"
FAKE_MV
chmod +x "${work}/bin/npm" "${work}/failing-swap/mv"

mkdir "${work}/without-npm"
# Every tool setup.sh calls, except npm: keep in step with it.
for tool in bash basename cat cmp cp diff dirname env find grep jq mkdir mktemp mv rm rsync sed sort; do
  ln -s "$(command -v "${tool}")" "${work}/without-npm/${tool}"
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

# Leaves setup.sh's output and exit status behind.
run_setup() {
  local answer="$1"
  shift
  status=0
  output="$("${repo_copy}/setup.sh" "$@" <<<"${answer}" 2>&1)" || status=$?
}

expect_orphan() {
  local expected="$1" label="$2" path="$3" actual="unreported"
  ! grep -qxF "  ${deployed_skills}/${path}" <<<"${output}" || actual="reported"
  check "${label}" "${expected}" "${actual}"
}

# Checks every hook command as deployed to the given home folder.
expect_hook_commands() {
  local label="$1" home="$2" index expected actual
  for ((index = 0; index < ${#hook_command_pairs[@]}; index += 2)); do
    # The inner quotes keep bash from reading a & in the home path as the matched text.
    expected="${hook_command_pairs[index + 1]//HOME_DIR/"${home}"}"
    actual="$(jq -r --argjson index "$((index / 2))" '.hooks.Stop[0].hooks[$index].command' \
      "${home}/.claude/settings.json" 2>&1 || true)"
    check "${label}: hook command ${hook_command_pairs[index]}" "${expected}" "${actual}"
  done
}

installed_version() {
  jq -r '.version' "${ccstatusline_install}/node_modules/ccstatusline/package.json" 2>/dev/null ||
    echo "none"
}

# Names whatever sits beside the installed folder, such as staging left behind.
install_leftovers() {
  find "$(dirname "${ccstatusline_install}")" -mindepth 1 -maxdepth 1 ! -name ccstatusline
}

# Runs a deploy and checks that it finished, whatever happened to ccstatusline.
expect_deploy() {
  local label="$1" expected_version="$2"
  : >"${NPM_LOG}"
  rm -f "${HOME}/.claude/ccstatusline.json"
  run_setup "y"
  check "${label}: exit status" 0 "${status}"
  check "${label}: the config is deployed" yes \
    "$([[ -f "${HOME}/.claude/ccstatusline.json" ]] && echo yes || echo no)"
  check "${label}: installed version" "${expected_version}" "$(installed_version)"
  check "${label}: nothing left behind" "" "$(install_leftovers)"
}

# Runs a deploy that the stand-in npm interrupts. setsid gives it a process group
# of its own, so the signal misses this script; env undoes a caller's ignored SIGINT.
expect_interrupted_deploy() {
  local signal="$1" expected_status="$2" label="$1 during npm"
  rm -f "${HOME}/.claude/ccstatusline.json"
  status=0
  output="$(NPM_SIGNAL="${signal}" setsid --wait env --default-signal=INT,TERM \
    "${repo_copy}/setup.sh" <<<"y" 2>&1)" || status=$?
  check "${label}: exit status" "${expected_status}" "${status}"
  check "${label}: stops before the config is deployed" no \
    "$([[ -f "${HOME}/.claude/ccstatusline.json" ]] && echo yes || echo no)"
  check "${label}: installed version" "${pinned_version}" "$(installed_version)"
  check "${label}: nothing left behind" "" "$(install_leftovers)"
}

# The prompt's list of what a run writes to.
prompt_targets() {
  sed -n 's/^Write these changes to \(.*\)? \[y\/N\].*/\1/p' <<<"${output}"
}

expect_ccstatusline_warning() {
  local label="$1" wording="$2"
  check "${label}: warns" yes \
    "$(grep -q "^WARNING: ${wording}" <<<"${output}" && echo yes || echo no)"
}

pin_version() {
  local pin_file
  for pin_file in package.json package-lock.json; do
    sed "s/${pinned_version//./\\.}/$1/g" "${repo}/ccstatusline/${pin_file}" \
      >"${repo_copy}/ccstatusline/${pin_file}"
  done
}

run_setup "" --dry-run
check "dry run: exit status" 0 "${status}"
check "dry run: writes nothing" "" "$(ls -A "${HOME}")"
check "dry run: npm is not run" "" "$(<"${NPM_LOG}")"
check "dry run: names the version it would install" yes \
  "$(grep -qF "ccstatusline ${pinned_version} would be installed" <<<"${output}" && echo yes || echo no)"
# The real deploys below go ahead only once setup.sh is seen to aim at the temporary home.
if ! grep -qF -- "-> ${deployed_skills}/" <<<"${output}"; then
  echo "FAIL  dry run: does not aim at ${deployed_skills}; stopping before any deploy"
  exit 1
fi

run_setup "n"
check "prompt refused: exit status" 1 "${status}"
check "prompt refused: writes nothing" "" "$(ls -A "${HOME}")"
check "prompt refused: npm is not run" "" "$(<"${NPM_LOG}")"
check "prompt refused: the prompt named the install folder" \
  "${HOME}/.claude, ${HOME}/.claude.json and ${ccstatusline_install}" "$(prompt_targets)"

run_setup "y"
check "deploy: exit status" 0 "${status}"
plugin="${repo}/.claude/skills/config-feedback"
check "deploy: plugin's files match this repo's" "" \
  "$(diff -r "${plugin}" "${deployed_skills}/config-feedback" 2>&1 || true)"
for script in "${plugin}"/scripts/*; do
  name="$(basename "${script}")"
  check "deploy: ${name} is executable" yes \
    "$([[ -x "${deployed_skills}/config-feedback/scripts/${name}" ]] && echo yes || echo no)"
done
check "deploy: orchestrate plugin's files match this repo's" "" \
  "$(diff -r "${repo}/.claude/skills/orchestrate" "${deployed_skills}/orchestrate" 2>&1 || true)"
check "deploy: third-party plugin is written" yes \
  "$([[ -f "${deployed_skills}/vendor/skills/tool/SKILL.md" ]] && echo yes || echo no)"
check "deploy: status line config matches this repo's" "" \
  "$(diff "${repo}/.claude/ccstatusline.json" "${HOME}/.claude/ccstatusline.json" 2>&1 || true)"
browser_config=.claude/skills/browser/playwright-mcp.json
for config_file in .claude/ccstatusline.json "${browser_config}"; do
  write_event="{\"tool_input\":{\"file_path\":\"${HOME}/${config_file}\"}}"
  check "deploy: hook protects the deployed ${config_file}" deny \
    "$("${repo}/.claude/hooks/block-deployed-config-writes.sh" <<<"${write_event}" |
      jq -r '.hookSpecificOutput.permissionDecision')"
done
check "deploy: playwright browser is headless and isolated" true \
  "$(jq '.browser.launchOptions.headless == true and .browser.isolated == true' \
    "${HOME}/${browser_config}" 2>&1 || true)"
# shellcheck disable=SC2016 # Claude Code expands the variable, so the merge must leave it literal
check "deploy: playwright server's --config path" '${HOME}/'"${browser_config}" \
  "$(jq -r '.mcpServers.playwright.args as $args
    | ($args | index("--config") // empty) | $args[. + 1] // empty' "${HOME}/.claude.json")"
check "deploy: no orphans" yes "$(grep -qF "(none found)" <<<"${output}" && echo yes || echo no)"
expect_hook_commands "deploy" "${HOME}"

# Each of these characters means something to sed or to JSON. Only the deployed text is
# checked: the path is not escaped for the shell, so the unquoted commands would not run.
special_home="${work}/a&b#c\\1\"d"
mkdir "${special_home}"
HOME="${special_home}" run_setup "y"
check "special characters in the home path: exit status" 0 "${status}"
expect_hook_commands "special characters in the home path" "${special_home}"

stale_files=(
  config-feedback/scripts/stale.sh
  vendor/skills/stale/SKILL.md
  stale-skill/SKILL.md
  synced/kept/SKILL.md
)
for stale_file in "${stale_files[@]}"; do
  mkdir -p "$(dirname "${deployed_skills}/${stale_file}")"
  echo "Stale." >"${deployed_skills}/${stale_file}"
done

run_setup "" --dry-run
expect_orphan reported "fetch ready: stale file in this repo's plugin" config-feedback/scripts/stale.sh
expect_orphan reported "fetch ready: stale file in a third-party plugin" vendor/skills/stale/SKILL.md
expect_orphan reported "fetch ready: stale skill" stale-skill/SKILL.md
expect_orphan unreported "fetch ready: Claude Code's synced skill" synced/kept/SKILL.md
expect_orphan unreported "fetch ready: current file in a third-party plugin" vendor/skills/tool/SKILL.md

export FETCH_FAILS=1
run_setup "" --dry-run
check "fetch failed: exit status" 0 "${status}"
expect_orphan reported "fetch failed: stale file in this repo's plugin" config-feedback/scripts/stale.sh
expect_orphan unreported "fetch failed: current file in this repo's plugin" config-feedback/scripts/check-leaks.sh
expect_orphan unreported "fetch failed: stale file in a third-party plugin" vendor/skills/stale/SKILL.md
expect_orphan unreported "fetch failed: current file in a third-party plugin" vendor/skills/tool/SKILL.md
expect_orphan reported "fetch failed: stale skill" stale-skill/SKILL.md

run_setup "y"
check "deploy after a failed fetch: exit status" 0 "${status}"
expect_orphan reported "deploy after a failed fetch: stale file in this repo's plugin" config-feedback/scripts/stale.sh
for stale_file in "${stale_files[@]}"; do
  check "deploy deletes nothing: ${stale_file}" kept \
    "$([[ -f "${deployed_skills}/${stale_file}" ]] && echo kept || echo deleted)"
done

staged_install="new: ci --ignore-scripts --no-audit --no-fund"

rm -rf "${ccstatusline_install}"
expect_deploy "first install" "${pinned_version}"
check "first install: npm runs outside the live folder" "${staged_install}" "$(<"${NPM_LOG}")"

expect_deploy "already installed" "${pinned_version}"
check "already installed: npm is not run" "" "$(<"${NPM_LOG}")"
check "already installed: the prompt leaves the install folder out" \
  "${HOME}/.claude and ${HOME}/.claude.json" "$(prompt_targets)"

echo '{"changed": "on the machine"}' >"${HOME}/.claude/ccstatusline.json"
run_setup "n"
shown_before_prompt="$(sed '/^Write these changes/,$d' <<<"${output}")"
check "config changed on the machine: diff printed before the prompt" yes \
  "$(grep -qxF -- '-{"changed": "on the machine"}' <<<"${shown_before_prompt}" && echo yes || echo no)"

rm "${ccstatusline_install}/node_modules/ccstatusline/dist/ccstatusline.js"
expect_deploy "half-present install" "${pinned_version}"
check "half-present install: installed again" "${staged_install}" "$(<"${NPM_LOG}")"

echo '{"version": "0.0.1"}' >"${ccstatusline_install}/node_modules/ccstatusline/package.json"
expect_deploy "other version under the same pin" "${pinned_version}"

sed 's/sha512-/sha512-changed/' "${repo}/ccstatusline/package-lock.json" \
  >"${repo_copy}/ccstatusline/package-lock.json"
expect_deploy "only the lock file changed" "${pinned_version}"
check "only the lock file changed: installed again" "${staged_install}" "$(<"${NPM_LOG}")"

pin_version 9.9.9
expect_interrupted_deploy INT 130
expect_interrupted_deploy TERM 143
NPM_RESULT=fails expect_deploy "failed upgrade" "${pinned_version}"
expect_ccstatusline_warning "failed upgrade" "ccstatusline was not installed"
NPM_RESULT=empty expect_deploy "upgrade that installs nothing" "${pinned_version}"
expect_ccstatusline_warning "upgrade that installs nothing" "ccstatusline was not installed"
PATH="${work}/failing-swap:${PATH}" expect_deploy "failed swap" "${pinned_version}"
expect_ccstatusline_warning "failed swap" "ccstatusline was not installed"
PATH="${work}/without-npm" expect_deploy "npm missing" "${pinned_version}"
expect_ccstatusline_warning "npm missing" "npm not found"
expect_deploy "upgrade" 9.9.9

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
