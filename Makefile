# Without this, a run stops at the first fault and hides the others.
MAKEFLAGS += --keep-going
SHELL := bash
.SHELLFLAGS := -euo pipefail -c

main_clone = $(shell dirname "$$(git rev-parse --path-format=absolute --git-common-dir)")
# A linked worktree usually has no node_modules of its own.
prettier = $(or $(wildcard node_modules/.bin/prettier),$(main_clone)/node_modules/.bin/prettier)
plugins = $(patsubst %/.claude-plugin/plugin.json,%,$(wildcard .claude/skills/*/.claude-plugin/plugin.json))
shfmt = uv run --locked shfmt

# Includes new files that are not yet added to Git. Leaves out tracked files that are
# deleted from the working copy. shfmt knows a script by its extension or shebang line.
define shell_scripts
git ls-files -z --cached --others --exclude-standard --deduplicate | \
	while IFS= read -r -d '' file; do \
		if [[ -f "$${file}" && ! -L "$${file}" ]]; then printf '%s\0' "$${file}"; fi; \
	done | \
	xargs -0 uv run --locked shfmt -f=0 --
endef

.PHONY: check format-check lint validate test format hooks
.PHONY: prettier-check shfmt-check ruff-format-check shellcheck ruff-check
.PHONY: plugins-check config-check references-check
.PHONY: need-prettier need-uv need-claude

check: format-check lint validate test

format-check: prettier-check shfmt-check ruff-format-check

lint: shellcheck ruff-check

validate: plugins-check config-check references-check

test: need-prettier need-uv
	scripts/run-tests.sh tests/*-test.sh

format: need-prettier need-uv
	"$(prettier)" --write --no-config .
	@echo "shfmt: format every shell script"
	@$(shell_scripts) | xargs -0 $(shfmt) -w --
	uv run --locked ruff format .

# Installs in the main clone even when run from a worktree, since the hook uses that copy.
# Without --reinstall, uv leaves a tool that was deleted or replaced as it is.
hooks: need-uv
	cd "$(main_clone)" && npm ci --ignore-scripts && uv sync --locked --reinstall
	git config core.hooksPath .githooks

prettier-check: need-prettier
	"$(prettier)" --check --no-config .

shfmt-check: need-uv
	@echo "shfmt: check every shell script"
	@$(shell_scripts) | xargs -0 $(shfmt) -d --

ruff-format-check: need-uv
	uv run --locked ruff format --check .

# Follows sourced files, as the pre-commit hook has to, so that both give the same answer.
shellcheck: need-uv
	@echo "shellcheck: check every shell script"
	@$(shell_scripts) | xargs -0 uv run --locked shellcheck --external-sources --

ruff-check: need-uv
	uv run --locked ruff check .

plugins-check: need-claude
	printf '%s\0' .claude/skills $(plugins) | xargs -0 -n 1 claude plugin validate

config-check: need-uv
	uv run --locked python scripts/check-config.py

references-check: need-uv
	uv run --locked python scripts/check-references.py

need-prettier:
	@if [[ ! -x "$(prettier)" ]]; then \
		echo "prettier is not installed. Install it with:"; \
		printf '  (cd %q && npm ci --ignore-scripts)\n' "$(main_clone)"; \
		exit 1; \
	fi >&2

need-uv:
	@if ! command -v uv >/dev/null; then \
		echo "uv is not installed. Install it with:"; \
		echo "  curl -LsSf https://astral.sh/uv/install.sh | sh"; \
		exit 1; \
	fi >&2

need-claude:
	@if ! command -v claude >/dev/null; then \
		echo "claude is not installed. Install it with:"; \
		echo "  curl -fsSL https://claude.ai/install.sh | bash"; \
		exit 1; \
	fi >&2
