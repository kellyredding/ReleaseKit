# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034 # rkt_tmp is the caller's, rkt_status its to read
# What the script specs share: a tagged snapshot of this working tree to vendor
# from, the sample app vendored from it, fakes for gh, op, security and
# codesign, and the ok/FAIL lines. The fakes log every call and reach neither
# GitHub, 1Password nor this machine's keychains; codesign signs ad hoc.
#
# The caller sets rkt_tmp (a scratch folder it removes) before using any.

# Every bash script a spec starts loads the file BASH_ENV names, which an
# agent's shell sets and which can put real programs ahead of the stand-ins.
unset BASH_ENV
# No spec's git reads a system config: Xcode's names the keychain's helper, in one that
# no GIT_CONFIG_SYSTEM replaces (MEASURED, Apple Git-157). env -i and clean-env drop it.
export GIT_CONFIG_NOSYSTEM=1
# Nor the account's own, which may name it too, until HOME is the spec's (rkt_sandbox_home).
export GIT_CONFIG_GLOBAL=/dev/null

rkt_root="$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)"
# In the tests' sandbox from here on: a spec run by hand starts again in it.
# shellcheck source=SCRIPTDIR/guard.sh
. "$rkt_root/test/lib/guard.sh"
rkt_guard_enter "$@"
# shellcheck source=SCRIPTDIR/../../scripts/sandbox-home.sh
. "$rkt_root/scripts/sandbox-home.sh"
# No test reads this machine's keychain search list, and none can change it (guard.sh).
rk_sandbox_real_list() { printf '    "%s/Library/Keychains/login.keychain-db"\n' "$RK_SANDBOX_REAL_HOME"; }

# Every RK_ variable the spec was started with, unset, so no case sees a
# setting it didn't make: the cores read each one as an app's, and a shell
# profile or an app's gate may export them (RK_KEY_SOURCE_PATH loading an
# installed key source into a signing, RK_SIGNING_WAIT, RK_GATE_*). Kept: the
# harness's own markers, which a spec hands the parts and halves it starts,
# RK_SANDBOX (and RK_SANDBOX_*) and RK_REAL_HOME. RKT_ names are the
# harness's alone and stay. This machine's installed sources go first, as
# the sandbox an app's own tests take clears them (rk_sandbox_clear_machine),
# so the two lists can't part. What a check of the search list asks in security's
# place (RK_GUARD_SECURITY) is the sandbox's own again. Usage: rkt_clear_settings
rkt_clear_settings() {
  local rkt_name
  rk_sandbox_clear_machine
  for rkt_name in $(compgen -e); do
    case "$rkt_name" in
      RK_SANDBOX | RK_SANDBOX_* | RK_REAL_HOME) ;;
      RK_*) unset "$rkt_name" ;;
    esac
  done
  export RK_GUARD_SECURITY="$RKT_GUARD/keychain-list"
}
rkt_clear_settings
# Where every script a spec starts finds ReleaseKit's program, and builds one: the
# run's own store, which holds the build's (ScriptsTests), or, for a spec run by
# itself, one in .build. Never the account's, which is its own work's.
export RK_SANDBOX=1 RK_PROGRAM_STORE="${RKT_PROGRAM_STORE:-$rkt_root/.build/programs}"

rkt_passed=0
rkt_failed=0

# git with no hooks, signing or identity from the user's own configuration, and
# no automatic maintenance or gc: a detached one, started by a commit, repacks
# the objects while rkt_cache_keep tars the repository, which then fails.
rkt_git() {
  git -c core.hooksPath=/dev/null -c commit.gpgsign=false -c tag.gpgsign=false \
    -c user.name=Example -c user.email=example@example.com -c init.defaultBranch=main \
    -c maintenance.auto=false -c gc.auto=0 "$@"
}

# Usage: rkt_check NAME COMMAND...
rkt_check() {
  local name="$1"
  shift
  if "$@"; then
    rkt_passed=$((rkt_passed + 1))
    echo "  ok    $name"
  else
    rkt_failed=$((rkt_failed + 1))
    echo "  FAIL  $name" >&2
  fi
}

# Runs COMMAND... in DIR, its output in $rkt_tmp/out; sets rkt_status.
# Usage: rkt_run DIR COMMAND...
rkt_run() {
  local dir="$1"
  shift
  rkt_status=0
  (cd "$dir" && "$@") >"$rkt_tmp/out" 2>&1 || rkt_status=$?
}

# rkt_run for a program, its input empty, that a spec stopped meanwhile ends too:
# it runs in a process group of its own, which rkt_stop_held, first in the spec's
# EXIT trap, ends. Usage: rkt_run_held DIR COMMAND...
rkt_held_run=""
rkt_run_held() {
  local rkt_dir="$1" rkt_was_m=""
  shift
  case "$-" in *m*) rkt_was_m=1 ;; esac
  rkt_status=0
  set -m
  (cd "$rkt_dir" && exec "$@") </dev/null >"$rkt_tmp/out" 2>&1 &
  rkt_held_run=$!
  [ -n "$rkt_was_m" ] || set +m
  wait "$rkt_held_run" || rkt_status=$?
  rkt_held_run=""
}
# TERM to what rkt_run_held still runs, or to the one process rkt_held_run names,
# ten seconds for it to stop what it started in groups of their own, then KILL.
# Usage: trap 'rkt_stop_held; command rm -rf "${rkt_tmp:?}"; rkt_exit_guard' EXIT
rkt_stop_held() {
  local rkt_pid="$rkt_held_run" rkt_n=0
  rkt_held_run=""
  rkt_running "$rkt_pid" || return 0
  # A spec's own fork has no group of its own.
  kill -0 -- "-$rkt_pid" 2>/dev/null && rkt_pid="-$rkt_pid"
  kill -TERM -- "$rkt_pid" 2>/dev/null || true
  while rkt_still "$rkt_pid"; do
    if [ "$rkt_n" -ge 100 ]; then
      kill -KILL -- "$rkt_pid" 2>/dev/null || true
      break
    fi
    rkt_n=$((rkt_n + 1))
    sleep 0.1
  done
  # Its end reported nowhere, and no process of the spec's left unreaped.
  wait "${rkt_pid#-}" 2>/dev/null || true
}

# A spec signals only what is still the process it started or noted: a finished
# one's number is soon another's. MEASURED (bash 3.2 and 5.3): bash frees a
# child's as soon as it ends, long before the script waits for it.

