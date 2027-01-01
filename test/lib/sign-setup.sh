# shellcheck shell=bash
# shellcheck disable=SC2016,SC2154,SC2034 # the driver is expanded by its own bash; here and rkt_tmp are the spec's, the rest are its to read
# What the sign-*-spec files share: op, security and codesign as fakes
# (codesign signs ad hoc), PATH holding nothing else but the system's, the
# driver that signs through sign.sh's rk_sign with one of the hooks below, and
# signs(), which runs it in a fork of the spec where the fakes are functions and
# codesign signs nothing (lib/in-fork.sh). A case that needs a signing of its own
# process starts the driver itself, over the same fakes as programs, guarded as
# a fork is (lib/own-process.sh). The spec sets rkt_tmp, sources helpers.sh and
# sets HOME to its sandbox (rkt_sandbox_home) before this.

# shellcheck source=SCRIPTDIR/in-shell.sh
. "$here/lib/in-shell.sh"
# shellcheck source=SCRIPTDIR/in-fork.sh
. "$here/lib/in-fork.sh"
# shellcheck source=SCRIPTDIR/own-process.sh
. "$here/lib/own-process.sh"
rkt_in_fork_start
rkt_own_start
scripts="$(cd "$here/../scripts" && pwd)"
fakebin="$rkt_tmp/fakebin"
rkt_fakes "$fakebin"
rkt_fork_fakes "$fakebin"
system_path="/usr/bin:/bin:/usr/sbin:/sbin"
# For what is started as a program: the spec's own rm before the system's.
program_path="$rkt_tmp/own-rm:$system_path"
own_guard="$rkt_own_guard"
unset SAMPLE_TOOL_SIGNING_OP_ACCOUNT SAMPLE_TOOL_SIGNING_OP_ITEM
export RKT_HOOKS="$rkt_tmp/hooks.log" RK_SIGNING_PAUSE=0

# The app's settings, then one of the hooks below, then sign.sh's rk_sign:
#   none          no hook: 1Password at this machine
#   remote        the hook writes the file and gives the password
#   local         the hook runs FETCH, as an app's machine route does
#   status N      the hook returns N
#   via X         the hook sets RK_KEY_VIA to X
#   midfail       a command in the hook fails before it would answer remote
#   remotefail    a command in the hook fails once it has answered remote
#   dies          the hook reads a name no one set once it has answered remote
#   machine       the hook runs rk_signing_at_machine, as a hook falling back does
# rk_key_done first logs what it finds of the signing's keychain, on disk and
# on the list ("at report: on disk no, listed 0"), and last the TMPDIR it sees
# ("tmpdir: PATH, exists", "…, gone" or "tmpdir: unset"). With RKT_DONE_FAILS set, it
# fails before its last line; with RKT_DONE_HOLDS set, a fifo the case makes, it
# leaves HOLDS.waiting and reports once a line is written there, or at once
# where Ctrl-C is ignored, which then could never stop it, and fails after ten
# minutes without one, its spec gone; with
# RKT_FETCH_HINT set, the app still defines rk_fetch_failed, a hook 0.6.0 had
# and 0.7.0 took away, which would log its call and give advice:
# nothing calls it now. With RKT_NO_OP set, op is as the shell says of one that
# isn't there, wherever the signing looks.
driver="$rkt_tmp/driver.sh"
cat >"$driver" <<'EOF'
set -euo pipefail
RK_TOOL=sample-tool
RK_BINARY_ID_PREFIX=com.example.sample-tool
RK_IDENTITY="Sample Tool Release Signing"
RK_SIGNING_OP_ACCOUNT_VAR=SAMPLE_TOOL_SIGNING_OP_ACCOUNT
RK_SIGNING_OP_ITEM_VAR=SAMPLE_TOOL_SIGNING_OP_ITEM
RK_RELEASE_SHA1="${RKT_PIN_SET-$RKT_PIN}"
[ -z "${RKT_KEY_SOURCE_NAME:-}" ] || RK_KEY_SOURCE_NAME="$RKT_KEY_SOURCE_NAME"
rk_key_done() {
  local line kc=""
  while IFS= read -r line; do
    case "$line" in "create-keychain -p "*) kc="${line#create-keychain -p * }" ;; esac
  done <"$RKT_LOGS/security"
  printf 'at report: on disk %s, listed %s\n' "$([ -n "$kc" ] && [ -e "$kc" ] && echo yes || echo no)" \
    "$(grep -c 'release-signing' "$RKT_KEYCHAIN_LIST" || true)" >>"$RKT_HOOKS"
  [ -z "${RKT_DONE_FAILS:-}" ] || false
  [ -z "${RKT_DONE_HOLDS:-}" ] || /usr/bin/perl -e '
    my $ignored = ($SIG{INT} // "") eq "IGNORE";
    open my $waiting, ">", "$ARGV[0].waiting" or die;
    close $waiting;
    exit if $ignored;
    alarm 600;
    open my $holds, "<", $ARGV[0] or die;
    my $line = <$holds>;' "$RKT_DONE_HOLDS"
  echo "key done $*" >>"$RKT_HOOKS"
  if [ -z "${TMPDIR+set}" ]; then echo "tmpdir: unset" >>"$RKT_HOOKS"
  elif [ -d "$TMPDIR" ]; then echo "tmpdir: $TMPDIR, exists" >>"$RKT_HOOKS"
  else echo "tmpdir: $TMPDIR, gone" >>"$RKT_HOOKS"; fi
}
if [ -n "${RKT_FETCH_HINT:-}" ]; then
  rk_fetch_failed() {
    echo "fetch failed $*" >>"$RKT_HOOKS"
    echo "The app's advice: relaunch the app, then run again."
  }
