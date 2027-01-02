#!/usr/bin/env bash
# Runs the reference checker on a throwaway repository whose skills were renamed, moved and deleted.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: check-references-test.sh [-h|--help]

Checks which references to skills scripts/check-references.py names as faults, and that
it stays silent about those that resolve and about text that only looks like one. Works in
a temporary directory, which it removes. Prints one line per case and exits 1 if any
fails. Requires git and python3.

Example:
  tests/check-references-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

# Set when a git hook runs this test, and would point its git commands at the real repository.
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(realpath "$(mktemp -d)")"
trap 'rm -rf "${work}"' EXIT
export HOME="${work}/home" GIT_CONFIG_GLOBAL="${work}/gitconfig" GIT_CONFIG_NOSYSTEM=1
mkdir "${HOME}"
git config --global user.name test
git config --global user.email test@example.com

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

put_skill() {
  printf '%s\n' --- 'description: A skill.' --- "# $2" | put "$1/SKILL.md"
}

commit_all() {
  git -C "${sample}" add --all
  git -C "${sample}" commit -q -m "$1"
}

move_skill() {
  mkdir -p "$(dirname "${sample}/$2")"
  git -C "${sample}" mv "$1" "$2"
}

skills=.claude/skills

# Has one skill that was renamed, two that moved into a plugin and two that were deleted, one
# of them in a plugin. A plugin now has the name that one of the moved skills had.
build_history() {
  sample="${work}/with-history"
  git init -q -b main "${sample}"
  put_skill "${skills}/old-name" "Old Name"
  put_skill "${skills}/sending-invoices" "Sending Invoices"
  put_skill "${skills}/invoice" "Invoice"
  put_skill "${skills}/gone-skill" "Gone Skill"
  echo '{ "name": "invoice" }' | put "${skills}/invoice-plugin/.claude-plugin/plugin.json"
  put_skill "${skills}/invoice-plugin/skills/void" "Void"
  put third-party-skills.json <<'MANIFEST'
{
  "sources": [
    { "plugin": "vendor", "skills": ["skills/misc/paint", "sketch"] }
  ]
}
MANIFEST
  commit_all "feat: add the skills"
  move_skill "${skills}/old-name" "${skills}/new-name"
  commit_all "refactor: rename a skill"
  move_skill "${skills}/invoice" "${skills}/invoice-plugin/skills/list"
  commit_all "refactor: move a skill into the plugin"
  move_skill "${skills}/invoice-plugin" "${skills}/invoice"
  move_skill "${skills}/sending-invoices" "${skills}/invoice/skills/send"
  commit_all "refactor: move another and rename the plugin"
  git -C "${sample}" rm -q -r "${skills}/gone-skill" "${skills}/invoice/skills/void"
  commit_all "feat: delete two skills"
}

new_sample() {
  sample="${work}/sample"
  rm -rf "${sample}"
  cp -R "${work}/with-history" "${sample}"
}

# Leaves the checker's output and its exit status behind.
run_checker() {
  local folder="${1:-${sample}}"
  status=0
  output="$("${repo}/scripts/check-references.py" "${folder}" 2>&1)" || status=$?
}

print_faults() {
  sed '/^References to skills: /,$d' <<<"${output}"
}

expect_clean() {
  git -C "${sample}" add --all
  run_checker
  check "$1" "0: " "${status}: $(print_faults)"
}

expect_faults() {
  local label="$1" expected="$2"
  git -C "${sample}" add --all
  run_checker
  check "${label}" "1: ${expected}" "${status}: $(print_faults)"
}

# Checks a page with one line of text, which has no fault.
expect_silent() {
  new_sample
  printf '%s\n' "$1" | put page.md
  expect_clean "no fault: $1"
}

# Checks a page that has this text on its second line, with the message that it gets.
expect_reported() {
  new_sample
  printf '%s\n' '# Page' "$1" | put page.md
  expect_faults "fault: $1" "page.md:2: $2"
}

unknown() {
  echo "the skill \"$1\" is unknown: the plugin \"${1%%:*}\" has no such skill that Git tracks. Correct the name"
}