# Whether PID is a job of this shell still running. It can end between this look
# and a signal that follows, a gap too short for its number to come round.
# Usage: rkt_running PID
rkt_running() {
  local rkt_pids
  rkt_pids=$'\n'"$(jobs -rp)"$'\n'
  [ -n "$1" ] && [[ "$rkt_pids" == *$'\n'"$1"$'\n'* ]]
}
# Whether TARGET, a job of this shell or -PID its group, is there still. kill -0
# serves for a group, whose number is held while any member lives; a lone number
# is free as its job ends, and would answer for whoever has it next.
rkt_still() {
  case "$1" in
    -*) kill -0 -- "$1" 2>/dev/null ;;
    *) rkt_running "$1" ;;
  esac
}
# kill's SIGNAL to TARGET, a job of this shell or, as -PID, its group, while that
# job still runs; 1, saying so, once it doesn't. Usage: rkt_signal SIGNAL TARGET
rkt_signal() {
  rkt_running "${2#-}" || { echo "        $1 not sent to $2: no job still running" >&2; return 1; }
  kill -s "$1" -- "$2"
}
# kill's SIGNAL to PID, one process's number read back from a file, a pipe or a
# variable: 1, saying so, and to none, unless it is a plain one above 1. 0 is this
# shell's whole group, and -1 every process there is, which a number past nine digits
# can come round to. Declared to a stand-in that ends what it read.
# Usage: rkt_kill SIGNAL PID
rkt_kill() {
  case "$2" in
    '' | 0* | 1 | *[!0-9]* | ??????????*) echo "        $1 not sent to \"$2\": not one process's number" >&2; return 1 ;;
  esac
  kill "-$1" "$2"
}
# Notes in FILE.noted each PID's group and start, by which rkt_end_noted knows it
# again, for a process this shell didn't start. Usage: rkt_note FILE PID...
rkt_note() {
  local rkt_file="$1" IFS=,
  shift
  LC_ALL=C /bin/ps -o pid=,pgid=,lstart= -p "$*" >>"$rkt_file.noted" || true
}
# rkt_note, then each PID on a line of FILE. Usage: rkt_record FILE PID...
rkt_record() {
  rkt_note "$@"
  local rkt_file="$1"
  shift
  printf '%s\n' "$@" >>"$rkt_file"
}
# rkt_note and rkt_record in FILE, which RKT_RECORD names, exported: what a
# stand-in or a recipe loads. Usage: rkt_record_file FILE
rkt_record_file() {
  declare -f rkt_note rkt_record >"$1"
  export RKT_RECORD="$1"
}
# KILL to each process noted for the FILEs that ps, asked once, still shows as
# noted (the gap from its answer to the KILL is all that is left), then forgets
# them all. Usage: rkt_end_noted FILE...
rkt_end_noted() {
  local rkt_file rkt_pid rkt_group rkt_start rkt_line rkt_pids="" rkt_now=$'\n' rkt_noted=()
  for rkt_file in "$@"; do
    [ -s "$rkt_file.noted" ] || continue
    while read -r rkt_pid rkt_group rkt_start; do
      rkt_noted+=("$rkt_pid $rkt_group $rkt_start")
      rkt_pids="$rkt_pids,$rkt_pid"
    done <"$rkt_file.noted"
    : >"$rkt_file.noted"
  done
  [ -n "$rkt_pids" ] || return 0
  while read -r rkt_pid rkt_group rkt_start; do
    rkt_now="$rkt_now$rkt_pid $rkt_group $rkt_start"$'\n'
  done < <(LC_ALL=C /bin/ps -o pid=,pgid=,lstart= -p "${rkt_pids#,}")
  for rkt_line in "${rkt_noted[@]}"; do
    [[ "$rkt_now" != *$'\n'"$rkt_line"$'\n'* ]] || rkt_kill KILL "${rkt_line%% *}" 2>/dev/null || true
  done
}
# For a spec's EXIT trap: KILL to each job of this shell still running, with its
# group, then rkt_end_noted. Usage: rkt_end_left FILE...
rkt_end_left() {
  local rkt_pid
  for rkt_pid in $(jobs -rp); do
    kill -KILL -- "-$rkt_pid" 2>/dev/null || kill -KILL "$rkt_pid" 2>/dev/null || true
  done
  rkt_end_noted "$@"
}

# Waits for COMMAND to succeed, asking it again every 0.1 s, ten minutes at least
# by the clock: a guard against a hang alone, since how long another process takes
# to get there is the machine's load's to say. Run out, it says so and returns 1.
# Usage: rkt_await COMMAND...
rkt_await() {
  local rkt_began=$SECONDS
  until "$@"; do
    # SECONDS counts whole seconds, so past 600 is at least ten minutes.
    if [ $((SECONDS - rkt_began)) -gt 600 ]; then
      echo "        timed out after $((SECONDS - rkt_began)) s waiting for: $*" >&2
      return 1
    fi
    rkt_pause
  done
}
# 0.1 s with no program started: a read that times out, of a fifo in rkt_tmp that
# no one writes, made at the first pause. In a subshell, which has none of the
# caller's traps: bash 5.3.9 may spin for good where a trap starts during a
# read -t, runs past the read's time and then meets a $( ). By sleep where there
# is no rkt_tmp to make the fifo in, or the bash's read takes whole seconds alone
# (3.2). Usage: rkt_pause
rkt_pause() {
  local rkt_nap="${rkt_tmp:-}/rkt-nap"
  if [ "${BASH_VERSINFO[0]}" -ge 4 ] && [ -n "${rkt_tmp:-}" ] \
    && { [ -p "$rkt_nap" ] || mkfifo "$rkt_nap" 2>/dev/null || [ -p "$rkt_nap" ]; }; then
    (read -r -t 0.1 _ <>"$rkt_nap" || :)
  else
    sleep 0.1
  fi
}

