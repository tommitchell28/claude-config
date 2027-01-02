---
name: write-skill
description: Writes, edits or reviews a skill for a coding agent. Use when creating a skill or changing an existing one.
---

# Writing a Skill

Whether you write, edit or review a skill, **every line in it has to earn its place**. A line does so when it:

- prevents something that went wrong without it;
- records a decision of the user's;
- gives a fact the agent cannot readily find.

Start small. There is no line limit: a process may need to be long, and a nudge should be short. A bigger skill needs a reason.

## Before Writing

- **Before an edit, read the whole skill.** Correct, reword or merge an existing line before adding one beside it.
- **Check that it should be a skill,** which is for knowledge or a procedure needed only sometimes.
  - A rule that must hold every time belongs in a hook.
  - A short fact needed in every session belongs in a rule or an instruction file, such as `CLAUDE.md` or `AGENTS.md`.
- **Ask only about what the request leaves unclear.** Decide the rest yourself, and everything when nobody is there to answer.
- **Grill the user first** when the skill needs real design work.

## Plugin and Name

A repository's own convention for skills wins over this section.

- **Put a new skill in a plugin,** even as its only skill. Join an existing plugin where one fits.
- **Keep the files it needs in the plugin too,** such as scripts, settings and references.
- **Choose plugin and skill names that read together,** as in `invoice:send`.
- **Never move or rename a skill as a side effect of a small edit.** Other files refer to it by name.
- **Name another skill only where the text needs it:** a step that runs it, code that matches on it, or a pointer that says what to do next. Use its exact name, since a description of the job can load the wrong skill.
- **Leave other skills out of a description,** unless the wrong one has been seen to load.
- **Use an invented name in an example.**

## Who Can Start It

By default, both the user and the agent can. Limit it to:

- **the user,** for an action whose timing they should control. Its description then costs no context, but no other skill can load it.
- **the agent,** for background knowledge that makes no sense as a command.

## Description

The description is the skill's interface, and it is loaded in every session unless only the user can start the skill.

- Say what the skill does and when to use it, plus any input or side effect the caller needs to know.
- Use the plain words people would say for the task, in the third person, with the main use first.
- Leave out quoted trigger phrases, lists of synonyms, internal detail and people's names.
- Add "not for…" only where the skill has been seen to load in place of another.

For example:

> Opens a GitHub pull request for the current branch, linked to the issue it resolves. Pushes the branch if needed. Use when work is ready to go up for review.

## Body

- **Put the most important instructions first.**
- **Be as exact as the task is fragile.** Give exact commands or wording only where a variation breaks something.
- **Give one default way,** not a list of options.
- **Add examples, error handling or troubleshooting** only where they earn their place.
- **Question every tie** to a tool, a project or a person. Keep a necessary one in one short section.
- **Move out what only some runs need.**
  - Say in `SKILL.md` what each file holds and when to read it.
  - Link every file from `SKILL.md`, not from another reference.
- **For advice on wording,** see `mattpocock:writing-for-agents` if it is installed.

## Finishing

If asked only for a review, edit nothing and report what you would change. Otherwise:

1. Go through the draft once and cut every line that does not earn its place.
2. Run the validator. [Claude Code](#claude-code) has one.
3. Report the decisions made and, for an edit, anything significant that was cut.

Use no review subagent or checklist, even where a general writing skill asks for one: what fails in real use comes back as feedback, and the skill grows from that. Trying the skill on a real task is optional, but worth it when exact wording matters.

## Claude Code

A plugin in `.claude/skills/` needs `.claude-plugin/plugin.json` and `skills/<skill>/SKILL.md`. The frontmatter fields are in the [documentation](https://code.claude.com/docs/en/skills.md). These facts catch people out:

- **The validator is `claude plugin validate <path>`.** The path is the plugin's folder or, for a skill outside a plugin, the `skills` folder that holds it.
- **Frontmatter mistakes show no error in the session.**
  - If it does not parse, the description is lost, though the skill still runs when typed by name.
  - A misspelt field is ignored.
- **All descriptions share 1% of the context window.** When they overflow it, those of the least-used skills are dropped.
- **A loaded skill stays in the conversation and is not read again,** so write standing instructions.
- **Compaction keeps only the first 5,000 tokens of a skill,** and 25,000 across all of them, so older ones can be dropped entirely.
- **A plugin's skill can be typed without the plugin's name,** as `/write-skill`, so its own name must make sense alone.
- **`disable-model-invocation: true`** lets only the user start a skill, and **`user-invocable: false`** only the agent.
- **`CLAUDE_PLUGIN_ROOT` inside `${}`** is the plugin's folder, for paths to its files. It is replaced everywhere in the text of a plugin's skill, even where the text only explains it.
- **Plugin names that start with `claude-`** are reserved.
