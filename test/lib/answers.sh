# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034 # rkt_tmp is the spec's, rkt_status its to read
# A release, or a package, run with every program it asks started once: what each
# answered is kept (fixtures/in-shell/answers.pl), and given again when the same is
# asked of the same files. A release asks some 300 things, nearly all of them what the
# one before it asked. Beside lib/in-shell.sh, which does the file tools' own work
# with no program: source that, then this, and call rkt_answers_start.
#
# The script under test is still its own bash, running the script's own file, in the
# environment the case gives it, with its own pid and its bin/package its child. The
# functions stand in front of the same programs PATH finds, a case's stand-ins
# included. A form is answered only when everything it reads is known to be in the
# answer's key, so a case that changes a file, or ReleaseKit's own code, gets that
# change's answer and never an older one. Every other form starts its program.
# answers-spec holds that, and each answer to the real program's.
#
#   . "$here/lib/in-shell.sh"; . "$here/lib/answers.sh"
#   mkdir -p "$rkt_tmp/tmp"; rkt_in_shell_start; rkt_answers_start STORE
#   rkt_answered "$app" env RKT_VERIFY=refuse bin/release --dry-run
#
# RKT_ANSWERS_AGAIN=1 asks each kept answer of the real program as well, which the script
# is then given, and rkt_done fails on any difference, or on a file a program wrote that
# its form doesn't name. Nothing else finds a form that reads more than it says, so
# MAINTAINING.md says when it has to be run.
#
# What it can't do:
#   - Show what a program does the second time it is asked. A case about that, or
#     about the programs themselves, runs as it is, with rkt_run.
#   - Tell which of two stand-ins going at once wrote a line of their logs, or a file
#     they both may: nothing here starts two side by side.
#   - Give back its turn when it is killed partway through asking, so the next to ask
#     waits ten minutes, then fails. So a case that kills a script uses in-shell.sh alone.
#   - Keep an app that git tidies in the background: git's own answers are then another
#     repository's. rkt_answers_untidied turns that off.
#   - A wait under a second is cut short, `date -u` says one time for good, and a
#     signing's random word is always one word.
#   - fds 11 to 14 are its own, and 16 and 17 as it starts.

rkt_answers_lib="${BASH_SOURCE[0]}"
# Not empty while this shell has the turn, or waits for it.
rkt_turn=""

# Starts what keeps the answers, in STORE, a folder. Usage: rkt_answers_start STORE
rkt_answers_start() {
  local rkt_to="$rkt_tmp/answers-asked" rkt_from="$rkt_tmp/answers-said" rkt_tools
  # The stand-ins as helpers.sh writes them, the only ones whose reading is known.
  (
    # shellcheck disable=SC2329 # rkt_write_fakes calls it
    cat() { local rkt_text; IFS= read -r -d '' rkt_text || true; printf '%s' "$rkt_text"; }
    rkt_write_fakes "$rkt_tmp/answers-stand-ins"
  )
  mkfifo "$rkt_to" "$rkt_from" "$rkt_tmp/answers-turn"
  # A fifo's opening waits for its other end, for good where the spec is stopped first,
  # so each is held open both ways until both have opened theirs, as in-shell.sh's are.
  # It holds neither of the file tools' two, which end once no one does.
  {
    /usr/bin/perl "$rkt_root/test/fixtures/in-shell/answers.pl" "$1" "$rkt_tmp" "$rkt_tmp/answers-stand-ins" \
      <"$rkt_to" >"$rkt_from" 16>&- 17>&- 18>&- 19<&- &
    rkt_answers_pid="$!"
    exec 13>"$rkt_to" 14<"$rkt_from" 12<>"$rkt_tmp/answers-turn"
  } 16<>"$rkt_to" 17<>"$rkt_from"
  printf x >&12
  # git and make without the system's step that finds each in Xcode: two or three
  # programs for every one asked for.
  rkt_tools="$(xcode-select -p)/usr/bin"
  rkt_answers_given="$(printf 'rkt_xcode_tools=%q rkt_answers_pid=%q' "$rkt_tools" "$rkt_answers_pid")"
  eval "$rkt_answers_given"
  # What the script's own shell reads before the script.
  {
    printf '%s\n' "$rkt_in_shell_given" "$rkt_answers_given"
    printf 'rkt_in_shell_lib=%q rkt_in_shell_given=%q rkt_answers_lib=%q rkt_umask=%q\n' \
      "$rkt_in_shell_lib" "$rkt_in_shell_given" "$rkt_answers_lib" "$(builtin umask)"
    printf '. %q\n. %q\nrkt_in_shell_tools\nrkt_answers_tools\n' "$rkt_in_shell_lib" "$rkt_answers_lib"
  } >"$rkt_tmp/answers.given"
}

