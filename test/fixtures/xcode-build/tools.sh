# shellcheck shell=bash
# shellcheck disable=SC2329 # called by what is under test
# What xcode-build calls besides lib/in-shell.sh's tools and the stand-ins of
# stand-ins.sh, as functions of its own shell for xcode-build-spec, which sources
# this after both. The kit's other scripts only note how they were called, then do
# what a build needs of them: each has a spec of its own, and the spec's whole runs
# start the real ones. bash takes a path for a function's name, so a tool named by
# its path is one here too. RKT_KIT and RKT_REPO are the kit and the app's
# repository.

case "$RKT_KIT$RKT_REPO" in
  *[!A-Za-z0-9._/+-]*) echo "xcode-build/tools.sh: no function can stand in for a script at a path with such a character: $RKT_REPO" >&2; exit 70 ;;
esac
eval "$RKT_KIT/bin/clean-env() { called \"clean-env \$1\"; \"\$@\"; }"
eval "$RKT_KIT/test/saved-env() { as_saved_env \"\$@\"; }"
eval "$RKT_KIT/scripts/xcode-outside() { as_outside \"\$@\"; }"
eval "$RKT_KIT/scripts/js-check() { as_js_check \"\$@\"; }"
eval "$RKT_REPO/bin/package() { package \"\$@\"; }"
as_saved_env() {
  local looked=""
  while [ "$1" != -- ]; do looked+=" $1"; shift; done
  shift
  called "saved-env$looked"
  "$@"
}
# What is outside, a line each: RKT_OUTSIDE's, and RKT_RESOLVED's too once it is
# given what Xcode resolved. Outside the app's own folder: RKT_BESIDE's.
as_outside() {
  called "outside ${*//"$RKT_REPO"/REPO}"
  if [ "$1" = . ]; then printf '%s' "${RKT_BESIDE:-}"; return; fi
  printf '%s' "${RKT_OUTSIDE:-}"
  [ $# -lt 3 ] || printf '%s' "${RKT_RESOLVED:-}"
}
# The folders it is given, each in brackets; RKT_JS_FAILS is a mistake it finds.
as_js_check() {
  called "js-check$(printf ' [%s]' "$@")"
  [ -z "${RKT_JS_FAILS:-}" ] || { echo "$RKT_JS_FAILS" >&2; return 1; }
}

# The lock is noted and had, unless RKT_LOCKS asks for the real one; "never" ends
# one that would wait, which has said so, rather than let it look again for ever.
# What looks for a running app gets lsof's real answer, or RKT_LSOF's made-up one.
/usr/bin/perl() {
  case "$1,${RKT_LOCKS:-}" in
    -e,) called "lock $3" ;;
    -e,never) command /usr/bin/perl -e "${2//select(undef, undef, undef, 0.2)/exit 3}" "${@:3}" ;;
    -e,*) command /usr/bin/perl "$@" ;;
    *) if [ -n "${RKT_LSOF:-}" ]; then command /usr/bin/perl "$@"; else while read -r _; do :; done; fi ;;
  esac
}
/usr/sbin/lsof() {
  called lsof
  case "${RKT_LSOF:-}" in real) command /usr/sbin/lsof "$@" ;; *) printf '%s' "${RKT_LSOF:-}" ;; esac
}
/usr/libexec/PlistBuddy() { [ -f "$3" ] && echo "Example Tool"; }

# What a build is told to --run. Usage: ran WORD...: says what it was given and how
# it found things, and returns RKT_RAN.
ran() {
  local there=gone
  [ ! -x build/Build/Products/Debug/Smoke ] || there=there
  called "ran $*, $# words, its program $there, git entries ${GIT_CONFIG_COUNT:-0}"
  return "${RKT_RAN:-0}"
}
# Runs until RKT_RELEASE is there, then says so if PROGRAM still is. Usage: holds PROGRAM
holds() {
  : >"$RKT_HELD"
  until_there "$RKT_RELEASE"
  [ -x "$1" ] && echo "still there"
}
# xcode-build again, from inside the one that runs this. Usage: nested WORD...
# shellcheck source=SCRIPTDIR/../../../scripts/xcode-build
nested() { (. "$RKT_TOOL" "$@"); }

# RKT_TOP is git's idea of the repository's folder: RKT_REPO, or none when empty.
git() {
  ! given GIT_DIR || called "git was given GIT_DIR"
  [ -n "${RKT_TOP-$RKT_REPO}" ] && echo "${RKT_TOP-$RKT_REPO}"
}
env() {
  if [ "${1:-}" = -u ]; then
    (while [ "${1:-}" = -u ]; do unset "$2"; shift 2; done; "$@")
  elif [ "${1:-} ${4:-} ${5:-}" = "-i bash -c" ] && [ -z "${RKT_INSTALLER:-}" ]; then
    # env -i HOME=… PATH=… bash -c TEXT _ FILE NAME…, which reads what an app's
    # install.app.sh sets (settings.sh), in a subshell of this one with those names
    # unset. With RKT_INSTALLER=real, and in the part whole, it is a bash of its own.
    (text="$6"; shift 7; for name in "${@:2}"; do unset "$name"; done; set +euo pipefail; eval "$text")
  else
    rkt_real env "$@"
  fi
}

