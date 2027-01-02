# shellcheck shell=bash
# shellcheck disable=SC2154 # the app's settings, set before this is sourced
# Releases the version in the app's VERSION: runs its checks, packages a signed
# archive, verifies it, installs it in a throwaway home with the app's make
# install-test, then tags vX.Y.Z and publishes a GitHub release marked latest
# with the archive and the notes in release-notes/vX.Y.Z.md, which must already
# be committed. ReleaseKit's own program does it (Sources/ReleaseTools/Release):
# this is the app's half, whose settings and hooks it asks for. Sourced, with the
# script's own arguments, by the app's bin/release:
#
#   . "$root/vendor/ReleaseKit/scripts/release-core.sh" "$@"
#
# The app sets first, with an assembled installer each of the names
# install.app.sh shares (RK_TOOL, RK_DISPLAY_NAME, RK_REPO, RK_ASSET,
# RK_IDENTITY, RK_MIN_MACOS, RK_ARCHS, RK_BINARIES, RK_HELPERS,
# RK_PRIVACY_GRANTS and RK_LAUNCH_SERVICES) once, there, where they are read
# first:
#
#   RK_TOOL              its name: the archive's folder, and its main binary,
#                        which must answer --version with "RK_TOOL X.Y.Z"
#   RK_DISPLAY_NAME      its name in the release's title, the tag's message
#                        and the messages (optional; default RK_TOOL)
#   RK_DESCRIPTION_NOUN  what the release's description calls it, as in "NOUN
#                        is self-signed" (optional; default RK_DISPLAY_NAME)
#   RK_REPO              owner/name on GitHub
#   RK_ASSET             the archive's name, as bin/package writes it
#   RK_IDENTITY          the signing identity's common name, its pin
#                        RK_RELEASE_SHA1 or the certificate RK_CERTIFICATE
#                        (signing-env.sh), which an assembled install.sh must
#                        pin too, if it pins
#   RK_BINARY_ID_PREFIX  each binary is signed as RK_BINARY_ID_PREFIX.<its name>
#   RK_MIN_MACOS         the oldest macOS release it runs on, for the notes
#   RK_ARCHS             the architectures it runs on, for the notes: arm64,
#                        x86_64 or both (optional; default arm64)
#                        Both, with an assembled installer, are read from
#                        install.app.sh, where they are set once.
#   RK_VERSION_CHECK     a file whose version must match VERSION: its top-level
#                        version: key's, quoted or not, or without one its
#                        first "X.Y.Z" (optional)
#   RK_RELEASE_BRANCH    the branch releases are made from (default main)
#   RK_RECORD_LINE       a line that ends the description and the tag's
#                        message (optional; rk_approve may set it)
#   RK_APPROVAL_NAMES    the names words approving a release must use, comma-
#                        separated (optional; default RK_DISPLAY_NAME and
#                        RK_TOOL; approval.sh)
#   RK_APPROVAL_OTHER_APPS  other apps' names those names could be taken for a
#                        word of, which such words name instead (optional;
#                        approval.sh)
#   RK_APPROVAL_SOURCE_PATH  where an installed approval source lives, whose
#                        file defines rk_app_option and rk_approve
#                        (optional; approval-source-load.sh)
#   RK_BINARY_COPIES, RK_STAGED_PATHS, RK_ALLOWED_LIBRARY_ROOTS, RK_ENTITLEMENTS
#                        as bin/package takes them (package-core.sh)
#   RK_RELEASE_GATES     every check the release runs before packaging, make
#                        targets, side by side; one a gate's record says passed
#                        on this very tree isn't run again (gates.sh)
#
# with the signing settings signing-env.sh lists, and, optionally, defines:
#
#   rk_app_option OPTION [VALUE]
#       Takes an option the core doesn't know: returns 0 having set
#       RK_OPTION_TAKES to 1 (the option alone) or 2 (and its value), or
#       non-zero when it doesn't know it either.
#   rk_approve DRY_RUN TOOL VERSION
#       Runs before anything else can refuse the release, DRY_RUN being true
#       or false. A non-zero return refuses it; a line it leaves in
#       RK_RECORD_LINE ends the description and the tag's message. The whole
#       message it takes as approval and the words quoted from it are held to
#       naming the app together with rk_refuse_unless_named (approval.sh, over
#       RK_APPROVAL_NAMES). Without it, or an approval source's, a real
#       release goes on only on yes typed at the terminal, never in an
#       agent's shell.
#   rk_verify PKG VERSION
#       Runs once ReleaseKit's own verification of the archive passes, before
#       anything is tagged, with PKG the unpacked archive folder. Exit 0 to go
#       on; anything else stops the release, its own output saying why.
#   rk_description_preamble VERSION
#       Prints Markdown that goes after the install steps and before the
#       release notes in the release's description. Never how to update: the
#       description says that itself, after this, for an app that ships
#       releasekit-update.
#
# RK_HELP, when set, is printed after the core's own help. rk_say prints a
# step's line to file descriptor 3, which reaches the terminal from every hook;
# a command may write there itself (>&3). Each gate's output is kept in a log
# of its own, shown only when it fails.

# Each folder as dirname finds it, in bash: "." for a bare name.
rkr_bin="${0%/*}"
[[ "$0" == */* ]] || rkr_bin=.
RK_ROOT="${RK_ROOT:-$(cd "$rkr_bin/.." && pwd)}"
rkr_dir="${BASH_SOURCE[0]%/*}"
[[ "${BASH_SOURCE[0]}" == */* ]] || rkr_dir=.
rkr_dir="$(cd "${rkr_dir:-/}" && pwd)"
# shellcheck source=SCRIPTDIR/program.sh
. "$rkr_dir/program.sh"
# shellcheck source=SCRIPTDIR/app-half.sh
. "$rkr_dir/app-half.sh"
# shellcheck source=SCRIPTDIR/approval.sh
. "$rkr_dir/approval.sh"
# shellcheck source=SCRIPTDIR/approval-source-load.sh
. "$rkr_dir/approval-source-load.sh"

# A step's line goes where this script's own output goes, whatever a hook's
# output is logged or captured into.
exec 3>&1
rk_say() { printf '==> %s\n' "$*" >&3; }
rk_die() { printf 'bin/release: %s\n' "$*" >&2; exit 1; }
rk_usage_die() { echo "bin/release: $*" >&2; exit 2; }

# --- What the program asks of the kit's own shell -----------------------------

# What signing needs and the pin it is held to, its values left in this shell.
# shellcheck disable=SC2329 # the program asks for each of these by name
rkr_signing_ready() {
  # shellcheck source=SCRIPTDIR/signing-env.sh
  . "$rkr_dir/signing-env.sh"
  rk_require_signing_env bin/release
  rk_require_pin bin/release
}
# Usage: rkr_gates_run LOGS GATE...
# shellcheck disable=SC2329
rkr_gates_run() {
  # shellcheck source=SCRIPTDIR/side-by-side.sh
  . "$rkr_dir/side-by-side.sh"
  # In a shell of its own, so the app's own rk_job, if any, is untouched.
  rk_job() { make --no-print-directory "$1"; }
  rk_side_by_side "$@"
}

set -euo pipefail
rk_app_half bin/release "${rkr_dir%/*}" release "${rkr_dir%/*}" "$RK_ROOT" "$@"
