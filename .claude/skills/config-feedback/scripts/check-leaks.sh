#!/usr/bin/env bash
# Refuse text bound for a public issue when it holds a credential or names the project it was
# written in. When the project cannot be identified the check fails, so nothing goes out
# unchecked.
set -euo pipefail
shopt -s inherit_errexit

usage() {
  cat <<'USAGE'
Usage: check-leaks.sh [--title <text>] [--no-git-project] <body-file>

Checks a body, and a title if given, for credentials: GitHub, AWS, Slack and other API
keys and tokens, private keys, authorisation headers, URLs that hold a password, and a long
value given to a name such as "password" or "token".

Also checks for detail of the project in the current folder:
  - repository name (from every remote, and the main checkout's folder name)
  - owner, and remote URL in ssh or https form
  - branch names, local and remote, except generic ones such as main or develop
  - absolute paths: the home folder, this checkout, and a worktree's main checkout
  - the git user's name and email

Matches whole words in any case. In a name, "-", "_", ".", a space or nothing at all may
stand between the words, so my-app, "My App" and MyApp find each other, also over a line
break inside a paragraph, a quote or a list item. In a branch name "/", "-" and "_" stand
for each other, and the part after the last "/" is looked for on its own when it holds a
"-" or "_": feature/blue-otter also finds "feature-blue-otter" and "blue_otter", but not
"blue otter". The text "tommitchell28/claude-config" is always allowed. When every remote
of the project is that repository, only the credentials are checked for.

Run it from the run's own project folder: that is the project it checks for.

Options:
  --title <text>     Check this title as well
  --no-git-project   The run had no git project. Checks the home folder, the current
                     folder and its name, and the git user's name and email. Refused
                     inside a git repository
  -h, --help         Show this help

Prints one line per hit: where it is, what kind it is, and the project's value. The value
of a credential is never printed.

Exit status: 0 clean, 2 usage error or the project could not be read, 3 hits.

Examples:
  check-leaks.sh /tmp/body.md
  check-leaks.sh --title "Lessons for delegating-work" /tmp/body.md
  check-leaks.sh --no-git-project /tmp/body.md
USAGE
}

# Keep these three in step with file-feedback.sh.
readonly EXIT_REFUSED=2
readonly EXIT_LEAK=3
readonly TARGET_REPO="tommitchell28/claude-config"
# Names that a lesson cannot do without and that identify no project: a fork of the target,
# and the folder the config is deployed to.
readonly PUBLIC_NAMES=" claude-config .claude "
# The backslash is for Markdown's escaped underscore.
readonly NAME_SEPARATOR='[-_. \]{0,2}'
# Two characters, so that of two names around a break each has one to stand beside it.
readonly LINE_BREAK=$'\x02\x02'
readonly WRAPPED_SEPARATOR="[-_. \\$LINE_BREAK]{0,4}"
# Quoted logs hold \n, %2F and terminal colour codes, whose last letter touches the next word.
readonly ESCAPE_CODE='\\[nrt]|%[0-9A-Fa-f]{2}|\[[0-9;]*[mK]'
readonly WORD_START="(^|[^[:alnum:]]|$ESCAPE_CODE)"
readonly WORD_END='($|[^[:alnum:]])'
readonly GENERIC_BRANCHES=" main master trunk develop development dev test testing tests stage staging prod production release releases next beta alpha canary stable latest wip docs feature fix hotfix gh-pages head "

kinds=()
values=()
patterns=()
checked_project=""

refuse() {
  echo "Error: $*" >&2
  exit "$EXIT_REFUSED"
}

fail_with_usage() {
  echo "Error: $*" >&2
  usage >&2
  exit "$EXIT_REFUSED"
}

escape_character() {
  case "$1" in
    '[' | ']' | \\ | '.' | '*' | '^' | '$' | '+' | '?' | '(' | ')' | '{' | '}' | '|') printf '\\%s' "$1" ;;
    *) printf '%s' "$1" ;;
  esac
}

