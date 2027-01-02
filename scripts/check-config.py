#!/usr/bin/env -S python3 -I
"""Check what `claude plugin validate` misses in this repository's Claude Code config."""

import argparse
import itertools
import json
import os
import posixpath
import re
import shlex
import subprocess
import sys
import urllib.parse
from pathlib import Path, PurePosixPath
from typing import NamedTuple

try:
    import yaml
except ModuleNotFoundError:
    print("check-config: PyYAML is missing. Run: uv run --locked python scripts/check-config.py", file=sys.stderr)
    sys.exit(2)

DESCRIPTION = """\
Checks the Claude Code config in a Git repository, and names every fault with its file:

  - frontmatter that YAML cannot read, in a SKILL.md, agent, rule or output style
  - a frontmatter field that the official page for that kind of file does not list
  - a `name` that is not the skill's folder name, or the agent's or style's file name
  - a hook or other command that uses a file of this repository that is not there, in
    .claude/settings.json, .claude/settings.local.json or a plugin's hooks/hooks.json
  - a script outside tests/ that no file in tests/ names
  - a script that is not executable in Git
  - a path in a skill's Markdown to a file that is not in the repository

A script is a file with a shell or Python extension, or with a shebang line. Only
files that Git tracks count. A file that cannot be read is a fault too.
Exits 1 if there is a fault, and 2 if it cannot check at all.
"""

RULE_FOR_HOOKS = """\
Which paths in a hook or other command have to be in the repository:

  - one after $CLAUDE_PROJECT_DIR/, or ${CLAUDE_PLUGIN_ROOT}/ in a plugin, wherever it
    stands in the command, except as the target of a redirection
  - in the settings, a relative one with a script's extension that starts with ./ or a
    folder of this repository, until a `cd` to anywhere but the project itself

A file that a command makes or removes belongs in .gitignore: what Git ignores is not
checked. Nor is a path with another variable or a pattern in it.
"""

RULE_FOR_PATHS = """\
Which paths in a skill's Markdown are looked up, in prose and in code blocks alike:

  - the target of a link, if it has a file extension
  - what follows ${CLAUDE_SKILL_DIR}/ or ${CLAUDE_PLUGIN_ROOT}/, or $NAME/ or <NAME>/
    where the skill sets NAME from one of those two; it has to be in that folder
  - a path with a folder and a file extension, if its first folder is one that skills
    usually have (references, scripts, ...), or is in one of the places below

The places are the file's folder, its skill, its plugin, any skill named on the same
line (as `skill`, or `plugin:skill`), and the repository's root.

Two kinds of mention are never checked, even when they name a file of this repository,
because they look the same as an example or as prose: a bare file name outside a link
(guide.md), and a path without a file extension (scripts/tool). If such a file is
renamed or deleted, nothing here says so.

Also skipped: addresses, placeholders and patterns, folders, absolute and home paths,
files that Git ignores, and the paths that any project may have, such as
.claude/settings.json or .github/, since a skill means the project that it runs in.
--list-skipped prints everything that was skipped, with the reason.
"""

EXAMPLE = """\
Example:
  uv run --locked python scripts/check-config.py
"""

EXECUTABLE_MODE = "100755"
SYMLINK_MODE = "120000"
SUBMODULE_MODE = "160000"
TEXT_SUFFIXES = {".json", ".md"}
SCRIPT_SUFFIXES = {".bash", ".py", ".sh"}
TESTS_FOLDER = "tests/"
ABSENT = "is not in the repository"

SETTINGS_FILES = {".claude/settings.json", ".claude/settings.local.json"}
HOOK_SCRIPT_SUFFIXES = SCRIPT_SUFFIXES | {".js"}
PATH_FROM_PROJECT = re.compile(r"\$(?:\{CLAUDE_PROJECT_DIR\}|CLAUDE_PROJECT_DIR)(?:/(?P<path>.*))?$")
PATH_FROM_PLUGIN = re.compile(r"\$(?:\{CLAUDE_PLUGIN_ROOT\}|CLAUDE_PLUGIN_ROOT)(?:/(?P<path>.*))?$")

