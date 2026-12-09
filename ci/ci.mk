## CI targets, included by the top-level Makefile (run them from the repo root):
## deps downloads the prebuilt tools and SDK CI builds against, and
## sim.<list> builds a configuration and runs the programs in ci/<list>.list on
## it, checked by cosimulation.

CI_DIR := $(TOP)/ci

# The simulator, configuration and cosimulation model sim.<list> uses
CI_TOOL ?= verilator
CFG     ?= e_bp_unicore_cfg
# dromajo, spike or none
COSIM   ?= dromajo

# black-parrot-tools and black-parrot-sdk release platform
CI_PLATFORM ?= ubuntu26.04

.PHONY: deps

deps: ## downloads the latest tools and SDK releases into work/deps (CI_PLATFORM)
	$(CI_DIR)/deps.sh $(CI_PLATFORM)

CI_LISTS := $(filter-out known-failing,$(patsubst $(CI_DIR)/%.list,%,$(wildcard $(CI_DIR)/*.list)))

cosim_flags.dromajo := DROMAJO_COSIM=1 SPIKE_COSIM=0
cosim_flags.spike   := DROMAJO_COSIM=0 SPIKE_COSIM=1
cosim_flags.none    := DROMAJO_COSIM=0 SPIKE_COSIM=0

# A pattern rule, so not .PHONY (make skips pattern rules for phony targets)
sim.%: ## builds CFG and runs ci/<list>.list, checked by COSIM (dromajo, spike or none)
	$(if $(filter $*,$(CI_LISTS)),,$(error no list ci/$*.list; lists: $(CI_LISTS)))
	$(if $(filter dromajo spike none,$(COSIM)),,$(error COSIM must be dromajo, spike or none))
	$(MAKE) -C $(TOP)/bp_top/$(CI_TOOL) build.$(CI_TOOL) CFG=$(CFG) TAG=$(COSIM) $(cosim_flags.$(COSIM))
	$(CI_DIR)/sim.sh $(CI_TOOL) $(CFG) $(COSIM) $(CI_DIR)/$*.list
