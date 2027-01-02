# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034 # rkt_tmp is the spec's, rkt_status its to read
# shellcheck disable=SC2016,SC2119,SC2120,SC2329 # other tools' texts, and functions the script under test calls
# Signing code run in a fork of the spec's own shell, made like a new one, with
# op, security and codesign as functions and the small tools signing calls
# answered in bash: a signing that would start some forty programs starts none,
# or one where it asks op. Starting one is what a spec's time goes on.
#
# A spec sources this and calls rkt_half_shell, makes rkt_tmp, sources
# helpers.sh and in-shell.sh (whose file tools these use), calls
# rkt_in_fork_start, then rkt_fork for each case. Its two halves are each
# a bash of their own kind (rkt_half_shell), so a case is read, traced and
# ended by the bash it names. What only a bash started anew shows, as what it
# hands on in its environment, or a signal to a whole process group, keeps a
# case that starts one.
#
# Each tool knows the forms the kit's scripts and the specs use, and starts the
# real one for any other. in-fork-spec holds each form to the real tool.

# For a spec rkt_halves splits: its system half under /bin/bash itself, where
# rkt_halves starts both under the bash `env` finds. Sets rkt_bash, its label.
# Called before rkt_tmp is made: exec runs no EXIT trap, which would leave it.
# Usage: rkt_half_shell "$0"
rkt_half_shell() {
  [ "${RKT_HALF:-}" != system ] || [ "$BASH" -ef /bin/bash ] || exec /bin/bash "$1"
  rkt_bash="bash ${BASH_VERSINFO[0]}"
}