SKILLS_FOLDER = ".claude/skills/"
# Listed so that deleting one of them whole does not turn every mention of its files into a skipped one.
USUAL_SKILL_FOLDERS = {"assets", "procedures", "references", "scripts", "templates"}
# A skill that names one of these means the project it runs in, whether or not this repository has one too.
PATHS_OF_ANY_PROJECT = (
    ".claude/CLAUDE.md",
    ".claude/settings.json",
    ".claude/settings.local.json",
    ".github/",
    "docs/",
)
CONTAINER_BY_CLAUDE_VARIABLE = {"CLAUDE_SKILL_DIR": "a skill", "CLAUDE_PLUGIN_ROOT": "a plugin"}

LINK = re.compile(
    r"\]\((?:<(?P<bracketed>[^<>]*)>|(?P<plain>[^()\s]*))"  # [text](target)
    r"|^\s{0,3}\[[^\]]+\]:\s*(?P<defined>\S+)"  # [label]: target
)
ADDRESS = re.compile(r"\b[A-Za-z][A-Za-z0-9+.-]*://[^\s<>()\"'`]*")
TOKEN = re.compile(r"(?:\$\{[^{}\s]*\}|<[A-Za-z][^<>\"=]*>|[\w.@~$+*?…{}/-])+")
EXTENSION = re.compile(r"[^/]\.[A-Za-z]\w*$")
PLACEHOLDER = re.compile(r"[<>{}$*?…]|\.\.\.|YYYY|^path/to/")
VARIABLE = re.compile(r"(?:\$\{(?P<braced>\w+)\}|\$(?P<bare>\w+)|<(?P<angled>\w+)>)/")
QUOTED_VARIABLE = re.compile(r'"(\$\{?\w+\}?)"(?=/)')
ASSIGNMENT = re.compile(
    r'\s*(?:export )?(?P<name>\w+)="?\$\{(?P<base>CLAUDE_SKILL_DIR|CLAUDE_PLUGIN_ROOT)\}"?(?P<rest>/[\w./-]+)?"?\s*$'
)


class Fault(NamedTuple):
    file: str
    line: int
    message: str

    def __str__(self):
        place = f"{self.file}:{self.line}" if self.line else self.file
        return f"{place}: {self.message}"


WHOLE_FILE = 0


class Kind(NamedTuple):
    """A kind of config file, with what its official page says about its frontmatter."""

    label: str
    page: str
    fields: frozenset
    needs_frontmatter: bool


SKILL = Kind(
    "skill",
    "https://code.claude.com/docs/en/skills.md",
    frozenset(
        {
            "name",
            "description",
            "when_to_use",
            "argument-hint",
            "arguments",
            "disable-model-invocation",
            "user-invocable",
            "allowed-tools",
            "disallowed-tools",
            "model",
            "effort",
            "context",
            "agent",
            "background",
            "hooks",
            "paths",
            "shell",
            "metadata",
            "license",
            "compatibility",
        }
    ),
    needs_frontmatter=True,
)
AGENT = Kind(
    "agent",
    "https://code.claude.com/docs/en/sub-agents.md",
    frozenset(
        {
            "name",
            "description",
            "tools",
            "disallowedTools",
            "model",
            "permissionMode",
            "maxTurns",
            "autoCompactWindow",
            "skills",
            "mcpServers",
            "hooks",
            "memory",
            "background",
            "omitClaudeMd",
            "effort",
            "isolation",
            "color",
            "initialPrompt",
            "experimental",
        }
    ),
    needs_frontmatter=True,
)
RULE = Kind(
    "rule",
    "https://code.claude.com/docs/en/memory.md",
    frozenset({"paths"}),
    needs_frontmatter=False,
)
OUTPUT_STYLE = Kind(
    "output style",
    "https://code.claude.com/docs/en/output-styles.md",
    frozenset({"name", "description", "keep-coding-instructions", "force-for-plugin"}),
    needs_frontmatter=False,
)