unknown_third_party() {
  echo "the skill \"$1\" is not in third-party-skills.json: correct the name, or add the skill there"
}

retired() {
  echo "\"$1\" is no longer a skill: write the name of the one that replaced it, or remove this one"
}

build_history
new_sample
expect_clean "a repository with no reference"
check "the counts of it" $'References to skills: 0 as plugin:skill, 0 to a heading. Retired names looked for: 6\nFaults: 0' \
  "${output}"

# The backticks below are Markdown, not commands.
# shellcheck disable=SC2016
{
  echo "--- Unknown plugin:skill"

  expect_silent 'Load `invoice:send`, then run /invoice:list. See invoice:send.'
  expect_reported 'Load `invoice:sned`.' "$(unknown invoice:sned)"
  expect_reported 'Run `/invoice:sned <number>`.' "$(unknown invoice:sned)"
  expect_reported '/invoice:sned' "$(unknown invoice:sned)"
  expect_reported 'invoice:sned: sends it' "$(unknown invoice:sned)"
  expect_reported 'Load `invoice:send-all`.' "$(unknown invoice:send-all)"
  expect_reported 'Load `invoice:new-name`.' "$(unknown invoice:new-name)"
  expect_silent 'Load `vendor:paint` and `vendor:sketch`.'
  expect_reported 'Load `vendor:pant`.' "$(unknown_third_party vendor:pant)"
  expect_reported 'Load `vendor:misc`.' "$(unknown_third_party vendor:misc)"
  for lookalike in 'Load `other:sned`.' 'Load `my-invoice:sned`.' 'Use arn:invoice:sned.' \
    'Open docs/invoice:sned.' 'Open ~/invoice:sned.' 'Open invoice:sned/page.' 'Open invoice:sned.md.' \
    'Listen on invoice:8080.' 'Read invoice:SourceId.' 'An invoice: sned.' 'Load `invoice:<skill>`.'; do
    expect_silent "${lookalike}"
  done

  echo "--- Retired names"

  expect_silent 'Load `new-name`, then run /new-name.'
  for reference in 'Load `old-name`.' 'Load old-name.' 'Run /old-name.' 'Run `/old-name <file>`.' \
    '/old-name' '**/old-name**' '(use old-name)' '"/old-name"' '- old-name: renames it'; do
    expect_reported "${reference}" "$(retired old-name)"
  done
  expect_reported 'Load `sending-invoices`.' "$(retired sending-invoices)"
  expect_reported 'Load `gone-skill`.' "$(retired gone-skill)"
  expect_reported 'Load `invoice:void`.' "$(retired invoice:void)"
  expect_reported 'Run /invoice-plugin:list.' "$(retired invoice-plugin:list)"
  for lookalike in 'A very-old-name.' 'An old-name-list.' 'An old-names.' 'An old-name_list.' 'my_old-name' \
    'Load `other:old-name`.' 'Load `old-name:other`.' 'Read skills/old-name/SKILL.md.' 'Open ~/old-name.' \
    'Open skills/old-name.' 'Open /old-name/SKILL.md.' 'Open old-name/SKILL.md.' 'Open ./old-name.' 'Open .old-name.' \
    'Open old-name.md.' 'Open ${ROOT}/old-name.' 'Open <project>/old-name.' 'Open https://old-name.' \
    'Open file:/old-name, @/old-name, $(pwd)/old-name or tmp-/old-name.' 'See [it](#old-name).' 'Pass --old-name.' 'The `invoice` plugin, or /invoice.'; do
    expect_silent "${lookalike}"
  done

  echo "--- Missing headings"

  # Adds headings to a skill, and things that only look like one.
  put_headings() {
    printf '%s\n' --- 'description: A skill.' --- '# Title' '## Reporting' '### Closed One ###' \
      '```bash' '# In a Fence' '~~~' '# After the Wrong Fence' '```' '#Without a Space' \
      '````' '```' '# In a Longer Fence' '```` text' '# After Marks With Text' '````' '   ~~~ text' '# In Tildes' '   ~~~' \
      '```inline```' '## Last One' 'Plain Text' | put "$1/SKILL.md"
  }

  new_sample
  put_headings "${skills}/new-name"
  put_headings "${skills}/invoice/skills/send"
  printf '%s\n' 'See `new-name`, "Reporting", or `new-name`, "Title".' 'See `invoice:send`, "Closed One".' \
    'See `/new-name`, "Last One", and `new-name`,' '"Reporting".' | put page.md
  expect_clean "headings that are there"
  check "the count of them" "References to skills: 1 as plugin:skill, 5 to a heading." \
    "$(grep -o '^References.*heading\.' <<<"${output}")"

  for heading in 'Gone' 'reporting' 'Report' 'In a Fence' 'After the Wrong Fence' 'Without a Space' \
    'In a Longer Fence' 'After Marks With Text' 'In Tildes' 'Plain Text'; do
    for skill in new-name invoice:send; do
      skill_file="${skills}/new-name/SKILL.md"
      [[ "${skill}" == new-name ]] || skill_file="${skills}/invoice/skills/send/SKILL.md"
      new_sample
      put_headings "$(dirname "${skill_file}")"
      printf '%s\n' '# Page' '' "See \`${skill}\`, \"${heading}\"." | put page.md
      expect_faults "fault: \`${skill}\`, \"${heading}\"" "page.md:3: ${skill_file} has no heading \"${heading}\""
    done
  done

  for lookalike in 'See `vendor:paint`, "Gone".' 'See `other-name`, "Gone".' 'See `docs/new-name`, "Gone".' \
    'See new-name, "Gone".' 'See `new-name` and "Gone".'; do
    expect_silent "${lookalike}"
  done
}

