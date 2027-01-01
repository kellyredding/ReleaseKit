# shellcheck shell=bash
# shellcheck disable=SC2154 # the app's settings, set before this is sourced
# Builds the app for another platform, signed with its release key: the
# keystore from 1Password at this machine, or from the app's key source, checked
# against the pin before the build sees it, in a folder of the run's own under
# TMPDIR, removed when it ends. Sourced last, with the script's own arguments,
# by the app's build script:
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

set -euo pipefail

rkks_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=SCRIPTDIR/settings.sh
. "$rkks_dir/settings.sh"
rkks_who="${0##*/}"

# --- What the build makes ------------------------------------------------------

# An old build is gone before anything below can refuse or fail: whoever installs
# the file after this, without a look at how it ended, then finds the new one or
# none.
rk_settings_own_root "$rkks_who" || exit 2
if [[ "$(declare -p RK_KEYSTORE_ARTIFACTS 2>/dev/null)" == "declare -a"* ]]; then
  rkks_artifacts=(${RK_KEYSTORE_ARTIFACTS[@]+"${RK_KEYSTORE_ARTIFACTS[@]}"})
else
  # Every line of them: read alone takes the first, and would leave the rest's old files.
  IFS=$' \t\n' read -r -d '' -a rkks_artifacts <<<"${RK_KEYSTORE_ARTIFACTS:-}" || true
