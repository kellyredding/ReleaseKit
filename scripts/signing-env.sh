# shellcheck shell=bash
# shellcheck disable=SC2154 # the app's settings, set before this is sourced
# How a release key is asked for in an app's own shell: through its key source,
# which is bash, or from 1Password at this machine. ReleaseKit's own program asks
# for signing's so (Sources/ReleaseTools/Signing), and a script of the app's own
# that signs something else sources this (README.md, "A signing key for a script of
# the app's own"). What decides is the program's. The app sets:
#
#   RK_SIGNING_OP_ACCOUNT_VAR  the name of the variable holding the 1Password
#                              account (op --account): its sign-in address or
#                              account ID
#   RK_SIGNING_OP_ITEM_VAR     the name of the variable holding the identity's
#                              item, op://VAULT/ITEM
#   RK_RELEASE_SHA1            the identity's certificate SHA-1, upper case
#                              without colons; empty until the identity exists
#   RK_CERTIFICATE             in its place, the certificate itself, a DER file
#                              under the app's root, whose SHA-1 is the pin;
#                              with an assembled installer, read from
#                              install.app.sh, where it is set once
#   RK_IDENTITY                the identity's common name
#
# and, optionally:
#
#   RK_SIGNING_NAME            the signing's name, passed to the key source hook
#                              (default: RK_TOOL)
#   RK_PIN_WHERE               where the app keeps its pin, for messages
#                              (default: the certificate RK_CERTIFICATE, or
#                              RK_RELEASE_SHA1 in the app's settings)
#   RK_KEY_SOURCE_PATH         where an installed key source lives, whose file
#                              defines the hook below (key-source-load.sh)
#   RK_KEY_SOURCE_NAME         what the key source hook is called in messages
#                              about a remote key (default: the key source); an
#                              installed key source's file sets it itself
#
# The two variables the *_VAR settings name are set in the maintainer's own
# shell profile, never in a repository, and neither has a default.
#
# The key source hook, the app's own or an installed key source's. With
# neither, the key comes from 1Password at this machine (rk_signing_at_machine).
#
#   rk_key_source SIGNING LABEL WHAT FETCH FILE
#       Gets the identity into FILE. Returns 0 having set RK_KEY_VIA to one of
#       two words, the hook's whole answer: local, when FETCH ran in this shell
#       at this machine and wrote FILE and the password (rk_signing_at_machine
#       LABEL FETCH does that), or remote, when the hook wrote FILE itself and
#       set RK_KEY_PASSWORD. Either way the key is then the hook's: ReleaseKit
#       never reads 1Password again. Any other status refuses the signing and
#       is the exit status of sign.sh, bin/package and bin/release, unchanged;
#       ReleaseKit gives no code a meaning of its own. A hook that would rather
#       fall back to 1Password than refuse runs rk_signing_at_machine itself
#       and answers local. It is called bare, so set -e holds inside it. WHAT
#       says what is being signed, for whoever approves it. Within a signing,
#       TMPDIR is then the signing's own folder, removed when it ends.
#   rk_key_done SIGNING signed|failed [MESSAGE]
#       Called once, after a remote key, with how the signing ended, last of
#       all, once the throwaway keychain is deleted and off the search list.
#       Its own status is ignored. It must end on its own; Ctrl-C still stops
#       it.

# shellcheck source=SCRIPTDIR/settings.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/settings.sh"
# The 1Password wait itself (rk_op_ask and its helpers), which reads only its
# own RK_OP_ names: each caller below maps the app's settings onto them in
# locals, an unset RK_SIGNING_WAIT as the default itself. Not a bare local:
# MEASURED, bash 3.2 reads one as set and empty when no global has its name.
# shellcheck source=SCRIPTDIR/op-ask.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/op-ask.sh"
# An installed key source (rk_key_source_load), after the wait it builds on.
# shellcheck source=SCRIPTDIR/key-source-load.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/key-source-load.sh"

# --- What the program decides -------------------------------------------------

