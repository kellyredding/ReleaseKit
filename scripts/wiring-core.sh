# shellcheck shell=bash
# What wiring-check has the shell read that runs an app's bin/package or bin/release,
# before the app's script: when that script sources a core, this runs in the core's
# place and hands the shell to ReleaseKit's own program (app-half.sh), which reads the
# app's names and loads its sources as the core would, and ends it. Nothing builds,
# signs, tags or publishes. RKW_DIR is the folder of the scripts, RKW_CALLED a file
# for what was called that may not be, and RKW_ASKS the program's descriptor.
#
# The app's own settings files are sourced through a function here, so a
# declare or local at their top level would make a variable of that
# function's: like an installed source, they use none.

# Nothing read while settings load may reach 1Password or a keychain.
rkw_called() { printf '%s' "$1" >"$RKW_CALLED"; echo "wiring-check: $1 was called" >&2; exit 97; }
op() { rkw_called op; }
security() { rkw_called security; }

# The app's script sources its own files as it would; a core it sources ends here.
.() {
  case "${1-}" in
    release-core.sh|*/release-core.sh|package-core.sh|*/package-core.sh) rkw_core "$1"; exit 0 ;;
  esac
  builtin . "$@"
}
# shellcheck source=/dev/null # the app's own files
source() { . "$@"; }

# Usage: rkw_core CORE, the core's path as the app's script names it.
rkw_core() {
  # shellcheck disable=SC2034 # read by the program
  rkw_named="$1"
  set +e
  RK_ROOT="${RK_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
  # shellcheck source=SCRIPTDIR/app-half.sh
  builtin . "$RKW_DIR/app-half.sh"
  rk_app_half_joined wiring-check "$RKW_ASKS"
}

# What the program runs here: one of the kit's files, read, and the core's own words,
# which a source another app installs calls.
# shellcheck disable=SC2329 # run by the program
{
  rkw_load() { builtin . "$1"; }
  rkw_speaks() {
    rkw_who="$1"
    rk_say() { printf '==> %s\n' "$*" >&2; }
    rk_die() { printf '%s: %s\n' "$rkw_who" "$*" >&2; exit 1; }
    rk_usage_die() { echo "$rkw_who: $*" >&2; exit 2; }
  }
}