class Repository:
    """The files that Git tracks, as they are on disk."""

    def __init__(self, folder):
        self.root = Path(self._git(folder, "rev-parse", "--show-toplevel").rstrip("\n"))
        self.modes = {}
        for entry in self._git(self.root, "ls-files", "--stage", "-z").split("\0")[:-1]:
            details, path = entry.split("\t", 1)
            self.modes[path] = details.split()[0]
        self.folders = {str(parent) for path in self.modes for parent in PurePosixPath(path).parents}
        self.contents = {}
        self.unreadable = {}
        for path in self.modes:
            self._load(path)

    @staticmethod
    def _git(folder, *arguments):
        result = subprocess.run(["git", "-C", str(folder), *arguments], capture_output=True, check=True)
        return result.stdout.decode(errors="surrogateescape")

    def _load(self, path):
        if self.modes[path] == SUBMODULE_MODE or (self.root / path).is_dir():
            return
        try:
            content = (self.root / path).read_bytes()
            if PurePosixPath(path).suffix in TEXT_SUFFIXES:
                content.decode()
        except OSError as error:
            self.unreadable[path] = error.strerror
        except UnicodeDecodeError as error:
            self.unreadable[path] = f"it is not UTF-8 text ({error.reason} at byte {error.start})"
        else:
            self.contents[path] = content

    def texts(self, paths):
        """Yield each path with its text. One that cannot be read is reported by check_readable."""
        for path in paths:
            if path in self.contents:
                yield path, self.contents[path].decode()

    def problem_with(self, path):
        """Say why a path is not a file or folder of the repository, or return None when it is one."""
        if path in self.folders:
            return None
        is_on_disk = (self.root / path).exists()
        if path in self.modes:
            return None if is_on_disk else "is tracked by Git but missing from disk"
        return "is on disk but not tracked by Git" if is_on_disk else ABSENT

    def is_ignored(self, path):
        """Say whether the repository's own .gitignore covers the path, so that it is made by a run."""
        command = ["git", "-C", str(self.root), "-c", "core.excludesFile=", "check-ignore", "--"]
        # A pattern for a folder matches one that is not on disk only when the path ends in a slash.
        return subprocess.run([*command, path, f"{path}/"], capture_output=True, check=False).returncode == 0

    def plugin_roots(self):
        manifest = ".claude-plugin/plugin.json"
        return {path.removesuffix(f"/{manifest}") for path in self.modes if path.endswith(f"/{manifest}")}


def check_readable(repository):
    for path, reason in repository.unreadable.items():
        yield Fault(path, WHOLE_FILE, f"cannot be read: {reason}")


def kind_of(path, containers):
    """Return the kind of config file that Claude Code takes this path for, or None."""
    if PurePosixPath(path).name == "SKILL.md":
        return SKILL
    if not path.endswith(".md"):
        return None
    if path.startswith(".claude/rules/"):
        return RULE
    for container in containers:
        if path.startswith(f"{container}/agents/"):
            return AGENT
        if path.startswith(f"{container}/output-styles/"):
            return OUTPUT_STYLE
    return None


class FrontmatterError(Exception):
    def __init__(self, message, line):
        super().__init__(message)
        self.line = line


