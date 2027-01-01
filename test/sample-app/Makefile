# sample-tool's gates. make check ends with ReleaseKit's record of it, so a
# release of the commit it passed on runs neither it nor the syntax check it
# covers again (README.md, "A gate's record").
.PHONY: check syntax

check: syntax
	@$(RK_GATE_PASSED) syntax

# The sources, held to the compiler's warnings.
syntax:
	xcrun clang -fsyntax-only -Wall -Werror src/sample-tool.c src/viewer/viewer.c src/viewer/helper.c

include vendor/ReleaseKit/releasekit.mk
# The specs' stand-in tools read what this names, in the environment of a package
# that must run all the same; := makes it the Makefile's own, which no gate asks
# about.
RK_CLEAN_KEEP := $(RK_CLEAN_KEEP)
# What its installer test holds an install to, make install-test's and every
# release's, which runs it on the signed archive before the tag.
RK_INSTALL_TEST_ARGS = --expect .sample-tool/bin/sample-tool --version-cmd .local/bin/sample-tool
