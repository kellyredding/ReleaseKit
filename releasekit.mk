# ReleaseKit's two targets, under the same names in every app (README.md, "In
# every app"). The app's Makefile includes it, wherever it likes, and sets
# what its installer test expects:
#
#   include vendor/ReleaseKit/releasekit.mk
#   RK_INSTALL_TEST_ARGS = --expect .example-tool/bin/example-tool --version-cmd .local/bin/example-tool
#
# Including it leaves the app's default goal its own, at the top of the
# Makefile too. Written for macOS's make 3.81.

RK_MK_DIR := $(patsubst %/,%,$(dir $(lastword $(MAKEFILE_LIST))))
RK_MK_DEFAULT_GOAL := $(.DEFAULT_GOAL)

.PHONY: releasekit-check install-test

releasekit-check:
	$(RK_MK_DIR)/bin/check

install-test:
	$(RK_MK_DIR)/bin/install-test $(RK_INSTALL_TEST_ARGS)

.DEFAULT_GOAL := $(RK_MK_DEFAULT_GOAL)
