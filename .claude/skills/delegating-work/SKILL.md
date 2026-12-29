---
name: delegating-work
description: How to delegate to subagents so the main session's context is spent on decisions - what a brief contains, which model does which kind of work, what a report holds, how to run several agents. Use before briefing a subagent to build, verify or gather facts, when acting as an orchestrator on long work, or when writing a plan or skill that briefs subagents.
---

# Delegating Work

The main session is the **orchestrator**: it reads the requirements, splits the work, writes each brief, judges each report and makes the decisions. Subagents read, build and check. The orchestrator's context is what runs out, so it holds conclusions and leaves file contents with the subagents.

## The Orchestrator's Own Work

- **Reads the requirements:** the issue or request, and the documents it names.
- **Asks for conclusions:** a subagent reads the code, the diff or the long output and reports what the orchestrator needs in order to decide.
- **Looks at evidence only to decide:** a screenshot, a failing output or one function, when:
  - a subagent proposes departing from a default;
  - two options are close;
  - a verifier raises a doubt.
- **Reads in full what sets rules for later work:** a design document or a set of standards a subagent drafted. The orchestrator answers for it.
- **Works directly when that is cheaper:** a handful of tool calls, or a lookup whose target is known, costs less than a brief and a report.

## Model by Kind of Work

Pass `model` on every Agent call. An agent without one inherits the orchestrator's model.

| Work                                                                                                                                                        | Model    |
| ----------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- |
| Building, design choices, fixing what checks, verification or review find, writing documents that set rules, verifying a BLOCKER or CRITICAL review finding | `opus`   |
| Scouting, fact gathering, running checks and reporting failures, captures, independent verification, git chores                                             | `sonnet` |

- **Fable is for the orchestrator.** A subagent runs on Fable only when the user asks for it.
- **A `fork` inherits the orchestrator's model and whole context.** Use one for a short side task only.

## Agent Type

- **`general-purpose` for any agent that writes, commits or must follow the repo's rules.** It is given the same `CLAUDE.md` files as the orchestrator.
- **`Explore` for locating code.** It cannot edit files and starts with no `CLAUDE.md`, so its brief states any rule it needs, such as a privacy rule.

## The Brief

A subagent knows the brief and the `CLAUDE.md` files, and nothing else from the conversation. A brief states:

- **For an agent that runs commands, a shell check first:** "run `pwd` and print the branch name; if the shell refuses or you are elsewhere, stop and report the refusal's exact text". In a worktree, the agent also confirms the shell rules in one line beside that check, before its first other command, since slips come in the first few commands.
- **The goal and where it fits:** the issue, this agent's part of it, and what is already done or ruled out. Check the diff before stating what has changed.
- **A fact the agent is to write into a document** is one you measured in full, or is marked "unchecked: confirm against the code before writing it, and say what you found". Another agent's report and your own quick look are both unchecked.
- **Where to start:** file paths and document sections by name. Point at them; the agent reads them itself.
- **What done means:** a condition the agent can check, such as "every acceptance criterion measured, with the number". A measured criterion has the same scope and method, in the same words, in the builder's and the verifier's briefs.
- **Its limits:** what to leave alone, whether it may commit, whether it is read-only, and a time budget, so it stops without being asked. Every agent, a builder included, is told which folders it must not list or open, the main checkout's data among them; "stay inside the worktree" is not enough. Say it in the form a command takes too, since a search or a git command reaches the content without opening the folder: "for `git grep`, add `-- . ':!<folder>'`", and for another session's worktree, "read no other branch through git". A count or check that needs such a folder is reported as a gap, unless the brief gives a way to read it.
- **The two or three rules that matter most for this job,** restated even though `CLAUDE.md` has them.
  - An agent that commits is told the commit rules, that a hook failure means stop and report, and to end each commit with its own session's attribution lines. Never copy yours into the brief: a builder on another model would credit the wrong one.
  - A brief for a worktree carries the rules of "In a Worktree" below.
  - The remaining repo rules are left to `CLAUDE.md`.
- **A refused command is reported with its exact text, never rephrased** to get round the refusal.
- **For an agent that starts a process:** stop what it started by process id. Where a wrapper such as `pnpm start` started it, stop the process group (`kill -- -<pgid>`), once `ps` shows the group holds nothing else. Never stop by port or name, which can stop another session's, and never use `kill 0` or `kill -1`. Leave nothing running, check that the port is free, and report how it was stopped.
- **For an agent that runs code from a scratch copy:** give the copy its own virtual environment, since a tool such as `uv run` there can re-point the worktree's. Copy the whole repository without its heavy folders, or name the sibling folders the tests read, and run the tests there once before changing anything.
- **For an agent with cloud access:** whether it may write, and a list in its report of every call that was not a read. Agents share the user's identity, so an outside write looks like theirs.
- **Sensitive values described by kind** ("two placeholder domains"), and no question whose answer is the value.
- **The report wanted:** its shape and a word limit, as below.
- **For a reviewer or verifier, the work and the requirement only.** An agent handed a conclusion returns it confirmed. Tell a verifier to measure: its brief names inputs to try and the steps that cannot be undone, asks for a failing case "by experiment, not from memory", and says of each suspected fault "reproduce it or say why you could not". "Be sceptical" and "you may run an experiment" get reading. A screenshot that differs is retaken at least three times, and the report gives how many takes differ.