# COMMAND..., a program and its words, which is killed with everything it started,
# whatever groups they are in, the moment FILE, its output say, holds TEXT, the
# line of a fault; the status is then 124. So a case about what waits for ever
# turns on what is said, never on how long it took. Otherwise the status is
# COMMAND's own, 128 and the signal's number for one that ended it. After an hour
# it is killed all the same, so none outlives a spec for good, one killed outright
# included. It takes no INT, TERM or HUP itself, which a terminal sends to COMMAND
# too. With RKT_EXEC set it takes its shell's place, for one a spec signals by pid.
# Usage: rkt_unless FILE TEXT COMMAND...
rkt_unless() {
  # shellcheck disable=SC2016 # perl's own
  ${RKT_EXEC:+exec} /usr/bin/perl -e '
    my ($file, $text) = splice @ARGV, 0, 2;
    my $says = sub { open(my $in, "<", $file) or return 0; my @all = <$in>; return index(join("", @all), $text) >= 0 };
    defined(my $pid = fork) or exit 125;
    if (!$pid) { exec { $ARGV[0] } @ARGV; exit 127 }
    $SIG{$_} = "IGNORE" for qw(INT TERM HUP);
    my $late;
    # Each stopped first, so none starts another while the rest are found.
    my $end = sub {
      my %all;
      for (1 .. 5) {
        my (%under, @new);
        # Plain numbers above 1 alone: 0 is the whole group this is in.
        for (`/bin/ps -axo pid=,ppid=`) { my ($p, $up) = split; next if ($p // "") !~ /^(?!1\z)[1-9][0-9]{0,8}\z/; push @{$under{$up}}, $p }
        my @look = ($pid);
        while (defined(my $p = shift @look)) { push @new, $p if !$all{$p}++; push @look, @{$under{$p} || []} }
        last if !@new;
        kill STOP => @new;
      }
      kill KILL => keys %all;
    };
    my $last = time + 3600;
    until (waitpid($pid, $late ? 0 : 1) == $pid) {
      if (!$late && (time > $last || $says->())) { $late = 1; $end->(); next }
      select(undef, undef, undef, 0.1);
    }
    my $status = $?;
    exit($late ? 124 : $status & 127 ? 128 + ($status & 127) : $status >> 8);' "$@"
}
# COMMAND... with that hour alone. Usage: rkt_limit COMMAND...
rkt_limit() { rkt_unless /dev/null "never said" "$@"; }

# Runs COMMAND... in DIR at a terminal of its own, script(1)'s, typing ANSWER
# and a return once it asks ("Type yes") or refuses ("bin/release: "): typed
# sooner, the terminal's setup could drop it, and how long it takes to ask is
# the machine's load's to say. One that ends without either has nothing typed.
# The typing then keeps the terminal's input open until the command has ended,
# as a person's terminal is: script(1) turns the end of its input into an EOF
# typed at the terminal, and can type that ahead of an answer it has read but
# not yet passed on (OBSERVED, macOS 26.6), so the command would read an EOF
# for the answer. Only a hang ends the wait otherwise: after ten minutes the
# command is stopped, and "timed out" is said and left in $rkt_tmp/out,
# status 124. What the terminal showed is in $rkt_tmp/out; sets rkt_status.
# Usage: rkt_at_terminal DIR ANSWER COMMAND...
rkt_at_terminal() {
  local dir="$1" answer="$2" pidfile="$rkt_tmp/at-terminal.pid" pid typed="" deadline=$((SECONDS + 600))
  shift 2
  : >"$rkt_tmp/out"
  rm -f "${pidfile:?}" "${pidfile:?}.timed-out"
  rkt_status=0
  # The command's pid, left by the shell that becomes script(1), is how the
  # typing sees it end; no pid yet is not started yet.
  # shellcheck disable=SC2016,SC2094 # dash expands its own; the typing waits on the terminal
  { {
    while :; do
      pid=""
      [ ! -f "$pidfile" ] || pid="$(<"$pidfile")"
      if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then break; fi
      if [ -z "$typed" ]; then
        case "$(<"$rkt_tmp/out")" in
          *"Type yes"* | *"bin/release: "*)
            printf '%s\n' "$answer"
            typed=1
            continue ;;
        esac
      fi
      if [ "$SECONDS" -ge "$deadline" ]; then
        : >"$pidfile.timed-out"
        [ -z "$pid" ] || rkt_kill TERM "$pid" 2>/dev/null || true
        exit 0
      fi
      sleep 0.1
    done
  } |(cd "$dir" && exec /bin/dash -c 'echo "$$" >"$0" && exec /usr/bin/script -q /dev/null "$@"' "$pidfile" "$@") >"$rkt_tmp/out" 2>&1 || rkt_status=$?; } 2>/dev/null
  if [ -f "$pidfile.timed-out" ]; then
    rkt_status=124
    echo "rkt_at_terminal: timed out after 10 minutes waiting for the prompt or the end of: $*" | tee -a "$rkt_tmp/out" >&2
  fi
}

# Whether the last output holds $1, as grep -qF would say, without starting
# grep: returns 0 (holds it), 1 (does not) or 2 (not sure: ask grep).
# Only plain cases are answered here: a readable file, a non-empty pattern
# and a non-empty output, none with a NUL, a newline in the pattern or a
# byte outside tab through ~. Everything else is grep's to decide, in the
# caller's own locale (the LC_ALL here ends with this function).
rkt_out_has() {
  local LC_ALL=C text rc=0
  [ -f "$rkt_tmp/out" ] && [ -r "$rkt_tmp/out" ] || return 2
  case $1 in '' | *$'\n'*) return 2 ;; esac
  IFS= read -r -d '' text <"$rkt_tmp/out" || rc=$?
  [ "$rc" = 1 ] && [ -n "$text" ] || return 2
  case $text$1 in *[!$'\t'-~]*) return 2 ;; esac
  [[ $text == *"$1"* ]]
}

# The last output holds TEXT, or is shown.
rkt_says() {
  local rkt_rc=0
  rkt_out_has "$1" || rkt_rc=$?
  [ "$rkt_rc" = 0 ] && return 0
  if [ "$rkt_rc" = 2 ]; then
    ! grep -qF -- "$1" "$rkt_tmp/out" || return 0
  fi
  sed 's/^/        /' "$rkt_tmp/out" >&2
  return 1
}
rkt_not_says() {
  local rkt_rc=0
  rkt_out_has "$1" || rkt_rc=$?
  [ "$rkt_rc" = 1 ] && return 0
  if [ "$rkt_rc" = 2 ]; then
    ! grep -qF -- "$1" "$rkt_tmp/out" && return 0
  fi
  sed 's/^/        /' "$rkt_tmp/out" >&2
  return 1
}

# Usage: rkt_done SPEC-NAME; 1 when a check failed.
# In a part rkt_parts runs, the counts are left for it to add up as well.
rkt_done() {
  if [ -n "${RKT_PART:-}" ] && [ -n "${RKT_PARTS_DIR:-}" ]; then
    echo "$rkt_passed $rkt_failed" >"$RKT_PARTS_DIR/$RKT_PART.counts"
    echo "$1 ($RKT_PART): $rkt_passed passed, $rkt_failed failed"
  else
    echo "$1: $rkt_passed passed, $rkt_failed failed"
  fi
  [ "$rkt_failed" = 0 ]
}

# How many parts, halves or cases a spec runs at once: the cores of this
# machine, run alone; RKT_PART_JOBS where set, as `swift test` sets it so the
# specs it runs side by side don't each start a core's worth.
rkt_part_jobs() { echo "${RKT_PART_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"; }

