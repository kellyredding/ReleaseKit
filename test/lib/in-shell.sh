# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034 # rkt_tmp is the spec's, rkt_status its to read
# A script under test run with its tools as functions of its own shell, so it
# starts next to no program. Starting one is what a spec's time goes on: macOS
# looks at each as it starts, one at a time for each file, whatever the spec
# does, so a hundred starts cost seconds that no side by side gives back.
#
# The script is still a bash of its own, whichever one a case names, reading the
# script's own file, with its own pid, traps and environment. Only what it calls
# differs: mv, cp, rm, cmp and the like ask one perl started once for the spec
# (fixtures/in-shell/file-tools.pl), which does the very same to the same files, and sed, head,
# cut, tr and a few that only say what machine this is are answered in bash. Each
# knows the forms the kit's scripts use, and starts the real tool for any other,
# so a form nobody thought of is slower, not wrong. in-shell-spec holds each form it
# lists to the real tool's status, output and files, and not to what it says on
# stderr.
#
# A spec sets rkt_tmp, sources helpers.sh then this, and calls rkt_in_shell_start.
# From then on its own mv, cp, rm, cmp… are these too:
#
#   . "$here/lib/in-shell.sh"
#   mkdir -p "$rkt_tmp/tmp"; rkt_in_shell_start
#   rkt_in_shell /bin/bash "$h" /usr/bin:/bin "$stand_ins" "$script" --an-option
#   rkt_check "it installs" eval 'test "$rkt_status" = 0 && rkt_says "Installed"'
#
# A case's stand-in program is a function in the STAND-INS file: op() { … }.
# What a folder holds, to compare with what it held, starts nothing either:
#   rkt_tool listed '%N %HT %Lp' "$folder" # for find . -exec stat -f … {} + | sort
#
# What it can't do, where the real tool or a real start is still right:
#   - Two callers at once. One asks at a time, so two scripts going at once each
#     wait for the other's word in a fifo, as install-core-stopped-spec's do, and
#     a pipeline holds one of the file tools' at most, its others being bash's.
#   - A script the script starts, and what find, xargs, env or make starts: a
#     function isn't handed on, so there each tool is a program again.
#   - A tool called by its path (/usr/bin/tar) or as `command tar`, whose start isn't
#     counted either, and one a case puts on PATH, which the function comes before:
#     make that stand-in a function too.
#   - The folder a script runs in: it's the caller's, where rkt_run is given one.
#   - A tool a trap calls while the script, or a subshell of its own, waits for
#     another's answer, and one that reads a pipe or anything in /dev, as <(…) is:
#     the real tool's.
#   - A change to a path that isn't plainly below rkt_tmp: one through a link or ..,
#     ending in a slash, to rkt_tmp itself, to a file with a second name (ln), or
#     copied or unpacked over what is there. file-tools.pl says it exactly. It is
#     the real tool's, and rm is then the one the spec's own PATH found as it
#     called rkt_in_shell_start, not one the case's PATH has, so a wrapper put first
#     on PATH to check what rm removes still does. It is also first on the script's
#     PATH, in $rkt_tmp/own-rm, for what find, xargs or env starts: a spec that
#     starts a script without rkt_in_shell puts that folder first itself.
#   - A script's own redirect (>FILE) is bash's, and follows a link out of rkt_tmp
#     as it would in any script: nothing here sees it.
#   - Another tool's own work: git, codesign, make, otool and the compilers.
#   - fds 15 to 19 are the spec's here: 17 to 19 this file's, and 16 as it starts.

rkt_in_shell_lib="${BASH_SOURCE[0]}"
# Not empty while this shell waits for the file tools' answer. The file $rkt_waiting
# is the same for every shell of the script: a variable set in a subshell is never
# seen by its parent, whose trap may run meanwhile.
rkt_waits=""

