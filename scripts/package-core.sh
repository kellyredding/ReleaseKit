# shellcheck shell=bash
# shellcheck disable=SC2154 # the app's settings, set before this is sourced
# Packages an app: once the app's checks pass, builds its binaries, signs each,
# and writes one archive for its install.sh:
#
#   <out>/RK_ASSET
#   <out>/RK_ASSET.sha256
#
# The archive holds one folder, RK_TOOL, with bin/<each binary>, VERSION and
# manifest.json. Sourced, with the script's own arguments, by the app's
# bin/package:
#
#   . "$root/vendor/ReleaseKit/scripts/package-core.sh" "$@"
#
# The app sets first:
#
#   RK_TOOL              its name: the archive's folder, and its messages
#   RK_ASSET             the archive's name, as its releases carry it
#   RK_BINARY_ID_PREFIX  each binary is signed as RK_BINARY_ID_PREFIX.<its name>
#   RK_MIN_MACOS         the oldest macOS release it builds on (a major version)
#   RK_TOOLS             the commands its checks and build need, beyond the
#                        core's own (optional)
#
# and defines:
#
#   rk_checks   the app's gates before the build; a failure stops packaging
#   rk_build    builds optimized, printing each built binary's path, one a line,
#               and nothing else on stdout
#
# with the signing settings signing-env.sh lists. Both functions run in this
# shell; rk_say prints a step's line, rk_run_logged NAME COMMAND... keeps a
# step's output in a log shown only when it fails, and RK_LOG_DIR holds those
# logs. The app's root is RK_ROOT,
# by default the folder above its bin/package; VERSION there holds X.Y.Z.

rkp_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RK_ROOT="${RK_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"

# Within rk_build, whose stdout is its list of binaries, a step's line goes to
# stderr.
rkp_in_build=false
rk_say() {
  if $rkp_in_build; then printf '==> %s\n' "$*" >&2; else printf '==> %s\n' "$*"; fi
}
rk_die() { printf 'bin/package: %s\n' "$*" >&2; exit 1; }

rkp_usage() {
  cat <<USAGE
Builds $RK_TOOL optimized, once its checks pass, signs it, and writes one
archive for install.sh: <out>/$RK_ASSET and its .sha256.

Usage: bin/package [--local] [--sign op|adhoc] [--out DIR]
       bin/package --preflight

  --local      Allow uncommitted changes (for an update from a checkout).
               Signs with the release identity when op is installed, ad-hoc
               otherwise. Pass --sign adhoc to skip 1Password on purpose.
  --sign       Force a signing mode. A release (no --local) always uses op.
  --out        Where to write the archive (default: dist/).
  --preflight  Check only that this machine can build a release (Apple
               Silicon, macOS, the tools), then stop. bin/release runs it first.
USAGE
}

set -euo pipefail

for rkp_setting in RK_TOOL RK_ASSET RK_BINARY_ID_PREFIX RK_MIN_MACOS; do
  [[ -n "${!rkp_setting:-}" ]] || { echo "bin/package: the app sets no $rkp_setting" >&2; exit 2; }
done
for rkp_hook in rk_checks rk_build; do
  declare -F "$rkp_hook" >/dev/null || { echo "bin/package: the app defines no $rkp_hook" >&2; exit 2; }
done

rkp_local=false
rkp_preflight=false
rkp_sign=""
rkp_out="$RK_ROOT/dist"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --local) rkp_local=true ;;
    --preflight) rkp_preflight=true ;;
    --sign) rkp_sign="${2:?--sign needs op or adhoc}"; shift ;;
    --out) rkp_out="${2:?--out needs a directory}"; shift ;;
    -h|--help) rkp_usage; exit 0 ;;
    *) echo "bin/package: unknown option '$1'" >&2; exit 2 ;;
  esac
  shift
done
[[ -z "$rkp_sign" || "$rkp_sign" == op || "$rkp_sign" == adhoc ]] \
  || { echo "bin/package: --sign takes op or adhoc, not '$rkp_sign'" >&2; exit 2; }