# Runs SPEC once for each PART, side by side through xargs -P, never a bare &
# (under which a spec ignores SIGINT, and its signal cases fail), as many at
# once as rkt_part_jobs says, each with RKT_PART naming the part and its
# output in a log of its own. Once every part has ended, shows each one's log
# in the order given and adds its counts to this spec's; a part that ended
# otherwise than its rkt_done says, or without one, counts as a failure too:
# MEASURED, a script with an EXIT trap that dies on an unset variable or a
# syntax error ends 0 under bash 3.2. Usage: rkt_parts SPEC PART...
rkt_parts() {
  local rkt_spec="$1" rkt_part rkt_status rkt_p rkt_f
  shift
  mkdir -p "$rkt_tmp/parts"
  rkt_snapshot_key
  # shellcheck disable=SC2016 # expanded by the shell each part starts in
  printf '%s\n' "$@" | RKT_PARTS_DIR="$rkt_tmp/parts" xargs -P "$(rkt_part_jobs)" -I @ /bin/bash -c \
    'RKT_PART="$1" "$2" </dev/null >"$RKT_PARTS_DIR/$1.log" 2>&1; echo "$?" >"$RKT_PARTS_DIR/$1.status"' _ @ "$rkt_spec"
  for rkt_part in "$@"; do
    cat "$rkt_tmp/parts/$rkt_part.log" 2>/dev/null || true
    rkt_status="$(cat "$rkt_tmp/parts/$rkt_part.status" 2>/dev/null || echo none)"
    rkt_p=0 rkt_f=0
    if [ -f "$rkt_tmp/parts/$rkt_part.counts" ]; then
      read -r rkt_p rkt_f <"$rkt_tmp/parts/$rkt_part.counts"
    else
      rkt_status="$rkt_status, without its counts"
    fi
    rkt_passed=$((rkt_passed + rkt_p))
    rkt_failed=$((rkt_failed + rkt_f))
    if [ "$rkt_status" != 0 ] && [ "$rkt_f" = 0 ]; then
      rkt_failed=$((rkt_failed + 1))
      echo "  FAIL  the part $rkt_part ended with $rkt_status, its log above" >&2
    fi
  done
}

# Last in each spec's EXIT trap: what the spec left running is ended, and its
# sandbox's folder goes (guard.sh). Usage: trap 'rm -rf "${rkt_tmp:?}"; rkt_exit_guard' EXIT
rkt_exit_guard() { rkt_guard_leave; }

# What rkt_snapshot and rkt_sample_app make, kept under TMPDIR between specs
# and runs: each entry one tar file named for all it is made from, written by
# rename, so specs side by side never read half of one, and removed once a
# day passes unread. Used only while the folder is this user's alone.
rkt_cache="${TMPDIR:-/tmp}/releasekit-spec-cache.$UID"
rkt_cache_ready() {
  mkdir -m 700 "$rkt_cache" 2>/dev/null || true
  [ -d "$rkt_cache" ] && [ ! -L "$rkt_cache" ] && [ -O "$rkt_cache" ] && [ "$(stat -f %Lp "$rkt_cache")" = 700 ]
}
# DEST, a new folder, made from the entry NAME; 1, leaving no DEST, without
# one. One that won't unpack goes, or nothing would make it again.
# Usage: rkt_cache_take NAME DEST
rkt_cache_take() {
  rkt_cache_ready && [ -f "$rkt_cache/$1.tar" ] || return 1
  mkdir -p "$2"
  if tar -xf "$rkt_cache/$1.tar" -C "$2" 2>/dev/null; then
    touch "$rkt_cache/$1.tar"
    return 0
  fi
  rm -rf "${2:?}"
  rm -f "${rkt_cache:?}/${1:?}.tar"
  return 1
}
# Keeps DIR as the entry NAME. Usage: rkt_cache_keep NAME DIR
rkt_cache_keep() {
  local rkt_entry
  rkt_cache_ready || return 0
  rkt_entry="$(mktemp "$rkt_cache/.$1.XXXXXX")" || return 0
  if tar -cf "$rkt_entry" -C "$2" . 2>/dev/null; then mv -f "$rkt_entry" "$rkt_cache/$1.tar"; else rm -f "${rkt_entry:?}"; fi
  find "$rkt_cache" -maxdepth 1 -type f -mtime +0 -exec rm -f {} + 2>/dev/null || true
}

# RKT_SNAPSHOT_KEY, exported, names this working tree by every file's bytes and
# mode: worked out once, here, by the first spec to need it; the parts it runs
# (rkt_parts) read it from their environment instead of reading every file
# again, and so would a runner that sets it before it starts the specs.
rkt_snapshot_key() {
  [ -z "${RKT_SNAPSHOT_KEY:-}" ] || return 0
  RKT_SNAPSHOT_KEY="$(cd "$rkt_root" && {
    git ls-files -co --exclude-standard -z | xargs -0 shasum -a 256
    git ls-files -co --exclude-standard -z | xargs -0 stat -f '%Lp %N'
  } | shasum -a 256 | cut -c 1-24)"
  export RKT_SNAPSHOT_KEY
}

# Keeps the two commits of the snapshot DEST (v0.0.0's and HEAD, a line each)
# as NAME.commits beside the entry NAME, by rename, when the cache holds that
# entry: what rkt_snapshot_for_app reads in place of the snapshot itself.
# Usage: rkt_cache_keep_commits NAME DEST
rkt_cache_keep_commits() {
  local rkt_entry
  rkt_cache_ready && [ -f "$rkt_cache/$1.tar" ] || return 0
  rkt_entry="$(mktemp "$rkt_cache/.$1.commits.XXXXXX")" || return 0
  if git -C "$2" rev-parse 'v0.0.0^{commit}' HEAD >"$rkt_entry" 2>/dev/null; then
    mv -f "$rkt_entry" "$rkt_cache/$1.commits"
  else
    rm -f "${rkt_entry:?}"
  fi
}

# This working tree, committed and tagged v0.0.0 in DEST, so bin/vendor can
# vendor what is here now: from the cache when the tree's files, each one's
# bytes and mode, are those of an entry. Usage: rkt_snapshot DEST
rkt_snapshot() {
  local dest="$1" key
  rkt_snapshot_key
  key="snapshot-$RKT_SNAPSHOT_KEY"
  if rkt_cache_take "$key" "$dest"; then
    # An entry kept before its commits were, or whose commits were dropped.
    [ -f "$rkt_cache/$key.commits" ] || rkt_cache_keep_commits "$key" "$dest"
    return 0
  fi
  mkdir -p "$dest"
  (cd "$rkt_root" && git ls-files -co --exclude-standard -z | xargs -0 tar -cf -) | tar -xf - -C "$dest"
  rkt_git -C "$dest" init -q
  rkt_git -C "$dest" add -A
  rkt_git -C "$dest" commit -qm "snapshot"
  rkt_git -C "$dest" tag v0.0.0
  rkt_cache_keep "$key" "$dest"
  rkt_cache_keep_commits "$key" "$dest"
}

