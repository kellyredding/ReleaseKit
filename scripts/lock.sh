# shellcheck shell=bash
# One at a time over FILE's lock, for the scripts that are still shell: on
# descriptor 8, which this shell and all it starts hold until the last of them
# ends, however it ends. Taking another lets go of the one before. Asked for from
# inside the process that holds it, it fails rather than wait for ever
# (Sources/ReleaseTools/Lock.swift). Usage: rk_lock FILE WHAT

# shellcheck source=SCRIPTDIR/program.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/program.sh"

rk_lock() {
  mkdir -p "$(dirname "$1")"
  # Opened without emptying it, or a waiter would wipe the holder's id.
  exec 8<>"$1" || { echo "couldn't lock $1" >&2; return 1; }
  # Found before it is asked: the program takes the shell that starts it for the holder.
  rk_program_ask lock "$1" "$2" || return 1
}

# Whose build is at PATH, in a record beside it: the bin/package run that made
# it, or nothing. A build calls it before it touches PATH, and with "passed" as
# its last step. Usage: rk_made PATH [passed]
rk_made_record() { printf '%s/.%s.made\n' "$(dirname "$1")" "$(basename "$1")"; }
rk_made() { mkdir -p "$(dirname "$1")" && printf '%s\n' "${2:+${RK_PACKAGE_RUN:-}}" >"$(rk_made_record "$1")"; }
