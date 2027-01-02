# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034 # rkt_tmp, shell and tool are the spec's, rkt_status its to read
# shellcheck disable=SC2016,SC2119,SC2120,SC2329 # other tools' texts, and functions the splitter calls
# shellcheck disable=SC1091,SC2094 # a stand-in found as it runs; lsof is given the lock's path, and reads none of it
# bin/spec-split run three ways, for spec-split-spec. What a run of it costs is the
# some eighty programs it starts, so most cases start next to none:
#
#   split         in a fork of the spec's own shell (in-fork.sh), its tools, crystal,
#                 make and the spec program all functions. Only awk and sort, whose
#                 arithmetic is the splitter's, are the real ones, each asked once for the
#                 same question (rkt_once). It takes no lock.
#   split_own     the same in a bash of its own, for what a fork can't show: a signal it
#                 sends itself, one process's exec, and the lock (RKT_LOCKS= goes without).
#                 RKT_STANDIN names the spec program one process becomes, real throughout
#                 with RKT_LEAVES, and with RKT_PROGRAMS the builds are too.
#   split_whole   as an app's Makefile runs it, every tool real.
#
# The spec holds split to split_whole. The stand-ins are fixtures/spec-split's, one text
# of each, a program there and a function's body here, so nothing they do may ask the
# file tools, which answer one at a time (in-shell.sh), while jobs run side by side.
#
# What waits here waits for a line on a fifo this shell holds open, never for a time:
# ten minutes (RKT_HANG, in seconds) only ends a hang.

# --- The splitter's tools ---------------------------------------------------------

