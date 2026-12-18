# shellcheck shell=bash
# shellcheck disable=SC2016,SC2034,SC2154 # each eval'd check, and the app's own lines, are expanded when they run, their variables read then; rkt_tmp is the part's
# What the package-jobs-*-spec files share: the sample app with a package job
# of its own, smoke-build, and a slow-gate, packaged ad hoc through package(),
# with gh, op, security and codesign as fakes (codesign signs ad hoc for real),
# PATH holding nothing else but the system's, and HOME a sandbox. The spec sets
# rkt_tmp, and sources helpers.sh, before this.

rkt_snapshot_for_app "$rkt_tmp/snapshot"
rkt_sandbox_home
fakebin="$rkt_tmp/fakebin"
rkt_fakes "$fakebin"
export PATH="$fakebin:/usr/bin:/bin:/usr/sbin:/sbin"
unset SAMPLE_TOOL_SIGNING_OP_ACCOUNT SAMPLE_TOOL_SIGNING_OP_ITEM BASH_ENV GIT_CONFIG_COUNT MAKEFLAGS MAKELEVEL
unset RK_GATE_ROOT RK_GATE_START RK_GATE_ENVIRONMENT
export RKT_HOOKS="$rkt_tmp/hooks.log" RKT_SMOKE_DIR="$rkt_tmp/smoke"
export RK_REAL_HOME="$rkt_tmp/real home"
mkdir -p "$RK_REAL_HOME"

# The sample app with a job of its own, smoke-build, which builds a smoke
# test outside the tree (it fails with RKT_JOB_FAILS set), and an
# rk_after_build that runs it. With RKT_MEETS a folder, the job and the build
# each wait up to a minute to see the other start.
app="$rkt_tmp/app"
rkt_sample_app "$rkt_tmp/snapshot" "$app"
printf '%s\n' \
  'RK_MIN_MACOS=14' \
  'RK_PACKAGE_GATES="${RKT_PACKAGE_GATES-syntax}"' \
  'RK_PACKAGE_JOBS="${RKT_PACKAGE_JOBS-smoke-build}"' \
  'eval "rkt_sample_$(declare -f rk_build)"' \
  'rk_build() {' \
  '  if [ -n "${RKT_MEETS:-}" ]; then' \
  '    : >"$RKT_MEETS/build-started"' \
  '    i=0' \
  '    while [ ! -e "$RKT_MEETS/job-started" ]; do' \
  '      i=$((i + 1))' \
  '      [ "$i" -lt 600 ] || { echo "the job never started beside the build" >&2; return 1; }' \
  '      sleep 0.1' \
  '    done' \
  '  fi' \
  '  echo "build: install test $RK_INSTALL_TEST" >>"$RKT_HOOKS"' \
  '  [ -z "${RKT_BUILD_CHECK:-}" ] || rk_gate_check build-specs rkt_build_specs' \
  '  rkt_build_once' \
  '  [ -z "${RKT_GATE_GO:-}" ] || echo "build ended" >>"$RKT_HOOKS"' \
  '}' \
  'rkt_build_specs() { echo "build-specs ran" >>"$RKT_HOOKS"; [ "$RKT_BUILD_CHECK" != fail ]; }' \
  'rk_after_build() {' \
  '  echo "after build" >>"$RKT_HOOKS"' \
  '  echo "after build: install test $RK_INSTALL_TEST" >>"$RKT_HOOKS"' \
  '  [ -z "$RK_PACKAGE_JOBS" ] || "$RKT_SMOKE_DIR/smoke" >>"$RKT_HOOKS"' \
  '}' >>"$app/bin/lib/app.sh"
# The build each case's rk_build runs is a clone of one made for its setting.
# shellcheck source=SCRIPTDIR/prebuilt-setup.sh
. "$here/lib/prebuilt-setup.sh"
rkt_prebuilt_install "$app/bin/lib/app.sh"
printf '%s\n' '' '.PHONY: smoke-build' 'smoke-build:' \
  '	@echo "smoke-build ran" >>"$$RKT_HOOKS"' \
  '	@echo "smoke-build: install test $$RK_INSTALL_TEST" >>"$$RKT_HOOKS"' \
  '	@echo "the job'"'"'s own words"' \
  '	@if [ -n "$$RKT_MEETS" ]; then : >"$$RKT_MEETS/job-started"; i=0; while [ ! -e "$$RKT_MEETS/build-started" ]; do i=$$((i + 1)); [ $$i -lt 600 ] || exit 1; sleep 0.1; done; fi' \
  '	@[ -z "$$RKT_JOB_FAILS" ]' \
  '	@mkdir -p "$$RKT_SMOKE_DIR" && printf "#!/bin/sh\necho \"smoke ran\"\n" >"$$RKT_SMOKE_DIR/smoke" && chmod +x "$$RKT_SMOKE_DIR/smoke"' \
  >>"$app/Makefile"
# slow-gate, a gate that ends only once the spec creates RKT_GATE_GO (up to a
# minute), saying it started in RKT_GATE_STARTED and, as it ends, in RKT_HOOKS.
printf '%s\n' '' '.PHONY: slow-gate' 'slow-gate:' \
  '	@: >"$$RKT_GATE_STARTED"' \
  '	@i=0; while [ ! -e "$$RKT_GATE_GO" ]; do i=$$((i + 1)); [ $$i -lt 600 ] || exit 1; sleep 0.1; done' \
  '	@echo "slow-gate ended" >>"$$RKT_HOOKS"' \
  >>"$app/Makefile"
printf 'installer=own\n' >>"$app/releasekit.conf"
rkt_git -C "$app" commit -qam "sample-tool's package job for the spec"

out="$rkt_tmp/dist"
# Usage: package [ENV]...: bin/package --local --sign adhoc.
package() {
  : >"$RKT_HOOKS"
  : >"$rkt_tmp/logs/codesign"
  rm -rf "${out:?}" "${RKT_SMOKE_DIR:?}"
  rkt_run "$app" env "$@" bin/package --local --sign adhoc --out "$out"
}
# Usage: hook_line TEXT: the number of RKT_HOOKS's first line that is TEXT.
hook_line() { grep -nx -- "$1" "$RKT_HOOKS" | head -1 | cut -d: -f1; }
