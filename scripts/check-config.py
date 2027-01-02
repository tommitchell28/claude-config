#!/usr/bin/env -S python3 -I
"""Check what `claude plugin validate` misses in this repository's Claude Code config."""

import argparse
import json
import os
import posixpath
import re
import shlex
import subprocess
import sys
from pathlib import Path, PurePosixPath
from typing import NamedTuple

try:
    import yaml
except ModuleNotFoundError:
    sys.exit("check-config: PyYAML is missing. Run: uv run --locked python scripts/check-config.py")

DESCRIPTION = """\
Checks the Claude Code config in a Git repository, and names every fault with its file:

  - frontmatter that YAML cannot read, in a SKILL.md, agent, rule or output style
  - a frontmatter field that the official page for that kind of file does not list
  - a `name` that is not the skill's folder name, or the agent's or style's file name
  - a path that is not in the repository, in a hook or other command: one after
    $CLAUDE_PROJECT_DIR, or in .claude/, in .claude/settings.json or
    .claude/settings.local.json, or one after ${CLAUDE_PLUGIN_ROOT} in a plugin's
    hooks/hooks.json
  - a script outside tests/ that no file in tests/ names
  - a script that is not executable in Git

A script is a file with a shell or Python extension, or with a shebang line. Only files that Git tracks count. A file that cannot be read is a fault too.
Exits 1 if there is a fault, and 2 if it cannot check at all.
"""

EXAMPLE = """\
Example:
  uv run --locked python scripts/check-config.py
"""

EXECUTABLE_MODE = "100755"
SYMLINK_MODE = "120000"
SUBMODULE_MODE = "160000"
TEXT_SUFFIXES = {".json", ".md"}
SCRIPT_SUFFIXES = {".bash", ".py", ".sh", ".zsh"}
TESTS_FOLDER = "tests/"
SETTINGS_FILES = {".claude/settings.json", ".claude/settings.local.json"}
# A command in the settings usually starts in the project, so a bare .claude/ path is there too.
PROJECT_PREFIX = re.compile(r"\$(?:\{CLAUDE_PROJECT_DIR\}|CLAUDE_PROJECT_DIR(?!\w))/|^(?:\./)?(?=\.claude/)")
PLUGIN_PREFIX = re.compile(r"\$(?:\{CLAUDE_PLUGIN_ROOT\}|CLAUDE_PLUGIN_ROOT(?!\w))/")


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
            return None if is_on_disk else "Git tracks but is missing from disk"
        return "is on disk but not tracked by Git" if is_on_disk else "is not in the repository"

    def is_ignored(self, path):
        """Say whether the repository's own .gitignore covers the path, so that it is made by a run."""
        command = ["git", "-C", str(self.root), "-c", "core.excludesFile=", "check-ignore", "--quiet", "--", path]
        return subprocess.run(command, capture_output=True, check=False).returncode == 0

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
    first, *rest = [line.rstrip() for line in text.split("\n")]
    if first != "---":
        return None
    if "---" not in rest:
        raise FrontmatterError('has no closing "---"', 1)
    source = "\n".join(rest[: rest.index("---")])
    lines_before = 2
    try:
        fields = yaml.safe_load(source)
        node = yaml.compose(source, Loader=yaml.SafeLoader)
    except yaml.MarkedYAMLError as error:
        mark = error.problem_mark or error.context_mark
        raise FrontmatterError(f"is not valid YAML: {error.problem}", mark.line + lines_before) from error
    except (yaml.YAMLError, ValueError) as error:
        raise FrontmatterError(f"is not valid YAML: {error}", 1) from error
    if fields is None:
        return {}, {}
    if not isinstance(fields, dict):
        raise FrontmatterError('is not a list of "field: value" lines', 1)
    lines = {key.value: key.start_mark.line + lines_before for key, _ in node.value}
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
    """Yield each file that holds hooks, how its commands write a folder here, and which folder that is."""
    for path in repository.modes:
        if path in SETTINGS_FILES:
            yield path, PROJECT_PREFIX, ""
        elif path.endswith("/hooks/hooks.json"):
            yield path, PLUGIN_PREFIX, path.removesuffix("/hooks/hooks.json")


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


def with_inner_scripts(words):
    """Yield the words, and in place of a script after `-c`, the words of that script."""
    previous = ""
    for word in words:
        if re.fullmatch(r"-[a-z]*c", previous):
            yield from with_inner_scripts(shell_words(word))
        else:
            yield word
        previous = word


def paths_run(command, arguments, folder_prefix):
    """Yield each path that a hook gives after the prefix."""
    # With args, no shell splits the command.
    words = [command, *map(str, arguments)] if isinstance(arguments, list) else shell_words(command)
    for word in with_inner_scripts(words):
        prefix = folder_prefix.search(word)
        if prefix:
            yield word[prefix.end() :]


def check_hook_paths(repository):
    files = {path: (folder_prefix, folder) for path, folder_prefix, folder in hook_files(repository)}
    for file, text in repository.texts(files):
        folder_prefix, folder = files[file]
        try:
            commands = list(commands_in(json.loads(text)))
        except json.JSONDecodeError as error:
            yield Fault(file, error.lineno, f"is not valid JSON: {error.msg}")
            continue
        for command, arguments in commands:
            try:
                paths = list(paths_run(command, arguments, folder_prefix))
            except ValueError as error:
                line = line_of(json.dumps(command)[1:-1], text)
                yield Fault(file, line, f"the shell could not read this hook command: {error}: {command}")
                continue
            for path in paths:
                target = posixpath.normpath(posixpath.join(folder, path))
                problem = repository.problem_with(target)
                if problem and not repository.is_ignored(target):
                    yield Fault(file, line_of(path, text), f"a command here uses {target}, which {problem}")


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
        description=DESCRIPTION, epilog=EXAMPLE, formatter_class=argparse.RawDescriptionHelpFormatter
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
    faults = sorted({fault for check in CHECKS for fault in check(repository)})
    for fault in faults:
        print(fault)
    print(f"Faults: {len(faults)}")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
