# shellcheck shell=bash
# shellcheck disable=SC2016,SC2034,SC2154 # each stand-in program is expanded when it runs; fails_line is read in eval; here, rkt_tmp and rkt_root are the spec's
# What the forwarder-*-spec files share: the stand-in apps test/forwarder is
# held to, the helpers that run it and check what it said, and the running of
# a spec's cases side by side. A spec sets here and rkt_tmp and sources
# helpers.sh before this, defines its case_ functions, then calls
# fwd_case_child (which ends a run of one case), fwd_prepare, the programs it
# needs (fwd_stand_ins, fwd_build_compiled, fwd_copies) and fwd_run_cases.
#
# Each case_ function is one run of test/forwarder with the checks on what it
# said, in a sandbox of its own. The cases run side by side, started through
# xargs as the spec again, given the case's name, and their logs are
# shown in order once every one has ended. A case's planted failure passes
# --only-check, so it skips the checks before the one it is aimed at.

apps="$rkt_tmp/apps"
flags=(--update-command "example-tool --update" --doctor-command "example-tool --doctor")
# Where `test/forwarder --build` keeps its reader and stand-ins, made from its
# own text alone: every run of every spec links those, so a check that builds
# first compiles nothing here, and a spec run by itself makes them once.
fwd_tools="${TMPDIR:-/tmp}/releasekit-forwarder.$UID"

# Usage: forwarder [ARG]...: test/forwarder, its output in $rkt_tmp/out. Its
# stand-in waits a minute for a program to settle, not an app's 10 seconds: a
# case here fails should the wait run out, and a busy machine may take that long.
forwarder() { forwarder_with "TMPDIR=$rkt_tmp/tmp" RKT_FORWARDER_SETTLE_WAIT=60 -- "$@"; }
# Usage: forwarder_with [NAME=VALUE]... -- [ARG]...: the same, those set, and
# RK_SANDBOX and the kept stand-ins unless given otherwise.
forwarder_with() {
  rkt_status=0
  (
    export RK_SANDBOX=1 RKT_FORWARDER_TOOLS="$fwd_tools"
    while [ "$1" != -- ]; do export "${1?}"; shift; done
    shift
    cd "$rkt_tmp"
    exec "$BASH" "$rkt_root/test/forwarder" "$@"
  ) >"$rkt_tmp/out" 2>&1 || rkt_status=$?
}
# Usage: fails NAME CHECK SAYS: the last run failed CHECK, its line holding SAYS.
fails() {
  fails_line="FAIL  $2 $3"
  rkt_check "$1: fails check $2" eval 'test "$rkt_status" = 1 && rkt_says "$fails_line"'
}

# A case run by the spec again: the stand-in apps are the parent's, the
# sandbox and the log its own, and how it ended is left for the parent. Ends
# the shell when it is one; call it after the case_ functions are defined.
# Usage: fwd_case_child "$@"
fwd_case_child() {
  [ -n "${RKT_FWD_TMP:-}" ] || return 0
  rkt_case_dir="$rkt_tmp/cases/$1"
  rkt_tmp="$rkt_case_dir"
  exec >"$rkt_case_dir.log" 2>&1
  trap 'rkt_case_status=$?; printf "%s %s %s\n" "$rkt_passed" "$rkt_failed" "$rkt_case_status" >"$rkt_case_dir.counts"' EXIT
  "$1"
  exit 0
}

# The folders the stand-in apps and the cases' own sandboxes are made in, and
# test/forwarder's kept reader and stand-ins, where there are none yet.
fwd_prepare() {
  local rkt_case rkt_dirs=()
  for rkt_case in $(compgen -A function case_); do rkt_dirs+=("$rkt_tmp/cases/$rkt_case/tmp"); done
  mkdir -p "$apps" "$rkt_tmp/bodies" "$rkt_tmp/tmp" "${rkt_dirs[@]}"
  forwarder --build
  [ "$rkt_status" = 0 ] || { printf '%s\n' "$(<"$rkt_tmp/out")" >&2; exit 1; }
  fwd_kept="$(<"$rkt_tmp/out")"
  printf '%s\n' "${fwd_kept##* built, in }" >"$rkt_tmp/kept"
}