def read_frontmatter(text):
    """Return the fields and the line that each is on, or None for a file without frontmatter."""
    byte_order_mark = "\ufeff"
    first, *rest = [line.rstrip() for line in text.removeprefix(byte_order_mark).split("\n")]
    if first != "---":
        return None
    if "---" not in rest:
        raise FrontmatterError('has no closing "---"', 1)
    source = "\n".join(rest[: rest.index("---")])
    # YAML counts lines from 0, and the file's first line is the "---" above the YAML.
    yaml_line_to_file_line = 2
    try:
        fields = yaml.safe_load(source)
        node = yaml.compose(source, Loader=yaml.SafeLoader)
    except yaml.MarkedYAMLError as error:
        mark = error.problem_mark or error.context_mark
        line = mark.line + yaml_line_to_file_line
        raise FrontmatterError(f"is not valid YAML: {error.problem}", line) from error
    except (yaml.YAMLError, ValueError) as error:
        raise FrontmatterError(f"is not valid YAML: {error}", 1) from error
    if fields is None:
        return {}, {}
    if not isinstance(fields, dict):
        raise FrontmatterError('is not a list of "field: value" lines', 1)
    lines = {}
    for key, _ in node.value:
        line = key.start_mark.line + yaml_line_to_file_line
        # PyYAML keeps the last of the two and says nothing.
        if key.value in lines:
            raise FrontmatterError(f'has the field "{key.value}" twice', line)
        lines[key.value] = line
    return fields, lines


def expected_name(path, kind):
    return PurePosixPath(path).parent.name if kind is SKILL else PurePosixPath(path).stem


def check_frontmatter(repository):
    containers = {".claude", *repository.plugin_roots()}
    kinds = {path: kind_of(path, containers) for path in repository.modes}
    for path, text in repository.texts(path for path, kind in kinds.items() if kind):
        kind = kinds[path]
        try:
            frontmatter = read_frontmatter(text)
        except FrontmatterError as error:
            yield Fault(path, error.line, f"the frontmatter {error}")
            continue
        if frontmatter:
            yield from check_fields(path, kind, *frontmatter)
        elif kind.needs_frontmatter:
            yield Fault(path, 1, f'has no frontmatter: the first line of this {kind.label} must be "---"')


def check_fields(path, kind, fields, lines):
    for field in fields:
        if field not in kind.fields:
            message = f'"{field}" is not a frontmatter field of a file of this kind ({kind.label}): see {kind.page}'
            yield Fault(path, lines.get(field, 1), message)
    name = expected_name(path, kind)
    if "name" in fields and "name" in kind.fields and str(fields["name"]) != name:
        source = "folder" if kind is SKILL else "file"
        message = f'the name "{fields["name"]}" does not match the {source} name "{name}"'
        yield Fault(path, lines.get("name", 1), message)


def hook_files(repository):
    """Map each file that holds hooks to the form of its paths, their folder, and how a relative one starts."""
    root_folders = {folder for folder in repository.folders if "/" not in folder}
    files = {path: (PATH_FROM_PROJECT, "", root_folders) for path in repository.modes if path in SETTINGS_FILES}
    for path in repository.modes:
        if path.endswith("/hooks/hooks.json"):
            # A relative path in a plugin's command is in the user's project.
            files[path] = (PATH_FROM_PLUGIN, path.removesuffix("/hooks/hooks.json"), set())
    return files


def commands_in(settings):
    """Yield the command and arguments of every hook, status line or other command, however deep."""
    if isinstance(settings, dict):
        if isinstance(settings.get("command"), str):
            yield settings["command"], settings.get("args")
        for value in settings.values():
            yield from commands_in(value)
    elif isinstance(settings, list):
        for value in settings:
            yield from commands_in(value)


def shell_words(script):
    lexer = shlex.shlex(script, posix=True, punctuation_chars=True)
    lexer.whitespace_split = True
    lexer.commenters = ""
    return list(lexer)


def paths_used(words, path_from_variable, first_folders):
    """Yield each path in the words that RULE_FOR_HOOKS counts. Relative ones start with one of the first folders."""
    relative_starts = first_folders
    for previous, word in itertools.pairwise(["", *words]):
        match = path_from_variable.search(word)
        if previous == "cd":
            relative_starts = first_folders if match and not match["path"] else set()
        if re.fullmatch(r"-[a-z]*c", previous):
            yield from paths_used(shell_words(word), path_from_variable, relative_starts)
        elif previous.endswith(("<", ">")):
            continue
        elif match:
            yield match["path"] or "."
        elif PurePosixPath(word).suffix in HOOK_SCRIPT_SUFFIXES and word.split("/")[0] in relative_starts:
            yield word