# rkt_snapshot for a spec that only vendors a sample app from the snapshot
# (rkt_sample_app) and never reads it: when the cache holds the entry and its
# commits, DEST is not made, only noted with the two commit lines, and
# rkt_sample_app makes the snapshot there itself if the app is not cached
# either. Otherwise this is rkt_snapshot. A spec that reads DEST, commits into
# it or shares it (rkt_share_snapshot) keeps rkt_snapshot.
# Usage: rkt_snapshot_for_app DEST
rkt_snapshot_for_app() {
  local dest="$1" key first="" second=""
  rkt_snapshot_key
  key="snapshot-$RKT_SNAPSHOT_KEY"
  if rkt_cache_ready && [ -f "$rkt_cache/$key.tar" ] && [ -f "$rkt_cache/$key.commits" ]; then
    { IFS= read -r first && IFS= read -r second; } <"$rkt_cache/$key.commits" || true
    if [ -n "$first" ] && [ -n "$second" ]; then
      rkt_noted_snapshot="$dest"
      rkt_noted_commits="$first"$'\n'"$second"
      touch "$rkt_cache/$key.tar" "$rkt_cache/$key.commits" 2>/dev/null || true
      return 0
    fi
  fi
  rkt_snapshot "$dest"
}

# The snapshot, made once here in DEST for the parts rkt_parts runs next, which
# read it and never change it (RKT_SNAPSHOT_SHARED, exported). A part that
# commits into its snapshot keeps its own with rkt_snapshot.
# Usage: rkt_share_snapshot DEST
rkt_share_snapshot() {
  rkt_snapshot "$1"
  RKT_SNAPSHOT_SHARED="$1"
  export RKT_SNAPSHOT_SHARED
}
# In a part, rkt_snapshot_dir: the shared snapshot, read only; made in DEST when
# the part runs alone, with no parent to share one. Usage: rkt_part_snapshot DEST
rkt_part_snapshot() {
  if [ -n "${RKT_SNAPSHOT_SHARED:-}" ] && [ -d "$RKT_SNAPSHOT_SHARED/.git" ]; then
    rkt_snapshot_dir="$RKT_SNAPSHOT_SHARED"
  else
    rkt_snapshot "$1"
    rkt_snapshot_dir="$1"
  fi
}

# A copy of the folder SRC at DEST, a new one, cloned where the volume can
# (APFS shares the bytes until one changes), copied where not.
# Usage: rkt_clone SRC DEST
rkt_clone() {
  cp -cR "$1" "$2" 2>/dev/null || { rm -rf "${2:?}" && cp -R "$1" "$2"; }
}

# The sample app in DEST, with releasekit.conf holding CONF's lines when given,
# vendored from SNAPSHOT and committed on main: from the cache when SNAPSHOT's
# v0.0.0 and checkout, and CONF, are an entry's. A SNAPSHOT that
# rkt_snapshot_for_app noted and that is not made takes its two commits from
# the note, and is made here only if the app is not cached either.
# Usage: rkt_sample_app SNAPSHOT DEST [CONF]
rkt_sample_app() {
  local snapshot="$1" dest="$2" conf="${3:-}" key commits=""
  if [ ! -d "$snapshot" ] && [ "${rkt_noted_snapshot:-}" = "$snapshot" ]; then
    commits="$rkt_noted_commits"
  else
    commits="$(git -C "$snapshot" rev-parse 'v0.0.0^{commit}' HEAD)"
  fi
  key="app-$({ printf '%s\n' "$commits"; printf '%s' "$conf"; } | shasum -a 256 | cut -c 1-24)"
  rkt_cache_take "$key" "$dest" && return 0
  if [ ! -d "$snapshot" ]; then
    # The note's commits may not be the made snapshot's (an entry another run
    # replaced), so the app is keyed by the commits it is vendored from.
    rkt_snapshot "$snapshot"
    commits="$(git -C "$snapshot" rev-parse 'v0.0.0^{commit}' HEAD)"
    key="app-$({ printf '%s\n' "$commits"; printf '%s' "$conf"; } | shasum -a 256 | cut -c 1-24)"
  fi
  mkdir -p "$dest"
  (cd "$rkt_root/test/sample-app" && tar -cf - .) | tar -xf - -C "$dest"
  [ -z "$conf" ] || printf '%s\n' "$conf" >"$dest/releasekit.conf"
  "$snapshot/bin/vendor" "$dest" v0.0.0 >/dev/null
  rkt_git -C "$dest" init -q
  rkt_git -C "$dest" add -A
  rkt_git -C "$dest" commit -qm "sample-tool"
  rkt_cache_keep "$key" "$dest"
}

# HOME, exported, a folder of the spec's own (rk_sandbox_home), where security
# keeps the user keychain search list. rkt_real_home is HOME as it was, which
# stands for the account's in every test (guard.sh).
# Usage: rkt_sandbox_home, before any signing
rkt_sandbox_home() {
  rk_sandbox_home "$rkt_tmp/signing-home"
  rkt_real_home="$RK_SANDBOX_REAL_HOME"
  unset GIT_CONFIG_GLOBAL
}

# The fake security's search list (RKT_KEYCHAIN_LIST, one path a line) back to
# the one keychain it starts with, which exists. Usage: rkt_keychains_reset
rkt_keychains_reset() { printf '%s\n' "$rkt_tmp/keychains/login.keychain-db" >"$RKT_KEYCHAIN_LIST"; }

