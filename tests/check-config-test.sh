#!/usr/bin/env bash
# Runs the config checker on throwaway repositories, each with a fault or a near miss.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: check-config-test.sh [-h|--help]

Checks which faults scripts/check-config.py names in a repository's frontmatter and
scripts, and that it stays silent about what is right. Works in a temporary directory,
which it removes. Prints one line per case and exits 1 if any fails. Requires git, and uv for
the pinned PyYAML.

Example:
  tests/check-config-test.sh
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
# Found before HOME changes, since uv keeps its cache and its Pythons there.
python="$(uv run --quiet --locked --project "${repo}" python -c 'import sys; print(sys.executable)')"

work="$(realpath "$(mktemp -d)")"
trap 'rm -rf "${work}"' EXIT
export HOME="${work}/home" GIT_CONFIG_GLOBAL="${work}/gitconfig" GIT_CONFIG_NOSYSTEM=1
mkdir "${HOME}"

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

# Writes stdin to a file in the repository under test.
put() {
  mkdir -p "$(dirname "${sample}/$1")"
  cat >"${sample}/$1"
}

put_script() {
  echo '#!/usr/bin/env bash' | put "$1"
  chmod +x "${sample}/$1"
}

# Starts again from a repository with one of everything, and no fault.
new_sample() {
  sample="${work}/sample"
  rm -rf "${sample}"
  git init -q -b main "${sample}"
  printf '%s\n' --- 'name: solo' 'description: A skill.' --- '# Solo' | put .claude/skills/solo/SKILL.md
  echo '{ "name": "kit" }' | put .claude/skills/kit/.claude-plugin/plugin.json
  printf '%s\n' --- 'description: A skill in a plugin.' --- | put .claude/skills/kit/skills/tool/SKILL.md
  printf '%s\n' --- 'name: helper' 'description: An agent.' --- | put .claude/skills/kit/agents/helper.md
  printf '%s\n' --- 'name: reader' 'description: An agent.' 'maxTurns: 3' --- | put .claude/agents/reader.md
  printf '%s\n' --- 'paths: "**/*.sh"' --- | put .claude/rules/shell.md
  printf '%s\n' --- 'name: terse' 'keep-coding-instructions: true' --- | put .claude/output-styles/terse.md
}

# Leaves the checker's faults, its other output and its exit status behind.
run_checker() {
  git -C "${sample}" add --all
  status=0
  output="$("${python}" "${repo}/scripts/check-config.py" "${sample}" 2>&1)" || status=$?
  faults="$(sed '/^Faults: /,$d' <<<"${output}")"
}

expect_clean() {
  run_checker
  check "$1" "0: " "${status}: ${faults}"
}

expect_faults() {
  local label="$1" expected="$2"
  run_checker
  check "${label}" "1: ${expected}" "${status}: ${faults}"
}

skill=.claude/skills/solo/SKILL.md
skills_page=https://code.claude.com/docs/en/skills.md

new_sample
expect_clean "a repository with no fault"

echo "--- Frontmatter parses"

new_sample
printf '%s\n' --- 'name: solo' 'description: Reviews code: all of it.' --- | put "${skill}"
expect_faults "a skill with an unquoted colon" \
  "${skill}:3: the frontmatter is not valid YAML: mapping values are not allowed here"

for file in .claude/agents/reader.md .claude/rules/shell.md .claude/output-styles/terse.md \
  .claude/skills/kit/agents/helper.md .claude/skills/kit/skills/tool/SKILL.md; do
  new_sample
  printf '%s\n' --- 'paths: [' --- | put "${file}"
  run_checker
  check "invalid YAML in ${file}" "1: ${file}:" "${status}: $(grep -o '^[^:]*:' <<<"${faults}")"
done

new_sample
printf '%s\n' --- 'name: solo' '# No end' | put "${skill}"
expect_faults "frontmatter that is never closed" "${skill}:1: the frontmatter has no closing \"---\""

new_sample
printf '%s\n' --- 'only words' --- | put "${skill}"
expect_faults "frontmatter without fields" \
  "${skill}:1: the frontmatter is not a list of \"field: value\" lines"

new_sample
echo '# Solo' | put "${skill}"
echo '# Reader' | put .claude/agents/reader.md
expect_faults "a skill and an agent without frontmatter" \
  ".claude/agents/reader.md:1: has no frontmatter: the first line of this agent must be \"---\"
${skill}:1: has no frontmatter: the first line of this skill must be \"---\""

