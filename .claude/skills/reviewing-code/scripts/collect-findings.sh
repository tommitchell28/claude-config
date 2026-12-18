#!/usr/bin/env bash
# Number every raw lens finding, then count merged findings and their verdicts, so the
# report and audit quote counts taken from files rather than kept by hand.
set -euo pipefail

usage() {
	cat <<'USAGE'
Usage:
  collect-findings.sh collect <raw-dir>
  collect-findings.sh tally <raw-dir> [--unverified]

<raw-dir> is STAGING_RAW.

collect  Reads every lens/<lens>-<group>-p<pass>.md, gives each finding block an ID (F001,
         F002 ... in file-name order) and writes them all to <raw-dir>/findings.md with
         SOURCE, GROUP and PASS lines. Tolerates blank lines, code fences, quote marks,
         bold labels and a missing closing "---". A block that cannot be parsed (no valid
         FINDING severity, no FILE, no ISSUE), or a finding field outside any block, is
         reported as UNPARSED, never dropped silently.

tally    Reads <raw-dir>/merged.md (blocks starting "ID: M01", with FINDING: <severity> and
         LENSES:), verify/batches.tsv (<verifier id>TAB<model>TAB<merged IDs, comma
         separated>) and every verify/<verifier id>.md (blocks starting "ID: M01", with
         VERDICT, SEVERITY and BASIS). A finding is DROPPED if any verifier dropped it, else
         UPHELD at the lowest severity a verifier gave. A NORMAL finding that no batch
         names is unverified and survives as raised, since standard verifies only BLOCKER
         and CRITICAL; a BLOCKER or CRITICAL that no batch names is UNBATCHED. --unverified
         (lite, no-verify) reads no verifier files and counts every merged finding as
         unverified.

Prints KEY=value lines, then one tab-separated line per problem, then the count lines,
then "--- markdown ---" and tables ready to paste into the report or audit.
  collect: FINDINGS_FILE, LENS_FILES, FINDINGS, UNPARSED, STATUS
           problems: UNPARSED<TAB><file><TAB><line><TAB><reason>, BAD_NAME<TAB><file>
           counts:   RAISED<TAB><lens><TAB><group><TAB><pass><TAB><findings parsed>, one
                     per lens file, for the audit's "Findings raised" column
  tally:   MERGED, VERDICTS, UPHELD, DROPPED, NO_VERDICT, UNVERIFIED,
           SURVIVING_<severity>, STATUS
           problems: MISSING_VERIFIER<TAB><verifier><TAB><path>, EXTRA_VERIFIER<TAB><verifier>,
                     NO_VERDICT<TAB><merged id><TAB><verifier, or - when the finding's
                     verifier file is missing>, UNBATCHED<TAB><merged id>,
                     UNKNOWN_ID<TAB><verifier><TAB><id>,
                     UNPARSED<TAB><file><TAB><line><TAB><reason>
           counts:   SURVIVING_IN<TAB><FILE of the merged finding><TAB><findings>, one per
                     file with a surviving finding, for the report's per-file counts

Exit status: 0 complete, 1 something listed needs attention, 2 usage error or a missing
input folder or file.

Examples:
  collect-findings.sh collect "$STAGING_RAW"
  collect-findings.sh tally "$STAGING_RAW"
USAGE
}

fail_with_usage() {
	echo "Error: $*" >&2
	usage >&2
	exit 2
}

