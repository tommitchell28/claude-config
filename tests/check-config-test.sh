#!/usr/bin/env bash
# Runs the config checker on throwaway repositories, each with a fault or a near miss.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: check-config-test.sh [-h|--help]

Checks which faults scripts/check-config.py names in a repository's frontmatter, hooks,
scripts and the paths in its skills, and that it stays silent about what is right.
Works in a temporary directory, which it removes. Prints one line per case and exits 1
if any fails. Requires git, jq, and uv for the pinned PyYAML.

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
  faults="$(sed '/^Paths in skills: /,$d' <<<"${output}")"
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

byte_order_mark=$'\xef\xbb\xbf'
new_sample
printf '%s\n' "${byte_order_mark}---" 'name: solo' --- | put "${skill}"
printf '%s\n' "${byte_order_mark}---" 'paths: a: b' --- | put .claude/rules/shell.md
expect_faults "a byte order mark before a good skill and a broken rule" \
  ".claude/rules/shell.md:2: the frontmatter is not valid YAML: mapping values are not allowed here"

new_sample
printf '%s\n' --- 'name: solo' 'description: One.' 'description: Two.' --- | put "${skill}"
expect_faults "a field given twice" "${skill}:4: the frontmatter has the field \"description\" twice"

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

echo "--- Hook paths exist"

settings=.claude/settings.json
plugin_hooks=.claude/skills/kit/hooks/hooks.json

# Writes a hook with this command, and these arguments as a JSON list where given.
put_hook() {
  local file="$1" command="$2" arguments="${3:-null}"
  jq -n --arg command "${command}" --argjson args "${arguments}" \
    '{hooks: {Stop: [{hooks: [{type: "command", command: $command} + if $args then {args: $args} else {} end]}]}}' |
    put "${file}"
}

# Expects no fault while the script is there, and the message that names it once it is gone.
expect_hook_checked() {
  local label="$1" file="$2" script="$3" line="$4"
  put_script "${script}"
  basename "${script}" | put tests/names.txt
  expect_clean "${label}, script there"
  git -C "${sample}" rm -q --cached "${script}"
  rm "${sample}/${script}"
  expect_faults "${label}, script gone" \
    "${file}:${line}: a command here uses ${script}, which is not in the repository. ${ignore_advice}"
}

ignore_advice="If a run makes it, add it to .gitignore"

hook=.claude/hooks/sample-hook.sh
# The variables are for Claude Code to expand, not this test.
# shellcheck disable=SC2016
spellings=(
  '$CLAUDE_PROJECT_DIR/.claude/hooks/sample-hook.sh'
  '${CLAUDE_PROJECT_DIR}/.claude/hooks/sample-hook.sh'
  '"$CLAUDE_PROJECT_DIR"/.claude/hooks/sample-hook.sh'
  '"${CLAUDE_PROJECT_DIR}/.claude/hooks/sample-hook.sh" --quiet'
  'cd "$CLAUDE_PROJECT_DIR" && .claude/hooks/sample-hook.sh; true'
  './.claude/hooks/sample-hook.sh'
  'bash .claude/hooks/sample-hook.sh >> "$CLAUDE_PROJECT_DIR/hook.log"'
  "bash -c '\"\$CLAUDE_PROJECT_DIR\"/.claude/hooks/sample-hook.sh --quiet'"
)
for spelling in "${spellings[@]}"; do
  new_sample
  put_hook "${settings}" "${spelling}"
  expect_hook_checked "${spelling}" "${settings}" "${hook}" 8
done

# Each stands before the path of a script that has no extension.
for before in 'exec ' 'bash ' 'timeout 5 ' 'FOO=1 ' 'if true; then ' $'true\n' '(cd /tmp) && '; do
  new_sample
  # shellcheck disable=SC2016
  put_hook "${settings}" "${before}"'"$CLAUDE_PROJECT_DIR"/.githooks/sample-hook'
  expect_hook_checked "no extension, after ${before@Q}" "${settings}" .githooks/sample-hook 8
done

new_sample
echo 'sample' | put scripts/other.txt
put_hook "${settings}" 'node scripts/sample-tool.js'
expect_hook_checked "a relative path to a script in JavaScript" "${settings}" scripts/sample-tool.js 8

