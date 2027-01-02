# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034 # here, rkt_tmp and rkt_status are the spec's, the rest are its to read
# What the compat-*-spec files share: an app on 0.10's names, choices and
# hooks, its fakes (gh, op, security, codesign, swift, xcodebuild; PATH holds
# nothing else but the system's and jq), its sandboxed HOME, and same(), which
# compares what a run showed with its golden. The spec sets rkt_tmp, its EXIT
# trap and sources helpers.sh before this.
#
# Each compat-*-spec file holds an app on 0.10's names, choices and hooks to
# what it saw on 0.10, byte for byte: the sample app's help, packaging with
# releasekit-update as its helper, a path it stages and installs, its Xcode
# component and its privacy grant, codesign calls, manifest, 1Password at this
# machine failing, signed out and waited for by a bad setting, a key source's
# identity refused, an installed key source signing, too old, and standing in
# for a missing op, a release's dry run and its description, its approval
# refused, an installed approval source's help, refusal and a real release
# refused when it is too old, its pinned installer's every run through gh,
# through curl and on an archive it refuses, with its step before the record,
# its step after, the installed path and its own closing line, and
# test/installer's lines, the helper held by --helper. Its checks are make
# targets (RK_PACKAGE_GATES, RK_RELEASE_GATES), so its package names the gates
# it runs beside the build, or trusts from a gate's record, and its run's job
# lines, and its release its own gates' run, and both helps, --toolchain and
# what a gate's record spares a release. It still defines rk_fetch_failed,
# which 0.7.0 took away (README.md, "What 0.7.0 breaks"), and nothing calls it
# or refuses it. Each is compared with fixtures/compat, written by these specs
# run against v0.10.0's scripts (RKT_WRITE_GOLDEN=DIR writes there instead),
# once temporary paths, commits, checksums, dates and sizes are masked. The
# run's seconds are masked, and its lines sorted, as they end in any order.
# Lines came after 0.10, added by hand: test/installer's second line for
# check 3, what a release run puts back, which every app's install test prints;
# the manifest's launch_services, which every assembled installer's app has;
# the release description's "Later updates", which every app that ships
# releasekit-update says; the full check a release runs, and both helps' words on it,
# where it ran its gates by themselves; and the two each of a release's check of its files, its
# archive, its tag's message and its description for private details, which every
# app's release runs, and needs the app's half of: the sample's is the one file
# here 0.10 didn't ask for.
# The files run side by side, each with an app of its own, and between them
# compare every golden once: compat-package-spec the help and the package,
# compat-signing-spec 1Password at this machine, compat-key-source-spec an
# installed key source, compat-release-spec the release and an installed
# approval source, and compat-install-spec the installer.

golden="${RKT_WRITE_GOLDEN:-}"
expected="$here/fixtures/compat"

mkdir -p "$rkt_tmp/tmp" "$rkt_tmp/seen"
export TMPDIR="$rkt_tmp/tmp"

rkt_snapshot_for_app "$rkt_tmp/snapshot"
rkt_sandbox_home
fakebin="$rkt_tmp/fakebin"
rkt_fakes "$fakebin"
# The two real tools beside the system's: approval.sh matches words with jq, and
# the archive is searched for private details with rg.
rkt_jq="$(command -v jq)" || { echo "compat: jq is not installed: brew install jq" >&2; exit 1; }
rkt_rg="$(command -v rg)" || { echo "compat: ripgrep is not installed: brew install ripgrep" >&2; exit 1; }
ln -s "$rkt_jq" "$fakebin/jq"
ln -s "$rkt_rg" "$fakebin/rg"
rkt_fake_swift "$fakebin"
# An xcodebuild that has every component the app's build needs.
cat >"$fakebin/xcodebuild" <<'EOF'
#!/bin/bash
[ "${1:-}" = -showComponent ] || { echo "fake xcodebuild: no answer for: xcodebuild $*" >&2; exit 1; }
printf 'Asset Path: /stand-in/%s\nStatus: installed\n' "$2"
EOF
chmod +x "$fakebin/xcodebuild"
export PATH="$fakebin:/usr/bin:/bin:/usr/sbin:/sbin"
unset SAMPLE_TOOL_SIGNING_OP_ACCOUNT SAMPLE_TOOL_SIGNING_OP_ITEM BASH_ENV GIT_CONFIG_COUNT
export RK_SIGNING_PAUSE=0 RK_SIGNING_TRIES=2
# The release's installer test of its own archive, which 0.8 never ran, is
# release-core-install-test-spec's subject: skipped here, under the marker
# rkt_sandbox_home set (MAINTAINING.md).
export RKT_SKIP_INSTALL_TEST=1

