#!/usr/bin/env -S python3 -I
"""Skeleton hook: logs the events it is given, to prove the plugin's hooks run.

Does nothing unless CONFIG_FEEDBACK_PROBE names a file to append to, so it is
silent in every ordinary session.
"""

import json
import os
import sys


def main() -> None:
    log_path = os.environ.get("CONFIG_FEEDBACK_PROBE")
    if not log_path:
        return
    event = json.load(sys.stdin)
    with open(log_path, "a", encoding="utf-8") as log:
        log.write(json.dumps(event) + "\n")
    if event.get("hook_event_name") == "Stop" and not event.get("stop_hook_active"):
        output = {
            "hookEventName": "Stop",
            "additionalContext": "Hook probe: reply with the single word PROBED.",
        }
        print(json.dumps({"hookSpecificOutput": output}))


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(f"feedback-reminder: {error}", file=sys.stderr)
