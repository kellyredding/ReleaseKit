# shellcheck shell=bash
# Puts the app's latest build on a client device over USB in one step: builds
# it only when there is none yet, when it is older than what it is built from,
# or when it isn't signed with the release key; installs it unless the device
# already has that very build; then opens it. Sourced last, with the script's
# own arguments, by the app's push script:
#
#   . "$root/vendor/ReleaseKit/scripts/device-push.sh" "$@"
#
# The app sets:
#
#   RK_DEVICE_PACKAGE      the app's package name on the device (required)
#   RK_DEVICE_ARTIFACT     the build's file, which rk_device_build writes
#                          (required)
#   RK_DEVICE_SOURCES      what the build is made from, files or folders: a
#                          bash array, one path an element, a space in one
#                          allowed, or words; the build is stale when a file
#                          under one is newer than RK_DEVICE_ARTIFACT
#                          (required)
#   RK_DEVICE_LAUNCH       what opens it, PACKAGE/ACTIVITY as the device's
#                          activity manager takes it (default
#                          RK_DEVICE_PACKAGE/.MainActivity)
#   RK_DEVICE_CERT_SHA256  the release key's certificate SHA-256, lower case
#                          without colons (default RK_KEYSTORE_CERT_SHA256), or
#                          none for a build no release key signs, whose
#                          signature is then never read
#   RK_DEVICE_ADB          the device bridge (default: ANDROID_HOME's
#                          platform-tools/adb, else adb on PATH)
#   RK_DEVICE_APKSIGNER    what reads the build's signature (default: the
#                          newest ANDROID_HOME/build-tools/*/apksigner, else
#                          apksigner on PATH)
#   RK_DEVICE_SERIAL       which device, when several are attached and the app
#                          has no rk_device_connect
#   RK_DEVICE_DISPLAY_NAME the build's name in its lines, set in the client's
#                          own settings (default RK_DISPLAY_NAME, else RK_TOOL,
#                          else RK_DEVICE_PACKAGE); a push never sets
#                          RK_DISPLAY_NAME, the app's own name
#
# The names an assembled installer's install.app.sh shares, RK_DISPLAY_NAME
# and RK_TOOL among them, are read there first, as every core reads them, from
# the app RK_ROOT names when set, else the app this copy is vendored into,
# wherever the script runs from.
#
# and defines:
#
#   rk_device_build        builds RK_DEVICE_ARTIFACT, in a subshell under
#                          set -e, its output the terminal's (required)
#   rk_device_connect ARG...  finds the device, connecting to it first if it
#                          must, given the script's arguments, in a subshell
#                          under set -e: prints its serial, then a tab and its
#                          name when it has one, on stdout, and anything else on
#                          stderr. A non-zero status ends the push with that
#                          status, unchanged (optional: without it, the one
#                          device adb lists, or RK_DEVICE_SERIAL, and the script
#                          takes no arguments)
#
# It never stops adb's server or a build tool's daemon: a device attached over
# the network drops with adb's server.
#
# Exits 0 once the app is open; 2 for a setting or an argument it can't take;
# 1 for a refusal; or the status of the hook, or of adb's install, that failed.
# ReleaseKit's own program does it (Sources/ReleaseTools/Checks/DevicePush.swift),
# and asks this shell for the hooks.

rkdp_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=SCRIPTDIR/program.sh
. "$rkdp_here/program.sh"
# shellcheck source=SCRIPTDIR/app-half.sh
. "$rkdp_here/app-half.sh"
rk_app_half "${0##*/}" "${rkdp_here%/*}" device-push "$rkdp_here" "${0##*/}" "$@"