# Shared by both parsers: agents drift into bold labels, quote marks, headings and fences.
readonly AWK_HELPERS='
	function trim(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
	function unquoted(line) { sub(/^[[:space:]]*(>[[:space:]]?)?/, "", line); return line }
	function label_of(line,    s) {
		s = unquoted(line)
		gsub(/\*\*|__/, "", s)
		sub(/^#+[[:space:]]*/, "", s)
		if (s ~ /^[A-Za-z][A-Za-z_ ]*:/) { sub(/:.*/, "", s); return toupper(trim(s)) }
		return ""
	}
	function value_of(line,    s) {
		s = unquoted(line)
		gsub(/\*\*|__/, "", s)
		sub(/^[^:]*:/, "", s)
		return trim(s)
	}
	function first_word(s) { s = toupper(trim(s)); gsub(/`/, "", s); sub(/[^A-Z].*/, "", s); return s }
	function base_name(path) { sub(/.*\//, "", path); return path }
	function is_fence(line) { return unquoted(line) ~ /^[[:space:]]*```/ }
	function is_separator(line) { return trim(unquoted(line)) ~ /^(---+|\*\*\*+|___+)$/ }
	function is_severity(s) { return s == "BLOCKER" || s == "CRITICAL" || s == "NORMAL" }
	function severity_rank(s) { return s == "BLOCKER" ? 3 : s == "CRITICAL" ? 2 : s == "NORMAL" ? 1 : 0 }
	function count_for_lens(lens, severity) {
		if (!(lens in lens_seen)) { lens_seen[lens] = 1; lens_order[++lens_seen_count] = lens }
		by_lens[lens, severity]++
		by_lens[lens, "total"]++
	}
	function print_lens_table(    known, n, i, lens, listed) {
		print "| Lens | BLOCKER | CRITICAL | NORMAL | Total |"
		print "| --- | --- | --- | --- | --- |"
		n = split("correctness clean-code security contracts requirements-alignment test-quality design docs", known, " ")
		for (i = 1; i <= n; i++) if (known[i] in lens_seen) { print_lens_row(known[i]); listed[known[i]] = 1 }
		for (i = 1; i <= lens_seen_count; i++) if (!(lens_order[i] in listed)) print_lens_row(lens_order[i])
	}
	function print_lens_row(lens) {
		printf "| %s | %d | %d | %d | %d |\n", lens, by_lens[lens, "BLOCKER"], by_lens[lens, "CRITICAL"], by_lens[lens, "NORMAL"], by_lens[lens, "total"]
	}
'

# Prints <lens file>TAB<lens>TAB<group>TAB<pass> per lens file; "-" for a name off the pattern.
describe_lens_files() {
	local raw_dir="$1" lens_file name
	for lens_file in "$raw_dir/lens/"*.md; do
		[ -f "$lens_file" ] || continue
		name="$(basename "$lens_file")"
		if [[ "$name" =~ ^([a-z0-9]+(-[a-z0-9]+)*)-([a-z]+[0-9]+)-p([0-9]+)\.md$ ]]; then
			printf '%s\t%s\t%s\t%s\n' "$lens_file" "${BASH_REMATCH[1]}" "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}"
		else
			printf '%s\t-\t-\t-\n' "$lens_file"
		fi
	done
}

collect() {
	local raw_dir="$1"
	[ -d "$raw_dir/lens" ] || fail_with_usage "no lens folder in $raw_dir"
	local findings_file="$raw_dir/findings.md" lens_list status=0
	lens_list="$(mktemp)"
	describe_lens_files "$raw_dir" >"$lens_list"
	local -a lens_files=()
	local lens_file
	while IFS=$'\t' read -r lens_file _; do lens_files+=("$lens_file"); done <"$lens_list"
	: >"$findings_file"
	awk -v findings_file="$findings_file" "$AWK_HELPERS"'
		BEGIN { FS = "\t" }
		NR == FNR {
			lens_file_count++
			lens_file_order[lens_file_count] = $1
			meta_lens[$1] = $2; meta_group[$1] = $3; meta_pass[$1] = $4
			if ($2 == "-") problems[++problem_count] = "BAD_NAME\t" base_name($1)
			next
		}

		function report(source, line_number, reason) {
			problems[++problem_count] = "UNPARSED\t" base_name(source) "\t" line_number "\t" reason
			unparsed_count++
		}

		function start_block(severity_text) {
			finish_block()
			in_block = 1; block_file = FILENAME; block_start = FNR; block_line_count = 0
			severity = first_word(severity_text); severity_given = severity_text
			file_field = ""; lens_field = ""; issue_count = 0; section = ""
		}

		function finish_block(    reasons, lens, i) {
			if (!in_block) return
			in_block = 0
			reasons = ""
			if (!is_severity(severity)) reasons = reasons "; severity \"" severity_given "\" is not BLOCKER, CRITICAL or NORMAL"
			if (file_field == "") reasons = reasons "; no FILE"
			if (issue_count == 0) reasons = reasons "; no ISSUE"
			if (reasons != "") { report(block_file, block_start, "finding block: " substr(reasons, 3)); return }
			lens = lens_field != "" ? tolower(lens_field) : meta_lens[block_file]
			finding_count++
			printf "ID: F%03d\nSOURCE: %s\nGROUP: %s\nPASS: %s\nFINDING: %s\nLENS: %s\n", finding_count, base_name(block_file), meta_group[block_file], meta_pass[block_file], severity, lens >findings_file
			for (i = 1; i <= block_line_count; i++) print block_lines[i] >findings_file
			print "---" >findings_file
			print "" >findings_file
			count_for_lens(lens, severity)
			by_severity[severity]++
			raised_in[block_file]++
		}

		function keep_line(line, label) {
			block_lines[++block_line_count] = label != "" ? label ": " value_of(line) : unquoted(line)
		}

		FNR == 1 { finish_block(); after_closing = 0; orphan_reported = 0 }
		is_fence($0) { next }
		{
			label = label_of($0)
			if (label == "FINDING") { start_block(value_of($0)); orphan_reported = 0; next }
			if (label == "EXAMINED" || label == "SKIPPED" || label == "SKILLS" || trim(unquoted($0)) == "NO FINDINGS") {
				finish_block(); after_closing = 1; next
			}
			if (in_block && is_separator($0)) { finish_block(); next }
			if (in_block) {
				if (label == "FILE") file_field = value_of($0)
				if (label == "LENS") { lens_field = value_of($0); next }
				if (label != "") section = label
				if (label == "ISSUE" && value_of($0) != "") issue_count++
				if (label == "" && section == "ISSUE" && trim(unquoted($0)) ~ /^[-*+][[:space:]]+[^[:space:]]/) issue_count++
				keep_line($0, label)
				next
			}
			if (!after_closing && !orphan_reported && label ~ /^(FILE|LINE|CONTEXT|ISSUE|SUGGESTION|CONFIDENCE|SEVERITY)$/) {
				report(FILENAME, FNR, label " outside a FINDING block")
				orphan_reported = 1
			}
		}
		END {
			finish_block()
			printf "FINDINGS_FILE=%s\nLENS_FILES=%d\nFINDINGS=%d\nUNPARSED=%d\n", findings_file, lens_file_count, finding_count, unparsed_count
			printf "STATUS=%s\n", problem_count ? "gaps" : "complete"
			for (i = 1; i <= problem_count; i++) print problems[i]
			for (i = 1; i <= lens_file_count; i++) {
				file = lens_file_order[i]
				printf "RAISED\t%s\t%s\t%s\t%d\n", meta_lens[file], meta_group[file], meta_pass[file], raised_in[file]
			}
			print "--- markdown ---"
			print_lens_table()
			printf "| **Total** | %d | %d | %d | %d |\n", by_severity["BLOCKER"], by_severity["CRITICAL"], by_severity["NORMAL"], finding_count
			exit problem_count ? 1 : 0
		}
	' "$lens_list" ${lens_files[@]+"${lens_files[@]}"} || status=$?
	rm -f "$lens_list"
	return "$status"
}

tally() {
	local raw_dir="$1" is_unverified="$2"
	local merged_file="$raw_dir/merged.md" verify_dir="$raw_dir/verify"
	local batches_file="$verify_dir/batches.tsv"
	local -a verifier_files=()
	[ -f "$merged_file" ] || fail_with_usage "merged findings not found: $merged_file"
	if [ "$is_unverified" = "yes" ]; then
		batches_file=/dev/null
	else
		[ -f "$batches_file" ] || fail_with_usage "verifier batches not found: $batches_file (pass --unverified when verification did not run)"
		local verifier_file
		for verifier_file in "$verify_dir/"*.md; do
			[ ! -f "$verifier_file" ] || verifier_files+=("$verifier_file")
		done
	fi
	awk -v is_unverified="$is_unverified" -v merged_file="$merged_file" -v batches_file="$batches_file" -v verify_dir="$verify_dir" "$AWK_HELPERS"'
		BEGIN { FS = "\t" }

		function report(line_number, reason) { problems[++problem_count] = "UNPARSED\t" base_name(block_file) "\t" line_number "\t" reason }
		function id_of(s) { s = toupper(trim(s)); gsub(/`/, "", s); return s }
		function verifier_of(path) { path = base_name(path); sub(/\.md$/, "", path); return path }
		function file_exists(path,    probe, status) { status = (getline probe < path); close(path); return status >= 0 }

		function start_block(kind, id_text) {
			finish_block()
			in_block = 1; block_kind = kind; block_file = FILENAME; block_start = FNR
			current_id = id_of(id_text)
			severity = ""; lenses = ""; verdict = ""; verdict_severity = ""; basis_text = ""; file_field = ""
		}

		function finish_block() {
			if (!in_block) return
			in_block = 0
			if (block_kind == "merged") finish_merged(); else finish_verdict()
		}

		function finish_merged(    lens_count, i, lens, lens_list) {
			if (!is_severity(severity)) { report(block_start, "merged block " current_id ": no valid FINDING severity"); return }
			if (lenses == "") { report(block_start, "merged block " current_id ": no LENSES"); return }
			if (current_id in raised) { report(block_start, "merged ID " current_id " appears twice"); return }
			merged_order[++merged_count] = current_id
			raised[current_id] = severity
			finding_file[current_id] = file_field == "" ? "-" : file_field
			lens_count = split(lenses, lens_list, ",")
			for (i = 1; i <= lens_count; i++) {
				lens = tolower(trim(lens_list[i])); gsub(/`/, "", lens)
				if (lens != "") finding_lens[current_id, ++finding_lens_count[current_id]] = lens
			}
		}

		function finish_verdict(    verifier, basis) {
			verifier = verifier_of(block_file)
			if (verdict != "UPHELD" && verdict != "DROPPED") { report(block_start, "verdict block " current_id ": VERDICT is not UPHELD or DROPPED"); return }
			if (!(current_id in raised)) { problems[++problem_count] = "UNKNOWN_ID\t" verifier "\t" current_id; return }
			verdict_count++
			has_verdict_from[verifier, current_id] = 1
			verdicts_for[current_id]++
			if (verdict == "DROPPED") is_dropped[current_id] = 1
			else if (is_severity(verdict_severity) && (!(current_id in lowest) || severity_rank(verdict_severity) < severity_rank(lowest[current_id])))
				lowest[current_id] = verdict_severity
			basis = tolower(first_word(basis_text))
			if (basis != "ran" && basis != "read" && basis != "recall") basis = "missing"
			by_basis[basis]++
		}

		FNR == 1 {
			finish_block()
			if (FILENAME != merged_file && FILENAME != batches_file && !(verifier_of(FILENAME) in is_batched_verifier))
				problems[++problem_count] = "EXTRA_VERIFIER\t" verifier_of(FILENAME)
		}
		FILENAME == batches_file {
			if ($1 == "") next
			if (!($1 in is_batched_verifier) && !file_exists(verify_dir "/" $1 ".md")) {
				problems[++problem_count] = "MISSING_VERIFIER\t" $1 "\t" verify_dir "/" $1 ".md"
				is_missing_verifier[$1] = 1
			}
			is_batched_verifier[$1] = 1
			id_count = split($3, batch_ids, ",")
			for (i = 1; i <= id_count; i++) {
				id = id_of(batch_ids[i])
				if (id == "") continue
				is_batched[id] = 1
				batch_verifier[++batch_pair_count] = $1
				batch_id[batch_pair_count] = id
			}
			next
		}
		is_fence($0) { next }
		{
			label = label_of($0)
			if (label == "ID") { start_block(FILENAME == merged_file ? "merged" : "verdict", value_of($0)); next }
			if (!in_block) next
			if (is_separator($0)) { finish_block(); next }
			if (label == "FINDING") severity = first_word(value_of($0))
			else if (label == "FILE") { file_field = value_of($0); gsub(/`/, "", file_field) }
			else if (label == "LENSES" || (label == "LENS" && lenses == "")) lenses = value_of($0)
			else if (label == "VERDICT") verdict = first_word(value_of($0))
			else if (label == "SEVERITY") verdict_severity = first_word(value_of($0))
			else if (label == "BASIS") basis_text = value_of($0)
		}
		END {
			finish_block()
			for (i = 1; i <= batch_pair_count; i++) {
				if (batch_verifier[i] in is_missing_verifier) continue
				if ((batch_verifier[i], batch_id[i]) in has_verdict_from) continue
				problems[++problem_count] = "NO_VERDICT\t" batch_id[i] "\t" batch_verifier[i]
				is_named_no_verdict[batch_id[i]] = 1
			}
			for (i = 1; i <= merged_count; i++) settle(merged_order[i])
			printf "MERGED=%d\nVERDICTS=%d\n", merged_count, verdict_count
			printf "UPHELD=%d\nDROPPED=%d\nNO_VERDICT=%d\nUNVERIFIED=%d\n", final_count["upheld"], final_count["dropped"], final_count["none"], final_count["unverified"]
			printf "SURVIVING_BLOCKER=%d\nSURVIVING_CRITICAL=%d\nSURVIVING_NORMAL=%d\n", surviving["BLOCKER"], surviving["CRITICAL"], surviving["NORMAL"]
			printf "STATUS=%s\n", problem_count ? "gaps" : "complete"
			for (i = 1; i <= problem_count; i++) print problems[i]
			for (i = 1; i <= surviving_file_count; i++) printf "SURVIVING_IN\t%s\t%d\n", surviving_files[i], surviving_in[surviving_files[i]]
			print_tables()
			exit problem_count ? 1 : 0
		}

		function settle(id,    outcome, final_severity, j) {
			final_severity = raised[id]
			if (is_unverified == "yes") outcome = "unverified"
			else if (is_dropped[id]) outcome = "dropped"
			else if (verdicts_for[id] > 0) { outcome = "upheld"; if (id in lowest) final_severity = lowest[id] }
			else if (!(id in is_batched) && raised[id] == "NORMAL") outcome = "unverified"
			else {
				outcome = "none"
				if (!(id in is_batched)) problems[++problem_count] = "UNBATCHED\t" id
				else if (!(id in is_named_no_verdict)) problems[++problem_count] = "NO_VERDICT\t" id "\t-"
			}
			final_count[outcome]++
			by_raised[raised[id], outcome]++
			by_raised[raised[id], "total"]++
			if (outcome != "upheld" && outcome != "unverified") return
			surviving[final_severity]++
			if (!(finding_file[id] in surviving_in)) surviving_files[++surviving_file_count] = finding_file[id]
			surviving_in[finding_file[id]]++
			for (j = 1; j <= finding_lens_count[id]; j++) count_for_lens(finding_lens[id, j], final_severity)
		}

		function print_tables(    i, n, severity, severities) {
			print "--- markdown ---"
			print "Merged findings by severity raised and verdict:"
			print ""
			if (is_unverified == "yes") print "| Severity raised | Unverified |\n| --- | --- |"
			else print "| Severity raised | Upheld | Dropped | No verdict | Unverified | Total |\n| --- | --- | --- | --- | --- | --- |"
			n = split("BLOCKER CRITICAL NORMAL", severities, " ")
			for (i = 1; i <= n; i++) {
				severity = severities[i]
				if (is_unverified == "yes") printf "| %s | %d |\n", severity, by_raised[severity, "total"]
				else printf "| %s | %d | %d | %d | %d | %d |\n", severity, by_raised[severity, "upheld"], by_raised[severity, "dropped"], by_raised[severity, "none"], by_raised[severity, "unverified"], by_raised[severity, "total"]
			}
			print ""
			print "Surviving findings by lens and final severity (a finding from several lenses counts under each):"
			print ""
			print_lens_table()
			if (is_unverified == "yes") return
			print ""
			print "Verdicts by BASIS:"
			print ""
			print "| BASIS | Verdicts |\n| --- | --- |"
			printf "| ran | %d |\n| read | %d |\n| recall | %d |\n| missing | %d |\n", by_basis["ran"], by_basis["read"], by_basis["recall"], by_basis["missing"]
		}
	' "$merged_file" "$batches_file" ${verifier_files[@]+"${verifier_files[@]}"}
}

main() {
	case "${1:-}" in
	-h | --help)
		usage
		exit 0
		;;
	collect)
		[ $# -eq 2 ] || fail_with_usage "collect expects <raw-dir>"
		collect "$2"
		;;
	tally)
		[ $# -eq 2 ] || [ $# -eq 3 ] || fail_with_usage "tally expects <raw-dir> [--unverified]"
		[ -d "$2" ] || fail_with_usage "raw folder not found: $2"
		local is_unverified="no"
		if [ $# -eq 3 ]; then
			[ "$3" = "--unverified" ] || fail_with_usage "unknown option '$3'"
			is_unverified="yes"
		fi
		tally "$2" "$is_unverified"
		;;
	*) fail_with_usage "expected 'collect' or 'tally'" ;;
	esac
}

main "$@"
