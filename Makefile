SHELL := /bin/bash

IMAGE      ?= gapcode-isolated:latest
VOLUME     ?= gapcode-isolated-home
HELPER     := bin/gapcode-docker
WORKSPACE_TEST := tests/workspace-bind-mount.sh
APP_SERVER_TEST := tests/app-server.sh

# Free-form args, e.g. `make run ARGS="--model deepseek-v4.1-flash"`.
ARGS       ?=

# Host directory to mount at /workspace (default: current git repo root or $PWD).
DIR        ?=

.DEFAULT_GOAL := help

.PHONY: help build rebuild run login logout exec shell doctor reset \
        lint test install uninstall info clean

help: ## Show this help
	@echo "GapCode isolated Docker"
	@echo
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
		| sort \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'
	@echo
	@echo "Variables: IMAGE=$(IMAGE) VOLUME=$(VOLUME) DIR=$(DIR)"

build: ## Build/refresh the image for your UID/GID
	GAPCODE_DOCKER_IMAGE="$(IMAGE)" $(HELPER) build

rebuild: ## Rebuild the image from scratch (--no-cache)
	GAPCODE_DOCKER_IMAGE="$(IMAGE)" $(HELPER) rebuild

run: ## Run GapCode in the current repo (ARGS forwarded)
	GAPCODE_DOCKER_IMAGE="$(IMAGE)" GAPCODE_DOCKER_VOLUME="$(VOLUME)" \
		GAPCODE_DOCKER_WORKDIR="$(DIR)" $(HELPER) $(ARGS)

login: ## Log in to the isolated GapCode home
	GAPCODE_DOCKER_IMAGE="$(IMAGE)" GAPCODE_DOCKER_VOLUME="$(VOLUME)" \
		GAPCODE_DOCKER_WORKDIR="$(DIR)" $(HELPER) login $(ARGS)

logout: ## Remove isolated credentials
	GAPCODE_DOCKER_IMAGE="$(IMAGE)" GAPCODE_DOCKER_VOLUME="$(VOLUME)" \
		GAPCODE_DOCKER_WORKDIR="$(DIR)" $(HELPER) logout $(ARGS)

exec: ## Run `gapcode exec` with a prompt (ARGS="...")
	@test -n "$(ARGS)" || { echo "usage: make exec ARGS='your prompt'"; exit 1; }
	GAPCODE_DOCKER_IMAGE="$(IMAGE)" GAPCODE_DOCKER_VOLUME="$(VOLUME)" \
		GAPCODE_DOCKER_WORKDIR="$(DIR)" $(HELPER) exec "$(ARGS)"

shell: ## Open a bash shell inside the container
	GAPCODE_DOCKER_IMAGE="$(IMAGE)" GAPCODE_DOCKER_VOLUME="$(VOLUME)" \
		GAPCODE_DOCKER_WORKDIR="$(DIR)" $(HELPER) shell

doctor: ## Run `gapcode doctor` in the container
	GAPCODE_DOCKER_IMAGE="$(IMAGE)" GAPCODE_DOCKER_VOLUME="$(VOLUME)" \
		GAPCODE_DOCKER_WORKDIR="$(DIR)" $(HELPER) doctor $(ARGS)

reset: ## Delete the isolated home volume (wipes auth/history)
	GAPCODE_DOCKER_IMAGE="$(IMAGE)" GAPCODE_DOCKER_VOLUME="$(VOLUME)" $(HELPER) reset

lint: ## Syntax-check the shell scripts
	@bash -n $(HELPER) && bash -n entrypoint.sh && bash -n $(WORKSPACE_TEST) \
		&& bash -n $(APP_SERVER_TEST) && echo "shell syntax OK"

test: ## Test workspace writes and app-server startup against a built image
	GAPCODE_DOCKER_IMAGE="$(IMAGE)" bash $(WORKSPACE_TEST)
	GAPCODE_DOCKER_IMAGE="$(IMAGE)" bash $(APP_SERVER_TEST)

install: ## Build/verify image + volume, then symlink the helper into ~/.local/bin
	GAPCODE_DOCKER_IMAGE="$(IMAGE)" GAPCODE_DOCKER_VOLUME="$(VOLUME)" $(HELPER) install

uninstall: ## Remove the ~/.local/bin symlink
	rm -f "$(HOME)/.local/bin/gapcode-docker"
	@echo "Removed: $(HOME)/.local/bin/gapcode-docker"

info: ## Show image, volume and docker status
	@echo "image:      $(IMAGE)"
	@echo "volume:     $(VOLUME)"
	@echo "uid/gid:    $$(id -u)/$$(id -g)"
	@docker image inspect "$(IMAGE)" >/dev/null 2>&1 \
		&& echo "image:      present" || echo "image:      missing (run: make build)"
	@docker volume inspect "$(VOLUME)" >/dev/null 2>&1 \
		&& echo "volume:     present" || echo "volume:     missing (created on first run)"

clean: ## Remove the image and isolated volume
	-@docker rmi "$(IMAGE)" 2>/dev/null || true
	-@docker volume rm "$(VOLUME)" 2>/dev/null || true
	@echo "Cleaned image and volume"