## In a Worktree

The harness guards a worktree session and every agent launched from it, read-only ones too. Its rules may change, so the orchestrator and every agent keep these habits:

- **One plain git command per Bash call, with nothing else in it:** no `&&`, `;`, pipes, `$(...)` or `-C`, and no path into another checkout. Wrong: `git -C <path> status`. Right: `git status`.
- **The base branch's code goes into a scratch copy with `git archive`:** `git archive --format=tar --output=<file> <commit> <folder>` alone in one call, then `tar -x` in the next. Never file by file from a list.
- **Anything under `.github` is read with the Read, Grep or Glob tool.** A compound command may be refused when its text holds "git" anywhere, and `.github` does.
- **Text goes through a tool or a file, never a heredoc:** file text through Write or Edit, long text for `gh` through a body file, commit messages through `-m` flags, one per paragraph, the agent's own attribution trailers together in the last. Wrong: a heredoc, `sed -i` or a script that edits a file. Right: the Edit tool. A throwaway script is file text too, in any folder, ignored ones included: write it with the Write tool, then run it by path.
- **Never `git stash`:** the stash is shared between worktrees.
- **An agent launched with `isolation: "worktree"` writes only inside its own worktree and the scratchpad,** and so does any agent it launches. Give it paths there, and have the main session copy out whatever must outlast the worktree.

## The Report

- **Ask for:**
  - what changed: files, one line each;
  - what was decided and why;
  - what failed or was left undone;
  - open questions;
  - anything noticed outside the task.
- **Set a limit,** 300 to 400 words, with no file contents and no diffs.
- **A report is a claim:** a mistake arrives in the same confident tone as a finding.
- **Reports come back as text.** A subagent is told to return findings and to write no report file its brief does not name, so the orchestrator writes any other file that has to exist.

## Running Several Agents

- **One editing agent at a time in a working tree:** they share the tree, and commit hooks stash it.
- **Read-only agents run in parallel,** launched in one message. Agents that each start a browser, a server, an install or a test suite run one or two at a time, read-only or not and whichever worktree they are in, and a capture or timing that load can spoil runs alone.
- **Scout before building.** A read-only pass maps the files and records the state before any edit: captures, test counts, whatever the work will later be compared against.
- **A builder commits as it goes,** in small commits, when commits are allowed, and lists them in its report.
- **An agent that reports it could not run commands is replaced, not messaged.** Its working directory cannot be changed after launch.
- **Agents share one folder for heavy tool state.** When agents need a cache or data folder apart from the repo's default, make one and give every agent that path. Only one agent builds at a time, so they never clash; one folder each multiplies large caches until the disk fills.
- **A failure goes back to the agent that built it,** by SendMessage, while it still holds the context; a resumed agent answers only the question. A new slice gets a new agent.
- **Keep one timer while any agent is out.** A background agent reports only when it stops, so a stuck one looks busy.
  - It is a background `sleep` as long as the longest budget out, started again each time it fires. `TaskStop` it when no agent is out, and before the closing message.
  - When it fires, look for progress first: new commits or changed files. An agent that commits nothing, such as a verifier, shows neither: look at when its transcript was last written. One silent for longer than its longest single command is stuck.
  - A silent agent gets one SendMessage asking where it is, or telling a read-only one to report what it has, then a five-minute timer in the timer's place. A message arrives only at the agent's next tool round, so one stuck in a tool call never reads it: `TaskStop` it and launch a replacement with a narrower brief.
- **After a usage limit,** no agent restarts itself. Stop any task of this session still listed as running. Continue an agent with SendMessage and what you can see from outside: the branch's head and which output files exist. Resume a workflow from its journal. To time a wake-up, read `claude-usage-resets` in `${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}`: the status line hook writes four lines there, the 5-hour reset, the 7-day reset (both in Unix seconds), the 5-hour percentage used and the 7-day percentage used. Any of the last three may be empty. The hook writes only when it is given a 5-hour reset and the file does not already hold newer figures, so the file can be old: a 5-hour reset in the past means that window is over.
- **Verify independently, and again after every round of fixes.** An agent that did not do the work measures it against the requirement. A fix for a review finding can add a fault that only a second measurement finds.
- **When two agents disagree on a fact, measure it yourself,** rather than choosing between the reports.
- **An agent that weighs findings starts after the last verdict:** rating, grouping or filing them waits until the final severities are in one file, and its brief points at that file.
- **Before closing a pass, list the output files each agent promised** and check they exist: a reply can say a file was written when it was not.

## The Notes File

Keep one notes file in the scratchpad and give its path in every builder's brief. Each builder appends its decisions, departures from defaults, and gaps. Where its report shows it did not, append them from the report yourself. The pull request body and the closing message are written from this file, since the orchestrator's own memory of early work may have been compacted away.

For the same reason, append a lesson about config deployed from `claude-config` as soon as it is learned, with its evidence: the config's words quoted, what happened, and the exact text or counts. `config-feedback:file-issue` files from these notes at the end.

On a run long enough to meet a usage limit, record each agent as it is launched and each time its stage changes: its id, its branch and head, its stage and how to continue it.

## The Scratchpad

The scratchpad may sit on a memory-backed `/tmp` with a small quota. Delete large scratch folders before the closing message, and check free space (`df -h`) when an agent reports a full disk.
