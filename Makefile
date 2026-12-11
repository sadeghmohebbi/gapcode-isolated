SHELL := /bin/bash

IMAGE      ?= gapcode-isolated:latest
VOLUME     ?= gapcode-isolated-home
HELPER     := bin/gapcode-docker

GH_OWNER   ?= sadeghmohebbi
GH_REPO    ?= gapcode-isolated
VISIBILITY ?= public

# Free-form args, e.g. `make run ARGS="--model deepseek-v4.1-flash"`.
ARGS       ?=

.DEFAULT_GOAL := help

.PHONY: help build rebuild run login logout exec shell doctor reset \
        lint install uninstall info commit publish clean

help: ## Show this help
	@echo "GapCode isolated Docker"
	@echo
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
		| sort \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'
	@echo
	@echo "Variables: IMAGE=$(IMAGE) VOLUME=$(VOLUME)"

build: ## Build/refresh the image for your UID/GID
	IMAGE="$(IMAGE)" $(HELPER) build

rebuild: ## Rebuild the image from scratch (--no-cache)
	IMAGE="$(IMAGE)" $(HELPER) rebuild

run: ## Run GapCode in the current repo (ARGS forwarded)
	IMAGE="$(IMAGE)" VOLUME="$(VOLUME)" $(HELPER) $(ARGS)

login: ## Log in to the isolated GapCode home
	IMAGE="$(IMAGE)" VOLUME="$(VOLUME)" $(HELPER) login $(ARGS)

logout: ## Remove isolated credentials
	IMAGE="$(IMAGE)" VOLUME="$(VOLUME)" $(HELPER) logout $(ARGS)

exec: ## Run `gapcode exec` with a prompt (ARGS="...")
	@test -n "$(ARGS)" || { echo "usage: make exec ARGS='your prompt'"; exit 1; }
	IMAGE="$(IMAGE)" VOLUME="$(VOLUME)" $(HELPER) exec "$(ARGS)"

shell: ## Open a bash shell inside the container
	IMAGE="$(IMAGE)" VOLUME="$(VOLUME)" $(HELPER) shell

doctor: ## Run `gapcode doctor` in the container
	IMAGE="$(IMAGE)" VOLUME="$(VOLUME)" $(HELPER) doctor $(ARGS)

reset: ## Delete the isolated home volume (wipes auth/history)
	IMAGE="$(IMAGE)" VOLUME="$(VOLUME)" $(HELPER) reset

lint: ## Syntax-check the shell scripts
	@bash -n $(HELPER) && bash -n entrypoint.sh && echo "shell syntax OK"

install: ## Symlink the helper into ~/.local/bin
	@mkdir -p "$(HOME)/.local/bin"
	ln -sf "$(CURDIR)/$(HELPER)" "$(HOME)/.local/bin/gapcode-docker"
	@echo "Installed: $(HOME)/.local/bin/gapcode-docker"

uninstall: ## Remove the ~/.local/bin symlink
	rm -f "$(HOME)/.local/bin/gapcode-docker"
	@echo "Removed: $(HOME)/.local/bin/gapcode-docker"

info: ## Show image, volume, docker and gh status
	@echo "image:      $(IMAGE)"
	@echo "volume:     $(VOLUME)"
	@echo "uid/gid:    $$(id -u)/$$(id -g)"
	@docker image inspect "$(IMAGE)" >/dev/null 2>&1 \
		&& echo "image:      present" || echo "image:      missing (run: make build)"
	@docker volume inspect "$(VOLUME)" >/dev/null 2>&1 \
		&& echo "volume:     present" || echo "volume:     missing (created on first run)"

commit: ## Stage and commit all changes (MSG="...")
	@git rev-parse --is-inside-work-tree >/dev/null 2>&1 || git init -b main
	git add -A
	git commit -m "$(or $(MSG),Update)" || echo "Nothing to commit"

publish: lint ## Create the GitHub repo (if needed) and push main
	@command -v gh >/dev/null 2>&1 || { echo "error: gh not installed"; exit 1; }
	@gh auth status >/dev/null 2>&1 || { echo "error: run 'gh auth login' first"; exit 1; }
	@if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then \
		echo "Initializing git repo on main"; \
		git init -b main; \
	fi
	@if git rev-parse HEAD >/dev/null 2>&1 && [ -z "$$(git status --porcelain)" ]; then \
		echo "Working tree clean; nothing to commit"; \
	else \
		git add -A; \
		git commit -m "Initial commit: isolated GapCode Docker setup"; \
	fi
	@if gh repo view "$(GH_OWNER)/$(GH_REPO)" >/dev/null 2>&1; then \
		echo "Repo $(GH_OWNER)/$(GH_REPO) exists; pushing main"; \
		git remote get-url origin >/dev/null 2>&1 \
			|| git remote add origin "git@github.com:$(GH_OWNER)/$(GH_REPO).git"; \
		git push -u origin main; \
	else \
		echo "Creating $(GH_OWNER)/$(GH_REPO)"; \
		gh repo create "$(GH_OWNER)/$(GH_REPO)" --$(VISIBILITY) --source=. --remote=origin --push; \
	fi

clean: ## Remove the image and isolated volume
	-@docker rmi "$(IMAGE)" 2>/dev/null || true
	-@docker volume rm "$(VOLUME)" 2>/dev/null || true
	@echo "Cleaned image and volume"