def check_hook_paths(repository):
    files = hook_files(repository)
    for file, text in repository.texts(files):
        path_from_variable, folder, first_folders = files[file]
        try:
            commands = list(commands_in(json.loads(text)))
        except json.JSONDecodeError as error:
            yield Fault(file, error.lineno, f"is not valid JSON: {error.msg}")
            continue
        for command, arguments in commands:
            try:
                # With args, no shell splits the command.
                words = [command, *map(str, arguments)] if isinstance(arguments, list) else shell_words(command)
                paths = list(paths_used(words, path_from_variable, first_folders))
            except ValueError as error:
                line = line_of(json.dumps(command)[1:-1], text)
                yield Fault(file, line, f"the shell could not read this hook command: {error}: {command}")
                continue
            for path in paths:
                target = posixpath.normpath(posixpath.join(folder, path))
                problem = repository.problem_with(target)
                if problem and not PLACEHOLDER.search(path) and not repository.is_ignored(target):
                    message = f"a command here uses {target}, which {problem}. If a run makes it, add it to .gitignore"
                    yield Fault(file, line_of(path, text), message)


class Mention(NamedTuple):
    """A path, or something that looks like one, in a skill's Markdown."""

    file: str
    line: int
    text: str
    is_link: bool


class Judgement(NamedTuple):
    """What was decided about a mention: a reason to skip it, a problem, or neither when its file is there."""

    mention: Mention
    skip_reason: str | None = None
    problem: str | None = None


def nearest(path, folders):
    """Return the closest folder above the path that is one of these, or None."""
    return next((str(parent) for parent in PurePosixPath(path).parents if str(parent) in folders), None)


