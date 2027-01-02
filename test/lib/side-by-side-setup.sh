# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034 # rkt_tmp, rkt_root, shell, label and v are the spec's, rkt_status its to read
# shellcheck disable=SC2016 # each job's body is expanded by the job's own shell
# What the specs of scripts/side-by-side.sh share (side-by-side-spec, -waits-spec and
# -stops-spec): the caller each case runs, the jobs it is given, and looks at what it
# did. A look starts no program, and a wait starts one however long it lasts: a grep
# or a sleep for each was most of what these specs started. Sourced after helpers.sh,
# with rkt_tmp set and RKT_RECORD made (rkt_record_file).

lib="$rkt_root/scripts/side-by-side.sh"
# For the patterns of has_line, last_line and count_lines.
shopt -s extglob

# Waits until each FILE is there and holds WHAT: that many lines, or, for what isn't a
# number, that text. Five minutes of looks end a hang alone, counted, as the driver's
# RKT_EVENTS stops the clock; it then says so, in the case's timed-out file too, and
# fails. Usage: rkt_until FILE WHAT [FILE WHAT]...
rkt_until() {
  command /usr/bin/perl -e '
    my $looks = 6000;
    while (my ($file, $what) = splice @ARGV, 0, 2) {
      until (holds($file, $what)) {
        if (!$looks--) {
          my $said = "timed out after 6000 looks, 0.05 s apart, waiting for $file to hold: $what\n";
          open my $note, ">>", "$ENV{RKT_CASE}/timed-out";
          print $note $said;
          print STDERR $said;
          exit 1;
        }
        select undef, undef, undef, 0.05;
      }
    }
    sub holds {
      my ($file, $what) = @_;
      open my $in, "<", $file or return 0;
      my $text = join "", <$in>;
      return $what =~ /^\d+$/ ? ($text =~ tr/\n//) >= $what : index($text, $what) >= 0;
    }' "$@"
}
# FILE holds TEXT. Usage: rkt_holds FILE TEXT
rkt_holds() {
  local text=""
  [ ! -f "$1" ] || IFS= read -r -d '' text <"$1" || true
  [[ "$text" == *"$2"* ]]
}
# The driver and its jobs have both too.
declare -f rkt_until rkt_holds >>"$RKT_RECORD"

# The caller: rk_side_by_side ARG..., called bare under set -euo pipefail with
# set +e around it (in an if, with RKT_IN_IF), rk_job NAME sourcing the case's
# jobs/NAME, RKT_CALLER_TRAP as its own INT trap. What it ended with goes to
# the case's result.
cat >"$rkt_tmp/driver" <<'EOF'
set -euo pipefail
. "$RKT_LIB"
. "$RKT_RECORD"
rk_job() { . "$RKT_CASE/jobs/$1"; }
# This shell's own process, in own_pid, a subshell's too. Taken first: in a background
# command's own arguments, BASHPID would be its fork's.
rkt_own_pid() { own_pid="$BASHPID"; }
[ -z "${RKT_CALLER_TRAP:-}" ] || trap "$RKT_CALLER_TRAP" INT
[ -z "${RKT_CD:-}" ] || cd "$RKT_CD"
# With RKT_RMS, each rm the runner starts is noted in that file.
[ -z "${RKT_RMS:-}" ] || rm() { echo "rm" >>"$RKT_RMS"; command rm "$@"; }
# With RKT_FD9, the caller holds fds 9 and 250 open on that file; with RKT_XTRACE,
# it runs traced.
[ -z "${RKT_FD9:-}" ] || exec 9>>"$RKT_FD9" 250>>"$RKT_FD9"
[ -z "${RKT_XTRACE:-}" ] || set -x
# With RKT_WATCH, each sleep of the runner's own is noted in the case's sleeps, and
# each watcher it starts in watcher. RKT_WATCH says which watcher it has: real, the
# runner's own; quiet, that one without its line each second; strangers, one given the
# last job's number for each; ends, one that ends at once; none, as the caller holds
# every descriptor it might take.
if [ -n "${RKT_WATCH:-}" ]; then
  sleep() {
    case "${FUNCNAME[1]-}" in rk_*) echo "$1" >>"$RKT_CASE/sleeps" ;; esac
    command sleep "$@"
  }
  rkt_watcher="$(declare -f rk_sbs_watcher)"
  if [ "$RKT_WATCH" = quiet ]; then
    case "$rkt_watcher" in *"% 10 == 0"*) rkt_watcher="${rkt_watcher/"% 10 == 0"/% 10 == 10}" ;; *) exit 98 ;; esac
  fi
  eval "rkt_$rkt_watcher"
  rk_sbs_watcher() {
    local own_pid
    rkt_own_pid
    rkt_record "$RKT_CASE/watcher" "$own_pid"
    case "$RKT_WATCH" in strangers) rk_sbs_pids=("${rk_sbs_pids[1]}" "${rk_sbs_pids[1]}") ;; ends) exit 0 ;; esac
    rkt_rk_sbs_watcher
  }
  if [ "$RKT_WATCH" = none ]; then
    for rkt_fd in 190 191 192 193 194 195 196 197 198 199; do eval "exec $rkt_fd>>\"\$RKT_CASE/held-open\""; done
  fi
