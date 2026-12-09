## Runs the CI images locally. BlackParrot builds and simulates in the
## black-parrot-tools images (the tools' runtime dependencies are BlackParrot's
## build dependencies), so this repo has no Dockerfiles of its own. The repo is
## mounted at its own path and the container runs as you, so files it writes
## are yours and absolute paths match inside and outside the container.
##
##   make -C docker shell                       # interactive shell
##   make -C docker run CMD="make libs_lite"    # one command
##   make -C docker shell PLATFORM=rhel10
##   make -C docker pull                        # update the image

TOP := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/..)

PLATFORMS := ubuntu26.04 rhel10
PLATFORM  ?= ubuntu26.04
ifeq (,$(filter $(PLATFORM),$(PLATFORMS)))
$(error PLATFORM "$(PLATFORM)" is not one of: $(PLATFORMS))
endif

# Published from black-parrot-tools master; its Dockerfiles are in that repo
IMAGE ?= ghcr.io/black-parrot/black-parrot-tools:$(PLATFORM)

# docker or podman
DOCKER ?= docker

# Extra `docker run` arguments, e.g. DOCKER_ARGS="-v /gro/cad:/cad"
DOCKER_ARGS ?=

CMD ?= bash

# When this repo is a submodule, mount the meta-repo: installs go there
SUPERPROJECT := $(shell git -C $(TOP) rev-parse --show-superproject-working-tree 2>/dev/null)
MOUNT := $(or $(SUPERPROJECT),$(TOP))

# Run as the calling user. Rootless podman maps your uid itself.
ifneq (,$(findstring podman,$(DOCKER)))
USER_ARGS := --userns=keep-id
else
USER_ARGS := --user $(shell id -u):$(shell id -g)
endif

RUN_ARGS = --rm $(if $(shell [ -t 0 ] && echo tty),-it,-i) $(USER_ARGS) \
	-v $(MOUNT):$(MOUNT) -w $(TOP) $(DOCKER_ARGS) $(IMAGE)

.PHONY: help shell run pull

help: ## lists targets
	@grep -hE '^[a-z]+:.*## ' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*## "}; {printf "  \033[36m%-8s\033[0m %s\n", $$1, $$2}'

shell: ## opens a shell in the image
	$(DOCKER) run $(RUN_ARGS) bash

run: ## runs CMD in the image
	$(DOCKER) run $(RUN_ARGS) bash -c '$(value CMD)'

pull: ## pulls the image black-parrot-tools CI published from master
	$(DOCKER) pull $(IMAGE)