echo "--- Which files count"

for file in page.md .claude/hooks/hook.py .claude/settings.json without-extension docs/tests/page.md; do
  new_sample
  printf '%s\n' 'first' 'second' 'Load old-name.' | put "${file}"
  expect_faults "a reference in ${file}" "${file}:3: $(retired old-name)"
done

new_sample
for file in tests/some-test.sh .claude/plans/plan.md; do
  # shellcheck disable=SC2016
  printf '%s\n' 'Load old-name and invoice:sned.' 'See `new-name`, "Gone".' | put "${file}"
done
expect_clean "every fault in tests/ and .claude/plans/"

new_sample
echo 'Load old-name.' | put $'caf\xe9.md'
expect_faults "a file whose name is not UTF-8" $'caf\xe9.md:1: '"$(retired old-name)"

new_sample
echo 'ignored.md' | put .gitignore
echo 'Load old-name.' | put ignored.md
expect_clean "a file that Git does not track"

new_sample
printf 'Load old-name, caf\xe9.\n' | put latin.txt
printf '\x89PNG\x00\xff old-name\n' | put image.png
ln -s "${work}/outside.md" "${sample}/link.md"
echo 'Load old-name.' >"${work}/outside.md"
ln -s nowhere "${sample}/broken-link.md"
git init -q -b main "${sample}/module"
echo 'Load old-name.' | put module/page.md
git -C "${sample}/module" add .
git -C "${sample}/module" commit -q -m "feat: start"
git -C "${sample}" add --no-warn-embedded-repo module
expect_clean "files that are not UTF-8, symlinks and a submodule"
check "the submodule is one" 160000 "$(git -C "${sample}" ls-files --stage module | cut -d ' ' -f 1)"

new_sample
echo 'Load old-name.' | put page.md
git -C "${sample}" add page.md
rm "${sample}/page.md"
run_checker
check "a tracked file that is missing from disk" "0: " "${status}: $(print_faults)"

echo "--- Which skills are there now"

new_sample
echo 'Load new-name and invoice:send.' | put page.md
git -C "${sample}" add page.md
rm "${sample}/${skills}/new-name/SKILL.md" "${sample}/${skills}/invoice/skills/send/SKILL.md"
run_checker
check "skills that are tracked but not on disk" "1: page.md:1: $(retired invoice:send)
page.md:1: $(retired new-name)" "${status}: $(print_faults)"

