# shellcheck shell=bash
# shellcheck disable=SC2059,SC2016,SC2034,SC2154 # the package script's own lines; rkt_tmp is the spec's, the rest are its to read and set
# What bin/package decides before it builds anything, for the specs about that
# alone: package-core.sh read by a fork of the spec's shell (decide), git, gh and
# make answering as the case gives, and stopped where it would start the gates,
# the jobs and the build. By then it has said which of them it would run, and how
# it would sign. lib/package-in-shell.sh runs the whole of it, in a bash of its own,
# for what comes after that; this starts no program.
#
# The sample app's settings stand over an app folder holding only what is read by
# then. The spec sets rkt_tmp and sources helpers.sh and in-shell.sh before this,
# and runs as /bin/bash, which is the bash bin/package gets on a plain PATH.

export HOME="$rkt_tmp/home" RK_REAL_HOME="$rkt_tmp/home" RKT_HOOKS="$rkt_tmp/hooks.log" RK_SANDBOX=1
mkdir -p "$HOME/Library/Caches" "$rkt_tmp/tmp" "$rkt_tmp/told" "$rkt_tmp/decided/vendor/ReleaseKit/scripts"
# Before PATH is cut down, since the rm it has now is the one used from then on.
rkt_in_shell_start
export PATH="$rkt_tmp/own-rm:/usr/bin:/bin:/usr/sbin:/sbin"
unset BASH_ENV GIT_CONFIG_COUNT MAKEFLAGS MAKELEVEL RK_GATE_ROOT RK_GATE_START RK_GATE_ENVIRONMENT
# Never the folder a setup unpacks the sample app in: these are links to the kit's.
app="$rkt_tmp/decided"
# Each file a link, in a folder of the app's own, since the kit's VERSION is read
# from the folder above.
command ln -s "$rkt_root"/scripts/* "$app/vendor/ReleaseKit/scripts/"
printf '%s\n' v0.0.0 0123456789012345678901234567890123456789 >"$app/vendor/ReleaseKit/VERSION"
echo 0.0.1 >"$app/VERSION"
echo installer=own >"$app/releasekit.conf"
# The sample app's bin/package, its hooks logging that they ran.
printf '%s\n' ". '$rkt_root/test/sample-app/bin/lib/app.sh'" 'RK_MIN_MACOS=14' \
  'RK_PACKAGE_GATES="${RKT_PACKAGE_GATES-syntax}" RK_PACKAGE_JOBS="${RKT_PACKAGE_JOBS-}" RK_RELEASE_SHA1="${RKT_PIN_SET:-}"' \
  'rk_preflight() { echo preflight >>"$RKT_HOOKS"; }' \
  'rkt_build_specs() { echo "build-specs ran" >>"$RKT_HOOKS"; [ "${RKT_BUILD_CHECK:-}" != fail ]; }' \
  '[ -z "${RKT_OLD_CHECKS:-}" ] || rk_checks() { rk_say "an old check"; }' \
  '. "$RK_ROOT/vendor/ReleaseKit/scripts/package-core.sh" "$@"' >"$rkt_tmp/package"

# The checkout's commit and its tree's id, and "yes" when it has changes; what
# make says to releasekit-gate-why, a line each for why and what to change, ""
# for nothing; what to run where the build would start, "" for nothing; and the answer
# that never comes, its shell ending before it prints: why, toolchain or "".
given_commit=1111111111111111111111111111111111111111 given_tree=2222222222222222222222222222222222222222
given_dirty="" given_why="" given_then="" given_lost=""
export given_commit given_tree given_dirty given_why given_then given_lost rkt_tmp

# What bin/package calls, on top of in-shell.sh's tools.
# shellcheck disable=SC2329 # package-core.sh calls them
decided_tools() {
  git() {
    case "$*" in
      "rev-parse HEAD" | *"rev-parse -q --verify HEAD^{commit}") echo "$given_commit" ;;
      *"rev-parse -q --verify HEAD^{tree}") echo "$given_tree" ;;
      "rev-parse --short=12 "*) echo "${3:0:12}" ;;
      *"status --porcelain --untracked-files=normal") [ -z "$given_dirty" ] || echo "?? untracked" ;;
      *) echo "no stand-in answer for: git $*" >&2; return 99 ;;
    esac
  }
  gh() { [ "$*" = "auth status" ]; }
  # gh is asked through it, and the real env would look for a gh on PATH.
  env() {
    [ "${*:1:5}" = "-u GH_TOKEN -u GITHUB_TOKEN gh" ] || { command env "$@"; return; }
    (unset -v GH_TOKEN GITHUB_TOKEN; shift 4; "$@")
  }
  # Found as one on PATH is, in the cases that have it, and never called by then.
  if [ -n "${RKT_OP_HERE:-}" ]; then op() { echo "op was called: $*" >&2; exit 97; }; fi
  swift() { echo "Swift version ${RKT_SWIFT_VERSION:-6.4.4} (stand-in)"; }
  # The real tool's answer, kept from the first time it was asked.
  told() {
    local told_as="$rkt_tmp/told/${*//[\/ ]/_}"
    [ -f "$told_as" ] || command "$@" >"$told_as" 2>/dev/null || true
    [ ! -s "$told_as" ] || printf '%s\n' "$(<"$told_as")"
  }
  dirname() { case "$#$1" in 1?*/*[!/]) printf '%s\n' "${1%/*}" ;; *) command dirname "$@" ;; esac; }
  xcrun() { told xcrun "$@"; }
  xcode-select() { told xcode-select "$@"; }
  sw_vers() { told sw_vers "$@"; }
  realpath() { told realpath "$@"; }
  uname() { told uname "$@"; }
  ls() { told ls "$@"; }
  id() { told id "$@"; }
  date() { told date "$@"; }
  stat() { if [ "$1 $2" = "-f %z %m" ]; then told stat "$@"; else rkt_tool stat "$@"; fi; }
  sed() {
    local sed_line
    [ "$*" = 's/,/, /g' ] || { command sed "$@"; return; }
    while IFS= read -r sed_line; do printf '%s\n' "${sed_line//,/, }"; done
  }
  tr() {
    local tr_text=""
    [ "$*" = "-d [:space:]" ] || { command tr "$@"; return; }
    IFS= read -r -d '' tr_text || true
    printf '%s' "${tr_text//[[:space:]]/}"
  }
  # make is asked only why a gate wouldn't run as written, into a file of its
  # own. A record holds the real one, found on PATH, where it is never started.
  make() { printf '%s\n' "$given_why" >"$RK_GATE_WHY"; }
  command() { if [ "$*" = "-v make" ]; then type -P make; else builtin command "$@"; fi; }
  mktemp() {
    case "$*" in
      */releasekit-gate-why.*) [ "$given_lost" = why ] || echo "$rkt_tmp/why" ;;
      */sample-tool-package.*) echo "$rkt_tmp/log" ;;
      *) command mktemp "$@" ;;
    esac
  }
  if [ "$given_lost" = toolchain ]; then printf() { case "$1" in "macos "*) exit 0 ;; *) builtin printf "$@" ;; esac; }; fi
  # Where the gates, the jobs and the build would start.
  mkdir() {
    [ "$*" = "-p $rkt_tmp/log/jobs" ] || { command mkdir "$@"; return; }
    if [ -n "$given_then" ]; then $given_then; fi
    echo "the build would start here"
    exit 0
  }
}
{ declare -f decided_tools; echo decided_tools; } >"$rkt_tmp/decided-tools"

