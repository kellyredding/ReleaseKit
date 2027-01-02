# shellcheck shell=bash
# shellcheck disable=SC2154,SC2329 # the app's settings, set before this is sourced; the program calls each rkp_ function
# Packages an app: once the app's checks pass, builds its artifacts, signs
# each, and writes one archive for its install.sh:
#
#   <out>/RK_ASSET
#   <out>/RK_ASSET.sha256
#
# The archive holds one folder, RK_TOOL, with bin/<each binary>, each .app
# bundle, the paths RK_STAGED_PATHS names, VERSION and manifest.json. Sourced,
# with the script's own arguments, by the app's bin/package:
#
#   . "$root/vendor/ReleaseKit/scripts/package-core.sh" "$@"
#
# ReleaseKit's own program decides and does it all
# (Sources/ReleaseTools/Packaging); this shell is the app's half of it, which
# holds the settings and the hooks and runs each hook it is asked for
# (app-half.sh).
#
# The app sets first, with an assembled installer each of the names
# install.app.sh shares (RK_TOOL, RK_DISPLAY_NAME, RK_REPO, RK_ASSET,
# RK_IDENTITY, RK_MIN_MACOS, RK_ARCHS, RK_BINARIES, RK_HELPERS,
# RK_PRIVACY_GRANTS and RK_LAUNCH_SERVICES) once, there; set as well where this
# sees it, a name must be the same words:
#
#   RK_TOOL              its name: the archive's folder, and its main binary
#   RK_ASSET             the archive's name, as its releases carry it
#   RK_BINARY_ID_PREFIX  each binary is signed as RK_BINARY_ID_PREFIX.<its
#                        name>; each bundle's CFBundleIdentifier is this prefix
#                        or starts with it and a dot
#   RK_MIN_MACOS         the oldest macOS release it runs on (a major version)
#   RK_BUILD_MIN_MACOS   the oldest it builds on (optional; default
#                        RK_MIN_MACOS)
#   RK_TOOLS             the commands its checks and build need, beyond the
#                        core's own (optional)
#   RK_XCODE_COMPONENTS  Xcode's components its build needs, each refused in
#                        the preflight, and by --xcode-components, unless
#                        xcodebuild -showComponent says it is installed
#                        (optional)
#   RK_DISPLAY_NAME      its name in messages (optional; default RK_TOOL)
#   RK_SIGNING_LABEL     what is signed, to whoever approves the signing
#                        (optional; default RK_DISPLAY_NAME)
#   RK_SIGNING_PROGRESS_LABEL  what the "Signing LABEL (op)" line names
#                        (optional; default RK_SIGNING_LABEL)
#   RK_BINARY_COPIES     COPY=SOURCE words: bin/COPY is a copy of the signed
#                        binary SOURCE, made after signing, carrying its
#                        signature (optional)
#   RK_STAGED_PATHS      SRC=DEST words: SRC, under the app's root, staged as
#                        DEST in the archive folder, as it is and unsigned
#                        (optional)
#   RK_ALLOWED_LIBRARY_ROOTS  roots under Homebrew or /usr/local an artifact
#                        may load libraries from (optional; default none)
#   RK_ENTITLEMENTS      IDENTIFIER=PLIST words: the code signed as IDENTIFIER
#                        carries PLIST's entitlements, with the hardened
#                        runtime, PLIST under the app's root (optional)
#   RK_HELPERS           binaries in bin/ that only the app's own commands run,
#                        never RK_TOOL (optional). releasekit-update among them
#                        is ReleaseKit's update helper, built here from
#                        vendor/ReleaseKit with swift for RK_ARCHS (default
#                        arm64) and RK_MIN_MACOS, its settings written
#                        into the manifest as "update" from RK_REPO, RK_ASSET,
#                        RK_DISPLAY_NAME, fetch and:
#     RK_UPDATE_INSTALLS        what an install replaces, for its help; a
#                               newline starts another line (required)
#     RK_UPDATE_COMMAND         what the user types (default "RK_TOOL update")
#     RK_UPDATE_MARKERS         files that make a checkout the app's (default
#                               "bin/package install.sh")
#                        Any other helper is a binary the app's builds make.
#   RK_PRIVACY_GRANTS    the privacy grants its bundles hold, words:
#                        full-disk-access, recorded in the manifest for
#                        releasekit-update --doctor (optional)
#   RK_LAUNCH_SERVICES   whether its installer registers its bundles with
#                        Launch Services, true or false, recorded in the
#                        manifest for releasekit-update --doctor (optional;
#                        unset, false with an assembled installer, and with one
#                        of the app's own not recorded)
#   RK_PACKAGE_GATES     the app's checks before signing, make targets, run
#                        beside the build; one a gate's record says passed on
#                        this very tree isn't run again (optional)
#   RK_PACKAGE_JOBS      the app's builds, make targets, run side by side beside
#                        the gates and releasekit-update every time, which no
#                        gate's record skips: each program or bundle it ships,
#                        whose path rk_build then prints, and one
#                        rk_after_build runs, its smoke test's say (optional)
#
# Its hooks and jobs read RK_INSTALL_TEST: true in the run bin/install-test
# starts, false in every other. Its hooks, gates, jobs and build run with
# MACOSX_DEPLOYMENT_TARGET exported as RK_MIN_MACOS.0, whatever the
# environment held, so a build that names no macOS of its own aims at the
# oldest the app runs on.
#
# and defines:
#
#   rk_build    prints the path of each artifact RK_PACKAGE_JOBS built,
#               optimized, one a line, and nothing else on stdout: a binary, or
#               a .app bundle, which the core stamps with VERSION and the
#               commit. Each path's target is one of those jobs, and phony, or
#               an earlier build's file ships, or, from a build of
#               ReleaseKit's, is refused. It runs beside them, so it doesn't
#               look at the files: the core does, once every job has passed. An
#               app with one short build may run it here instead
#
# and, optionally:
#
#   rk_preflight          more of what this machine needs to build a release,
#                         run with --preflight and before every build; a
#                         non-zero status refuses the build
#   rk_manifest_fields VERSION
#                         prints manifest fields of the app's own, one a line,
#                         each "key": <one line of JSON>; asked before
#                         anything is signed
#   rk_binary_version NAME
#                         prints bin/NAME's version, X.Y.Z, for the manifest's
#                         binary_versions (RK_TOOL's is VERSION's, and a
#                         helper has none); nothing leaves it out
#   rk_after_build ARTIFACT...
#                         a step of the app's own once every job has ended
#                         (the build, releasekit-update, the gates), before
#                         anything is signed: given each path rk_build
#                         printed, and RK_UPDATE_BUILT, the built helper's
#                         path (empty without one); its output logged, and a
#                         non-zero status stops the packaging with it
#
# with the signing settings signing-env.sh lists. The package gates, the app's
# builds, rk_build and releasekit-update run side by side, each a job with a log
# of its own, rk_build's named build, all with gh's GitHub sign-in lent to git
# (git-credentials.sh); rk_say prints a step's line, rk_run_logged NAME
# COMMAND... keeps a step's output in a log shown only when it fails,
# rk_gate_check NAME COMMAND... runs a check inside rk_build that a gate's record
# of NAME stands in for, and writes one when it passes on a clean commit, and
# RK_LOG_DIR holds those logs, a job's in its jobs folder (jobs/NAME.log). rk_say
# writes to file descriptor 3, which reaches the terminal from every hook and
# job; a command may write there itself (>&3). The app's root is RK_ROOT, by
# default the folder above its bin/package; VERSION there holds X.Y.Z, and
# releasekit.conf its choices (settings.sh).