# Every stand-in app that is a bash program is one file under many names, hard
# links: macOS checks each new file the first time it starts, and a link is no
# new file. It runs the body written for the name it is started by.
# Usage: stand_in NAME BODY [COMMAND BODY]: one whose update runs BODY, with $h the
# releasekit-update beside it, and whose COMMAND, when given, runs the other.
stand_in() {
  local given=""
  [ $# = 2 ] || given="if [ \"\${1:-}\" = $3 ]; then shift; RK_DISPLAY_NAME='Example Tool'; . '$rkt_root/scripts/update-forward.sh'; $4; fi"
  printf '%s\n' 'h="$(cd "${0%/*}" && pwd -P)/releasekit-update"' "$given" '[ "${1:-}" = update ] || exit 0' 'shift' "$2" >"$rkt_tmp/bodies/$1"
  fwd_linked+=("$apps/$1")
}
# Usage: doctor_in NAME BODY: one whose update forwards through
# rk_update_forward and whose doctor runs BODY, $h the helper beside it.
doctor_in() {
  printf '%s\n' 'h="$(cd "${0%/*}" && pwd -P)/releasekit-update"' \
    "RK_DISPLAY_NAME='Example Tool'; . '$rkt_root/scripts/update-forward.sh'" \
    'case "${1:-}" in update) shift; rk_update_forward "$0" "$@" ;; doctor) shift ;; *) exit 0 ;; esac' "$2" >"$rkt_tmp/bodies/$1"
  fwd_linked+=("$apps/$1")
}
fwd_linked=()
# The one file, and its names, once each has its body. Usage: fwd_link_stand_ins
fwd_link_stand_ins() {
  printf '%s\n' '#!/bin/bash' ". '$rkt_tmp/bodies/'\"\${0##*/}\"" >"$rkt_tmp/stand-in"
  /usr/bin/perl -e 'my $one = shift; chmod 0755, $one; for (@ARGV) { link $one, $_ or die "$_: $!\n" }' "$rkt_tmp/stand-in" "${fwd_linked[@]}"
}

# Every stand-in app that is a bash program, in $apps.
fwd_stand_ins() {
  stand_in good "RK_DISPLAY_NAME='Example Tool'; . '$rkt_root/scripts/update-forward.sh'; rk_update_forward \"\$0\" \"\$@\""
  stand_in execs 'exec "$h" "$@"'
  stand_in leaves '"$h" "$@" & exit 0'
  stand_in splits '"$h" $*'
  # Runs whatever releasekit-update PATH finds, beside it or not.
  stand_in onpath 'releasekit-update "$@"'
  # Falls back to one PATH finds when there is none beside it.
  # Each that should fail check 5 alone waits out the four signals, as rule 13 says.
  stand_in fallsback 'trap : INT QUIT HUP TERM; if [ -x "$h" ]; then "$h" "$@"; else releasekit-update "$@"; fi'
  stand_in nodoctor 'if [ "${1:-}" = --doctor ]; then shift; fi; "$h" "$@"'
  stand_in zero '"$h" "$@"; exit 0'
  stand_in signal '"$h" "$@"; s=$?; [ "$s" -lt 128 ] || s=1; exit "$s"'
  # Ends at Ctrl-C at once, leaving the helper still at work.
  stand_in quits 'trap "exit 130" INT; "$h" "$@" <&0 & wait $!; exit $?'
  stand_in words "trap : INT QUIT HUP TERM; [ -x \"\$h\" ] || { echo 'Error: releasekit-update is missing; reinstall Example Tool.' >&2; exit 1; }; \"\$h\" \"\$@\""
  # Says there is none for a helper that is there but not executable.
  stand_in nonefornoexec "RK_DISPLAY_NAME='Example Tool'; . '$rkt_root/scripts/update-forward.sh'"'
[ -x "$h" ] || { rk_update_forward_line "$RK_DISPLAY_NAME" "${h%/*}" >&2; exit 1; }; rk_update_forward "$0" "$@"'
  # Runs an executable file that isn't a program, which bash runs as a script.
  stand_in runsany "RK_DISPLAY_NAME='Example Tool'; . '$rkt_root/scripts/update-forward.sh'"'
[ -e "$h" ] || { rk_update_forward_line "$RK_DISPLAY_NAME" "${h%/*}" >&2; exit 1; }
[ -x "$h" ] || { rk_update_forward_cant_run_line "$RK_DISPLAY_NAME" "${h%/*}" >&2; exit 1; }; trap : INT QUIT HUP TERM; "$h" "$@"'
  # Takes no --json: the helper is given it as a word of its own.
  doctor_in doctor-no-json 's=0; rk_doctor_forward "$0" "$@" || s=$?; echo "ok   the config"; exit "$s"'
  # Its own checks in columns, the level last.
  doctor_in doctor-columns 'own() { echo "config    ok"; }; rk_doctor_forward_all "$0" own "$@"'
  doctor_in doctor-zero 'rk_doctor_forward "$0" "$@" || true; exit 0'
  doctor_in doctor-words '[ -x "$h" ] || { echo "Error: releasekit-update is missing; reinstall Example Tool." >&2; exit 1; }; "$h" --doctor "$@"'
  # The missing helper's doctor line for one there that can't be run, as 0.8 said.
  doctor_in doctor-nonefor-cantrun '[ -e "$h" ] && rk_update_forward_runnable "$h" || { rk_doctor_forward_line "$RK_DISPLAY_NAME" "${h%/*}" >&2; exit 1; }
"$h" --doctor "$@"'
  # 0.8's update: the program check alone, no start check, so bash says why a
  # helper that won't start doesn't, or runs it as a script.
  stand_in nostartcheck "RK_DISPLAY_NAME='Example Tool'; . '$rkt_root/scripts/update-forward.sh'"'
[ -e "$h" ] || { rk_update_forward_line "$RK_DISPLAY_NAME" "${h%/*}" >&2; exit 1; }
rk_update_forward_runnable "$h" || { rk_update_forward_cant_run_line "$RK_DISPLAY_NAME" "${h%/*}" >&2; exit 1; }
trap : INT QUIT HUP TERM; "$h" "$@"'
  # The update's lines for update --doctor too, as 0.8's rk_update_forward said.
  stand_in updatelines-for-doctor "RK_DISPLAY_NAME='Example Tool'; . '$rkt_root/scripts/update-forward.sh'"'
[ -e "$h" ] || { rk_update_forward_line "$RK_DISPLAY_NAME" "${h%/*}" >&2; exit 1; }
rk_update_forward_runnable "$h" && rk_update_forward_starts "$h" || { rk_update_forward_cant_run_line "$RK_DISPLAY_NAME" "${h%/*}" >&2; exit 1; }
rk_update_forward "$0" "$@"'
  # The doctor's line for none, but still the update's for one that can't be run.
  stand_in cantrun-for-doctor "RK_DISPLAY_NAME='Example Tool'; . '$rkt_root/scripts/update-forward.sh'"'
if [ ! -e "$h" ]; then [ "${1:-}" = --doctor ] || rk_update_forward "$0" "$@"; rk_doctor_forward_line "$RK_DISPLAY_NAME" "${h%/*}" >&2; exit 1; fi
rk_update_forward_runnable "$h" && rk_update_forward_starts "$h" || { rk_update_forward_cant_run_line "$RK_DISPLAY_NAME" "${h%/*}" >&2; exit 1; }
rk_update_forward "$0" "$@"'
  # A mark held around the update (check 9): removed by rk_after_update, as the
  # README says; or by an EXIT trap, at the same moments; or by a step that
  # keeps it when no helper started; or before the helper has ended.
  # The first has a doctor too, so one run holds a program to every check.
  local marked='m="$HOME/.example-tool/installing"; [ -d "${m%/*}" ] || mkdir -p "${m%/*}"; : >"$m"'
  stand_in whole "RK_DISPLAY_NAME='Example Tool'; . '$rkt_root/scripts/update-forward.sh'; $marked"'
rk_after_update() { rm -f "$m"; }; rk_update_forward "$0" "$@"' doctor \
    'own() { echo; echo "ok   the config"; echo "warn the cache is large"; }; rk_doctor_forward_all "$0" own "$@"'
  stand_in after-exit "RK_DISPLAY_NAME='Example Tool'; . '$rkt_root/scripts/update-forward.sh'; $marked"'
trap '"'"'rm -f "$m"'"'"' EXIT; rk_update_forward "$0" "$@"'
  stand_in after-started "RK_DISPLAY_NAME='Example Tool'; . '$rkt_root/scripts/update-forward.sh'; $marked"'
rk_after_update() { [ "$1" = not-started ] || rm -f "$m"; }; rk_update_forward "$0" "$@"'
  stand_in after-early "RK_DISPLAY_NAME='Example Tool'; . '$rkt_root/scripts/update-forward.sh'; $marked"'
rm -f "$m"; rk_update_forward "$0" "$@"'
  # Waits out SIGINT and SIGQUIT alone, as 0.7.0's rule said.
  stand_in intonly 'trap : INT QUIT; "$h" "$@"; exit $?'
  # Passes a TERM sent to it alone on to the helper, then waits for it again,
  # waiting out the other three, as a forwarder that holds a mark while the
  # helper runs once did. The helper runs as a job of its own (set -m), so it
  # starts with SIGINT at its default, not ignored as a bare & leaves it. No
  # stand-in passes on a SIGINT so: bash, waiting, sometimes drops the trap.
  stand_in passes-term 'trap : INT QUIT HUP; trap '"'"'kill -s TERM "$c"'"'"' TERM; set -m; "$h" "$@" <&0 & c=$!
while :; do wait "$c"; s=$?; kill -0 "$c" 2>/dev/null || break; done; exit "$s"'
  # The same, passing it on only once work of its own in the trap has ended: a
  # child that waits until the stand-in helper has seen it at work, or has
  # ended. A test that judged it after a moment, not once it had settled, never
  # saw the TERM passed on.
  stand_in passes-term-late 'log="${h%/*}/../../helper.log"; trap "t=1" INT QUIT HUP
trap '"'"'(until grep -qx -e "the program was at work as the helper waited" -e "helper ended" "$log"; do sleep 0.01; done); kill -s TERM "$c"; t=1'"'"' TERM
set -m; "$h" "$@" <&0 & c=$!
while :; do t=; wait "$c"; s=$?; [ -n "$t" ] || break; done; exit "$s"'
  # Doctors that don't wait out a lone signal, their update rk_update_forward:
  # one that runs ReleaseKit's forwarder as releasekit-forward doctor through a
  # child bash and traps nothing, as 0.8.0's README gave a program in another
  # language, so a TERM sent to it alone ends it before the helper; one that
  # passes that TERM on to the helper, as passes-term does; and one that execs
  # the helper, which is then the program a lone signal reaches.
  doctor_in doctor-untrapped "s=0; /bin/bash -c \"\$(cat '$rkt_root/scripts/update-forward.sh')\" releasekit-forward doctor 'Example Tool' \"\$0\" \"\$@\" || s=\$?; exit \"\$s\""
  # A doctor that waits a lone signal out with traps of its own around a child
  # bash running releasekit-forward doctor, as the README gave a program in
  # another language before --own-checks: bash runs the helper as its own
  # child, so the helper is no longer the program's.
  doctor_in doctor-trapped-child "trap : INT QUIT HUP TERM; s=0; /bin/bash -c \"\$(cat '$rkt_root/scripts/update-forward.sh')\" releasekit-forward doctor 'Example Tool' \"\$0\" \"\$@\" || s=\$?; trap - INT QUIT HUP TERM; exit \"\$s\""
  doctor_in doctor-passes-term 'trap : INT QUIT HUP; trap '"'"'kill -s TERM "$c"'"'"' TERM; set -m; "$h" --doctor "$@" <&0 & c=$!
while :; do wait "$c"; s=$?; kill -0 "$c" 2>/dev/null || break; done; exit "$s"'
  doctor_in doctor-execs 'exec "$h" --doctor "$@"'
  # Ignores SIGPIPE before it forwards, as a runtime may as it starts, and never
  # sets it back, so the helper starts with it ignored.
  stand_in pipe-ignored "trap '' PIPE; RK_DISPLAY_NAME='Example Tool'; . '$rkt_root/scripts/update-forward.sh'; rk_update_forward \"\$0\" \"\$@\""
  doctor_in doctor-pipe-ignored 'trap "" PIPE; s=0; rk_doctor_forward "$0" "$@" || s=$?; exit "$s"'
  # Flags too, but its own options read before the update's: --version after
  # --update answers as the app's own.
  printf '%s\n' "RK_DISPLAY_NAME='Example Tool'; . '$rkt_root/scripts/update-forward.sh'" \
    'for w in "$@"; do [ "$w" != --version ] || { echo "example-tool 0.0.1"; exit 0; }; done' \
    '[ "${1:-}" = --update ] || exit 0' 'shift' 'rk_update_forward "$0" "$@"' >"$rkt_tmp/bodies/parses-all"
  fwd_linked+=("$apps/parses-all")
  fwd_link_stand_ins
}

# The two compiled stand-in apps, forward and exec-forward, in $apps: the only
# builds, so only the spec whose cases run them makes them.
fwd_build_compiled() {
  xcrun clang -O2 -Wall -Werror -mmacosx-version-min=14 -arch arm64 -o "$apps/forward" "$here/fixtures/forwarder/forward.c"
  # An app whose update and doctor are flags, through update-forward.sh's text,
  # embedded when it is built as a C string, as a program in another language
  # embeds the vendored file.
  mkdir -p "$rkt_tmp/include"
  {
    printf 'static const char RK_FORWARD_TEXT[] = {\n'
    xxd -i <"$rkt_root/scripts/update-forward.sh"
    printf ', 0x00};\n'
  } >"$rkt_tmp/include/forward-text.h"
  xcrun clang -O2 -Wall -Werror -mmacosx-version-min=14 -arch arm64 -I "$rkt_tmp/include" \
    -o "$apps/exec-forward" "$here/fixtures/forwarder/exec-forward.c"
}

# Copies of ReleaseKit's forwarder that keep every check but its release, in
# $apps, as forward.c is: its file without the line naming it, sourced by a
# bash program; its file naming another, as a program that embedded a stale
# one execs it; and a doctor of its own.
fwd_copies() {
  sed '/^rkuf_release=/d' "$rkt_root/scripts/update-forward.sh" >"$apps/copied-forward.sh"
  sed 's/^rkuf_release=.*/rkuf_release=0.8.0/' "$rkt_root/scripts/update-forward.sh" >"$apps/stale-forward.sh"
  stand_in copied "RK_DISPLAY_NAME='Example Tool'; . '$apps/copied-forward.sh'; rk_update_forward \"\$0\" \"\$@\""
  stand_in stale "exec /bin/bash -c \"\$(cat '$apps/stale-forward.sh')\" releasekit-forward update 'Example Tool' \"\$0\" \"\$@\""
  doctor_in doctor-copy 'trap : INT QUIT HUP TERM; s=0; "$h" --doctor "$@" || s=$?; exit "$s"'
  fwd_link_stand_ins
}

# Every case, side by side: as many at once as rkt_part_jobs says, through
# xargs, never a bare &, which would leave a job ignoring SIGINT. A case that
# ended without its counts, or with a status, is a failure of its own.
# Usage: fwd_run_cases SPEC, the path of the spec that calls it
fwd_run_cases() {
  local rkt_spec="$1" rkt_cases=() rkt_name rkt_next rkt_group="" rkt_case_passed rkt_case_failed rkt_case_status
  while IFS= read -r rkt_name; do rkt_cases+=("$rkt_name"); done < <(compgen -A function case_)
  printf '%s\n' "${rkt_cases[@]}" \
    | RKT_FWD_TMP="$rkt_tmp" xargs -P "$(rkt_part_jobs)" -n 1 "$BASH" "$rkt_spec" || true
  for rkt_name in "${rkt_cases[@]}"; do
    rkt_next="${rkt_name#case_}"
    rkt_next="${rkt_next%%_*}"
    if [ "$rkt_next" != "$rkt_group" ]; then
      rkt_group="$rkt_next"
      case "$rkt_group" in
        1keep) echo "test/forwarder: forwarders that keep rule 13" ;;
        2fail) echo "test/forwarder: forwarders that don't" ;;
        4build) echo "test/forwarder --build: what it keeps for the runs after it" ;;
        *) echo "test/forwarder: words it doesn't take" ;;
      esac
    fi
    printf '%s\n' "$(<"$rkt_tmp/cases/$rkt_name.log")"
    rkt_case_passed=0 rkt_case_failed=0 rkt_case_status=-1
    [ ! -f "$rkt_tmp/cases/$rkt_name.counts" ] \
      || read -r rkt_case_passed rkt_case_failed rkt_case_status <"$rkt_tmp/cases/$rkt_name.counts"
    rkt_passed=$((rkt_passed + rkt_case_passed))
    rkt_failed=$((rkt_failed + rkt_case_failed))
    if [ "$rkt_case_status" != 0 ]; then
      rkt_failed=$((rkt_failed + 1))
      echo "  FAIL  $rkt_name ended with status $rkt_case_status, not 0" >&2
    fi
  done
}