# Starts the file tools, and reads what this machine says of itself once.
# Usage: rkt_in_shell_start
rkt_in_shell_start() {
  local rkt_to="${rkt_tmp:?}/tools-asked" rkt_from="$rkt_tmp/tools-said"
  rkt_own_rm="$(type -P rm)" || true
  # Another would be one thing here and another, or nothing, where a script runs.
  case "$rkt_own_rm" in
    /*) ;;
    *) echo "in-shell.sh: the rm that PATH finds isn't a whole path: ${rkt_own_rm:-none}" >&2; exit 1 ;;
  esac
  mkdir "$rkt_tmp/own-rm"
  ln -s "$rkt_own_rm" "$rkt_tmp/own-rm/rm"
  mkfifo "$rkt_to" "$rkt_from"
  # A fifo's opening waits for its other end, for good where the spec is stopped first,
  # so each is held open both ways, here and there, until both have opened theirs. Not
  # on 18 and 19: MEASURED, bash 3.2 leaves a descriptor that is open as it was.
  {
    /usr/bin/perl "$rkt_root/test/fixtures/in-shell/file-tools.pl" "$rkt_tmp" <"$rkt_to" >"$rkt_from" 16>&- 17>&- &
    # They end when the last process holding this does, however the spec ends.
    exec 18>"$rkt_to" 19<"$rkt_from"
  } 16<>"$rkt_to" 17<>"$rkt_from"
  # What every script's shell is given before the script: its functions, and these.
  rkt_in_shell_given="$(printf 'rkt_tmp=%q rkt_id=%q rkt_system=%q rkt_machine=%q rkt_macos=%q rkt_own_rm=%q rkt_real_starts=%q rkt_waiting=%q' \
    "$rkt_tmp" "$(id -un)" "$(uname -s)" "$(uname -m)" "$(sw_vers -productVersion)" "$rkt_own_rm" "$rkt_tmp/real-starts" "$rkt_tmp/waiting")"
  : >"$rkt_tmp/real-starts"
  : >"$rkt_tmp/waiting"
  eval "$rkt_in_shell_given"
  rkt_umask="$(builtin umask)"
  rkt_in_shell_tools
}

# Runs SCRIPT under SHELL with the tools as functions, HOME and PATH as given, but
# for the spec's own rm before all else there (rkt_tmp/own-rm), and nothing else of
# this environment, as `env -i` would leave it, what it says in $rkt_tmp/out; sets
# rkt_status. STAND-INS is a file of the case's own functions, sourced after these,
# or "". It returns once every process the script started has ended too, by the end
# of a pipe they hold, so none still holds a lock or writes a file as the next step
# begins; one meant to outlive it closes fd 17.
# Usage: rkt_in_shell SHELL HOME PATH STAND-INS SCRIPT [ARG]...
rkt_in_shell() {
  local rkt_held
  rkt_status=0
  rkt_held="$(rkt_in_shell_exec "$@" 17>&1 >"$rkt_tmp/out" 2>&1 </dev/null)" || rkt_status=$?
  : "$rkt_held"
  # One killed as it waited never took its mark back.
  : >|"$rkt_waiting"
  # The file tools don't hold that pipe: what a killed script asked of them last is
  # done once they answer this.
  rkt_tool stat -f %Lp "$rkt_tmp" >/dev/null
}
# Becomes that script. Usage: rkt_in_shell_exec SHELL HOME PATH STAND-INS SCRIPT [ARG]...
rkt_in_shell_exec() {
  local rkt_shell="$1"
  shift
  # shellcheck disable=SC2016 # expanded by the script's own shell
  exec -c "$rkt_shell" -c '
    eval "$2"
    export HOME="$4" PATH="$rkt_tmp/own-rm:$5" TMPDIR="$3" LANG=en_US.UTF-8 GIT_CONFIG_NOSYSTEM=1
    rkt_umask="$(builtin umask)" rkt_in_shell_lib="$1" rkt_in_shell_given="$2"
    . "$1"
    rkt_in_shell_tools
    [ -z "$6" ] || . "$6"
    rkt_script="$7"
    shift 7
    . "$rkt_script" "$@"' bash \
    "$rkt_in_shell_lib" "$rkt_in_shell_given" "$rkt_tmp/tmp" "$@"
}

# Asks the file tools for NAME, or starts the real one for a form they don't do.
# Usage: rkt_tool NAME [ARG]...
rkt_tool() {
  # A trap run as this shell or a subshell of it waits would read past the answer
  # that one waits for, and a \3 is what begins a request.
  if [ -n "$rkt_waits" ] || [ -s "$rkt_waiting" ]; then rkt_real "$@"; return; fi
  case "$PWD$*" in *$'\003'*) rkt_real "$@"; return ;; esac
  # A caller killed as it waited leaves its answer, or the rest of it, in the pipe:
  # all before this id is another's. A subshell has its parent's $$, but not its RANDOM.
  local rkt_id_said="" rkt_said rkt_out rkt_err rkt_asked="$$ $RANDOM$RANDOM$RANDOM"
  rkt_waits=1
  echo 1 >|"$rkt_waiting"
  printf '%s\0' $'\003'"ask $rkt_asked" "$(($# + 2))" "$PWD" "$rkt_umask" "$@" >&18
  if ! {
    while [ "$rkt_id_said" != "$rkt_asked" ]; do IFS= read -r -d '' rkt_id_said || break; done
    [ "$rkt_id_said" = "$rkt_asked" ] && IFS= read -r -d '' rkt_said && IFS= read -r -d '' rkt_out && IFS= read -r -d '' rkt_err
  } <&19; then
    echo "in-shell.sh: the file tools ended" >&2
    exit 70
  fi
  rkt_waits=""
  : >|"$rkt_waiting"
  if [ "$rkt_said" = real ]; then
    rkt_real "$@"
    return
  fi
  [ -z "$rkt_out" ] || printf '%s' "$rkt_out"
  [ -z "$rkt_err" ] || printf '%s' "$rkt_err" >&2
  return "$rkt_said"
}
# The real tool, its start noted, so a spec can say how many there were.
rkt_real() {
  echo "$*" >>"$rkt_real_starts"
  if [ "$1" = rm ]; then shift; "$rkt_own_rm" "$@"; else command "$@"; fi
}

# A head reads on past its lines: bash writes a pipe a line at a time, so a writer
# its reader has left fails, and with it a pipe under pipefail. No more than 10000
# lines, so a writer that never ends is still ended.
rkt_drain() {
  local rkt_l rkt_n=10000
  while [ "$rkt_n" -gt 0 ] && IFS= read -r rkt_l; do rkt_n=$((rkt_n - 1)); done
}

# The functions themselves, in a shell of a case's own or the spec's.
# shellcheck disable=SC2329 # called by the script under test
rkt_in_shell_tools() {
  mv() { rkt_tool mv "$@"; }
  rm() { rkt_tool rm "$@"; }
  mkdir() { rkt_tool mkdir "$@"; }
  rmdir() { rkt_tool rmdir "$@"; }
  ln() { rkt_tool ln "$@"; }
  cp() { rkt_tool cp "$@"; }
  chmod() { rkt_tool chmod "$@"; }
  cmp() { rkt_tool cmp "$@"; }
  install() { rkt_tool install "$@"; }
  mktemp() { rkt_tool mktemp "$@"; }
  tar() { rkt_tool tar "$@"; }
  shasum() { rkt_tool shasum "$@"; }
  plutil() { rkt_tool plutil "$@"; }
  stat() { rkt_tool stat "$@"; }
  date() { rkt_tool date "$@"; }
  ditto() { rkt_tool ditto "$@"; }
  readlink() { rkt_tool readlink "$@"; }
  find() {
    local rkt_f rkt_s=99
    if [ "$#${*:2}" = "5! -type d -print0" ]; then
      # The real one's NULs would be lost in here, so it is only started below.
      rkt_f="$(rkt_real() { return 99; }; rkt_s=0; rkt_tool find "$@" || rkt_s=$?; echo "x$rkt_s")"
      rkt_s="${rkt_f##*x}"
      rkt_f="${rkt_f%x*}"
    fi
    [ "$rkt_s" != 99 ] || { rkt_real find "$@"; return; }
    while [ -n "$rkt_f" ]; do printf '%s\0' "${rkt_f%%$'\n'*}"; rkt_f="${rkt_f#*$'\n'}"; done
    return "$rkt_s"
  }

  # The file tools make what they make under the caller's own.
  # shellcheck disable=SC2120 # the script under test gives it one
  umask() { builtin umask "$@" && rkt_umask="$(builtin umask)"; }
  id() { if [ "$*" = -un ]; then echo "$rkt_id"; else rkt_real id "$@"; fi; }
  uname() {
    case "$*" in
      -s) echo "$rkt_system" ;;
      -m) echo "$rkt_machine" ;;
      *) rkt_real uname "$@" ;;
    esac
  }
  sw_vers() { if [ "$*" = -productVersion ]; then echo "$rkt_macos"; else rkt_real sw_vers "$@"; fi; }
  basename() {
    local rkt_p="${1:-}"
    case "$#$rkt_p" in
      1?*[!/]) printf '%s\n' "${rkt_p##*/}" ;;
      *) rkt_real basename "$@" ;;
    esac
  }
  dirname() {
    local rkt_p="${1:-}"
    case "$#$rkt_p" in
      1*/*[!/]) ;;
      *) rkt_real dirname "$@"; return ;;
    esac
    rkt_p="${rkt_p%/*}"
    # A slash doubled further up, as after a TMPDIR that ends in one, stays as it is.
    case "$rkt_p" in
      */) rkt_real dirname "$@" ;;
      *) printf '%s\n' "${rkt_p:-/}" ;;
    esac
  }
  head() {
    local rkt_l=""
    [ "$*" = -1 ] || { rkt_real head "$@"; return; }
    if IFS= read -r rkt_l; then rkt_drain; printf '%s\n' "$rkt_l"; else printf '%s' "$rkt_l"; fi
  }
  cut() {
    local rkt_l rkt_o=""
    [ "$*" = "-d  -f1" ] || { rkt_real cut "$@"; return; }
    while IFS= read -r rkt_l; do rkt_o="$rkt_o${rkt_l%% *}"$'\n'; done
    # A last line with no line break gets one only where there was a blank to cut at.
    case "$rkt_l" in *' '*) rkt_l="${rkt_l%% *}"$'\n' ;; esac
    printf '%s' "$rkt_o$rkt_l"
  }
  tr() {
    local LC_ALL=C rkt_t="" rkt_o="" rkt_i rkt_c rkt_b=abcdefghijklmnopqrstuvwxyz rkt_u=ABCDEFGHIJKLMNOPQRSTUVWXYZ
    case "$*" in
      '[:lower:] [:upper:]')
        IFS= read -r -d '' rkt_t || true
        for ((rkt_i = 0; rkt_i < ${#rkt_t}; rkt_i++)); do
          rkt_c="${rkt_t:rkt_i:1}"
          case "$rkt_c" in
            [abcdefghijklmnopqrstuvwxyz]) rkt_c="${rkt_b%%"$rkt_c"*}"; rkt_c="${rkt_u:${#rkt_c}:1}" ;;
          esac
          rkt_o="$rkt_o$rkt_c"
        done
        printf '%s' "$rkt_o" ;;
      '-d ][{}:,0-9.eE+ \t\r\n-')
        IFS= read -r -d '' rkt_t || true
        rkt_c=$'][{}:,0123456789.eE+ \t\r\n-'
        printf '%s' "${rkt_t//[$rkt_c]/}" ;;
      *) rkt_real tr "$@" ;;
    esac
  }
  # The installer's five: a field of a manifest, the bundles it lists, who signed,
  # a checksum's file by another name, and what a record holds outside its strings.
  sed() {
    # rkt_n ends each line but a last one that has no line break.
    local rkt_l rkt_k rkt_o="" rkt_n=$'\n' rkt_field='": "\{0,1\}\([^",]*\)"\{0,1\},\{0,1\}$/\1/p'
    case "$#$1 ${2:-}" in
      '3-n s/^  "'*"$rkt_field")
        rkt_k="${2#'s/^  "'}"
        rkt_k="  \"${rkt_k%"$rkt_field"}\": "
        while IFS= read -r rkt_l || { rkt_n="" && [ -n "$rkt_l" ]; }; do
          [ "${rkt_l#"$rkt_k"}" != "$rkt_l" ] || continue
          rkt_l="${rkt_l#"$rkt_k"}"
          rkt_l="${rkt_l%,}"
          rkt_l="${rkt_l#\"}"
          rkt_l="${rkt_l%\"}"
          case "$rkt_l" in *[\",]*) ;; *) rkt_o="$rkt_o$rkt_l$rkt_n" ;; esac
        done <"$3" && printf '%s' "$rkt_o" ;;
      '3-n s/^    {"name": "\([^"]*\)".*/\1/p')
        while IFS= read -r rkt_l || { rkt_n="" && [ -n "$rkt_l" ]; }; do
          case "$rkt_l" in '    {"name": "'*\"*) rkt_l="${rkt_l#'    {"name": "'}"; rkt_o="$rkt_o${rkt_l%%\"*}$rkt_n" ;; esac
        done <"$3" && printf '%s' "$rkt_o" ;;
      '2-n s/^Authority=//p')
        while IFS= read -r rkt_l || { rkt_n="" && [ -n "$rkt_l" ]; }; do
          case "$rkt_l" in Authority=*) rkt_o="$rkt_o${rkt_l#Authority=}$rkt_n" ;; esac
        done
        printf '%s' "$rkt_o" ;;
      '2s/[^ ]*$/'[A-Za-z]*[A-Za-z]/*)
        rkt_k="${1#'s/[^ ]*$/'}"
        while IFS= read -r rkt_l || { rkt_n="" && [ -n "$rkt_l" ]; }; do
          rkt_o="$rkt_o${rkt_l%"${rkt_l##* }"}${rkt_k%/}$rkt_n"
        done <"$2" && printf '%s' "$rkt_o" ;;
      '3-E '*) rkt_tool sed "$@" ;;
      *) rkt_real sed "$@" ;;
    esac
  }
}
