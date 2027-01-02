#!/bin/bash
# Sync claude config from this repo to ~/.claude without deleting anything there,
# and install the pinned status line package.
set -euo pipefail

show_help() {
  cat <<'HELP'
Usage: setup.sh [--dry-run] [-h|--help]

Copies hooks/, skills/, rules/, output-styles/ and agents/ plus settings.json,
CLAUDE.md and ccstatusline.json (the status line's layout) from this repo's
.claude/ directory to ~/.claude/.

Also fetches the third-party skills named in third-party-skills.json (see
scripts/fetch-third-party-skills.sh --help) and deploys each source as a
plugin under ~/.claude/skills/<plugin>/, so its skills are listed as
<plugin>:<skill>. The latest upstream commit, or for an AWS Agent Toolkit
source the latest version of each skill, is fetched on every run, dry runs
included; the fetch writes only to the gitignored .third-party/ in this repo.
Where the skills came from, any skills in AWS's default set that the manifest
does not list, and the files that differ from the deployed copies are printed
before anything is written. If the fetch fails, the rest of the config is
deployed and the third-party skills already in ~/.claude/ are left alone.

Nothing in ~/.claude/ is ever deleted. Files under those directories that are
no longer in the repo or the manifest are reported so you can remove them by
hand; ~/.claude/skills/synced/ belongs to Claude Code and is never reported.

For settings.json, CLAUDE.md and ccstatusline.json a diff between the deployed
copy and the copy about to be written is printed first, so changes made on the
machine (through /config or /effort, say) are visible before they are
overwritten.

Also merges the repo-root .mcp.json's "mcpServers" into ~/.claude.json
(user-level MCP config), backing up that file to ~/.claude.json.bak first.

Installs the ccstatusline version pinned in this repo's ccstatusline/ to
~/.local/share/ccstatusline/ with npm ci --ignore-scripts, which refuses a
package that does not match the hash in the lock file. Skipped when that version
is already there. If npm is missing or the install fails, a warning is printed,
the version already installed is kept and the rest of the config is deployed.

Requires rsync; the MCP merge requires jq; ccstatusline requires Node.js with
npm; third-party skills require jq and perl, plus git for git sources and curl,
unzip and sha256sum for AWS Agent Toolkit sources.

Stops before writing anything if a destination path clashes with the repo
layout (a file or symlink where the repo has a directory, or the reverse), or
if third-party-skills.json is invalid (for example a plugin name that matches
a directory in .claude/skills/).

Warns if the repo's .claude/ contains directories not in the sync list
(plans/ and code-reviews/ are known repo-only directories).

Options:
  --dry-run    Change nothing in ~/.claude/ and install nothing. Show what would
               be copied, the diffs, the third-party skill changes, the
               ccstatusline version that would be installed, the orphan report
               and what the MCP merge would do.
  -h, --help   Show this help.

A real run asks for confirmation before it writes anything.

Examples:
  ./setup.sh --dry-run   # preview
  ./setup.sh             # sync config to ~/.claude/ and install ccstatusline
HELP
}

dry_run=false
for argument in "$@"; do
  case "${argument}" in
    -h | --help)
      show_help
      exit 0
      ;;
    --dry-run)
      dry_run=true
      ;;
    *)
      echo "Unknown argument: ${argument}" >&2
      echo "Run 'setup.sh --help' for usage." >&2
      exit 2
      ;;
  esac
done

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_claude="${repo_dir}/.claude"
dest_claude="${HOME}/.claude"

# Keep in step with the paths .claude/hooks/block-deployed-config-writes.sh protects.
sync_dirs=("hooks" "skills" "rules" "output-styles" "agents")
sync_files=("settings.json" "CLAUDE.md" "ccstatusline.json")
repo_only_dirs=("plans" "code-reviews")

# .mcp.json lives at the repo root (not in .claude/). Its "mcpServers" key is
# merged into ~/.claude.json, where Claude Code reads user-level MCP servers.
mcp_source="${repo_dir}/.mcp.json"
claude_json="${HOME}/.claude.json"

third_party_manifest="${repo_dir}/third-party-skills.json"
third_party_fetch="${repo_dir}/scripts/fetch-third-party-skills.sh"
third_party_skills="${repo_dir}/.third-party/skills"
# Keep in step with EXIT_INVALID_MANIFEST in scripts/fetch-third-party-skills.sh.
invalid_manifest_exit_code=65
# The staged copy is rebuilt on every run, so its timestamps always differ from
# the deployed copy; only a content comparison shows what upstream changed.
third_party_rsync_options=(--recursive --perms --checksum --itemize-changes)
# absent: there is no manifest. ready: fetched and staged for deploy.
# failed: the fetch failed, so deployed third-party skills are left alone.
third_party_state="absent"