new_sample
# shellcheck disable=SC2016
put_hook .claude/settings.local.json bash '["${CLAUDE_PROJECT_DIR}/.claude/hooks/sample-hook.sh", "--quiet"]'
expect_hook_checked "args in the local settings" .claude/settings.local.json "${hook}" 10

new_sample
# shellcheck disable=SC2016
put_hook "${plugin_hooks}" '${CLAUDE_PLUGIN_ROOT}/scripts/sample-tool.sh' '[]'
expect_hook_checked "a plugin's hook" "${plugin_hooks}" .claude/skills/kit/scripts/sample-tool.sh 8

new_sample
put_hook "${plugin_hooks}" './scripts/sample-tool.sh'
expect_clean "a plugin's hook that runs a script of the user's project"

new_sample
# shellcheck disable=SC2016
put "${settings}" <<<'{ "statusLine": { "type": "command", "command": "$CLAUDE_PROJECT_DIR/.claude/hooks/sample-hook.sh" } }'
expect_hook_checked "a status line" "${settings}" "${hook}" 1

# shellcheck disable=SC2016,SC2088
for command in '~/tools/outside.sh' '$HOME/.claude/hooks/outside.sh' /opt/outside.sh \
  ../other/outside.sh 'cd /opt/tool && ./outside.sh' 'cat "$CLAUDE_PROJECT_DIR"/scripts/*.sh' \
  'cd "$CLAUDE_PROJECT_DIR" && make lint' '"$CLAUDE_PROJECT_DIR"/node_modules/.bin/outside' \
  'echo done >> "$CLAUDE_PROJECT_DIR/hook.log"' 'jq . > "$CLAUDE_PROJECT_DIR/.cache/out.py"' \
  'jq . > ./out.py' 'curl example.com/install.sh' 'cat .claude/gone.md' \
  'mkdir -p "$CLAUDE_PROJECT_DIR/build"' 'rm -f "$CLAUDE_PROJECT_DIR/build/app.js"' \
  'test -f "$CLAUDE_PROJECT_DIR/local.sh"'; do
  new_sample
  printf '%s\n' node_modules/ build/ local.sh | put .gitignore
  put_hook "${settings}" "${command}"
  expect_clean "not a file of this repository: ${command}"
done

new_sample
# shellcheck disable=SC2016
put_hook "${settings}" '"$CLAUDE_PROJECT_DIR/.claude/hooks/sample-hook.sh'
expect_faults "a command with an open quote" \
  "${settings}:8: the shell could not read this hook command: No closing quotation: \"\$CLAUDE_PROJECT_DIR/${hook}"

new_sample
printf '%s\n' '{' '  "hooks" {}' '}' | put "${settings}"
run_checker
check "settings that are not valid JSON" "1: ${settings}:2: is not valid JSON" "${status}: ${faults%: *}"

echo "--- File paths exist"

solo=.claude/skills/solo
kit=.claude/skills/kit

# Prints what the checker tells the author to do about a path that is not there.
advice_for() {
  echo "Correct the path, or write <project>/$1 if it is in the user's own project"
}