# The build's tee, in this shell: the subshell that would become it is known by its
# trap, and copies what it reads to the log and on, in place of the exec that would
# follow. Only where its line in the script still ends in that very tee, so any other
# is the real one's to answer; as with RKT_TEE=real, which a build a signal stops has,
# and in the part whole.
# shellcheck disable=SC2031,SC2064 # rkxb_log is the script's; the words are handed on
trap() {
  builtin trap "$@"
  [ "${FUNCNAME[1]:-},$*" = "source, INT TERM HUP" ] && [ -n "${rkxb_log:-}" ] && [ -z "${RKT_TEE:-}" ] || return 0
  local line="" here
  mapfile -t -s "$((BASH_LINENO[0] - 1))" -n 1 here <"${BASH_SOURCE[1]}"
  [[ "${here[0]:-}" == *"(trap '' INT TERM HUP; exec tee \"\$rkxb_log\") ||"* ]] || return 0
  while IFS= read -r line; do printf '%s\n' "$line"; printf '%s\n' "$line" >&9; done 9>"$rkxb_log"
  [ -z "$line" ] || { printf '%s' "$line"; printf '%s' "$line" >>"$rkxb_log"; }
  exit 0
}

cat() {
  if [ $# != 1 ]; then rkt_real cat "$@"
  elif [ -f "$1" ]; then printf '%s\n' "$(<"$1")"
  else echo "cat: $1: No such file or directory" >&2; return 1
  fi
}
tr() {
  local said=""
  [ "$*" = "-d [:space:]" ] || { rkt_real tr "$@"; return; }
  IFS= read -r -d '' said || true
  printf '%s' "${said//[[:space:]]/}"
}
# What a project holds stands for its checksums, unless RKT_SUMS asks for real ones.
find() {
  local file
  [ "${2:-} ${3:-},${RKT_SUMS:-}" = "-type f," ] || { rkt_real find "$@"; return; }
  for file in "$1/project.pbxproj" "$1/project.xcworkspace/contents.xcworkspacedata" "$1"/xcshareddata/xcschemes/*; do
    [ ! -f "$file" ] || printf '%s: %s\n' "$file" "$(<"$file")"
  done
}
# With real sums, sort -k 2 as rkxb_sums asks it, by byte and from the first blank.
sort() {
  local LC_ALL=C one i all=()
  if [ -z "${RKT_SUMS:-}" ]; then
    while IFS= read -r one; do printf '%s\n' "$one"; done
    return 0
  fi
  [ "$*" = "-k 2" ] || { rkt_real sort "$@"; return; }
  while IFS= read -r one; do
    for ((i = ${#all[@]}; i > 0; i--)); do
      [[ "${all[i - 1]#* }" > "${one#* }" ]] || break
      all[i]="${all[i - 1]}"
    done
    all[i]="$one"
  done
  [ "${#all[@]}" = 0 ] || printf '%s\n' "${all[@]}"
}
# What asks a project whether it takes packages, and a log whether the Metal tools
# moved, and then whether it says so already.
grep() {
  local line met=1
  case "$#$1" in
    3-qE) [ ! -f "$3" ] || { [[ "$(<"$3")" =~ $2 ]]; return; } ;;
    3-q)
      if [ "$2" = 'unable to spawn process.*MetalToolchain' ] && [ -f "$3" ]; then
        while IFS= read -r line || [ -n "$line" ]; do
          [[ "$line" != *"unable to spawn process"*MetalToolchain* ]] || return 0
        done <"$3"
        return 1
      fi ;;
    3-F)
      if [ "$2" = -- ]; then
        while IFS= read -r line || [ -n "$line" ]; do
          [[ "$line" != *"$3"* ]] || { printf '%s\n' "$line"; met=0; }
        done
        return "$met"
      fi ;;
  esac
  rkt_real grep "$@"
}
tail() {
  local all i
  [ "$#${1:-} ${2:-}" = "3-n 40" ] && [ -f "$3" ] || { rkt_real tail "$@"; return; }
  mapfile -t all <"$3"
  for ((i = ${#all[@]} > 40 ? ${#all[@]} - 40 : 0; i < ${#all[@]}; i++)); do printf '%s\n' "${all[i]}"; done
}

# RKT_MISSING is a stand-in this machine doesn't have.
[ -z "${RKT_MISSING:-}" ] || unset -f "$RKT_MISSING"
