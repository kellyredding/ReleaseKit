# shellcheck shell=bash
# shellcheck disable=SC2016,SC2154 # the given lines are the release's own; rkt_tmp, app and origin are the setup's
# Slow questions a release asks on its way to what a spec is about, answered in the
# release's own shell alone, each as the real program answers of the app made ready:
#   - rkt_answer_looks=1, set with rkt_ready=1 before lib/release-core-setup.sh: every look
#     for private details, and the fetch, where neither is the spec's subject. No more to do.
#   - This sourced after the setup: the repository's and assembly's looks, the fetch, the
#     gate and install test questions; the spec ends with rkt_stand_ins_knew.
# RKT_REAL_LOOKS set leaves the looks real, RKT_REAL_FETCH the fetch, for a case too.

# Records the app as it is now as what the stand-ins answer of: a question asked of
# another state is refused. Usage: rkt_stand_ins_made, again after a case set that changes
# the check for private details or the Makefile on purpose.
rkt_stand_ins_made() {
  printf 'rkt_made_makefile=%q rkt_made_look=%q rkt_made_half=%q rkt_made_origin=%q rkt_answer_looks=%q\n' "$(<"$app/Makefile")" \
    "$(<"$app/scripts/check-disclosure.sh")" "$(<"$app/scripts/check-disclosure.app.sh")" "$origin" "${rkt_answer_looks:-}" >>"$rkt_tmp/answers.given"
}
rkt_stand_ins_made
# One asked what it can't answer says so in a file, which the spec's last check reads:
# inside a $(...) its exit would end that alone.
cat >>"$rkt_tmp/answers.given" <<'EOF'
rkt_unknown() { echo "no answer for: $*" >>"$rkt_tmp/stood-in.unknown"; exit 70; }
# Whether FILE holds TEXT, its last line breaks aside, read with no fork.
rkt_holds() {
  local rkt_held=""
  IFS= read -r -d '' rkt_held <"$1" || :
  while [[ "$rkt_held" == *$'\n' ]]; do rkt_held="${rkt_held%$'\n'}"; done
  [ "$rkt_held" = "$2" ]
}
# Whether the app at ROOT, none for the folder the release is in, looks as it did.
rkt_as_made() { rkt_holds "${1:-}scripts/check-disclosure.sh" "$rkt_made_look" && rkt_holds "${1:-}scripts/check-disclosure.app.sh" "$rkt_made_half"; }
if [ -z "${RKT_REAL_LOOKS:-}" ]; then
  bash() {
    case "$#:${1:-}:${2:-}" in
      2:scripts/check-disclosure.sh:--release) rkt_as_made || rkt_unknown "bash $*, of other checks"; echo clean ;;
      3:*/scripts/vendor-check.sh:disclosure) rkt_as_made || rkt_unknown "bash $*, of other checks" ;;
      3:*/scripts/check-disclosure.sh:--release | 3:scripts/check-disclosure.sh:--archive)
        if [ -z "$rkt_answer_looks" ]; then rkt_ask 0 bash "$@"; return; fi
        rkt_as_made "${1%scripts/check-disclosure.sh}" || rkt_unknown "bash $*, of other checks"
        echo clean ;;
      *check-disclosure.sh* | *vendor-check.sh*) rkt_unknown "bash $*" ;;
      *) rkt_ask 0 bash "$@" ;;
    esac
  }
fi
# A fetch brings nothing only while the origin's main is what this checkout last saw,
# and the origin has no tag.
if [ -z "${RKT_REAL_FETCH:-}" ]; then
  git() {
    local rkt_there="" rkt_here=""
    case "${1:-}" in
      fetch)
        [ "$*" = "fetch -q origin main --tags" ] || rkt_unknown "git $*"
        IFS= read -r rkt_there <"$rkt_made_origin/refs/heads/main" && IFS= read -r rkt_here <.git/refs/remotes/origin/main \
          && [ "$rkt_there" = "$rkt_here" ] || rkt_unknown "git $*, the origin having moved"
        set -- "$rkt_made_origin"/refs/tags/*
        [ ! -e "$1" ] || rkt_unknown "git fetch, the origin holding a tag" ;;
      *) rkt_ask 0 git "$@" ;;
    esac
  }
fi
EOF
# The setup takes those alone for rkt_answer_looks.
[ -n "${rkt_looks_alone:-}" ] || cat >>"$rkt_tmp/answers.given" <<'EOF'
make() {
  case "$*" in
    "--no-print-directory -s releasekit-gate-why")
      [ -z "${MAKEFLAGS:-}${RKT_NARROW+set}" ] && rkt_holds Makefile "$rkt_made_makefile" \
        || rkt_unknown "make $*, narrowed or of another Makefile"
      : >"$RK_GATE_WHY" ;;
    *releasekit-gate-why*) rkt_unknown "make $*" ;;
    *) rkt_ask 0 make "$@" ;;
  esac
}
env() {
  case "$*" in
    "-u MAKEFLAGS -u MFLAGS make --no-print-directory -n install-test")
      rkt_holds Makefile "$rkt_made_makefile" || rkt_unknown "env $*, of another Makefile" ;;
    *" -n install-test"*) rkt_unknown "env $*" ;;
    *) rkt_ask 0 env "$@" ;;
  esac
}
EOF

# Whether no stand-in was asked what it doesn't know, a spec's last check.
rkt_stand_ins_knew() {
  rkt_check "every stand-in was asked only what it knows" \
    eval '[ ! -s "$rkt_tmp/stood-in.unknown" ] || { cat "$rkt_tmp/stood-in.unknown" >&2; false; }'
}
