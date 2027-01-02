# shellcheck shell=bash
# shellcheck disable=SC2154 # rkt_root is helpers.sh's
# Running a spec's bash halves side by side: each its own job with its own
# log, started by xargs -P (a bare & in a non-interactive shell makes the job
# ignore SIGINT, which fails every signal case). A job that fails has its whole
# log shown, once every job has ended.

# Runs each JOB as a job of its own, up to rkt_part_jobs at once, started in
# the order given. A JOB is LABEL|NAME=VALUE|SCRIPT, the NAME=VALUE (or
# nothing) set for SCRIPT alone. A
# script's last line is "NAME: N passed, M failed" (rkt_done's), and what is
# printed is each job's log in order, then one line adding them up. Returns 1
# when any job failed. Usage: rkt_jobs NAME JOB...
rkt_jobs() {
  local name="$1" logs cores jobs job label status log passed=0 failed=0 broken=0 line n m start="$SECONDS"
  shift
  logs="$(mktemp -d "${TMPDIR:-/tmp}/releasekit-jobs.XXXXXX")"
  cores="$(rkt_part_jobs)"
  jobs=$#
  [ "$jobs" -le "$cores" ] || jobs="$cores"
  # shellcheck disable=SC2016 # expanded by the job's own bash
  printf '%s\0' "$@" | xargs -0 -n 1 -P "$jobs" bash -c '
    IFS="|" read -r label assign script <<<"$2"
    status=0
    if [ -n "$assign" ]; then
      env "$assign" "$script" >"$1/$label.log" 2>&1 || status=$?
    else
      "$script" >"$1/$label.log" 2>&1 || status=$?
    fi
    echo "$status" >"$1/$label.status"' _ "$logs"
  for job in "$@"; do
    label="${job%%|*}"
    log="$logs/$label.log"
    status="$(cat "$logs/$label.status" 2>/dev/null || echo 1)"
    line="$(tail -n 1 "$log" 2>/dev/null || true)"
    if [ "$status" != 0 ]; then
      broken=$((broken + 1))
      echo "FAIL  $label (exit $status), its log:" >&2
      sed 's/^/        /' "$log" >&2
    else
      echo "$label"
      cat "$log"
    fi
    if [[ $line =~ ^[^:]+:\ ([0-9]+)\ passed,\ ([0-9]+)\ failed$ ]]; then
      n="${BASH_REMATCH[1]}" m="${BASH_REMATCH[2]}"
      passed=$((passed + n))
      failed=$((failed + m))
    elif [ "$status" = 0 ]; then
      broken=$((broken + 1))
      echo "FAIL  $label ended without its count of passed and failed" >&2
    fi
  done
  rm -rf "${logs:?}"
  echo "$name: $passed passed, $failed failed ($# jobs side by side, $((SECONDS - start)) s)"
  [ "$failed" = 0 ] && [ "$broken" = 0 ]
}

# A spec's cases run once, under the bash that runs it. Called first. A spec
# with a slow case of its own runs it as a job of its own, started first,
# RKT_HALF set to the name given after the spec's, beside the rest (RKT_HALF
# own), and ends with the two's result. Any other spec runs on, as does a job.
#
# But for the specs named here, which still run under /bin/bash too: twice side
# by side, RKT_HALF set to system (/bin/bash alone) and to own. disclosure's two
# hold most of their checks to /bin/bash, and the text update-forward tests is
# run by it.
# Usage: rkt_halves SPEC-NAME [SLOW-JOB-NAME]
rkt_both=""
rkt_halves() {
  case "$1" in disclosure-spec | disclosure-kinds-spec | update-forward-spec) rkt_both=1 ;; esac
  [ -z "${RKT_HALF:-}" ] || return 0
  [ -n "$rkt_both${2:-}" ] || return 0
  [ -z "$rkt_both" ] || [ ! "$BASH" -ef /bin/bash ] || return 0
  local status=0 spec="$rkt_root/test/$1" jobs=()
  [ -z "${2:-}" ] || jobs=("$2|RKT_HALF=$2|$spec")
  [ -z "$rkt_both" ] || jobs+=("system|RKT_HALF=system|$spec")
  rkt_jobs "$1" "${jobs[@]}" "own|RKT_HALF=own|$spec" || status=$?
  exit "$status"
}

# The bash the cases run under, in rkt_shells: this one. For a spec rkt_halves
# still runs twice, both, one after the other, unless RKT_HALF names one. With
# "loops", the system half also skips every case not run between rkt_in_shells=1
# and rkt_in_shells= (a loop over rkt_shells): the other half runs those once.
# Usage: rkt_half_setup [loops]
rkt_half_setup() {
  case "${RKT_HALF:-}" in
    system) rkt_shells=(/bin/bash) ;;
    own) rkt_shells=("$BASH") ;;
    *)
      rkt_shells=("$BASH")
      [ -z "$rkt_both" ] || [ "$BASH" -ef /bin/bash ] || rkt_shells=(/bin/bash "$BASH")
      ;;
  esac
  rkt_in_shells=
  if [ "${1:-}" = loops ] && [ "${RKT_HALF:-}" = system ]; then
    eval "$(declare -f rkt_check | sed '1s/^rkt_check/rkt_check_run/')"
    # shellcheck disable=SC2329 # the specs call it
    rkt_check() { [ -z "$rkt_in_shells" ] || rkt_check_run "$@"; }
  fi
}

# Whether the commands outside every loop over rkt_shells are to run: not in
# the system half of a "loops" spec, where rkt_check skips their cases and
# their commands would only be thrown away. Guard such a block with it:
# if rkt_runs_unlooped; then ...; fi. Usage: rkt_runs_unlooped
rkt_runs_unlooped() {
  [ "${RKT_HALF:-}" != system ]
}

# The label "bash MAJOR.MINOR" of each bash in rkt_shells, asked of each once,
# for rkt_bash_of: call it after rkt_half_setup. A case's label is read in a
# command substitution, where nothing it found could be kept.
rkt_bash_of_init() {
  local i
  rkt_bash_labels=()
  for i in "${!rkt_shells[@]}"; do
    # shellcheck disable=SC2016 # expanded by the bash asked
    rkt_bash_labels[i]="$("${rkt_shells[i]}" -c 'echo "bash ${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}"')"
  done
}

# Usage: rkt_bash_of BASH: its label, BASH one of rkt_shells.
rkt_bash_of() {
  local i
  for i in "${!rkt_shells[@]}"; do
    if [ "${rkt_shells[i]}" = "$1" ]; then
      echo "${rkt_bash_labels[i]}"
      return 0
    fi
  done
  return 1
}

# Ends the system half where the cases that run under no shell of their own
# begin: the other half runs them. Usage: rkt_system_half_ends SPEC-NAME
rkt_system_half_ends() {
  [ "${RKT_HALF:-}" != system ] || { rkt_done "$1"; exit; }
}
