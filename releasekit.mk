# ReleaseKit's four targets, under the same names in every app (README.md,
# "In every app"), the two for code Swift miscompiles, the check a build target
# that needs Xcode's components depends on (releasekit-xcode-components), the
# line that ends each of the app's gates, and the target the cores ask before
# they run one (releasekit-gate-why). The app's
# Makefile includes it, wherever it likes, and sets what its installer test
# expects, what its forwarder test runs, and what its checks are, the targets that
# compile and then those that test what they made ("Every check at once"):
#
#   include vendor/ReleaseKit/releasekit.mk
#   RK_INSTALL_TEST_ARGS = --expect .example-tool/bin/example-tool --version-cmd .local/bin/example-tool
#   RK_FORWARDER_TEST_ARGS = --app "Example Tool" .build/release/example-tool
#   RK_BUILDS_check = tool-build specs-build
#   RK_TESTS_check = lint specs-run releasekit-check wiring-check scripts-lint forwarder-test
#
# from which it makes `check`, and `app-check` the same way, and a gate of any other name
# that RK_MORE_GATES, above the include, holds. A target of the app's own that its
# package runs as a gate ends with RK_GATE_PASSED, naming what it ran, so a package of
# the same clean tree it passed on trusts it, as it does those ("A gate's record"):
#
#   sweep: lint
#   	@$(RK_GATE_PASSED) lint
#
# and the app names, once, every variable its gates read that the environment
# could set to change what they run, so a run with one of them set there
# records nothing, and bin/release and bin/package refuse to run then:
#
#   RK_GATE_VARIABLES = TOOLS SPEC_FILTER
#
# beside those every app's gates and builds read, which are here already
# (RK_MK_GATE_VARIABLES),
#
# and any gate, or target a gate covers, that reads more than the tree (the
# commit, its history or tags), so its record is trusted only on the commit it
# passed on:
#
#   RK_GATE_BY_COMMIT = changelog-check
#
# Each xcodebuild or swift build starts behind RK_CLEAN_ENV, right in front of
# the tool and after GH_GIT, since a build saves the environment it is given,
# credentials included ("What a build is given"):
#
#   build:
#   	$(GH_GIT) $(RK_CLEAN_ENV) swift build -c release
#
# Including it leaves the app's default goal its own, at the top of the
# Makefile too. Written for macOS's make 3.81.

# SHELL stays make's own, /bin/sh, which is bash on macOS: GH_GIT needs bash, and
# in dash `if [[ ... ]]` is quietly false, so a check behind one would pass unrun.
RK_MK_DIR := $(patsubst %/,%,$(dir $(lastword $(MAKEFILE_LIST))))
RK_MK_DEFAULT_GOAL := $(.DEFAULT_GOAL)
# := so a variable of the same name in the environment never replaces it.
RK_CLEAN_ENV := $(RK_MK_DIR)/bin/clean-env
# In front of each command that fetches a private package, before RK_CLEAN_ENV:
# gh's sign-in, lent to it alone ("Fetching private packages").
GH_GIT := . $(RK_MK_DIR)/scripts/git-credentials.sh && rk_git_credentials_from_gh make &&
# Nothing make runs installs the app on this machine, so to the installer it
# is all a test: an install goes only into a sandboxed HOME, or is refused.
export RK_SANDBOX := 1

.PHONY: releasekit-check install-test forwarder-test full-check

releasekit-check:
	$(RK_MK_DIR)/bin/check

install-test:
	$(RK_MK_DIR)/bin/install-test $(RK_INSTALL_TEST_ARGS)

forwarder-test:
	$(RK_MK_DIR)/test/forwarder $(RK_FORWARDER_TEST_ARGS)

# The shapes Swift miscompiles at -O (Lint/): refused in the Swift under each
# folder of RK_SWEEP_FOLDERS, and whether this compiler still miscompiles them.
#
#   RK_SWEEP_FOLDERS = Sources Tests
#
# Never the environment's, which would stand in for a setting an app forgot. Not
# $(origin): a make below takes a default the Makefile exported for set outside.
.PHONY: releasekit-sweep releasekit-canary
releasekit-sweep:
	@$(RK_MK_DIR)/scripts/sweep $(if $(filter RK_SWEEP_FOLDERS,$(RK_GATE_ENVIRONMENT)),,$(RK_SWEEP_FOLDERS))

releasekit-canary:
	@$(RK_MK_DIR)/scripts/canary

