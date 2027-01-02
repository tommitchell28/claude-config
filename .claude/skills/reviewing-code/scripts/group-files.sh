#!/usr/bin/env bash
# Pack the files under review into groups small enough for one lens agent each, keeping
# neighbouring paths together, and write one group file per group.
set -euo pipefail

readonly MAX_GROUP_LINES=2000
readonly MAX_GROUP_FILES=40

# Shared state: options from parse_args, caps from pack_within_max_groups, work files from
# main. The helpers below read these.
max_groups="" prefix="g" root="." group_dir="" list_file="-"
line_cap="" file_cap="" is_enlarged="no"
work="" measured_file="" packed_file="" duplicates_file=""

usage() {
  cat <<'USAGE'
Usage: group-files.sh [--max-groups <n>] [--prefix <letters>] [--root <dir>] <group-dir> [<list-file>]

Reads a list of files from <list-file>, or stdin when it is absent or "-", and packs them in
path order into groups of at most 2,000 lines and 40 files. A file over 2,000 lines gets a
group of its own. Every file lands in exactly one group.

Input lines, mixed freely:
  SHARD<TAB><repo path><TAB><shard path>   shard-context.sh's manifest; counts the shard's lines
  FILE<TAB><repo path>                     its file-set manifest; counts the whole file
  <repo path>                              a source file given by hand; counts the whole file
  HEADER=...                               ignored, so the manifest can be piped in whole
Feed only some of the lines (for example the documents, for the docs lens) to group those alone.

Writes <group-dir>/<prefix>01.txt, <prefix>02.txt ..., one line per file:
  <repo path><TAB><path to read><TAB><lines>
Earlier <prefix>NN.txt files in <group-dir> are removed first.

Options:
  --max-groups <n>   When the caps would make more than <n> groups, raise both caps in steps
                     of a quarter until the count fits, and report ENLARGED=yes.
  --prefix <letters> Group ID prefix, lowercase letters; default g. Use d for the docs lens.
  --root <dir>       Directory that plain repo paths are relative to; default the current
                     one. The path to read is <dir>/<repo path>.

Prints:
  GROUP_DIR=<group-dir>
  GROUPS=<n>  FILES=<n>  LINES=<total>
  LINE_CAP=<lines per group used>  FILE_CAP=<files per group used>
  ENLARGED=<no | yes>
  GROUP<TAB><id><TAB><files><TAB><lines><TAB><group file>        one per group
  OVERSIZED<TAB><repo path><TAB><lines>                         one per file over LINE_CAP
  DUPLICATE<TAB><repo path>                                     listed twice; kept once

Exit status: 0 done, 1 a listed file cannot be read, 2 usage error.

Examples:
  shard-context.sh "$CONTEXT_FILE" "$SHARD_DIR" | group-files.sh --max-groups 40 "$STAGING_RAW/groups"
  printf '%s\n' README.md docs/setup.md | group-files.sh --prefix d "$STAGING_RAW/groups"
USAGE
}

fail() {
  echo "Error: $*" >&2
  exit 1
}

fail_with_usage() {
  echo "Error: $*" >&2
  usage >&2
  exit 2
}

