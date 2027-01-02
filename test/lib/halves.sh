# shellcheck shell=bash
# shellcheck disable=SC2154 # rkt_root is helpers.sh's
# Running a spec's jobs side by side: each its own job with its own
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
# Usage: rkt_halves SPEC-NAME [SLOW-JOB-NAME]
rkt_halves() {
  [ -z "${RKT_HALF:-}" ] || return 0
  [ -n "${2:-}" ] || return 0
  local status=0 spec="$rkt_root/test/$1"
  rkt_jobs "$1" "$2|RKT_HALF=$2|$spec" "own|RKT_HALF=own|$spec" || status=$?
  exit "$status"
}