ccstatusline_pin="${repo_dir}/ccstatusline"
ccstatusline_pin_files=("package.json" "package-lock.json")
# Keep in step with the path .claude/hooks/status-line.sh runs.
ccstatusline_install="${HOME}/.local/share/ccstatusline"
should_install_ccstatusline=false
# Holds new/, the copy being installed, and during the swap previous/, the old one.
ccstatusline_staging=""

work_dir="$(mktemp -d)"
trap 'rm -rf "${work_dir}"; discard_ccstatusline_staging' EXIT
# npm catches these signals and exits as if the install had failed, so without
# the traps an interrupted run would warn and carry on deploying.
trap 'exit 130' INT
trap 'exit 143' TERM

contains() {
  local wanted="$1"
  shift
  local candidate
  for candidate in "$@"; do
    [[ "${candidate}" == "${wanted}" ]] && return 0
  done
  return 1
}

warn_about_unsynced_dirs() {
  local entry name
  for entry in "${repo_claude}"/*/; do
    [[ -d "${entry}" ]] || continue
    name="$(basename "${entry}")"
    contains "${name}" "${sync_dirs[@]}" && continue
    contains "${name}" "${repo_only_dirs[@]}" && continue
    echo "WARNING: repo .claude/${name}/ exists but is not in the sync list — it will NOT be synced."
  done
}

# Claude Code sets $CLAUDE_PROJECT_DIR only per project, so hook paths written
# against it in the repo, with or without braces and quotes, must point at the
# home folder in the deployed copy. Its real path is written there, not $HOME,
# because a hook that uses "args" runs without a shell to expand a variable.
render_for_deploy() {
  local source="$1" rendered="$2" home_replacement
  # Escaped for the JSON string the path lands in, then for sed, but not for the shell:
  # an unquoted hook command does not run from a home folder named with shell characters.
  home_replacement="$(sed 's/[\\"]/\\&/g; s/[\\&#]/\\&/g' <<<"${HOME}")"
  # shellcheck disable=SC2016 # the literal variable names are what is rewritten
  sed -E 's#\$(CLAUDE_PROJECT_DIR|\{CLAUDE_PROJECT_DIR\})((\\")?/\.claude/hooks/)#'"${home_replacement}"'\2#g' \
    "${source}" >"${rendered}"
}

render_files() {
  local sync_file
  for sync_file in "${sync_files[@]}"; do
    [[ -f "${repo_claude}/${sync_file}" ]] || continue
    render_for_deploy "${repo_claude}/${sync_file}" "${work_dir}/${sync_file}"
  done
}

show_file_diffs() {
  local sync_file deployed
  for sync_file in "${sync_files[@]}"; do
    [[ -f "${work_dir}/${sync_file}" ]] || continue
    deployed="${dest_claude}/${sync_file}"
    echo "--- ${sync_file}: deployed copy vs copy to be written"
    if [[ ! -f "${deployed}" ]]; then
      echo "  (not deployed yet; the file will be created)"
    elif diff -u "${deployed}" "${work_dir}/${sync_file}"; then
      echo "  (no differences)"
    fi
    echo ""
  done
}

fetch_third_party_skills() {
  [[ -f "${third_party_manifest}" ]] || return 0
  echo "--- Third-party skills: fetching the sources in ${third_party_manifest}"
  local exit_code=0
  "${third_party_fetch}" || exit_code=$?
  if [[ "${exit_code}" -eq "${invalid_manifest_exit_code}" ]]; then
    echo "Fix ${third_party_manifest} and run again. Nothing was changed." >&2
    exit 1
  fi
  if [[ "${exit_code}" -eq 0 ]]; then
    third_party_state="ready"
  else
    third_party_state="failed"
    echo "WARNING: third-party skills were not fetched — skipping them." \
      "Those already in ${dest_claude}/skills/ are left as they are."
  fi
  echo ""
}

show_third_party_changes() {
  [[ "${third_party_state}" == "ready" ]] || return 0
  local target="${dest_claude}/skills"
  echo "--- Third-party skill files that differ from ${target}/"
  if [[ ! -d "${target}" ]]; then
    echo "  (destination does not exist; every file below would be created)"
    (cd "${third_party_skills}" && find . -type f | sort | sed 's|^\./|  |')
  else
    local changes
    changes="$(rsync "${third_party_rsync_options[@]}" --dry-run \
      "${third_party_skills}/" "${target}/")"
    echo "${changes:-  (no differences)}"
  fi
  echo ""
}

copy_third_party_skills() {
  [[ "${third_party_state}" == "ready" ]] || return 0
  local target="${dest_claude}/skills"
  echo "--- third-party skills -> ${target}/"
  mkdir -p "${target}"
  rsync "${third_party_rsync_options[@]}" "${third_party_skills}/" "${target}/"
  echo ""
}

pinned_ccstatusline_version() {
  sed -n 's/.*"ccstatusline": "\([^"]*\)".*/\1/p' "${ccstatusline_pin}/package.json"
}

