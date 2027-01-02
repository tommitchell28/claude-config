#!/usr/bin/env bash
# Check each launched lens's output files against its group, and name exactly the files a
# re-launch must cover. Judges the files the lenses wrote, never their replies.
set -euo pipefail

# Global, not local to main: the EXIT trap also runs after main's locals are gone.
pairs_file="" report_file=""

# The most NORMAL findings a capped lens may write, as in the <CAP> line of SKILL.md, Step 6.
readonly normal_cap=5

usage() {
  cat <<'USAGE'
Usage: check-coverage.sh [--files] [--capped <lens>[,<lens>...]] <raw-dir> <lens>:<group>...

Compares every launched lens and group pair with what the lens wrote. <raw-dir> is
STAGING_RAW: it holds groups/<group>.txt from group-files.sh and the lens output files
lens/<lens>-<group>-p<pass>.md. Passes add up: a file is covered for a lens when any pass
examined it, or skipped it as "deleted" or "not relevant to this lens".

Pairs:
  <lens>:<group id>   one launch, e.g. correctness:g03
  <lens>:<prefix>     the lens on every group with that prefix, e.g. security:g, docs:d
Name every pair that was launched, so output that was never written is reported.

A pass without all three closing blocks (EXAMINED, SKIPPED, SKILLS) is reported and its
lists are not counted. A file skipped as "out of time" is allowed but still unread.

Options, in either order:
  --files             also print the FILE lines below
  --capped <lenses>   the lenses, comma separated, told to write at most 5 NORMAL findings
                      and then LEFT_OUT: <n>. A pass of theirs that reached the cap without
                      that line gets a NO_LEFT_OUT line: a warning, never a gap. A lens in
                      no pair is ignored.

Prints, tab-separated:
  STATUS=<complete | gaps>
  PAIRS=<n>
  FILES=<files in the named groups, each counted once>
  FILES_EXAMINED=<of those, files at least one lens examined>
  PAIR      <lens> <group> <files> <covered> <to re-launch> <passes read>
            files: lines in the group file; covered: files examined, or skipped as
            deleted or not relevant, in any counted pass; to re-launch: files - covered;
            passes read: pass files found, counted or not
  MISSING_OUTPUT <lens> <group>                     no pass file at all
  MISSING_BLOCK  <lens> <group> <pass file> <blocks missing, comma separated>
  OUT_OF_TIME    <lens> <group> <path>              skipped as out of time
  REFUSED        <lens> <group> <path> <reason>     skipped for a reason a lens may not use
  UNLISTED       <lens> <group> <path>              in neither list of any counted pass
  STRAY          <lens> <group> <pass file> <path>  listed but not in the group; not counted
  NO_LEFT_OUT    <lens> <group> <pass file>         with --capped: 5 or more NORMAL findings
                                                    and no LEFT_OUT line with a number
  RELAUNCH       <lens> <group> p<next pass> <path> one line per file the next pass must read
With --files, then one line per file under review, for the report's file table:
  FILE           <path> <examined by> <skipped as deleted or not relevant by> <unread by>
                 each a comma-separated lens list, or - when empty

Exit status: 0 every file covered, 1 gaps (RELAUNCH lines follow), 2 usage error.

Example:
  check-coverage.sh "$STAGING_RAW" correctness:g security:g clean-code:g docs:d
  check-coverage.sh --capped clean-code,docs "$STAGING_RAW" correctness:g clean-code:w docs:d
USAGE
}

fail_with_usage() {
  echo "Error: $*" >&2
  usage >&2
  exit 2
}

parse_args() {
  case "${1:-}" in
    -h | --help)
      usage
      exit 0
      ;;
  esac
  show_files="no" capped_lenses=""
  while :; do
    case "${1:-}" in
      --files)
        show_files="yes"
        shift
        ;;
      --capped)
        capped_lenses="${2:-}"
        [[ "$capped_lenses" =~ ^[a-z0-9]+(-[a-z0-9]+)*(,[a-z0-9]+(-[a-z0-9]+)*)*$ ]] ||
          fail_with_usage "--capped needs a comma-separated list of lenses, got '$capped_lenses'"
        shift 2
        ;;
      *) break ;;
    esac
  done
  [ $# -ge 2 ] || fail_with_usage "expected <raw-dir> and at least one <lens>:<group>"
  raw_dir="$1"
  shift
  [ -d "$raw_dir/groups" ] || fail_with_usage "no groups folder in $raw_dir"
  pair_specs=("$@")
}

