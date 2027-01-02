#!/usr/bin/env bash
# Runs the dependency audit's discovery script on throwaway folders that hold secret files.

set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: discover-test.sh [-h|--help]

Checks the revision, status and file list that
.claude/skills/audit-dependency-versions/scripts/discover.sh prints for a git
repository and for a plain folder, that no secret or Terraform state file is in
either list, and what it refuses. Works in a temporary directory, which it removes.
Prints one line per case and exits 1 if any fails. Requires git.

Example:
  tests/discover-test.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

discover="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.claude/skills/audit-dependency-versions/scripts/discover.sh"
work="$(realpath "$(mktemp -d)")"
trap 'rm -rf "${work}"' EXIT

# A developer's own git ignore file could hide a secret file that the script fails to.
export HOME="${work}/home" GIT_CONFIG_NOSYSTEM=1
unset XDG_CONFIG_HOME GIT_CONFIG_GLOBAL
# A git hook running this test, or a temporary directory inside a repository, would
# otherwise make the plain folder look like part of one.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export GIT_CEILING_DIRECTORIES="${work}"

secret_files=(
  .env
  "sub dir/.env"
  .env.production
  secrets/key.txt
  "sub dir/secrets/deep/key.txt"
  .terraform/providers.json
  "sub dir/.terraform/providers.json"
  terraform.tfstate
  "sub dir/terraform.tfstate.backup"
  production.tfvars
  "sub dir/production.tfvars.json"
)

make_files() {
  local folder="$1" file
  for file in "${secret_files[@]}" package.json "sub dir/go.mod" docs/secrets.md \
    build/output.js node_modules/dependency/package.json; do
    mkdir -p "$(dirname "${folder}/${file}")"
    echo "sample" >"${folder}/${file}"
  done
  printf '%s\n' build/ node_modules/ >"${folder}/.gitignore"
  ln -s package.json "${folder}/link.json"
}

repository="${work}/repository"
plain="${work}/plain folder"
mkdir "${HOME}" "${plain}"
git init -q -b main "${repository}"
make_files "${repository}"
make_files "${plain}"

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

# Leaves the script's stdout, stderr and exit status behind.
run_discover() {
  status=0
  output="$("${discover}" "$@" 2>"${work}/stderr")" || status=$?
  errors="$(<"${work}/stderr")"
}

value_of() {
  sed -n "s/^$1: //p" <<<"${output}"
}

listed_files() {
  sed '1,/^Files (/d' <<<"${output}"
}

files_in_repository='.gitignore
docs/secrets.md
package.json
sub\ dir/go.mod'

run_discover "${repository}"
check "untracked files: exit status" 0 "${status}"
check "untracked files: directory" "${repository}" "$(value_of Directory)"
check "untracked files: audit date" "YYYY-MM-DD" "$(value_of 'Audit date (UTC)' | sed -E 's/^[0-9]{4}(-[0-9]{2}){2}$/YYYY-MM-DD/')"
check "untracked files: revision" unborn "$(value_of Revision)"
check "untracked files: working tree" "changed (check individual files before citing a commit)" \
  "$(value_of 'Working tree')"
check "untracked files: no secret, ignored or linked file listed" "${files_in_repository}" "$(listed_files)"

git -C "${repository}" add .
git -C "${repository}" -c user.name=test -c user.email=test@example.com commit -qm init
check "committed files: the secret files are committed" "${#secret_files[@]}" \
  "$(git -C "${repository}" ls-files -- "${secret_files[@]}" | wc -l | tr -d ' ')"
run_discover "${repository}"
check "committed files: revision" "$(git -C "${repository}" rev-parse HEAD)" "$(value_of Revision)"
check "committed files: working tree" clean "$(value_of 'Working tree')"
check "committed files: no secret, ignored or linked file listed" "${files_in_repository}" "$(listed_files)"

cd "${plain}"
run_discover
check "plain folder, no argument: exit status" 0 "${status}"
check "plain folder, no argument: directory" "${plain}" "$(value_of Directory)"
check "plain folder, no argument: revision" unavailable "$(value_of Revision)"
check "plain folder, no argument: no secret, dependency or linked file listed" '.gitignore
build/output.js
docs/secrets.md
package.json
sub\ dir/go.mod' "$(listed_files)"

run_discover "${repository}" "${plain}"
check "two folders: exit status" 2 "${status}"
check "two folders: usage on stderr" "Usage: discover.sh [-h|--help] [repository-directory]" "$(head -n 1 <<<"${errors}")"
check "two folders: nothing on stdout" "" "${output}"
run_discover "${work}/missing"
check "missing folder: exit status" 1 "${status}"
check "missing folder: nothing on stdout" "" "${output}"

echo "Failures: ${failures}"
[[ "${failures}" -eq 0 ]]
