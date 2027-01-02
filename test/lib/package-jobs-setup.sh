# shellcheck shell=bash
# shellcheck disable=SC1003,SC2016,SC2034,SC2129,SC2154 # a Makefile's lines that go on; each eval'd check, and the app's own lines, are expanded when they run, their variables read then; each block of app.sh is appended by itself; rkt_tmp is the part's
# What the package-jobs-*-spec files share: the sample app with a package job
# of its own, smoke-build, its whole build as two more, build-tool and
# build-viewer, and a slow-gate, packaged ad hoc through package(),
# with gh, op, security and codesign as fakes (codesign signs ad hoc for real),
# PATH holding nothing else but the system's, and HOME a sandbox. The spec sets
# rkt_tmp, and sources helpers.sh, before this, and runs rkt_stop_held in its EXIT
# trap, for what a package still runs when the spec is stopped.
#
# A spec that sources lib/package-in-shell.sh after this gets package() with the
# tools as functions: make is still real, the jobs being its targets, and what
# they build is stand-ins.

# One tar into another makes the sample app, and only one at a time may ask the
# file tools of a spec that started them first (lib/in-shell.sh).
! declare -F rkt_tool >/dev/null || tar() { command tar "$@"; }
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

# What a job waits for, each a pipe the spec holds open at both ends, so a word
# written there waits for its reader, whichever comes first, and nobody looks
# again and again. Ten minutes end a wait for a word that never comes.
rkt_pipes() {
  local pipe
  mkdir -p "$rkt_tmp/pipes"
  for pipe in "$@"; do mkfifo "$rkt_tmp/pipes/$pipe"; done
}
rkt_pipes job-here build-here events go tool-here never
exec 10<>"$rkt_tmp/pipes/job-here" 11<>"$rkt_tmp/pipes/build-here" 12<>"$rkt_tmp/pipes/events" \
  13<>"$rkt_tmp/pipes/go" 14<>"$rkt_tmp/pipes/tool-here" 15<>"$rkt_tmp/pipes/never"
export RKT_PIPES="$rkt_tmp/pipes"

# The sample app with a job of its own, smoke-build, which makes a smoke test
# outside the tree, echo by another name (it fails with RKT_JOB_FAILS set), and
# an rk_after_build that runs it. With RKT_MEETS set, the job and the build each
# wait to hear from the other; with RKT_TELLS, each says as it ends, in events.
app="$rkt_tmp/app"
rkt_sample_app "$rkt_tmp/snapshot" "$app"
printf '%s\n' \
  'RK_MIN_MACOS=14' \
  'RK_PACKAGE_GATES="${RKT_PACKAGE_GATES-syntax}"' \
  'RK_PACKAGE_JOBS="${RKT_PACKAGE_JOBS-smoke-build}"' \
  'eval "rkt_sample_$(declare -f rk_build)"' \
  'rk_build() {' \
  '  if [ -n "${RKT_MEETS:-}" ]; then' \
  '    echo here >"$RKT_PIPES/build-here"' \
  '    read -r -t 600 _ <"$RKT_PIPES/job-here" || { echo "the job never started beside the build" >&2; return 1; }' \
  '    echo "the build met the job" >>"$RKT_HOOKS"' \
  '  fi' \
  '  echo "build: install test $RK_INSTALL_TEST" >>"$RKT_HOOKS"' \
  '  [ -z "${RKT_BUILD_CHECK:-}" ] || rk_gate_check build-specs rkt_build_specs' \
  '  rkt_build_once' \
  '  [ -z "${RKT_TELLS:-}" ] || { echo "build ended" >>"$RKT_HOOKS"; echo build >"$RKT_PIPES/events"; }' \
  '}' \
  'rkt_build_specs() { echo "build-specs ran" >>"$RKT_HOOKS"; }' \
  'rk_after_build() {' \
  '  echo "after build" >>"$RKT_HOOKS"' \
  '  echo "after build: install test $RK_INSTALL_TEST" >>"$RKT_HOOKS"' \
  '  case " $RK_PACKAGE_JOBS " in *" smoke-build "*) "$RKT_SMOKE_DIR/smoke" "smoke ran" >>"$RKT_HOOKS" ;; esac' \
  '}' >>"$app/bin/lib/app.sh"
# With RKT_WHOLE set, an app whose whole build is package jobs, build-tool and
# build-viewer below: its rk_build only prints the paths of what they make. With
# RKT_WHOLE=nested, one that still runs the two through a runner of its own
# inside rk_build.
printf '%s\n' \
  'case "${RKT_WHOLE:-}" in' \
  '  "") ;;' \
  '  nested)' \
  '    rk_job() { make --no-print-directory "build-$1"; }' \
  '    rk_build() {' \
  '      rk_side_by_side --stop-on-failure "$RK_LOG_DIR" tool viewer >&3' \
  '      printf "%s\n" build/sample-tool "build/Sample Viewer.app"' \
  '    } ;;' \
  '  *) rk_build() { printf "%s\n" build/sample-tool "build/Sample Viewer.app"; } ;;' \
  'esac' >>"$app/bin/lib/app.sh"