# Prints "<lens> <group id>" for one pair spec, expanding a bare prefix to every group.
expand_pair_spec() {
  local spec="$1" lens group group_file found=""
  [[ "$spec" =~ ^([a-z0-9]+(-[a-z0-9]+)*):([a-z]+)([0-9]*)$ ]] || fail_with_usage "bad pair '$spec'"
  lens="${BASH_REMATCH[1]}"
  if [ -n "${BASH_REMATCH[4]}" ]; then
    group="${BASH_REMATCH[3]}${BASH_REMATCH[4]}"
    [ -f "$raw_dir/groups/$group.txt" ] || fail_with_usage "no group file for '$spec'"
    echo "$lens $group"
    return
  fi
  for group_file in "$raw_dir/groups/${BASH_REMATCH[3]}"[0-9]*.txt; do
    [ -f "$group_file" ] || continue
    group="$(basename "$group_file" .txt)"
    echo "$lens $group"
    found="yes"
  done
  [ -n "$found" ] || fail_with_usage "no groups with prefix in '$spec'"
}

# Prints the pass files of one pair, lowest pass first.
pass_files() {
  local lens="$1" group="$2" pass_file pass
  for pass_file in "$raw_dir/lens/$lens-$group-p"*.md; do
    [ -f "$pass_file" ] || continue
    pass="${pass_file##*-p}"
    pass="${pass%.md}"
    [[ "$pass" =~ ^[0-9]+$ ]] || continue
    printf '%s\t%s\n' "$pass" "$pass_file"
  done | sort -n -k1,1 | cut -f2
}

