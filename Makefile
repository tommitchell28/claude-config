.PHONY: hooks

# Installs in the main clone even when run from a worktree, since the hook uses that copy.
hooks:
	cd "$$(dirname "$$(git rev-parse --path-format=absolute --git-common-dir)")" && npm ci --ignore-scripts
	git config core.hooksPath .githooks