# The tools as functions of this shell, and of every fork of it. What writes or
# removes is in-shell.sh's, which does so in the spec's own folder alone, so
# TMPDIR is there from then on. BASH_ENV's file, which every bash started loads
# first, could put a real op ahead of a stand-in, so it is unset.
# Usage: rkt_in_fork_start
rkt_in_fork_start() {
  unset BASH_ENV
  rkt_fork_dir=""
  rkt_fork_own="$(cd -P "$rkt_tmp" && pwd -P)"
  rkt_in_shell_start
  rkt_in_fork_tools
  mkdir -p "$rkt_tmp/tmp" "$rkt_tmp/ls-said" "$rkt_tmp/logs"
  : >"$rkt_tmp/logs/refused"
  export TMPDIR="$rkt_tmp/tmp"
}
# Whether the program PATH is a file of the spec's own, by where its folder
# really is; never a link, which may lead to this machine's.
# Usage: rkt_fork_ours PATH
rkt_fork_ours() {
  local rkt_d
  [ ! -L "$1" ] && rkt_d="$(cd -P "${1%/*}" 2>/dev/null && pwd -P)" && [[ "$1" == /* && "$rkt_d/" == "$rkt_fork_own"/* ]]
}

# DIR's op, security and codesign (rkt_fakes) as functions too, each from its
# own file's text, so there is one stand-in of each. codesign signs nothing: it
# says what the real one says of a file already signed. What else it would hand
# the real one goes through rkt_fork_codesign.
# Usage: rkt_fork_fakes DIR
rkt_fork_fakes() {
  local rkt_f rkt_text rkt_signs='exec /usr/bin/codesign "${args[@]}" ;;' rkt_path=/usr/bin/codesign
  rkt_fork_dir="$1"
  for rkt_f in op security codesign; do
    rkt_text="$(<"$1/$rkt_f")"
    case "$rkt_f" in
      security) rkt_text="${rkt_text//\"\$0\"/security}" ;;
      codesign)
        [[ "$rkt_text" == *"$rkt_signs"* ]] || { echo "in-fork.sh: no line of codesign's stand-in signs" >&2; return 1; }
        rkt_text="${rkt_text%%"$rkt_signs"*}echo \"\${args[\${#args[@]}-1]}: replacing existing signature\" >&2; exit 0 ;;${rkt_text#*"$rkt_signs"}"
        rkt_text="${rkt_text//"exec $rkt_path"/rkt_fork_codesign}"
        rkt_text="${rkt_text//"$rkt_path"/rkt_fork_codesign}"
        ;;
    esac
    eval "$rkt_f() ( set +eu +o pipefail
$rkt_text
)"
  done
}

# Runs COMMAND, `.` and a script or a function named rkt_…, in a fork of this
# shell, in DIR, each NAME=VALUE exported to it (after -i, nothing else is) and
# each -u NAME unset, its stdin empty, what it says in $rkt_tmp/out; sets
# rkt_status. The fork
# starts as a new bash does: none of the spec's variables or functions, no shell
# option, no trap. SHELLOPTS=xtrace turns tracing on. op, security and codesign
# are functions where PATH reaches rkt_fork_fakes' own, a case's own where it
# reaches one in rkt_tmp, and never this machine's, by name or by its usual path,
# but for codesign ad hoc, by name: one it would have run is refused with 70, and
# is a failure of the spec's whatever the script made of it (rkt_fork_refusing).
# Not seen: a full path handed to command, exec, env or another program. Any
# other tool a case puts on PATH there is the one it gets, no function.
# In an if, a || or a &&, bash ignores set -e in all this would run, whatever the
# script says, so it runs nothing there and ends 70.
# The spec says it waits (rkt_waits) from before the fork is made: a spec stopped
# alone runs its EXIT trap while the fork runs on, and one answer is for one of them.
# Usage: rkt_fork DIR [-i] [NAME=VALUE | -u NAME]... -- COMMAND [ARG]...
rkt_fork() {
  local rkt_errexit=""
  case "$-" in *e*) rkt_errexit=1 ;; esac
  set +e
  rkt_waits=1
  (rkt_waits=""; rkt_fork_as_new "$@") >"$rkt_tmp/out" 2>&1 </dev/null
  rkt_status=$?
  rkt_waits=""
  rkt_fork_counts
  [ -z "$rkt_errexit" ] || set -e
}
# As rkt_fork, for a case that expects a refusal: a failure where there is none.
rkt_fork_refusing() {
  local rkt_refusing=1
  rkt_fork "$@"
}
# As rkt_fork, but stdout apart, in $rkt_tmp/stdout, and stderr in $rkt_tmp/out.
rkt_fork_apart() {
  local rkt_errexit=""
  case "$-" in *e*) rkt_errexit=1 ;; esac
  set +e
  rkt_waits=1
  (rkt_waits=""; rkt_fork_as_new "$@") >"$rkt_tmp/stdout" 2>"$rkt_tmp/out" </dev/null
  rkt_status=$?
  rkt_waits=""
  rkt_fork_counts
  [ -z "$rkt_errexit" ] || set -e
}
# Counts the last fork's refusals, kept in a file since a script may drop both
# what a refusal says and its status. Emptied only here, so one that came after
# its fork had ended is the next one's.
rkt_fork_counts() {
  local rkt_why="" rkt_refused
  rkt_refused="$(<"$rkt_tmp/logs/refused")" || rkt_why="the list of refusals can't be read"
  : >"$rkt_tmp/logs/refused"
  if [ -n "$rkt_refused" ] && [ -z "${rkt_refusing:-}" ]; then
    rkt_why="a case would have run this machine's own ${rkt_refused//$'\n'/, }"
  elif [ -z "$rkt_refused" ] && [ -n "${rkt_refusing:-}" ]; then
    rkt_why="a case that expects a refusal had none"
  fi
  [ -n "$rkt_why" ] || return 0
  rkt_failed=$((rkt_failed + 1))
  echo "  FAIL  $rkt_why" >&2
}
rkt_fork_as_new() {
  local rkt_n rkt_i rkt_exported rkt_traced="" rkt_found
  set +eu +o pipefail
  # Bash 5 shows a fork the traps of the shell it left until it sets one.
  trap - EXIT
  (set -e; false; :)
  [ $? = 1 ] || { echo "rkt_fork: called where bash ignores set -e" >&2; exit 70; }
  cd "$1" || exit 70
  shift
  if [ "$1" = -i ]; then
    shift
    for rkt_n in $(compgen -e); do [ "$rkt_n" = PWD ] || unset "$rkt_n"; done
  fi
  rkt_exported=" $(compgen -e | while IFS= read -r rkt_n; do printf '%s ' "$rkt_n"; done)"
  for rkt_n in $(compgen -v); do
    case "$rkt_n" in
      rkt_*) ;;
      [[:lower:]]* | RK*)
        # A name local to the function that called comes off a layer at a time.
        [[ "$rkt_exported" == *" $rkt_n "* ]] || for rkt_i in 1 2 3; do unset "$rkt_n"; done ;;
    esac
  done
  for rkt_n in $(compgen -A function); do
    case "$rkt_n" in
      rkt_* | */*) ;;
      *) [[ "$rkt_fork_keeps" == *" $rkt_n "* ]] || unset -f "$rkt_n" ;;
    esac
  done
  while [ "$1" != -- ]; do
    case "$1" in
      SHELLOPTS=xtrace) rkt_traced=1 ;;
      -u) unset "$2"; shift ;;
      *) export "${1?}" ;;
    esac
    shift
  done
  shift
  # MEASURED (bash 5.3): with no language set, a bash with gettext asks macOS for
  # one as it words an error, which ends a fork of a shell (SIGSEGV).
  [ -n "${LC_ALL:-}${LANG:-}" ] || export LANG=en_US.UTF-8
  rkt_fork_finds_own
  for rkt_n in /usr/bin/security /usr/bin/codesign /usr/local/bin/op /opt/homebrew/bin/op; do
    eval "$rkt_n() { rkt_fork_refuses ${rkt_n##*/}; }"
  done
  for rkt_n in op security codesign; do
    rkt_fork_finds "$rkt_n"
    if [ -n "$rkt_fork_dir" ] && [ "$rkt_found" -ef "$rkt_fork_dir/$rkt_n" ]; then
      :
    elif [ -z "$rkt_found" ] || rkt_fork_ours "$rkt_found"; then
      unset -f "$rkt_n"
      continue
    elif [ "$rkt_n" = codesign ]; then
      codesign() { rkt_fork_codesign "$@"; }
    else
      eval "$rkt_n() { rkt_fork_refuses $rkt_n; }"
    fi
    # A signing finds security's path, then calls it by that.
    if [ "$rkt_n" = security ]; then
      eval "$rkt_found() { security \"\$@\"; }"
      # bash names no function by a path with a blank in it.
      [ "$(type -t "$rkt_found")" = function ] || { echo "rkt_fork: no function can stand in for $rkt_found" >&2; exit 70; }
    fi
  done
  [ -z "$rkt_traced" ] || set -x
  "$@"
}
# This machine's own op or security, or a codesign with an identity, is never run.
rkt_fork_refuses() {
  echo "$1" >>"$rkt_tmp/logs/refused"
  echo "in-fork.sh: the case would have run this machine's own $1" >&2
  return 70
}
# This machine's codesign, ad hoc or not signing at all.
rkt_fork_codesign() {
  rkt_adhoc_only "$@" || { rkt_fork_refuses codesign; return; }
  rkt_real /usr/bin/codesign "$@"
}
# Each tool that is a file in one of PATH's folders in rkt_tmp, no function.
rkt_fork_finds_own() {
  local IFS=: rkt_d rkt_f
  for rkt_d in $PATH; do
    # own-rm is in-shell.sh's, whose rm the function is.
    case "$rkt_d" in "$rkt_tmp/own-rm") continue ;; "$rkt_tmp"/*) ;; *) continue ;; esac
    for rkt_f in "$rkt_d"/*; do
      case "${rkt_f##*/}" in
        op | security | codesign) ;;
        *) [[ "$rkt_fork_keeps" != *" ${rkt_f##*/} "* ]] || unset -f "${rkt_f##*/}" ;;
      esac
    done
  done
}
# The file PATH has for TOOL first, or nothing, in rkt_found.
rkt_fork_finds() {
  local IFS=: rkt_d
  rkt_found=""
  for rkt_d in $PATH; do
    if [ -f "$rkt_d/$1" ] && [ -x "$rkt_d/$1" ]; then rkt_found="$rkt_d/$1"; return 0; fi
  done
}