fi
[ -z "${RKT_NO_OP:-}" ] || op() { echo "op: command not found" >&2; return 127; }
case "$RKT_HOOK" in
  none) unset -f rk_key_done ;;
  remote) rk_key_source() { printf 'p12' >"$5"; RK_KEY_VIA=remote RK_KEY_PASSWORD=stand-in; } ;;
  local) rk_key_source() { echo "source $1 $2 $3" >>"$RKT_HOOKS"; "$4" || return; RK_KEY_VIA=local; } ;;
  machine) rk_key_source() { rk_signing_at_machine "$2" "$4"; RK_KEY_VIA=local; } ;;
  status) rk_key_source() { return "$RKT_HOOK_ARG"; } ;;
  via) rk_key_source() { printf 'p12' >"$5"; RK_KEY_VIA="$RKT_HOOK_ARG" RK_KEY_PASSWORD=stand-in; } ;;
  midfail) rk_key_source() { false; printf 'p12' >"$5"; RK_KEY_VIA=remote RK_KEY_PASSWORD=stand-in; } ;;
  remotefail) rk_key_source() { printf 'p12' >"$5"; RK_KEY_VIA=remote RK_KEY_PASSWORD=stand-in; false; } ;;
  dies) rk_key_source() { printf 'p12' >"$5"; RK_KEY_VIA=remote RK_KEY_PASSWORD=stand-in; echo "$rkt_never_set"; } ;;
esac
. "$RKT_SCRIPTS/sign.sh"
rk_sign "$@"
[ -z "${RKT_SHOW_PATH:-}" ] || echo "path after: $PATH" >>"$RKT_HOOKS"
EOF
export RKT_SCRIPTS="$scripts"

account=(SAMPLE_TOOL_SIGNING_OP_ACCOUNT=example.1password.com SAMPLE_TOOL_SIGNING_OP_ITEM=op://Vault/Item)
cp /usr/bin/true "$rkt_tmp/stand-in"

# Usage: signs NAME HOOK [ARG] -- [NAME=VALUE | -u NAME]...: signs the stand-in
# binary; signs_apart leaves stdout in $rkt_tmp/stdout and stderr in $rkt_tmp/out.
signs() { signs_by rkt_fork "$@"; }
signs_apart() { signs_by rkt_fork_apart "$@"; }
signs_by() {
  local fork="$1" hook="$3" arg=""
  shift 3
  if [ "$1" != -- ]; then arg="$1"; shift; fi
  shift
  : >"$RKT_HOOKS"
  rm -f "${rkt_tmp:?}/logs/op" "${rkt_tmp:?}/logs/op-ended" "${rkt_tmp:?}/logs/security"
  rkt_keychains_reset
  "$fork" "$rkt_tmp" PATH="$fakebin:$system_path" RKT_HOOK="$hook" RKT_HOOK_ARG="$arg" \
    "${account[@]}" "$@" -- . "$driver" op "$rkt_tmp/stand-in"
}
# The keychain the fake security starts its list with, and the throwaway one
# the last signing made.
login="$rkt_tmp/keychains/login.keychain-db"
kc_of_run() {
  local line kc=""
  while IFS= read -r line; do
    case "$line" in "create-keychain -p "*) kc="${line#create-keychain -p * }" ;; esac
  done <"$rkt_tmp/logs/security"
  echo "$kc"
}

# How many of the fake op's asks ran to their end (RKT_OP_SLEEP's op-ended).
ended() { rkt_calls op-ended; }

# Waits for FILE, which the signing whose process is PID leaves as it gets there;
# 1, at once, where it ended first. Usage: comes_to FILE PID
comes_to() {
  rkt_await came_or_ended "$1" "$2" || true
  [ -e "$1" ]
}
came_or_ended() { [ -e "$1" ] || ! kill -0 "$2" 2>/dev/null; }
