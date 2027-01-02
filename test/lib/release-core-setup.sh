# shellcheck shell=bash
# shellcheck disable=SC2016,SC2154,SC2034 # the app's lines are as written; rkt_tmp is the part's, the rest are its to read
# What the release-core-*-spec files share: the sample app with the hooks
# every case drives through RKT_APPROVE and RKT_CHECKS, its pin the fake
# certificate's, and a key source in place of 1Password, committed and pushed
# to its origin on main, with gh, op, security, codesign, jq and rg as the only
# tools beside the system's, and HOME a sandbox. The spec sets rkt_tmp, and
# sources helpers.sh, before this.
#
# With rkt_ready=1 set too, the app comes with a dry run behind it, its archive kept,
# and releases run answered, each program started once (lib/release-ready.sh): the
# spec runs them with rkt_run all the same, and one with every program real with
# rkt_really.

if [ -n "${rkt_ready:-}" ]; then
  # The app brings the builds it was made with, each where its answers say it is.
  unset RKT_PREBUILT_SHARED
  # shellcheck source=SCRIPTDIR/prebuilt-setup.sh
  . "$here/lib/prebuilt-setup.sh"
  # shellcheck source=SCRIPTDIR/release-ready.sh
  . "$here/lib/release-ready.sh"
  rkt_ready_take
  rkt_ready_answers
else
  rkt_snapshot_for_app "$rkt_tmp/snapshot"
fi
rkt_sandbox_home
fakebin="$rkt_tmp/fakebin"
rkt_fakes "$fakebin"
# The two real tools beside the system's: approval.sh matches words with jq, and
# the archive is searched for private details with rg.
rkt_jq="$(command -v jq)" || { echo "release-core-spec: jq is not installed: brew install jq" >&2; exit 1; }
rkt_rg="$(command -v rg)" || { echo "release-core-spec: ripgrep is not installed: brew install ripgrep" >&2; exit 1; }
ln -s "$rkt_jq" "$fakebin/jq"
ln -s "$rkt_rg" "$fakebin/rg"
export PATH="$fakebin:/usr/bin:/bin:/usr/sbin:/sbin"
unset SAMPLE_TOOL_SIGNING_OP_ACCOUNT SAMPLE_TOOL_SIGNING_OP_ITEM BASH_ENV
export RKT_HOOKS="$rkt_tmp/hooks.log"
# The release's installer test of its own archive is release-core-install-
# test-spec's subject alone: every other part skips it, under the marker
# rkt_sandbox_home set (MAINTAINING.md).
export RKT_SKIP_INSTALL_TEST=1
# The full check a release asks for, a stand-in (release-core-full-check-spec).
# shellcheck source=SCRIPTDIR/full-check-setup.sh
. "$here/lib/full-check-setup.sh"

