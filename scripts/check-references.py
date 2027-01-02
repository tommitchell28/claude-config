#!/usr/bin/env -S python3 -I
"""Find the references to skills that no longer resolve in this repository's text files."""

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path, PurePosixPath
from typing import NamedTuple

DESCRIPTION = """\
Checks the names of skills in every text file that Git tracks, except in tests/ and
.claude/plans/, and names every fault with its file and line:

  - an unknown skill of a known plugin, such as invoice:send where the plugin "invoice"
    has no skill "send". A plugin is known if it is in .claude/skills/ or in
    third-party-skills.json
  - a retired name: one that a skill had in the history of HEAD, and that none has now.
    A skill in a plugin counts under its full name, such as invoice:send
  - a missing heading: `invoice:send`, "Reporting" where the SKILL.md of invoice:send has
    no heading "Reporting"

Exits 1 if there is a fault, and 2 if it cannot check at all, as in a shallow clone, which
lacks the history.
"""

RULES = """\
What counts as a reference:

  - Only a whole name does, not a part of a longer word, a path, an address or the name of
    another plugin's skill. A slash command (/invoice:send) counts.
  - A skill is there now if its SKILL.md is both tracked by Git and on disk.
  - A retired name that is now the name of a plugin is no fault, since text may speak of
    the plugin.
  - A heading is one that starts with #, outside fenced code blocks. It has to match
    exactly.

Files that are not UTF-8 text, symlinks and submodules are skipped.
"""

LIMITS = """\
What is not caught:

  - a misspelt name without a plugin in front of it, such as invoise-sender
  - a skill after a plugin's name that does not start with a small letter, since that is
    more often a port (invoice:8080) or a key (invoice:SourceId)
  - a heading of a third-party skill, whose text is not in this repository
  - a second heading after the same name (`invoice:send`, "Reporting" and "Limits")
  - a path to a skill's file. scripts/check-config.py looks up those in the skills' Markdown
  - a heading that is only a line starting with # in the frontmatter or an HTML comment

What is reported though it may be right:

  - a retired name that is also an ordinary word, wherever that word stands
  - an agent of a plugin (invoice:clerk), as an unknown skill
"""

EXAMPLE = """\
Example:
  uv run --locked python scripts/check-references.py
"""

SKILLS_FOLDER = ".claude/skills"
SKILL_FILE = re.compile(rf"{re.escape(SKILLS_FOLDER)}/(?:([^/]+)/skills/)?([^/]+)/SKILL\.md")
PLUGIN_FILE = re.compile(rf"{re.escape(SKILLS_FOLDER)}/([^/]+)/\.claude-plugin/plugin\.json")
THIRD_PARTY_FILE = "third-party-skills.json"
SKIPPED_FOLDERS = ("tests/", ".claude/plans/")

# The second half is for a slash command: its "/" starts a word, where that of a path follows one.
NAME_START = r"(?:(?<![\w:/.#-])|(?<=/)(?<![\w:/.~@>})-]/))"
NAME_END = r"(?![\w/-]|[:.]\w)"
MATCHES_NOTHING = r"(?!)"

HEADING = re.compile(r" {0,3}#{1,6}\s+(?P<text>.*?)(?:\s+#+)?\s*")
# The text after backticks cannot hold another one, or the line is inline code.
FENCE = re.compile(r"\s*(?P<marks>`{3,}(?=[^`]*$)|~{3,})(?P<rest>.*)")


class Fault(NamedTuple):
    file: str
    line: int
    message: str

    def __str__(self):
        return f"{self.file}:{self.line}: {self.message}"


class Reference(NamedTuple):
    file: str
    line: int
    match: re.Match


class CannotCheckError(Exception):
    pass


def git(folder, *arguments):
    result = subprocess.run(["git", "-C", str(folder), *arguments], capture_output=True, check=True)
    return result.stdout.decode(errors="surrogateescape")


def skill_name(path):
    """Return `skill` or `plugin:skill` for the path of a skill's SKILL.md, or None for another path."""
    match = SKILL_FILE.fullmatch(path)
    return ":".join(filter(None, match.groups())) if match else None