new_sample
echo '# Applies everywhere' | put .claude/rules/shell.md
echo '# Terse' | put .claude/output-styles/terse.md
expect_clean "a rule and an output style without frontmatter"

new_sample
printf '%s\r\n' --- 'name: solo' --- '# Solo' | put "${skill}"
expect_clean "Windows line endings"

new_sample
printf -- '---\nname: solo\ndescription: caf\xe9\n---\n' | put "${skill}"
expect_faults "a skill that is not UTF-8" \
  "${skill}: cannot be read: it is not UTF-8 text (invalid continuation byte at byte 31)"

new_sample
git -C "${sample}" add --all
rm "${sample}/${skill}"
status=0
output="$("${python}" "${repo}/scripts/check-config.py" "${sample}" 2>&1)" || status=$?
check "a tracked file that is missing" "1: ${skill}: cannot be read: No such file or directory" \
  "${status}: $(head -n 1 <<<"${output}")"

echo "--- Fields are known"

new_sample
printf '%s\n' --- 'name: solo' 'descripton: A skill.' --- | put "${skill}"
expect_faults "a misspelt field in a skill" \
  "${skill}:3: \"descripton\" is not a frontmatter field of a file of this kind (skill): see ${skills_page}"

# Each of these is a field of another kind of file.
while read -r file field; do
  new_sample
  printf '%s\n' --- "${field}: x" --- | put "${file}"
  run_checker
  check "${field} in ${file}" "1: ${file}:2: \"${field}\" is not a frontmatter field" \
    "${status}: $(grep -o '^.*is not a frontmatter field' <<<"${faults}")"
done <<'FIELDS'
.claude/skills/kit/skills/tool/SKILL.md maxTurns
.claude/agents/reader.md allowed-tools
.claude/skills/kit/agents/helper.md user-invocable
.claude/rules/shell.md description
.claude/output-styles/terse.md model
FIELDS

echo "--- Name matches"

new_sample
printf '%s\n' --- 'name: duo' 'description: A skill.' --- | put "${skill}"
expect_faults "a skill with another name" \
  "${skill}:2: the name \"duo\" does not match the folder name \"solo\""

new_sample
printf '%s\n' --- 'description: An agent.' 'name: writer' --- | put .claude/agents/reader.md
printf '%s\n' --- 'name: Terse' --- | put .claude/output-styles/terse.md
expect_faults "an agent and an output style with another name" \
  ".claude/agents/reader.md:3: the name \"writer\" does not match the file name \"reader\"
.claude/output-styles/terse.md:2: the name \"Terse\" does not match the file name \"terse\""

echo "--- Scripts are tested"

new_sample
put_script .githooks/sample-hook
put_script .claude/skills/solo/scripts/sample-tool.py
put_script tests/other-test.sh
echo 'a sample-tool.python, an old-sample-hook and a sample-hook-two' | put tests/notes.txt
expect_faults "two scripts that no test names, one without an extension" \
  ".claude/skills/solo/scripts/sample-tool.py: is a script without a test: no file in tests/ names \"sample-tool.py\"
.githooks/sample-hook: is a script without a test: no file in tests/ names \"sample-hook\""

printf '%s\n' '#!/usr/bin/env bash' '.githooks/sample-hook' | put tests/sample-hook-test.sh
chmod +x "${sample}/tests/sample-hook-test.sh"
echo 'Covers sample-tool.py.' | put tests/notes.txt
expect_clean "the same scripts once a test names each"

echo "--- Scripts can run"

new_sample
put_script tests/sample-test.sh
put_script .githooks/sample-hook
echo 'sample-hook' | put tests/notes.txt
chmod -x "${sample}/tests/sample-test.sh" "${sample}/.githooks/sample-hook"
expect_faults "a script and a test that are not executable" \
  ".githooks/sample-hook: is a script that is not executable in Git: run chmod +x .githooks/sample-hook and stage it
tests/sample-test.sh: is a script that is not executable in Git: run chmod +x tests/sample-test.sh and stage it"

chmod +x "${sample}/tests/sample-test.sh" "${sample}/.githooks/sample-hook"
expect_clean "the same scripts once they are executable"

echo "--- Running it"

status=0
output="$("${python}" "${repo}/scripts/check-config.py" "${HOME}" 2>&1)" || status=$?
check "a folder outside any repository: exit status" 2 "${status}"
check "a folder outside any repository: message" "check-config: cannot list the files that Git tracks" \
  "${output%%: fatal*}"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