rkp_dir="${BASH_SOURCE[0]%/*}"
[[ "${BASH_SOURCE[0]}" == */* ]] || rkp_dir=.
rkp_dir="$(cd "${rkp_dir:-/}" && pwd)"
rkp_bin="${0%/*}"
[[ "$0" == */* ]] || rkp_bin=.
RK_ROOT="${RK_ROOT:-$(cd "$rkp_bin/.." && pwd)}"
# shellcheck source=SCRIPTDIR/program.sh
. "$rkp_dir/program.sh"
# shellcheck source=SCRIPTDIR/app-half.sh
. "$rkp_dir/app-half.sh"
# shellcheck source=SCRIPTDIR/settings.sh
. "$rkp_dir/settings.sh"
# shellcheck source=SCRIPTDIR/git-credentials.sh
. "$rkp_dir/git-credentials.sh"
# shellcheck source=SCRIPTDIR/side-by-side.sh
. "$rkp_dir/side-by-side.sh"
# shellcheck source=SCRIPTDIR/checkout-current.sh
. "$rkp_dir/checkout-current.sh"

# --- What the app's hooks may call --------------------------------------------

rk_say() { printf '==> %s\n' "$*" >&3; }
rk_die() { printf 'bin/package: %s\n' "$*" >&2; exit 1; }