# Fakes in DIR for gh, op, security and codesign, logging to $rkt_tmp/logs, beside
# Xcode's git (rkt_git_link).
# Their answers follow RKT_* variables: RKT_IDENTITY and RKT_CERT (the
# signature codesign reports, and its certificate's bytes), RKT_FOUND_SHA1 (the
# identity security finds), RKT_IMPORT_FAILS (a password that doesn't open the
# key), RKT_SECURITY_FAILS ("COMMAND STATUS": the security command that fails,
# and its status), RKT_OP_FAILS (op's failures before it answers) and
# RKT_OP_ERROR (what it says), RKT_OP_SLEEP (seconds each op call takes, logged
# as op-ended when it has), RKT_GH_SIGNED_OUT and RKT_STATE (where gh keeps
# what it published). security keeps its search list in RKT_KEYCHAIN_LIST; its first
# RKT_EMPTY_READS reads of it answer nothing, as do its reads from the
# RKT_EMPTY_FROM'th on, and its RKT_SLOW_SET'th write
# leaves logs/set-begun, then waits for a line in the fifo logs/set-goes-on,
# which the case makes; after ten minutes without one, its spec gone, it fails,
# as codesign does below. It takes one command as its
# arguments or, given -i, one a line on its standard input, read as the real
# one reads them. It logs
# each command, however it came, in logs/security, and the arguments it was
# started with, all the process list shows of it, in logs/security-args.
# codesign, given RKT_CODESIGN_GATE, a fifo the case makes,
# leaves GATE.waiting and signs once a line is written there; given RKT_CODESIGN_REMOVES, it removes each file it names, one a line, as it signs, so they are gone
# before the signing's cleanup. It signs for --sign NAME alone: a name in any
# other form, which the real one would sign with, it refuses with 70, noted in
# logs/refused. Each is the same text in every spec, told what to
# do by the RKT_* variables alone, so a runner can write them once, in
# RKT_SHARED_FAKES (rkt_write_fakes), and each spec's DIR hard-links them: the
# same file, which macOS checks at its first start only. Nothing may write to
# or chmod one; a case that must changes a copy of its own. Without
# RKT_SHARED_FAKES, as when a spec runs alone, they are written into DIR.
# Usage: rkt_fakes DIR
rkt_fakes() {
  local dir="$1"
  mkdir -p "$dir" "$rkt_tmp/logs"
  export RKT_LOGS="$rkt_tmp/logs"
  rkt_link_fakes "$dir" || rkt_write_fakes "$dir"
  rkt_fake_shellcheck "$dir"
  rkt_git_link "$dir"
  export RKT_IDENTITY="Sample Tool Release Signing"
  export RKT_CERT="sample-tool's stand-in certificate"
  RKT_PIN="$(printf '%s' "$RKT_CERT" | shasum -a 1 | cut -d' ' -f1 | tr '[:lower:]' '[:upper:]')"
  export RKT_PIN
  export RKT_ASSET="sample-tool-darwin-arm64.tar.gz"
  export RKT_STATE="$rkt_tmp/state"
  mkdir -p "$RKT_STATE" "$rkt_tmp/keychains"
  : >"$rkt_tmp/keychains/login.keychain-db"
  export RKT_KEYCHAIN_LIST="$rkt_tmp/keychains/list"
  rkt_keychains_reset
}

# A shellcheck in DIR that passes anything: releasekit.mk stops an app's make
# check without one. Usage: rkt_fake_shellcheck DIR
rkt_fake_shellcheck() { mkdir -p "$1" && ln -sf /usr/bin/true "$1/shellcheck"; }

# Xcode's own git, linked in DIR for a PATH to find ahead of /usr/bin's, a shim that is
# one program file with make, otool and some seventy more names, and starts this git: a
# call there is two starts. RKT_XCODE_GIT is which, found once. Usage: rkt_git_link DIR
rkt_git_link() {
  [ -n "${RKT_XCODE_GIT:-}" ] || RKT_XCODE_GIT="$(xcrun --find git 2>/dev/null)" || RKT_XCODE_GIT=""
  export RKT_XCODE_GIT
  [ ! -x "$RKT_XCODE_GIT" ] || [ -e "$1/git" ] || ln -s "$RKT_XCODE_GIT" "$1/git"
}

# DIR's gh, op, security and codesign as hard links to RKT_SHARED_FAKES's; 1,
# leaving none in DIR, when there are none to link or the volume can't.
# Usage: rkt_link_fakes DIR
rkt_link_fakes() {
  local dir="$1" tool
  [ -d "${RKT_SHARED_FAKES:-}" ] || return 1
  for tool in gh op security codesign; do
    [ -x "$RKT_SHARED_FAKES/$tool" ] || return 1
  done
  rkt_unlink_fakes "$dir"
  for tool in gh op security codesign; do
    ln "$RKT_SHARED_FAKES/$tool" "$dir/$tool" 2>/dev/null || {
      rkt_unlink_fakes "$dir"
      return 1
    }
  done
}

# The stand-ins in DIR, a link to nothing among them, gone by one rm, and by none
# when there are none: in an agent's shell each rm starts four programs.
# Usage: rkt_unlink_fakes DIR
rkt_unlink_fakes() {
  local tool rkt_there=()
  for tool in gh op security codesign; do
    if [ -e "$1/$tool" ] || [ -L "$1/$tool" ]; then rkt_there+=("${1:?}/$tool"); fi
  done
  [ "${#rkt_there[@]}" = 0 ] || rm -f "${rkt_there[@]}"
}

# Whether ARGS, codesign's, name no identity but ad hoc's, -, however the option
# is written: --sign X, --sign=X, a shorter --sig, -s X, -sX, or after other
# letters, -fs X. A word that only might be the option counts as one.
# Usage: rkt_adhoc_only ARG...
rkt_adhoc_only() {
  local rkt_word rkt_named
  while [ $# -gt 0 ]; do
    rkt_word="$1"
    shift
    case "$rkt_word" in
      --s | --si | --sig | --sign) rkt_named="${1-}" ;;
      --s=* | --si=* | --sig=* | --sign=*) rkt_named="${rkt_word#*=}" ;;
      --si*) return 1 ;;
      --*) continue ;;
      -*s*)
        rkt_named="${rkt_word#*s}"
        [ -n "$rkt_named" ] || rkt_named="${1-}" ;;
      *) continue ;;
    esac
    [ "$rkt_named" = - ] || return 1
  done
}

# gh, op, security and codesign, written in DIR as files of their own, read
# only: each removed first, so one that is a link is never written through.
# Usage: rkt_write_fakes DIR
rkt_write_fakes() {
  local dir="$1"
  mkdir -p "$dir"
  rm -f "${dir:?}/gh" "${dir:?}/op" "${dir:?}/security" "${dir:?}/codesign"
  cat >"$dir/gh" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$RKT_LOGS/gh"
case "${1:-} ${2:-}" in
  "auth status")
    [ -z "${RKT_GH_SIGNED_OUT:-}" ] || { echo "You are not logged into any GitHub hosts. To log in, run: gh auth login" >&2; exit 1; } ;;
  "release view")
    if [ -e "$RKT_STATE/released" ]; then cat "$RKT_STATE/released"; exit 0; fi
    echo "release not found" >&2; exit 1 ;;
  "release create")
    printf 'false %s %s.sha256\n' "$RKT_ASSET" "$RKT_ASSET" >"$RKT_STATE/released" ;;
  *) echo "fake gh: no answer for: gh $*" >&2; exit 1 ;;
esac
EOF
  cat >"$dir/op" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$RKT_LOGS/op"