fi
# With RKT_HELD, a job's name: that job's shell, its status written, becomes a
# sleep that only a signal ends. rkt_release lets the job end and waits for that,
# at RKT_HELD_AT: as the runner's stop starts, or at its first TERM.
if [ -n "${RKT_HELD:-}" ]; then
  exit() {
    local own_pid
    if [ "${FUNCNAME[1]-}" != rk_sbs_run ] || [ "${rk_sbs_groups##*/}" != "$RKT_HELD.groups" ]; then builtin exit "$@"; fi
    rkt_own_pid
    rkt_record "$RKT_CASE/pids" "$own_pid"
    : >"$RKT_CASE/held"
    exec /bin/sleep 900
  }
  rkt_release() {
    [ ! -e "$RKT_CASE/release" ] || return 0
    : >"$RKT_CASE/release"
    rkt_until "$RKT_CASE/held" 0
  }
  case "$RKT_HELD_AT" in
    start) eval "rkt_$(declare -f rk_sbs_stop)"; rk_sbs_stop() { rkt_release; rkt_rk_sbs_stop; } ;;
    term) eval "rkt_$(declare -f rk_sbs_signal)"; rk_sbs_signal() { [ "$1" != TERM ] || rkt_release; rkt_rk_sbs_signal "$@"; } ;;
  esac
fi
# With RKT_BUSY, each 0.2 s sleep takes a second, as on a busy machine, and those once
# the failure's line is out, the stop's, are noted in the case's polls.
if [ -n "${RKT_BUSY:-}" ]; then
  sleep() {
    [ "$1" = 0.2 ] || { command sleep "$@"; return; }
    ! rkt_holds "$RKT_OUT" "bad FAILED" || echo poll >>"$RKT_CASE/polls"
    command sleep 1
  }