parse_args() {
  local positionals=()
  while [ $# -gt 0 ]; do
    case "$1" in
      -h | --help)
        usage
        exit 0
        ;;
      --max-groups | --prefix | --root)
        [ $# -ge 2 ] || fail_with_usage "$1 needs a value"
        case "$1" in
          --max-groups) max_groups="$2" ;;
          --prefix) prefix="$2" ;;
          --root) root="$2" ;;
        esac
        shift 2
        ;;
      -?*) fail_with_usage "unknown option '$1'" ;;
      *)
        positionals+=("$1")
        shift
        ;;
    esac
  done
  [ ${#positionals[@]} -ge 1 ] || fail_with_usage "missing <group-dir>"
  [ ${#positionals[@]} -le 2 ] || fail_with_usage "expected <group-dir> [<list-file>]"
  group_dir="${positionals[0]}"
  [ ${#positionals[@]} -lt 2 ] || list_file="${positionals[1]}"
  [[ -z "$max_groups" || "$max_groups" =~ ^[1-9][0-9]*$ ]] || fail_with_usage "--max-groups needs a whole number above 0"
  [[ "$prefix" =~ ^[a-z]+$ ]] || fail_with_usage "--prefix needs lowercase letters"
  [ "$list_file" = "-" ] || [ -f "$list_file" ] || fail_with_usage "list file not found: $list_file"
}

# Prints <repo path>TAB<path to read> per input line, in input order.
read_targets() {
  local line repo_path read_path
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      '' | HEADER=*) continue ;;
      SHARD$'\t'*)
        repo_path="$(printf '%s' "$line" | cut -f2)"
        read_path="$(printf '%s' "$line" | cut -f3)"
        ;;
      *)
        repo_path="${line#FILE$'\t'}"
        read_path="$repo_path"
        [ "$root" = "." ] || read_path="$root/$repo_path"
        ;;
    esac
    printf '%s\t%s\n' "$repo_path" "$read_path"
  done
}

# awk counts a last line with no newline, which wc -l misses. The file comes on stdin
# because awk takes a file argument holding "=" (HEADER=x.sh) as a variable assignment.
count_lines() {
  awk 'END { print NR }' <"$1"
}

# Prints <repo path>TAB<path to read>TAB<lines>, sorted by repo path, each path once.
measure_targets() {
  local repo_path read_path
  while IFS=$'\t' read -r repo_path read_path; do
    [ -f "$read_path" ] || fail "cannot read $read_path (listed as $repo_path)"
    printf '%s\t%s\t%s\n' "$repo_path" "$read_path" "$(count_lines "$read_path")"
  done | LC_ALL=C sort -t "$(printf '\t')" -k1,1 -s
}

# Prints <group number>TAB<the measured line>; next-fit packing keeps path order.
pack() {
  local line_cap="$1" file_cap="$2"
  awk -v line_cap="$line_cap" -v file_cap="$file_cap" '
		BEGIN { FS = OFS = "\t" }
		function open_group() { group++; group_lines = 0; group_files = 0 }
		{
			lines = $3 + 0
			if (group == 0 || group_lines + lines > line_cap || group_files >= file_cap) open_group()
			print group, $0
			group_lines += lines
			group_files++
		}
	' "$measured_file"
}

group_count() {
  awk -F '\t' 'END { print $1 + 0 }' "$1"
}

pack_within_max_groups() {
  local step=4
  line_cap="$MAX_GROUP_LINES" file_cap="$MAX_GROUP_FILES" is_enlarged="no"
  pack "$line_cap" "$file_cap" >"$packed_file"
  [ -n "$max_groups" ] || return 0
  while [ "$(group_count "$packed_file")" -gt "$max_groups" ]; do
    step=$((step + 1))
    line_cap=$((MAX_GROUP_LINES * step / 4))
    file_cap=$((MAX_GROUP_FILES * step / 4))
    is_enlarged="yes"
    pack "$line_cap" "$file_cap" >"$packed_file"
  done
}

write_group_files() {
  mkdir -p "$group_dir"
  rm -f "$group_dir/$prefix"[0-9]*.txt
  awk -v dir="$group_dir" -v prefix="$prefix" '
		BEGIN { FS = OFS = "\t" }
		{
			out = sprintf("%s/%s%02d.txt", dir, prefix, $1)
			if (out != previous) { if (previous != "") close(previous); previous = out }
			print $2, $3, $4 >out
		}
	' "$packed_file"
}

print_summary() {
  echo "GROUP_DIR=$group_dir"
  awk -v dir="$group_dir" -v prefix="$prefix" -v line_cap="$line_cap" -v file_cap="$file_cap" -v is_enlarged="$is_enlarged" '
		BEGIN { FS = OFS = "\t" }
		{
			groups = $1
			files[$1]++
			lines[$1] += $4
			total_lines += $4
			if ($4 > line_cap) oversized[++oversized_count] = $2 OFS $4
		}
		END {
			printf "GROUPS=%d\nFILES=%d\nLINES=%d\n", groups, NR, total_lines
			printf "LINE_CAP=%d\nFILE_CAP=%d\nENLARGED=%s\n", line_cap, file_cap, is_enlarged
			for (g = 1; g <= groups; g++) {
				id = sprintf("%s%02d", prefix, g)
				print "GROUP", id, files[g], lines[g], dir "/" id ".txt"
			}
			for (i = 1; i <= oversized_count; i++) print "OVERSIZED", oversized[i]
		}
	' "$packed_file"
  [ ! -s "$duplicates_file" ] || awk '{ print "DUPLICATE\t" $0 }' "$duplicates_file"
}

main() {
  parse_args "$@"
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  measured_file="$work/measured" packed_file="$work/packed" duplicates_file="$work/duplicates"
  local all_measured="$work/all"
  if [ "$list_file" = "-" ]; then
    read_targets | measure_targets >"$all_measured"
  else
    read_targets <"$list_file" | measure_targets >"$all_measured"
  fi
  awk -F '\t' -v duplicates="$duplicates_file" 'seen[$1]++ { print $1 >duplicates; next } { print }' \
    "$all_measured" >"$measured_file"
  touch "$duplicates_file"
  pack_within_max_groups
  write_group_files
  print_summary
}

main "$@"