class Repository:
    """The files that Git tracks and that are on disk, and the skills that they and the history name."""

    def __init__(self, folder):
        self.root = Path(git(folder, "rev-parse", "--show-toplevel").rstrip("\n"))
        if git(self.root, "rev-parse", "--is-shallow-repository").strip() == "true":
            raise CannotCheckError(
                "this is a shallow clone, without the history that holds the retired names. "
                "Run git fetch --unshallow, or set fetch-depth: 0 on the checkout step of a workflow"
            )
        tracked = git(self.root, "ls-files", "-z").split("\0")[:-1]
        self.files = [path for path in tracked if (self.root / path).is_file()]
        self.texts = dict(self._read_texts())
        self.skill_files = {skill_name(path): path for path in self.files if skill_name(path)}
        self.third_party_skills = self._third_party_skills()
        self.skills = self.skill_files.keys() | self.third_party_skills
        own_plugins = {match[1] for match in map(PLUGIN_FILE.fullmatch, self.files) if match}
        self.third_party_plugins = {name.split(":")[0] for name in self.third_party_skills}
        self.plugins = own_plugins | self.third_party_plugins
        self.retired_names = self._names_in_history() - self.skills - self.plugins

    def _read_texts(self):
        for path in self.files:
            if (self.root / path).is_symlink():
                continue
            try:
                yield path, (self.root / path).read_bytes().decode()
            except UnicodeDecodeError:
                continue

    def _third_party_skills(self):
        if THIRD_PARTY_FILE not in self.files:
            return set()
        try:
            sources = json.loads((self.root / THIRD_PARTY_FILE).read_text(encoding="utf-8"))["sources"]
            return {
                f"{source['plugin']}:{PurePosixPath(entry).name}" for source in sources for entry in source["skills"]
            }
        except (ValueError, KeyError, TypeError) as error:
            raise CannotCheckError(f"{THIRD_PARTY_FILE} cannot be read: {type(error).__name__}: {error}") from error

    def _names_in_history(self):
        # By default, Git leaves out a merged branch that added and removed a skill, as it changed nothing in the end.
        options = ("-z", "--format=", "--name-only", "--no-renames", "--full-history")
        paths = git(self.root, "log", *options, "--", SKILLS_FOLDER)
        return set(filter(None, map(skill_name, paths.split("\0"))))

    def find(self, pattern):
        """Return every reference that the pattern finds outside the skipped folders."""
        return [
            Reference(path, text.count("\n", 0, match.start()) + 1, match)
            for path, text in self.texts.items()
            if not path.startswith(SKIPPED_FOLDERS)
            for match in re.finditer(pattern, text)
        ]


def any_of(names):
    return "|".join(map(re.escape, names)) or MATCHES_NOTHING


def find_plugin_references(repository):
    return repository.find(rf"{NAME_START}(?P<plugin>{any_of(repository.plugins)}):(?P<skill>[a-z][\w-]*){NAME_END}")


def find_heading_references(repository):
    return repository.find(rf'`/?(?P<skill>{any_of(repository.skill_files)})`,\s+"(?P<heading>[^"\n]+)"')


def check_plugin_references(repository, references):
    for file, line, match in references:
        plugin, skill = match["plugin"], match["skill"]
        if f"{plugin}:{skill}" in repository.skills | repository.retired_names:
            continue
        if plugin in repository.third_party_plugins:
            problem = f"is not in {THIRD_PARTY_FILE}: correct the name, or add the skill there"
        else:
            problem = f'is unknown: the plugin "{plugin}" has no such skill that Git tracks. Correct the name'
        yield Fault(file, line, f'the skill "{plugin}:{skill}" {problem}')


def check_retired_names(repository):
    for file, line, match in repository.find(rf"{NAME_START}(?:{any_of(repository.retired_names)}){NAME_END}"):
        message = f'"{match[0]}" is no longer a skill: write the name of the one that replaced it, or remove this one'
        yield Fault(file, line, message)


def headings_in(text):
    headings = set()
    open_fence = None
    for line in text.splitlines():
        fence = FENCE.fullmatch(line)
        if open_fence:
            if fence and fence["marks"].startswith(open_fence) and not fence["rest"].strip():
                open_fence = None
        elif fence:
            open_fence = fence["marks"]
        elif heading := HEADING.fullmatch(line):
            headings.add(heading["text"])
    return headings


def check_heading_references(repository, references):
    for file, line, match in references:
        skill_file = repository.skill_files[match["skill"]]
        if skill_file in repository.texts and match["heading"] not in headings_in(repository.texts[skill_file]):
            yield Fault(file, line, f'{skill_file} has no heading "{match["heading"]}"')


def parse_arguments():
    parser = argparse.ArgumentParser(
        description=DESCRIPTION,
        epilog=f"{RULES}\n{LIMITS}\n{EXAMPLE}",
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument(
        "repository",
        nargs="?",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="a folder in the repository to check (default: the one that holds this script)",
    )
    return parser.parse_args()


def main():
    arguments = parse_arguments()
    try:
        repository = Repository(arguments.repository)
    except (CannotCheckError, OSError, subprocess.CalledProcessError) as error:
        reason = error.stderr.decode().strip() if isinstance(error, subprocess.CalledProcessError) else error
        print(f"check-references: cannot check: {reason}", file=sys.stderr)
        return 2
    # Prints the name of a file as Git gave it, even one that is not UTF-8.
    sys.stdout.reconfigure(encoding="utf-8", errors="surrogateescape")
    plugin_references = find_plugin_references(repository)
    heading_references = find_heading_references(repository)
    faults = {
        *check_plugin_references(repository, plugin_references),
        *check_retired_names(repository),
        *check_heading_references(repository, heading_references),
    }
    for fault in sorted(faults):
        print(fault)
    print(
        f"References to skills: {len(plugin_references)} as plugin:skill, {len(heading_references)} to a heading. "
        f"Retired names looked for: {len(repository.retired_names)}"
    )
    print(f"Faults: {len(faults)}")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