# Hands the program each NAME's value, and that of the variable it names where it is
# a *_VAR, on its input, as any program here can read an argument, and sets each name
# it answers; its status, having said why, when it refuses. Usage: rkse_ask WHAT WHO NAME...
rkse_ask() {
  local rkse_what="$1" rkse_who="$2" rkse_name rkse_word rkse_i rkse_given=() rkse_told=()
  shift 2
  for rkse_name in "$@"; do
    [[ -n "${!rkse_name+set}" ]] || continue
    rkse_given+=("$rkse_name" "${!rkse_name}")
    [[ "$rkse_name" == *_VAR && "${!rkse_name}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    rkse_word="${!rkse_name}"
    rkse_given+=("$rkse_word" "${!rkse_word-}")
  done
  while IFS= read -r -d '' rkse_word; do rkse_told+=("$rkse_word"); done \
    < <(printf '%s\0' ${rkse_given[@]+"${rkse_given[@]}"} end \
      | { rk_program_ask signing-ask "$rkse_what" "$rkse_who" "$(rk_settings_app_root)" && printf 'end\0' || printf '%s\0' "$?"; })
  (( ${#rkse_told[@]} > 0 )) || return 2
  rkse_word="${rkse_told[${#rkse_told[@]}-1]}"
  [[ "$rkse_word" == end ]] || return "$rkse_word"
  for ((rkse_i = 0; rkse_i < ${#rkse_told[@]} - 1; rkse_i += 2)); do printf -v "${rkse_told[rkse_i]}" '%s' "${rkse_told[rkse_i+1]}"; done
}
rkse_names=(RK_TOOL RK_DISPLAY_NAME RK_REPO RK_ASSET RK_IDENTITY RK_MIN_MACOS RK_ARCHS RK_BINARIES RK_HELPERS RK_PRIVACY_GRANTS
  RK_LAUNCH_SERVICES RK_SIGNING_OP_ACCOUNT_VAR RK_SIGNING_OP_ITEM_VAR RK_RELEASE_SHA1 RK_CERTIFICATE RK_PIN_WHERE RK_SIGNING_NAME
  rk_settings_shared_root)

# The pin, in RK_RELEASE_SHA1, and where the identity is; each exits 2, naming what
# is missing, never with a value. Usage: rk_require_pin WHO; rk_require_signing_env WHO
rk_require_pin() { rkse_ask pin "$1" "${rkse_names[@]}" || exit $?; }
rk_require_signing_env() { rkse_ask place "$1" "${rkse_names[@]}" || exit $?; }

# The names install.app.sh shares and the certificate it pins, from the app these
# scripts are vendored into or RK_ROOT's, for a script that sources this: the program
# has settled them already where it asked for this file itself.
[[ -n "${rkse_settled:-}" ]] || rkse_ask settings "bin/${0##*/}" "${rkse_names[@]}" || exit $?

# --- Asking for the key -------------------------------------------------------

# Turns shell tracing (set -x) off for good in the shell that calls it, saying
# so when it was on, before that shell first holds a password: a trace prints
# each value. A bash started after it inherits no tracing through SHELLOPTS.
rk_no_trace() {
  [[ $- == *x* ]] || return 0
  set +x
  echo "Shell tracing is off from here: what follows holds a password." >&2
}

# 1Password at this machine alone: FETCH until it succeeds or RK_SIGNING_WAIT
# (default 120 seconds) is up, or at once when op's CLI isn't signed in or
# isn't installed, then ReleaseKit's last lines, which say in plain words what
# went wrong, and no app's. RK_SIGNING_TRIES, a whole number above 0, also caps
# the asks, and RK_SIGNING_PAUSE sets the seconds between them (default 3). The
# retries give a prompt still on screen time to be approved. Tracing stays off
# after it, since the caller then holds what FETCH read.
# Usage: rk_signing_at_machine LABEL FETCH
rk_signing_at_machine() {
  rk_no_trace
  local RK_OP_TRIES="${RK_SIGNING_TRIES-}" RK_OP_PAUSE="${RK_SIGNING_PAUSE-}" RK_OP_WAIT="${RK_SIGNING_WAIT-120}"
  if rk_op_ask "$1" "$2"; then return 0; fi
  rk_op_say_ended "$1"
  return 1
}

# The account the app's setting names, or empty.
rk_signing_account() {
  [[ -n "${RK_SIGNING_OP_ACCOUNT_VAR:-}" ]] || return 0
  printf '%s' "${!RK_SIGNING_OP_ACCOUNT_VAR:-}"
}
# Returns 1 naming the account variable when it is unset or empty, never
# echoing its value. Usage: rk_require_signing_account WHO
rk_require_signing_account() { rkse_ask account "$1" RK_SIGNING_OP_ACCOUNT_VAR || return 1; }

# Waits until op reaches the account through the 1Password app, whose approval
# prompt the first call raises. Not `op whoami`: it reports "not signed in"
# without ever prompting. MEASURED (op 2.34.0): an unanswered prompt keeps op
# waiting about a minute, then it fails with "authorization timeout".
# It asks again for as long as signing waits (RK_SIGNING_WAIT, RK_SIGNING_PAUSE
# apart), and no more than RK_OP_WAIT_TRIES, a whole number above 0, when set.
# Refuses at once, with rk_require_signing_account's lines, when there is no
# account to ask for; stops at once, with rk_op_say_ended's lines, when op
# isn't on PATH (status 127) or says what no approval changes, its CLI not
# signed in, or no such account or item (rk_op_ended_by), at the first ask or
# any later one, as rk_op_ask does.
# Usage: rk_wait_for_op <the caller's name>
rk_wait_for_op() {
  local who="$1" tries="" bound start attempt=0 status
  local RK_OP_PAUSE="${RK_SIGNING_PAUSE-}" RK_OP_WAIT="${RK_SIGNING_WAIT-120}" RK_OP_ENDED="" RK_OP_ERROR=""
  rk_require_signing_account "$who" || return 1
  if [[ "${RK_OP_WAIT_TRIES:-}" =~ ^[0-9]+$ ]] && (( 10#$RK_OP_WAIT_TRIES > 0 )); then
    tries=$(( 10#$RK_OP_WAIT_TRIES ))
  fi
  bound="$(rk_op_bound)" || rk_op_say_bad_wait "$RK_OP_WAIT"
  start="$(rk_op_now)" || start=""
  while :; do
    attempt=$(( attempt + 1 ))
    status=0
    # op's errors kept, its output dropped: the last line is what it said.
    RK_OP_ERROR="$(op vault list --account "$(rk_signing_account)" 2>&1 >/dev/null)" || status=$?
    (( status != 0 )) || return 0
    RK_OP_ERROR="${RK_OP_ERROR##*$'\n'}"
    if (( status == 127 )); then
      RK_OP_ENDED=missing
    else
      RK_OP_ENDED="$(rk_op_ended_by "$RK_OP_ERROR")" || true
    fi
    if [[ -n "$RK_OP_ENDED" ]]; then
      rk_op_say_ended "$who"
      return 1
    fi
    if (( attempt == 1 )); then echo "Approve the 1Password prompt to continue..." >&2; fi
    if [[ -n "$tries" ]] && (( attempt >= tries )) || (( $(rk_op_left "$start" "$bound") <= 0 )); then
      break
    fi
    if (( attempt == 1 )); then rk_op_say_waiting "$bound"; fi
    rk_op_pause "$start" "$bound"
  done
  echo "$who: 1Password never approved this shell." >&2
  return 1
}

# Gets the identity into FILE through the key source hook, the app's own or
# the installed key source's (loaded here when nothing loaded it before), or
# 1Password at this machine without one. Sets RK_KEY_VIA (local or remote)
# and, for remote, RK_KEY_PASSWORD. Called bare, under set -e: a hook's
# non-zero status ends the caller with that status. Each call is bare, so
# set -e holds in the hooks, and its status is taken on the next line, so
# without set -e (or below a caller's ||) it is still returned as it is.
# Tracing stays off after it, since the caller then holds the password.
# Usage: rk_signing_obtain SIGNING LABEL WHAT FETCH FILE
rk_signing_obtain() {
  local rkso_status
  # shellcheck disable=SC2034 # read by its caller
  RK_KEY_VIA="" RK_KEY_PASSWORD=""
  rk_key_source_load || true
  rk_no_trace
  if declare -F rk_key_source >/dev/null; then
    rk_key_source_say_way "$1" "$2"
    rk_key_source "$@"; rkso_status=$?
    (( rkso_status == 0 )) || return "$rkso_status"
    case "$RK_KEY_VIA" in
      local|remote) return 0 ;;
    esac
    echo "the app's key source answered '$RK_KEY_VIA', not local or remote" >&2
    echo "  (rk_key_source sets RK_KEY_VIA to local or remote.)" >&2
    return 1
  fi
  rk_signing_at_machine "$2" "$4"; rkso_status=$?
  (( rkso_status == 0 )) || return "$rkso_status"
  RK_KEY_VIA=local
}

# Reports how a signing with a remote key ended, when the app defines
# rk_key_done. Usage: rk_signing_done SIGNING signed|failed [MESSAGE]
rk_signing_done() {
  declare -F rk_key_done >/dev/null || return 0
  local rkso_errexit=false
  [[ $- != *e* ]] || rkso_errexit=true
  # In a subshell under set -e, never in a ||, so a failing command in the hook
  # ends it there; its status is then ignored, and the caller's set -e is
  # given back as it was.
  set +e
  (set -e; rk_key_done "$@")
  if $rkso_errexit; then set -e; fi
  return 0
}

# --- What the program asks for ------------------------------------------------

# The key into FILE, from the item's FIELD in 1Password where that is where it comes
# from, its password in RK_KEY_PASSWORD or rkse_password.
# Usage: rkse_obtain SIGNING LABEL WHAT FILE ACCOUNT ITEM FIELD
rkse_obtain() {
  rkse_file="$4" rkse_account="$5" rkse_item="$6" rkse_field="$7" rkse_password=""
  rk_signing_obtain "$1" "$2" "$3" rkse_fetch "$4"
}
# Each ends `|| return`, as it runs inside an if.
# shellcheck disable=SC2329 # run by rk_signing_obtain
rkse_fetch() {
  op read --account "$rkse_account" --out-file "$rkse_file" --force "$rkse_item/$rkse_field" >/dev/null || return
  # shellcheck disable=SC2034 # the program's
  rkse_password="$(op read --account "$rkse_account" --no-newline "$rkse_item/password")" || return
}
# Once the key is gone, with Ctrl-C back, so that a report that hangs can be stopped.
# Usage: rkse_report SIGNING signed|failed [MESSAGE]
rkse_report() {
  trap - INT TERM HUP
  rk_signing_done "$@"
}
