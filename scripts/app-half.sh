# shellcheck shell=bash
# How a script of an app's, bash, runs a command of ReleaseKit's own program: this
# very shell, which has the app's settings and its rk_ functions, starts the
# program and then runs each hook the program asks for, until the program says how
# the whole ends (Sources/ReleaseTools/AppHalf.swift is the other side). So what
# one hook sets the next one sees, and a hook has the terminal.
#
# Words go each way ended by a NUL, a count before them. Descriptors 180 to 188
# are its own, and 3 is the script's own output, as rk_say writes it. Every name
# here starts rkah_.
#
# After program.sh. Usage: rk_app_half WHO KIT COMMAND WORD...
rk_app_half() {
  rk_program "" "$2" || exit 1
  rkah_begin "$1"
  shift 2
  # shellcheck disable=SC2154 # rk_program's
  exec 180< <(exec "$rk_program_at" "$@" <&182 185>&1 >&183 2>&184 182<&- 183>&- 184>&-)
  set -euo pipefail
  rkah_serve
}

# The same of a shell the program itself started, which asks on descriptor FD.
# Usage: rk_app_half_joined WHO FD
rk_app_half_joined() {
  rkah_begin "$1"
  eval "exec 180<&$2 $2<&-"
  rkah_serve
}

rkah_begin() {
  rkah_who="$1" rkah_hook="" rkah_over="" rkah_signal="" rkah_deaf="" rkah_program="" rkah_status=0
  # The app's own, back in place as this ends.
  rkah_traps="$(trap -p EXIT INT TERM HUP)"
  rkah_exit="$(trap -p EXIT)" rkah_ending=""
  { exec 182<&0; } 2>/dev/null || exec 182</dev/null
  exec 3>&1 183>&1 184>&2
  trap rkah_ended EXIT
  trap 'rkah_interrupted INT' INT
  trap 'rkah_interrupted TERM' TERM
  trap 'rkah_interrupted HUP' HUP
}

# Called bare, all the way from the script's top, or bash would ignore set -e in
# every hook.
rkah_serve() {
  while :; do
    rkah_take
    case "${rkah_asked[0]}" in
      open)
        exec 181>"${rkah_asked[1]}"
        rkah_program="${rkah_asked[2]}"
        rkah_reply ready
        [ -z "$rkah_signal" ] || kill -s "$rkah_signal" "$rkah_program" 2>/dev/null || true ;;
      values) rkah_values ;;
      list)
        case "$(declare -p "${rkah_asked[1]}" 2>/dev/null)" in "declare -a"*) rkah_told=array ;; *) rkah_told=words ;; esac
        # Bash 3.2 takes an empty array's words for an unset name under set -u.
        eval "rkah_reply \$rkah_told \${${rkah_asked[1]}[@]+\"\${${rkah_asked[1]}[@]}\"} ." ;;
      defines)
        rkah_told=()
        for ((rkah_i = 1; rkah_i < ${#rkah_asked[@]}; rkah_i++)); do
          if declare -F "${rkah_asked[rkah_i]}" >/dev/null; then rkah_told+=(yes); else rkah_told+=(no); fi
        done
        rkah_reply "${rkah_told[@]}" ;;
      set)
        printf -v "${rkah_asked[1]}" '%s' "${rkah_asked[2]}"
        # shellcheck disable=SC2163 # the variable it names
        [ -z "${rkah_asked[3]}" ] || export "${rkah_asked[1]}"
        rkah_reply set ;;
      unset)
        unset -v "${rkah_asked[1]}"
        rkah_reply unset ;;
      run) rkah_run ;;
      end) rkah_end "${rkah_asked[1]}" "${rkah_asked[2]}" ;;
      *) rkah_gone ;;
    esac
  done
}

# The next thing asked, into rkah_asked. A program that has gone asks nothing more.
rkah_take() {
  local rkah_count rkah_word
  rkah_asked=()
  # MEASURED (/bin/bash 3.2): a signal during the read can cost it a character. The
  # program signals this right before its clean-up's first hook, so each thing it asks
  # has empty words in front, one of which is what is lost.
  rkah_count=""
  while [ -z "$rkah_count" ]; do IFS= read -r -d '' -u 180 rkah_count || rkah_gone; done
  case "$rkah_count" in *[!0-9]*) rkah_gone ;; esac
  while [ "$rkah_count" -gt 0 ]; do
    IFS= read -r -d '' -u 180 rkah_word || rkah_gone
    rkah_asked+=("$rkah_word")
    rkah_count=$((rkah_count - 1))
  done
}
rkah_reply() { printf '%s\0' "$#" "$@" >&181; }

