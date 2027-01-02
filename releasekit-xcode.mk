# The Makefile of an app built with Xcode, the same in every app (README.md, "An
# app built with Xcode"). The Makefile beside the app's project.yml includes it:
#
#   RK_XCODE_APP = Example Tool
#   include ../vendor/ReleaseKit/releasekit-xcode.mk
#
# and sets, before or after, only what differs:
#
#   RK_XCODE_SCHEME = ExampleApp     the app's scheme (RK_XCODE_APP)
#
# A target of its own that builds another scheme, its smoke test's say, and runs
# what it made, is one line, since the next build in that folder waits for the
# whole of it and then takes the programs away:
#
#   $(call rk_xcode_build,SCHEME,Debug|Release[,PRODUCT...[,FOLDER]]) --run COMMAND
#
# PRODUCT what it makes (SCHEME), and FOLDER a folder under build/ for one that
# runs beside another build. A target that only runs what an earlier one made:
#
#   $(call rk_xcode_run[,FOLDER[,Release]]) COMMAND
#
# All else about a build is scripts/xcode-build's. Written for make 3.81.
RKX_TOOL := $(patsubst %/,%,$(dir $(lastword $(MAKEFILE_LIST))))/scripts/xcode-build
RK_XCODE_PRODUCTS := build/Build/Products
# Nothing make runs installs the app on this machine, so to the installer it
# is all a test: an install goes only into a sandboxed HOME, or is refused.
export RK_SANDBOX := 1

# One the app leaves out is empty, never the environment's.
$(foreach rkx_var,RK_XCODE_APP RK_XCODE_SCHEME,\
  $(if $(filter environment%,$(origin $(rkx_var))),$(eval $(rkx_var) :=)))

rk_xcode_build = $(RKX_TOOL) build --scheme "$(strip $(1))" --configuration "$(strip $(2))" \
  $(if $(strip $(4)),--folder "$(strip $(4))") $(or $(strip $(3)),"$(strip $(1))")
rk_xcode_run = $(RKX_TOOL) run $(if $(strip $(1)),--folder "$(strip $(1))") \
  $(if $(strip $(2)),--configuration "$(strip $(2))") --run
rkx_app = $(RKX_TOOL) build --app "$(strip $(RK_XCODE_APP))" \
  --scheme "$(strip $(or $(RK_XCODE_SCHEME),$(RK_XCODE_APP)))" --configuration $(1)

# Each a :: rule, so make stops at an app's own rule of the same name.
.PHONY: build release generate clean
.NOTPARALLEL:

build::
	@$(call rkx_app,Debug)

release::
	@$(call rkx_app,Release)

# The project alone, to open in Xcode.
generate::
	@$(RKX_TOOL) generate

clean::
	@$(RKX_TOOL) clean
