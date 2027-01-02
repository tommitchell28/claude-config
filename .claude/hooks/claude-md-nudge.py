#!/usr/bin/env -S python3 -I
"""PreToolUse hook: at a branch's first commit, remind Claude to keep CLAUDE.md accurate.

Python rather than bash because telling a real `git commit` from the same words inside
a quoted string or a heredoc needs a tokeniser.
"""

import contextlib
import hashlib
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

USAGE = """\
Usage: claude-md-nudge.py < event.json

PreToolUse hook for Bash. Reads the hook event JSON on stdin. When the command
runs `git commit` (including `git -C <path> commit`, or after a `cd`) in a
repository that has a CLAUDE.md at its root, prints JSON asking Claude to check
that file before it finishes the branch.

Fires once per session, repository and branch. Prints nothing otherwise, and
always exits 0, so it never blocks a commit.

The branch is read before the command runs, so for `git switch -c new && git
commit` the commit counts towards the old branch, and the new branch's reminder
comes at its next commit.

Environment:
  XDG_CACHE_HOME   Where the record of past reminders is kept, under
                   claude-md-nudge/. Default: ~/.cache

Example:
  echo '{"session_id":"s1","cwd":"'"$PWD"'","tool_input":{"command":"git commit -m wip"}}' |
    claude-md-nudge.py
"""

NUDGE = (
    "Before you finish this branch, check whether the CLAUDE.md files in {root} still "
    "describe the repository accurately: layout, conventions, tooling, decisions. Cover "
    "everything the branch changes, not only this commit, because this reminder appears "
    "once per branch. If one is out of date, update it on this branch. If they are "
    "correct, carry on without comment."
)

MARKER_LIFETIME_SECONDS = 30 * 24 * 60 * 60
GIT_TIMEOUT_SECONDS = 5

HEREDOC = re.compile(
    r"(?<!<)<<-?[ \t]*(?P<quote>['\"]?)(?P<tag>\w+)(?P=quote)(?P<rest_of_line>[^\n]*)\n"
    r"(?:.*?\n)??[ \t]*(?P=tag)(?=[\s)]|$)",
    re.DOTALL,
)
ASSIGNMENT = re.compile(r"\w+\+?=")
WORDS_BEFORE_A_COMMAND = {"!", "{", "if", "then", "else", "elif", "while", "until", "do", "time", "command", "env"}
GIT_OPTIONS_WITH_A_VALUE = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env"}


def split_commands(script):
    """Split a shell script into simple commands, each a list of unquoted words."""
    script = HEREDOC.sub(lambda match: match["rest_of_line"], script)
    commands = [[]]
    word = None
    quote = None
    position = 0

    def end_word():
        nonlocal word
        if word is not None:
            commands[-1].append(word)
            word = None

    while position < len(script):
        char = script[position]
        following = script[position + 1 : position + 2]
        position += 1
        if quote:
            if char == quote:
                quote = None
            elif char == "\\" and quote == '"' and following and following in '"\\$`\n':
                word += "" if following == "\n" else following
                position += 1
            else:
                word += char
        elif char in "'\"":
            quote = char
            word = word or ""
        elif char == "\\":
            if following != "\n":
                word = (word or "") + following
            position += 1
        elif char == "#" and word is None:
            line_end = script.find("\n", position)
            position = len(script) if line_end == -1 else line_end
        elif char in ";&|()\n":
            end_word()
            commands.append([])
        elif char.isspace():
            end_word()
        else:
            word = (word or "") + char
    end_word()
    return [command for command in commands if command]


def strip_prefix(words):
    """Drop the keywords and variable assignments that can precede a command name."""
    for index, word in enumerate(words):
        if word not in WORDS_BEFORE_A_COMMAND and not ASSIGNMENT.match(word):
            return words[index:]
    return []


def resolve(directory, path):
    return os.path.join(directory, os.path.expandvars(os.path.expanduser(path)))


def commit_directory(git_arguments, directory):
    """Return where `git <git_arguments>` commits, or None when it is not a commit."""
    arguments = iter(git_arguments)
    for argument in arguments:
        if argument in GIT_OPTIONS_WITH_A_VALUE:
            value = next(arguments, "")
            if argument == "-C":
                directory = resolve(directory, value)
        elif not argument.startswith("-"):
            return directory if argument == "commit" else None
    return None


def commit_directories(script, directory):
    """Yield the directory of each `git commit` in the script, following `cd`."""
    for command in split_commands(script):
        name, *arguments = strip_prefix(command) or [""]
        if name == "cd":
            directory = resolve(directory, arguments[0] if arguments else "~")
        elif os.path.basename(name) == "git":
            target = commit_directory(arguments, directory)
            if target:
                yield target


def git(directory, *arguments):
    result = subprocess.run(
        ["git", "-C", directory, *arguments],
        capture_output=True,
        check=False,
        text=True,
        timeout=GIT_TIMEOUT_SECONDS,
    )
    return result.stdout.strip()


def prune_old_markers(markers):
    oldest_kept = time.time() - MARKER_LIFETIME_SECONDS
    for marker in markers.iterdir():
        # Another session's hook may remove the same marker first.
        with contextlib.suppress(FileNotFoundError):
            if marker.stat().st_mtime < oldest_kept:
                marker.unlink()


def claim_first_commit(session, repository, branch):
    """Record this session, repository and branch. False when already recorded."""
    cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
    markers = cache / "claude-md-nudge"
    markers.mkdir(parents=True, exist_ok=True)
    prune_old_markers(markers)
    # Added, not formatted in, so that a session id that is not a string raises an error.
    key = hashlib.sha256((session + f"\0{repository}\0{branch}").encode()).hexdigest()
    try:
        (markers / key).touch(exist_ok=False)
    except FileExistsError:
        return False
    return True


def nudge_for(event):
    for directory in commit_directories(event["tool_input"]["command"], event["cwd"]):
        root = git(directory, "rev-parse", "--show-toplevel")
        if not root or not Path(root, "CLAUDE.md").is_file():
            continue
        # Worktrees of one repository share this directory, so they count as one.
        repository = git(directory, "rev-parse", "--path-format=absolute", "--git-common-dir")
        branch = git(directory, "branch", "--show-current")
        if claim_first_commit(event["session_id"], repository, branch):
            return NUDGE.format(root=root)
    return None


def main():
    if sys.argv[1:2] in (["-h"], ["--help"]):
        print(USAGE, end="")
        return
    try:
        nudge = nudge_for(json.load(sys.stdin))
    except Exception as error:  # noqa: BLE001 - A reminder must never get in the way of a commit.
        print(f"claude-md-nudge: {error!r}; no reminder given.", file=sys.stderr)
        return
    if nudge:
        output = {"hookEventName": "PreToolUse", "additionalContext": nudge}
        print(json.dumps({"hookSpecificOutput": output}))


if __name__ == "__main__":
    main()
