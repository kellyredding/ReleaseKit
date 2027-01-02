#!/usr/bin/env bash
# Signs an app's artifacts, through ReleaseKit's own program
# (Sources/ReleaseTools/Signing): run directly, with the app's settings in the
# environment, a key source only through RK_KEY_SOURCE_PATH; or sourced, in a shell
# that has the settings and the key source, for rk_sign.
#
# Usage: sign.sh op|adhoc <artifact>...     (rk_sign op|adhoc <artifact>...)
#
# An artifact is a bare binary, signed as RK_BINARY_ID_PREFIX.<its name>, or a
# .app bundle, signed inside-out: each piece of its nested code first, deepest
# first (each loose Mach-O file as RK_BINARY_ID_PREFIX.<its name>), then the
# bundle, as its Info.plist's CFBundleIdentifier. The hardened runtime goes on
# what the app's hardened_runtime setting says (default: nothing), read from
# the releasekit.conf at the app's root, as RK_CERTIFICATE is found: RK_ROOT,
# else the app this copy is vendored into, never the working directory; none
# in ReleaseKit's own checkout without RK_ROOT. Code signed with it carries
# the entitlements RK_ENTITLEMENTS gives its identifier: IDENTIFIER=PLIST words,
# a relative PLIST under the same root.
#
# op:    signs with the release identity, from 1Password at this machine or from
#        the app's key source (signing-env.sh), which must be the one the app pins.
# adhoc: signs with no identity, and asks 1Password nothing. Works anywhere, but
#        macOS treats each ad-hoc build as a new program, announcing a launch agent
#        that runs it as a new background item.
#
# What is signed is named, to whoever approves it, by RK_SIGNING_LABEL
# (default RK_DISPLAY_NAME, default RK_TOOL) and RK_SIGNING_WHAT.

# The folder as dirname finds it, in bash: "." for a bare name.
rks_dir="${BASH_SOURCE[0]%/*}"
[[ "${BASH_SOURCE[0]}" == */* ]] || rks_dir=.
rks_dir="$(cd "${rks_dir:-/}" && pwd)"
# shellcheck source=SCRIPTDIR/program.sh
. "$rks_dir/program.sh"
# shellcheck source=SCRIPTDIR/app-half.sh
. "$rks_dir/app-half.sh"

# In a shell of its own, whose end is the signing's, not the caller's.
rk_sign() (
  # Without the caller's traps, which are the caller's to run.
  trap - EXIT INT TERM HUP
  rk_app_half sign.sh "${rks_dir%/scripts}" sign "$rks_dir" "$@"
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  rk_app_half sign.sh "${rks_dir%/scripts}" sign "$rks_dir" "$@"
fi