rkah_values() {
  local rkah_name
  rkah_told=()
  for ((rkah_i = 1; rkah_i < ${#rkah_asked[@]}; rkah_i++)); do
    rkah_name="${rkah_asked[rkah_i]}"
    if [ -n "${!rkah_name+set}" ]; then rkah_told+=(set "${!rkah_name}"); else rkah_told+=(unset ""); fi
  done
  rkah_reply "${rkah_told[@]}"
}

# run PLACE IN OUT ERR STATUS-FILE HOOK ARG...: IN, OUT and ERR each a file, or ""
# for the script's own, and ERR "out" for where OUT goes.
rkah_run() {
  local rkah_place="${rkah_asked[1]}" rkah_file="${rkah_asked[5]}"
  # What a clean-up starts is deaf to a second signal too.
  [ -z "$rkah_signal" ] || [ -n "$rkah_deaf" ] || { rkah_deaf=1; trap '' INT TERM HUP; }
  rkah_hook=1
  rkah_words=()
  for ((rkah_i = 6; rkah_i < ${#rkah_asked[@]}; rkah_i++)); do rkah_words+=("${rkah_asked[rkah_i]}"); done
  if [ -z "${rkah_asked[2]}" ]; then exec 186<&182; else exec 186<"${rkah_asked[2]}"; fi
  if [ -z "${rkah_asked[3]}" ]; then exec 187>&183; else exec 187>"${rkah_asked[3]}"; fi
  case "${rkah_asked[4]}" in
    '') exec 188>&184 ;;
    out) exec 188>&187 ;;
    *) exec 188>"${rkah_asked[4]}" ;;
  esac
  rkah_status=0
  # Once the shell is ending, a hook of a clean-up can't end it again.
  [ -z "$rkah_over" ] || [ "$rkah_place" != shell ] || rkah_place=aside
  case "$rkah_place" in
    # In this shell, and bare: one that fails ends it, through rkah_ended, unless it has
    # turned set -e off, and then its status says so.
    shell)
      "${rkah_words[@]}" <&186 >&187 2>&188
      rkah_status=$? ;;
    # In this shell, its status an answer and no failure.
    answer) if "${rkah_words[@]}" <&186 >&187 2>&188; then :; else rkah_status=$?; fi ;;
    aside)
      set +e
      (rkah_close; set -e; "${rkah_words[@]}") <&186 >&187 2>&188
      rkah_status=$?
      [ -n "$rkah_over" ] || set -e ;;
    job)
      # A process group of its own, by job control for the fork alone; bash's line
      # about a group it couldn't set goes nowhere, as in side-by-side.sh.
      set -m
      { rkah_job "$rkah_file" & } 2>/dev/null
      set +m
      rkah_hook=""
      exec 186<&- 187>&- 188>&-
      rkah_reply started "$!"
      return 0 ;;
  esac
  rkah_hook=""
  exec 186<&- 187>&- 188>&-
  rkah_reply returned "$rkah_status"
}
# What a hook starts, and leaves running, holds none of these open.
rkah_close() { exec 180<&- 181>&- 182<&- 183>&- 184>&- 186<&- 187>&- 188>&-; }
# Its status goes to FILE last, so one that was ended leaves none.
rkah_job() {
  local rkah_status
  trap - EXIT INT TERM HUP
  set +m +e
  (rkah_close; set -e; "${rkah_words[@]}") <&186 >&187 2>&188
  rkah_status=$?
  printf '%s\n' "$rkah_status" >"$1"
  exit "$rkah_status"
}

# However this shell ends. Inside a hook, the hook has failed, its 0 too, and the
# program is told and still has its clean-up hooks run here.
# shellcheck disable=SC2329 # run by the trap
rkah_ended() {
  rkah_status=$?
  set +e
  rkah_ending=1
  if [ -n "$rkah_hook" ]; then
    rkah_hook="" rkah_over=1
    # MEASURED (/bin/bash 3.2): left open, the first hook of the clean-up would write
    # where the one that ended wrote.
    exec 186<&- 187>&- 188>&-
    [ "$rkah_status" != 0 ] || rkah_status=1
    rkah_reply ended "$rkah_status"
    rkah_serve
  fi
  [ "$rkah_status" != 0 ] || rkah_status=1
  exit "$rkah_status"
}

# The program may not have had the signal, so it is sent it, and hears of it once.
# A hook that was running ends here, its answer naming the signal, which may reach the
# program after it, and no second signal cuts the clean-up short.
# shellcheck disable=SC2329 # run by the traps
rkah_interrupted() {
  [ -z "$rkah_signal" ] || return 0
  rkah_signal="$1"
  [ -z "$rkah_program" ] || kill -s "$1" "$rkah_program" 2>/dev/null || true
  # MEASURED (bash 3.2 and 5.3): a trap set to '' here, with another signal waiting for its
  # own, is read as a command once this returns, which ends 3.2 by a fault. rkah_run does it.
  [ -n "$rkah_hook" ] || { rkah_over=1; return 0; }
  rkah_deaf=1
  trap '' INT TERM HUP
  rkah_hook="" rkah_over=1
  set +e
  rkah_reply ended 130 "$1"
  rkah_serve
}

# Usage: rkah_end STATUS SIGNAL
rkah_end() {
  set +e
  # A hook that ended the shell left it its own.
  exec <&182 >&183 2>&184
  exec 180<&- 181>&- 182<&- 183>&- 184>&-
  trap - EXIT INT TERM HUP
  eval "$rkah_traps"
  if [ -n "$2" ]; then
    # MEASURED (/bin/bash 3.2), about once in a thousand it goes on past its own INT,
    # and then ends with the status that stands for it.
    [ "$BASH_SUBSHELL" != 0 ] || kill -s "$2" "$$"
  fi
  # In an EXIT trap already, bash runs no other.
  if [ -n "$rkah_ending" ] && [ -n "$rkah_exit" ]; then
    eval "rkah_take_trap${rkah_exit#trap}"
    (exit "$1")
    eval "$rkah_exit"
  fi
  exit "$1"
}
# Usage: rkah_take_trap -- COMMAND SIGNAL, as trap -p words a trap.
rkah_take_trap() { rkah_exit="$2"; }
rkah_gone() {
  echo "$rkah_who: it ended partway, so this is a failure" >&2
  rkah_end "$([ -n "$rkah_signal" ] && echo 130 || echo 1)" "$rkah_signal"
}