# Each name, choice and hook 0.3, 0.4 and 0.5 added, set away from its
# default, with the hooks that reach them, in the app's scripts and its
# installer, assembled again. The app's own key source wins over an installed
# one, and its own approval hooks over an installed approval source, so each
# installed one is reached only where the app's hooks are unset.
app="$rkt_tmp/app"
rkt_sample_app "$rkt_tmp/snapshot" "$app" "$(printf 'hardened_runtime=bundles\nlocal_sign=op')"
# The full check its release asks for, a stand-in, with rkt_compat_releases=1 alone: the
# vendored files are themselves compared elsewhere.
if [ -n "${rkt_compat_releases:-}" ]; then
  # shellcheck source=SCRIPTDIR/full-check-setup.sh
  . "$here/lib/full-check-setup.sh"
  rkt_stand_in_full_check "$app"
fi
mkdir -p "$app/share"
printf 'Notes sample-tool installs beside its binaries.\n' >"$app/share/sample-notes.txt"
# shellcheck disable=SC2016 # expanded when the app runs
printf '%s\n' \
  "RK_RELEASE_SHA1=\"$RKT_PIN\"" \
  'RK_MIN_MACOS=14' \
  'RK_BUILD_MIN_MACOS=15' \
  'RK_ARCHS="arm64 x86_64"' \
  'RK_ENTITLEMENTS="com.example.sample-tool.viewer=src/viewer/viewer.entitlements"' \
  'RK_STAGED_PATHS="share/sample-notes.txt=notes/sample-notes.txt"' \
  'RK_XCODE_COMPONENTS="StandInToolchain"' \
  'RK_APPROVAL_NAMES="Sample Tool, sample-tool"' \
  'RK_APPROVAL_SOURCE_PATH="$HOME/.stand-in-approver/approval-source.sh"' \
  'RK_SIGNING_WAIT="${RKT_SIGNING_WAIT-90}"' \
  'RK_KEY_SOURCE_NAME="the stand-in vault"' \
  'RK_KEY_SOURCE_PATH="$HOME/.stand-in-signer/key-source.sh"' \
  'RK_HELPERS="releasekit-update"' \
  'RK_UPDATE_INSTALLS=$'"'"'Updates ~/.sample-tool and Sample Viewer.app. A running viewer\nkeeps running; restart it when you are ready.'"'" \
  'RK_UPDATE_COMMAND="sample-tool self-update"' \
  'RK_UPDATE_MARKERS="bin/package src/version.h"' \
  'rk_preflight() {' \
  '  [ -z "${RKT_CANT_BUILD:-}" ] || { echo "looked for the stand-in toolchain"; echo "the stand-in toolchain is not installed"; return 1; }' \
  '}' \
  'rk_app_option() {' \
  '  case "$1" in' \
  '    --words) [ $# -ge 2 ] || rk_usage_die "--words needs the words that approve the release"; sample_tool_words="$2"; RK_OPTION_TAKES=2 ;;' \
  '    --message) [ $# -ge 2 ] || rk_usage_die "--message needs the message that approves the release"; sample_tool_message="$2"; RK_OPTION_TAKES=2 ;;' \
  '    *) return 1 ;;' \
  '  esac' \
  '}' \
  'rk_approve() {' \
  '  rk_refuse_unless_named "${sample_tool_message:-}" "${sample_tool_words:-}"' \
  '  RK_RECORD_LINE="Released on the words: $sample_tool_words"' \
  '}' \
  'rk_key_source() { printf "stand-in p12" >"$5"; RK_KEY_VIA=remote RK_KEY_PASSWORD=stand-in; }' \
  'rk_key_source_way() { echo "$2'"'"'s key comes from the stand-in vault"; }' \
  'rk_key_done() { echo "The stand-in vault heard: $*" >&2; }' \
  'rk_fetch_failed() { echo "Unlock the stand-in vault, then package again (op said: $1)."; }' \
  '[ -z "${RKT_NO_KEY_SOURCE:-}" ] || unset -f rk_key_source rk_key_source_way rk_key_done' \
  '[ -z "${RKT_NO_APPROVAL_HOOKS:-}" ] || unset -f rk_app_option rk_approve' \
  'eval "rkt_sample_$(declare -f rk_build)"' \
  'rk_build() { rkt_build_once; }' \
  >>"$app/bin/lib/app.sh"
