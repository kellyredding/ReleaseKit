# shellcheck shell=bash
# shellcheck disable=SC2154,SC2016 # rkt_tmp and the rest are the spec's; each eval'd check is expanded when it runs
# What each front on ReleaseKit's forwarder does, the library ReleaseForward and
# scripts/update-forward.cr alike: one list of cases, which
# forwarder-swift-spec and forwarder-crystal-spec each run over a program built
# with theirs, so neither changes alone. What only one front has is its own
# spec's. The spec sets rkt_tmp, and sources helpers.sh, before this, and sets
# app, the vendored app, and program, its build, before front_cases.
#
# The program is the front's own fixture (fixtures/forwarder/forward.swift and
# forward.cr). Each ignores SIGPIPE and blocks every signal as it starts, has a
# check of its own that is ok and one that warns, and reads:
#   EXAMPLE_TOOL_SAYS       printed on stdout and on stderr before it hands over,
#                           with no line break of its own, so still buffered
#   EXAMPLE_TOOL_OFF        its first check is off
#   EXAMPLE_TOOL_TEXT       its first check's text
#   EXAMPLE_TOOL_MADE_NONE  its checks, when asked for, are none
#   EXAMPLE_TOOL_SLOW       its checks, when asked for, make stdin and stderr
#                           non-blocking, as Crystal's runtime does by itself, and
#                           come a moment after a blank line
#   EXAMPLE_TOOL_NO_CHECKS  it has no checks of its own
#   EXAMPLE_TOOL_GONE       its own file is removed before it hands over
# The vendored test/forwarder gives a program none of these, so two words of its
# own run the doctor with checks that are none (doctor-made-none) and with no
# list of them (doctor-no-list).
# When bash can't be started, so the front returns, it prints how SIGPIPE and
# SIGUSR2 then are, and exits with what the front returned.

# An installed app, PROGRAM in root/bin beside a stand-in helper, linked from
# the home folder's .local/bin, for tool. Usage: front_app PROGRAM
front_app() {
  root="$rkt_tmp/root/bin" home="$rkt_tmp/home"
  mkdir -p "$root" "$home/.local/bin" "$rkt_tmp/tmp"
  cp "$1" "$root/example-tool"
  ln -s "$root/example-tool" "$home/.local/bin/example-tool"
  printf '%s\n' '#!/bin/bash' '[ "$*" != --start-check ] || { echo "releasekit-update starts"; exit 0; }' \
    '[ -z "${HELPER_LOG:-}" ] || echo "ran $*" >>"$HELPER_LOG"' \
    '[ "${1:-}" != --doctor ] || { echo "ok   the install record"; exit "${HELPER_STATUS:-0}"; }' \
    'echo "the helper: $*"' 'exit "${HELPER_STATUS:-0}"' >"$root/releasekit-update"
  chmod +x "$root/releasekit-update"
}

# Usage: tool [NAME=VALUE]... WORD...: the program, through its link on PATH,
# its output to a file, so its own stdout is buffered.
tool() {
  local envs=()
  while [[ "$1" == *=* ]]; do envs+=("$1"); shift; done
  rkt_run "$rkt_tmp" rkt_only HOME="$home" PATH=/usr/bin:/bin TMPDIR="$rkt_tmp/tmp" \
    ${envs[@]+"${envs[@]}"} "$home/.local/bin/example-tool" "$@"
}
# In a subshell, becomes COMMAND with the NAME=VALUEs ahead of it and nothing
# else, as env -i would: with no env where env -i started this shell itself, a
# bash 5 whose number is RKT_CLEARED. Usage: rkt_only NAME=VALUE... COMMAND [ARG]...
rkt_only() {
  [ "${RKT_CLEARED:-}" = "$$" ] || exec env -i "$@"
  local rkt_n
  for rkt_n in $(compgen -e); do export -n "${rkt_n?}"; done
  while [[ "$1" == [A-Za-z_]*=* ]]; do export "${1?}"; shift; done
  exec "$@"
}
printed() { test "$rkt_status/$(<"$rkt_tmp/out")" = "$1" || { sed 's/^/        /' "$rkt_tmp/out" >&2; return 1; }; }
# COMMAND with its stdin, or its stderr, closed.
rkt_stdin_closed() { "$@" <&-; }
rkt_stderr_closed() { "$@" 2>&-; }