fi
if (( ${#rkks_artifacts[@]} == 0 )); then
  echo "$rkks_who: the app sets no RK_KEYSTORE_ARTIFACTS, so a build that fails could leave an older one to be installed." >&2
  echo "  Name in it, in the script that builds, each file the build makes to be installed: RK_KEYSTORE_ARTIFACTS=PATH, under the app's root." >&2
  exit 2
fi
# Not known isn't none: the folder this runs from may be another app's.
rk_ask rk_settings_app_root || { echo "$rkks_who: the app's folder couldn't be found, so nothing was removed or built." >&2; exit 1; }
rkks_root="$(cd "${rk_answer:-$PWD}" && pwd)"
# Succeeds when PATH, whole and with no // in it, is no file in the app's own folder,
# and sets rkks_why to why; fails when it is one or isn't there yet. Never asked in a
# $( ): one bash has no pipe for is empty, which would read as the app's own.
# Usage: rkks_not_ours PATH
rkks_not_ours() {
  local at="$1"
  case "$1/" in */../* | */./* | *//) rkks_why="has an empty, . or .. part"; return 0 ;; esac
  while :; do
    if [[ -L "$at" ]]; then rkks_why="goes through a link, $at"; return 0; fi
    if [[ "$at" != /*/* ]]; then rkks_why="is outside the app's folder, $rkks_root"; return 0; fi
    at="${at%/*}"
    [[ ! "$at" -ef "$rkks_root" ]] || break
  done
  if [[ -e "$1" && ! -f "$1" ]]; then rkks_why="isn't a file"; return 0; fi
  return 1
}
rkks_bad=false
for rkks_i in "${!rkks_artifacts[@]}"; do
  [[ "${rkks_artifacts[rkks_i]}" == /* ]] || rkks_artifacts[rkks_i]="$rkks_root/${rkks_artifacts[rkks_i]}"
  while [[ "${rkks_artifacts[rkks_i]}" == *//* ]]; do
    rkks_artifacts[rkks_i]="${rkks_artifacts[rkks_i]%%//*}/${rkks_artifacts[rkks_i]#*//}"
  done
  ! rkks_not_ours "${rkks_artifacts[rkks_i]}" || { echo "$rkks_who: RK_KEYSTORE_ARTIFACTS names ${rkks_artifacts[rkks_i]}, which $rkks_why: it takes files the build makes in the app's own folder." >&2; rkks_bad=true; }
done
if $rkks_bad; then exit 2; fi
for rkks_i in "${!rkks_artifacts[@]}"; do
  rm -f "${rkks_artifacts[rkks_i]:?}" \
    || { echo "$rkks_who: the build already at ${rkks_artifacts[rkks_i]} couldn't be removed, so nothing was built." >&2; exit 1; }
done

# --- The settings --------------------------------------------------------------

# First, the names install.app.sh shares (RK_TOOL and RK_DISPLAY_NAME among
# them, which name the run's folder and the app below), read as every core
# reads them, with or without RK_ROOT (rk_settings_shared_app).
# shellcheck source=SCRIPTDIR/signing-env.sh
. "$rkks_dir/signing-env.sh"
# shellcheck source=SCRIPTDIR/keystore.sh
. "$rkks_dir/keystore.sh"
# shellcheck source=SCRIPTDIR/ended.sh
. "$rkks_dir/ended.sh"

RK_KEYSTORE_THROWAWAY=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --throwaway) RK_KEYSTORE_THROWAWAY=true ;;
    *) echo "$rkks_who: unknown option '$1'" >&2; exit 2 ;;
  esac
  shift
done
declare -F rk_keystore_build >/dev/null || { echo "$rkks_who: the app defines no rk_keystore_build" >&2; exit 2; }
RK_DISPLAY_NAME="${RK_DISPLAY_NAME:-${RK_TOOL:-}}"
if $RK_KEYSTORE_THROWAWAY; then
  rk_keystore_check_settings "$rkks_who" throwaway
else
  rk_keystore_check_settings "$rkks_who" build
fi

# Usage: rkks_needs COMMAND WHAT
rkks_needs() {
  command -v "$1" >/dev/null && return 0
  echo "$rkks_who: needs $2" >&2
  exit 1
}
rkks_needs "$(rk_keystore_keytool)" "keytool, which comes with a JDK (JAVA_HOME's, when it is set)"
if $RK_KEYSTORE_THROWAWAY; then
  rkks_needs openssl "openssl, for the throwaway key's password"
elif ! rk_key_source_can_take "$RK_KEYSTORE_SIGNING_NAME"; then
  rkks_needs op "the 1Password CLI, op"
fi

rkks_work=""
rkks_password=""
rkks_failure="the build failed"
RK_KEY_VIA=""
# The folder goes first, no second Ctrl-C leaving the release key on disk, then what
# a build that didn't pass made, or half made, then a
# key source that brought the key hears how the build ended, without the password
# in its environment, and with Ctrl-C back, so one that hangs can be stopped.
# shellcheck disable=SC2329 # run by the trap below
rkks_finish() {
  trap '' INT TERM HUP PIPE
  [[ -z "$rkks_work" ]] || rm -rf "${rkks_work:?}"
  local path
  if (( rk_end_status != 0 )); then
    for path in "${rkks_artifacts[@]}"; do
      if rkks_not_ours "$path" || ! rm -f "${path:?}"; then
        echo "$rkks_who: $path couldn't be removed: don't install it." >&2
      fi
    done
  fi
  trap - INT TERM HUP PIPE
  [[ "$RK_KEY_VIA" == remote ]] || return 0
  unset "$RK_KEYSTORE_PASSWORD_VAR" rkks_password
  if (( rk_end_status == 0 )); then
    rk_signing_done "$RK_KEYSTORE_SIGNING_NAME" signed
  else
    rk_signing_done "$RK_KEYSTORE_SIGNING_NAME" failed "$rkks_failure"
  fi
}
rk_on_exit rkks_finish
rkks_work="$(mktemp -d "${TMPDIR:-/tmp}/${RK_TOOL:-releasekit}-keystore.XXXXXX")"
rkks_keystore="$rkks_work/keystore.p12"

# To the run's end: the build is given the password too.
rk_no_trace
if $RK_KEYSTORE_THROWAWAY; then
  rkks_password="$(openssl rand -hex 16)"
  RKKS_STOREPASS="$rkks_password" "$(rk_keystore_keytool)" -genkeypair -keystore "$rkks_keystore" -storetype PKCS12 \
    -alias "$RK_KEYSTORE_ALIAS" -keyalg RSA -keysize 2048 -validity 2 -dname "CN=throwaway" \
    -storepass:env RKKS_STOREPASS -keypass:env RKKS_STOREPASS >/dev/null 2>&1 \
    || { echo "$rkks_who: keytool couldn't make a throwaway key" >&2; exit 1; }
else
  # The keystore and its password, each read ending `|| return`, as FETCH runs
  # inside an if.
  # shellcheck disable=SC2329 # run by rk_signing_obtain
  rkks_fetch() {
    local account item
    account="$(rk_signing_account)"
    item="${!RK_KEYSTORE_ITEM_VAR}"
    op read --account "$account" --force --out-file "$rkks_keystore" "$item/keystore" >/dev/null || return
    rkks_password="$(op read --account "$account" --no-newline "$item/password")" || return
  }
  rkks_commit="$(git -C "$(dirname "$0")" rev-parse --short HEAD 2>/dev/null)" || rkks_commit=unknown
  rkks_tmpdir="${TMPDIR-}" rkks_tmpdir_set="${TMPDIR+set}"
  export TMPDIR="$rkks_work"
  # Bare, so set -e holds in the key source, and its status ends this run as
  # it is.
  rk_signing_obtain "$RK_KEYSTORE_SIGNING_NAME" "$RK_KEYSTORE_LABEL" "commit $rkks_commit" rkks_fetch "$rkks_keystore"
  if [[ -n "$rkks_tmpdir_set" ]]; then TMPDIR="$rkks_tmpdir"; else unset TMPDIR; fi
  rkks_from=1Password
  if [[ "$RK_KEY_VIA" == remote ]]; then
    rkks_password="$RK_KEY_PASSWORD"
    RK_KEY_PASSWORD=""
    rkks_from="${RK_KEY_SOURCE_NAME:-the key source}"
  fi

  # A password that opens another keystore, or a swapped file, stops here.
  rkks_cert="$(rk_keystore_sha256 "$rkks_keystore" "$rkks_password")" || rkks_cert=""
  if [[ -z "$rkks_cert" ]]; then
    rkks_failure="the release key's password didn't open it"
    echo "Nothing was signed: the release key's password from $rkks_from didn't open it." >&2
    exit 1
  fi
  if [[ "$rkks_cert" != "$RK_KEYSTORE_CERT_SHA256" ]]; then
    rkks_failure="the release key isn't the pinned one"
    echo "Nothing was signed: the release key from $rkks_from has certificate $rkks_cert, not the pinned $RK_KEYSTORE_CERT_SHA256." >&2
    exit 1
  fi
fi

export "$RK_KEYSTORE_FILE_VAR=$rkks_keystore" "$RK_KEYSTORE_PASSWORD_VAR=$rkks_password"
# The build and its plugins get the key, not the 1Password session that fetched it.
for rkks_name in ${!OP_@}; do unset "$rkks_name"; done

# In a subshell under set -e, never in a ||, so a failing command ends the
# hook there.
set +e
(set -e; rk_keystore_build)
rkks_status=$?
set -e
if (( rkks_status == 0 )); then
  for rkks_i in "${!rkks_artifacts[@]}"; do
    if [[ -f "${rkks_artifacts[rkks_i]}" ]] && ! rkks_not_ours "${rkks_artifacts[rkks_i]}"; then continue; fi
    rkks_failure="the build made no ${rkks_artifacts[rkks_i]##*/}"
    echo "$rkks_who: the build passed, but made no file at ${rkks_artifacts[rkks_i]}, which RK_KEYSTORE_ARTIFACTS names." >&2
    rkks_status=1
  done
fi
rk_done "$rkks_status"