# FILE's text, or stdin's without one, into rkt_text; 1 for a file that can't be
# read, or once the text holds a NUL, which bash can't keep.
rkt_fork_read() {
  local LC_ALL=C
  rkt_text=""
  if [ $# -gt 0 ]; then
    [ -f "$1" ] && [ -r "$1" ] || return 1
    if IFS= read -r -d '' rkt_text <"$1"; then return 1; fi
  elif IFS= read -r -d '' rkt_text; then
    return 1
  fi
}
# The basic regular expression $1 as a glob that matches the same lines, in
# rkt_glob; 1 for one that holds more than letters as they are, ., .* and the
# two anchors. Usage: rkt_fork_glob PATTERN
rkt_fork_glob() {
  local LC_ALL=C rkt_p="$1" rkt_i rkt_c rkt_end='*'
  rkt_glob='*'
  case "$rkt_p" in ^*) rkt_glob="" rkt_p="${rkt_p#^}" ;; esac
  case "$rkt_p" in *\\\$) ;; *\$) rkt_end="" rkt_p="${rkt_p%\$}" ;; esac
  for ((rkt_i = 0; rkt_i < ${#rkt_p}; rkt_i++)); do
    rkt_c="${rkt_p:rkt_i:1}"
    case "$rkt_c" in
      \\)
        rkt_i=$((rkt_i + 1))
        [ "${rkt_p:rkt_i:1}" = . ] || return 1
        rkt_glob="$rkt_glob\\." ;;
      .) if [ "${rkt_p:rkt_i+1:1}" = '*' ]; then rkt_glob="$rkt_glob*"; rkt_i=$((rkt_i + 1)); else rkt_glob="$rkt_glob?"; fi ;;
      [[:alnum:]] | ' ' | [-_/:,=@%\'\"]) rkt_glob="$rkt_glob\\$rkt_c" ;;
      *) return 1 ;;
    esac
  done
  rkt_glob="$rkt_glob$rkt_end"
}