# How many kept answers were asked of the real programs again. Usage: rkt_answers_asked_again
rkt_answers_asked_again() {
  local rkt_n=0
  [ ! -f "$rkt_tmp/answers.again" ] || while IFS= read -r _; do rkt_n=$((rkt_n + 1)); done <"$rkt_tmp/answers.again"
  echo "$rkt_n"
}
# Under RKT_ANSWERS_AGAIN, whether every answer given was the real program's: shows each
# that wasn't, by its program and words. Nothing asked again proves nothing, so that is
# a no too. Usage: rkt_answers_same
rkt_answers_same() {
  if [ -s "$rkt_tmp/answers.wrong" ]; then
    while IFS= read -r rkt_line; do printf '        %s\n' "$rkt_line"; done <"$rkt_tmp/answers.wrong" >&2
    return 1
  fi
  [ -s "$rkt_tmp/answers.again" ] || { echo "        no kept answer was asked again" >&2; return 1; }
}

# Says in REPOSITORY's own settings that git never tidies it in the background, as a
# fetch or a push would have it do once it holds a hundred loose objects.
# Usage: rkt_answers_untidied REPOSITORY'S-GIT-FOLDER
rkt_answers_untidied() { printf '[maintenance]\n\tauto = false\n[gc]\n\tauto = 0\n' >>"$1/config"; }

# Runs COMMAND... in DIR as rkt_run does, its programs answered: a script of the app's,
# after any `env` with settings. Usage: rkt_answered DIR [env [-u NAME]... [NAME=VALUE]...] SCRIPT [ARG]...
rkt_answered() {
  local rkt_dir="$1"
  shift
  rkt_status=0
  (cd "$rkt_dir" && rkt_answered_exec "$@") >"$rkt_tmp/out" 2>&1 || rkt_status=$?
}
# Becomes that script.
rkt_answered_exec() {
  export TMPDIR="$rkt_tmp/tmp"
  while :; do
    case "${1:-}" in
      env) shift ;;
      -u) unset "$2"; shift 2 ;;
      [A-Za-z_]*=*) export "${1?}"; shift ;;
      *) break ;;
    esac
  done
  # For what find, env or make starts, as rkt_in_shell has it.
  case "$PATH" in "$rkt_tmp/own-rm:"*) ;; *) export PATH="$rkt_tmp/own-rm:$PATH" ;; esac
  # shellcheck disable=SC2016 # expanded by the script's own shell
  exec /bin/bash -c '. "$1"; shift; . "$0" "$@"' "$1" "$rkt_tmp/answers.given" "${@:2}"
}