# Every case, over front_app's program, which it leaves removed.
front_cases() {
  local given command long line
  tool nothing
  rkt_check "a command that forwards nothing: the program's own line alone" \
    printed "0/example-tool: a stand-in app whose update and doctor forward"
  # In the program's place for one run, and says what it was handed.
  mkdir -p "$rkt_tmp/handed/.local/bin"
  printf '%s\n' '#!/usr/bin/perl' 'my @names = sort grep { /^(EXAMPLE_TOOL_SET|HOME|PATH|TMPDIR)$/ } keys %ENV;' \
    'my $more = keys(%ENV) - @names;' \
    'print "@names", $more ? " and $more more" : "", ": $ENV{EXAMPLE_TOOL_SET}, $ENV{PATH}\n";' \
    >"$rkt_tmp/handed/.local/bin/example-tool"
  chmod +x "$rkt_tmp/handed/.local/bin/example-tool"
  RKT_PLANTED=inherited home="$rkt_tmp/handed" tool EXAMPLE_TOOL_SET="two words" nothing
  rkt_check "a run is handed what its case sets and nothing else, whatever the shell holds" \
    printed "0/EXAMPLE_TOOL_SET HOME PATH TMPDIR: two words, /usr/bin:/bin"
  tool EXAMPLE_TOOL_SAYS="before the update. " HELPER_STATUS=3 update --version 1.2.3
  rkt_check "update: what it printed before, on each, then the helper's, and the helper's status" \
    printed "3/before the update. before the update. the helper: --version 1.2.3"
  rkt_run "$rkt_tmp" rkt_only HOME="$home" PATH="$home/.local/bin:/usr/bin:/bin" example-tool update
  rkt_check "update, run by its name alone: the helper beside the program its link leads to" printed "0/the helper: "
  rkt_run "$rkt_tmp" rkt_only HOME="$home" PATH=/usr/bin:/bin HELPER_LOG="$rkt_tmp/helper.log" EXAMPLE_TOOL_SAYS="before the update" \
    /usr/bin/perl -e 'pipe(my $read, my $write); close $read; open(STDOUT, ">&", $write); exec @ARGV' "$home/.local/bin/example-tool" update
  rkt_check "update, nothing left to read its stdout: what it printed is lost, and the update runs" \
    eval 'test "$rkt_status" = 141 && test "$(<"$rkt_tmp/helper.log")" = "ran "'

  tool EXAMPLE_TOOL_SAYS=$'before the doctor\n' doctor
  rkt_check "doctor: what it printed before, then ReleaseKit's checks, then its own, a warning failing nothing" \
    printed "0/before the doctor
before the doctor
ok   the install record

ok   the app's own check
warn the cache is large"
  tool EXAMPLE_TOOL_OFF=1 doctor
  rkt_check "doctor: one of its own off, ReleaseKit's all ok: 1" \
    printed "1/ok   the install record

off  the app's own check
warn the cache is large"
  tool EXAMPLE_TOOL_OFF=1 HELPER_STATUS=4 doctor
  rkt_check "doctor: one of its own off, and ReleaseKit's 4: 4" test "$rkt_status" = 4
  tool EXAMPLE_TOOL_TEXT=$' not loaded:\r\n\n  off  a  part\rof it \n' doctor-own-checks 0
  rkt_check "its own checks: each one line, whatever its text" \
    printed "0/
ok   not loaded: off  a  part of it
warn the cache is large"
  for given in "0:0" "1:1" "130:130" "ok:1"; do
    tool doctor-own-checks "${given%:*}"
    rkt_check "its own checks, none off, given ${given%:*}: ${given#*:}" test "$rkt_status" = "${given#*:}"
  done
  tool doctor-own-checks
  rkt_check "its own checks, given no status: 1" test "$rkt_status" = 1
  tool EXAMPLE_TOOL_MADE_NONE=1 doctor-own-checks 0
  rkt_check "its own checks, none made: an off check saying so, and 1" \
    printed "1/
off  Example Tool's own checks printed no checks"
  tool EXAMPLE_TOOL_OFF=1 doctor --json
  rkt_check "doctor --json: both parts in ReleaseKit's one object, exiting 1 the same" \
    printed '1/{"schema": 1, "app": "Example Tool", "ok": false, "checks": [
  {"part": "install", "level": "ok", "detail": "the install record"},
  {"part": "app", "level": "off", "detail": "the app'"'"'s own check"},
  {"part": "app", "level": "warn", "detail": "the cache is large"}]}'
  for given in stdin stderr; do
    rkt_run "$rkt_tmp" "rkt_${given}_closed" env -i HOME="$home" PATH=/usr/bin:/bin EXAMPLE_TOOL_SLOW=1 \
      "$home/.local/bin/example-tool" doctor --json </dev/null
    rkt_check "doctor --json, started with its $given closed: its own checks are there" \
      printed '0/{"schema": 1, "app": "Example Tool", "ok": true, "checks": [
  {"part": "install", "level": "ok", "detail": "the install record"},
  {"part": "app", "level": "ok", "detail": "the app'"'"'s own check"},
  {"part": "app", "level": "warn", "detail": "the cache is large"}]}'
  done
  tool EXAMPLE_TOOL_MADE_NONE=1 doctor --json
  rkt_check "doctor --json, its own checks asked for and none there: not ok, saying so, and 1" \
    printed '1/{"schema": 1, "app": "Example Tool", "ok": false, "checks": [
  {"part": "install", "level": "ok", "detail": "the install record"},
  {"part": "app", "level": "off", "detail": "Example Tool'"'"'s own checks printed no checks"}]}'
  tool EXAMPLE_TOOL_NO_CHECKS=1 HELPER_STATUS=4 doctor
  rkt_check "doctor of a program with no checks of its own: ReleaseKit's alone, and its status" printed "4/ok   the install record"
  tool EXAMPLE_TOOL_NO_CHECKS=1 doctor --json
  rkt_check "...and with --json, that part alone" \
    printed '0/{"schema": 1, "app": "Example Tool", "ok": true, "checks": [
  {"part": "install", "level": "ok", "detail": "the install record"}]}'
  tool EXAMPLE_TOOL_NO_CHECKS=1 doctor-own-checks 0
  rkt_check "...and the word bash comes back with is no command of its" rkt_says "a stand-in app"

  # A word that leaves no room for the forwarder's text beside it: the system
  # starts the program with it, and refuses bash the two together (E2BIG). Made
  # once the environment is cleared, which counts towards that room too.
  long="$(($(getconf ARG_MAX) - 8192))"
  # Usage: refused COMMAND [PERL]: the program's COMMAND with that word, started
  # once PERL has run.
  refused() {
    rkt_run "$rkt_tmp" rkt_only HOME="$home" PATH=/usr/bin:/bin /usr/bin/perl -e "${2:-}"'; exec @ARGV[0, 1], "x" x $ARGV[2]' \
      "$home/.local/bin/example-tool" "$1" "$long"
  }
  # shellcheck source=SCRIPTDIR/../../scripts/update-forward.sh
  line="$(. "$rkt_root/scripts/update-forward.sh" && rk_update_forward_no_bash_line "Example Tool")"
  for command in update doctor; do
    refused "$command"
    rkt_check "$command, bash refused: ReleaseKit's line alone, 1 returned, the signals as they were" \
      printed "1/$line