class SkillPaths:
    """Finds the paths in the skills' Markdown and looks each one up."""

    def __init__(self, repository):
        self.repository = repository
        self.plugins = repository.plugin_roots()
        self.skills = {str(PurePosixPath(path).parent) for path in repository.modes if path.endswith("/SKILL.md")}
        self.extensions = {PurePosixPath(path).suffix for path in repository.modes} - {""}
        markdown = (path for path in repository.modes if path.startswith(SKILLS_FOLDER) and path.endswith(".md"))
        self.lines = {path: text.split("\n") for path, text in repository.texts(markdown)}
        self.folders_by_skill_name = self._name_skills()
        names = "|".join(map(re.escape, self.folders_by_skill_name))
        self.skill_name = re.compile(rf"(?<![\w:-])(?:{names})(?![\w-]|:\w)") if names else None
        # Keyed by the skill or plugin that the variable belongs to, and the variable's name.
        self.folder_by_variable = {(skill, "CLAUDE_SKILL_DIR"): skill for skill in self.skills}
        self.folder_by_variable |= {(plugin, "CLAUDE_PLUGIN_ROOT"): plugin for plugin in self.plugins}
        self._add_variables_that_skills_set()

    def _name_skills(self):
        """Map each skill's name, as `skill` or `plugin:skill`, to the folders its files are in."""
        folders_by_name = {}
        for skill in self.skills:
            name = PurePosixPath(skill).name
            plugin = nearest(skill, self.plugins)
            if plugin:
                folders_by_name[f"{PurePosixPath(plugin).name}:{name}"] = [skill, plugin]
            else:
                folders_by_name[name] = [skill]
        return folders_by_name

    def _add_variables_that_skills_set(self):
        for file, lines in self.lines.items():
            for assignment in filter(None, map(ASSIGNMENT.match, lines)):
                base = self._folder_of_variable(assignment["base"], file)
                if base:
                    owner = nearest(file, self.skills | self.plugins)
                    folder = posixpath.normpath(base + (assignment["rest"] or ""))
                    self.folder_by_variable[owner, assignment["name"]] = folder

    def _folder_of_variable(self, name, file):
        """Return the folder that the variable stands for in the file, or None when nothing says."""
        for owner in (nearest(file, self.skills), nearest(file, self.plugins)):
            if (owner, name) in self.folder_by_variable:
                return self.folder_by_variable[owner, name]
        return None

    def judgements(self):
        for file, lines in self.lines.items():
            for number, line in enumerate(lines, start=1):
                for mention in self._mentions(file, number, line):
                    yield self._judge(mention, line)

    def _mentions(self, file, number, line):
        line = QUOTED_VARIABLE.sub(r"\1", line)
        for link in LINK.finditer(line):
            target = link["bracketed"] or link["plain"] or link["defined"] or ""
            if target and not target.startswith("#"):
                yield Mention(file, number, urllib.parse.unquote(target), is_link=True)
        line = LINK.sub(" ", line)
        for address in ADDRESS.findall(line):
            yield Mention(file, number, address, is_link=False)
        for token in TOKEN.findall(ADDRESS.sub(" ", line)):
            text = token.lstrip("*@").rstrip("*.")
            if text.endswith("_"):
                text = text.strip("_")
            if "/" in text.lstrip("/") or PurePosixPath(text).suffix in self.extensions:
                yield Mention(file, number, text, is_link=False)

    def _judge(self, mention, line):
        """Apply the rule in RULE_FOR_PATHS."""
        path = mention.text.split("#")[0]
        if ADDRESS.match(path) or path.startswith("mailto:"):
            return Judgement(mention, "an address")
        variable = VARIABLE.match(path)
        if variable:
            return self._judge_after_variable(mention, variable, path[variable.end() :])
        if PLACEHOLDER.search(path):
            return Judgement(mention, "a placeholder or a pattern")
        path = path.removeprefix("./")
        folders = self._folders_to_search(mention.file, path, line)
        skip_reason = self._reason_to_skip(path, folders, mention.is_link)
        return Judgement(mention, skip_reason) if skip_reason else self._look_up(mention, path, folders)

    def _judge_after_variable(self, mention, variable, path):
        name = variable["braced"] or variable["bare"] or variable["angled"]
        folder = self._folder_of_variable(name, mention.file)
        container = CONTAINER_BY_CLAUDE_VARIABLE.get(name)
        if folder is None and container:
            return Judgement(mention, problem=f"this file is not in {container}, so {name} has no folder")
        if folder is None:
            return Judgement(mention, "a variable or placeholder that no skill sets from its own folder")
        if PLACEHOLDER.search(path):
            return Judgement(mention, "a placeholder or a pattern")
        return self._look_up(mention, path, [folder])

    def _folders_to_search(self, file, path, line):
        named = self.skill_name.findall(line) if self.skill_name else []
        folders = [
            posixpath.dirname(file),
            nearest(file, self.skills),
            nearest(file, self.plugins),
            *(folder for name in named for folder in self.folders_by_skill_name[name]),
            None if path.startswith(PATHS_OF_ANY_PROJECT) else "",
        ]
        return [folder for folder in folders if folder is not None]

    def _reason_to_skip(self, path, folders, is_link):
        if path.startswith(("/", "~")):
            return "outside any repository"
        if not EXTENSION.search(path):
            return "a folder, or no file extension"
        if is_link:
            return None
        first_folder, slash, _ = path.partition("/")
        if not slash:
            return "a bare file name"
        if first_folder in {"..", *USUAL_SKILL_FOLDERS}:
            return None
        if any(posixpath.join(folder, first_folder) in self.repository.folders for folder in folders):
            return None
        if path.startswith(PATHS_OF_ANY_PROJECT):
            return "a path that any project may have"
        return "a first folder that is not in this repository"

    def _look_up(self, mention, path, folders):
        targets = [posixpath.normpath(posixpath.join(folder, path)) for folder in folders]
        problems = {target: self.repository.problem_with(target) for target in targets}
        if None in problems.values():
            return Judgement(mention)
        if self.repository.is_ignored(path):
            return Judgement(mention, "a file that Git ignores, so a run makes it")
        near_misses = [f"{target} {problem}" for target, problem in problems.items() if problem != ABSENT]
        places = ", ".join(folder or "the repository's root" for folder in dict.fromkeys(folders))
        absent = f"{ABSENT}; looked in {places}"
        # Nothing tells a broken mention from a file in the user's own project, so the author has to say.
        if not VARIABLE.match(mention.text):
            absent += f". Correct the path, or write <project>/{path} if it is in the user's own project"
        return Judgement(mention, problem="; ".join(near_misses) or absent)