holds_pinned_ccstatusline() {
  local folder="$1" pin_file
  for pin_file in "${ccstatusline_pin_files[@]}"; do
    cmp -s "${ccstatusline_pin}/${pin_file}" "${folder}/${pin_file}" || return 1
  done
  local package="${folder}/node_modules/ccstatusline"
  [[ -s "${package}/dist/ccstatusline.js" ]] &&
    grep -qsF "\"version\": \"$(pinned_ccstatusline_version)\"" "${package}/package.json"
}

plan_ccstatusline_install() {
  [[ -d "${ccstatusline_pin}" ]] || return 0
  local version
  version="$(pinned_ccstatusline_version)"
  echo "--- ccstatusline (the status line): ${ccstatusline_install}/"
  if holds_pinned_ccstatusline "${ccstatusline_install}"; then
    echo "  (the pinned version, ${version}, is already installed)"
  elif ! command -v npm >/dev/null 2>&1; then
    echo "WARNING: npm not found — skipping ccstatusline ${version}." \
      "Anything already in ${ccstatusline_install}/ is left as it is."
  else
    should_install_ccstatusline=true
    echo "  ccstatusline ${version} would be installed here with npm"
  fi
  echo ""
}

install_ccstatusline() {
  [[ "${should_install_ccstatusline}" == true ]] || return 0
  echo "--- ccstatusline $(pinned_ccstatusline_version) -> ${ccstatusline_install}/"
  if stage_ccstatusline && swap_in_staged_ccstatusline; then
    echo "  installed"
  else
    echo "WARNING: ccstatusline was not installed — carrying on with the rest of the deploy." \
      "Anything already in ${ccstatusline_install}/ is left as it is."
  fi
  discard_ccstatusline_staging
  echo ""
}

# npm ci deletes node_modules before it installs, so it never runs in the live
# folder. Staging beside that folder makes the swap a rename.
stage_ccstatusline() {
  local parent new pin_file
  parent="$(dirname "${ccstatusline_install}")"
  mkdir -p "${parent}" || return 1
  ccstatusline_staging="$(mktemp -d "${parent}/.ccstatusline-staging.XXXXXX")" || return 1
  new="${ccstatusline_staging}/new"
  mkdir "${new}" || return 1
  for pin_file in "${ccstatusline_pin_files[@]}"; do
    cp "${ccstatusline_pin}/${pin_file}" "${new}/" || return 1
  done
  (cd "${new}" && npm ci --ignore-scripts --no-audit --no-fund) || return 1
  holds_pinned_ccstatusline "${new}"
}

swap_in_staged_ccstatusline() {
  if [[ -e "${ccstatusline_install}" || -L "${ccstatusline_install}" ]]; then
    mv "${ccstatusline_install}" "${ccstatusline_staging}/previous" || return 1
  fi
  mv "${ccstatusline_staging}/new" "${ccstatusline_install}"
}

# Also runs on exit, so a run stopped between the two renames gets its working
# version back.
discard_ccstatusline_staging() {
  [[ -n "${ccstatusline_staging}" ]] || return 0
  local previous="${ccstatusline_staging}/previous"
  if [[ ! -e "${ccstatusline_install}" ]] && [[ -e "${previous}" || -L "${previous}" ]]; then
    if ! mv "${previous}" "${ccstatusline_install}"; then
      echo "WARNING: the previous ccstatusline could not be put back; it is in ${previous}." >&2
      return 0
    fi
  fi
  rm -rf "${ccstatusline_staging}" ||
    echo "WARNING: ${ccstatusline_staging} could not be removed; delete it by hand." >&2
  ccstatusline_staging=""
}