# The app's gates, each made of two lists, RK_BUILDS_GATE and RK_TESTS_GATE: every
# build, then every test, for 300 s at most (bin/two-stage). RK_COUNTED_GATE names
# the programs whose tests must show up. Each job runs as its Makefile says, as from
# a shell: make's options to this make reach none of them.
# A rule's name is read where it stands, so the app names any other here first.
RK_MK_GATES := $(strip check app-check $(filter-out check app-check,$(sort $(RK_MORE_GATES))))
RK_MK_LISTS := $(foreach rk_mk_gate,$(RK_MK_GATES),$(addsuffix _$(rk_mk_gate),RK_BUILDS RK_TESTS RK_COUNTED))
RK_MK_ALL_JOBS = $(strip $(RK_BUILDS_$(1)) $(RK_TESTS_$(1)))
# What the lists' names are, whatever set them, read as a recipe runs. VAR is from
# the Makefile when its $(origin) is "file" or "override". Anything else, -e's
# "environment override" too, could pass a gate with half its jobs.
# Usage: $(call RK_MK_SET_BY,ORIGIN%...,NAME...)
RK_MK_SET_BY = $(strip $(foreach rk_mk_var,$(2),$(if $(filter $(1),$(origin $(rk_mk_var))),$(rk_mk_var))))
# A list for a gate there is none of would be a check that never runs.
RK_MK_STRAY = $(filter-out $(RK_MK_LISTS),$(call RK_MK_SET_BY,file override,$(filter RK_BUILDS_% RK_TESTS_% RK_COUNTED_%,$(.VARIABLES))))
RK_MK_OLD = $(call RK_MK_SET_BY,file override,RK_FULL_CHECK_UNIT RK_FULL_CHECK_APP RK_FULL_CHECK_INSTALL)
RK_MK_LIMITS = $(strip $(foreach rk_mk_var,RK_TEST_LIMIT RK_SCREEN_LIMIT,$(if $(filter-out undefined,$(origin $(rk_mk_var))),$(rk_mk_var))))
RK_MK_OUTSIDE = $(call RK_MK_SET_BY,environment% command%,RK_MORE_GATES $(RK_MK_LISTS))
RK_MK_LATE = $(filter-out $(RK_MK_GATES),$(RK_MORE_GATES))
RK_MK_EMPTY = $(strip $(foreach rk_mk_gate,$(filter-out check app-check,$(RK_MK_GATES)),$(if $(call RK_MK_ALL_JOBS,$(rk_mk_gate)),,$(rk_mk_gate))))
RK_MK_CHECKED = $(strip \
  $(if $(RK_MK_LIMITS),$(error $(RK_MK_LIMITS) is set, and nothing changes the 300 s a check's tests have: take it out, or unset it)) \
  $(if $(RK_MK_OLD),$(error $(RK_MK_OLD) does nothing now. Take it out of the Makefile: what it named goes in RK_BUILDS_ and RK_TESTS_ with the gate's name after, $(RK_MK_GATES), and install-test runs by itself)) \
  $(if $(RK_MK_OUTSIDE),$(error $(RK_MK_OUTSIDE) is set outside the Makefile, which alone says what a gate runs: unset it)) \
  $(if $(RK_MK_LATE),$(error RK_MORE_GATES is below the include of releasekit.mk, which makes each gate it names: put it above)) \
  $(if $(RK_MK_STRAY),$(error $(RK_MK_STRAY) names no gate, so it would never run. There are $(RK_MK_GATES): name another in RK_MORE_GATES)) \
  $(if $(RK_MK_EMPTY),$(error RK_MORE_GATES names $(RK_MK_EMPTY), with nothing to run. $(call RK_MK_ADD,$(firstword $(RK_MK_EMPTY))))))
RK_MK_GIVEN = $(foreach rk_mk_gate,$(RK_MK_GATES),$(if $(call RK_MK_ALL_JOBS,$(rk_mk_gate)),--gate $(rk_mk_gate) \
  --builds $(call RK_MK_QUOTED,$(RK_BUILDS_$(rk_mk_gate))) --tests $(call RK_MK_QUOTED,$(RK_TESTS_$(rk_mk_gate))) \
  --counted $(call RK_MK_QUOTED,$(RK_COUNTED_$(rk_mk_gate)))))
RK_MK_ADD = Add to the Makefile, with the app's own targets: RK_BUILDS_$(1) = each that compiles, and RK_TESTS_$(1) = each that tests

