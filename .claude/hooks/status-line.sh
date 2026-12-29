#!/usr/bin/env bash
# Status line command: saves the usage limits for long runs to read, then hands
# Claude Code's JSON to the ccstatusline that setup.sh installed.

# No -e: a failure to save the usage must not stop the status line.
set -uo pipefail

show_help() {
  cat <<'HELP'
Usage: status-line.sh [-h|--help] < status.json

Reads Claude Code's status line JSON on stdin and prints the status line with
the ccstatusline in ~/.local/share/ccstatusline/, laid out by the
ccstatusline.json one folder above this script. If ccstatusline or node is
missing, prints a line saying to run setup.sh instead.

When the JSON has a 5-hour reset time, also saves four lines to
claude-usage-resets in ${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}, a missing value being
an empty line: the 5-hour then the 7-day reset time (Unix seconds), the 5-hour
then the 7-day percentage used. The file is left alone when it holds newer
figures, from a busier session: a later 5-hour reset, or the same reset with a
higher 5-hour percentage.

Example:
  echo '{"model":{"display_name":"Opus"}}' | status-line.sh
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help
  exit 0
fi

# The session itself cannot see its usage window: a long run reads this file to
# time a wake-up.
save_usage() {
  local usage saved=() usage_file="${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/claude-usage-resets"
  mapfile -t saved <"${usage_file}"
  # An idle session repeats old figures every minute, so newer saved ones are kept.
  mapfile -t usage < <(jq -r --arg saved_reset "${saved[0]:-}" --arg saved_used "${saved[2]:-}" '
    def number: tonumber? // null;
    ($saved_reset | number) as $saved_reset | ($saved_used | number) as $saved_used
    | .rate_limits
    | (.five_hour.resets_at | number) as $reset | (.five_hour.used_percentage | number) as $used
    | if $saved_reset and $reset and ($saved_reset > $reset
        or ($saved_reset == $reset and $saved_used and $used and $saved_used > $used))
      then empty
      else .five_hour.resets_at, .seven_day.resets_at,
        .five_hour.used_percentage, .seven_day.used_percentage
      end
    | . // ""' <<<"${input}")
  # mv would put the new file inside a folder of that name.
  [[ -n "${usage[0]:-}" && ! -d "${usage_file}" ]] || return 0
  # Sessions save at the same moment, so the file is replaced whole, by a rename.
  unsaved_file="$(mktemp "${usage_file}.XXXXXX")" || return 0
  printf '%s\n' "${usage[@]}" >"${unsaved_file}" && mv -f "${unsaved_file}" "${usage_file}" &&
    unsaved_file=""
}

unsaved_file=""
trap '[[ -z "${unsaved_file}" ]] || rm -f "${unsaved_file}" 2>/dev/null' EXIT

input="$(cat)"
save_usage 2>/dev/null

# Keep in step with ccstatusline_install in setup.sh.
ccstatusline="${HOME}/.local/share/ccstatusline/node_modules/ccstatusline/dist/ccstatusline.js"
if [[ ! -f "${ccstatusline}" ]] || ! command -v node >/dev/null 2>&1; then
  echo "No status line: ccstatusline or node is missing. Run setup.sh in claude-config."
  exit 0
fi

hooks_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
printf '%s\n' "${input}" | node "${ccstatusline}" --config "$(dirname "${hooks_dir}")/ccstatusline.json"