[[ "$rkp_out" == /* ]] || rkp_out="$PWD/$rkp_out"

# --- Preflight ---------------------------------------------------------------

[[ "$(uname -m)" == "arm64" ]] || rk_die "$RK_TOOL releases are built on Apple Silicon (arm64) only."
rkp_macos="$(sw_vers -productVersion)"
(( ${rkp_macos%%.*} >= RK_MIN_MACOS )) || rk_die "macOS $RK_MIN_MACOS or later is required (this machine runs $rkp_macos)."
# shellcheck disable=SC2086 # RK_TOOLS is a list of words
for rkp_cmd in git xcrun tar shasum otool codesign ${RK_TOOLS:-}; do
  command -v "$rkp_cmd" >/dev/null || rk_die "'$rkp_cmd' is not installed."
done
$rkp_preflight && exit 0

cd "$RK_ROOT"
rkp_dirty=false
[[ -n "$(git status --porcelain)" ]] && rkp_dirty=true
if ! $rkp_local && $rkp_dirty; then
  rk_die "the working tree has changes. Commit them, or use --local."
fi

# Local builds sign with the release identity whenever op is installed, and
# fail rather than fall back: an ad-hoc build makes macOS announce a launch
# agent that runs it as new, which is easy to miss in the output.
if [[ -z "$rkp_sign" ]]; then
  if ! $rkp_local || command -v op >/dev/null; then
    rkp_sign=op
  else
    rkp_sign=adhoc
  fi
fi
if ! $rkp_local && [[ "$rkp_sign" != "op" ]]; then
  rk_die "a release must be signed with the release identity (--sign op)."
fi
# Checked before the build, so a missing variable or pin costs seconds, not
# minutes. Each check exits, so each runs in a subshell and both are reported.
if [[ "$rkp_sign" == "op" ]]; then
  # shellcheck source=SCRIPTDIR/signing-env.sh
  . "$rkp_dir/signing-env.sh"
  rkp_ready=true
  (rk_require_signing_env bin/package) || rkp_ready=false
  (rk_require_pin bin/package) || rkp_ready=false
  if ! $rkp_ready; then
    $rkp_local && echo "To build without them: bin/package --local --sign adhoc" >&2
    exit 2
  fi
fi

rkp_version="$(tr -d '[:space:]' < VERSION)"
rkp_commit="$(git rev-parse --short=12 HEAD)"
rkp_built_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
rkp_built_from="$rkp_commit"
$rkp_dirty && rkp_built_from+=", uncommitted changes"

rk_say "Packaging $RK_TOOL $rkp_version ($rkp_built_from), signing: $rkp_sign"

# Build tools are loud on stderr even when they succeed. Keep each step's
# output in a log and show its tail only when the step fails.
RK_LOG_DIR="$(mktemp -d "${TMPDIR:-/tmp}/$RK_TOOL-package.XXXXXX")"
# shellcheck disable=SC2329 # called by the app's rk_checks and rk_build
rk_run_logged() {
  local name="$1"; shift
  local log="$RK_LOG_DIR/$name.log"
  if ! "$@" > "$log" 2>&1; then
    tail -40 "$log" >&2
    rk_die "$name failed; nothing was packaged or signed. Full log: $log"
  fi
}

# --- The app's checks, then its build -----------------------------------------

rk_checks
rkp_built="$RK_LOG_DIR/built"
rkp_in_build=true
rk_build > "$rkp_built"
rkp_in_build=false
rkp_binaries=()
while IFS= read -r rkp_line; do
  [[ -n "$rkp_line" ]] || continue
  [[ -x "$rkp_line" && -f "$rkp_line" ]] || rk_die "rk_build printed $rkp_line, which is no built binary"
  rkp_binaries+=("$rkp_line")
done < "$rkp_built"
(( ${#rkp_binaries[@]} > 0 )) || rk_die "rk_build printed no binary"

# --- Stage -------------------------------------------------------------------

rkp_work="$(mktemp -d)"
rkp_packaged=false
# shellcheck disable=SC2329 # run by the trap below
rkp_cleanup() {
  rm -rf "${rkp_work:?}"
  # Logs survive a failure, so the path in the error message still exists.
  $rkp_packaged && rm -rf "${RK_LOG_DIR:?}"
  return 0
}
trap rkp_cleanup EXIT
rkp_stage="$rkp_work/$RK_TOOL"
mkdir -p "$rkp_stage/bin"
rkp_staged=()
for rkp_binary in "${rkp_binaries[@]}"; do
  rkp_name="$(basename "$rkp_binary")"
  [[ ! -e "$rkp_stage/bin/$rkp_name" ]] || rk_die "rk_build printed two binaries named $rkp_name"
  cp "$rkp_binary" "$rkp_stage/bin/$rkp_name"
  rkp_staged+=("$rkp_stage/bin/$rkp_name")
done

# A release binary that loads a library from Homebrew or /usr/local starts
# only on machines that happen to have that library where this one does.
for rkp_binary in "${rkp_staged[@]}"; do
  rkp_libs="$(otool -L "$rkp_binary")"
  [[ "$rkp_libs" != *"/opt/homebrew/"* && "$rkp_libs" != *"/usr/local/"* ]] \
    || rk_die "$(basename "$rkp_binary") links a library outside the system:"$'\n'"$rkp_libs"
done

rk_say "Signing $RK_TOOL ($rkp_sign)"
# Not logged and not piped: op talks to the 1Password app on the user's
# behalf, and signing may need to ask the user to approve it.
# shellcheck disable=SC2034 # what sign.sh tells the key source is being signed
RK_SIGNING_WHAT="$RK_TOOL $rkp_version ($rkp_built_from)"
# shellcheck source=SCRIPTDIR/sign.sh
. "$rkp_dir/sign.sh"
# Called bare, not in an if or a ||, so the signing's own set -e holds.
set +e
rk_sign "$rkp_sign" "${rkp_staged[@]}"
rkp_status=$?
set -e
# The signing's status passes through unchanged, the key source's codes too.
if (( rkp_status != 0 )); then
  printf 'bin/package: signing failed\n' >&2
  exit "$rkp_status"
fi

rkp_sums=()
for rkp_binary in "${rkp_staged[@]}"; do
  rkp_name="$(basename "$rkp_binary")"
  codesign --verify --strict "$rkp_binary" || rk_die "the signed $rkp_name does not verify"
  # Output is captured before matching: under pipefail, `| grep -q` exits on
  # its match, the writer dies of SIGPIPE, and the pipeline fails.
  rkp_signature="$(codesign -dv --verbose=2 "$rkp_binary" 2>&1)"
  [[ "$rkp_signature" == *$'\nAuthority='* || "$rkp_sign" == "adhoc" ]] \
    || rk_die "signing $rkp_name with the release identity failed"
  [[ "$rkp_signature" == *$'\n'"Identifier=$RK_BINARY_ID_PREFIX.$rkp_name"$'\n'* ]] \
    || rk_die "$rkp_name is not signed as $RK_BINARY_ID_PREFIX.$rkp_name"
  rkp_sums+=("$rkp_name:$(shasum -a 256 "$rkp_binary" | cut -d' ' -f1)")
done

printf '%s\n' "$rkp_version" > "$rkp_stage/VERSION"
# One field a line, two spaces in: install-core.sh's rki_manifest_field reads
# it so. One binary's checksum is binary_sha256; several are name:sha256 pairs.
{
  printf '{\n'
  printf '  "version": "%s",\n' "$rkp_version"
  printf '  "commit": "%s",\n' "$rkp_commit"
  printf '  "dirty": %s,\n' "$rkp_dirty"
  printf '  "built_at": "%s",\n' "$rkp_built_at"
  printf '  "signing": "%s",\n' "$rkp_sign"
  if (( ${#rkp_sums[@]} == 1 )); then
    printf '  "binary_sha256": "%s"\n' "${rkp_sums[0]#*:}"
  else
    printf '  "binaries_sha256": "%s"\n' "${rkp_sums[*]}"
  fi
  printf '}\n'
} > "$rkp_stage/manifest.json"

# --- Archive -----------------------------------------------------------------

mkdir -p "$rkp_out"
# No AppleDouble (._) entries for the binaries' extended attributes.
COPYFILE_DISABLE=1 tar -czf "$rkp_out/$RK_ASSET" -C "$rkp_work" "$RK_TOOL"
(cd "$rkp_out" && shasum -a 256 "$RK_ASSET" > "$RK_ASSET.sha256")

rkp_packaged=true
rk_say "Wrote $rkp_out/$RK_ASSET ($(du -h "$rkp_out/$RK_ASSET" | cut -f1 | tr -d ' '))"
echo "$rkp_out/$RK_ASSET"
exit 0
