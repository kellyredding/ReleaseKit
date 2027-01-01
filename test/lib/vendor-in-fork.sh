# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034 # rkt_tmp, rkt_root and snapshot are the spec's, the rest its to read
# shellcheck disable=SC2016,SC2119,SC2120,SC2329 # other tools' texts, and functions the scripts under test call
# bin/vendor, and the bin/check and bin/assemble it writes, each in a fork of the
# spec's own shell (in-fork.sh), with the tools they call answered in bash or by
# the file tools (in-shell.sh): a vendoring that starts some hundred and thirty
# programs starts none. Starting one is what a spec's time goes on.
#
# A spec, run by /bin/bash, sets rkt_tmp to a whole path with no link in it,
# sources helpers.sh and vendor-setup.sh, then this, and calls rkt_vendor_start.
# Each script is read and run whole, and so is each it starts, as new again.
#
# Each tool knows the forms these scripts use, and starts the real one for any
# other. vendor-assembled-spec holds a copy vendored so to one bin/vendor makes as
# a program, every tool the system's own.

# shellcheck source=SCRIPTDIR/in-shell.sh
. "$rkt_root/test/lib/in-shell.sh"
# shellcheck source=SCRIPTDIR/in-fork.sh
. "$rkt_root/test/lib/in-fork.sh"
rkt_fork_keeps="$rkt_fork_keeps bash git env sort comm xargs "

# The kit it vendors from is rkt_kit. What git says of it is asked for once for
# each name in rkt_kit_is, so a spec that changes the kit gives it another, and is
# kept in RKT_GIT_SAID, a folder a spec's parts share. Usage: rkt_vendor_start
rkt_vendor_start() {
  # Bash 5 ignores set -e in a $( ) of an ||, whatever is done there.
  [ "$BASH" -ef /bin/bash ] || { echo "vendor-in-fork.sh: needs /bin/bash" >&2; exit 1; }
  # A part is handed the file tools of the spec that started it, and bash 3.2 would
  # go on with those: each would then read the others' answers.
  exec 18>&- 19<&-
  # What this machine says of itself, asked once for a spec and its parts.
  if [ -n "${RKT_MACHINE:-}" ]; then
    id() { echo "${RKT_MACHINE%% *}"; }
    uname() { case "$1" in -s) set -- "${RKT_MACHINE#* }" ;; *) set -- "${RKT_MACHINE#* * }" ;; esac; echo "${1%% *}"; }
    sw_vers() { echo "${RKT_MACHINE##* }"; }
  fi
  rkt_in_fork_start
  export RKT_MACHINE="$rkt_id $rkt_system $rkt_machine $rkt_macos"
  rkt_kit="$snapshot"
  rkt_kit_is=made
  rkt_git_kept="${RKT_GIT_SAID:-$rkt_tmp/git-said}"
  mkdir -p "$rkt_tmp/git-said" "$rkt_tmp/openssl-said"
  rkt_vendor_tools
}

# bin/vendor, what it says in $rkt_tmp/out; sets rkt_status. Usage: rkt_vendor APP TAG
rkt_vendor() {
  eval "$1/vendor/ReleaseKit/bin/assemble() { rkt_anew rkt_runs_wrapper '$1/vendor/ReleaseKit/bin/assemble'; }"
  rkt_fork "$rkt_tmp" -- rkt_runs "$rkt_kit/bin/vendor" "$@"
}
# APP's vendored bin/check or bin/assemble, as rkt_vendor. Usage: rkt_vendored check|assemble APP
rkt_vendored() { rkt_fork "$2" -- rkt_runs_wrapper "$2/vendor/ReleaseKit/bin/$1"; }
# The same as the program it is, started by its first line, under whichever bash
# that finds: each bash it becomes loads the same tools as functions (BASH_ENV).
# Three programs, not forty. Usage: rkt_vendored_program check|assemble APP
rkt_vendored_program() {
  {
    printf '%s\n' "$rkt_in_shell_given"
    printf '%s=%q\n' rkt_root "$rkt_root" rkt_kit "$rkt_kit" rkt_kit_is "$rkt_kit_is" rkt_git_kept "$rkt_git_kept" rkt_fork_own "$rkt_fork_own" \
      rkt_fork_dir "" rkt_umask "$rkt_umask"
    printf '%s\n' 'rkt_program="$0"' '. "$rkt_root/test/lib/vendor-in-fork.sh"' rkt_in_shell_tools rkt_in_fork_tools rkt_vendor_tools
  } >"$rkt_tmp/program-tools.sh"
  rkt_run "$2" rkt_loading "$rkt_tmp/program-tools.sh" "vendor/ReleaseKit/bin/$1"
  : >|"$rkt_waiting"
}
rkt_loading() {
  export BASH_ENV="$1"
  exec "$2"
}

