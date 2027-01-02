# shellcheck shell=bash
# shellcheck disable=SC2154 # rkt_root is helpers.sh's
# What the release-core-refusals*-spec parts share, beside lib/release-core-setup.sh,
# which the spec sources first with rkt_ready=1: both gates, an app's tip that is never
# said, and the stand-ins (lib/release-stand-ins.sh).

# The gate that logs each run too, or "no check ran" would be so whatever happened.
export RKT_RELEASE_GATES="check spec-check"

# A refusal's one run also carries the app's RK_TIP_NAME, which is never said:
# tip_env NAME gives the assignment for that run, and tip_never_said NAME TEXT
# checks the run's output, where the case that ran it again used to stand.
tip_env() { printf "RK_TIP_%s=The app's tip for %s." "$1" "$1"; }
tip_never_said() {
  rkt_check "RK_TIP_$1 set: the refusal, and never the tip" tip_unsaid "$2" "The app's tip for $1."
}

# shellcheck source=SCRIPTDIR/release-stand-ins.sh
. "$rkt_root/test/lib/release-stand-ins.sh"