# Build tools are loud on stderr even when they succeed.
rk_run_logged() {
  local name="$1"; shift
  local log="$RK_LOG_DIR/$name.log"
  if ! "$@" > "$log" 2>&1; then
    tail -40 "$log" >&2
    rk_sbs_metal_moved "$log" >&2
    rk_die "$name failed; nothing was packaged or signed. Full log: $log"
  fi
}

# A check of the app's own that rk_build runs, held to a gate's record as a
# package gate is: on a clean tree, a record of NAME for this tree, kit and
# toolchain (and, in a release's --fresh run, written since it began) stands
# in for it, said in one line; otherwise COMMAND runs, bare, so a failure
# fails the build, and once it passes on the clean tree it ran on, NAME's
# record is written, which a gate or a later package then trusts. It is trusted
# by commit (BuildCheck, in the program, says why).
# Usage: rk_gate_check NAME COMMAND...
rk_gate_check() {
  local rkp_check="$1" rkp_head rkp_asked
  shift
  [[ "$rkp_check" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || rk_die "rk_gate_check takes a name a make target could have, not '$rkp_check'"
  (( $# > 0 )) || rk_die "rk_gate_check $rkp_check names no command to run"
  rkp_asked=("${rkp_dir%/scripts}" "$RK_ROOT" "${RK_TOOLS:-}" "${rkp_since:-0}" "$rkp_check")
  rkp_head="$("$rk_program_at" package-check asks "${rkp_asked[@]}")"
  [[ "$rkp_head" != trusted ]] || return 0
  "$@"
  [[ -z "$rkp_head" ]] || "$rk_program_at" package-check passed "${rkp_asked[@]}" "$rkp_head"
}

# --- What the program asks for ------------------------------------------------

rkp_has() { command -v "$1" >/dev/null; }
rkp_preflight() { cd "$1"; rk_preflight; }
# What rk_build prints goes to FILE. Usage: rkp_build FILE
rkp_build() { rk_build >"$1"; }
# Usage: rkp_after_build HELPER ARTIFACT...
rkp_after_build() {
  export RK_UPDATE_BUILT="$1"
  shift
  rk_after_build "$@"
}

# Signing, which is shell still, each asked by PackageSigning alone. The names
# signing-env.sh reads are the app's, and what it loads stays in this shell, a
# key source's hooks among it.
# shellcheck source=SCRIPTDIR/signing-env.sh
rkp_sign_env() { . "$rkp_dir/signing-env.sh"; }
# An installed key source, loaded; whether there is one is no failure.
rkp_sign_load() { rk_key_source_load || true; }
# Whether a key source could take this signing now.
rkp_sign_can_take() { rk_key_source_can_take "$RK_SIGNING_NAME"; }
# Each exits 2, saying what is missing.
rkp_sign_settings() { rk_require_signing_env bin/package; }
rkp_sign_pin() { rk_require_pin bin/package; }
# Usage: rkp_sign op|adhoc ARTIFACT...
rkp_sign() {
  # shellcheck source=SCRIPTDIR/sign.sh
  . "$rkp_dir/sign.sh"
  rk_sign "$@"
}

rk_app_half bin/package "${rkp_dir%/scripts}" package "${rkp_dir%/scripts}" "$RK_ROOT" "$PPID" "$@"
