# shellcheck shell=bash
# Runs an app's jobs (its checks, its builds) at once, each in a process group
# of its own with its output in a log, and keeps every failure readable
# (README.md, "Running checks side by side"). bin/side-by-side runs make
# targets through it; an app's hooks may source it for jobs of their own.
#
# rk_side_by_side [--stop-on-failure] LOGDIR NAME...
#
# Runs the app's `rk_job NAME` for every NAME at once, in a subshell under
# set -e, with no input and its output in LOGDIR/NAME.log, and prints a line
# for each as it ends. With --stop-on-failure, the first job to fail stops the
# rest. Then shows each failed job's log, or for a long one its FAIL and error:
# lines and its tail, and ends with one line for the whole run. Returns 0 when
# every job passed, 1 when any failed (RK_FAILED names them, RK_STOPPED those
# the first failure stopped), 2 when it can't run them. An interrupt (INT,
# TERM or HUP) stops every job, then ends the caller by that same signal, or
# runs the caller's own trap for it, returning 130 should the caller go on.
# Everything but a refusal goes to stdout, so `>&3` takes it all to the
# terminal. RK_SIDE_BY_SIDE_GRACE: seconds a stopped job has before it is
# killed (2). Every local is rk_sbs_, so rk_job sees the caller's variables.
# A run leaves $! changed.

