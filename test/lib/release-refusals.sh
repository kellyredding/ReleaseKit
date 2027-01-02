# shellcheck shell=bash
# shellcheck disable=SC2016,SC2154 # the given lines are the release's own; rkt_tmp, app and origin are the setup's
# What the release-core-refusals*-spec parts share, beside lib/release-core-setup.sh,
# which the spec sources first with rkt_ready=1: both gates, an app's tip that is never
# said, and the stand-ins, whose table release-core-refusals-spec's head holds.

# The gate that logs each run too, or "no check ran" would be so whatever happened.
export RKT_RELEASE_GATES="check spec-check"

# A refusal's one run also carries the app's RK_TIP_NAME, which is never said:
# tip_env NAME gives the assignment for that run, and tip_never_said NAME TEXT
# checks the run's output, where the case that ran it again used to stand.
tip_env() { printf "RK_TIP_%s=The app's tip for %s." "$1" "$1"; }
tip_never_said() {
  rkt_check "RK_TIP_$1 set: the refusal, and never the tip" tip_unsaid "$2" "The app's tip for $1."
}

# The stand-ins, with what the ready app holds, to refuse a question asked of another
# state. One asked what it can't answer says so in a file, which the spec's last check
# reads (rkt_stand_ins_knew): inside a $(...) its exit would end that alone. The cases
# about the looks set RKT_REAL_LOOKS, and the one about the fetch RKT_REAL_FETCH.
printf 'rkt_made_makefile=%q rkt_made_look=%q rkt_made_half=%q rkt_made_origin=%q\n' "$(<"$app/Makefile")" \
  "$(<"$app/scripts/check-disclosure.sh")" "$(<"$app/scripts/check-disclosure.app.sh")" "$origin" >>"$rkt_tmp/answers.given"
cat >>"$rkt_tmp/answers.given" <<'EOF'
rkt_unknown() { echo "no answer for: $*" >>"$rkt_tmp/stood-in.unknown"; exit 70; }
# Whether FILE holds TEXT, its last line breaks aside, read with no fork.
rkt_holds() {
  local rkt_held=""
  IFS= read -r -d '' rkt_held <"$1" || :
  while [[ "$rkt_held" == *$'\n' ]]; do rkt_held="${rkt_held%$'\n'}"; done
  [ "$rkt_held" = "$2" ]
}
rkt_as_made() { rkt_holds scripts/check-disclosure.sh "$rkt_made_look" && rkt_holds scripts/check-disclosure.app.sh "$rkt_made_half"; }
if [ -z "${RKT_REAL_LOOKS:-}" ]; then
  bash() {
    case "$#:${1:-}:${2:-}" in
      2:scripts/check-disclosure.sh:--release) rkt_as_made || rkt_unknown "bash $*, of other checks"; echo clean ;;
      3:*/scripts/vendor-check.sh:disclosure) rkt_as_made || rkt_unknown "bash $*, of other checks" ;;
      3:*/scripts/check-disclosure.sh:--release | 3:scripts/check-disclosure.sh:--archive) rkt_ask 0 bash "$@" ;;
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