new_sample
echo 'Load new-name.' | put page.md
git -C "${sample}" add page.md
git -C "${sample}" rm -q --cached "${skills}/new-name/SKILL.md"
run_checker
check "a skill that is on disk but not tracked" "1: page.md:1: $(retired new-name)" "${status}: $(print_faults)"

new_sample
echo 'Load old-name.' | put page.md
put_skill "${skills}/old-name" "Old Name"
expect_clean "a retired name that is a skill again"

new_sample
echo 'Load invoice:void. The gone-skill plugin has gone-skill:tool.' | put page.md
put third-party-skills.json <<'MANIFEST'
{ "sources": [{ "plugin": "invoice", "skills": ["void"] }, { "plugin": "gone-skill", "skills": ["tool"] }] }
MANIFEST
expect_clean "retired names that are a third-party skill and plugin now"

new_sample
git -C "${sample}" switch -q -c other
put_skill "${skills}/branch-skill" "Branch Skill"
commit_all "feat: add a skill"
git -C "${sample}" rm -q -r "${skills}/branch-skill"
commit_all "feat: delete it"
git -C "${sample}" switch -q main
echo 'Load branch-skill.' | put page.md
expect_clean "a name that only another branch has retired"
commit_all "docs: add a page"
git -C "${sample}" merge -q other
expect_faults "the same name, once that branch is merged" "page.md:1: $(retired branch-skill)"

new_sample
git -C "${sample}" switch -q -c other
git -C "${sample}" commit -q --allow-empty -m "chore: do nothing"
git -C "${sample}" switch -q main
git -C "${sample}" merge -q --no-ff --no-commit other 2>/dev/null
put_skill "${skills}/merge-skill" "Merge Skill"
commit_all "chore: merge, and add a skill"
move_skill "${skills}/merge-skill" "${skills}/other-skill"
commit_all "refactor: rename the skill"
echo 'Load merge-skill.' | put page.md
expect_faults "a renamed skill that a merge commit had added" "page.md:1: $(retired merge-skill)"

new_sample
git -C "${sample}" rm -q third-party-skills.json
echo 'Load vendor:pant.' | put page.md
expect_clean "no list of third-party skills"

echo "--- Running it"

new_sample
# shellcheck disable=SC2016
printf '%s\n' 'Load gone-skill and /old-name.' 'Load `invoice:sned`.' 'See `new-name`, "Gone".' | put page.md
echo 'Load old-name, or old-name.' | put docs/page.md
expect_faults "every kind of fault, all reported in one run" \
  "docs/page.md:1: $(retired old-name)
page.md:1: $(retired gone-skill)
page.md:1: $(retired old-name)
page.md:2: $(unknown invoice:sned)
page.md:3: ${skills}/new-name/SKILL.md has no heading \"Gone\""
check "the count of them" "Faults: 5" "$(tail -n 1 <<<"${output}")"

run_checker "${sample}/docs"
check "a folder inside the repository checks all of it" "1: Faults: 5" "${status}: $(tail -n 1 <<<"${output}")"

git clone -q --depth 1 "file://${sample}" "${work}/shallow"
sample="${work}/shallow"
run_checker
check "a shallow clone" "2: check-references: cannot check: this is a shallow clone, without the history that holds \
the retired names. Run git fetch --unshallow, or set fetch-depth: 0 on the checkout step of a workflow" \
  "${status}: ${output}"
git -C "${sample}" fetch -q --unshallow
expect_clean "the same clone, once it has the history"

for manifest in '{ "sources": [' '{ "sources": [{}] }' '[]' $'{ "sources": [], "note": "caf\xe9" }'; do
  new_sample
  echo "${manifest}" | put third-party-skills.json
  run_checker
  check "a broken list of third-party skills: ${manifest}" \
    "2: check-references: cannot check: third-party-skills.json cannot be read" "${status}: ${output%: *Error*}"
done

run_checker "${HOME}"
check "a folder outside any repository" "2: check-references: cannot check: fatal: not a git repository" \
  "${status}: ${output%% (*}"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