# Writes a page that mentions a file. Expects no fault while the file is there, and the
# page, line and path named once it is gone, with its folder.
expect_path_checked() {
  local label="$1" page="$2" line="$3" mention="$4" target="$5" looked_in="$6"
  if [[ "${mention}" != '$'* ]]; then
    looked_in+=". $(advice_for "${mention%%#*}")"
  fi
  new_sample
  printf '%s\n' --- 'description: A page.' --- "${line}" | put "${page}"
  echo 'sample' | put "${target}"
  expect_clean "${label}, file there"
  rm "${sample}/${target}"
  expect_faults "${label}, file gone" \
    "${page}:4: mentions ${mention}: is not in the repository; looked in ${looked_in}"
}

root="the repository's root"
# shellcheck disable=SC2016
{
  expect_path_checked "a path from the skill" "${skill}" 'Read `references/guide.md`.' \
    references/guide.md "${solo}/references/guide.md" "${solo}, ${root}"
  expect_path_checked "a link from the file, with an anchor" "${solo}/references/page.md" \
    'See [the guide](guide.md#part-two).' guide.md#part-two "${solo}/references/guide.md" \
    "${solo}/references, ${solo}, ${root}"
  expect_path_checked "a link whose target is defined apart" "${solo}/references/page.md" \
    '[the guide]: guide.md' guide.md "${solo}/references/guide.md" \
    "${solo}/references, ${solo}, ${root}"
  expect_path_checked "a link to a name with spaces" "${solo}/references/page.md" \
    'See [the guide](<my guide.md>).' 'my guide.md' "${solo}/references/my guide.md" \
    "${solo}/references, ${solo}, ${root}"
  expect_path_checked "a path that goes up a folder" "${solo}/references/page.md" \
    'Read ../extra/guide.md.' ../extra/guide.md "${solo}/extra/guide.md" \
    "${solo}/references, ${solo}, ${root}"
  expect_path_checked "a path from the skill, in a file below it" "${solo}/templates/page.md" \
    'Read references/guide.md.' references/guide.md "${solo}/references/guide.md" \
    "${solo}/templates, ${solo}, ${root}"
  expect_path_checked "a path from the plugin" "${kit}/skills/tool/SKILL.md" \
    'Follow **procedures/steps.md**.' procedures/steps.md "${kit}/procedures/steps.md" \
    "${kit}/skills/tool, ${kit}, ${root}"
  expect_path_checked "a path from the root, in a command" "${skill}" \
    '   bash .claude/hooks/sample.json --quiet' .claude/hooks/sample.json \
    .claude/hooks/sample.json "${solo}, ${root}"
  expect_path_checked "another skill on the line" "${kit}/skills/tool/SKILL.md" \
    'The list is `references/list.md` in the `solo` skill.' references/list.md \
    "${solo}/references/list.md" "${kit}/skills/tool, ${kit}, ${solo}, ${root}"
  expect_path_checked "a plugin's skill on the line" "${skill}" \
    'The list is `references/list.md` in `kit:tool`.' references/list.md \
    "${kit}/references/list.md" "${solo}, ${kit}/skills/tool, ${kit}, ${root}"
  expect_path_checked "the skill's own folder" "${skill}" \
    'Run `"${CLAUDE_SKILL_DIR}"/scripts/data.json`.' '${CLAUDE_SKILL_DIR}/scripts/data.json' \
    "${solo}/scripts/data.json" "${solo}"
  expect_path_checked "the plugin's own folder" "${kit}/skills/tool/SKILL.md" \
    'Read `${CLAUDE_PLUGIN_ROOT}/procedures/steps.md`.' '${CLAUDE_PLUGIN_ROOT}/procedures/steps.md' \
    "${kit}/procedures/steps.md" "${kit}"
}

new_sample
# shellcheck disable=SC2016
printf '%s\n' --- 'description: A page.' --- 'DATA="${CLAUDE_SKILL_DIR}/scripts"' \
  'cat "$DATA/gone.json"' 'Read <DATA>/lost.json.' | put "${skill}"
echo '{}' | put "${solo}/scripts/there.json"
expect_faults "a variable that the skill sets from its folder" \
  "${skill}:5: mentions \$DATA/gone.json: is not in the repository; looked in ${solo}/scripts
${skill}:6: mentions <DATA>/lost.json: is not in the repository; looked in ${solo}/scripts"

new_sample
# shellcheck disable=SC2016
echo 'Read ${CLAUDE_PLUGIN_ROOT}/procedures/steps.md.' | put "${solo}/references/page.md"
expect_faults "the plugin's folder in a skill outside any plugin" \
  "${solo}/references/page.md:1: mentions \${CLAUDE_PLUGIN_ROOT}/procedures/steps.md: this file is not in a plugin, so CLAUDE_PLUGIN_ROOT has no folder"

new_sample
echo 'references/guide.md' | put "${solo}/references/page.md"
echo 'guide.md' | put "${solo}/.gitignore"
echo 'sample' | put "${solo}/references/guide.md"
expect_faults "a file that is there but not tracked" \
  "${solo}/references/page.md:1: mentions references/guide.md: ${solo}/references/guide.md is on disk but not tracked by Git"

# A workflow here must not make the workflow of a skill's example a broken path.
new_sample
echo 'on: push' | put .github/workflows/sample.yml
echo 'runs/' | put .gitignore
# shellcheck disable=SC2016,SC2088
printf '%s\n' \
  'references/<topic>.md' \
  '<project>/scripts/gone.sh' \
  '${CLAUDE_SKILL_DIR}/scripts/*.json' \
  'path/to/file.md' \
  'https://example.com/references/gone.md' \
  '[text](https://example.com/gone.md)' \
  '$RUN_DIR/references/gone.md' \
  '.github/workflows/gone.yml' \
  '.claude/settings.json' \
  '~/.claude/skills/gone.md' \
  'runs/references/gone.md' \
  'src/gone.md' \
  'gone.md' \
  'references/gone' | put "${solo}/references/page.md"
expect_clean "paths that are not files of this repository"
page="${solo}/references/page.md"
check "the same paths, listed with the reason" \
  "${page}:1: references/<topic>.md: a placeholder or a pattern
${page}:2: <project>/scripts/gone.sh: a variable or placeholder that no skill sets from its own folder
${page}:3: \${CLAUDE_SKILL_DIR}/scripts/*.json: a placeholder or a pattern
${page}:4: path/to/file.md: a placeholder or a pattern
${page}:5: https://example.com/references/gone.md: an address
${page}:6: https://example.com/gone.md: an address
${page}:7: \$RUN_DIR/references/gone.md: a variable or placeholder that no skill sets from its own folder
${page}:8: .github/workflows/gone.yml: a path that any project may have
${page}:9: .claude/settings.json: a path that any project may have
${page}:10: ~/.claude/skills/gone.md: outside any repository
${page}:11: runs/references/gone.md: a first folder that is not in this repository
${page}:12: src/gone.md: a first folder that is not in this repository
${page}:13: gone.md: a bare file name
${page}:14: references/gone: a folder, or no file extension" \
  "$("${python}" "${repo}/scripts/check-config.py" --list-skipped "${sample}")"
check "the same paths, counted" "Paths in skills: 0 looked up, 14 skipped (see --list-skipped)" \
  "$(grep '^Paths' <<<"${output}")"

new_sample
echo '.claude/plans/' | put .gitignore
echo 'Write .claude/plans/today.md.' | put "${solo}/references/page.md"
expect_clean "a file that a run makes, which Git ignores"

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

new_sample
for extension in bash py sh; do
  echo 'true' | put "tests/plain.${extension}"
done
echo 'true' | put tests/plain.txt
expect_faults "scripts without a shebang line, known by their extension" \
  "$(printf 'tests/plain.%s: is a script that is not executable in Git: run chmod +x tests/plain.%s and stage it\n' \
    bash bash py py sh sh)"

new_sample
put_script tests/sample-test.sh
ln -s tests/sample-test.sh "${sample}/link.sh"
expect_clean "a symlink to a script, which has no mode of its own"

echo "--- Running it"

new_sample
put_script sample-tool.sh
chmod -x "${sample}/sample-tool.sh"
printf '%s\n' --- 'name: duo' 'colour: red' --- 'Read references/gone.md.' | put "${skill}"
# shellcheck disable=SC2016
put_hook "${settings}" '$CLAUDE_PROJECT_DIR/.claude/hooks/gone.sh'
printf '%s\n' --- 'paths: a: b' --- | put .claude/rules/shell.md
expect_faults "a fault in every row, all reported in one run" \
  ".claude/rules/shell.md:2: the frontmatter is not valid YAML: mapping values are not allowed here
${settings}:8: a command here uses .claude/hooks/gone.sh, which is not in the repository. ${ignore_advice}
${skill}:2: the name \"duo\" does not match the folder name \"solo\"
${skill}:3: \"colour\" is not a frontmatter field of a file of this kind (skill): see ${skills_page}
${skill}:5: mentions references/gone.md: is not in the repository; looked in ${solo}, ${root}. $(advice_for references/gone.md)
sample-tool.sh: is a script that is not executable in Git: run chmod +x sample-tool.sh and stage it
sample-tool.sh: is a script without a test: no file in tests/ names \"sample-tool.sh\""
check "the count of them" "Faults: 7" "$(tail -n 1 <<<"${output}")"

status=0
output="$("${python}" -S "${repo}/scripts/check-config.py" "${sample}" 2>&1)" || status=$?
check "without PyYAML" \
  "2: check-config: PyYAML is missing. Run: uv run --locked python scripts/check-config.py" "${status}: ${output}"

status=0
output="$("${python}" "${repo}/scripts/check-config.py" "${HOME}" 2>&1)" || status=$?
check "a folder outside any repository: exit status" 2 "${status}"
check "a folder outside any repository: message" "check-config: cannot list the files that Git tracks" \
  "${output%%: fatal*}"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