# SCRIPT in this shell, which a script it starts is never in. Usage: rkt_runs SCRIPT [ARG]...
rkt_runs() {
  rkt_program="$1"
  shift
  # shellcheck source=/dev/null
  . "$rkt_program" "$@"
}
# A script that ends by becoming another. Usage: rkt_runs_wrapper SCRIPT [ARG]...
rkt_runs_wrapper() {
  [ -x "$1" ] || { echo "$1: can't be run" >&2; exit 126; }
  exec() { "$@"; builtin exit; }
  rkt_runs "$@"
}
# COMMAND in a fork as new, with its status. In a <( ), since where this is called
# in an if or an || a plain fork would ignore the script's own set -e.
# Usage: rkt_anew COMMAND [ARG]...
rkt_anew() {
  local rkt_s=""
  { IFS= read -r rkt_s < <(set +e; (rkt_fork_as_new "$PWD" -- "$@") >&7 7>&-; echo "$?"); } 7>&1
  return "${rkt_s:-70}"
}

# A new copy of the sample app, not yet vendored. Usage: rkt_fresh_app DIR
rkt_fresh_app() {
  rm -rf "${1:?}"
  cp -R "$rkt_root/test/sample-app" "$1"
}

# Whether FILE, by default the last output, holds the whole line LINE, and how many
# of its lines match the glob GLOB. Usage: rkt_has_line LINE [FILE], rkt_lines_like GLOB FILE
rkt_has_line() {
  local LC_ALL=C rkt_text
  rkt_fork_read "${2:-$rkt_tmp/out}" || return 1
  [[ $'\n'"$rkt_text"$'\n' == *$'\n'"$1"$'\n'* ]] && return 0
  [ $# = 2 ] || printf '%s\n' "$rkt_text" >&2
  return 1
}
rkt_lines_like() {
  local LC_ALL=C rkt_l rkt_n=0
  while IFS= read -r rkt_l || [ -n "$rkt_l" ]; do
    # shellcheck disable=SC2053 # a glob, as asked
    [[ "$rkt_l" != $1 ]] || rkt_n=$((rkt_n + 1))
  done <"$2"
  echo "$rkt_n"
}

# What git says of the kit, kept with its status. Usage: rkt_git_said -C KIT ARG...
rkt_git_said() {
  local rkt_k="${*:3}"
  rkt_k="$rkt_git_kept/$rkt_kit_is ${rkt_k//\//|}"
  if [ ! -f "$rkt_k.status" ]; then
    local rkt_s=0
    rkt_real git "$@" >"$rkt_k.out" 2>"$rkt_k.err" || rkt_s=$?
    echo "$rkt_s" >"$rkt_k.status"
  fi
  printf '%s' "$(<"$rkt_k.err")" >&2
  cat "$rkt_k.out"
  return "$(<"$rkt_k.status")"
}
# Has git asked COMMAND of the kit again, where a spec changed what that alone says.
# Usage: rkt_git_forgets COMMAND
rkt_git_forgets() { rm -f "${rkt_git_kept:?}/$rkt_kit_is ${1:?} "*; }
# Whether git would find a repository at FOLDER, for one in the spec's own.
rkt_in_git() {
  local rkt_d="$1"
  while [[ "$rkt_d" == "$rkt_tmp"/* ]]; do
    [ ! -e "$rkt_d/.git" ] || return 0
    rkt_d="${rkt_d%/*}"
  done
  return 1
}

# Each line of stdin as sed would leave it, in the one of these scripts' ways HOW
# names. Usage: rkt_sed_lines HOW
rkt_sed_lines() {
  local LC_ALL=C rkt_l rkt_n=0 rkt_o="" rkt_end=$'\n'
  while IFS= read -r rkt_l || { rkt_end=""; [ -n "$rkt_l" ]; }; do
    rkt_n=$((rkt_n + 1))
    case "$1" in
      undotted) rkt_l="${rkt_l#./}" ;;
      unsaid) rkt_l="${rkt_l#vendor-check: }" ;;
      said) rkt_l="bin/vendor: $rkt_l" ;;
      installer) case "$rkt_l" in installer=*) rkt_l="${rkt_l#installer=}" ;; *) continue ;; esac ;;
      second) [ "$rkt_n" = 2 ] || continue ;;
      pin)
        [ "$rkt_n" -le 8 ] || break
        case "$rkt_l" in RK_RELEASE_SHA1=*' '*) rkt_l="${rkt_l#*=}"; rkt_l="${rkt_l%% *}" ;; *) continue ;; esac ;;
    esac
    rkt_o="$rkt_o$rkt_l$rkt_end"
  done
  printf '%s' "$rkt_o"
}

rkt_vendor_tools() {
  # Those in-fork.sh has, which each of these of the same name falls back on.
  local rkt_t
  for rkt_t in sed tr dirname find; do eval "rkt_was_$(declare -f "$rkt_t")"; done
  rkt_t="$(declare -f /usr/bin/openssl)"
  eval "rkt_was_openssl${rkt_t#/usr/bin/openssl}"

  # A script sourced here has the spec's $0, and its own file in rkt_program.
  dirname() { if [ "$*" = "$0" ]; then rkt_was_dirname "$rkt_program"; else rkt_was_dirname "$@"; fi; }
  bash() { case "$1" in -*) rkt_real bash "$@" ;; *) rkt_anew rkt_runs "$@" ;; esac; }
  # The one form of it: a few words read in a shell of nothing else.
  env() {
    if [ $# -lt 7 ] || [[ "$1 $2 $3 $4 $5" != "-i HOME="*" PATH="*" bash -c" ]]; then rkt_real env "$@"; return; fi
    (
      # shellcheck disable=SC2086 # a name each
      unset ${!RK*}
      export "${2?}" "${3?}"
      rkt_words="$6"
      shift 7
      eval "$rkt_words"
    )
  }

  git() {
    local rkt_d rkt_f
    case "${1:-} ${3:-}" in
      # bin/vendor asks this of a clean checkout at the very commit alone.
      "-C ls-tree")
        [ "$2" = "$rkt_kit" ] || { rkt_real git "$@"; return; }
        [ "${4:-} ${6:-}" = "--name-only --" ] || { rkt_git_said "$@"; return; }
        for rkt_f in "${@:7}"; do [ ! -e "$2/$rkt_f" ] || printf '%s\n' "$rkt_f"; done ;;
      "-C archive")
        [ "$2" = "$rkt_kit" ] || { rkt_real git "$@"; return; }
        rkt_d="$rkt_git_kept/$rkt_kit_is archive"
        if [ ! -d "$rkt_d" ]; then
          mkdir "$rkt_d"
          rkt_real git "$@" | rkt_real tar -x -C "$rkt_d" || return
          printf '%s\n' "${@:4}" >"$rkt_d.paths"
        fi
        [ "$(printf '%s\n' "${@:4}")" = "$(<"$rkt_d.paths")" ] || { rkt_real git "$@"; return; }
        echo "unpacked in $rkt_d" ;;
      "-C "*) if [ "$2" = "$rkt_kit" ]; then rkt_git_said "$@"; else rkt_real git "$@"; fi ;;
      *) rkt_real git "$@" ;;
    esac
  }
  # An archive this git has unpacked once is copied from there.
  tar() {
    local rkt_text rkt_d rkt_f rkt_g
    if [ "$#${1:-} ${2:-}" != "3-x -C" ]; then rkt_tool tar "$@"; return; fi
    rkt_fork_read || { echo "vendor-in-fork.sh: tar given an archive, not where one is" >&2; return 70; }
    rkt_d="${rkt_text#unpacked in }"
    rkt_d="${rkt_d%$'\n'}"
    [ -n "$rkt_d" ] && [ -d "$rkt_d" ] || return 1
    for rkt_f in "$rkt_d"/* "$rkt_d"/.[!.]*; do
      [ -e "$rkt_f" ] || continue
      if [ -d "$3/${rkt_f##*/}" ]; then
        for rkt_g in "$rkt_f"/*; do rkt_tool cp -R "$rkt_g" "$3/${rkt_f##*/}/${rkt_g##*/}" || return; done
      else
        rkt_tool cp -R "$rkt_f" "$3/${rkt_f##*/}" || return
      fi
    done
  }

  sed() {
    local rkt_how rkt_text rkt_from=""
    case "$#:$1:${2:-}" in
      '2:1{/^#!/d;}:'*)
        rkt_fork_read "$2" || { rkt_real sed "$@"; return; }
        case "$rkt_text" in '#!'*$'\n'*) rkt_text="${rkt_text#*$'\n'}" ;; '#!'*) rkt_text="" ;; esac
        printf '%s' "$rkt_text"
        return ;;
      '1:s|^\./||:') rkt_how=undotted ;;
      '2:-n:s/^installer=//p') rkt_how=installer ;;
      '2:s/^vendor-check: //:'*) rkt_how=unsaid rkt_from="$2" ;;
      '2:s/^/bin\/vendor: /:'*) rkt_how=said rkt_from="$2" ;;
      '3:-n:2p') rkt_how=second rkt_from="$3" ;;
      '3:-n:1,8{s/^RK_RELEASE_SHA1=\([^ ]*\) .*/\1/p;}') rkt_how=pin rkt_from="$3" ;;
      *) rkt_was_sed "$@"; return ;;
    esac
    if [ -z "$rkt_from" ]; then rkt_sed_lines "$rkt_how"
    elif [ -f "$rkt_from" ] && [ -r "$rkt_from" ]; then rkt_sed_lines "$rkt_how" <"$rkt_from"
    else rkt_real sed "$@"
    fi
  }
  tr() {
    local LC_ALL=C rkt_text rkt_l
    case "$*" in
      '-d [:space:]')
        rkt_fork_read || { echo "vendor-in-fork.sh: tr given a NUL" >&2; return 70; }
        printf '%s' "${rkt_text//[[:space:]]/}" ;;
      '\n \0')
        while IFS= read -r rkt_l; do printf '%s\0' "$rkt_l"; done
        printf '%s' "$rkt_l" ;;
      *) rkt_was_tr "$@" ;;
    esac
  }
  # By bytes alone, and quick for lines all but in order.
  sort() {
    case "${LC_ALL:-} $# ${1:-}" in "C 0 " | "C 1 "[!-]*) ;; *) rkt_real sort "$@"; return ;; esac
    if [ $# = 1 ]; then sort <"$1"; return; fi
    local rkt_l rkt_i rkt_all=()
    while IFS= read -r rkt_l || [ -n "$rkt_l" ]; do
      rkt_i=${#rkt_all[@]}
      while [ "$rkt_i" -gt 0 ] && [[ "${rkt_all[rkt_i - 1]}" > "$rkt_l" ]]; do
        rkt_all[rkt_i]="${rkt_all[rkt_i - 1]}"
        rkt_i=$((rkt_i - 1))
      done
      rkt_all[rkt_i]="$rkt_l"
    done
    [ "${#rkt_all[@]}" = 0 ] || printf '%s\n' "${rkt_all[@]}"
  }
  # The lines of the second alone, both in order.
  comm() {
    [ "$#${1:-}" = 3-13 ] || { rkt_real comm "$@"; return; }
    local LC_ALL=C rkt_a rkt_b rkt_more=1
    {
      IFS= read -r -u 8 rkt_a || rkt_more=""
      while IFS= read -r -u 9 rkt_b; do
        [ -n "$rkt_b" ] || continue
        while [ -n "$rkt_more" ] && [[ "$rkt_a" < "$rkt_b" ]]; do IFS= read -r -u 8 rkt_a || rkt_more=""; done
        if [ -n "$rkt_more" ] && [ "$rkt_a" = "$rkt_b" ]; then IFS= read -r -u 8 rkt_a || rkt_more=""; else printf '%s\n' "$rkt_b"; fi
      done
    } 8<<<"$(<"$2")" 9<<<"$(<"$3")"
  }
  xargs() {
    local rkt_l rkt_all=()
    case "${1:-}" in
      -0)
        shift
        while IFS= read -r -d '' rkt_l; do rkt_all+=("$rkt_l"); done ;;
      # The kit's own paths, a line each, none with a blank or a quote.
      git) while IFS= read -r rkt_l; do rkt_all+=("$rkt_l"); done ;;
      *) rkt_real xargs "$@"; return ;;
    esac
    "$@" "${rkt_all[@]}"
  }

  # A folder's files, and the sums of those named, each in one asking.
  find() {
    local rkt_l rkt_o=""
    case "$*" in '. -type f' | '. -type f ! -path ./SHA256SUMS') ;; *) rkt_was_find "$@"; return ;; esac
    while IFS= read -r rkt_l; do
      case "$#$rkt_l" in '6Regular File ./SHA256SUMS') ;; ?'Regular File '*) rkt_o="$rkt_o${rkt_l#Regular File }"$'\n' ;; esac
    done <<<"$(rkt_tool listed '%HT %N' .)"
    printf '%s' "$rkt_o"
  }
  shasum() {
    if [ "${1:-} ${2:-} ${3:-}" != '-a 256 --' ]; then rkt_tool shasum "$@"; return; fi
    local rkt_l rkt_o="" rkt_asked=("$@")
    shift 3
    while IFS= read -r rkt_l && [ $# -gt 0 ]; do
      if [ "${rkt_l% *}" = "./$1" ]; then
        rkt_o="$rkt_o${rkt_l##* }  $1"$'\n'
        shift
      fi
    done <<<"$(rkt_tool listed '%N %sum' .)"
    # Out of order, or one that isn't there or can't be read.
    case "$#$rkt_o" in 0*unreadable*) ;; 0*) printf '%s' "$rkt_o"; return ;; esac
    rkt_real shasum "${rkt_asked[@]:1}"
  }
  # The first is an assembly, which ends with one line break, and reading it a
  # byte at a time to see that would take longer than all the rest. One that ends
  # otherwise is never the same as its file here.
  cmp() {
    local LC_ALL=C rkt_text rkt_one
    if [ "$#${1:-}" != 3-s ] || [ -f "$2" ]; then rkt_tool cmp "$@"; return; fi
    rkt_one="$(<"$2")"
    [ -e "$3" ] || { echo "cmp: $3: No such file or directory" >&2; return 2; }
    rkt_fork_read "$3" && [ "$rkt_one"$'\n' = "$rkt_text" ]
  }
  # The reader of an app's build lines asks git itself, and ends 3 where git fails,
  # as it does for an app in no repository.
  /usr/bin/perl() {
    if [ "$#${1:-}" = 3- ] && [ -d "$2" ] && ! rkt_in_git "$2"; then return 3; fi
    rkt_real /usr/bin/perl "$@"
  }
  # Whether FILE is a certificate: the real one's answer, once for each file's bytes.
  /usr/bin/openssl() {
    local rkt_k rkt_s=0
    if [ "$#${*:1:5}" != '6x509 -inform DER -noout -in' ] || ! rkt_k="$(rkt_tool shasum -a 256 "$6")"; then rkt_was_openssl "$@"; return; fi
    rkt_k="$rkt_tmp/openssl-said/${rkt_k%% *}"
    if [ ! -f "$rkt_k" ]; then
      rkt_real /usr/bin/openssl "$@" || rkt_s=$?
      echo "$rkt_s" >"$rkt_k"
    fi
    return "$(<"$rkt_k")"
  }
}
