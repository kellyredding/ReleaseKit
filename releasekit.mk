# ReleaseKit's four targets, under the same names in every app (README.md,
# "In every app"), the two for code Swift miscompiles, the check a build target
# that needs Xcode's components depends on (releasekit-xcode-components), the
# line that ends each of the app's gates, and the target the cores ask before
# they run one (releasekit-gate-why). The app's
# Makefile includes it, wherever it likes, and sets what its installer test
# expects, what its forwarder test runs, and what its full check runs:
#
#   include vendor/ReleaseKit/releasekit.mk
#   RK_INSTALL_TEST_ARGS = --expect .example-tool/bin/example-tool --version-cmd .local/bin/example-tool
#   RK_FORWARDER_TEST_ARGS = --app "Example Tool" .build/release/example-tool
#   RK_FULL_CHECK_UNIT = check
#   RK_FULL_CHECK_APP = app-check
#   RK_FULL_CHECK_INSTALL = install-test
#
# A gate its release runs ends with RK_GATE_PASSED, naming what it ran, so a
# release of the same clean tree it passed on trusts it ("A gate's record"):
#
#   check: lint specs
#   	@$(RK_GATE_PASSED) lint specs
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

# Every check the app names: its unit and app checks side by side, then its
# install test once they all passed, then a line for each, inside the keychain
# guard. Each runs as its Makefile says, as from a shell: make's options to this
# make (-j's job server, -i, -k) reach none of them through MAKEFLAGS.
full-check:
	@env -u MAKEFLAGS -u MFLAGS $(RK_MK_DIR)/bin/keychain-list-guard $(RK_MK_DIR)/bin/full-check \
	  --unit "$(RK_FULL_CHECK_UNIT)" --app "$(RK_FULL_CHECK_APP)" --install "$(RK_FULL_CHECK_INSTALL)"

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
# or a builtin here starts /bin/sh on every make.
RK_MK_GATE_FIRST :=
ifneq ($(RK_GATE_ROOT),$(CURDIR))
RK_GATE_ROOT := $(CURDIR)
RK_GATE_START := $(shell $(RK_MK_DIR)/scripts/gate-record --start)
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
# MAKEFLAGS: make exports them, so full-check's checks still see them with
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
RK_GATE_HAS = $(RK_MK_DIR)/scripts/gate-record --has

# Why a gate run here and now wouldn't run as the Makefile says, and what to
# change, or nothing: bin/release and bin/package run it before every package
# or release, a trusted record or not, into RK_GATE_WHY, and refuse on
# anything it says. With +, or a make told to run nothing (-n, -t, -q) would
# only print it, say nothing, and then pass every gate unrun.
.PHONY: releasekit-gate-why
releasekit-gate-why:
	+@$(RK_MK_DIR)/scripts/gate-record --why >"$${RK_GATE_WHY:-/dev/stdout}"

# What each app once wrote for itself. Each is a :: rule, so make stops at an
# app's own rule of the same name, wherever the include sits, where of two :
# rules the later one wins with a warning.
.PHONY: hooks wiring-check scripts-lint
# make's own words for it ("both : and :: entries") name only the rule it read
# last, so first a look at the text, which misses a name a variable holds. Plain
# too: the pipe, and its /bin/sh, only once there is a line to name.
ifeq ($(RK_MK_GATE_FIRST),yes)
RK_MK_OWN := /usr/bin/grep -sHnoE '^([A-Za-z0-9_.-][^:=]* )?(hooks|wiring-check|scripts-lint)( [^:=]*)?:([^=]|$$)' \
  /dev/null $(filter-out $(RK_MK_DIR)/releasekit.mk,$(MAKEFILE_LIST))
ifneq ($(shell $(RK_MK_OWN)),)
$(error ReleaseKit makes hooks, wiring-check and scripts-lint for every app. Delete the app's own, at $(shell $(RK_MK_OWN) | /usr/bin/cut -d : -f 1,2))
endif
endif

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