# One caller at a time, whatever runs side by side: a turn is the one byte in a fifo.
# The limit only ends a wait for a turn that was lost: each holds it for one question,
# which it leaves behind when it is killed. Usage: rkt_answers_turn WORD...
rkt_answers_turn() {
  local rkt_token
  # A shell that wrote to what had ended would be killed, and take the turn with it.
  kill -0 "$rkt_answers_pid" 2>/dev/null || { echo "answers.sh: what keeps the answers ended" >&2; exit 70; }
  rkt_turn=1
  IFS= read -r -n 1 -t 600 -u 12 rkt_token || {
    echo "answers.sh: no turn came in ten minutes: a script was killed as it asked for: $(<"$rkt_tmp/answers.asking")" >&2
    exit 70
  }
  printf '%s\n' "$*" >|"$rkt_tmp/answers.asking"
}
rkt_answers_over() { printf x >&12; rkt_turn=""; }
rkt_answers_say() { local LC_ALL=C; printf '%s\0' "$@" >&13; }
# What is said back: an answer, or that the program has to run, and as which.
rkt_answers_hear() {
  local LC_ALL=C rkt_n rkt_piece
  rkt_parts_said=()
  IFS= read -r -d '' -u 14 rkt_said || { echo "answers.sh: what keeps the answers ended" >&2; exit 70; }
  case "$rkt_said" in
    have)
      IFS= read -r -d '' -u 14 rkt_ended
      IFS= read -r -d '' -u 14 rkt_n
      while [ "$rkt_n" -gt 0 ]; do
        IFS= read -r -d '' -u 14 rkt_piece
        rkt_parts_said+=("$rkt_piece")
        rkt_n=$((rkt_n - 1))
      done
      IFS= read -r -d '' -u 14 rkt_last
      IFS= read -r -d '' -u 14 rkt_err ;;
    run) IFS= read -r -d '' -u 14 rkt_id ;;
  esac
}
rkt_answers_input() {
  local LC_ALL=C rkt_piece=""
  rkt_in=()
  while IFS= read -r -d '' rkt_piece; do rkt_in+=("$rkt_piece"); done
  rkt_in+=("$rkt_piece")
}

# NAME's program as PATH finds it, into rkt_program, as type -P does but with no fork.
rkt_path_of() {
  local rkt_rest="$PATH:" rkt_at
  while [ -n "$rkt_rest" ]; do
    rkt_at="${rkt_rest%%:*}"
    rkt_rest="${rkt_rest#*:}"
    rkt_program="${rkt_at:-.}/$1"
    [ ! -f "$rkt_program" ] || [ ! -x "$rkt_program" ] || return 0
  done
  return 1
}