# What a fork keeps of the spec's functions, beside those named rkt_…
rkt_fork_keeps=" mv rm mkdir rmdir ln cp chmod cmp install mktemp tar shasum plutil stat umask id uname sw_vers basename \
op security codesign cat head tail grep sed awk tr cut wc seq ls dirname date sleep ditto readlink find "

rkt_in_fork_tools() {
  # A NUL ends each piece read but the last.
  cat() {
    local LC_ALL=C rkt_t=""
    if [ $# = 0 ]; then
      while IFS= read -r -d '' rkt_t; do printf '%s\0' "$rkt_t"; done
      printf '%s' "$rkt_t"
    elif [ $# = 1 ] && [ "${1#-}" = "$1" ] && [ -f "$1" ] && [ -r "$1" ]; then
      cat <"$1"
    else
      rkt_real cat "$@"
    fi
  }
  wc() {
    local LC_ALL=C rkt_t="" rkt_n=0
    case "$*" in
      -c)
        while IFS= read -r -d '' rkt_t; do rkt_n=$((rkt_n + ${#rkt_t} + 1)); done
        printf '%8d\n' $((rkt_n + ${#rkt_t})) ;;
      -l)
        while IFS= read -r rkt_t; do rkt_n=$((rkt_n + 1)); done
        printf '%8d\n' "$rkt_n" ;;
      *) rkt_real wc "$@" ;;
    esac
  }
  head() {
    local LC_ALL=C rkt_l="" rkt_n=""
    case "${1:-}" in
      -[1-9]) rkt_n="${1#-}" ;;
      -n) case "${2:-}" in [1-9]) rkt_n="$2"; shift ;; esac ;;
    esac
    if [ -z "$rkt_n" ] || [ $# -gt 2 ] || { [ $# = 2 ] && [ ! -f "$2" ]; }; then rkt_real head "$@"; return; fi
    [ $# = 1 ] || { head "-$rkt_n" <"$2"; return; }
    while [ "$rkt_n" -gt 0 ]; do
      if ! IFS= read -r rkt_l; then printf '%s' "$rkt_l"; break; fi
      printf '%s\n' "$rkt_l"
      rkt_n=$((rkt_n - 1))
    done
    rkt_drain
  }
  tail() {
    local LC_ALL=C rkt_text rkt_t
    case "$#$1 ${2:-}" in
      "1-1 ") shift ;;
      2-1\ *) shift ;;
      "2-n 1" | 3-n\ 1) shift 2 ;;
      *) rkt_real tail "$@"; return ;;
    esac
    if ! rkt_fork_read "$@"; then
      # Only a file is asked for again; what stdin held before a NUL is spent.
      [ $# = 0 ] || { rkt_real tail -n 1 "$@"; return; }
      echo "in-fork.sh: tail given a NUL" >&2
      return 70
    fi
    rkt_t="${rkt_text%$'\n'}"
    printf '%s' "${rkt_t##*$'\n'}${rkt_text#"$rkt_t"}"
  }
  grep() {
    local rkt_text="" rkt_took="" rkt_s=0
    rkt_fork_grep "$@" || rkt_s=$?
    [ "$rkt_s" = 70 ] || return "$rkt_s"
    # Not down a pipe: a grep -q leaves at its match, and the writer's failure would count.
    if [ -n "$rkt_took" ]; then rkt_real grep "$@" < <(printf '%s' "$rkt_text"); else rkt_real grep "$@"; fi
  }
  # The one form signing uses: it drops what security -i adds to a failure.
  sed() {
    local rkt_n='' rkt_l
    case "$#$1" in
      '1/^'[a-z]*': returned -\{0,1\}[0-9][0-9]*$/d')
        rkt_n="${1#/^}"
        rkt_n="${rkt_n%%:*}"
        case "$rkt_n" in *[!a-z-]*) rkt_real sed "$@"; return ;; esac ;;
      *) rkt_real sed "$@"; return ;;
    esac
    local LC_ALL=C rkt_ends="^$rkt_n: returned -?[0-9]+\$"
    while IFS= read -r rkt_l; do
      [[ "$rkt_l" =~ $rkt_ends ]] || printf '%s\n' "$rkt_l"
    done
    [ -z "$rkt_l" ] || [[ "$rkt_l" =~ $rkt_ends ]] || printf '%s' "$rkt_l"
  }
  # Signing's search for the pinned identity in what security found.
  awk() {
    local rkt_text rkt_l rkt_one rkt_two rkt_hit=1 rkt_number='^[0-9]+\)$'
    if [ "$#$1 ${3:-}" != '3-v $1 ~ /^[0-9]+\)$/ && toupper($2) == pin { hit = 1 } END { exit !hit }' ] || [ "${2#pin=}" = "$2" ]; then
      rkt_real awk "$@"
      return
    fi
    if ! rkt_fork_read || ! rkt_fork_plain "$rkt_text$2" || [[ "$rkt_text" =~ [0-9]\)[[:space:]]+[0-9A-Z]*[a-z] ]]; then
      printf '%s' "$rkt_text" | rkt_real awk "$@"
      return
    fi
    while read -r rkt_one rkt_two _; do
      if [[ "$rkt_one" =~ $rkt_number ]] && [ "$rkt_two" = "${2#pin=}" ]; then rkt_hit=0; fi
    done <<<"$rkt_text"
    return "$rkt_hit"
  }
  tr() {
    local LC_ALL=C rkt_t="" rkt_more=1
    case "$*" in
      '-d '[\ :] | '-d \n' | '\n  ' | '[:lower:] [:upper:]' | 'a-f A-F') ;;
      *) rkt_real tr "$@"; return ;;
    esac
    while [ -n "$rkt_more" ]; do
      IFS= read -r -d '' rkt_t || rkt_more=""
      case "$*" in
        '-d \n') rkt_t="${rkt_t//$'\n'/}" ;;
        '-d '*) rkt_t="${rkt_t//"$2"/}" ;;
        '\n  ') rkt_t="${rkt_t//$'\n'/ }" ;;
        *) rkt_fork_upper "$rkt_t" "$1" ;;
      esac
      printf '%s' "$rkt_t"
      [ -z "$rkt_more" ] || printf '\0'
    done
  }
  cut() {
    local LC_ALL=C rkt_d=$'\t' rkt_l rkt_n rkt_all rkt_i rkt_more=1
    case "$#$*" in
      2-d?\ -f[1-9]) rkt_d="${1#-d}" rkt_n="${2#-f}" rkt_all="" ;;
      1-f2-) rkt_n=2 rkt_all=1 ;;
      *) rkt_real cut "$@"; return ;;
    esac
    while [ -n "$rkt_more" ]; do
      IFS= read -r rkt_l || rkt_more=""
      [ -n "$rkt_l$rkt_more" ] || break
      # A last line with no line break gets one only where there was a place to cut.
      if [[ "$rkt_l" == *"$rkt_d"* ]]; then
        rkt_l="$rkt_l$rkt_d"
        for ((rkt_i = 1; rkt_i < rkt_n; rkt_i++)); do rkt_l="${rkt_l#*"$rkt_d"}"; done
        if [ -n "$rkt_all" ]; then rkt_l="${rkt_l%"$rkt_d"}"; else rkt_l="${rkt_l%%"$rkt_d"*}"; fi
        printf '%s\n' "$rkt_l"
      else
        printf '%s' "$rkt_l${rkt_more:+$'\n'}"
      fi
    done
  }
  seq() {
    local rkt_n=1
    case "$#$1" in 1[1-9] | 1[1-9]*[0-9]) ;; *) rkt_real seq "$@"; return ;; esac
    while [ "$rkt_n" -le "$1" ]; do echo "$rkt_n"; rkt_n=$((rkt_n + 1)); done
  }
  # The mode and the owner of a file and of each folder above it, which the
  # loaders of an installed source read: the real one's own line, asked for once
  # for each path and mode, so the size and the time in it may be an earlier look's.
  ls() {
    local rkt_m rkt_k
    case "$#${1:-} ${2:-}" in
      "3-lnLd --" | "3-lnd --" | "3-lLd --" | "3-ld --") ;;
      *) rkt_real ls "$@"; return ;;
    esac
    if [[ "$3" != /* || -L "$3" || ! -e "$3" ]] || ! rkt_m="$(stat -f %Lp "$3")"; then rkt_real ls "$@"; return; fi
    [ ! -k "$3" ] || rkt_m="t$rkt_m"
    rkt_k="$1$rkt_m${3//\//|}"
    [ "${#rkt_k}" -lt 250 ] || { rkt_real ls "$@"; return; }
    [ -s "$rkt_tmp/ls-said/$rkt_k" ] || rkt_real ls "$@" >"$rkt_tmp/ls-said/$rkt_k"
    cat "$rkt_tmp/ls-said/$rkt_k"
  }
  id() { if [ "$*" = -u ]; then echo "$EUID"; elif [ "$*" = -un ]; then echo "$rkt_id"; else rkt_real id "$@"; fi; }
  dirname() {
    local rkt_p="${1:-}"
    case "$#$rkt_p" in
      1-* | 1 | 1*/ | [!1]*) rkt_real dirname "$@"; return ;;
      1*/*) ;;
      *) echo .; return ;;
    esac
    rkt_p="${rkt_p%/*}"
    while [ "${rkt_p%/}" != "$rkt_p" ]; do rkt_p="${rkt_p%/}"; done
    printf '%s\n' "${rkt_p:-/}"
  }
  # A made-up clock where RKT_CLOCK is a file, which holds its seconds: a pause
  # moves it on by its whole seconds, "sleep N" noted in RKT_TIMELINE, so a case
  # neither waits nor reads how long a busy machine took. Without one, time is
  # real, counted from this shell's start.
  date() {
    [ "$*" = +%s ] || { rkt_tool date "$@"; return; }
    [ -z "${RKT_DATE_FAILS:-}" ] || return 1
    if [ -n "${RKT_CLOCK:-}" ]; then echo "$(<"$RKT_CLOCK")"; else echo "$SECONDS"; fi
  }
  sleep() {
    local rkt_whole="${1%%.*}"
    if [ -n "${RKT_CLOCK:-}" ]; then
      echo "sleep $1" >>"${RKT_TIMELINE:-/dev/null}"
      echo $(($(<"$RKT_CLOCK") + 10#0$rkt_whole)) >"$RKT_CLOCK"
    elif [ "$*" != 0 ]; then
      rkt_real sleep "$@"
    fi
  }
  /usr/bin/openssl() {
    local rkt_n
    case "$#$*" in '3rand -hex '[1-9] | '3rand -hex '[1-9][0-9]) ;; *) rkt_real /usr/bin/openssl "$@"; return ;; esac
    for ((rkt_n = 0; rkt_n < $3; rkt_n++)); do printf '%02x' $((RANDOM % 256)); done
    echo
  }
}

# $1 in capitals into the caller's rkt_t, where $2 is a-f only those letters.
rkt_fork_upper() {
  local rkt_i rkt_c rkt_b=abcdefghijklmnopqrstuvwxyz rkt_u=ABCDEFGHIJKLMNOPQRSTUVWXYZ
  [ "$2" != a-f ] || rkt_b=abcdef
  rkt_t=""
  for ((rkt_i = 0; rkt_i < ${#1}; rkt_i++)); do
    rkt_c="${1:rkt_i:1}"
    case "$rkt_b" in *"$rkt_c"*) rkt_c="${rkt_b%%"$rkt_c"*}"; rkt_c="${rkt_u:${#rkt_c}:1}" ;; esac
    rkt_t="$rkt_t$rkt_c"
  done
}

# grep's answer, or 70 when it isn't sure: the caller then asks the real one,
# handing it what was read of stdin, rkt_text, where rkt_took says it was.
# Usage: rkt_fork_grep ARGUMENT-OF-GREP'S...
rkt_fork_grep() {
  local LC_ALL=C rkt_o="" rkt_l rkt_glob="" rkt_n=0 rkt_hit rkt_p rkt_t=""
  while :; do
    case "${1:-}" in
      --) shift; break ;;
      -[cqxFv] | -[cqxFv][cqxFv] | -[cqxFv][cqxFv][cqxFv]) rkt_o="$rkt_o${1#-}"; shift ;;
      -*) return 70 ;;
      *) break ;;
    esac
  done
  [ $# = 1 ] || [ $# = 2 ] || return 70
  rkt_p="$1"
  case "$rkt_p" in *$'\n'*) return 70 ;; esac
  if [[ "$rkt_o" != *F* ]]; then
    if [[ "$rkt_o" == *x* ]]; then rkt_p="${rkt_p#^}"; rkt_p="^${rkt_p%\$}\$"; fi
    rkt_fork_glob "$rkt_p" || return 70
  fi
  if [ $# = 2 ]; then
    rkt_fork_read "$2" || return 70
    rkt_t="$rkt_text"
  else
    rkt_took=1
    rkt_fork_read || { echo "in-fork.sh: grep given a NUL" >&2; return 2; }
    rkt_t="$rkt_text"
  fi
  # Where ? stands for a byte here and a character there, it isn't sure.
  if [[ "$rkt_glob" == *'?'* ]] && ! rkt_fork_plain "$rkt_t"; then return 70; fi
  if [ -n "$rkt_t" ]; then
    while IFS= read -r rkt_l; do
      rkt_hit=""
      # shellcheck disable=SC2053 # rkt_glob is one
      case "$rkt_o" in
        *F*x* | *x*F*) [ "$rkt_l" != "$rkt_p" ] || rkt_hit=1 ;;
        *F*) [[ "$rkt_l" != *"$rkt_p"* ]] || rkt_hit=1 ;;
        *) [[ "$rkt_l" != $rkt_glob ]] || rkt_hit=1 ;;
      esac
      if [[ "$rkt_o" == *v* ]]; then if [ -n "$rkt_hit" ]; then rkt_hit=""; else rkt_hit=1; fi; fi
      [ -n "$rkt_hit" ] || continue
      rkt_n=$((rkt_n + 1))
      [[ "$rkt_o" == *[cq]* ]] || printf '%s\n' "$rkt_l"
    done <<<"${rkt_t%$'\n'}"
  fi
  [[ "$rkt_o" == *q* || "$rkt_o" != *c* ]] || echo "$rkt_n"
  [ "$rkt_n" -gt 0 ]
}
# Whether TEXT holds no byte past ~. Usage: rkt_fork_plain TEXT
rkt_fork_plain() {
  local LC_ALL=C
  [[ "$1" != *[!$'\t'-~]* ]]
}