# rsync never gets --delete here: the destination holds content this repo does
# not own (skills/synced/ is managed by Claude Code).
copy_dirs() {
  local rsync_options=(-a --itemize-changes)
  if [[ "${dry_run}" == true ]]; then
    rsync_options+=(--dry-run)
  fi
  local sync_dir source
  for sync_dir in "${sync_dirs[@]}"; do
    source="${repo_claude}/${sync_dir}"
    [[ -d "${source}" ]] || continue
    echo "--- ${sync_dir}/ -> ${dest_claude}/${sync_dir}/"
    if [[ "${dry_run}" == true && ! -d "${dest_claude}/${sync_dir}" ]]; then
      echo "  (destination does not exist; every file below would be created)"
      (cd "${source}" && find . -type f | sort | sed 's|^\./|  |')
      continue
    fi
    mkdir -p "${dest_claude}/${sync_dir}"
    rsync "${rsync_options[@]}" "${source}/" "${dest_claude}/${sync_dir}/"
  done
  echo ""
}

copy_files() {
  local sync_file
  for sync_file in "${sync_files[@]}"; do
    [[ -f "${work_dir}/${sync_file}" ]] || continue
    cp "${work_dir}/${sync_file}" "${dest_claude}/${sync_file}"
    echo "'${repo_claude}/${sync_file}' -> '${dest_claude}/${sync_file}'"
  done
  echo ""
}

list_deployed_third_party_plugin_names() {
  local plugin_manifest plugin_name
  for plugin_manifest in "${dest_claude}"/skills/*/.claude-plugin/plugin.json; do
    [[ -f "${plugin_manifest}" ]] || continue
    plugin_name="$(basename "$(dirname "$(dirname "${plugin_manifest}")")")"
    [[ -d "${repo_claude}/skills/${plugin_name}" ]] || echo "${plugin_name}"
  done
}

report_orphans() {
  echo "--- Files under ${dest_claude} that are no longer in this repo"
  echo "    (reported only; nothing is deleted)"
  local found=false sync_dir source target path plugin_name
  local -a orphan_options orphan_sources
  for sync_dir in "${sync_dirs[@]}"; do
    source="${repo_claude}/${sync_dir}"
    target="${dest_claude}/${sync_dir}"
    [[ -d "${source}" && -d "${target}" ]] || continue
    orphan_options=(-a --dry-run --delete --itemize-changes)
    orphan_sources=("${source}/")
    if [[ "${sync_dir}" == "skills" ]]; then
      orphan_options+=(--exclude=/synced/)
      if [[ "${third_party_state}" == "ready" ]]; then
        orphan_sources+=("${third_party_skills}/")
      elif [[ "${third_party_state}" == "failed" ]]; then
        # Without a fetch there is nothing to compare these plugins against.
        while IFS= read -r plugin_name; do
          orphan_options+=("--exclude=/${plugin_name}/")
        done < <(list_deployed_third_party_plugin_names)
      fi
    fi
    while IFS= read -r path; do
      echo "  ${target}/${path}"
      found=true
    done < <(rsync "${orphan_options[@]}" "${orphan_sources[@]}" "${target}/" |
      sed -n 's/^\*deleting  *//p')
  done
  if [[ "${found}" == false ]]; then
    echo "  (none found)"
  fi
  echo ""
}

# ~/.claude.json is a large stateful file managed by Claude Code, so the repo's
# servers are merged into it rather than the file being replaced.
merge_mcp_servers() {
  [[ -f "${mcp_source}" ]] || return 0
  echo "--- MCP servers: ${mcp_source} -> ${claude_json}"
  if ! command -v jq >/dev/null 2>&1; then
    echo "WARNING: jq not found — skipping MCP sync into ${claude_json}."
    return 0
  fi

  local current="${work_dir}/claude.json.current"
  local merged="${work_dir}/claude.json.merged"
  if [[ -s "${claude_json}" ]]; then
    cp "${claude_json}" "${current}"
  else
    echo '{}' >"${current}"
  fi
  if ! jq -e '(.mcpServers // {}) | type == "object"' "${mcp_source}" >/dev/null 2>&1; then
    echo "WARNING: ${mcp_source} is not valid JSON with an mcpServers object — skipping MCP sync."
    return 0
  fi
  if ! jq -e 'type == "object" and ((.mcpServers // {}) | type == "object")' "${current}" >/dev/null 2>&1; then
    echo "WARNING: ${claude_json} is not a valid JSON object — skipping MCP sync and leaving it untouched."
    return 0
  fi
  jq --slurpfile mcp "${mcp_source}" \
    '.mcpServers = ((.mcpServers // {}) + ($mcp[0].mcpServers // {}))' \
    "${current}" >"${merged}"

  local server_names
  server_names="$(jq -r '(.mcpServers // {}) | keys | join(", ")' "${mcp_source}")"
  if [[ "$(jq -S . "${current}")" == "$(jq -S . "${merged}")" ]]; then
    echo "  mcpServers already up to date (${server_names}); nothing to merge."
    return 0
  fi
  if [[ "${dry_run}" == true ]]; then
    echo "  would merge mcpServers (${server_names}) into ${claude_json}, backing up any existing file to ${claude_json}.bak"
    return 0
  fi
  if [[ -f "${claude_json}" ]]; then
    cp "${claude_json}" "${claude_json}.bak"
    cp "${merged}" "${claude_json}"
    echo "  merged mcpServers (${server_names}); backup: ${claude_json}.bak"
  else
    (umask 077 && cp "${merged}" "${claude_json}")
    echo "  created ${claude_json} with mcpServers (${server_names})"
  fi
}