n="$(wc -l <"$RKT_LOGS/op" | tr -d ' ')"
if [ -n "${RKT_OP_SLEEP:-}" ]; then sleep "$RKT_OP_SLEEP"; echo "$n" >>"$RKT_LOGS/op-ended"; fi
[ "$n" -gt "${RKT_OP_FAILS:-0}" ] || { echo "${RKT_OP_ERROR:-[ERROR] not yet}" >&2; exit 1; }
case " $* " in
  *" --out-file "*)
    while [ $# -gt 0 ]; do [ "$1" = --out-file ] && { printf 'stand-in p12' >"$2"; exit 0; }; shift; done ;;
  *"/password "*) echo "stand-in-password"; exit 0 ;;
esac
exit 1
EOF
  cat >"$dir/security" <<'EOF'
#!/bin/bash
[ -n "${RKT_FROM_STDIN:-}" ] || printf '%s\n' "$*" >>"$RKT_LOGS/security-args"
if [ "$1" = -i ]; then
  # One line's words into words: a quote that starts a word ends it too, a
  # backslash takes the next byte as it is, and blanks part the rest.
  split() {
    local LC_ALL=C text="$1" byte quote="" word="" in="" i
    words=()
    for ((i = 0; i < ${#text}; i++)); do
      byte="${text:i:1}"
      if [ -z "$in" ]; then
        case "$byte" in
          [[:space:]]) continue ;;
          \" | \') quote="$byte" in=1; continue ;;
        esac
        in=1
      fi
      if [ "$byte" = \\ ]; then i=$((i + 1)); word="$word${text:i:1}"
      elif [ "$byte" = "$quote" ] || { [ -z "$quote" ] && [[ "$byte" == [[:space:]] ]]; }; then
        words+=("$word")
        word="" quote="" in=""
      else word="$word$byte"
      fi
    done
    [ -z "$in" ] || words+=("$word")
  }
  # The first 4095 bytes of LINE and its line break into part, the rest in line.
  cut_line() {
    local LC_ALL=C
    part="${line:0:4095}" line="${line:4095}"
  }
  # A longer line's rest is the next command, a last line with no line break is
  # never run, and the status is the last line's, 0 for an empty one.
  status=0
  while IFS= read -r line; do
    line="$line"$'\n'
    while [ -n "$line" ]; do
      cut_line
      split "${part%$'\n'}"
      status=0
      [ "${#words[@]}" -gt 0 ] || continue
      RKT_FROM_STDIN=1 "$0" "${words[@]}" || status=$?
      [ "$status" = 0 ] || printf '%s: returned %s\n' "${words[0]}" "$status" >&2
    done
  done
  exit "$status"
fi
printf '%s\n' "$*" >>"$RKT_LOGS/security"
# A command given no password fails: the real one would ask a person for it.
case "$1" in
  create-keychain | unlock-keychain) [ "$2" = -p ] && [ $# = 4 ] ;;
  import) [[ "$*" == *" -P "* ]] ;;
  set-key-partition-list) [[ "$*" == *" -k "* ]] ;;
esac || { echo "fake security: $1 was given no password" >&2; exit 1; }
if [ "$1" = "${RKT_SECURITY_FAILS% *}" ]; then
  echo "security: $1: a stand-in failure" >&2
  exit "${RKT_SECURITY_FAILS#* }"
fi
case "$1" in
  list-keychains)
    if [ $# -eq 3 ]; then
      reads="$(grep -cx 'list-keychains -d user' "$RKT_LOGS/security")"
      [ "$reads" -gt "${RKT_EMPTY_READS:-0}" ] || exit 0
      [ -z "${RKT_EMPTY_FROM:-}" ] || [ "$reads" -lt "$RKT_EMPTY_FROM" ] || exit 0
      while IFS= read -r kc; do printf '    "%s"\n' "$kc"; done <"$RKT_KEYCHAIN_LIST"
    else
      shift 4
      if [ "$(grep -c '^list-keychains -d user -s' "$RKT_LOGS/security")" = "${RKT_SLOW_SET:-}" ]; then
        : >"$RKT_LOGS/set-begun"
        read -r -t 600 _ <>"$RKT_LOGS/set-goes-on" || exit 1
      fi
      if [ $# -eq 0 ]; then : >"$RKT_KEYCHAIN_LIST"; else printf '%s\n' "$@" >"$RKT_KEYCHAIN_LIST"; fi
    fi
    exit 0 ;;
  create-keychain) : >"${!#}" ;;
  delete-keychain) rm -f "${2:?}" ;;
  import)
    [ -z "${RKT_IMPORT_FAILS:-}" ] || {
      echo "security: SecKeychainItemImport: MAC verification failed during PKCS12 import (wrong password?)" >&2
      exit 1
    } ;;
  find-identity) printf '  1) %s "%s"\n     1 identities found\n' "${RKT_FOUND_SHA1:-$RKT_PIN}" "$RKT_IDENTITY" ;;
  set-keychain-settings | unlock-keychain | set-key-partition-list) exit 0 ;;
  *) printf 'security: unknown command "%s"\n' "$1" >&2; exit 1 ;;
esac
EOF
  { echo '#!/bin/bash'; declare -f rkt_adhoc_only; cat <<'EOF'
printf '%s\n' "$*" >>"$RKT_LOGS/codesign"
only_adhoc() {
  rkt_adhoc_only "$@" && return
  echo codesign >>"$RKT_LOGS/refused"
  echo "fake codesign: the real one would have been given an identity: $*" >&2
  exit 70
}
case " $* " in
  *" --sign "*)
    if [ -n "${RKT_CODESIGN_GATE:-}" ]; then
      : >"$RKT_CODESIGN_GATE.waiting"
      read -r -t 600 _ <>"$RKT_CODESIGN_GATE" || exit 1
    fi
    if [ -n "${RKT_CODESIGN_REMOVES:-}" ]; then
      while IFS= read -r removed; do rm -f "${removed:?}"; done <<<"$RKT_CODESIGN_REMOVES"
    fi
    args=()
    while [ $# -gt 0 ]; do
      case "$1" in
        --sign) args+=(--sign -); shift ;;
        --keychain) shift ;;
        *) args+=("$1") ;;
      esac
      shift
    done
    only_adhoc "${args[@]}"
    exec /usr/bin/codesign "${args[@]}" ;;
  *" --extract-certificates"*) printf '%s' "$RKT_CERT" >cert0 ;;
  *" -dv "*)
    only_adhoc "$@"
    out="$(/usr/bin/codesign "$@" 2>&1)" || { printf '%s\n' "$out" >&2; exit 1; }
    printf '%s\nAuthority=%s\n' "${out%%$'\n'*}" "$RKT_IDENTITY" >&2
    case "$out" in *$'\n'*) printf '%s\n' "${out#*$'\n'}" >&2 ;; esac ;;
  *)
    only_adhoc "$@"
    exec /usr/bin/codesign "$@" ;;