# What lib/package-in-shell.sh's tools need changed for an app with jobs.
cat >>"$app/bin/lib/app.sh" <<'EOF'
if declare -F rkt_real >/dev/null; then
  # The jobs' makes are told the tree was read already, as a make under a make
  # is, so none starts gate-record and git to read it; and none is asked why a
  # gate wouldn't run as written, as package-in-shell.sh's make answers nothing.
  export RKT_STAND_INS=1 RK_GATE_ROOT="$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd -P)" RK_GATE_START=-
  make() { case "$*" in *" releasekit-gate-why") : >"$RK_GATE_WHY" ;; *) command make "$@" ;; esac; }
  # The whole build writes into the checkout, so there git itself says whether
  # that left a change.
  if [ -n "${RKT_WHOLE:-}" ]; then
    eval "rkt_plain_$(declare -f git)"
    git() { case "$*" in *"status --porcelain"*) command git "$@" ;; *) rkt_plain_git "$@" ;; esac; }
  fi
  swift() { echo "Swift version 6.4.4 (stand-in)"; }
  eval "rkt_plain_$(declare -f xcrun)"
  xcrun() { [ "$1" = nm ] || rkt_plain_xcrun "$@"; }
  # A stand-in's signature is a line in its own file, so a bundle's goes in a
  # file inside it, as the identifier codesign takes from its Info.plist.
  eval "rkt_plain_$(declare -f codesign)"
  codesign() {
    local rkt_of="${!#}" rkt_as=()
    [ -d "$rkt_of" ] || { rkt_plain_codesign "$@"; return; }
    case " $* " in *" --sign "*) rkt_as=(--identifier "$(rk_plist_value "$rkt_of/Contents/Info.plist" CFBundleIdentifier)") ;; esac
    rkt_plain_codesign "${@:1:$#-1}" ${rkt_as[@]+"${rkt_as[@]}"} "$rkt_of/Contents/signature"
  }
  # A Mach-O stand-in starts with its four bytes, its slices a line below.
  rkt_slices() {
    local rkt_kind=""
    rkt_held=""
    { { read -r rkt_kind rkt_held && [ "$rkt_kind" = program ]; } || read -r rkt_kind rkt_held; } <"$1" || true
    [ "$rkt_kind" = program ]
  }
fi
EOF
# The build each case's rk_build runs is a clone of one made for its setting.
# shellcheck source=SCRIPTDIR/prebuilt-setup.sh
. "$here/lib/prebuilt-setup.sh"
rkt_prebuilt_install "$app/bin/lib/app.sh"
# Each target's steps are one line, since make starts a shell for each line: bash,
# for its read -t, and not /bin/sh, make's own, which can take seconds to start.
makefile="$(<"$app/Makefile")"
printf '%s\n' 'SHELL := /bin/bash' "$makefile" >"$app/Makefile"
printf '%s\n' '' '.PHONY: smoke-build' 'smoke-build:' \
  '	@echo "smoke-build ran" >>"$$RKT_HOOKS"; echo "smoke-build: install test $$RK_INSTALL_TEST" >>"$$RKT_HOOKS"; \' \
  '	echo "the job'"'"'s own words"; \' \
  '	if [ -n "$$RKT_MEETS" ]; then echo here >"$$RKT_PIPES/job-here"; read -r -t 600 _ <"$$RKT_PIPES/build-here" || exit 1; echo "the job met the build" >>"$$RKT_HOOKS"; fi; \' \
  '	[ -z "$$RKT_JOB_FAILS" ] || exit 1; \' \
  '	mkdir -p "$$RKT_SMOKE_DIR" && ln -s /bin/echo "$$RKT_SMOKE_DIR/smoke" || exit 1; \' \
  '	[ -z "$$RKT_TELLS" ] || echo job >"$$RKT_PIPES/events"' \
  >>"$app/Makefile"
# slow-gate, a gate that ends only once the spec says go, saying in events that
# it started and, as it ends, in RKT_HOOKS.
printf '%s\n' '' '.PHONY: slow-gate' 'slow-gate:' \
  '	@echo gate >"$$RKT_PIPES/events"; read -r -t 600 _ <"$$RKT_PIPES/go" || exit 1; echo "slow-gate ended" >>"$$RKT_HOOKS"' \
  >>"$app/Makefile"