# bin/package with ARGS, by default --local --sign adhoc, in the app, with each
# ENV set: its output in $rkt_tmp/out, its status in rkt_status. Never in an if,
# a || or a &&, where bash would ignore the script's set -e.
# Usage: decide [ENV=VALUE]... [-- ARGS...]
decide() {
  : >"$RKT_HOOKS"
  # A spec stopped meanwhile ends the fork (rkt_stop_held). Until then nothing this
  # shell runs, its trap's rm among it, may ask the file tools the fork is asking:
  # each would read the other's answer, and both wait for good.
  rkt_waits=1
  (
    rkt_waits=""
    set +euo pipefail
    while [ $# -gt 0 ] && [ "$1" != -- ]; do export "${1?}"; shift; done
    if [ $# -gt 0 ]; then shift; else set -- --local --sign adhoc; fi
    # shellcheck disable=SC2046 # a word each
    unset -f $(compgen -A function rk_)
    decided_tools
    export RK_ROOT="$app"
    cd "$app" || exit 98
    # shellcheck source=/dev/null
    . "$rkt_tmp/package" "$@"
  ) >"$rkt_tmp/out" 2>&1 </dev/null &
  rkt_held_run=$!
  rkt_status=0
  wait "$rkt_held_run" || rkt_status=$?
  rkt_held_run="" rkt_waits=""
}
# It got to where the build starts; it refused, with STATUS, before that.
would_build() { if [ "$rkt_status" != 0 ]; then rkt_says "status 0, not $rkt_status"; else rkt_says "the build would start here"; fi; }
refused() {
  if [ "$rkt_status" != "$1" ]; then rkt_says "status $1, not $rkt_status"; else rkt_not_says "the build would start here"; fi
}
# How many of RKT_HOOKS's lines are LINE. Usage: hooked LINE
hooked() {
  local hooked_line hooked_n=0
  while IFS= read -r hooked_line; do [ "$hooked_line" != "$1" ] || hooked_n=$((hooked_n + 1)); done <"$RKT_HOOKS"
  echo "$hooked_n"
}

# The store of records, and GATE's record for the checkout as it is given, its
# BY "tree" or "commit", written as gate-record writes one, with this machine's
# toolchain. Usage: record GATE BY [COVERED]...
records="$HOME/Library/Caches/ReleaseKit/gate-records"
record() {
  (
    decided_tools
    # shellcheck source=SCRIPTDIR/../../scripts/gates.sh
    . "$rkt_root/scripts/gates.sh"
    rk_gate_write "$1" "$given_commit $given_tree" "$2" "$(rk_gate_kit "$app/vendor/ReleaseKit/scripts")" \
      "$(rk_gate_toolchain)" "${@:3}"
  )
}
trusted_line="==> Passed before, on this same tree (commit ${given_commit:0:12}), so not run again:"
