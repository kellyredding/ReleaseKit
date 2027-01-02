# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034 # the setup's names, and the specs' to read
# What release-core-full-check-spec, its -stops-, its -again- and its -real- one, and
# release-core-moved-spec share: the sample app with two gates a full check holds and one
# it doesn't, a release of it, and what its hooks said, in order. Sourced after
# lib/release-core-setup.sh.
#
# What comes before the gates and isn't about them, the two looks for private details,
# the fetch and the question about the installer test, answers at once, in the release's
# own shell alone, as in release-core-gate-narrowing-spec: other specs hold it. Not with
# rkt_whole=1, for a release all of whose programs are asked.

# shellcheck source=SCRIPTDIR/../../scripts/gates.sh
. "$rkt_root/scripts/gates.sh"
[ -n "${rkt_whole:-}" ] || cat >>"$rkt_tmp/answers.given" <<'EOF'
bash() { case "$*" in *"check-disclosure.sh --release"* | *"vendor-check.sh disclosure "*) ;; *) rkt_ask 0 bash "$@" ;; esac; }
git() { case "$1" in fetch) ;; *) rkt_ask 0 git "$@" ;; esac; }
env() { case "$*" in *"make --no-print-directory -n install-test") ;; *) rkt_ask 0 env "$@" ;; esac; }
EOF

# The app: two gates with lists, check and server-check, and spec-check, a gate of its
# own that a full check doesn't hold.
made="$(<"$app/Makefile")"
printf '%s\n' 'RK_MORE_GATES = server-check' 'RK_TESTS_server-check = server-run' "$made" 'server-run:' '	@:' >"$app/Makefile"
rkt_committed "two gates with lists"
export RKT_RELEASE_GATES="check spec-check"
store="$HOME/Library/Caches/ReleaseKit/gate-records"
# No record, no archive, and no line of an earlier case's. Usage: anew
anew() { : >"$RKT_HOOKS"; rm -rf "${store:?}" "${app:?}/dist"; }
# How many of RKT_HOOKS's lines begin with TEXT.
hooked() { local line n=0; while IFS= read -r line; do case "$line" in "$1"*) n=$((n + 1)) ;; esac; done <"$RKT_HOOKS"; echo "$n"; }
# What each hook said, in the order it ran, a word each.
order() {
  local line said=""
  while IFS= read -r line; do
    case "$line" in
      "approve "*) said+="approved " ;;
      "full check "*) said+="full-check " ;;
      checks) said+="spec-check " ;;
      "key source "*) said+="key " ;;
    esac
  done <"$RKT_HOOKS"
  test "$said" = "$1" || { echo "        in order: $said" >&2; return 1; }
}
releases() { rkt_run "$app" "${signing[@]}" "$@"; }

# A release as far as its signing, whose key source then fails: what most cases are about
# has all been said by then. release-core-full-check-real-spec has whole ones.
# Usage: signs [NAME=VALUE]... COMMAND...; signing: that is where the last one ended.
signs() { releases RKT_KEY_STATUS=4 "$@"; }
signing() { rkt_says "==> Signing sample-tool (op)" && test "$(hooked "key source")" = 1; }
# One that ends sooner, at the gate a full check doesn't hold, which fails: what it does
# about the full check comes before that. Usage: checks [NAME=VALUE]... COMMAND...;
# checked: that is where the last one ended.
checks() { releases RKT_CHECKS=fail-first "$@"; }
checked() { rkt_says "bin/release: a check failed; nothing was packaged." && test "$(hooked checks)" = 1; }
# It got no further than its full check: nothing was packaged, nor a key or 1Password
# asked for. Usage: nothing_signed
nothing_signed() { order "approved full-check " && test ! -e "$app/dist/$RKT_ASSET" && test "$(rkt_calls op)" = 0 && untouched; }
running="==> Running make full-check, before anything is signed: no full check is recorded on this same tree, for"
ended="bin/release: the full check didn't pass, so nothing was packaged or signed. Fix it, then release again. Its own last words:"