# Asks for NAME's answer, with the input it is given when INPUT is 1, or runs it, with
# this shell's own input otherwise: one that isn't said to read it is never answered as
# if it did. Usage: rkt_ask INPUT NAME [ARG]...
rkt_ask() {
  local IFS=$' \t\n' rkt_has="$1" rkt_name="$2" rkt_program rkt_n rkt_in=("") rkt_env=()
  local rkt_said="" rkt_ended=0 rkt_parts_said=() rkt_last="" rkt_err="" rkt_id="" rkt_word
  shift 2
  case "$rkt_name" in
    /*) rkt_program="$rkt_name" ;;
    *) rkt_path_of "$rkt_name" || { (exec "$rkt_name" "$@"); return; } ;;
  esac
  # A trap run as this shell asks would read past the answer it waits for.
  if [ -n "$rkt_turn$rkt_waits" ]; then
    echo "real $rkt_name $*" >>"$rkt_real_starts"
    (exec "$rkt_name" "$@")
    return
  fi
  [ "$rkt_has" = 0 ] || rkt_answers_input
  rkt_answers_turn "$rkt_name" "$@"
  # What is handed on goes through a file, which one asker writes at a time, the turn
  # its own: a $(...) would fork at every ask. A function handed on is a setting too,
  # which compgen doesn't name, here by a name that no setting can have.
  export -f >|"$rkt_tmp/answers.handed"
  rkt_word=""
  IFS= read -r -d '' rkt_word <"$rkt_tmp/answers.handed" || :
  rkt_env=("functions()=$rkt_word")
  compgen -e >|"$rkt_tmp/answers.handed"
  while IFS= read -r rkt_n; do rkt_env+=("$rkt_n=${!rkt_n-}"); done <"$rkt_tmp/answers.handed"
  rkt_answers_say "$((10 + ${#rkt_in[@]} + ${#rkt_env[@]} + $# - 1))" ask "$PWD" "$rkt_umask" "${rkt_name##*/}" "$rkt_program" "$rkt_has" \
    "$((${#rkt_in[@]} - 1))" "${rkt_in[@]}" "${#rkt_env[@]}" ${rkt_env[@]+"${rkt_env[@]}"} "$#" "$@"
  rkt_answers_hear
  rkt_answers_over
  if [ "$rkt_said" = have ]; then rkt_answers_give; return; fi
  echo "$rkt_said $rkt_name $*" >>"$rkt_real_starts"
  rkt_word="$rkt_name"
  # Asked again, it is started as the script would.
  case "${RKT_ANSWERS_AGAIN:-}$rkt_program" in /usr/bin/git | /usr/bin/make | "$rkt_tmp"/fakebin/git) rkt_word="$rkt_xcode_tools/$rkt_name" ;; esac
  if [ "$rkt_said" = real ]; then
    if [ "$rkt_has" = 0 ]; then (exec "$rkt_word" "$@"); return; fi
    rkt_answers_feed | (exec "$rkt_word" "$@")
    return
  fi
  (exec "$rkt_word" "$@") <"$rkt_tmp/answers.$rkt_id.in" >"$rkt_tmp/answers.$rkt_id.out" 2>"$rkt_tmp/answers.$rkt_id.err" \
    || rkt_ended=$?
  rkt_answers_turn "$rkt_name" "$@"
  rkt_answers_say 3 ran "$rkt_id" "$rkt_ended"
  rkt_answers_hear
  rkt_answers_over
  rkt_answers_give
}
rkt_answers_give() {
  [ "${#rkt_parts_said[@]}" = 0 ] || printf '%s\0' "${rkt_parts_said[@]}" || :
  [ -z "$rkt_last" ] || printf '%s' "$rkt_last" || :
  [ -z "$rkt_err" ] || printf '%s' "$rkt_err" >&2 || :
  return "$rkt_ended"
}
rkt_answers_feed() {
  local rkt_n
  for ((rkt_n = 0; rkt_n < ${#rkt_in[@]} - 1; rkt_n++)); do printf '%s\0' "${rkt_in[rkt_n]}"; done
  printf '%s' "${rkt_in[${#rkt_in[@]} - 1]}"
}

# Whether NAME, a filter given these words, reads its input: it names no file. A word it
# can't place is taken for a file, so that no script's input is read for a program that
# wouldn't read it. Usage: rkt_reads_input NAME [ARG]...
rkt_reads_input() {
  local rkt_name="$1" rkt_script=1
  shift
  case "$rkt_name" in sort | cut | head | tail | cat) rkt_script=0 ;; esac
  while [ $# -gt 0 ]; do
    case "$rkt_name $1" in
      "$rkt_name --") shift; break ;;
      # The pattern, or the script, so that the first other word is a file.
      "grep -e" | "grep -f" | "sed -e" | "sed -f" | "awk -f") rkt_script=0; shift 2 || return 1 ;;
      "awk -F" | "awk -v" | "sort -t" | "sort -k" | "cut -d" | "cut -f" | "cut -c" | "head -n" | "tail -n" | "head -c" | "tail -c" \
        | "grep -m" | "grep -A" | "grep -B" | "grep -C" | "sed -i") shift 2 || return 1 ;;
      "$rkt_name -"?*) shift ;;
      *) [ "$rkt_script" = 1 ] || return 1
        rkt_script=0
        shift ;;
    esac
  done
  [ $# -le "$rkt_script" ]
}
rkt_filter() {
  if rkt_reads_input "$@"; then rkt_ask 1 "$@"; else rkt_ask 0 "$@"; fi
}

