# shellcheck shell=bash
# Whether a checkout is as new as origin's, for bin/package's own shell, which the
# program asks for it: ReleaseKit's own program says too
# (Sources/ReleaseTools/Checks/CheckoutCurrent.swift). 0 when WHAT, a package or a
# push, may be built from the checkout at ROOT; 1, having said why as WHO, when it is
# on development or the release branch (RK_RELEASE_BRANCH, else main) and behind
# origin's. After program.sh. Usage: rk_checkout_current WHO ROOT package|push
rk_checkout_current() { rk_program_ask checkout-current "$1" "$2" "$3" "${RK_RELEASE_BRANCH:-}"; }
