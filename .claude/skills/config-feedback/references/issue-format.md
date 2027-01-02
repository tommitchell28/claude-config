# Config Feedback Issue Format

The form of a `config-feedback` issue in `tommitchell28/claude-config`, and of a comment that adds evidence to one. The reader was not in the run and cannot see its project, so the text must stand on its own.

## What Counts as a Lesson

A lesson is about config deployed from `claude-config`: its skills, hooks, rules, output styles, agents and global `CLAUDE.md`. It needs all four of these:

| Part               | What it needs                                                                                                                  |
| ------------------ | ------------------------------------------------------------------------------------------------------------------------------ |
| The config's words | The line quoted word for word, with its file and section; or, where no line covers the fault, the named place for one          |
| An event           | Something that happened in this run, not something that could happen. Effort spent for nothing because of a line counts as one |
| Evidence           | An agent's words, exact error text, a count, a log line, the time or tokens spent                                              |
| A proposed change  | The line to add, cut, reword, merge or move, with its wording and its place                                                    |

**Generality test:** would the lesson hold in a repository with another language, layout and purpose? If it holds only in the run's project, it belongs in that project's own documents.

**Weaker observation:** passes the generality test but lacks one of the four parts, such as evidence that effort was wasted, or rests on a thin single occurrence. It goes at the end of an issue that is being filed anyway, and never causes one.

## Project Detail

The repository is public and the run's project is usually private.

- **Leave out** every password, token, key and other credential, whoever's it is: in an error text or a log line, `<token>` stands in its place.
- **Leave out** everything that identifies the project or its data: repository, project, company and person names, issue and pull request numbers, branch names, file paths, URLs, data values.
- **Inside a quote,** replace each with a placeholder that says what stood there: `<package>`, `<data folder>`, or `<…>` where even the kind would tell too much. The rest of the quote stays word for word.
- **Outside a quote,** describe it in general terms: "a TypeScript API", "a ticket that added images".
- **Keep** what belongs to `claude-config` itself: its skill names, file paths, wording and issue numbers.
- **Keep** what makes the evidence checkable without the project: counts, times, exit codes, tool names, agent roles and models.

## A New Issue

**Title:** the config the lessons are about, then the kind of run. Example: "Lessons for delegating-work and reviewing-code from an unattended documentation ticket".

**Body,** in this order:

1. **Opening lines:**
   - how many lessons, from what kind of run, on what date;
   - that project details are left out because the repository is public, and that quotes are exact except for `<…>`;
   - the run's scale: how many scouts, builders, verifiers and review lenses.
2. **One numbered section per lesson,** the most useful first. The heading states what went wrong. Under it:
   - **What the skill says** (or the rule, hook, output style): the quote, with file and section. Where no line covers the fault, the place for one.
   - **What the brief said:** the instruction the agent was given, quoted. Leave this part out when no brief was involved.
   - **What happened:** the events with their evidence. Mark a cause nobody confirmed as "Not established", and say when the fault was the brief's and not the config's.
   - **Did a line cover it?** "No", or which of these happened and what shows it. Where the run does not show which, "Not established".
     - **Missed:** the agent did not act on the line, and nothing shows it chose not to.
     - **Misread:** the agent took the line to mean something else.
     - **Set aside:** the agent knew the rule and chose not to follow it.
     - **Wrong:** the agent followed the line, and the line was at fault.
   - **Proposed change:** what to do with which line, the wording, and the file and section it goes in.
3. **Weaker observations,** lettered, each ending with what would confirm it.

## A Comment With New Evidence

For a lesson an open issue already holds. It holds no lesson the issue lacks: those go in a new issue.

1. **Opening lines:** the kind of run, its date and scale, and the same line about project details.
2. **One section per lesson borne out,** headed with the issue's own number for it: "Bears out lesson 2".
   - What happened this time, with evidence, and whether a line covered it, answered as in a new issue.
   - What it adds: the same cause again, a different cause, a case the proposed change would miss, or evidence against the lesson.
   - A better proposed change, only where the new evidence calls for one.

## Example Lesson

Made up, to show the form:

```markdown
## 1. "Report the result" got a verdict with no count

**What the skill says** (`example-skill`, "Reporting"):

> Run the tests and report the result.

**What the brief said,** following it:

> Run the tests in `<package>` and report the result.

**What happened:**

- Two of three builders (both Sonnet) replied "all tests pass" with no count.
- One of the two had run a single file. Its log ended "4 passed"; the full suite holds 212 tests.
- The verifier found this by running the suite again, which took 6 minutes.

**Did a line cover it?** Wrong: both builders followed the line, which does not ask for a count.

**Proposed change:** reword that line of `example-skill`:

> Run the tests and report the command, the number passed and the number failed.
```