# The functions themselves, after rkt_in_shell_tools', some of which they replace: one for
# each program that a form of answers.pl's names, and no more.
# shellcheck disable=SC2329 # called by the script under test
rkt_answers_tools() {
  local rkt_t
  # The file tools' one helper takes turns too, and a real tool it asks for is started
  # once the turn is over, since that one may be long.
  rkt_t="$(declare -f rkt_tool)"
  eval "rkt_tool_alone ${rkt_t#rkt_tool }"
  rkt_t="$(declare -f rkt_real)"
  eval "rkt_real_alone ${rkt_t#rkt_real }"
  rkt_real() { if [ -n "${rkt_asks_tool:-}" ]; then rkt_wants_real=1; else rkt_real_alone "$@"; fi; }
  rkt_tool() {
    local rkt_done=0 rkt_asks_tool="" rkt_wants_real=""
    if [ -n "$rkt_turn$rkt_waits" ]; then rkt_real_alone "$@"; return; fi
    rkt_answers_turn "$@"
    rkt_asks_tool=1
    rkt_tool_alone "$@" || rkt_done=$?
    rkt_asks_tool=""
    rkt_answers_over
    if [ -n "$rkt_wants_real" ]; then rkt_real_alone "$@"; return; fi
    return "$rkt_done"
  }
  # None of these reads its input in a form that is answered, whatever a word of it says:
  # `codesign --sign - FILE` in a `while read` loop would take the rest of the loop's.
  for rkt_t in git make bash env gh codesign otool lipo vtool sw_vers xcode-select swift xcrun find \
      realpath readlink sleep mktemp date /usr/libexec/PlistBuddy /usr/bin/openssl /usr/bin/tar; do
    eval "$rkt_t() { rkt_ask 0 $rkt_t \"\$@\"; }"
  done
  for rkt_t in awk sed grep sort cut head tail cat; do
    eval "$rkt_t() { rkt_filter $rkt_t \"\$@\"; }"
  done
  tr() { rkt_ask 1 tr "$@"; }
  # A signing starts the stand-in by the path it found it at, never by its name.
  security() { if [ "${1:-}" = -i ]; then rkt_ask 1 security "$@"; else rkt_ask 0 security "$@"; fi; }
  rkt_t="$(builtin type -P security)" || rkt_t=""
  case "$rkt_t" in
    "$rkt_tmp"/*) eval "$rkt_t() { if [ \"\${1:-}\" = -i ]; then rkt_ask 1 $rkt_t \"\$@\"; else rkt_ask 0 $rkt_t \"\$@\"; fi; }" ;;
  esac
  stat() { case "$*" in "-f %Lp "*) rkt_tool stat "$@" ;; *) rkt_ask 0 stat "$@" ;; esac; }
  # A clone holds the bytes a copy does.
  cp() { [ "${1:-}" != -c ] || shift; rkt_tool cp "$@"; }
  # A program's bytes would take bash a byte at a time to read: it is told which file
  # the redirection names instead, from the command's own words.
  shasum() {
    local rkt_c=""
    IFS= read -r -d '' -u 11 rkt_c || true
    case "$#$rkt_c" in
      2*"shasum -a 256 < "*) eval "rkt_c=${rkt_c#*"shasum -a 256 < "}"; rkt_ask 0 shasum -a 256 "<$rkt_c" ;;
      2*) rkt_ask 1 shasum "$@" ;;
      *) rkt_tool shasum "$@" ;;
    esac
  } 11<<<"$BASH_COMMAND"
  # A function has no path, and the kit asks for one.
  command() {
    case "${1:-}" in
      -v) builtin type -P "$2" || { case "$(builtin type -t "$2")" in builtin | keyword) echo "$2" ;; *) return 1 ;; esac; } ;;
      *) case "$(builtin type -t "$1")" in builtin | keyword) builtin command "$@" ;; *) (exec "$@") ;; esac ;;
    esac
  }
  # The app's bin/package, a bash of its own and this one's child, as it is.
  rkt_t="$(pwd)"
  while :; do case "$rkt_t" in *//*) rkt_t="${rkt_t%%//*}/${rkt_t#*//}" ;; *) break ;; esac; done
  eval "$rkt_t/bin/package() { (rkt_answered_exec \"$rkt_t/bin/package\" \"\$@\"); }"
}
