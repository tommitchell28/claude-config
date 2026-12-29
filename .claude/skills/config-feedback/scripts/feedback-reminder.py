#!/usr/bin/env -S python3 -I
"""Hook for three events: remind a session once to consider filing config feedback."""

import contextlib
import hashlib
import json
import os
import sys
import time
from pathlib import Path

USAGE = """\
Usage: feedback-reminder.py < event.json

Hook for PreToolUse (Skill), UserPromptExpansion and Stop. Reads the hook event
JSON on stdin.

  PreToolUse, UserPromptExpansion
      Record that the session used orchestrate-ticket, reviewing-code,
      delegating-work, orchestrate:ticket, orchestrate:plan-batch,
      orchestrate:batch or config-feedback:file-issue. Prints nothing.
  Stop
      When one of these other than file-issue was used and file-issue was not,
      print JSON asking Claude to consider filing. Waits while subagents are
      still running.

Reminds once per session. Prints nothing otherwise, and always exits 0, so it
never keeps a session from stopping for longer than that one turn.

Environment:
  XDG_CACHE_HOME          Where the record of each session is kept, under
                          config-feedback/. Default: ~/.cache
  CLAUDE_CODE_ENTRYPOINT  Set by Claude Code. Unless it is "cli", the reminder
                          also asks for the closing message again, since a run
                          such as `claude -p` prints only the last message.
                          Undocumented: observed on Claude Code 2.1.358 as
                          "cli" in an interactive session and "sdk-cli" under
                          `claude -p`.

Example:
  echo '{"hook_event_name":"Stop","session_id":"s1","stop_hook_active":false}' |
    feedback-reminder.py
"""

SKILLS_THAT_YIELD_LESSONS = (
    "orchestrate-ticket",
    "reviewing-code",
    "delegating-work",
    "orchestrate:ticket",
    "orchestrate:plan-batch",
    "orchestrate:batch",
)
FILING_SKILL = "config-feedback:file-issue"
REMINDED = "reminded"

# "Keep waiting" is there because reviewing-code stops to ask the user, and a bare
# "carry on" would tell the session to go ahead without the answer.
REMINDER = (
    "This session used {skills}. A lesson about a skill, hook, rule or other config deployed "
    "from claude-config is worth filing when you can quote the config's words (or name the place "
    "where a rule is missing), show an event from this run with evidence, propose wording, and "
    "expect it to hold in other projects. If a lesson meets that bar, use the "
    "config-feedback:file-issue skill, without asking the user; if the user's instructions rule "
    "out GitHub writes, only name the lesson. If none does, {when_nothing_to_file}. If the work "
    "itself is unfinished, consider this at its end instead: carry on with the work, "
    "or keep waiting if you have asked the user something."
)
STOP_SILENTLY = "stop without comment"
LEAVE_IT_OUT = "say nothing about it"
REPEAT_CLOSING_MESSAGE = (
    " This run's caller may see only its last message, so whatever you decide, end by giving your "
    "closing message again, in full."
)

# Under `claude -p` the reply to the reminder replaces the printed result, so any
# other value, or none, gets the text that asks for the closing message again.
INTERACTIVE_ENTRYPOINT = "cli"

# Work that brings results back to the session. A background shell may be a
# server that never ends, so waiting for one could lose the reminder.
AGENT_TASK_TYPES = {"subagent", "workflow"}

MARKER_LIFETIME_SECONDS = 30 * 24 * 60 * 60


class SessionRecord:
    """What one session has done, as empty files, so parallel hooks cannot overwrite each other."""

    def __init__(self, session):
        cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
        self._folder = cache / "config-feedback"
        self._key = hashlib.sha256(session.encode()).hexdigest()

    def _marker(self, name):
        return self._folder / f"{self._key}.{name}"

    def holds(self, name):
        return self._marker(name).exists()

    def add(self, name):
        self._folder.mkdir(parents=True, exist_ok=True)
        self._prune()
        self._marker(name).touch()

    def _prune(self):
        oldest_kept = time.time() - MARKER_LIFETIME_SECONDS
        for marker in self._folder.iterdir():
            # Another session's hook may remove the same marker first.
            with contextlib.suppress(FileNotFoundError):
                if marker.stat().st_mtime < oldest_kept:
                    marker.unlink()


def skill_used(event):
    if event["hook_event_name"] == "UserPromptExpansion":
        return event["command_name"]
    return event["tool_input"]["skill"]


def record_use(event):
    skill = skill_used(event)
    if skill in (*SKILLS_THAT_YIELD_LESSONS, FILING_SKILL):
        SessionRecord(event["session_id"]).add(skill)


def is_waiting_for_agents(event):
    return any(task.get("type") in AGENT_TASK_TYPES for task in event.get("background_tasks") or [])


def reminder_text(skills):
    used = " and ".join(skills)
    is_interactive = os.environ.get("CLAUDE_CODE_ENTRYPOINT") == INTERACTIVE_ENTRYPOINT
    if is_interactive:
        return REMINDER.format(skills=used, when_nothing_to_file=STOP_SILENTLY)
    return REMINDER.format(skills=used, when_nothing_to_file=LEAVE_IT_OUT) + REPEAT_CLOSING_MESSAGE


def claim_reminder(event):
    """Return the reminder and record it as given, or None when none is due."""
    if event.get("stop_hook_active") or is_waiting_for_agents(event):
        return None
    record = SessionRecord(event["session_id"])
    skills = [skill for skill in SKILLS_THAT_YIELD_LESSONS if record.holds(skill)]
    if not skills or record.holds(FILING_SKILL) or record.holds(REMINDED):
        return None
    record.add(REMINDED)
    return reminder_text(skills)


def main():
    if sys.argv[1:2] in (["-h"], ["--help"]):
        print(USAGE, end="")
        return
    try:
        event = json.load(sys.stdin)
        if event["hook_event_name"] != "Stop":
            record_use(event)
            return
        reminder = claim_reminder(event)
    except Exception as error:  # A reminder must never get in the way of the session.
        print(f"feedback-reminder: {error!r}; no reminder given.", file=sys.stderr)
        return
    if reminder:
        output = {"hookEventName": "Stop", "additionalContext": reminder}
        print(json.dumps({"hookSpecificOutput": output}))


if __name__ == "__main__":
    main()