# One awk pass over the group file then each pass file. Agents drift in format, so labels
# may be bold, fenced or quoted, and a skip reason may follow an em dash, "--" or " - ".
check_pair() {
  local lens="$1" group="$2" is_capped="no"
  local -a passes=()
  local pass_file
  [[ ",$capped_lenses," != *",$lens,"* ]] || is_capped="yes"
  while IFS= read -r pass_file; do passes+=("$pass_file"); done < <(pass_files "$lens" "$group")
  awk -v lens="$lens" -v group="$group" -v pass_count="${#passes[@]}" -v is_capped="$is_capped" -v normal_cap="$normal_cap" '
		BEGIN { FS = OFS = "\t"; split("deleted|not relevant to this lens", allowed, "|") }

		function trim(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }

		function label_of(line,    s) {
			s = line
			gsub(/\*\*|__/, "", s)
			sub(/^[[:space:]]*(>[[:space:]]*)?(#+[[:space:]]*)?/, "", s)
			if (s ~ /^[A-Z][A-Z_ ]*:/) { sub(/:.*/, "", s); return s }
			return ""
		}

		function text_after_label(line,    s) {
			s = line
			gsub(/\*\*|__/, "", s)
			sub(/^[^:]*:/, "", s)
			return trim(s)
		}

		function clean_path(s) {
			s = trim(s)
			gsub(/`/, "", s)
			sub(/^\.\//, "", s)
			return trim(s)
		}

		function is_empty_item(s) { s = tolower(s); return s == "" || s == "none" || s == "(none)" || s == "n/a" }

		# Splits a SKIPPED item into path and reason. The reason may itself hold a separator
		# ("not relevant to this lens — prose only"), so the split is the leftmost one whose
		# path is in the group; failing that, the first occurrence of the first separator found.
		function add_item(section, item,    n, i, at, offset, found, width, fallback_at, fallback_width, path, reason) {
			if (is_empty_item(item)) return
			if (section == "EXAMINED") { examined_now[++examined_count] = clean_path(item); return }
			n = split("\342\200\224|\342\200\223| -- | - |: ", separators, "|")
			found = 0; fallback_at = 0
			for (i = 1; i <= n && !found; i++) {
				offset = 0
				while (!found && (at = index(substr(item, offset + 1), separators[i])) > 0) {
					offset += at
					if (fallback_at == 0) { fallback_at = offset; fallback_width = length(separators[i]) }
					if (clean_path(substr(item, 1, offset - 1)) in in_group) { found = offset; width = length(separators[i]) }
				}
			}
			if (!found && fallback_at > 0) { found = fallback_at; width = fallback_width }
			if (!found) { path = item; reason = "" }
			else { path = substr(item, 1, found - 1); reason = substr(item, found + width) }
			skipped_now[++skipped_count] = clean_path(path)
			skip_reason_now[skipped_count] = trim(reason)
		}

		# True when the reason starts with the phrase, followed by a non-letter or nothing.
		function starts_with_phrase(reason, phrase,    n, next_char) {
			n = length(phrase)
			next_char = substr(reason, n + 1, 1)
			return substr(reason, 1, n) == phrase && (next_char == "" || next_char ~ /[^a-z]/)
		}

		function reason_kind(reason,    r, i) {
			r = tolower(trim(reason))
			gsub(/`/, "", r)
			for (i = 1; i in allowed; i++) if (starts_with_phrase(r, allowed[i])) return "allowed"
			if (starts_with_phrase(r, "out of time")) return "out_of_time"
			return "refused"
		}

		function start_pass(name) {
			pass_name = name; section = ""; is_started[name] = 1
			has_examined = has_skipped = has_skills = 0
			examined_count = skipped_count = 0
			normal_count = has_left_out = 0
		}

		function is_normal(severity) { gsub(/`/, "", severity); return severity ~ /^NORMAL([^A-Za-z]|$)/ }

		function finish_pass(    missing, i) {
			if (pass_name == "") return
			passes_read++
			if (is_capped == "yes" && normal_count >= normal_cap && !has_left_out) print "NO_LEFT_OUT", lens, group, pass_name
			missing = ""
			if (!has_examined) missing = missing ",EXAMINED"
			if (!has_skipped) missing = missing ",SKIPPED"
			if (!has_skills) missing = missing ",SKILLS"
			if (missing != "") { print "MISSING_BLOCK", lens, group, pass_name, substr(missing, 2); return }
			for (i = 1; i <= examined_count; i++) record(examined_now[i], "examined", "")
			for (i = 1; i <= skipped_count; i++) record(skipped_now[i], reason_kind(skip_reason_now[i]), skip_reason_now[i])
		}

		function rank(state) {
			return state == "examined" ? 5 : state == "allowed" ? 4 : state == "out_of_time" ? 3 : state == "refused" ? 2 : 1
		}

		function record(path, state, reason) {
			if (!(path in in_group)) { if (!((pass_name, path) in stray_seen)) print "STRAY", lens, group, pass_name, path; stray_seen[pass_name, path] = 1; return }
			if (rank(state) > rank(best[path])) { best[path] = state; best_reason[path] = reason }
		}

		FNR == 1 && NR != FNR { finish_pass(); start_pass(FILENAME) }
		NR == FNR { if ($1 != "") { order[++file_count] = $1; in_group[$1] = 1 }; next }
		# The pattern of the grep in SKILL.md, Step 8, which reads the counts: change both together.
		# It needs a number, so a finding whose text starts with the label alone is not a count.
		/^[^[:alnum:]]*LEFT_OUT[^[:alnum:]]*:[^[:alnum:]]*[0-9]/ { has_left_out = 1 }
		/^[[:space:]]*```/ { next }
		{
			label = label_of($0)
			if (label == "FINDING" && is_normal(text_after_label($0))) normal_count++
			if (label == "EXAMINED" || label == "SKIPPED" || label == "SKILLS") {
				section = label
				if (label == "EXAMINED") has_examined = 1
				else if (label == "SKIPPED") has_skipped = 1
				else has_skills = 1
				rest = text_after_label($0)
				if (section != "SKILLS" && rest != "") add_item(section, rest)
				next
			}
			if (label != "") { section = ""; next }
			if (section != "EXAMINED" && section != "SKIPPED") next
			line = $0
			sub(/^[[:space:]]*(>[[:space:]]*)?/, "", line)
			if (line ~ /^[-*+][[:space:]]/) add_item(section, substr(line, 3))
		}
		END {
			finish_pass()
			# An empty pass file has no first line, so no rule above ever saw it.
			for (i = 2; i < ARGC; i++) if (!(ARGV[i] in is_started)) { passes_read++; print "MISSING_BLOCK", lens, group, ARGV[i], "EXAMINED,SKIPPED,SKILLS" }
			next_pass = pass_count + 1
			if (pass_count == 0) print "MISSING_OUTPUT", lens, group
			covered = 0; relaunch = 0
			for (i = 1; i <= file_count; i++) {
				path = order[i]
				state = best[path]
				print "FILE_STATE", lens, path, state == "examined" ? "examined" : state == "allowed" ? "skipped" : "unread"
				if (state == "examined" || state == "allowed") { covered++; continue }
				relaunch++
				relaunch_paths[relaunch] = path
				if (pass_count == 0) continue
				if (state == "out_of_time") print "OUT_OF_TIME", lens, group, path
				else if (state == "refused") print "REFUSED", lens, group, path, best_reason[path]
				else print "UNLISTED", lens, group, path
			}
			print "PAIR", lens, group, file_count, covered, relaunch, passes_read + 0
			for (i = 1; i <= relaunch; i++) print "RELAUNCH", lens, group, "p" next_pass, relaunch_paths[i]
		}
	' "$raw_dir/groups/$group.txt" ${passes[@]+"${passes[@]}"}
}

# Prints one FILE line per file under review: the lenses that examined it, skipped it for an
# allowed reason, and left it unread. Files keep the order they were first seen in.
print_file_table() {
  awk 'BEGIN { FS = OFS = "\t" }
		$1 != "FILE_STATE" { next }
		{
			if (!($3 in seen)) { seen[$3] = 1; order[++count] = $3 }
			lenses[$3, $4] = lenses[$3, $4] == "" ? $2 : lenses[$3, $4] ", " $2
		}
		function or_dash(s) { return s == "" ? "-" : s }
		END {
			for (i = 1; i <= count; i++) {
				path = order[i]
				print "FILE", path, or_dash(lenses[path, "examined"]), or_dash(lenses[path, "skipped"]), or_dash(lenses[path, "unread"])
			}
		}
	' "$1"
}

# Prints FILES and FILES_EXAMINED, the counts the report's "Files reviewed" row quotes.
print_file_counts() {
  awk 'BEGIN { FS = "\t" }
		$1 != "FILE_STATE" { next }
		!($3 in seen) { seen[$3] = 1; files++ }
		$4 == "examined" && !($3 in examined) { examined[$3] = 1; examined_count++ }
		END { printf "FILES=%d\nFILES_EXAMINED=%d\n", files, examined_count }
	' "$1"
}

main() {
  parse_args "$@"
  local spec lens group
  pairs_file="$(mktemp)"
  report_file="$(mktemp)"
  trap 'rm -f "$pairs_file" "$report_file"' EXIT
  for spec in "${pair_specs[@]}"; do
    expand_pair_spec "$spec" >>"$pairs_file"
  done
  sort -u "$pairs_file" -o "$pairs_file"
  while read -r lens group; do
    check_pair "$lens" "$group" >>"$report_file"
  done <"$pairs_file"
  if grep -q '^RELAUNCH' "$report_file"; then
    echo "STATUS=gaps"
  else
    echo "STATUS=complete"
  fi
  echo "PAIRS=$(wc -l <"$pairs_file" | tr -d ' ')"
  print_file_counts "$report_file"
  grep '^PAIR	' "$report_file" || true
  grep -v -e '^PAIR	' -e '^RELAUNCH	' -e '^FILE_STATE	' "$report_file" || true
  grep '^RELAUNCH	' "$report_file" || true
  [ "$show_files" = "no" ] || print_file_table "$report_file"
  grep -q '^RELAUNCH' "$report_file" && exit 1
  exit 0
}

main "$@"
