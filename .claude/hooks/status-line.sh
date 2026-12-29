#!/usr/bin/env bash
# Status line command: saves the usage limits for long runs to read, then hands
# Claude Code's JSON to the ccstatusline that setup.sh installed.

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
then the 7-day percentage used.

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
  local usage
  mapfile -t usage < <(jq -r '.rate_limits
    | .five_hour.resets_at, .seven_day.resets_at,
      .five_hour.used_percentage, .seven_day.used_percentage
    | . // ""' <<<"${input}")
  [[ -n "${usage[0]:-}" ]] || return 0
  printf '%s\n' "${usage[@]}" >"${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/claude-usage-resets"
}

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
