# HQ developer commands. Run `make help` to list them.
.PHONY: help bootstrap privacy-check

help: ## List the commands
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "} {printf "  %-15s %s\n", $$1, $$2}'

bootstrap: ## Turn on the privacy hooks (run once per clone)
	git config core.hooksPath .githooks
	chmod +x .githooks/* scripts/*.sh
	@test -f private/denylist.txt || echo "Note: private/denylist.txt is missing, so personal terms aren't checked (see CLAUDE.md)."

privacy-check: ## Check staged files and the git identity for personal data and secrets
	scripts/privacy-check.sh --staged