# The sample app, with the hooks every case drives through RKT_APPROVE and
# RKT_CHECKS, its pin the fake certificate's, and a key source in place of
# 1Password; committed and pushed to its origin on main.
app="$rkt_tmp/app"
origin="$rkt_tmp/origin.git"
if [ -z "${rkt_ready:-}" ]; then
rkt_sample_app "$rkt_tmp/snapshot" "$app"
# shellcheck disable=SC2016 # expanded when the app runs
printf '%s\n' \
  'RK_RELEASE_SHA1="${RKT_PIN_SET-'"$RKT_PIN"'}"' \
  'rk_app_option() {' \
  '  case "$1" in' \
  '    --approver) [ $# -ge 2 ] || rk_usage_die "--approver needs a value"; RKT_APPROVER="$2"; RK_OPTION_TAKES=2 ;;' \
  '    *) return 1 ;;' \
  '  esac' \
  '}' \
  'rk_approve() {' \
  '  echo "approve $* by ${RKT_APPROVER:-no one}" >>"$RKT_HOOKS"' \
  '  case "${RKT_APPROVE:-}" in' \
  '    refuse) return 1 ;;' \
  '    die) rk_die "the app says no" ;;' \
  '    ends) exit 0 ;;' \
  '    record) RK_RECORD_LINE="Released on the app'"'"'s own check, by ${RKT_APPROVER:-no one}." ;;' \
  '    named) rk_refuse_unless_named "${RKT_MESSAGE-$RKT_WORDS}" "$RKT_WORDS" "message m-0001" ;;' \
  '    one-text) rk_words_name_app "$RKT_WORDS" || rk_refuse_unnamed "the question" "it approves another app'"'"'s release." ;;' \
  '  esac' \
  '}' \
  'RK_RELEASE_GATES="${RKT_RELEASE_GATES-check spec-check}"' \
  '[ -z "${RKT_OLD_CHECKS:-}" ] || rk_release_checks() { echo "old checks" >>"$RKT_HOOKS"; }' \
  'rk_preflight() { echo "preflight" >>"$RKT_HOOKS"; }' \
  'rk_key_source() {' \
  '  echo "key source $2 | $3" >>"$RKT_HOOKS"' \
  '  [ -z "${RKT_KEY_STATUS:-}" ] || return "$RKT_KEY_STATUS"' \
  '  printf "stand-in p12" >"$5"' \
  '  RK_KEY_VIA=remote RK_KEY_PASSWORD=stand-in' \
  '}' \
  'rk_key_done() { echo "key done $*" >>"$RKT_HOOKS"; }' \
  'rk_verify() {' \
  '  echo "verify ${1##*/} $2 $(test -d "$1/Sample Viewer.app" && echo with-bundle)" >>"$RKT_HOOKS"' \
  '  case "${RKT_VERIFY:-}" in' \
  '    refuse) echo "the viewer says 0.0.0, not $2"; return 3 ;;' \
  '    fail-first) false; echo "after the failure" >>"$RKT_HOOKS" ;;' \
  '  esac' \
  '}' \
  'rk_description_preamble() {' \
  '  [ -z "${RKT_PREAMBLE_FAILS:-}" ] || return 4' \
  '  echo "Sample Viewer $1 installs into ~/Applications.${RKT_PREAMBLE_SAYS:-}"' \
  '}' \
  'RK_DISPLAY_NAME="${RKT_DISPLAY_NAME:-}"' \
  'RK_APPROVAL_NAMES="${RKT_APPROVAL_NAMES:-}"' \
  'RK_SIGNING_LABEL="${RKT_SIGNING_LABEL:-}"' \
  'RK_SIGNING_PROGRESS_LABEL="${RKT_SIGNING_PROGRESS_LABEL:-}"' \
  'RK_DESCRIPTION_NOUN="${RKT_DESCRIPTION_NOUN:-}"' \
  '[ -z "${RKT_NO_NEW_HOOKS:-}" ] || unset -f rk_verify rk_description_preamble' \
  '[ -z "${RKT_NO_KEY_SOURCE:-}" ] || unset -f rk_key_source rk_key_done' \
  '[ -z "${RKT_SOURCE_APPROVES:-}" ] || unset -f rk_app_option rk_approve' \
  'RK_APPROVAL_SOURCE_PATH="${RKT_APPROVAL_SOURCE_PATH:-}"' \
  'RK_ARCHS="${RKT_ARCHS:-}"' \
  'eval "rkt_sample_$(declare -f rk_build)"' \
  'rk_build() {' \
  '  if [ -n "${RKT_THIN:-}" ]; then RK_ARCHS=arm64 rkt_build_once; else rkt_build_once; fi' \
  '  [ -z "${RKT_TOOL_SAYS:-}" ] || rkt_tool_saying "$RKT_TOOL_SAYS" "$RK_LOG_DIR/build/sample-tool"' \
  '  [ -z "${RKT_BUILD_EDITS:-}" ] || echo "/* an edit */" >>"$RK_ROOT/src/sample-tool.c"' \
  '}' \
  'rk_binary_version() { [ -z "${RKT_BINARY_VERSION:-}" ] || echo "$RKT_BINARY_VERSION"; }' \
  'rkt_tool_saying() {' \
  '  printf "#include <stdio.h>\nint main(void) { puts(\"%s\"); return 0; }\n" "$1" | xcrun clang -x c -o "$2" - >&2' \
  '}' \
  >>"$app/bin/lib/app.sh"
# The build each case's rk_build runs is a clone of one made for its setting;
# a case whose subject is the compile keeps a real build (RKT_REAL_BUILD).
# shellcheck source=SCRIPTDIR/prebuilt-setup.sh
. "$here/lib/prebuilt-setup.sh"
rkt_prebuilt_install "$app/bin/lib/app.sh"
# A gate of the spec's own beside the sample's make check, which records: it
# logs each run, its noise kept in its log, and follows RKT_CHECKS, failing on
# its first line that fails or writing into the tree. It records nothing, so
# it runs on every release. The gates read RKT_NARROW, which the Makefile names.
# shellcheck disable=SC2016 # make's own words
printf '%s\n' '' 'RK_GATE_VARIABLES = RKT_NARROW' 'spec-check:' \
  '	@echo "checks" >>"$$RKT_HOOKS"' \
  '	@echo "a passing check'"'"'s noise"' \
  '	@[ "$$RKT_CHECKS" != fail-first ]' \
  '	@echo "spec-check went on" >>"$$RKT_HOOKS"' \
  '	@[ "$$RKT_CHECKS" != write ] || : >untracked-by-a-check' >>"$app/Makefile"
