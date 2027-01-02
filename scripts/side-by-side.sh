# shellcheck shell=bash
# Runs an app's jobs at once, for a hook whose jobs are this shell's own
# functions (README.md, "Running checks side by side"). The shell forks the
# jobs, which see its variables and functions; ReleaseKit's program
# (Sources/ReleaseTools/Runner) watches them, stops them and says how they went.
# bin/side-by-side runs make targets through the program alone.
#
# rk_side_by_side [--stop-on-failure] LOGDIR NAME...
#
# Runs the app's `rk_job NAME` for every NAME at once, in a subshell under
# set -e, with no input and its output in LOGDIR/NAME.log. Returns 0 when every
# job passed, 1 when any failed (RK_FAILED names them, RK_STOPPED those the
# first failure stopped), 2 when it can't run them. An interrupt (INT, TERM or
# HUP) stops every job, then ends the caller by that same signal, or runs the
# caller's own trap for it, returning 130 should the caller go on. Everything
# but a refusal goes to stdout. RK_SIDE_BY_SIDE_GRACE: seconds a stopped job
# has before it is killed (2). Every local is rk_sbs_, so rk_job sees the
# caller's variables. A run leaves $! changed.

rk_sbs_kit="${BASH_SOURCE[0]%/*}"
[[ "${BASH_SOURCE[0]}" == */* ]] || rk_sbs_kit=.
rk_sbs_kit="$(CDPATH='' cd -- "$rk_sbs_kit/.." && pwd)"
# Sourced once: again would drop what a caller has said for the program.
# shellcheck source=SCRIPTDIR/program.sh
declare -F rk_program >/dev/null || . "$rk_sbs_kit/scripts/program.sh"

rk_side_by_side() {
  local rk_sbs_options=() rk_sbs_logdir rk_sbs_name rk_sbs_traps rk_sbs_dir rk_sbs_runner
  local rk_sbs_pids=() rk_sbs_interrupted="" rk_sbs_monitor=false rk_sbs_ignored=false rk_sbs_quiet=false
  local rk_sbs_status=2 rk_sbs_left=" " rk_sbs_word rk_sbs_done=false rk_sbs_i rk_sbs_unwatched=false
  if [ "${1:-}" = --stop-on-failure ]; then
    rk_sbs_options=(--stop-on-failure)
    shift
  fi
  if [ $# -lt 2 ]; then
    echo "side-by-side: nothing to run: give a folder for the logs, then each job's name" >&2
    return 2
  fi
  rk_sbs_logdir="$1"
  shift
  local rk_sbs_names=("$@")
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
  # Before any job: one that couldn't be watched would have no one to stop it.
  rk_program "" "$rk_sbs_kit" || return 2
  "$rk_program_at" side-by-side-check ${rk_sbs_options[@]+"${rk_sbs_options[@]}"} "$rk_sbs_logdir" "$@" || return 2
  rk_sbs_dir="$(mktemp -d "${TMPDIR:-/tmp}/releasekit-jobs.XXXXXX")" || return 2
  : >"$rk_sbs_dir/jobs"
  mkfifo "$rk_sbs_dir/go" || return 2

  RK_FAILED=()
  RK_STOPPED=()
  # The caller's traps, to put back, never a runner's own: bash 5.3's trap -p in
  # a subshell shows its parent's traps, and bash 3.2 none in a pipeline.
  rk_sbs_traps="$(trap -p INT TERM HUP)"
  if [ -n "$rk_sbs_traps" ]; then
    local rk_sbs_kept="" rk_sbs_line rk_sbs_own="'rk_sbs_asked [A-Z]*'"
    while IFS= read -r rk_sbs_line; do
      [[ "$rk_sbs_line" =~ $rk_sbs_own ]] || rk_sbs_kept+="$rk_sbs_line"$'\n'
    done <<<"$rk_sbs_traps"
    rk_sbs_traps=${rk_sbs_kept%$'\n'}
  fi
  trap 'rk_sbs_asked INT' INT
  trap 'rk_sbs_asked TERM' TERM
  trap 'rk_sbs_asked HUP' HUP
  "$rk_program_at" side-by-side-watch "$rk_sbs_dir" ${rk_sbs_options[@]+"${rk_sbs_options[@]}"} \
    --grace "${RK_SIDE_BY_SIDE_GRACE-2}" "$rk_sbs_logdir" &
  rk_sbs_runner=$!

  case "$-" in *m*) rk_sbs_monitor=true ;; esac
  # Job control for each job's fork alone puts it, and all it starts, in a group
  # of its own. Bash can then say it couldn't, though it did: that line goes
  # nowhere, the job's own stderr handed back through fd 9 where that is free.
  { true >&9; } 2>/dev/null || rk_sbs_quiet=true
  for rk_sbs_name in "${rk_sbs_names[@]}"; do
    [ -z "$rk_sbs_interrupted" ] || break
    set -m
    if $rk_sbs_quiet; then
      { rk_sbs_run "$rk_sbs_name" "$rk_sbs_logdir" 2>&9 9>&- & } 9>&2 2>/dev/null
    else
      rk_sbs_run "$rk_sbs_name" "$rk_sbs_logdir" &
    fi
    rk_sbs_pids+=("$!")
    $rk_sbs_monitor || set +m
    echo "job ${rk_sbs_pids[${#rk_sbs_pids[@]} - 1]} $rk_sbs_name" >>"$rk_sbs_dir/jobs"
  done
  echo end >>"$rk_sbs_dir/jobs"

  # A trapped signal ends a wait early, so it waits while the runner is listed.
  while [[ $'\n'"$(jobs -rp)"$'\n' == *$'\n'"$rk_sbs_runner"$'\n'* ]]; do
    wait "$rk_sbs_runner" 2>/dev/null || true
  done
  if [ -f "$rk_sbs_dir/result" ]; then
    while read -r rk_sbs_word rk_sbs_name; do
      case "$rk_sbs_word" in
        status) rk_sbs_status="$rk_sbs_name" ;;
        failed) RK_FAILED+=("$rk_sbs_name") ;;
        stopped) RK_STOPPED+=("$rk_sbs_name") ;;
        left) rk_sbs_left+="$rk_sbs_name " ;;
        end) rk_sbs_done=true ;;
      esac
    done <"$rk_sbs_dir/result"
  fi
  if ! $rk_sbs_done; then
    rk_sbs_unwatched=true
    rk_sbs_status=2
    # By another watcher first. A job can hold a run of its own, whose jobs are in groups
    # that only its notes tell of, and a KILL here would end what watches those.
    rk_sbs_cut
    rm -f "${rk_sbs_dir:?}/result"
    echo TERM >"$rk_sbs_dir/stop"
    "$rk_program_at" side-by-side-watch "$rk_sbs_dir" --grace "${RK_SIDE_BY_SIDE_GRACE-2}" "$rk_sbs_logdir" >/dev/null 2>&1 || true
    if [ -f "$rk_sbs_dir/result" ]; then
      while read -r rk_sbs_word rk_sbs_name; do
        case "$rk_sbs_word" in
          left) rk_sbs_left+="$rk_sbs_name " ;;
          end) rk_sbs_done=true ;;
        esac
      done <"$rk_sbs_dir/result"
    fi
  fi
  if ! $rk_sbs_done; then
    rk_sbs_cut
    rk_sbs_raise_kill_limit "${#rk_sbs_pids[@]}"
    while read -r rk_sbs_word rk_sbs_i rk_sbs_name; do
      [ "$rk_sbs_word" != job ] || kill -KILL -- "-$rk_sbs_i" 2>/dev/null || true
    done <"$rk_sbs_dir/jobs"
  fi
  if [ "$rk_sbs_unwatched" = true ]; then
    echo "side-by-side: what watched the jobs ended before the run did, so every job was stopped" >&2
  fi
  for rk_sbs_i in ${rk_sbs_pids[@]+"${!rk_sbs_pids[@]}"}; do
    [[ "$rk_sbs_left" == *" ${rk_sbs_names[$rk_sbs_i]} "* ]] || wait "${rk_sbs_pids[$rk_sbs_i]}" 2>/dev/null || true
  done
  wait "$rk_sbs_runner" 2>/dev/null || true
  rm -rf "${rk_sbs_dir:?}"
  trap - INT TERM HUP
  eval "$rk_sbs_traps"
  [ -n "$rk_sbs_interrupted" ] || return "$rk_sbs_status"
  rk_sbs_end_by "$rk_sbs_interrupted"
  return 130
}

# Writes in the run's jobs file those of its jobs that are still to be stopped, and
# no other: one listed by bash isn't reaped, so its number is its own. So is its group
# where its shell was ended before it could write how it went: what outlived that
# shell holds the number, and no process has it.
rk_sbs_cut() {
  local rk_sbs_i rk_sbs_word rk_sbs_running
  rk_sbs_running=$'\n'"$(jobs -rp)"$'\n'
  {
    for rk_sbs_i in ${rk_sbs_pids[@]+"${!rk_sbs_pids[@]}"}; do
      rk_sbs_word="${rk_sbs_pids[$rk_sbs_i]}"
      rk_sbs_number "$rk_sbs_word" || continue
      if [[ "$rk_sbs_running" != *$'\n'"$rk_sbs_word"$'\n'* ]]; then
        if [ -e "$rk_sbs_logdir/${rk_sbs_names[$rk_sbs_i]}.status" ] || /bin/ps -p "$rk_sbs_word" >/dev/null 2>&1; then continue; fi
      fi
      echo "job $rk_sbs_word ${rk_sbs_names[$rk_sbs_i]}"
    done
    echo end
  } >"$rk_sbs_dir/jobs"
}

# A bash script that an agent runs may end only 20 groups with its own kill
# unless it says more, so COUNT, the jobs started here, is added: never a number
# looked up at the stop. The caller's limit is taken only when it is a plain
# whole number of nine digits at most. Usage: rk_sbs_raise_kill_limit COUNT
rk_sbs_raise_kill_limit() {
  local rk_sbs_limit=${kill_limit-}
  case "$rk_sbs_limit" in '' | *[!0-9]* | 0* | ??????????*) rk_sbs_limit=20 ;; esac
  kill_limit=$((rk_sbs_limit + $1))
}

# Usage: rk_sbs_asked SIGNAL: asks the runner to stop every job, once.
rk_sbs_asked() {
  [ -z "$rk_sbs_interrupted" ] || return 0
  rk_sbs_interrupted="$1"
  echo "$1" >"$rk_sbs_dir/stop"
}

# Usage: rk_sbs_end_by SIGNAL, once the caller's traps are back. With no trap of
# the caller's, SIGNAL goes to this shell, so the caller ends by it. Otherwise
# that trap is run: bash 3.2, sent the signal from here, never ran it.
rk_sbs_end_by() {
  local rk_sbs_line rk_sbs_command="" rk_sbs_self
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
rk_sbs_take() { rk_sbs_command="$2"; }

# A plain whole number above 1 of nine digits at most: kill takes 0 for this very
# group and 1 for every process there is.
rk_sbs_number() { case "$1" in '' | *[!0-9]* | 0* | 1 | ??????????*) return 1 ;; esac; }

# Sets rk_sbs_ignored to true when bash would let a job's failing command pass:
# called in an if, || or &&, bash ignores set -e in all the call runs. Probed as
# a job runs, in a background subshell: bash 3.2 keeps ignoring it there, though
# not in a $(…).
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

# One job, its status and seconds written beside its log once it ends.
rk_sbs_run() {
  [ -z "$rk_sbs_interrupted" ] || exit 130
  local rk_sbs_status rk_sbs_began=$SECONDS rk_sbs_groups="$2/$1.groups"
  # The fork keeps job control on, and a run nested in the job would take that
  # for the caller's own and put what the job runs next in groups of their own.
  set +m
  set +e
  # In full, since the job may change folder before it starts a run of its own.
  case "$rk_sbs_groups" in /*) ;; *) rk_sbs_groups="$PWD/$rk_sbs_groups" ;; esac
  [ -z "${RK_SIDE_BY_SIDE_GROUPS-}" ] || rk_sbs_groups="$RK_SIDE_BY_SIDE_GROUPS"$'\n'"$rk_sbs_groups"
  export RK_SIDE_BY_SIDE_GROUPS="$rk_sbs_groups"
  # Not begun until it is watched: how one ends is lost on whoever looks later. Nor left
  # to wait for ever, should the caller be killed before it has said there is this job.
  until read -r -t 1 -n 1 _ <>"$rk_sbs_dir/go"; do [ -p "$rk_sbs_dir/go" ] || exit 130; done 2>/dev/null
  (
    set -e
    rk_job "$1"
  ) </dev/null >"$2/$1.log" 2>&1
  rk_sbs_status=$?
  echo "$rk_sbs_status $((SECONDS - rk_sbs_began))" >"$2/$1.status"
  exit "$rk_sbs_status"
}

# Usage: rk_sbs_metal_moved LOG: when a build in LOG couldn't start one of
# Xcode's Metal tools, names the saved build plans to delete.
rk_sbs_metal_moved() {
  rk_program "" "$rk_sbs_kit" && "$rk_program_at" metal-moved "$1" || true
}