# TOOL's own answer, kept the first time and given again to the same question: the same
# words, files' contents, input and settings, but for the name of this job's scratch
# folder, so the jobs side by side share what they are told (RKT_ONCE). Its input is read
# only where no ARG is a file. Usage: rkt_once TOOL [ARG]...
rkt_once() {
  local rkt_a rkt_f rkt_had rkt_text rkt_key rkt_in="" rkt_file="" rkt_s=0 rkt_ask=rkt_real
  # A tool of this file's, which starts the real one itself.
  case "$1" in rkt_*) rkt_ask="" ;; esac
  rkt_key="${LC_ALL:-}|${RKSP_HERE:-}|${RKSP_REAL:-}|${RKSP_TOGETHER:-}"
  for rkt_a in "$@"; do
    rkt_key="$rkt_key"$'\n'"$rkt_a"
    [ -f "$rkt_a" ] || continue
    rkt_file=1 rkt_text=""
    IFS= read -r -d '' rkt_text <"$rkt_a" || true
    rkt_key="$rkt_key"$'\n'"holding $rkt_text"
  done
  if [ -z "$rkt_file" ]; then
    IFS= read -r -d '' rkt_in || true
    rkt_key="$rkt_key"$'\n'"given $rkt_in"
  fi
  rkt_key="${rkt_key//$rkt_tmp/@SCRATCH@}"
  for rkt_f in "$RKT_ONCE"/*.asked; do
    [ -f "$rkt_f" ] || continue
    rkt_had="" rkt_text=""
    IFS= read -r -d '' rkt_had <"$rkt_f" || true
    [ "$rkt_had" = "$rkt_key" ] || continue
    IFS= read -r -d '' rkt_text <"${rkt_f%.asked}.said" || true
    printf '%s' "${rkt_text//@SCRATCH@/$rkt_tmp}"
    return 0
  done
  if [ -n "$rkt_file" ]; then
    rkt_text="$($rkt_ask "$@" || rkt_s=$?; echo "x$rkt_s")"
  else
    rkt_text="$(printf '%s' "$rkt_in" | $rkt_ask "$@" || rkt_s=$?; echo "x$rkt_s")"
  fi
  rkt_s="${rkt_text##*x}"
  rkt_text="${rkt_text%x*}"
  if [ "$rkt_s" = 0 ]; then
    rkt_f="$RKT_ONCE/$$-$RANDOM$RANDOM$RANDOM"
    printf '%s' "${rkt_text//$rkt_tmp/@SCRATCH@}" >"$rkt_f.said"
    printf '%s' "$rkt_key" >"$rkt_f.asked"
  fi
  printf '%s' "$rkt_text"
  return "$rkt_s"
}

# The deal, which awk writes in RUN/N.places: the process and a place, a line each, those
# files emptied again. Usage: rkt_deal -F SEP -v n=N -v run=RUN PROGRAM
rkt_deal() {
  local rkt_n rkt_l
  rkt_real awk "$@" || return
  for ((rkt_n = 0; rkt_n < ${3#n=}; rkt_n++)); do
    while IFS= read -r rkt_l; do printf '%s %s\n' "$rkt_n" "$rkt_l"; done <"${5#run=}/$rkt_n.places"
    : >"${5#run=}/$rkt_n.places"
  done
}

# Each *_spec.cr under FOLDER, as find names it. Usage: rkt_spec_files FOLDER
rkt_spec_files() {
  local rkt_f
  for rkt_f in "$1"/*; do
    if [ -d "$rkt_f" ] && [ ! -L "$rkt_f" ]; then
      rkt_spec_files "$rkt_f"
    else
      case "$rkt_f" in *_spec.cr) printf '%s\n' "$rkt_f" ;; esac
    fi
  done
}

# In place of in-fork.sh's, the forms the splitter, its runner and its lock use; any
# other starts the real tool. The spec holds what they answer to the real ones.
rkt_split_tools() {
  local rkt_t
  # A folder reached through a link is none the file tools will change a file in.
  for rkt_t in mv rm mkdir rmdir; do eval "$rkt_t() (cd -P . && rkt_tool $rkt_t \"\$@\")"; done
  # RKT_CUT_SHORT: the splitter, in a bash of its own, KILLed partway through removing
  # a run's folder, its owner file gone first wherever one removal holds it. $$ is
  # the splitter's only in that bash, split_own's script; in a fork it is the spec's.
  [ -z "${RKT_CUT_SHORT:-}" ] || rm() {
    local rkt_a
    [[ "$0" == */own.sh ]] || { echo "        RKT_CUT_SHORT needs split_own: nothing killed" >&2; return 99; }
    for rkt_a in "$@"; do
      case "$rkt_a" in */rks.*) ;; *) continue ;; esac
      if [ -f "$rkt_a/owner" ]; then (rkt_tool rm -f "$rkt_a/owner"); else (cd -P . && rkt_tool rm -rf "$rkt_a"); fi
      kill -KILL "$$"
    done
    (cd -P . && rkt_tool rm "$@")
  }
  # RKT_SLOW_RM: rm is the fixtures' program, slow to remove a run's folder.
  if [ -n "${RKT_SLOW_RM:-}" ]; then
    unset -f rm
    PATH="$RKT_FIXTURES/slow-rm:$PATH"
    export RKT_OWN_RM="$rkt_own_rm"
  fi
  # The same name each time there is none by it, so a path is the same question to awk.
  mktemp() {
    local rkt_n=1000
    case "$#$*" in 2-d\ /*/rks.XXXX) ;; *) rkt_real mktemp "$@"; return ;; esac
    while [ -e "${2%XXXX}$rkt_n" ]; do rkt_n=$((rkt_n + 1)); done
    mkdir "${2%XXXX}$rkt_n" && printf '%s\n' "${2%XXXX}$rkt_n"
  }
  # Only how often a runner that stops its jobs looks at them, all of them forks here.
  # It makes a stop's grace no time at all, so RKT_REAL_SLEEP keeps the real one.
  sleep() {
    local rkt_n
    [ "$*" = 0.2 ] && [ -z "${RKT_REAL_SLEEP:-}" ] || { rkt_real sleep "$@"; return; }
    for ((rkt_n = 0; rkt_n < 3000; rkt_n++)); do :; done
  }
  sysctl() { if [ "$*" = "-n hw.ncpu" ]; then echo 3; else rkt_real sysctl "$@"; fi; }
  find() { if [ "$*" = "spec -name *_spec.cr" ]; then rkt_spec_files spec; else rkt_real find "$@"; fi; }
  sort() { if [ "$#${LC_ALL:-}" = 0C ]; then rkt_sorted; else rkt_once sort "$@"; fi; }
  rkt_sorted() {
    local LC_ALL=C rkt_l rkt_i rkt_all=()
    while IFS= read -r rkt_l; do
      rkt_i=${#rkt_all[@]}
      while [ "$rkt_i" -gt 0 ] && [[ "${rkt_all[rkt_i - 1]}" > "$rkt_l" ]]; do
        rkt_all[rkt_i]="${rkt_all[rkt_i - 1]}"
        rkt_i=$((rkt_i - 1))
      done
      rkt_all[rkt_i]="$rkt_l"
    done
    [ "${#rkt_all[@]}" = 0 ] || printf '%s\n' "${rkt_all[@]}"
  }
  cut() {
    local rkt_l rkt_two rkt_tab=$'\t'
    case "$#${1:-}" in 2-f1 | 2-f1,2) ;; *) rkt_real cut "$@"; return ;; esac
    while IFS= read -r rkt_l; do
      rkt_two="${rkt_l#*"$rkt_tab"}"
      if [ "$1" = -f1 ] || [ "$rkt_two" = "$rkt_l" ]; then
        printf '%s\n' "${rkt_l%%"$rkt_tab"*}"
      else
        printf '%s\n' "${rkt_l%%"$rkt_tab"*}$rkt_tab${rkt_two%%"$rkt_tab"*}"
      fi
    done <"$2"
  }
  awk() {
    local rkt_l rkt_two rkt_n=0 rkt_tab=$'\t'
    case "$#$*" in
      '1END { print NR }')
        while IFS= read -r rkt_l || [ -n "$rkt_l" ]; do rkt_n=$((rkt_n + 1)); done
        echo "$rkt_n" ;;
      '2END { print NR } '*) if [ -r "$2" ]; then awk "$1" <"$2"; else rkt_real awk "$@"; fi ;;
      '3-F\t $2 '[=!]'= "" '*)
        while IFS= read -r rkt_l; do
          rkt_two="${rkt_l#*"$rkt_tab"}"
          case "${rkt_two%%"$rkt_tab"*}$2" in '$2 == ""' | ?*'$2 != ""') printf '%s\n' "$rkt_l" ;; esac
        done <"$3" ;;
      "6-F\t -v n="*" -v run="*)
        rkt_once rkt_deal "$@" \
          | while read -r rkt_n rkt_l; do printf '%s\n' "$rkt_l" >>"${5#run=}/$rkt_n.places"; done ;;
      *) rkt_once awk "$@" ;;
    esac
  }
  sed() {
    local rkt_l rkt_shown=""
    case "$#$1 ${2:-}" in
      '3-n /^Interrupted/p')
        while IFS= read -r rkt_l; do case "$rkt_l" in Interrupted*) printf '%s\n' "$rkt_l" ;; esac; done <"$3" ;;
      '3-n /^Failures:/,$p')
        while IFS= read -r rkt_l; do
          case "$rkt_l" in Failures:*) rkt_shown=1 ;; esac
          [ -z "$rkt_shown" ] || printf '%s\n' "$rkt_l"
        done <"$3" ;;
      *) rkt_real sed "$@" ;;
    esac
  }
  # Of files that are gone too, as a runner's that has ended are.
  cat() {
    local LC_ALL=C rkt_t="" rkt_f rkt_s=0
    if [ $# = 0 ]; then
      while IFS= read -r -d '' rkt_t; do printf '%s\0' "$rkt_t"; done
      printf '%s' "$rkt_t"
      return
    fi
    for rkt_f in "$@"; do
      case "$rkt_f" in -*) rkt_real cat "$@"; return ;; esac
    done
    for rkt_f in "$@"; do
      if [ "$rkt_f" = /dev/null ]; then continue; fi
      if [ -f "$rkt_f" ] && [ -r "$rkt_f" ]; then cat <"$rkt_f"; else rkt_s=1; echo "cat: $rkt_f: No such file or directory" >&2; fi
    done
    return "$rkt_s"
  }
  # A file's last 40 lines.
  tail() {
    local rkt_l rkt_n rkt_all=()
    if [ "$#$1 ${2:-}" != "3-n 40" ] || [ ! -r "$3" ]; then rkt_real tail "$@"; return; fi
    while IFS= read -r rkt_l; do rkt_all+=("$rkt_l"); done <"$3"
    rkt_n=$((${#rkt_all[@]} - $2))
    [ "$rkt_n" -gt 0 ] || rkt_n=0
    while [ "$rkt_n" -lt "${#rkt_all[@]}" ]; do printf '%s\n' "${rkt_all[rkt_n]}"; rkt_n=$((rkt_n + 1)); done
  }
  grep() {
    local rkt_text="" rkt_took="" rkt_s=0
    rkt_fork_grep "$@" || rkt_s=$?
    [ "$rkt_s" = 70 ] || return "$rkt_s"
    if [ -n "$rkt_took" ]; then printf '%s' "$rkt_text" | rkt_real grep "$@"; else rkt_real grep "$@"; fi
  }
}
rkt_fork_keeps="$rkt_fork_keeps crystal make env sort sysctl "

# --- The stand-ins as functions ---------------------------------------------------

# What the splitter starts, but for what a run asks to be real.
rkt_split_stand_ins() {
  local rkt_f rkt_text
  # One process becomes the real one even so, as exec never looks for a function.
  if [ -z "${RKT_LEAVES:-}${RKT_PROGRAMS:-}" ]; then
    rkt_text="$(<"$RKT_FIXTURES/specs")"
    for rkt_f in build/spec-all out/spec-all; do eval "$rkt_f() ( set +eu +o pipefail
$rkt_text
)"; done
  fi
  if [ -z "${RKT_PROGRAMS:-}" ]; then
    rkt_text="$(<"$RKT_FIXTURES/bin/crystal")"
    eval "crystal() ( set +eu +o pipefail
$rkt_text
)"
    rkt_text="$(<"$RKT_FIXTURES/beside")"
    eval "rkt_beside() ( set +eu +o pipefail
$rkt_text
)"
    # The Makefile's targets. A process left running by a fork of the splitter keeps
    # what a program is started without, so only the real ones leave any.
    make() (
      unset RKT_LEAVES
      case "$*" in
        "--no-print-directory dev") rkt_beside ;;
        "--no-print-directory broken") echo "broken's own words"; exit 3 ;;
        "--no-print-directory nested") set +eu; . "$RKT_FIXTURES/nested"; [ "$nested" = 0 ]; exit ;;
        *) echo "stand-in make: no answer for: make $*" >&2; exit 2 ;;
      esac
    )
    # As env, for a function: each -u NAME and NAME=VALUE, then the command.
    env() (
      while :; do
        case "$1" in
          -u) unset "$2"; shift 2 ;;
          *=*) export "${1?}"; shift ;;
          *) break ;;
        esac
      done
      "$@"
    )
    # clean-env, for what the cases hand crystal. The real one is the whole runs'.
    eval "$RKT_APP/vendor/ReleaseKit/bin/clean-env() { env -u CRYSTAL_OPTS \"\$@\"; }"
  fi
  # The run's lock, which a run that is no case of it takes for granted. RKT_LOCK_NEW,
  # a file, then takes the lock's path, as a lock made anew while it waited would.
  eval '/usr/bin/perl() {
    case "${RKT_LOCKS:-}$#$1 ${3:-} ${4:-}" in
      "4-e build/.spec-split.lock spec run" | "4-e out/.spec-split.lock spec run")
        [ -z "${RKT_LOCK_NEW:-}" ] || command mv -f "$RKT_LOCK_NEW" "$3" ;;
      *) command /usr/bin/perl "$@" ;;
    esac
  }'
  # RKT_NO_NUMBER: stat can't say which lock is held.
  eval '/usr/bin/stat() { [ -z "${RKT_NO_NUMBER:-}" ] || return 1; command /usr/bin/stat "$@"; }'
}

# --- The stand-in app -------------------------------------------------------------

# The splitter and the runner where bin/vendor puts them, and a tool folder holding
# spec/ and a Makefile; linked, the same folder through a link; one folder whose specs
# hold no example, one with no spec file and one with no spec folder. Then the fifos.
# From here the spec's own shell has the tools above. Sets app, tool and real_tmp.
# Usage: rkt_split_start, rkt_tmp being a folder in /tmp
rkt_split_start() {
  rkt_in_fork_start
  rkt_split_tools
  app="$rkt_tmp/app" tool="$rkt_tmp/app/tool"
  # As it finds itself from a tool's folder.
  splitter="../vendor/ReleaseKit/bin/spec-split"
  mkdir -p "$app/vendor/ReleaseKit/bin" "$app/vendor/ReleaseKit/scripts" "$tool/spec/nested" "$tool/build" \
    "$app/empty/spec" "$app/nospecs/spec" "$app/nospecfolder" "$rkt_tmp/noted"
  local rkt_f
  for rkt_f in bin/spec-split bin/clean-env scripts/side-by-side.sh scripts/lock.sh scripts/ended.sh scripts/spec-times.cr; do
    cp "$rkt_root/$rkt_f" "$app/vendor/ReleaseKit/$rkt_f"
  done
  printf '%s\n' 'describe "a" do' '  it "one"' '  it "two"' '  it "looped" # times=3' 'end' >"$tool/spec/a_spec.cr"
  printf '%s\n' 'describe "b" do' '  it "uno"' '  it "dos"' 'end' >"$tool/spec/b_spec.cr"
  printf '%s\n' 'describe "c" do' '  it "eins"' 'end' >"$tool/spec/nested/c_spec.cr"
  printf '%s\n' 'describe "nothing" do' 'end' >"$app/empty/spec/empty_spec.cr"
  printf '%s\n' '.PHONY: dev' 'dev:' $'\t@$(RKT_BESIDE)' >"$tool/Makefile"
  ln -s tool "$app/linked"

  # TMPDIR as written, through the link /tmp is, and its real path, which each process's
  # TMPDIR is made under.
  real_tmp="$(cd -P "$rkt_tmp" && pwd -P)"
  export TMPDIR="$rkt_tmp" PATH="$rkt_tmp/own-rm:/usr/bin:/bin:/usr/sbin:/sbin" \
    RKT_APP="$app" RKT_FIXTURES="$rkt_root/test/fixtures/spec-split" RKT_BESIDE="$rkt_root/test/fixtures/spec-split/beside" \
    RKT_BASH="$BASH" RKT_RUNS="$rkt_tmp/runs" RKT_CALLS="$rkt_tmp/calls" RKT_NOTED="$rkt_tmp/noted" \
    RKT_LEFT="$rkt_tmp/left" RKT_NEST="$rkt_tmp/nest.sh" RKT_NESTED="$rkt_tmp/nested" \
    RKT_HELD="$rkt_tmp/held" RKT_RELEASE="$rkt_tmp/release" RKT_LEFT_HOLD="$rkt_tmp/left-hold" RKT_PINGS="$rkt_tmp/pings"
  # What the stand-in crystal reads, let through clean-env.
  export RK_CLEAN_KEEP="RKT_RUNS RKT_CALLS RKT_STANDIN RKT_RELEASE RKT_HELD RKT_PINGS RKT_HANG RKT_BOTH RKT_CACHE_SEEN"
  : >"$RKT_LEFT"
  mkfifo "$RKT_HELD" "$RKT_RELEASE" "$RKT_LEFT_HOLD" "$RKT_PINGS.crystal" "$RKT_PINGS.dev" \
    "$rkt_tmp/ends" "$rkt_tmp/first-says" "$rkt_tmp/second-says"
  exec 6<>"$RKT_RELEASE" 7<>"$RKT_HELD" 15<>"$RKT_PINGS.crystal" 16<>"$RKT_PINGS.dev"
  rkt_split_stand_ins

  # The splitter started again inside its own run. It says so and ends should it ever
  # come to remove what the run above it is using.
  rkt_split_script "$RKT_NEST" -- --processes 2
  {
    printf '%s\n' 'echo "the nested run is $$"' 'mkdir() { [ -d "${!#}" ]; }' \
      'rm() { echo "the nested run went on"; exit 9; }'
    printf '%s\n' "$rkt_last_line"
  } >>"$RKT_NEST"
}
# Lets go all that holds, or was left running, for the spec's EXIT trap.
rkt_split_end() {
  { printf '\n%.0s' {1..64} >&6; } 2>/dev/null || true
  left_end 2>/dev/null || true
}

# FILE, a script that runs the splitter with WORD... in a bash of its own, its tools
# functions, each VAR=VALUE set. Its last line is left to rkt_split_own, in
# rkt_last_line. Usage: rkt_split_script FILE [VAR=VALUE]... -- WORD...
rkt_split_script() {
  local rkt_file="$1" rkt_n rkt_lib="$rkt_root/test/lib"
  shift
  {
    printf '%s\n' "$rkt_in_shell_given"
    printf 'rkt_root=%q rkt_umask=%q\n' "$rkt_root" "$rkt_umask"
    # Told no PWD, a bash takes the folder's real path for it, not the one it was reached by.
    printf 'cd %q || exit\n' "$tool"
    for rkt_n in $(compgen -e); do
      case "$rkt_n" in RKT_* | RK_CLEAN_KEEP | HOME | PATH | TMPDIR) printf 'export %s=%q\n' "$rkt_n" "${!rkt_n}" ;; esac
    done
    echo 'export RKT_LOCKS=1 LANG=en_US.UTF-8'
    while [ "$1" != -- ]; do
      printf 'export %q\n' "$1"
      shift
    done
    printf '. %q\n' "$rkt_lib/in-shell.sh" "$rkt_lib/in-fork.sh" "$rkt_lib/spec-split-setup.sh"
    printf '%s\n' rkt_in_shell_tools rkt_in_fork_tools rkt_split_tools rkt_split_stand_ins
  } >"$rkt_file"
  shift
  rkt_last_line="$(printf ' %q' . "$splitter" "$@")"
}

# --- Running it -------------------------------------------------------------------

# What the stand-ins did noted afresh, and the program beside the specs in DIR not yet
# built. Usage: split_afresh DIR
split_afresh() {
  : >"$RKT_RUNS"
  : >"$RKT_CALLS"
  (cd "$1" && rm -rf "${RKT_NOTED:?}" build/program)
  mkdir "$RKT_NOTED"
}
# The splitter in DIR with VAR=VALUE in its environment (or -u NAME, without), its output
# in $rkt_tmp/out; sets rkt_status. A WORD is needed: `.` given none hands on ours.
# Usage: split_at DIR [VAR=VALUE]... -- WORD...
split_at() {
  local rkt_dir="$1" rkt_vars=()
  shift
  while [ "$1" != -- ]; do rkt_vars+=("$1"); shift; done
  shift
  split_afresh "$rkt_dir"
  rkt_fork "$rkt_dir" ${rkt_vars[@]+"${rkt_vars[@]}"} -- . "$splitter" "$@"
}
split() { split_at "$tool" "$@"; }
# As an app runs it, under this shell's bash, with every tool and stand-in a program.
# Usage: split_whole [VAR=VALUE]... -- WORD...
split_whole() {
  local rkt_vars=()
  while [ "$1" != -- ]; do rkt_vars+=("$1"); shift; done
  shift
  split_afresh "$tool"
  rkt_run "$tool" /usr/bin/env "PATH=$RKT_FIXTURES/bin:$PATH" "RKT_STANDIN=$RKT_FIXTURES/specs" \
    ${rkt_vars[@]+"${rkt_vars[@]}"} "$BASH" "$splitter" "$@"
}
# As split, in a bash of its own, and the real lock. Usage: split_own [VAR=VALUE]... -- WORD...
split_own() {
  split_afresh "$tool"
  rkt_split_script "$rkt_tmp/own.sh" "$@"
  echo "$rkt_last_line" >>"$rkt_tmp/own.sh"
  rkt_status=0
  (cd "$tool" && exec -c "$BASH" "$rkt_tmp/own.sh") >"$rkt_tmp/out" 2>&1 </dev/null || rkt_status=$?
}
# As split_own, left running in a process group of its own once HOLDS stand-ins hold;
# sets held_pid. Usage: split_held HOLDS [VAR=VALUE]... -- WORD...
split_held() {
  local rkt_holds="$1" rkt_deadline=$((SECONDS + ${RKT_HANG:-600}))
  shift
  held_waits="$rkt_holds"
  split_afresh "$tool"
  rkt_split_script "$rkt_tmp/own.sh" "$@"
  echo "$rkt_last_line" >>"$rkt_tmp/own.sh"
  local rkt_script="$rkt_tmp/own.sh"
  if [ -n "${rkt_as_job:-}" ]; then
    rkt_script="$rkt_tmp/job.sh"
    mkdir -p "$rkt_tmp/outer"
    {
      printf '. %q\n' "$rkt_root/scripts/side-by-side.sh"
      printf 'rk_job() { "$BASH" %q; }\nRK_SIDE_BY_SIDE_GRACE=5\n' "$rkt_tmp/own.sh"
      printf 'rk_side_by_side %q split\n' "$rkt_tmp/outer"
    } >"$rkt_script"
  fi
  set -m
  (cd "$tool" && exec -c "$BASH" "$rkt_script") >"$rkt_tmp/out" 2>&1 </dev/null 17>"$rkt_tmp/ends" &
  held_pid=$!
  set +m
  exec 5<"$rkt_tmp/ends"
  # The second a read waits is only how often the splitter is looked at.
  while [ "$rkt_holds" -gt 0 ]; do
    if IFS= read -r -t 1 _ <&7; then
      rkt_holds=$((rkt_holds - 1))
    elif [ "$SECONDS" -ge "$rkt_deadline" ] || ! kill -0 "$held_pid" 2>/dev/null; then
      echo "        $rkt_holds stand-ins never held" >&2
      break
    fi
  done
}
# As split_held, the splitter a job of another runner, as a check's two-stage has it,
# that runner giving a job 5 s after its TERM: held_pid is that runner's, and the
# job's output is in $rkt_tmp/outer/split.log. Usage: split_job HOLDS [VAR=VALUE]... -- WORD...
split_job() {
  local rkt_as_job=1
  split_held "$@"
}
# Sends it SIGNAL, or with "" nothing, and waits for it; sets rkt_status, and let_go to
# the stand-ins that held on until they were let go, now: none that a signal stopped.
# INT goes to its group, as Ctrl-C sends it; TERM and HUP to the splitter alone, as
# kill sends them, which a dry run in its group would never hear. It returns once every
# process the run started has ended, by the end of a fifo they hold (fd 17), but for
# one RKT_LEAVES left. Usage: split_ends [SIGNAL]
split_ends() {
  local rkt_line
  rkt_status=0
  case "${1:-}" in
    "") hold_release "$held_waits" ;;
    INT) rkt_signal INT "-$held_pid" 2>/dev/null || true ;;
    *) rkt_signal "$1" "$held_pid" 2>/dev/null || true ;;
  esac
  { wait "$held_pid" || rkt_status=$?; } 2>/dev/null
  [ -z "${1:-}" ] || hold_release "$held_waits"
  next_line 5 "all the run started to end" || true
  exec 5<&-
  hold_drained
  let_go=""
  while IFS= read -r rkt_line; do
    case "$rkt_line" in "let go "*) let_go="$let_go${rkt_line#let go} " ;; esac
  done <"$RKT_RUNS"
}
# The splitter in the background, with the lock, for two at once: NAME is first or
# second, and HOW fork or own. Sets NAME_pid; its output is read by behind_line and
# behind_ends. Usage: split_behind NAME HOW [VAR=VALUE]... -- WORD...
split_behind() {
  local rkt_name="$1" rkt_how="$2" rkt_vars=() rkt_words
  shift 2
  if [ "$rkt_how" = own ]; then
    rkt_split_script "$rkt_tmp/$rkt_name.sh" "$@"
    echo "$rkt_last_line" >>"$rkt_tmp/$rkt_name.sh"
    (cd "$tool" && exec -c "$BASH" "$rkt_tmp/$rkt_name.sh") >"$rkt_tmp/$rkt_name-says" 2>&1 </dev/null &
  else
    while [ "$1" != -- ]; do rkt_vars+=("$1"); shift; done
    shift
    (rkt_waits=""; rkt_fork_as_new "$tool" RKT_LOCKS=1 ${rkt_vars[@]+"${rkt_vars[@]}"} -- . "$splitter" "$@") \
      >"$rkt_tmp/$rkt_name-says" 2>&1 </dev/null &
  fi
  rkt_words=$!
  # Opened here as the splitter opens its end, so neither misses the other.
  if [ "$rkt_name" = first ]; then
    first_pid=$rkt_words
    exec 3<"$rkt_tmp/first-says"
  else
    second_pid=$rkt_words
    exec 4<"$rkt_tmp/second-says"
  fi
  : >"$rkt_tmp/$rkt_name"
}
# The next line from the descriptor FD, in rkt_line; 1 once no one holds its other end.
# A hang is ended by its limit, and is a failure of the spec's. Usage: next_line FD WHAT
next_line() {
  local rkt_began=$SECONDS
  rkt_line=""
  IFS= read -r -t "${RKT_HANG:-600}" -u "$1" rkt_line && return 0
  if [ $((SECONDS - rkt_began)) -ge "${RKT_HANG:-600}" ]; then
    rkt_failed=$((rkt_failed + 1))
    echo "  FAIL  timed out waiting for $2" >&2
  fi
  return 1
}
# The second's next line, in line, once it says one. Usage: second_line
second_line() {
  local rkt_line
  next_line 4 "the second run to say a line" || true
  line="$rkt_line"
  printf '%s\n' "$line" >>"$rkt_tmp/second"
}
# Waits for NAME, and for all it started, by the end of what they say; its status in
# behind_status, and its output whole in $rkt_tmp/NAME. Usage: behind_ends NAME
behind_ends() {
  local rkt_line rkt_pid="${second_pid:-}" rkt_fd=4
  [ "$1" = second ] || rkt_pid="$first_pid" rkt_fd=3
  behind_status=0
  while next_line "$rkt_fd" "the $1 run, and all it started, to end"; do printf '%s\n' "$rkt_line" >>"$rkt_tmp/$1"; done
  { wait "$rkt_pid" || behind_status=$?; } 2>/dev/null
  if [ "$1" = first ]; then exec 3<&-; else exec 4<&-; fi
}

# --- Holds, and what is left running ----------------------------------------------

# Lets COUNT of those that hold go on. Usage: hold_release COUNT
hold_release() {
  local rkt_n
  for ((rkt_n = 0; rkt_n < $1; rkt_n++)); do echo go >&6; done
}
# Takes back what a hold that ended by itself never read. Usage: hold_drained
hold_drained() {
  local rkt_line=""
  echo drained >&6
  while [ "$rkt_line" != drained ]; do IFS= read -r rkt_line <&6; done
}
# One build holds. Usage: build_held
build_held() {
  local rkt_line
  next_line 7 "the build to hold" || true
}

# Whether the COUNT processes left running all still are. Usage: still_left COUNT
still_left() {
  local rkt_pid rkt_what rkt_n=0
  while read -r rkt_pid rkt_what; do
    rkt_n=$((rkt_n + 1))
    kill -0 "$rkt_pid" 2>/dev/null || { echo "        ended by itself: $rkt_what" >&2; return 1; }
  done <"$RKT_LEFT"
  [ "$rkt_n" = "$1" ]
}
# ...and none of them has the run's lock open, which would hold the next run up; each
# that has is named. This shell has it open too, and must be found. Nor, with "alone", has
# any other process, where no second run waits for it. Usage: left_hold_no_lock COUNT [alone]
left_hold_no_lock() {
  local rkt_pid rkt_what rkt_bad=0 rkt_open
  still_left "$1" || return 1
  { rkt_open="$(exec 3<&-; rkt_real /usr/sbin/lsof -t -- "$tool/build/.spec-split.lock" 2>/dev/null)" || true; } \
    3<"$tool/build/.spec-split.lock"
  rkt_open=$'\n'"$rkt_open"$'\n'
  [[ "$rkt_open" == *$'\n'"$$"$'\n'* ]] || { echo "        lsof didn't say what has the lock open" >&2; rkt_bad=1; }
  while read -r rkt_pid rkt_what; do
    [[ "$rkt_open" != *$'\n'"$rkt_pid"$'\n'* ]] || { echo "        held by what it left running: $rkt_what" >&2; rkt_bad=1; }
  done <"$RKT_LEFT"
  if [ "${2:-}" = alone ] && [ "$rkt_open" != $'\n'"$$"$'\n' ]; then
    echo "        the lock is open in processes ${rkt_open//$'\n'/ }, where this shell is $$" >&2
    rkt_bad=1
  fi
  [ "$rkt_bad" = 0 ]
}
# Lets what was left running end, a line for each, never by its process number: once it
# has ended, that may be somebody else's. Usage: left_end
left_end() {
  [ -p "$RKT_LEFT_HOLD" ] || return 0
  { while read -r _; do echo go; done <"$RKT_LEFT"; } 1<>"$RKT_LEFT_HOLD"
  : >"$RKT_LEFT"
}

# --- Reading what a run did -------------------------------------------------------

# Whether a line of FILE is LINE, and how many are. Usage: has_line FILE LINE, lines_as FILE LINE
has_line() {
  local line
  [ -f "$1" ] || return 1
  while IFS= read -r line; do [ "$line" != "$2" ] || return 0; done <"$1"
  return 1
}
lines_as() {
  local line n=0
  while IFS= read -r line; do [ "$line" != "$2" ] || n=$((n + 1)); done <"$1"
  echo "$n"
}
# What ran of the spec program, in order, a dry run among them, each followed by a
# space; the processes side by side by name. Usage: ran
ran() {
  local line dry="" rest=""
  while IFS= read -r line; do
    case "$line" in "ran dry") dry="${dry}dry " ;; "ran "*) rest="$rest${line#ran }"$'\n' ;; esac
  done <"$RKT_RUNS"
  [ -z "$rest" ] || rest="$(printf '%s' "$rest" | LC_ALL=C sort)"$'\n'
  printf '%s' "$dry${rest//$'\n'/ }"
}
# The value of KEY that NAME's run noted. Usage: noted_by NAME KEY
noted_by() {
  local line
  [ -f "$RKT_NOTED/$1" ] || return 0
  while IFS= read -r line; do case "$line" in "$2="*) printf '%s' "${line#"$2="}" ;; esac; done <"$RKT_NOTED/$1"
}
# Each value of KEY the runs noted, one a line, once each, an empty one first.
# Usage: noted KEY
noted() {
  local file line none="" all=""
  for file in "$RKT_NOTED"/*; do
    [ -f "$file" ] || continue
    line="$(noted_by "${file##*/}" "$1")"
    if [ -z "$line" ]; then none=$'\n'; continue; fi
    case $'\n'"$all" in *$'\n'"$line"$'\n'*) ;; *) all="$all$line"$'\n' ;; esac
  done
  printf '%s' "$none$all"
}
# The places the process SHARD ran, as it was given them, sorted by their bytes, each
# followed by a space. Usage: ran_by SHARD
ran_by() {
  local places=() sorted
  read -r -a places <<<"$(noted_by "shard$1" locations)"
  [ "${#places[@]}" -gt 0 ] || return 0
  sorted="$(printf '%s\n' "${places[@]}" | LC_ALL=C sort)"
  printf '%s ' "${sorted//$'\n'/ }"
}
# The kept seconds of PLACE in the times FILE, spaced; nothing for a place not kept.
# Usage: kept FILE PLACE
kept() {
  local line tab=$'\t'
  [ -f "$1" ] || return 0
  while IFS= read -r line; do
    case "$line" in "$2$tab"*) line="${line#*"$tab"}"; echo "${line//$tab/ }" ;; esac
  done <"$1"
}
# FILE's kept times, all of them, from LINE..., a tab before each second.
# Usage: keep_times FILE LINE...
keep_times() {
  local line file="$1" tab=$'\t'
  shift
  mkdir -p "${file%/*}"
  for line in "$@"; do printf '%s\n' "${line// /$tab}"; done >"$file"
}
# Each process's TMPDIR is its own, under the real path of TMPDIR, only rks.XXXX/SHARD/
# longer, with no link in it. Usage: own_tmpdirs N
own_tmpdirs() {
  local i at
  for ((i = 0; i < $1; i++)); do
    at="$(noted_by "shard$i" tmpdir)"
    case "$at" in "$real_tmp"/rks.????/"$i"/) ;; *) echo "        shard $i's TMPDIR: $at" >&2; return 1 ;; esac
  done
}
# Whether FOLDER holds no run's folder. Usage: no_run_left [FOLDER]
no_run_left() {
  local run
  for run in "${1:-$TMPDIR}"/rks.*; do [ ! -e "$run" ] || return 1; done
}
nothing_built() { test ! -s "$RKT_CALLS" && test ! -s "$RKT_RUNS"; }
# The last run refused, saying TEXT, before anything built. Usage: refused TEXT
refused() { test "$rkt_status" = 2 && nothing_built && rkt_says "$1"; }