# Every gate that has lists, and the install test, inside the keychain guard. Each
# gate alone is below, with the other names an app might have for itself. Its last line
# is reached only once the guard is content too: with no record of a whole run, no gate's
# counts here or for a release. Silent, since how a run ended is the last thing it says.
full-check:
	@$(RK_MK_CHECKED)$(if $(strip $(RK_MK_GIVEN)),,$(error The app names nothing to check. $(call RK_MK_ADD,check)))$(RK_MK_DIR)/bin/keychain-list-guard $(RK_MK_DIR)/bin/full-check --install $(RK_MK_GIVEN)
	@$(RK_GATE_PASSED) >/dev/null 2>&1 || true

# Whether this machine's Xcode has the components the app's build needs, as
# its bin/package names them (RK_XCODE_COMPONENTS), refused in bin/package's
# preflight words: a build target that needs them depends on it,
#
#   build: releasekit-xcode-components
#
# and it is asked at every build, two or three seconds: what make runs here is
# marked a test (RK_SANDBOX), and under that mark a stamped pass isn't trusted.
.PHONY: releasekit-xcode-components
releasekit-xcode-components:
	@$(RK_MK_DIR)/../../bin/package --xcode-components

# A machine without shellcheck is told before an app's first check, not by
# scripts-lint after the others. `make` alone is told at its first recipe
# (RK_GATE_ENVIRONMENT), since its goal is known only once every line is read.
# Looked for in PATH's folders by make itself: a builtin or a redirect in a
# $(shell) starts /bin/sh on every make, so that is only for when none has it.
RK_MK_LINTING := check full-check scripts-lint
RK_MK_NO_SHELLCHECK :=
ifeq ($(RK_MK_DIR),vendor/ReleaseKit)
ifneq ($(if $(MAKECMDGOALS),$(filter $(RK_MK_LINTING),$(MAKECMDGOALS)),alone),)
ifeq ($(or $(wildcard $(addsuffix /shellcheck,$(subst :, ,$(PATH)))),$(shell command -v shellcheck 2>/dev/null)),)
RK_MK_NO_SHELLCHECK = $(error shellcheck is missing, and this app's checks need it. Run: brew install shellcheck)
endif
endif
endif
ifneq ($(MAKECMDGOALS),)
$(RK_MK_NO_SHELLCHECK)
endif

# The tree as the first make here found it, read once, as it reads this file:
# its commit and the tree's id when clean ("COMMIT TREE"). Exported, so the
# makes a gate starts in this folder inherit it rather than read it again; a
# make in another folder reads its own. A plain command, since a redirect, a pipe
# or a builtin here starts /bin/sh on every make. It is told what this make is
# about to run, so that a gate that fails leaves no earlier pass on record.
RK_MK_GATE_FIRST :=
ifneq ($(RK_GATE_ROOT),$(CURDIR))
RK_GATE_ROOT := $(CURDIR)
RK_GATE_START := $(shell $(RK_MK_DIR)/scripts/gate-record --start $(or $(MAKECMDGOALS),$(RK_MK_DEFAULT_GOAL)))
export RK_GATE_ROOT RK_GATE_START
RK_MK_GATE_FIRST := yes
endif
ifeq ($(MAKELEVEL),0)
RK_MK_GATE_FIRST := yes
endif
# What changes the gates or the builds of every app that has such a thing, which
# no app names itself: where a build writes, which specs Crystal runs and
# whether focused ones alone may pass, its compiler's own options (--no-codegen
# builds nothing and passes, leaving the last build to ship), the compiler
# shards runs, where libraries come from, what clean-env hands a build, makefiles
# read first, what $(MAKE) starts (`true` runs nothing and passes), and where else
# a file named as a target counts as it made (VPATH). CRYSTAL_PATH counts only when
# it looks elsewhere before lib/, the app's own libraries: a tool manager sets it,
# lib first, in every shell.
RK_MK_GATE_VARIABLES = BUILDDIR SPEC_SPLIT SPEC_FOCUS_NO_FAIL CRYSTAL CRYSTAL_OPTS \
  SHARDS_OPTS SHARDS_OVERRIDE SHARDS_INSTALL_PATH SHARDS_BIN_PATH RK_CLEAN_KEEP \
  MAKE MAKE_COMMAND MAKEFILES VPATH RK_SWEEP_FOLDERS \
  $(if $(filter lib:%,$(firstword $(CRYSTAL_PATH))),,CRYSTAL_PATH)
# Which of them and RK_GATE_VARIABLES came from the first make's environment,
# where $(origin) says so ("environment", or "environment override" under -e),
# and not from the Makefile (?= loses to the environment; = and override win).
# Recursive, so it is read when a recipe runs, the whole Makefile read, and
# exported, so a make a gate starts here hands on that first make's view
# rather than take a default the Makefile exported as set from outside.
# RK_SWEEP_FOLDERS counts as one of them, named or not. Here and below, without
# override, this name set empty in MAKEFLAGS, or in the shell under -e, wins.
ifeq ($(RK_MK_GATE_FIRST),yes)
override RK_GATE_ENVIRONMENT = $(if $(filter $(RK_MK_LINTING),$(.DEFAULT_GOAL)),$(if $(MAKECMDGOALS),,$(RK_MK_NO_SHELLCHECK)))$(strip \
  $(foreach rk_mk_var,$(sort $(RK_GATE_VARIABLES) $(RK_MK_GATE_VARIABLES)),$(if $(filter environment%,$(origin $(rk_mk_var))),$(rk_mk_var))))
endif
export RK_GATE_ENVIRONMENT
# The variables this make or one above it was given on its command line or in
# MAKEFLAGS: make exports them, so full-check's jobs still see them with
# MAKEFLAGS off. Not in RK_GATE_ENVIRONMENT, which the sweep takes no folders from.
override RK_GATE_GIVEN := $(sort $(RK_GATE_GIVEN) $(foreach rk_mk_var,$(.VARIABLES),$(if $(filter command,$(origin $(rk_mk_var))),$(rk_mk_var))))
export RK_GATE_GIVEN
# A gate target's last line: records the target, and the targets it names
# after it, as passed on that clean tree, trusted by commit when one of them
# is in RK_GATE_BY_COMMIT, which is exported for it.
RK_GATE_PASSED = $(RK_MK_DIR)/scripts/gate-record --passed $@
export RK_GATE_BY_COMMIT
# Whether a record bin/package would trust says TARGET passed on this clean
# tree, by its status alone, so a recipe skips work a record covers:
#   @$(RK_GATE_HAS) specs || $(RK_CLEAN_ENV) swift test
# The target that asks is named, as one that asks of itself keeps its own record.
RK_GATE_HAS = RK_GATE_FOR='$@' $(RK_MK_DIR)/scripts/gate-record --has

# Why a gate run here and now wouldn't run as the Makefile says, and what to
# change, or nothing: bin/release and bin/package run it before every package
# or release, a trusted record or not, into RK_GATE_WHY, and refuse on
# anything it says. With +, or a make told to run nothing (-n, -t, -q) would
# only print it, say nothing, and then pass every gate unrun.
.PHONY: releasekit-gate-why
releasekit-gate-why:
	+@$(RK_MK_DIR)/scripts/gate-record --why >"$${RK_GATE_WHY:-/dev/stdout}"

# The gates that have lists, which a full check holds, and then a last line, so that
# none is told from an answer cut short: bin/release asks (GateQuestions),
# into RK_GATE_LISTS.
.PHONY: releasekit-gate-lists
releasekit-gate-lists:
	+@$(RK_MK_CHECKED)printf '%s\n' "$(strip $(foreach rk_mk_gate,$(RK_MK_GATES),$(if $(call RK_MK_ALL_JOBS,$(rk_mk_gate)),$(rk_mk_gate))))" "that is all" >"$${RK_GATE_LISTS:-/dev/stdout}"

# What each app once wrote for itself, the gates above among it. Each is a :: rule,
# so make stops at an app's own rule of the same name, wherever the include sits,
# where of two : rules the later one wins with a warning.
.PHONY: hooks wiring-check scripts-lint
# make's own words for it ("both : and :: entries") name only the rule it read
# last, so first a look at the text, which misses a name a variable holds. Plain
# too: the pipe, and its /bin/sh, only once there is a line to name.
ifeq ($(RK_MK_GATE_FIRST),yes)
RK_MK_NONE :=
RK_MK_ALTERNATIVES := $(subst $(RK_MK_NONE) $(RK_MK_NONE),,$(RK_MK_GATES:%=|%))
RK_MK_OWN := /usr/bin/grep -sHnoE '^([A-Za-z0-9_.-][^:=]* )?(hooks|wiring-check|scripts-lint$(RK_MK_ALTERNATIVES))( [^:=]*)?:([^=]|$$)' \
  /dev/null $(filter-out $(RK_MK_DIR)/releasekit.mk,$(MAKEFILE_LIST))
ifneq ($(shell $(RK_MK_OWN)),)
$(error What an app's check ran goes in RK_BUILDS_check, each target that compiles, and RK_TESTS_check, each that tests, and so on for app-check and any other gate with lists. ReleaseKit makes those, hooks, wiring-check and scripts-lint for every app. Delete the app's own, at $(shell $(RK_MK_OWN) | /usr/bin/cut -d : -f 1,2))
endif
endif

# A gate alone (RK_MK_GATES, above).
.PHONY: $(RK_MK_GATES)
$(RK_MK_GATES)::
	@$(RK_MK_CHECKED)$(if $(call RK_MK_ALL_JOBS,$@),,$(error $@ names nothing to run. $(call RK_MK_ADD,$@)))$(RK_MK_DIR)/bin/full-check --only $@ $(RK_MK_GIVEN)

hooks::
	@$(RK_MK_DIR)/scripts/hooks-on

scripts-lint::
	@$(RK_MK_DIR)/scripts/scripts-lint

# The app's names, and a message that approves its release and one that
# doesn't, each as it is, with no quotes ("An app's wiring check"):
#
#   RK_WIRING_NAMES = Example Tool, example-tool
#   RK_WIRING_APPROVES = release Example Tool
#   RK_WIRING_REFUSES = release it now
#
# Two runs: no source of keys or approvals named, then one that isn't there. A
# source of the app's own loads in the state it says, the same both times.
RK_MK_WIRING := RK_WIRING_NAMES RK_WIRING_APPROVES RK_WIRING_REFUSES
# One the app leaves out is empty, never the environment's.
$(foreach rk_mk_var,$(RK_MK_WIRING) RK_WIRING_OTHER_APPS RK_WIRING_KEY_SOURCE RK_WIRING_APPROVAL_SOURCE,\
  $(if $(filter environment%,$(origin $(rk_mk_var))),$(eval $(rk_mk_var) :=)))
# A setting's words as one word to the shell, whatever is in them.
RK_MK_QUOTED = '$(subst ','\'',$(strip $(1)))'
# The state $(1), or $(2) without one. Usage: $(call RK_MK_STATE,STATE,ELSE)
RK_MK_STATE = $(call RK_MK_QUOTED,$(or $(filter-out none,$(1)),$(2)))
RK_MK_WIRING_UNSET = $(strip $(foreach rk_mk_var,$(RK_MK_WIRING),$(if $(strip $($(rk_mk_var))),,$(rk_mk_var))))
wiring-check::
	@$(if $(RK_MK_WIRING_UNSET),echo "make wiring-check: nothing was checked. The Makefile doesn't set $(RK_MK_WIRING_UNSET)" >&2; exit 1)
	@env -u RK_KEY_SOURCE_PATH -u RK_APPROVAL_SOURCE_PATH $(RK_MK_DIR)/scripts/wiring-check --sandbox \
	  --key-source $(call RK_MK_STATE,$(RK_WIRING_KEY_SOURCE),none) \
	  --approval-source $(call RK_MK_STATE,$(RK_WIRING_APPROVAL_SOURCE),none) \
	  --names $(call RK_MK_QUOTED,$(RK_WIRING_NAMES)) --other-apps $(call RK_MK_QUOTED,$(RK_WIRING_OTHER_APPS)) \
	  --approves $(call RK_MK_QUOTED,$(RK_WIRING_APPROVES)) --refuses $(call RK_MK_QUOTED,$(RK_WIRING_REFUSES))
	@echo "With a key source and an approval source named that aren't there:"
	@env RK_KEY_SOURCE_PATH=/nonexistent/key-source.sh RK_APPROVAL_SOURCE_PATH=/nonexistent/approval-source.sh \
	  $(RK_MK_DIR)/scripts/wiring-check --sandbox \
	  --key-source $(call RK_MK_STATE,$(RK_WIRING_KEY_SOURCE),missing) \
	  --approval-source $(call RK_MK_STATE,$(RK_WIRING_APPROVAL_SOURCE),missing)

.DEFAULT_GOAL := $(RK_MK_DEFAULT_GOAL)
