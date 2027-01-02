# shellcheck shell=bash
# shellcheck disable=SC2154 # the app's settings, set before this is sourced
# Builds the app for another platform, signed with its release key: the
# keystore from 1Password at this machine, or from the app's key source, checked
# against the pin before the build sees it, in a folder of the run's own under
# TMPDIR, removed when it ends. ReleaseKit's own program does it
# (Sources/ReleaseTools/Signing), and asks this shell for the build and the key.
# Sourced last, with the script's own arguments, by the app's build script:
#
#   . "$root/vendor/ReleaseKit/scripts/keystore-core.sh" "$@"
#
# The app sets the signing settings signing-env.sh lists that locate the
# account, RK_KEY_SOURCE_PATH if it loads a key source, keystore.sh's
# RK_KEYSTORE_ names, and here alone:
#
#   RK_KEYSTORE_ARTIFACTS  each file the build makes to be installed: a bash
#                          array, one path an element, a space in one allowed, or
#                          words; a relative one under the app's root. Removed
#                          before anything else, and again unless the build
#                          passes, so what is there is always what was just
#                          built, for whatever installs it. A build that passes
#                          and makes one of them not fails. Each a file inside
#                          the app's own folder, no link on the way to it
#                          (required, for --throwaway too)
#
# and defines:
#
#   rk_keystore_build   runs the build, which reads the keystore's path and
#                       password from the variables RK_KEYSTORE_FILE_VAR and
#                       RK_KEYSTORE_PASSWORD_VAR name, both exported, with no
#                       OP_ variable left; in a subshell under set -e, its
#                       output the terminal's. RK_KEYSTORE_THROWAWAY is true for
#                       a key made for the run, false otherwise
#
# --throwaway builds with a key made for the run and deleted after it, never
# reading 1Password or a key source: what it makes is signed by a certificate
# nothing pins.
#
# Exits with the build's status; 2 for a setting or an option it can't take;
# 1 for a refusal, or a build that passed without making its files; or the key
# source's own status, unchanged.

rkks_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=SCRIPTDIR/program.sh
. "$rkks_dir/program.sh"
# shellcheck source=SCRIPTDIR/app-half.sh
. "$rkks_dir/app-half.sh"

# The build, in a shell of its own, which alone has the key and no OP_ variable.
# Usage: rkks_build FILE-VAR FILE PASSWORD-VAR PASSWORD
# shellcheck disable=SC2329 # the program asks for it by name
rkks_build() {
  local rkks_name
  export "$1=$2" "$3=$4"
  for rkks_name in ${!OP_@}; do unset "$rkks_name"; done
  rk_keystore_build
}

rk_app_half "${0##*/}" "${rkks_dir%/scripts}" keystore "${0##*/}" "$rkks_dir" "$(dirname "$0")" "$@"
