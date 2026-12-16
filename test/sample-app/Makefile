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