fi
# With RKT_EVENTS, each TERM and KILL to a group is noted in that file, by the
# log folder of the run that sends it, and the clock stands still: SECONDS, once
# unset, is a variable like any other, so a stop's wait ends by its count alone.
# Each is perl's, which notes it in the same step, and the times in the notes of a
# nested run, by that clock, are an hour on, past any job's start. Each
# sleep of a stop is noted as well: a nested run's never returns, so the KILL is left
# to the outermost, and the outermost's returns once the stubborn job has had its
# TERM, and the group in quick-group, if any, has gone; the one numbered RKT_TERM_AT
# first sends the runner a TERM of its own.
if [ -n "${RKT_EVENTS:-}" ]; then
  rkt_kill='kill "-$signal"' rkt_noted='open my $e, ">>", $ENV{RKT_EVENTS}; print $e "$ENV{RKT_LOGS} -$signal $group\n"; close $e; '
  case "$rk_sbs_perl" in *"$rkt_kill"*) ;; *) exit 98 ;; esac
  rkt_slept=0
  /usr/bin/perl() {
    RKT_LOGS="${rk_sbs_logdir##*/}" command /usr/bin/perl "$1" "${2/"$rkt_kill"/$rkt_noted$rkt_kill}" "${@:3}"
  }
  eval "rkt_$(declare -f rk_sbs_note)"
  rk_sbs_note() { local SECONDS=3600; rkt_rk_sbs_note "$@"; }
  sleep() {
    [ "$1" = 0.2 ] && [ "${FUNCNAME[1]-}" = rk_sbs_stop ] || { command sleep "$@"; return; }
    [ -z "${RKT_NESTED:-}" ] || { command sleep 900; return; }
    [ -s "$RKT_CASE/signals" ] || rkt_until "$RKT_CASE/signals" 1 || echo "no TERM reached the stubborn job" >"$RKT_CASE/signals"
    while [ -s "$RKT_CASE/quick-group" ] && builtin kill -0 -- "-$(<"$RKT_CASE/quick-group")" 2>/dev/null; do
      command sleep 0.1
    done
    echo "slept $1" >>"$RKT_EVENTS"
    rkt_slept=$((rkt_slept + 1))
    [ "$rkt_slept" != "${RKT_TERM_AT:-}" ] || builtin kill -TERM "$$"
  }
  unset SECONDS
  SECONDS=0