rk_side_by_side() {
  local rk_sbs_stop_on_failure=false rk_sbs_logdir rk_sbs_name rk_sbs_i rk_sbs_how=""
  local rk_sbs_pending rk_sbs_stopping=false rk_sbs_traps rk_sbs_monitor=false
  local rk_sbs_grace rk_sbs_started rk_sbs_pids=() rk_sbs_ignored=false
  local rk_sbs_interrupted="" rk_sbs_forking=false rk_sbs_quiet=false
  local rk_sbs_left rk_sbs_reaped="" rk_sbs_old rk_sbs_told=false rk_sbs_ran=() rk_sbs_watch=""
  local rk_sbs_gone=() rk_sbs_since=0 rk_sbs_epoch="" rk_sbs_forked=() rk_sbs_before="" rk_sbs_sent=()
  local rk_sbs_on=() rk_sbs_still=() rk_sbs_raised=""
  if [ "${1:-}" = --stop-on-failure ]; then
    rk_sbs_stop_on_failure=true
    shift
  fi
  if [ $# -lt 2 ]; then
    echo "side-by-side: nothing to run: give a folder for the logs, then each job's name" >&2
    return 2
  fi
  rk_sbs_logdir="$1"
  shift
  local rk_sbs_names=("$@") rk_sbs_ended=() rk_sbs_seen=" "
  if ! declare -F rk_job >/dev/null; then
    echo "side-by-side: nothing says how to run a job" >&2
    echo "    define rk_job NAME, which runs the job NAME, before rk_side_by_side" >&2
    return 2
  fi
  rk_sbs_errexit_probe
  if $rk_sbs_ignored; then
    echo "side-by-side: can't run jobs here: bash would let a failing command inside one pass unseen" >&2
    echo "    call rk_side_by_side bare, never in an if, || or &&; set +e around it reads its status" >&2
    return 2
  fi
  if [ ! -d "$rk_sbs_logdir" ]; then
    echo "side-by-side: the folder for the logs, $rk_sbs_logdir, doesn't exist" >&2
    return 2
  fi
  for rk_sbs_name in "${rk_sbs_names[@]}"; do
    case "$rk_sbs_name" in
      '' | */* | . | ..)
        echo "side-by-side: \"$rk_sbs_name\" can't name a job: its log is named after it" >&2
        return 2 ;;
    esac
    case "$rk_sbs_seen" in
      *" $rk_sbs_name "*)
        echo "side-by-side: $rk_sbs_name is named twice; each job runs once" >&2
        return 2 ;;
    esac
    rk_sbs_seen+="$rk_sbs_name "
  done
  rk_sbs_grace="${RK_SIDE_BY_SIDE_GRACE-2}"
  case "$rk_sbs_grace" in
    '' | *[!0-9]*)
      echo "The stop grace \"$rk_sbs_grace\" isn't a whole number of seconds; giving a stopped job the default 2."
      rk_sbs_grace=2 ;;
  esac
  # By ten, or bash takes 08 for a broken octal number.
  rk_sbs_grace=$((10#$rk_sbs_grace))

  RK_FAILED=()
  RK_STOPPED=()
  rk_sbs_started=$SECONDS
  # The caller's traps, to put back, never a runner's own: MEASURED (bash
  # 5.3), trap -p in a subshell shows its parent's traps until it sets one, so
  # a run nested in a job read the outer run's for the caller's, and each
  # interrupt ran its own again, thousands of times, until the outer stop
  # killed it. Bash 3.2 shows none there, and none in a pipeline either, so
  # trap -p is read alone and its lines filtered after (MEASURED: piped to
  # sed, bash 3.2 lost the caller's own traps).
  rk_sbs_traps="$(trap -p INT TERM HUP)"
  if [ -n "$rk_sbs_traps" ]; then
    local rk_sbs_kept="" rk_sbs_line rk_sbs_own="'rk_sbs_interrupt [A-Z]*'" rk_sbs_break=$'\n'
    while IFS= read -r rk_sbs_line; do
      [[ "$rk_sbs_line" =~ $rk_sbs_own ]] || rk_sbs_kept+="$rk_sbs_line$rk_sbs_break"
    done <<<"$rk_sbs_traps"
    rk_sbs_traps=${rk_sbs_kept%"$rk_sbs_break"}
  fi
  case "$-" in *m*) rk_sbs_monitor=true ;; esac
  # Each fork's stderr is /dev/null, the job's own handed back through fd 9,
  # so bash's line from a forked job that couldn't set its process group goes
  # nowhere: noise, as the job is still in a group of its own (MEASURED, 3 in
  # 2000 forks beside 48 CPU burners). Only while the caller holds no fd 9.
  { true >&9; } 2>/dev/null || rk_sbs_quiet=true
  # What the times in a nested run's notes count from, by SECONDS. Read before the
  # clock: a note's time may be a second late, never before its job's start.
  if [ -n "${RK_SIDE_BY_SIDE_GROUPS-}" ]; then
    rk_sbs_since=$SECONDS
    rk_sbs_epoch="$(/bin/date +%s)" || rk_sbs_epoch=""
    case "$rk_sbs_epoch" in *[!0-9]*) rk_sbs_epoch="" ;; esac
  fi
  trap 'rk_sbs_interrupt INT' INT
  trap 'rk_sbs_interrupt TERM' TERM
  trap 'rk_sbs_interrupt HUP' HUP
  for rk_sbs_name in "${rk_sbs_names[@]}"; do
    [ -z "$rk_sbs_interrupted" ] || return 130
    # Only where an earlier run left one, so a first run starts no rm.
    rk_sbs_old=("${rk_sbs_logdir:?}/${rk_sbs_name:?}.status" "${rk_sbs_logdir:?}/${rk_sbs_name:?}.groups")
    if [ -e "${rk_sbs_old[0]}" ] || [ -L "${rk_sbs_old[0]}" ] || [ -e "${rk_sbs_old[1]}" ] || [ -L "${rk_sbs_old[1]}" ]; then
      rm -f "${rk_sbs_old[@]}"
    fi
    # Job control for each job's fork alone, which puts the job and all it
    # starts in a process group of its own; left on, all else it starts would be.
    # Until the fork $! is the last one's, or the finished probe's.
    rk_sbs_before="$!"
    rk_sbs_forking=true
    set -m
    if $rk_sbs_quiet; then
      { rk_sbs_run "$rk_sbs_name" "$rk_sbs_logdir" 2>&9 9>&- & } 9>&2 2>/dev/null
    else
      rk_sbs_run "$rk_sbs_name" "$rk_sbs_logdir" &
    fi
    if [ -n "$rk_sbs_interrupted" ]; then
      # Stopped since, and the caller goes on: a job forked after the stop runs nothing.
      rk_sbs_forking=false
      $rk_sbs_monitor || set +m
      wait "$!" 2>/dev/null || true
      return 130
    fi
    rk_sbs_forked[${#rk_sbs_pids[@]}]=$SECONDS
    rk_sbs_pids+=("$!")
    rk_sbs_note + "$!"
    rk_sbs_forking=false
    $rk_sbs_monitor || set +m
    rk_sbs_ended+=("")
  done

  rk_sbs_pending=${#rk_sbs_names[@]}
  while [ "$rk_sbs_pending" -gt 0 ]; do
    for rk_sbs_i in "${!rk_sbs_names[@]}"; do
      [ -z "$rk_sbs_interrupted" ] || break 2
      [ -z "${rk_sbs_ended[$rk_sbs_i]}" ] || continue
      # The status is written last, so a job is done once it is there, or once
      # its process is gone, should a signal have ended it first, or once the
      # wait for the last job reaped it.
      if $rk_sbs_stopping || [ -n "$rk_sbs_reaped" ] \
        || [ -f "$rk_sbs_logdir/${rk_sbs_names[$rk_sbs_i]}.status" ] \
        || ! rk_sbs_there "${rk_sbs_pids[$rk_sbs_i]}"; then
        rk_sbs_end "$rk_sbs_i" "$rk_sbs_stopping" "$rk_sbs_reaped"
        [ -z "$rk_sbs_interrupted" ] || break 2
        rk_sbs_ended[rk_sbs_i]="$rk_sbs_how"
        rk_sbs_pending=$((rk_sbs_pending - 1))
        if [ "$rk_sbs_how" = failed ] && $rk_sbs_stop_on_failure && ! $rk_sbs_stopping \
          && [ "$rk_sbs_pending" -gt 0 ]; then
          rk_sbs_stopping=true
          rk_sbs_unwatch
          rk_sbs_stop
        fi
      else
        rk_sbs_left=$rk_sbs_i
      fi
    done
    # The last job is waited for, not polled, so its line comes as it ends.
    if [ "$rk_sbs_pending" = 1 ] && ! $rk_sbs_stopping; then
      rk_sbs_unwatch
      rk_sbs_await "$rk_sbs_left"
    else
      [ "$rk_sbs_pending" = 0 ] || $rk_sbs_stopping || rk_sbs_pause
    fi
  done
  rk_sbs_unwatch
  [ -z "$rk_sbs_interrupted" ] || return 130
  trap - INT TERM HUP
  eval "$rk_sbs_traps"

  for rk_sbs_i in "${!rk_sbs_names[@]}"; do
    case "${rk_sbs_ended[$rk_sbs_i]}" in
      failed) RK_FAILED+=("${rk_sbs_names[$rk_sbs_i]}") ;;
      stopped) RK_STOPPED+=("${rk_sbs_names[$rk_sbs_i]}") ;;
      "left running") rk_sbs_still+=("${rk_sbs_names[$rk_sbs_i]}") ;;
    esac
  done
  if [ "${#RK_FAILED[@]}" = 0 ]; then
    echo "$(rk_sbs_count "${#rk_sbs_names[@]}") passed side by side in $((SECONDS - rk_sbs_started)) s"
    return 0
  fi
  for rk_sbs_name in "${RK_FAILED[@]}"; do
    rk_sbs_show "$rk_sbs_name" "$rk_sbs_logdir/$rk_sbs_name.log"
    rk_sbs_metal_moved "$rk_sbs_logdir/$rk_sbs_name.log"
  done
  echo ""
  printf '%s of %s failed side by side in %s s: %s' "${#RK_FAILED[@]}" "$(rk_sbs_count "${#rk_sbs_names[@]}")" \
    "$((SECONDS - rk_sbs_started))" "$(rk_sbs_join "${RK_FAILED[@]}")"
  [ "${#RK_STOPPED[@]}" = 0 ] || printf '; stopped: %s' "$(rk_sbs_join "${RK_STOPPED[@]}")"
  [ "${#rk_sbs_still[@]}" = 0 ] || printf '; left running: %s' "$(rk_sbs_join "${rk_sbs_still[@]}")"
  printf '. Logs: %s\n' "$rk_sbs_logdir"
  return 1
}

# Sets rk_sbs_ignored to true when bash would let a job's failing command
# pass: called in an if, || or &&, bash ignores set -e in all the call runs, a
# job's own subshell and its set -e included. Called bare, as its own call
# would be such a place. Probed as a job runs, in a background subshell:
# MEASURED, bash 3.2 keeps ignoring set -e there, though not in a $(…).
rk_sbs_errexit_probe() {
  local rk_sbs_was_e=false rk_sbs_probe
  case "$-" in *e*) rk_sbs_was_e=true ;; esac
  set +e
  (
    set -e
    false
    exit 0
  ) &
  wait "$!"
  rk_sbs_probe=$?
  ! $rk_sbs_was_e || set -e
  rk_sbs_ignored=false
  [ "$rk_sbs_probe" != 0 ] || rk_sbs_ignored=true
}

# One job, its status and seconds written beside its log once it ends. The
# app's rk_job runs bare in a subshell under set -e, never in an if, || or &&,
# where bash would drop set -e inside it.
rk_sbs_run() {
  # The run was interrupted before this fork, so no stop knows of it.
  [ -z "$rk_sbs_interrupted" ] || exit 130
  local rk_sbs_status rk_sbs_began=$SECONDS rk_sbs_groups="$2/$1.groups"
  # The job's fork is made with job control on, and its shell keeps the flag
  # (MEASURED, bash 3.2 and 5.3): so a run nested in the job read it as the
  # caller's own, left it on, and every command the job ran after it went in
  # a process group of its own, out of reach of this run's stop. Off here, the
  # job stays in the one group the fork made, and a nested run finds it off.
  set +m
  set +e
  # In full, since the job may change folder before it starts a run of its own.
  case "$rk_sbs_groups" in /*) ;; *) rk_sbs_groups="$PWD/$rk_sbs_groups" ;; esac
  [ -z "${RK_SIDE_BY_SIDE_GROUPS-}" ] || rk_sbs_groups="$RK_SIDE_BY_SIDE_GROUPS"$'\n'"$rk_sbs_groups"
  export RK_SIDE_BY_SIDE_GROUPS="$rk_sbs_groups"
  (
    set -e
    rk_job "$1"
  ) </dev/null >"$2/$1.log" 2>&1
  rk_sbs_status=$?
  echo "$rk_sbs_status $((SECONDS - rk_sbs_began))" >"$2/$1.status"
  exit "$rk_sbs_status"
}

# Waits for the next look at the jobs: until the run's one watcher says one has
# ended, or about a second. It starts here, once every job is forked, so that none
# holds its pipe. With nothing to read (no descriptor free, no watcher), it sleeps.
rk_sbs_pause() {
  local rk_sbs_fd=190
  if [ -z "$rk_sbs_watch" ]; then
    # Not one the caller holds.
    while [ "$rk_sbs_fd" -lt 200 ] && eval "{ true <&$rk_sbs_fd; } 2>/dev/null"; do rk_sbs_fd=$((rk_sbs_fd + 1)); done
    if [ "$rk_sbs_fd" = 200 ] || ! { eval "exec $rk_sbs_fd< <(rk_sbs_watcher)"; } 2>/dev/null; then rk_sbs_fd=none; fi
    rk_sbs_watch=$rk_sbs_fd
  fi
  # No -t: MEASURED (bash 3.2 and 5.3), its alarm goes off inside a trap that runs
  # during the read, and cuts an interrupt's stop short, its jobs left running.
  [ "$rk_sbs_watch" = none ] || ! read -r -u "$rk_sbs_watch" _ || return 0
  sleep 0.2
}

# A line when a job has gone, and every second for one whose number is another's by
# then. Nothing ends it by number: it ends with one job left, or with its runner. It
# lets go (6 is close) of all the caller holds open, such as a lock.
rk_sbs_watcher() {
  # shellcheck disable=SC2016 # perl's own
  exec /usr/bin/perl -e '
    syscall(6, $_) for 3 .. 255;
    my ($runner, $looks, @jobs) = (getppid, 0, grep { /^[1-9]\d{0,8}$/ && $_ > 1 } @ARGV);
    while (getppid == $runner) {
      my @left = grep { kill 0, $_ } @jobs;
      last if (@left < @jobs || ++$looks % 10 == 0) && !syswrite(STDOUT, "\n");
      last if @left < 2;
      @jobs = @left;
      select(undef, undef, undef, 0.1);
    }' "${rk_sbs_pids[@]}" </dev/null 2>/dev/null
}

# Closes the watcher's pipe. Never from a trap, which may run during its read.
rk_sbs_unwatch() {
  case "$rk_sbs_watch" in '' | none) ;; *) eval "exec $rk_sbs_watch<&-" ;; esac
  rk_sbs_watch=""
}

# Usage: rk_sbs_await INDEX: waits for the job at INDEX, the last one
# running, to end, and sets rk_sbs_reaped to the status its wait reaped, or
# leaves it empty when none did (the job ended before the wait), for
# rk_sbs_end to reap it then. A trapped signal ends a wait at once with a
# status above 128, then runs its trap: an interrupt's sets
# rk_sbs_interrupted; any other is the caller's own trap (INT, TERM and HUP
# are this run's), so a status above 128 for a signal it traps is taken for
# that signal's, not the job's, and the wait goes on.
rk_sbs_await() {
  local rk_sbs_pid="${rk_sbs_pids[$1]}" rk_sbs_got rk_sbs_trapped
  while rk_sbs_there "$rk_sbs_pid"; do
    wait "$rk_sbs_pid" && rk_sbs_got=0 || rk_sbs_got=$?
    [ -z "$rk_sbs_interrupted" ] || return 0
    rk_sbs_trapped=""
    if [ "$rk_sbs_got" -gt 128 ]; then
      case $((rk_sbs_got - 128)) in
        1 | 2 | 15) ;;
        *) rk_sbs_trapped="$(trap -p "$((rk_sbs_got - 128))" 2>/dev/null)" || rk_sbs_trapped="" ;;
      esac
    fi
    if [ -z "$rk_sbs_trapped" ]; then
      rk_sbs_reaped=$rk_sbs_got
      return 0
    fi
  done
}

# Usage: rk_sbs_end INDEX STOPPING [STATUS]. Reaps the job at INDEX, or takes
# STATUS for it when rk_sbs_await's wait reaped it already, so no job is
# waited for twice; prints how it ended, and sets rk_sbs_how to passed, failed,
# stopped or left running. With STOPPING true, rk_sbs_stopped says whether its
# status is the stop's doing, and rk_sbs_on whether the stop left it running.
rk_sbs_end() {
  local rk_sbs_status=0 rk_sbs_seconds="" rk_sbs_said="" rk_sbs_job="${rk_sbs_names[$1]}"
  if [ -n "${3:-}" ]; then
    rk_sbs_status=$3
  else
    wait "${rk_sbs_pids[$1]}" || rk_sbs_status=$?
  fi
  [ -z "$rk_sbs_interrupted" ] || return 0
  rk_sbs_note - "${rk_sbs_pids[$1]}"
  rk_sbs_pids[$1]=""
  if $2 && rk_sbs_stopped "$1"; then
    rk_sbs_how=stopped
    [ -z "${rk_sbs_on[$1]-}" ] || rk_sbs_how="left running"
    echo "    $rk_sbs_job $rk_sbs_how after $((SECONDS - rk_sbs_started)) s"
    return 0
  fi
  [ ! -s "$rk_sbs_logdir/$rk_sbs_job.status" ] \
    || read -r rk_sbs_said rk_sbs_seconds <"$rk_sbs_logdir/$rk_sbs_job.status" || true
  # What the job wrote, not what ended its shell once it had.
  rk_sbs_status="${rk_sbs_said:-$rk_sbs_status}"
  [ -n "$rk_sbs_seconds" ] || rk_sbs_seconds=$((SECONDS - rk_sbs_started))
  if [ "$rk_sbs_status" = 0 ]; then
    rk_sbs_how=passed
    echo "    $rk_sbs_job passed in $rk_sbs_seconds s"
  else
    rk_sbs_how=failed
    echo "    $rk_sbs_job FAILED in $rk_sbs_seconds s (exit $rk_sbs_status)"
  fi
}

# Whether the stop ended the job at INDEX: its own status counts only if it was
# written before the stop began. A later 0 doesn't either, as a program may
# answer TERM by ending well with its work unfinished. Usage: rk_sbs_stopped INDEX
rk_sbs_stopped() { [ -z "${rk_sbs_ran[$1]-}" ]; }

# Usage: rk_sbs_note +|- GROUP: tells each run this one is nested in, by the
# file that run keeps for its job (RK_SIDE_BY_SIDE_GROUPS, one a line), that
# GROUP, a job's here, has started, and by what second, or ended: no one else can
# tell it from a process that left its job's group on purpose.
rk_sbs_note() {
  local rk_sbs_file rk_sbs_line="$1$2"
  [ -n "${RK_SIDE_BY_SIDE_GROUPS-}" ] || return 0
  if [ "$1" = + ] && [ -n "$rk_sbs_epoch" ]; then
    rk_sbs_line+=" $((rk_sbs_epoch + SECONDS - rk_sbs_since))"
  fi
  # A file's folder may be gone, with the run that made it.
  while IFS= read -r rk_sbs_file; do
    echo "$rk_sbs_line" 2>/dev/null >>"$rk_sbs_file" || true
  done <<<"$RK_SIDE_BY_SIDE_GROUPS"
}

# Whether NUMBER can be a process or a group of one's own: a plain whole number above 1
# of nine digits at most, as kill takes 0 for this very group and 1 for every process
# there is, and a number too large for 32 bits can be cut down to either. So nothing, 0,
# 1, 01, a sign, a space and 4294967297 are refused, wherever it came from.
# Usage: rk_sbs_number NUMBER
rk_sbs_number() { case "$1" in '' | *[!0-9]* | 0* | 1 | ??????????*) return 1 ;; esac; }
# Whether a process has the number PID. Usage: rk_sbs_there PID
rk_sbs_there() { rk_sbs_number "$1" && kill -0 "$1" 2>/dev/null; }

# How a stop signals a group, for perl: SIGNAL to GROUP, a number as above, unless
# the process with that number started after the second AT, or AT isn't known. It asks the
# system when (336 is proc_info) in the same breath, as a number is free once its process
# has ended, and another program's soon after. A group whose own first process has gone is
# a job's leftovers, and is signalled.
# shellcheck disable=SC2016 # perl's own
rk_sbs_perl='# A Ctrl-C meanwhile is for the runner, which has a trap for it.
$SIG{$_} = "IGNORE" for qw(INT TERM HUP);
sub signal_group {
  my ($signal, $group, $at) = map { $_ // "" } @_[0 .. 2];
  return if $group !~ /^[1-9]\d{0,8}$/ || $group < 2 || $at !~ /^\d+$/;
  my $told = "\0" x 136;
  $! = 0;
  # Gone only by ESRCH (3): a process that runs as root, there still, is refused with EPERM.
  return if syscall(336, 2, $group + 0, 3, 0, $told, 136) == 136 ? unpack("Q", substr $told, 120, 8) > $at : $! != 3;
  # Not told apart: a number taken again by a group whose own first process has ended too.
  kill "-$signal", $group;
}
'

# KILL to each group noted as started, and not as ended, by the runs nested in the
# jobs still running; a run that was killed never notes an end. So its number may be
# another program's: one that started after the note is left.
rk_sbs_kill_nested() {
  local rk_sbs_at rk_sbs_files=() rk_sbs_holding=()
  for rk_sbs_at in ${rk_sbs_pids[@]+"${!rk_sbs_pids[@]}"}; do
    if [ -n "${rk_sbs_pids[$rk_sbs_at]}" ] && [ -s "$rk_sbs_logdir/${rk_sbs_names[$rk_sbs_at]}.groups" ]; then
      rk_sbs_files+=("$rk_sbs_logdir/${rk_sbs_names[$rk_sbs_at]}.groups")
      rk_sbs_holding+=("${rk_sbs_names[$rk_sbs_at]}")
    fi
  done
  [ "${#rk_sbs_files[@]}" -gt 0 ] || return 0
  # shellcheck disable=SC2016 # perl's own
  /usr/bin/perl -e "$rk_sbs_perl"'
    for my $file (@ARGV) {
      open my $in, "<", $file or next;
      my (@groups, %noted);
      while (<$in>) {
        my ($what, $group, $at) = /^([+-])([1-9]\d{0,8})(?: (\d+))?$/ or next;
        if ($what eq "-") { delete $noted{$group}; next }
        push @groups, $group if !exists $noted{$group};
        $noted{$group} = $at;
      }
      for my $group (@groups) { signal_group("KILL", $group, delete $noted{$group}) }
    }' "${rk_sbs_files[@]}" \
    || echo "side-by-side: couldn't ask the system about the jobs of runs nested in $(rk_sbs_join "${rk_sbs_holding[@]}"), so KILL was sent to none of them" >&2
}

# Stops every job still running: TERM to its process group, then KILL to any
# group still there once the grace is up, and to those of a run nested in it,
# which has no time left to stop its own. By the clock: a poll on a busy
# machine takes far longer than its 0.2 s sleep, and fifty of them once
# stretched a 10 s grace past 20. The count of polls stays a bound too, so a
# stand-in sleep that returns at once still ends the wait. A job that ended has
# no pid left here. A group a poll finds gone is never signalled again, by a
# second stop either: bash frees a job's number as it ends, waited for or not.
rk_sbs_stop() {
  local rk_sbs_alive rk_sbs_polls=0 rk_sbs_until rk_sbs_i IFS=$' \t\n'
  # The jobs this stop sent TERM (rk_sbs_signal_listed): each stop's afresh.
  local rk_sbs_termed=()
  # Which jobs had written their status before any was told to stop: noted by
  # the first stop alone, should an interrupt begin another.
  if ! $rk_sbs_told; then
    rk_sbs_told=true
    for rk_sbs_i in ${rk_sbs_pids[@]+"${!rk_sbs_pids[@]}"}; do
      [ ! -s "$rk_sbs_logdir/${rk_sbs_names[$rk_sbs_i]}.status" ] || rk_sbs_ran[rk_sbs_i]=1
    done
  fi
  rk_sbs_until=$((SECONDS + rk_sbs_grace))
  rk_sbs_signal TERM
  # SECONDS counts whole seconds, so past rk_sbs_until is at least the grace.
  while [ "$rk_sbs_polls" -lt $((rk_sbs_grace * 5)) ] && [ "$SECONDS" -le "$rk_sbs_until" ]; do
    rk_sbs_alive=false
    for rk_sbs_i in ${rk_sbs_pids[@]+"${!rk_sbs_pids[@]}"}; do
      [ -n "${rk_sbs_pids[$rk_sbs_i]}" ] && [ -z "${rk_sbs_gone[$rk_sbs_i]-}" ] || continue
      if rk_sbs_number "${rk_sbs_pids[$rk_sbs_i]}" && kill -0 -- "-${rk_sbs_pids[$rk_sbs_i]}" 2>/dev/null; then
        rk_sbs_alive=true
      else
        rk_sbs_gone[rk_sbs_i]=1
      fi
    done
    $rk_sbs_alive || break
    rk_sbs_polls=$((rk_sbs_polls + 1))
    sleep 0.2
  done
  # The jobs first: one that ignores TERM could start another, in a group of its
  # own, once the notes were read.
  rk_sbs_signal KILL
  rk_sbs_kill_nested
}

# Usage: rk_sbs_signal SIGNAL: SIGNAL to the group of each job still running, but
# one already found gone. One program for them all, and none while no job is stopped:
# the second each was forked in is this shell's own SECONDS, told as how long ago.
# Should it fail, the shell's own kill does what it safely can.
rk_sbs_signal() {
  local rk_sbs_at rk_sbs_to=() rk_sbs_of=()
  for rk_sbs_at in ${rk_sbs_pids[@]+"${!rk_sbs_pids[@]}"}; do
    if [ -z "${rk_sbs_gone[$rk_sbs_at]-}" ] && [ -n "${rk_sbs_forked[$rk_sbs_at]-}" ] \
      && rk_sbs_number "${rk_sbs_pids[$rk_sbs_at]}"; then
      rk_sbs_to+=("${rk_sbs_pids[$rk_sbs_at]}" "$((SECONDS - ${rk_sbs_forked[$rk_sbs_at]}))")
      rk_sbs_of+=("$rk_sbs_at")
    fi
  done
  [ "${#rk_sbs_to[@]}" -gt 0 ] || return 0
  # shellcheck disable=SC2016 # perl's own
  if /usr/bin/perl -e "$rk_sbs_perl"'
    my ($signal, $now) = (shift, time);
    while (my ($group, $ago) = splice @ARGV, 0, 2) { signal_group($signal, $group, $now - $ago) }' \
    "$1" "${rk_sbs_to[@]}"; then
    for rk_sbs_at in "${rk_sbs_of[@]}"; do
      rk_sbs_sent[rk_sbs_at]=1
      [ "$1" != TERM ] || rk_sbs_termed[rk_sbs_at]=1
    done
  else
    rk_sbs_signal_listed "$1" "${rk_sbs_of[@]}"
  fi
}

# Usage: rk_sbs_signal_listed SIGNAL INDEX...: for when the perl fails: the
# shell's own kill, to the group of each job at INDEX that jobs -rp still lists,
# as bash hasn't reaped those, so their numbers are no one else's. KILL goes to
# one no longer listed too, where this stop sent it TERM, no look since found it
# gone (rk_sbs_signal leaves those out), no process has its number and it answers
# still. A number is given out again only once no process and no group has it, so
# a process with it means the group is a stranger's; and XNU (forkproc) hands
# them out in turn, so all of them would have to go by between two looks, 0.2 s
# apart. Nor to a job that holds a nested run, by its notes: the KILL can end that
# run before it has sent its own jobs theirs. Any other group still there at the
# KILL is left running (rk_sbs_on) and said to be. A job never sent a signal had
# ended by itself: its own status counts, and it isn't said to be stopped.
rk_sbs_signal_listed() {
  local rk_sbs_signal="$1" rk_sbs_at rk_sbs_pid rk_sbs_listed rk_sbs_ours rk_sbs_to=() rk_sbs_kept=()
  shift
  # A bash script that an agent runs may end only 20 groups with its own kill unless
  # it says more, on a line of its own. Once a run, add the jobs this runner started
  # and recorded (rk_sbs_pids): never a number looked up at the stop, as a wrong
  # lookup would then raise the guard to fit itself.
  if [ -z "${rk_sbs_raised-}" ]; then
    rk_sbs_raised=1
    # The caller's only when it is a plain whole number of nine digits at most: any
    # other could end the stop partway, in the sum, under set -u or set -e.
    local rk_sbs_limit=${kill_limit-}
    case "$rk_sbs_limit" in '' | *[!0-9]* | 0* | ??????????*) rk_sbs_limit=20 ;; esac
    kill_limit=$((rk_sbs_limit + ${#rk_sbs_pids[@]}))
  fi
  rk_sbs_listed=$'\n'"$(jobs -rp)"$'\n'
  for rk_sbs_at; do
    rk_sbs_pid=${rk_sbs_pids[$rk_sbs_at]} rk_sbs_ours=false
    if [[ "$rk_sbs_listed" == *$'\n'"$rk_sbs_pid"$'\n'* ]]; then
      rk_sbs_ours=true
    elif [ "$rk_sbs_signal" = KILL ] && [ -n "${rk_sbs_termed[$rk_sbs_at]-}" ] \
      && [ ! -s "$rk_sbs_logdir/${rk_sbs_names[$rk_sbs_at]}.groups" ] && ! rk_sbs_there "$rk_sbs_pid"; then
      ! kill -0 -- "-$rk_sbs_pid" 2>/dev/null || rk_sbs_ours=true
    fi
    if $rk_sbs_ours && kill -"$rk_sbs_signal" -- "-$rk_sbs_pid" 2>/dev/null; then
      rk_sbs_sent[rk_sbs_at]=1
      [ "$rk_sbs_signal" != TERM ] || rk_sbs_termed[rk_sbs_at]=1
      rk_sbs_to+=("${rk_sbs_names[$rk_sbs_at]}")
    else
      [ -n "${rk_sbs_sent[$rk_sbs_at]-}" ] || rk_sbs_ran[rk_sbs_at]=1
      if [ "$rk_sbs_signal" = KILL ] && kill -0 -- "-$rk_sbs_pid" 2>/dev/null; then
        rk_sbs_on[rk_sbs_at]=1
        rk_sbs_kept+=("${rk_sbs_names[$rk_sbs_at]}")
      fi
    fi
  done
  if [ "${#rk_sbs_to[@]}" -gt 0 ]; then
    echo "side-by-side: couldn't ask the system about the jobs, so the shell sent $rk_sbs_signal to those still running: $(rk_sbs_join "${rk_sbs_to[@]}")" >&2
  else
    echo "side-by-side: couldn't ask the system about the jobs, so $rk_sbs_signal was sent to none of them" >&2
  fi
  [ "${#rk_sbs_kept[@]}" = 0 ] \
    || echo "side-by-side: left running, as it couldn't safely send them KILL: $(rk_sbs_join "${rk_sbs_kept[@]}")" >&2
}

# Usage: rk_sbs_interrupt SIGNAL. Stops every job, no second signal cutting
# the stop short, then puts the caller's traps back. With no trap of the
# caller's for SIGNAL, it sends SIGNAL to this shell, so the caller ends by it
# and whoever ran the caller sees that. Otherwise it runs that trap itself:
# MEASURED (bash 3.2), SIGNAL sent from here with the caller's trap back never
# ran that trap. Should the caller go on, rk_side_by_side returns 130.
rk_sbs_interrupt() {
  local rk_sbs_i rk_sbs_self rk_sbs_line rk_sbs_command="" rk_sbs_still=()
  trap '' INT TERM HUP
  # A job forked a moment ago, before its pid was kept.
  if $rk_sbs_forking && [ "$!" != "$rk_sbs_before" ]; then
    case " ${rk_sbs_pids[*]-} " in
      *" $! "*) ;;
      *)
        rk_sbs_forked[${#rk_sbs_pids[@]}]=$SECONDS
        rk_sbs_pids+=("$!") ;;
    esac
    rk_sbs_note + "$!"
  fi
  $rk_sbs_monitor || set +m
  rk_sbs_stop
  RK_STOPPED=()
  for rk_sbs_i in ${rk_sbs_pids[@]+"${!rk_sbs_pids[@]}"}; do
    [ -n "${rk_sbs_pids[$rk_sbs_i]}" ] || continue
    wait "${rk_sbs_pids[$rk_sbs_i]}" || true
    rk_sbs_note - "${rk_sbs_pids[$rk_sbs_i]}"
    rk_sbs_pids[rk_sbs_i]=""
    if [ -n "${rk_sbs_on[$rk_sbs_i]-}" ]; then
      rk_sbs_still+=("${rk_sbs_names[$rk_sbs_i]}")
    elif rk_sbs_stopped "$rk_sbs_i"; then
      RK_STOPPED+=("${rk_sbs_names[$rk_sbs_i]}")
    fi
  done
  rk_sbs_line="Interrupted"
  [ "${#RK_STOPPED[@]}" = 0 ] || rk_sbs_line+=": stopped $(rk_sbs_join "${RK_STOPPED[@]}")"
  [ "${#rk_sbs_still[@]}" = 0 ] || rk_sbs_line+="; left running: $(rk_sbs_join "${rk_sbs_still[@]}")"
  echo ""
  echo "$rk_sbs_line. Logs: $rk_sbs_logdir"
  rk_sbs_interrupted="$1"
  trap - INT TERM HUP
  eval "$rk_sbs_traps"
  rk_sbs_line="$(trap -p "$1")"
  if [ -z "$rk_sbs_line" ]; then
    # This shell's own pid, in a subshell too: exec makes dash this shell's child.
    # shellcheck disable=SC2016 # dash expands its own
    rk_sbs_self="$(exec /bin/dash -c 'echo "$PPID"')"
    ! rk_sbs_number "$rk_sbs_self" || kill -s "$1" "$rk_sbs_self"
    return 0
  fi
  # trap -p prints `trap -- 'COMMAND' SIGNAL`, quoted to be read back.
  eval "rk_sbs_take${rk_sbs_line#trap}"
  eval "$rk_sbs_command"
}

# Usage: rk_sbs_take -- COMMAND SIGNAL, as trap -p words a trap.
rk_sbs_take() { rk_sbs_command="$2"; }

# Usage: rk_sbs_show NAME LOG. A failed job's log: all of it when it is 200
# lines or fewer; otherwise its FAIL and error: lines (up to 60), its last 60
# lines and where the rest is, since a plain tail can hide an early failure.
rk_sbs_show() {
  local rk_sbs_lines rk_sbs_found
  rk_sbs_lines="$(awk 'END { print NR }' "$2" 2>/dev/null)" || rk_sbs_lines=0
  echo ""
  if [ "${rk_sbs_lines:-0}" -le 200 ]; then
    echo "--- $1 failed; its log, $(rk_sbs_lines "$rk_sbs_lines"), $2:"
    cat "$2" 2>/dev/null || true
    return 0
  fi
  echo "--- $1 failed; its log has $(rk_sbs_lines "$rk_sbs_lines"), $2. Its FAIL and error: lines:"
  rk_sbs_found="$(grep -c -E 'FAIL|error:' "$2" 2>/dev/null)" || rk_sbs_found=0
  if [ "$rk_sbs_found" = 0 ]; then
    echo "    (none)"
  else
    # Capped by grep itself: piped to head, grep dies of SIGPIPE once head
    # exits, which a caller's pipefail and set -e turn into its own end.
    grep -n -m 60 -E 'FAIL|error:' "$2"
    [ "$rk_sbs_found" -le 60 ] || echo "    ... and $((rk_sbs_found - 60)) more"
  fi
  echo "--- the last 60 lines of $1's log:"
  tail -n 60 "$2"
}

# Usage: rk_sbs_metal_moved LOG. When a build in LOG couldn't start one of
# Xcode's Metal tools, names each saved build plan of this checkout's to
# delete, unless the end of LOG, shown already, says it (a run nested in a job).
rk_sbs_metal_moved() {
  local rk_sbs_says="Xcode's Metal tools have moved since the last build."
  local rk_sbs_root rk_sbs_plan rk_sbs_up rk_sbs_plans=() rk_sbs_these="this folder"
  grep -q 'unable to spawn process.*MetalToolchain' "$1" 2>/dev/null || return 0
  if tail -n 40 "$1" | grep -F -- "$rk_sbs_says" >/dev/null; then return 0; fi
  if rk_sbs_root="$(git rev-parse --show-toplevel 2>/dev/null)"; then
    while IFS= read -r -d '' rk_sbs_plan; do
      # A checkout inside this one (a worktree, a package's clone) has a .git of its own.
      rk_sbs_up="${rk_sbs_plan%/*}"
      while [ "$rk_sbs_up" != "$rk_sbs_root" ] && [ ! -e "$rk_sbs_up/.git" ]; do rk_sbs_up="${rk_sbs_up%/*}"; done
      [ "$rk_sbs_up" != "$rk_sbs_root" ] || rk_sbs_plans+=("$rk_sbs_plan")
    done < <(find "$rk_sbs_root" -name .git -prune -o \
      -type d -path '*/Build/Intermediates.noindex/XCBuildData' -prune -print0 2>/dev/null)
  fi
  [ "${#rk_sbs_plans[@]}" -le 1 ] || rk_sbs_these="these folders"
  [ "${#rk_sbs_plans[@]}" -gt 0 ] \
    || rk_sbs_plans=("Build/Intermediates.noindex/XCBuildData in the app's build folder")
  printf '\n--- %s Delete %s, and nothing else, then run it again:\n' "$rk_sbs_says" "$rk_sbs_these"
  printf '    %s\n' "${rk_sbs_plans[@]}"
}

rk_sbs_count() { if [ "$1" = 1 ]; then echo "1 job"; else echo "$1 jobs"; fi; }
rk_sbs_lines() { if [ "$1" = 1 ]; then echo "1 line"; else echo "$1 lines"; fi; }

# Usage: rk_sbs_join WORD...: the words, comma-separated.
rk_sbs_join() {
  local rk_sbs_joined="$1"
  shift
  while [ $# -gt 0 ]; do
    rk_sbs_joined+=", $1"
    shift
  done
  echo "$rk_sbs_joined"
}
