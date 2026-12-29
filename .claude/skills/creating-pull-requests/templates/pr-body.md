# PR Body Template

The PR body MUST follow this structure, in this order:

```markdown
## Linked issue

<closing keyword line(s) — `Closes #N`, `Refs #N`, cross-repo, or `None`>

## Summary

- <1-3 bullets describing what the PR changes and why>

## Test plan

- [ ] <verification step>
- [ ] <verification step>

🤖 Generated with [Claude Code](https://claude.com/claude-code)
```

## Rules

- Every section header is present, even when its content is `None`.
- The footer line is mandatory and verbatim.
- The Test plan is a markdown checkbox list, not prose.
- The Linked issue section accepts multiple lines for multi-issue PRs:
  ```
  Closes #68
  Closes #72
  Refs #15
  ```
- Cross-repo references use `owner/repo#N` syntax:
  ```
  Closes acme/app-repo#68
  ```

## Body-file invocation (default)

Write the body with the Write tool to a file outside the repo, such as the
session scratchpad, then pass the file:

```bash
gh pr create --title "the pr title" --body-file /path/to/pr-body.md
```

For draft PRs, add `--draft`. The file keeps formatting as written, with no
quoting to get wrong.

## Heredoc invocation (alternative)

A worktree-isolated session may refuse a compound command whose text names git
anywhere, body included, so use this form only outside one:

```bash
gh pr create --title "the pr title" --body "$(cat <<'EOF'
## Linked issue

Closes #68

## Summary

- <bullets>

## Test plan

- [ ] <step>

🤖 Generated with [Claude Code](https://claude.com/claude-code)
EOF
)"
```

The single-quoted `'EOF'` heredoc delimiter prevents shell expansion of
backticks, dollar signs, and other special characters inside the body.
Always use the quoted form.