# The whole build as two targets of the Makefile, each into build/, which git
# ignores. With RKT_HOLD set, build-tool says it started, then waits for a word
# that never comes, noting in RKT_HOOKS if it got past it, and build-viewer
# waits for it to start; with RKT_VIEWER_FAILS set, build-viewer then fails.
echo "/build/" >>"$app/.gitignore"
printf '%s\n' '' '.PHONY: build-tool build-viewer' 'build-tool:' \
  '	@echo "build-tool ran" >>"$$RKT_HOOKS"; \' \
  '	if [ -n "$$RKT_HOLD" ]; then echo here >"$$RKT_PIPES/tool-here"; read -r -t 600 _ <"$$RKT_PIPES/never"; echo "build-tool held to its end" >>"$$RKT_HOOKS"; fi; \' \
  '	mkdir -p build && if [ -n "$$RKT_STAND_INS" ]; then echo "program arm64:14.0" >build/sample-tool && chmod +x build/sample-tool; \' \
  '	else xcrun clang -O2 -arch arm64 -o build/sample-tool src/sample-tool.c; fi' \
  'viewer = build/Sample Viewer.app/Contents' \
  'build-viewer:' \
  '	@echo "build-viewer ran" >>"$$RKT_HOOKS"; echo "the viewer'"'"'s own words"; \' \
  '	if [ -n "$$RKT_HOLD" ]; then read -r -t 600 _ <"$$RKT_PIPES/tool-here" || exit 1; fi; \' \
  '	[ -z "$$RKT_VIEWER_FAILS" ] || exit 1; \' \
  '	mkdir -p "$(viewer)/MacOS" "$(viewer)/Helpers" "$(viewer)/Frameworks" && cp src/viewer/Info.plist "$(viewer)/Info.plist" && \' \
  '	if [ -n "$$RKT_STAND_INS" ]; then printf '"'"'\317\372\355\376\nprogram arm64:14.0\n'"'"' >"$(viewer)/MacOS/Sample Viewer" && \' \
  '	echo "program arm64:14.0" >"$(viewer)/Helpers/sample-helper" && echo "program arm64:14.0" >"$(viewer)/Frameworks/libsample.dylib" && \' \
  '	chmod +x "$(viewer)/MacOS/Sample Viewer" "$(viewer)/Helpers/sample-helper"; \' \
  '	else xcrun clang -O2 -arch arm64 -o "$(viewer)/MacOS/Sample Viewer" src/viewer/viewer.c && \' \
  '	xcrun clang -O2 -arch arm64 -o "$(viewer)/Helpers/sample-helper" src/viewer/helper.c && \' \
  '	xcrun clang -O2 -arch arm64 -dynamiclib -install_name @rpath/libsample.dylib -o "$(viewer)/Frameworks/libsample.dylib" src/viewer/greeting.c; fi' \
  >>"$app/Makefile"
printf 'installer=own\n' >>"$app/releasekit.conf"
rkt_git -C "$app" commit -qam "sample-tool's package job for the spec"

out="$rkt_tmp/dist"
# Usage: package [ENV]...: bin/package --local --sign adhoc.
package() {
  package_afresh
  if declare -F package_in_shell >/dev/null; then
    rkt_package_start : "$@"
    rkt_package_wait
  else
    rkt_run_held "$app" env "$@" bin/package --local --sign adhoc --out "$out"
  fi
}
# package_in_shell, as a job of its own that a spec stopped meanwhile ends
# (rkt_stop_held), then THEN, a command. Usage: rkt_package_start THEN [ENV]...
rkt_package_start() {
  local rkt_then="$1"
  shift
  set -m
  { set +m; package_in_shell "$@"; $rkt_then; exit "$rkt_status"; } </dev/null &
  rkt_held_run=$!
  set +m
}
# Sets rkt_status to what rkt_package_start's packaging ended with.
rkt_package_wait() {
  rkt_status=0
  wait "$rkt_held_run" || rkt_status=$?
  rkt_held_run=""
}
package_afresh() {
  : >"$RKT_HOOKS"
  : >"$rkt_tmp/logs/codesign"
  rm -rf "${out:?}" "${RKT_SMOKE_DIR:?}" "${app:?}/build"
}
# The number of RKT_HOOKS's first line that is TEXT, or nothing. Usage: hook_line TEXT
hook_line() {
  local hook_text hook_n=0
  while IFS= read -r hook_text; do
    hook_n=$((hook_n + 1))
    [ "$hook_text" != "$1" ] || { echo "$hook_n"; return 0; }
  done <"$RKT_HOOKS"
}
# The output has a line like REGEX, whole. Usage: out_line REGEX
out_line() {
  local out_text
  while IFS= read -r out_text; do [[ ! $out_text =~ ^($1)$ ]] || return 0; done <"$rkt_tmp/out"
  rkt_says "a line like $1"
}