rkt_stand_in_full_check "$app"
rkt_git -C "$app" add -A
rkt_git -C "$app" commit -qm "sample-tool's hooks for the spec"
rkt_git init -q --bare "$origin"
rkt_git -C "$app" remote add origin "$origin"
rkt_git -C "$app" push -q origin main
else
  rkt_ready_commit="$(<"$app/.git/refs/heads/main")"
  for rkt_ready_tree in "$HOME"/Library/Caches/ReleaseKit/gate-records/trees/*; do rkt_ready_tree="${rkt_ready_tree##*/}"; done
  # A full check passed on this commit, as make check's record says, its one gate.
  export RKT_RELEASE_GATES=check
  rkt_run_as="$(declare -f rkt_run)"
  eval "rkt_really ${rkt_run_as#rkt_run }"
  rkt_run() { rkt_answered "$@"; }
  # A spec in which no look for private details and no fetch is the subject sets
  # rkt_answer_looks=1 beside rkt_ready=1, and neither then starts anything.
  if [ -n "${rkt_answer_looks:-}" ]; then
    rkt_looks_alone=1
    # shellcheck source=SCRIPTDIR/release-stand-ins.sh
    . "$here/lib/release-stand-ins.sh"
    rkt_looks_alone=""
  fi
fi

signing=(env SAMPLE_TOOL_SIGNING_OP_ACCOUNT=example.1password.com SAMPLE_TOOL_SIGNING_OP_ITEM=op://Vault/Item)

# Nothing was tagged here or at the origin, nothing published, op never asked.
untouched() {
  [ -z "$(git -C "$app" tag -l)" ] && [ -z "$(git -C "$origin" tag -l)" ] \
    && ! gh_created_release && [ "$(rkt_calls op)" = 0 ]
}

# Whether a line of the gh fake's log starts with "release create", as
# grep -qs '^release create' would say: 0 (one does), 1 (none does) or, for a
# log with a NUL, whatever grep says. The log is read whole under LC_ALL=C
# (which ends with the function, so grep runs in the caller's locale).
gh_created_release() {
  local rc=0
  gh_log_has_create || rc=$?
  if [ "$rc" = 2 ]; then
    grep -qs '^release create' "$rkt_tmp/logs/gh"
  else
    return "$rc"
  fi
}
gh_log_has_create() {
  local LC_ALL=C text rc=0
  [ -f "$rkt_tmp/logs/gh" ] && [ -r "$rkt_tmp/logs/gh" ] || return 1
  IFS= read -r -d '' text <"$rkt_tmp/logs/gh" || rc=$?
  [ "$rc" = 1 ] || return 2
  [[ $text == "release create"* || $text == *$'\n'"release create"* ]]
}

# Usage: refuses NAME STATUS WHY COMMAND...
refuses() {
  local name="$1" status="$2" why="$3"
  shift 3
  rkt_run "$app" "$@"
  rkt_check "$name: exits $status" test "$rkt_status" = "$status"
  rkt_check "$name: says $why" rkt_says "$why"
  rkt_check "$name: nothing tagged or published" untouched
}

# An app's RK_TIP_ settings, which 0.4 printed after a refusal, are no longer
# read: the refusal is said, and the tip never is.
# Usage: tip_unsaid TEXT TIP
tip_unsaid() {
  if grep -qF -- "$1" "$rkt_tmp/out" && ! grep -qF -- "$2" "$rkt_tmp/out"; then return 0; fi
  sed 's/^/        /' "$rkt_tmp/out" >&2
  return 1
}
# Runs COMMAND... with RK_TIP_NAME set, then checks the refusal TEXT is said
# without it. Usage: tipped NAME TEXT COMMAND...
tipped() {
  local name="$1" text="$2"
  shift 2
  rkt_run "$app" env "RK_TIP_$name=The app's tip for $name." "$@"
  rkt_check "RK_TIP_$name set: the refusal, and never the tip" tip_unsaid "$text" "The app's tip for $name."
}
last_line_is() { [ "$(tail -1 "$rkt_tmp/out")" = "$1" ]; }
# A dry run from scratch, with ASSIGNMENTS (VAR=value) set for it: a ready app's is
# packaged anew, and its gate trusted by its record. Usage: dry_run [ASSIGNMENT...]
dry_run() {
  local fresh=(--fresh)
  [ -z "${rkt_ready:-}" ] || { fresh=(); rm -rf "${app:?}/dist"; }
  rkt_run "$app" "${signing[@]}" "$@" bin/release ${fresh[@]+"${fresh[@]}"} --dry-run
}
# The unpacked archive in DIR as the release's archive again, its checksum too,
# recording no more of its files than bin/package does, or the check for private
# details would refuse it first. Usage: repack DIR [TAR-OPTION]...
repack() {
  COPYFILE_DISABLE=1 /usr/bin/tar --uid 0 --gid 0 --uname root --gname wheel --no-xattrs --no-fflags "${@:2}" \
    -czf "$app/dist/$RKT_ASSET" -C "$1" sample-tool
  (cd "$app/dist" && shasum -a 256 "$RKT_ASSET" >"$RKT_ASSET.sha256")
}
# A PATH with every fake but op.
mkdir -p "$rkt_tmp/no-op"
for tool in gh security codesign shellcheck; do ln -s "$fakebin/$tool" "$rkt_tmp/no-op/$tool"; done
# git told not to look at FILE..., changed and never committed, so that the app
# stays on the ready archive's commit. Usage: rkt_overlooked FILE...
rkt_overlooked() { rkt_git -C "$app" update-index --assume-unchanged "$@"; }