# rsync replaces a destination file or symlink that sits where the repo has a
# directory (and the reverse), which would delete content this repo does not
# own. Such clashes stop the run before anything is written.
list_tree_type_conflicts() {
  local source="$1" target="$2"
  local relative
  [[ -d "${source}" ]] || return 0
  while IFS= read -r -d '' relative; do
    relative="${relative#.}"
    # A symlinked top-level directory is followed by rsync, not replaced.
    if [[ -n "${relative}" && -L "${target}${relative}" ]] ||
      [[ -e "${target}${relative}" && ! -d "${target}${relative}" ]]; then
      echo "  ${target}${relative} (${source}${relative} is a directory)"
    fi
  done < <(cd "${source}" && find . -type d -print0)
  while IFS= read -r -d '' relative; do
    relative="${relative#.}"
    if [[ -L "${target}${relative}" ]]; then
      echo "  ${target}${relative} (a symlink; ${source}${relative} is a file)"
    elif [[ -d "${target}${relative}" ]]; then
      echo "  ${target}${relative} (${source}${relative} is a file)"
    fi
  done < <(cd "${source}" && find . -type f -print0)
}

list_type_conflicts() {
  local sync_dir
  for sync_dir in "${sync_dirs[@]}"; do
    list_tree_type_conflicts "${repo_claude}/${sync_dir}" "${dest_claude}/${sync_dir}"
  done
  if [[ "${third_party_state}" == "ready" ]]; then
    list_tree_type_conflicts "${third_party_skills}" "${dest_claude}/skills"
  fi
  local sync_file
  for sync_file in "${sync_files[@]}"; do
    if [[ -f "${repo_claude}/${sync_file}" && -d "${dest_claude}/${sync_file}" ]]; then
      echo "  ${dest_claude}/${sync_file} (the repo has a file here)"
    fi
  done
  if [[ -e "${dest_claude}" && ! -d "${dest_claude}" ]]; then
    echo "  ${dest_claude} (must be a directory)"
  fi
}

abort_on_type_conflicts() {
  local conflicts
  conflicts="$(list_type_conflicts)"
  [[ -n "${conflicts}" ]] || return 0
  echo "Error: these destination paths clash with the repo layout; deploying would replace them." >&2
  echo "${conflicts}" >&2
  echo "Move them out of the way and run again. Nothing was changed." >&2
  exit 1
}

confirm_or_abort() {
  local answer="" targets="${dest_claude} and ${claude_json}"
  if [[ "${should_install_ccstatusline}" == true ]]; then
    targets="${dest_claude}, ${claude_json} and ${ccstatusline_install}"
  fi
  # read -p shows its prompt only on a terminal, which would hide it from a log.
  printf 'Write these changes to %s? [y/N] ' "${targets}" >&2
  read -r answer || true
  if [[ "${answer}" != [yY] ]]; then
    echo "Aborted."
    exit 1
  fi
  echo ""
}

if [[ ! -d "${repo_claude}" ]]; then
  echo "Error: ${repo_claude} not found." >&2
  exit 1
fi
if ! command -v rsync >/dev/null 2>&1; then
  echo "Error: rsync is required." >&2
  exit 1
fi

warn_about_unsynced_dirs
fetch_third_party_skills
abort_on_type_conflicts
render_files
show_file_diffs
show_third_party_changes
plan_ccstatusline_install

if [[ "${dry_run}" == true ]]; then
  echo "Dry run: nothing will be changed."
  echo ""
  copy_dirs
  report_orphans
  merge_mcp_servers
  echo ""
  echo "Dry run complete; nothing was changed."
  exit 0
fi

confirm_or_abort
mkdir -p "${dest_claude}"
install_ccstatusline
copy_dirs
copy_third_party_skills
copy_files
report_orphans
merge_mcp_servers
echo ""
echo "Sync complete."