SIGPIPE ignored, SIGUSR2 blocked"
    refused "$command" 'open(STDERR, ">", "/dev/null")'
    rkt_check "...the line on stderr, nothing on stdout" printed "1/SIGPIPE ignored, SIGUSR2 blocked"
    refused "$command" 'pipe(my $read, my $write); close $read; open(STDERR, ">&", $write)'
    rkt_check "...and with nothing left to read its stderr: the line is lost, and 1 returned all the same" \
      printed "1/SIGPIPE ignored, SIGUSR2 blocked"
  done

  tool EXAMPLE_TOOL_GONE=1 update
  rkt_check "update, its own file gone since it started: the helper beside where it was" printed "0/the helper: "

  # Usage: held WORD: check 10 of the vendored test, over the program's WORD.
  held() {
    rkt_run "$app" env TMPDIR="$rkt_tmp/tmp" RK_SANDBOX=1 vendor/ReleaseKit/test/forwarder \
      --only-check 10 --app "Example Tool" --doctor-command "example-tool $1" "$program"
  }
  held doctor-made-none
  rkt_check "the forwarder test, a program whose list of checks comes back empty: fails check 10, saying so" \
    eval 'test "$rkt_status" = 1 && rkt_says "FAIL  10 with a helper beside it that exits 0" && rkt_says "came back empty"'
  held doctor-no-list
  rkt_check "...and one with no list of checks at all passes it" \
    eval 'test "$rkt_status" = 0 && rkt_says "ok    10 doctor --json"'
}