fi
# With RKT_REFUSED, a process's number: asked by the runner when that one started
# (proc_info, 336), the answer is made up, macOS's refusal of one that runs as root
# (-1, with EPERM, 1), so that no case starts a set-user-ID program, which a sandbox
# that holds signals in refuses. Every other question goes to macOS.
if [ -n "${RKT_REFUSED:-}" ]; then
  /usr/bin/perl() {
    local rkt_refusal='BEGIN { *CORE::GLOBAL::syscall = sub {
      if ($_[0] == 336 && $_[2] == $ENV{RKT_REFUSED}) { $! = 1; return -1 }
      CORE::syscall($_[0], @_[1 .. $#_]) } } '
    command /usr/bin/perl "$1" "$rkt_refusal$2" "${@:3}"
  }
fi
# With RKT_LATE, a stop that has read the nested runs' notes goes on once the run of
# the job late has started its own, or that job is gone.
if [ -n "${RKT_LATE:-}" ]; then
  eval "rkt_$(declare -f rk_sbs_kill_nested)"
  rk_sbs_kill_nested() {
    local late text
    rkt_rk_sbs_kill_nested
    : >"$RKT_CASE/notes-read"
    read -r late <"$RKT_CASE/pids"
    while text="$(<"$RKT_CASE/pids")" && [[ "$text" != *$'\n'*$'\n'* ]] && kill -0 "$late" 2>/dev/null; do
      command sleep 0.1
    done
  }
fi
# With RKT_UNGUARDED, called bare under set -euo pipefail with no set +e, as
# an app's release checks may: a failed run ends the caller with its status.
[ -z "${RKT_UNGUARDED:-}" ] || rk_side_by_side "$@"
set +e
if [ -n "${RKT_IN_IF:-}" ]; then
  if rk_side_by_side "$@"; then rkt_s=0; else rkt_s=$?; fi
else
  rk_side_by_side "$@"
  rkt_s=$?
fi
set -e
printf 'status=%s failed=%s stopped=%s\n%s\n' "$rkt_s" "${RK_FAILED[*]-}" "${RK_STOPPED[*]-}" "$(trap -p INT)" \
  >"$RKT_CASE/result"
exit "$rkt_s"
EOF
export RKT_LIB="$lib"
# The driver's output, for a job that waits on a line the runner prints.
export RKT_OUT="$rkt_tmp/out"

# A job's lines that record its own process and a sleep it starts, then wait.
# Its sleep outlasts every wait in these specs, so only a stop or an interrupt
# ends it.
rkt_records='rkt_own_pid
sleep 900 &
rkt_record "$RKT_CASE/pids" "$own_pid" "$!"
wait'
# The same for a job that notes TERM and goes on, its sleep ignoring TERM from the start.
rkt_stubborn='trap "" TERM
sleep 900 &
sleeper=$!
trap '\''echo "stubborn got TERM" >>"$RKT_CASE/signals"'\'' TERM
rkt_own_pid
rkt_record "$RKT_CASE/pids" "$own_pid" "$sleeper"
while kill -0 "$sleeper" 2>/dev/null; do wait "$sleeper" || true; done'

# Usage: sbs_case NAME: a fresh folder for the case, its jobs and its logs.
sbs_case() {
  RKT_CASE="$rkt_tmp/$label/$1"
  export RKT_CASE
  mkdir -p "$RKT_CASE/jobs" "$RKT_CASE/logs" "$RKT_CASE/tmp"
  : >"$RKT_CASE/pids"
}
# Usage: job NAME BODY: the job rk_job NAME runs, in its own subshell.
job() { printf '%s\n' "$2" >"$RKT_CASE/jobs/$1"; }

# Usage: sbs_run ARG...: the driver, its stdin a line it must never see,
# stdout in $rkt_tmp/out and stderr in $rkt_tmp/err; sets rkt_status and
# rkt_took (seconds), and shows any job's wait that timed out, in rkt_timed_out too.
sbs_run() {
  local began=$SECONDS
  rkt_status=0
  TMPDIR="$RKT_CASE/tmp" "$shell" "$rkt_tmp/driver" "$@" <<<"typed at the terminal" \
    >"$rkt_tmp/out" 2>"$rkt_tmp/err" || rkt_status=$?
  rkt_took=$((SECONDS - began))
  rkt_timed_out=""
  if [ -s "$RKT_CASE/timed-out" ]; then
    rkt_timed_out="$(<"$RKT_CASE/timed-out")"
    echo "        $rkt_timed_out" >&2
    : >"$RKT_CASE/timed-out"
  fi
}
# Usage: sbs_start ARG...: the driver in the background, in a group of its own, its
# process in $driver.
sbs_start() {
  rkt_status=0
  set -m
  TMPDIR="$RKT_CASE/tmp" "$shell" "$rkt_tmp/driver" "$@" >"$rkt_tmp/out" 2>"$rkt_tmp/err" &
  driver=$!
  set +m
}

# The lines of FILE, the driver's output with none given, that are whole PATTERN, a glob
# in which +([0-9]) is a number. Usage: count_lines PATTERN [FILE]
count_lines() {
  local line n=0 file="${2:-$rkt_tmp/out}"
  if [ -f "$file" ]; then
    while IFS= read -r line; do
      # shellcheck disable=SC2053 # a pattern
      [[ "$line" != $1 ]] || n=$((n + 1))
    done <"$file"
  fi
  echo "$n"
}
# Usage: has_line PATTERN [FILE]
has_line() { [ "$(count_lines "$@")" != 0 ]; }
# Usage: nth_line N FILE
nth_line() {
  local line="" n
  [ -f "$2" ] || return 0
  for ((n = 0; n < $1; n++)); do IFS= read -r line || line=""; done <"$2"
  printf '%s\n' "$line"
}
# The output's last line is like PATTERN. Usage: last_line PATTERN
last_line() {
  local line="" next
  while IFS= read -r next; do line="$next"; done <"$rkt_tmp/out"
  # shellcheck disable=SC2053 # a pattern
  [[ "$line" == $1 ]] || { echo "        its last line: $line" >&2; return 1; }
}
# The number in the output of the first line holding TEXT. Usage: line_of TEXT
line_of() {
  local line n=0
  while IFS= read -r line; do
    n=$((n + 1))
    [[ "$line" != *"$1"* ]] || { echo "$n"; return 0; }
  done <"$rkt_tmp/out"
  return 1
}

err_says() { rkt_holds "$rkt_tmp/err" "$1" || { sed 's/^/        /' "$rkt_tmp/err" >&2; return 1; }; }
err_empty() { [ ! -s "$rkt_tmp/err" ] || { sed 's/^/        /' "$rkt_tmp/err" >&2; return 1; }; }
result_is() { test "$(nth_line 1 "$RKT_CASE/result")" = "$1"; }
# Every process recorded in FILE, the case's pids with none given, is gone, and then none
# is left to end at the exit. Usage: none_alive [FILE]
none_alive() {
  local pid alive="" file="${1:-$RKT_CASE/pids}"
  while IFS= read -r pid; do
    [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null || alive+=" $pid"
  done <"$file"
  [ -z "$alive" ] || { echo "        still running:$alive" >&2; return 1; }
  : >"$file.noted"
}
# none_alive, once they have had the time to go: five minutes end a hang alone.
# Usage: all_gone [FILE]
all_gone() {
  local file="${1:-$RKT_CASE/pids}"
  none_alive "$file" 2>/dev/null && return 0
  /usr/bin/perl -ne 'BEGIN { $looks = 6000 } chomp; select undef, undef, undef, 0.05 while $_ && kill(0, $_) && $looks-- > 0' "$file"
  none_alive "$file"
}

# A stop held to what it does and in what order, never to how long it took: a
# job that ignores TERM, by itself (stubborn) and two nested runs down (deep),
# each job's group in groups, the outermost first, and the stop's every TERM,
# KILL and sleep in events (the driver's RKT_EVENTS).
# Usage: stop_case NAME
stop_case() {
  local own='/usr/bin/perl -e '\''print getpgrp(0), "\n"'\'' >>"$RKT_CASE/groups"'
  sbs_case "$1"
  : >"$RKT_CASE/events"
  job stubborn "$own
$rkt_stubborn"
  job nest "$own"'
mkdir "$RKT_CASE/nest-logs"
export RKT_NESTED=1
rk_side_by_side "$RKT_CASE/nest-logs" stubborn'
  job deep "$own"'
mkdir "$RKT_CASE/deep-logs"
export RKT_NESTED=1
rk_side_by_side "$RKT_CASE/deep-logs" nest'
}
# sbs_start with RKT_EVENTS. Usage: stop_driver ARG...
stop_driver() { RKT_EVENTS="$RKT_CASE/events" sbs_start "$@"; }
# The stubborn job is waiting, and with DEPTH 3, so are the notes of both nested
# runs. Usage: stop_ready DEPTH
stop_ready() {
  if [ "$1" = 1 ]; then rkt_until "$RKT_CASE/pids" 2; else rkt_until "$RKT_CASE/pids" 2 "$RKT_CASE/logs/deep.groups" 2; fi
}
# Usage: stop_went DEPTH [again]: the events are each run's TERM to its job, the
# outermost's wait, ten sleeps of 0.2 s, and then its KILL to its own job and to
# each nested one; again, a second TERM of its own after the first sleep.
stop_went() {
  local group runs=(logs deep-logs nest-logs) groups=() i
  while IFS= read -r group; do groups+=("$group"); done <"$RKT_CASE/groups"
  {
    for ((i = 0; i < $1; i++)); do echo "${runs[$i]} -TERM ${groups[$i]}"; done
    [ -z "${2:-}" ] || printf '%s\n' "slept 0.2" "logs -TERM ${groups[0]}"
    for ((i = 0; i < 10; i++)); do echo "slept 0.2"; done
    for ((i = 0; i < $1; i++)); do echo "logs -KILL ${groups[$i]}"; done
  } >"$RKT_CASE/expected"
  test "${#groups[@]}" = "$1" && has_line "stubborn got TERM" "$RKT_CASE/signals" && events_expected
}
# The events are the expected ones, or the difference is shown.
events_expected() {
  [ "$(<"$RKT_CASE/expected")" = "$(<"$RKT_CASE/events")" ] || { diff "$RKT_CASE/expected" "$RKT_CASE/events" >&2; return 1; }
}