# The build each case's rk_build runs is a clone of one made for its setting.
# shellcheck source=SCRIPTDIR/prebuilt-setup.sh
. "$here/lib/prebuilt-setup.sh"
rkt_prebuilt_install "$app/bin/lib/app.sh"
# shellcheck disable=SC2016 # expanded when the installer runs
installer_lines=(
  'RK_ARCHS="arm64 x86_64"' "RK_IDENTITY=\"$RKT_IDENTITY\"" "RK_RELEASE_SHA1=\"$RKT_PIN\"" 'RK_HELPERS="releasekit-update"'
  'RK_INSTALLED_PATHS="notes"' 'RK_LAUNCH_SERVICES=true' 'RK_PRIVACY_GRANTS="full-disk-access"'
  'RK_OPEN_COMMAND="sample-tool open"'
  'rk_before_record() {'
  '  rk_step "Set up sample-tool (first install: $RK_FIRST_INSTALL, before: ${RK_PREVIOUS_VERSION:-nothing})"'
  '}'
  'rk_after_install() {'
  '  rk_say "sample-tool is ready (registered: $RK_REGISTER, first install: $RK_FIRST_INSTALL)"'
  '}'
)
printf '%s\n' "${installer_lines[@]}" >>"$app/install.app.sh"
# A spec whose packagings answer for git needs no installer, commit or origin.
if [ -z "${rkt_compat_packagings_only:-}" ]; then
  "$app/vendor/ReleaseKit/bin/assemble" >/dev/null
  rkt_git -C "$app" add -A
  rkt_git -C "$app" commit -qm "sample-tool's names, choices and hooks for the spec"
  origin="$rkt_tmp/origin.git"
  rkt_git init -q --bare "$origin"
  rkt_git -C "$app" remote add origin "$origin"
  rkt_git -C "$app" push -q origin main
fi
signing=(env SAMPLE_TOOL_SIGNING_OP_ACCOUNT=example.1password.com SAMPLE_TOOL_SIGNING_OP_ITEM=op://Vault/Item)

# A PATH folder with the tools an app's package needs but no op, for a
# package with neither op nor a key source.
compat_no_op_bin() {
  mkdir -p "$rkt_tmp/fakebin-no-op"
  for tool in gh security codesign swift xcodebuild; do ln -s "$fakebin/$tool" "$rkt_tmp/fakebin-no-op/$tool"; done
}

# What differs from run to run, masked: and the package's jobs side by side,
# which end in whatever order they finish, their lines from the run's start to
# its last line sorted.
compat_mask() {
  sed -E \
    -e "s#$rkt_tmp#TMP#g" \
    -e 's#TMP/tmp/([^/ ]+)\.[A-Za-z0-9]{6}#TMP/tmp/\1.XXXXXX#g' \
    -e 's#[0-9a-f]{64}#SHA256#g' \
    -e 's#(^|[^0-9a-f])[0-9a-f]{12}([^0-9a-f]|$)#\1COMMIT\2#g' \
    -e 's#(^|[^0-9a-f])[0-9a-f]{12}([^0-9a-f]|$)#\1COMMIT\2#g' \
    -e 's#[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z#DATE#g' \
    -e 's#\(([0-9.]+[KMB])\)#(SIZE)#g' \
    -e 's#looked at [0-9]+ files, each as it is now#looked at N files, each as it is now#' \
    -e 's# (passed|passed side by side) in [0-9]+ s$# \1 in N s#' \
    | awk '
      function flush(   i, cmd) {
        cmd = "LC_ALL=C sort"
        fflush()
        for (i = 1; i <= n; i++) print held[i] | cmd
        close(cmd)
        n = 0
      }
      /^==> Packaging .*, signing: / { print; holding = 1; next }
      holding && n == 0 && /^==> (Passed before, on this same tree|Checking beside the build)/ { print; next }
      holding && / passed side by side in / { flush(); print; holding = 0; next }
      holding { held[++n] = $0; next }
      { print }
      END { if (holding) flush() }'
}

# Keeps the masked FILE as NAME, then compares it with the fixture or writes it.
# Usage: same NAME FILE
same() {
  local name="$1"
  compat_mask <"$2" >"$rkt_tmp/seen/$name"
  if [ -n "$golden" ]; then
    mkdir -p "$golden"
    cp "$rkt_tmp/seen/$name" "$golden/$name"
    echo "  wrote $name"
    return 0
  fi
  rkt_check "$name: as 0.5 had it, byte for byte" \
    diff -u "$expected/$name" "$rkt_tmp/seen/$name"
}

# The last run's output and its exit status, as same keeps them.
# Usage: same_with_status NAME
same_with_status() {
  printf 'exit %s\n' "$rkt_status" >>"$rkt_tmp/out"
  same "$1" "$rkt_tmp/out"
}
