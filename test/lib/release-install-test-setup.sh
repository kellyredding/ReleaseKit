# shellcheck shell=bash
# shellcheck disable=SC2016,SC2034,SC2154 # the app's lines and make's own words; the rest are the parts' to read
# What the release-core-install-test*-spec parts share, after release-core-setup.sh
# with the ready app: an app whose make install-test says what it was handed and
# when, and whose build says that it ran, and what reads those lines.

unset RKT_SKIP_INSTALL_TEST
# The release's archive is signed by the fake codesign, ad hoc, under the pin
# the manifest records: the installer test shows its signatures as the
# stand-in certificate's, by the identity's name, as a real release's are.
# Each make install-test logs the archive it was handed, its checksum, and
# whether the stamp and a tag were there yet; RKT_INSTALL_EXTRA adds the
# installer test's arguments a case gives it.
#
# The script that logs it, run by make with no shell in between, which starts
# shasum and no other program: the tags are counted from git's own files.
rkt_seen_install_test() {
  local sum stamp=none tags=0 ref
  sum="$(shasum -a 256 <"$RK_INSTALL_TEST_ARCHIVE")"
  [ ! -f dist/.checked-commit ] || stamp="$(<dist/.checked-commit)"
  for ref in .git/refs/tags/*; do [ ! -e "$ref" ] || tags=$((tags + 1)); done
  [ ! -f .git/packed-refs ] || while read -r _ ref; do
    case "$ref" in refs/tags/*) tags=$((tags + 1)) ;; esac
  done <.git/packed-refs
  echo "install test of $RK_INSTALL_TEST_ARCHIVE ${sum%% *} stamp:$stamp tags:$tags" >>"$RKT_HOOKS"
}
{ declare -f rkt_seen_install_test; echo rkt_seen_install_test; } >"$rkt_tmp/install-test-seen"
export RKT_STAND_IN_CERT="$rkt_tmp/stand-in.der"
printf '%s' "$RKT_CERT" >"$RKT_STAND_IN_CERT"
# The install test alone gets HOME and TMPDIR resolved: its guard reads HOME's
# keychain list, which security names by the resolved path. A release given them
# so would be answered nothing the ready app kept.
printf '%s\n' '' \
  'install-test: export HOME := $(realpath $(HOME))' \
  'install-test: export TMPDIR := $(realpath $(TMPDIR))' \
  'RK_INSTALL_TEST_ARGS += --certificate $(RKT_STAND_IN_CERT) --authority "$(RKT_IDENTITY)" $(RKT_INSTALL_EXTRA)' \
  'install-test: spec-install-seen' \
  '.PHONY: spec-install-seen' \
  'spec-install-seen:' \
  '	@/bin/bash ../install-test-seen' \
  >>"$app/Makefile"
printf '%s\n' \
  'eval "rkt_seen_$(declare -f rk_build)"' \
  'rk_build() { echo "build, install test $RK_INSTALL_TEST" >>"$RKT_HOOKS"; rkt_seen_rk_build; }' \
  >>"$app/bin/lib/app.sh"
# As the release names it: TMPDIR ends in a slash, and cd leaves one of the two.
archive="$(cd "$app" && pwd)/dist/$RKT_ASSET"

# For a part about how the release runs the installer test, not about what that
# test finds: a stand-in in the vendored one's place, behind the real make and
# bin/install-test. The release's looks for private details and its fetch are
# stood in for too, which other specs hold: each new setting of make's would
# otherwise start every program of theirs again. So is its question about an
# install-test target, of the Makefile as it is now: of any other, make is asked
# (release-core-install-test-reuse-spec, "no install-test target").
stand_in_installer() {
  printf 'rkt_seen_makefile=%q\n' "$(<"$app/Makefile")" >>"$rkt_tmp/answers.given"
  rm -f "${app:?}/vendor/ReleaseKit/test/installer"
  # Through a link of the spec's own: one the app commits would name this
  # machine's home.
  ln -s "$rkt_root/test/fixtures/release-install-test/installer" "$rkt_tmp/stand-in-installer"
  ln -s ../../../../stand-in-installer "$app/vendor/ReleaseKit/test/installer"
  # Only make reads a case's MAKEFLAGS, and no program the release asks reads the
  # harness's marker: asked without the one and with the other, each is answered
  # as the ready app's release was.
  cat >>"$rkt_tmp/answers.given" <<'EOF'
bash() { case "$*" in *"check-disclosure.sh --"* | *"vendor-check.sh disclosure "*) ;; *) rkt_ask 0 bash "$@" ;; esac; }
git() { case "$1" in fetch) ;; *) rkt_ask 0 git "$@" ;; esac; }
env() {
  case "$*" in
    "-u MAKEFLAGS -u MFLAGS make --no-print-directory -n install-test") [[ "$(<Makefile)" == "$rkt_seen_makefile" ]] || rkt_ask 0 env "$@" ;;
    *) rkt_ask 0 env "$@" ;;
  esac
}
rkt_t="$(declare -f rkt_ask)"
eval "rkt_asked_as_is ${rkt_t#rkt_ask }"
rkt_ask() {
  case "$2" in
    make | env) rkt_asked_as_is "$@" ;;
    *) (unset MAKEFLAGS; export RK_SANDBOX=1; rkt_asked_as_is "$@") ;;
  esac
}
EOF
}

# Usage: hooked PATTERN: how many lines of the hooks' log match PATTERN.
hooked() { grep -cF -- "$1" "$RKT_HOOKS" || true; }
# Usage: seen_first FIRST THEN: the hooks' log has a FIRST line before a THEN one.
seen_first() {
  local line first=""
  while IFS= read -r line; do
    case "$line" in "$1"*) first=1 ;; esac
    [ -z "$first" ] || case "$line" in "$2"*) return 0 ;; esac
  done <"$RKT_HOOKS"
  return 1
}
# Usage: handed: how many install tests were handed the archive as it is now.
handed() { hooked "install test of $archive $(shasum -a 256 <"$archive" | cut -c1-64) "; }
# Nothing under the release's TMPDIR of the step's own once it has ended.
left_nothing() {
  local left
  for left in "$rkt_tmp"/tmp/{sample-tool-release-install-test,releasekit-install-test,release-installer}.*; do
    [ ! -e "$left" ] || return 1
  done
}
