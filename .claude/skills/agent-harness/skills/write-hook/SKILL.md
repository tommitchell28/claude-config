---
name: write-hook
description: Writes, edits, reviews or debugs a Claude Code hook. Use when creating or changing a hook, or when one does not fire or misbehaves.
---

# Writing a Claude Code Hook

**Work from the official pages, never from memory.** Event names, fields and defaults change between releases.

| Page                                             | Holds                                                |
| ------------------------------------------------ | ---------------------------------------------------- |
| <https://code.claude.com/docs/en/hooks.md>       | Every event, its input and what it can decide        |
| <https://code.claude.com/docs/en/hooks-guide.md> | Worked examples, where hooks go, and troubleshooting |

They are too long to read whole. Download both with `curl` to a temporary folder, list their headings with `grep`, and read:

- the section for the event you are using;
- "Matcher patterns" and "Exit code output";
- "Block the action when a hook fails", for a hook that enforces a rule: by default, the action goes ahead when the hook crashes or times out;
- "Limitations and troubleshooting" in the guide, for a hook that misbehaves.

If a download fails or is not the hooks page, say so, and do not present what you remember as current.

## Before Writing

- **Ask only about what the request leaves unclear.** Decide the rest yourself, and everything when nobody is there to answer.
- **Never approve permissions automatically** unless the user asked for that in so many words. This covers any hook that returns `allow`.

## Testing

1. Pipe sample input for the event into the command, and check its output and exit code. Use one case that should trigger it and one that should not.
2. Trigger it in a real session, since the first step does not test the event or the matcher. Where you cannot, tell the user what to do to trigger it.
3. Where the repository tests its hooks, add a test.

For a hook that misbehaves, reproduce the fault before changing anything.

## Finishing

If asked only for a review, edit nothing and report what you would change. Otherwise report what the hook does, which file it is in, the decisions you made, and what you could not test.