esac
EOF
  } >"$dir/codesign"
  chmod 555 "$dir/gh" "$dir/op" "$dir/security" "$dir/codesign"
}

# A swift in DIR that builds releasekit-update as a stand-in, a C program for
# the triple it is given, where Swift's build puts it under the scratch path.
# ReleaseKit's own program, which it can't build, is there before it.
# Usage: rkt_fake_swift DIR
rkt_fake_swift() {
  # shellcheck source=SCRIPTDIR/../../scripts/program.sh
  (. "$rkt_root/scripts/program.sh" && rk_program "" "$rkt_root")
  cat >"$1/swift" <<'EOF'
#!/bin/bash
case "${1:-}" in
  --version) echo "Swift version 6.4.4 (stand-in)"; exit 0 ;;
  build) ;;
  *) echo "fake swift: no answer for: swift $*" >&2; exit 1 ;;
esac
scratch="" triple="" show=false
while [ $# -gt 0 ]; do
  case "$1" in
    --scratch-path) scratch="$2"; shift ;;
    --triple) triple="$2"; shift ;;
    --show-bin-path) show=true ;;
  esac
  shift
done
bin="$scratch/out/Products/Release"
if $show; then echo "$bin"; exit 0; fi
mkdir -p "$bin"
[ -x "$bin/releasekit-update" ] && exit 0
printf 'int main(void) { return 0; }\n' | xcrun clang -target "$triple" -x c -o "$bin/releasekit-update" -
EOF
  chmod +x "$1/swift"
}

# A stand-in installed key source at FILE, as another app would install one,
# logging to RKT_HOOKS that it was sourced and each call. KIND is one of:
#   full     guarded on ReleaseKit's wait; declares RK_KEY_SOURCE_COMMAND
#            (example-signer) and RK_KEY_SOURCE_NAME (the other device);
#            defines rk_key_source, rk_key_done and rk_key_source_possible
#   plain    as full, declaring nothing
#   old      a file from before rk_key_source_possible: rk_key_source and
#            rk_key_done alone, unguarded
#   fails    as plain, then returns 1
#   guarded  as plain, guarded on a function no ReleaseKit has
#   unset    as plain, reading a variable no one set
#   prints   as plain, printing a line when sourced
#   unmarked as full, without rk_key_source_possible
# full and unmarked also define rk_key_source_way, which follows RKT_WAY: line
# (the default, "LABEL's signing key comes from the other device"), two
# lines, none, or fails (a line, then a failing command).
# Its rk_key_source answers remote with a stand-in key (RKT_KS_KEY's text,
# RKT_KS_PASSWORD its password), or returns RKT_KS_STATUS when set, or with
# RKT_KS_MODE set to local runs rk_signing_at_machine. Its rk_key_source_possible follows
# RKT_POSSIBLE: yes (the default), no, prints (says so, then 0) or partway (a
# failing command, then 0). Usage: rkt_key_source_file FILE KIND
rkt_key_source_file() {
  local file="$1" kind="$2" guard="rk_op_ask rk_op_say_ended"
  mkdir -p "$(dirname "$file")"
  rkt_private_folders "$(dirname "$file")"
  [ "$kind" != guarded ] || guard="$guard rk_op_from_a_later_release"
  {
    [ "$kind" = old ] || echo "declare -F $guard >/dev/null || return 0"
    echo "echo \"sourced $kind\" >>\"\$RKT_HOOKS\""
    if [ "$kind" = full ] || [ "$kind" = unmarked ]; then
      printf '%s\n' 'RK_KEY_SOURCE_COMMAND=example-signer' 'RK_KEY_SOURCE_NAME="the other device"'
      cat <<'EOF'
rk_key_source_way() {
  echo "way $1 $2" >>"$RKT_HOOKS"
  case "${RKT_WAY:-line}" in
    line) echo "$2's signing key comes from the other device" ;;
    two) printf '%s\n' "the first line" "the second line" ;;
    fails) echo "a line before failing"; false; echo "after the failure" ;;
  esac
}
EOF
    fi
    # shellcheck disable=SC2016 # written into the file, expanded when sourced
    [ "$kind" != unset ] || echo ': "$rkt_never_set"'
    [ "$kind" != prints ] || echo 'echo "a key source that talks"'
    cat <<'EOF'
rk_key_source() {
  echo "key source $1 $2" >>"$RKT_HOOKS"
  case "${RKT_KS_MODE:-remote}" in
    local) rk_signing_at_machine "$2" "$4"; RK_KEY_VIA=local ;;
    *) [ -z "${RKT_KS_STATUS:-}" ] || return "$RKT_KS_STATUS"
       printf '%s' "${RKT_KS_KEY:-p12}" >"$5"; RK_KEY_VIA=remote RK_KEY_PASSWORD="${RKT_KS_PASSWORD:-stand-in}" ;;
  esac
}
rk_key_done() { echo "key done $*" >>"$RKT_HOOKS"; }
EOF
    [ "$kind" = old ] || [ "$kind" = unmarked ] || cat <<'EOF'
rk_key_source_possible() {
  echo "possible $1" >>"$RKT_HOOKS"
  case "${RKT_POSSIBLE:-yes}" in
    yes) return 0 ;;
    prints) echo "ready"; return 0 ;;
    partway) false; return 0 ;;
    *) return 1 ;;
  esac
}
EOF
    [ "$kind" != fails ] || echo 'return 1'
  } >"$file"
  # Whatever the umask, as an installer leaves it: the loader refuses a file
  # others may write.
  chmod go-w "$file"
}

# DIR and each folder above it up to rkt_tmp, cleared of group and other
# write, as a umask of 002 leaves them otherwise: the loaders refuse a file
# below a folder others may write. Usage: rkt_private_folders DIR
rkt_private_folders() {
  local dir="$1"
  while [ "$dir" = "$rkt_tmp" ] || [ "${dir#"$rkt_tmp"/}" != "$dir" ]; do
    chmod go-w "$dir"
    dir="$(dirname "$dir")"
  done
}

# The number of lines in a fake's log. Usage: rkt_calls TOOL
rkt_calls() {
  # Counts newlines, as wc -l does: a last line without one is left out.
  local n=0
  if [ -f "$rkt_tmp/logs/$1" ]; then
    while IFS= read -r _; do n=$((n + 1)); done <"$rkt_tmp/logs/$1"
  fi
  echo "$n"
}