def check_mentioned_paths(judgements):
    for mention, _, problem in judgements:
        if problem:
            yield Fault(mention.file, mention.line, f"mentions {mention.text}: {problem}")


def line_of(part, text):
    """Return the first line that holds the part, or WHOLE_FILE when none does."""
    before, found, _ = text.partition(part)
    return before.count("\n") + 1 if found else WHOLE_FILE


def scripts_in(repository):
    for path, mode in repository.modes.items():
        has_shebang = repository.contents.get(path, b"").startswith(b"#!")
        if mode != SYMLINK_MODE and (has_shebang or PurePosixPath(path).suffix in SCRIPT_SUFFIXES):
            yield path


def check_scripts_are_tested(repository):
    tests = [content for path, content in repository.contents.items() if path.startswith(TESTS_FOLDER)]
    for path in scripts_in(repository):
        if path.startswith(TESTS_FOLDER):
            continue
        name = PurePosixPath(path).name
        whole_name = re.compile(rb"(?<![\w.-])" + re.escape(os.fsencode(name)) + rb"(?![\w-])")
        if not any(whole_name.search(test) for test in tests):
            yield Fault(path, WHOLE_FILE, f'is a script without a test: no file in {TESTS_FOLDER} names "{name}"')


def check_scripts_can_run(repository):
    for path in scripts_in(repository):
        if repository.modes[path] != EXECUTABLE_MODE:
            message = f"is a script that is not executable in Git: run chmod +x {shlex.quote(path)} and stage it"
            yield Fault(path, WHOLE_FILE, message)


CHECKS = (
    check_readable,
    check_frontmatter,
    check_hook_paths,
    check_scripts_are_tested,
    check_scripts_can_run,
)


def parse_arguments():
    parser = argparse.ArgumentParser(
        description=DESCRIPTION,
        epilog=f"{RULE_FOR_HOOKS}\n{RULE_FOR_PATHS}\n{EXAMPLE}",
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument(
        "--list-skipped",
        action="store_true",
        help="print every path in a skill's Markdown that was not looked up, and why, instead of the faults",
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
    except (OSError, subprocess.CalledProcessError) as error:
        reason = error.stderr.decode().strip() if isinstance(error, subprocess.CalledProcessError) else error
        print(f"check-config: cannot list the files that Git tracks: {reason}", file=sys.stderr)
        return 2
    judgements = list(SkillPaths(repository).judgements())
    skipped = [judgement for judgement in judgements if judgement.skip_reason]
    if arguments.list_skipped:
        for mention, skip_reason, _ in skipped:
            print(f"{mention.file}:{mention.line}: {mention.text}: {skip_reason}")
        return 0
    faults = {fault for check in CHECKS for fault in check(repository)}
    faults.update(check_mentioned_paths(judgements))
    for fault in sorted(faults):
        print(fault)
    print(f"Paths in skills: {len(judgements) - len(skipped)} looked up, {len(skipped)} skipped (see --list-skipped)")
    print(f"Faults: {len(faults)}")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
