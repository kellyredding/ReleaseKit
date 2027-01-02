# shellcheck shell=bash
# An EXIT trap that can't turn a script's death into a success. MEASURED
# (/bin/bash 3.2): under set -e, a shell with an EXIT trap that dies of an unset
# variable, a syntax error, a write to a readonly or a missing sourced file ends
# with 0, and $? is 0 in the trap too. So only rk_done may end such a shell with
# 0; an `exit 0` after rk_on_exit is a failure. An app's own script may source it:
#
#   . "$root/vendor/ReleaseKit/scripts/ended.sh"
#   rk_on_exit my_cleanup     in place of trap my_cleanup EXIT
#   rk_done                   last of all, and in place of any exit 0 after it
#
# Each subshell that calls rk_on_exit is judged alone. rk_end_name is the script's
# name in its message, where $0 isn't. Every name here is
# rk_on_exit, rk_done, rk_at_exit or starts rk_end_.

# Runs CLEANUP, a command or a line of them, however this shell ends, with its
# status in rk_end_status: never 0 unless rk_done ended it. CLEANUP's own status
# is ignored, but an exit in it is the shell's. Usage: rk_on_exit CLEANUP
rk_on_exit() {
  rk_end_cleanup="$1" rk_end_reached=""
  trap rk_at_exit EXIT
}
# Usage: rk_done [STATUS]
rk_done() {
  rk_end_reached=1
  exit "${1:-0}"
}
# Said after CLEANUP, since a write to a closed terminal could end the shell first.
# shellcheck disable=SC2329 # run by the trap above
rk_at_exit() {
  rk_end_status=$? rk_end_died=""
  [[ "$rk_end_status" != 0 || -n "$rk_end_reached" ]] || rk_end_status=1 rk_end_died=1
  set +e
  eval "$rk_end_cleanup"
  [[ -z "$rk_end_died" ]] || echo "${rk_end_name:-${0##*/}}: it ended partway, so this is a failure" >&2
  exit "$rk_end_status"
}
