# shellcheck shell=bash
# shellcheck disable=SC2034 # read by the specs' eval'd checks
# What the package-gates-*-spec files share on top of lib/package-setup.sh,
# sourced after it: the sandbox's store of gate records, the two gates a case
# asks for, and how many times the spec's own gate ran in the last packaging.

records="$HOME/Library/Caches/ReleaseKit/gate-records"
gating=(RKT_PACKAGE_GATES="syntax spec-gate")
# Usage: gate_runs: how many times spec-gate ran in the last packaging.
gate_runs() { grep -c '^spec-gate ran' "$RKT_HOOKS" || true; }
