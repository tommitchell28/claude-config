#!/usr/bin/env bash
# Deploys a temporary copy of this repo into a temporary home folder with setup.sh.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: setup-test.sh [-h|--help]

Checks that setup.sh deploys this repo's own plugin with its scripts executable
and the status line config, which the write-protection hook must then guard, and
which stale files its orphan report names when the third-party fetch works and
when it fails. Runs a copy of setup.sh, with a stand-in for the fetch, in a
temporary directory that also holds the home folder it writes to, and removes
that directory. The real ~/.claude/ is never read or written. Prints one line
per case and exits 1 if any fails. Requires rsync and jq.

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
cp "${repo}/setup.sh" "${repo_copy}/"
cp -R "${repo}/.claude/skills" "${repo}/.claude/hooks" "${repo}/.claude/settings.json" \
  "${repo}/.claude/CLAUDE.md" "${repo}/.claude/ccstatusline.json" "${repo_copy}/.claude/"
echo '{"sources": []}' >"${repo_copy}/third-party-skills.json"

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

run_setup "" --dry-run
check "dry run: exit status" 0 "${status}"
check "dry run: writes nothing" "" "$(ls -A "${HOME}")"
# The real deploys below go ahead only once setup.sh is seen to aim at the temporary home.
if ! grep -qF -- "-> ${deployed_skills}/" <<<"${output}"; then
  echo "FAIL  dry run: does not aim at ${deployed_skills}; stopping before any deploy"
  exit 1
fi

run_setup "n"
check "prompt refused: exit status" 1 "${status}"
check "prompt refused: writes nothing" "" "$(ls -A "${HOME}")"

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
check "deploy: third-party plugin is written" yes \
  "$([[ -f "${deployed_skills}/vendor/skills/tool/SKILL.md" ]] && echo yes || echo no)"
check "deploy: status line config matches this repo's" "" \
  "$(diff "${repo}/.claude/ccstatusline.json" "${HOME}/.claude/ccstatusline.json" 2>&1 || true)"
write_event="{\"tool_input\":{\"file_path\":\"${HOME}/.claude/ccstatusline.json\"}}"
check "deploy: hook protects the deployed status line config" deny \
  "$("${repo}/.claude/hooks/block-deployed-config-writes.sh" <<<"${write_event}" |
    jq -r '.hookSpecificOutput.permissionDecision')"
check "deploy: no orphans" yes "$(grep -qF "(none found)" <<<"${output}" && echo yes || echo no)"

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

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