# Prints an extended regular expression for a value, by how that kind of value gets rewritten:
#   name     the words may be joined by another separator, or by none (my-app, My App, MyApp)
#   branch   a folder or file named after it swaps its separators; a space is left out, since
#            a branch add-tests must not refuse the words "add tests"
#   path     Claude Code names its own folders after a path with "-" for each separator
#   remote   ssh puts ":" and perhaps a port where https has "/"
#   literal  no rewriting
pattern_for() {
  local form="$1" value="$2" pattern="" character index
  for ((index = 0; index < ${#value}; index++)); do
    character="${value:index:1}"
    if [[ "$character" =~ [[:alnum:]] ]]; then
      if [ "$form" = name ] && starts_camel_case_word "$value" "$index"; then
        pattern+="$NAME_SEPARATOR"
      fi
      pattern+="$character"
    elif [ "$form" = name ] && [[ "$character" == [-_.\ ] ]] && is_between_words "$value" "$index"; then
      pattern+="$NAME_SEPARATOR"
    elif [ "$form" = branch ] && [[ "$character" == [-_/] ]]; then
      pattern+='\\?[-_/]'
    elif [ "$form" = path ]; then
      pattern+="($(escape_character "$character")|-)"
    elif [ "$form" = remote ] && [ "$character" = / ]; then
      pattern+='[:/]([0-9]+/)?'
    else
      pattern+="$(escape_character "$character")"
    fi
  done
  if [[ "$form" = name || "$value" =~ ^[[:alnum:]] ]]; then
    pattern="$WORD_START$pattern"
  fi
  if [[ "$value" =~ [[:alnum:]]$ ]]; then
    pattern="$pattern$WORD_END"
  fi
  printf '%s' "$pattern"
}

# True at the L of HarbourLedger and at the D of XMLDock.
starts_camel_case_word() {
  local value="$1" index="$2"
  [ "$index" -gt 0 ] || return 1
  [[ "${value:index-1:2}" =~ [[:lower:][:digit:]][[:upper:]] ||
    "${value:index-1:3}" =~ [[:upper:]][[:upper:]][[:lower:]] ]]
}

# The dot of .github is part of the name: without it the name is an ordinary word.
is_between_words() {
  local value="$1" index="$2"
  [[ "${value:0:index}" =~ [[:alnum:]] && "${value:index}" =~ [[:alnum:]] ]]
}

add_identity() {
  local kind="$1" form="$2" value="$3"
  # A single character or bare punctuation identifies nothing and would match every text.
  [[ ${#value} -ge 2 && "$value" =~ [[:alnum:]] ]] || return 0
  [[ "$PUBLIC_NAMES" != *" ${value,,} "* ]] || return 0
  kinds+=("$kind")
  values+=("$value")
  patterns+=("$(pattern_for "$form" "$value")")
}

# Prints a remote URL as host/owner/name, the same for its ssh and https forms.
normalised_remote() {
  local url="$1"
  if [[ "$url" == *://* ]]; then
    url="${url#*://}"
    [[ "${url%%/*}" != *@* ]] || url="${url#*@}"
    [[ "$url" =~ ^([^/:]+):[0-9]+/(.*)$ ]] && url="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
  elif [[ "$url" =~ ^([^/@]+@)?([^/:]+):/*(.*)$ ]]; then
    url="${BASH_REMATCH[2]}/${BASH_REMATCH[3]}"
  fi
  url="${url%/}"
  printf '%s' "${url%.git}"
}

list_remote_urls() {
  local remote remotes
  remotes="$(git remote)"
  while IFS= read -r remote; do
    [ -n "$remote" ] || continue
    git remote get-url --all "$remote"
    git remote get-url --push --all "$remote"
  done <<<"$remotes"
}

is_target_project() {
  local remote_urls="$1" url
  [ -n "$remote_urls" ] || return 1
  while IFS= read -r url; do
    url="$(normalised_remote "$url")"
    [ "${url,,}" = "github.com/$TARGET_REPO" ] || return 1
  done <<<"$remote_urls"
}

add_remote() {
  local remote owner_path owner
  remote="$(normalised_remote "$1")"
  add_identity "repository name" name "${remote##*/}"
  if [[ "$remote" == /* || "$remote" == .* ]]; then
    add_identity "remote URL" path "$remote"
    return
  fi
  add_identity "remote URL" remote "$remote"
  owner_path="${remote#*/}"
  while [[ "$owner_path" == */* ]]; do
    owner="${owner_path%%/*}"
    # Fixed parts of every Azure DevOps URL, not anybody's name.
    if [[ "$remote" != *(*.)@(dev.azure.com|visualstudio.com)/* || "$owner" != @(_git|v3) ]]; then
      add_identity "owner" name "$owner"
    fi
    owner_path="${owner_path#*/}"
  done
}

add_branches() {
  local branch branches
  branches="$(
    git for-each-ref --format='%(refname:lstrip=2)' refs/heads
    git for-each-ref --format='%(refname:lstrip=3)' refs/remotes
    git symbolic-ref --quiet --short HEAD || true
  )"
  while IFS= read -r branch; do
    add_branch_name "$branch"
    # A last part of one plain word, as in fix/docs, would match ordinary prose.
    if [[ "$branch" == */* && "${branch##*/}" == *[-_]* ]]; then
      add_branch_name "${branch##*/}"
    fi
  done <<<"$branches"
}

add_branch_name() {
  local branch_name="$1"
  [[ "$GENERIC_BRANCHES" != *" ${branch_name,,} "* ]] || return 0
  add_identity "branch name" branch "$branch_name"
}

add_person_and_home() {
  local key value user_values
  for key in name email; do
    # Every scope's value: a project's own setting hides the global one.
    user_values="$(git config --get-all "user.$key" || true)"
    while IFS= read -r value; do
      if [ "$key" = name ]; then
        add_identity "git user name" name "$value"
      else
        add_identity "git user email" literal "$value"
      fi
    done <<<"$user_values"
  done
  [ -n "${HOME:-}" ] || refuse "HOME is not set, so the home folder cannot be checked for"
  add_identity "home path" path "${HOME%/}"
  add_identity "home path" path "$(realpath -m "$HOME")"
}

add_git_project() {
  local checkout="$1" remote_urls="$2" main_checkout worktrees url
  worktrees="$(git worktree list --porcelain)"
  main_checkout="${worktrees%%$'\n'*}"
  main_checkout="${main_checkout#worktree }"
  add_identity "checkout path" path "$checkout"
  add_identity "checkout path" path "$main_checkout"
  add_identity "repository name" name "$(basename "$main_checkout" .git)"
  while IFS= read -r url; do
    [ -z "$url" ] || add_remote "$url"
  done <<<"$remote_urls"
  add_branches
}

add_plain_folder() {
  local folder
  folder="$(pwd -P)"
  add_identity "folder path" path "$folder"
  add_identity "folder name" name "$(basename "$folder")"
}

# The target's own name is blanked first, so that it is no hit where the run's owner is the
# target's owner too. A longer name that only starts with it stays.
without_target_name() {
  sed -E -e ':again' \
    -e "s#(^|[^[:alnum:]._-]|$ESCAPE_CODE)$TARGET_REPO(\.git)?(\$|[^[:alnum:]._-]|\.$WORD_END)#\1@\3#" \
    -e 'tagain'
}

# Reads text on stdin; prints one line per hit.
find_hits() {
  local place="$1" text index matches line_number
  text="$(without_target_name)"
  for index in "${!patterns[@]}"; do
    matches="$(search "${kinds[index]}" "${patterns[index]}" -n <<<"$text")"
    [ -n "$matches" ] || continue
    while IFS=: read -r line_number _; do
      printf '%s line %s: %s "%s"\n' "$place" "$line_number" "${kinds[index]}" "${values[index]}"
    done <<<"$matches"
  done
  find_wrapped_names "$place" <<<"$text"
}

# No match is an answer; any other failure of grep must not read as one.
search() {
  local kind="$1" pattern="$2" status=0
  shift 2
  grep -a -i -E "$@" -e "$pattern" || status=$?
  [ "$status" -le 1 ] || refuse "could not search for the $kind"
}

# Prints one line per credential, never the credential itself. Reads text on stdin.
find_credentials() {
  local place="$1" text
  # Words such as "sk-style keys" and "Bearer undefined" fit a shape but do not look random.
  local random_look='[0-9]|[a-z][A-Z]'
  text="$(cat)"
  find_credential "GitHub token" 'gh[pousr]_[a-z0-9]{20}|github_pat_[a-z0-9_]{20}'
  find_credential "AWS access key" 'A[KS]IA[0-9A-Z]{16}' 'A[KS]IA[0-9A-Z]{16}'
  find_credential "Slack token" 'xox[a-z]-[a-z0-9-]{10}|xapp-[0-9]-[a-z0-9-]{10}|hooks\.slack\.com/services/[a-z0-9/]{20}'
  find_credential "API key" "$WORD_START(sk-[a-z0-9_-]{20,}|[sr]k_(live|test)_[a-z0-9]{16,})" "$random_look"
  find_credential "access token" 'glpat-[a-z0-9_-]{20}|npm_[a-z0-9]{36}|AIza[a-z0-9_-]{35}|eyJ[a-z0-9_-]{10,}\.eyJ[a-z0-9_-]{10}'
  find_credential "private key" '-----BEGIN [A-Z0-9 ]*PRIVATE KEY'
  find_credential "authorisation header" 'bearer[[:space:]]+[a-z0-9._~+/=-]{16,}' "$random_look"
  find_credential "authorisation header" "authorization[\"']?[[:space:]]*[:=][[:space:]]*[\"']?[a-z]+[[:space:]]+[a-z0-9._~+/=-]{8,}" "$random_look"
  find_credential "URL with a password" "://[^][:space:]/:@<>\"'\`]*:[^][:space:]/@<\$\{*][^][:space:]/@?#\"'\`)]*@[a-z0-9]"
  find_credential "URL with a token" '://[a-z0-9_-]{20,}@' "$random_look"
  find_credential "secret given to a name" "(password|passwd|secret|token|api[_-]?key|access[_-]?key)[\"'\`]?[[:space:]]*[:=][[:space:]]*[\"'\`]?[a-z0-9_+/=-]{16,}" '[0-9]'
}

# Uses the caller's place and text. The search ignores case; the proof, which a match must
# also hold, does not.
find_credential() {
  local kind="$1" pattern="$2" proof="${3:-}" matches line_number match
  matches="$(search "$kind" "$pattern" -n -o <<<"$text")"
  [ -n "$matches" ] || return 0
  while IFS=: read -r line_number match; do
    [[ ! "$match" =~ $proof ]] || printf '%s line %s: %s\n' "$place" "$line_number" "$kind"
  done <<<"$matches"
}

# Finds the names of several words that a line break splits. Reads text on stdin.
find_wrapped_names() {
  local place="$1" paragraphs index matches
  paragraphs="$(joined_paragraphs)"
  for index in "${!patterns[@]}"; do
    [[ "${patterns[index]}" == *"$NAME_SEPARATOR"* ]] || continue
    matches="$(search "${kinds[index]}" "${patterns[index]//"$NAME_SEPARATOR"/"$WRAPPED_SEPARATOR"}" -o <<<"$paragraphs")"
    # A mark at either end of a match is the break around a name that is whole on its line.
    if [[ "$matches" =~ [[:alnum:]][^[:alnum:]]*"$LINE_BREAK"[^[:alnum:]]*[[:alnum:]] ]]; then
      printf '%s, over a line break: %s "%s"\n' "$place" "${kinds[index]}" "${values[index]}"
    fi
  done
}

# Puts each paragraph or list item on one line, a mark for each line break, without quote
# marks or indents.
joined_paragraphs() {
  awk -v line_break="$LINE_BREAK" '
		{ sub(/^[[:space:]>]+/, ""); sub(/[[:space:]]+$/, "") }
		$0 == "" { print ""; next }
		/^([-*+]|[0-9]+[.)])[[:space:]]/ { print "" }
		{ printf "%s%s", $0, line_break }
		END { print "" }
	'
}

# Collects what to look for and sets checked_project, which stays empty when the project is
# the target itself. Refuses when the project in the current folder cannot be told.
add_project_identities() {
  local has_git_project="$1" checkout remote_urls
  # Set by a caller such as a git hook, these would make git describe another project.
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR
  if checkout="$(LC_ALL=C git rev-parse --show-toplevel 2>&1)"; then
    [ "$has_git_project" = yes ] || refuse "--no-git-project given inside a git repository: $checkout"
    remote_urls="$(list_remote_urls)"
    if is_target_project "$remote_urls"; then
      return
    fi
    checked_project="$checkout"
    add_git_project "$checkout" "$remote_urls"
  elif [[ "$checkout" != *"not a git repository"* ]]; then
    refuse "could not read the git project here: $checkout"
  elif [ "$has_git_project" = yes ]; then
    refuse "not inside a git repository. Run this from the run's project folder, or pass --no-git-project if the run had none"
  else
    checked_project="$(pwd -P), which is no git project"
    add_plain_folder
  fi
  add_person_and_home
}

report_hits() {
  local title="$1" body_file="$2" hits
  hits="$(
    find_credentials title <<<"$title"
    find_credentials body <"$body_file"
    find_hits title <<<"$title"
    find_hits body <"$body_file"
  )"
  hits="$(sort -u -V <<<"$hits")"
  if [ -n "$hits" ]; then
    printf '%s\n' "$hits"
    exit "$EXIT_LEAK"
  fi
}

main() {
  local title="" has_git_project=yes body_file=""
  while [ $# -gt 0 ]; do
    case "$1" in
      -h | --help)
        usage
        exit 0
        ;;
      --title)
        [ $# -ge 2 ] || fail_with_usage "--title needs a value"
        title="$2"
        shift 2
        ;;
      --no-git-project)
        has_git_project=no
        shift
        ;;
      -*) fail_with_usage "unknown option '$1'" ;;
      *)
        [ -z "$body_file" ] || fail_with_usage "expected one body file"
        body_file="$1"
        shift
        ;;
    esac
  done
  [ -n "$body_file" ] || fail_with_usage "expected a body file"
  [ -f "$body_file" ] && [ -r "$body_file" ] || fail_with_usage "body file not found: $body_file"
  # grep's character classes match no invalid byte, so a name beside one would be missed.
  iconv -f UTF-8 -t UTF-8 "$body_file" >/dev/null 2>&1 || refuse "the body is not valid UTF-8"
  command -v git >/dev/null 2>&1 || refuse "git is not installed"

  add_project_identities "$has_git_project"
  report_hits "$title" "$body_file"
  if [ -n "$checked_project" ]; then
    echo "Leak check passed for the project at $checked_project"
  else
    echo "Leak check passed for credentials only: the project is $TARGET_REPO itself"
  fi
}

main "$@"
