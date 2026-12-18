# shellcheck shell=bash
# shellcheck disable=SC2016,SC2154,SC2034 # each eval'd check is expanded when it runs; rkt_tmp is the part's, the rest are its to read
# What the package-*-spec files share: the sample app with the hooks each
# case drives through RKT_* variables, packaged ad hoc through package(), with
# gh, op, security, codesign and swift as fakes, PATH holding nothing else but
# the system's, and HOME a sandbox. The spec sets rkt_tmp, and sources
# helpers.sh, before this.

rkt_snapshot "$rkt_tmp/snapshot"
rkt_sandbox_home
fakebin="$rkt_tmp/fakebin"
rkt_fakes "$fakebin"
# A swift that builds releasekit-update as a stand-in, a C program compiled for
# the triple it is given (RKT_SWIFT_TRIPLE's instead, to build for another),
# where Swift 6.4's build puts it under the scratch path, logging the scratch
# path to swift-compiled. As an incremental build, it compiles nothing when
# the program is there, and fails when the scratch path holds a file named
# broken. RKT_SWIFT_NO_BIN_PATH fails --show-bin-path, and RKT_SWIFT_VERSION
# is the version it says. It logs each call. Building, with RKT_SWIFT_MEETS a
# folder, it says it started there and waits up to a minute for the app's build
# to say the same; with RKT_SWIFT_LAST a folder, it waits there for the app's
# build to say it ended before it ends itself (a helper build slower than the
# app's, whatever the machine's load); and with RKT_SWIFT_SAYS set it logs
# "helper built" to RKT_HOOKS as it ends. With RKT_BUILD_LAST a folder, it also
# says there that it ended, for the app's build to wait on.
cat >"$fakebin/swift" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$RKT_LOGS/swift"
case "${1:-}" in
  --version) echo "Swift version ${RKT_SWIFT_VERSION:-6.4.4} (stand-in)"; exit 0 ;;
  build) ;;
  *) echo "fake swift: no answer for: swift $*" >&2; exit 1 ;;
esac
scratch="" triple="" show=false
while [ $# -gt 0 ]; do
  case "$1" in
    --scratch-path) scratch="$2"; shift ;;
    --triple) triple="$2"; shift ;;
    --show-bin-path) show=true ;;
  esac
  shift
done
bin="$scratch/out/Products/Release"
if $show; then
  [ -z "${RKT_SWIFT_NO_BIN_PATH:-}" ] || exit 1
  echo "$bin"
  exit 0
fi
helper_ended() {
  [ -z "${RKT_SWIFT_SAYS:-}" ] || echo "helper built" >>"$RKT_HOOKS"
  [ -z "${RKT_BUILD_LAST:-}" ] || : >"$RKT_BUILD_LAST/helper-ended"
}
trap helper_ended EXIT
if [ -n "${RKT_SWIFT_MEETS:-}" ]; then
  : >"$RKT_SWIFT_MEETS/helper-started"
  i=0
  while [ ! -e "$RKT_SWIFT_MEETS/build-started" ]; do
    i=$((i + 1))
    [ "$i" -lt 600 ] || { echo "the app's build never started beside the helper's" >&2; exit 1; }
    sleep 0.1
  done
fi
if [ -n "${RKT_SWIFT_LAST:-}" ]; then
  i=0
  while [ ! -e "$RKT_SWIFT_LAST/build-ended" ]; do
    i=$((i + 1))
    [ "$i" -lt 600 ] || { echo "the app's build never ended beside the helper's" >&2; exit 1; }
    sleep 0.1
  done
fi
mkdir -p "$bin"
[ ! -e "$scratch/broken" ] || { echo "error: a stand-in failure in $scratch" >&2; exit 1; }
[ ! -x "$bin/releasekit-update" ] || exit 0
printf 'int main(void) { return 0; }\n' | xcrun clang -target "${RKT_SWIFT_TRIPLE:-$triple}" -x c -o "$bin/releasekit-update" -
printf '%s\n' "$scratch" >>"$RKT_LOGS/swift-compiled"
EOF
chmod +x "$fakebin/swift"
export PATH="$fakebin:/usr/bin:/bin:/usr/sbin:/sbin"
unset SAMPLE_TOOL_SIGNING_OP_ACCOUNT SAMPLE_TOOL_SIGNING_OP_ITEM BASH_ENV GIT_CONFIG_COUNT
export RKT_HOOKS="$rkt_tmp/hooks.log"
# The real home gh's helper runs gh with: a stand-in, so the spec's expectation
# doesn't depend on this machine's (git-credentials-spec finds the real one).
export RK_REAL_HOME="$rkt_tmp/real home"
mkdir -p "$RK_REAL_HOME"

# The sample app, its build wrapped to log what git would be given and to add
# what each case asks for through RKT_* variables.
app="$rkt_tmp/app"
rkt_sample_app "$rkt_tmp/snapshot" "$app"
# shellcheck disable=SC2016 # expanded when the app runs
printf '%s\n' \
  'eval "rkt_sample_$(declare -f rk_build)"' \
  'rk_build() {' \
  '  echo "build ${GIT_CONFIG_COUNT:-unset} ${GIT_CONFIG_KEY_1:-} ${GIT_CONFIG_VALUE_1:-} prompt=${GIT_TERMINAL_PROMPT:-}" >>"$RKT_HOOKS"' \
  '  rk_run_logged lint rkt_lint' \
  '  rkt_build_once' \
  '  [ -z "${RKT_BUILD_STRAY:-}" ] || echo "$RK_ROOT/nothing-built"' \
  '  if [ -n "${RKT_FOREIGN:-}" ]; then' \
  '    xcrun clang -dynamiclib -install_name /opt/homebrew/lib/libgreet.dylib -o "$RK_LOG_DIR/libgreet.dylib" src/viewer/greeting.c' \
  '    xcrun clang -o "$RK_LOG_DIR/build/sample-foreign" src/sample-tool.c "$RK_LOG_DIR/libgreet.dylib"' \
  '    echo "$RK_LOG_DIR/build/sample-foreign"' \
  '  fi' \
  '  if [ -n "${RKT_FAT_FOREIGN:-}" ]; then' \
  '    xcrun clang -arch x86_64 -dynamiclib -install_name /opt/homebrew/lib/libgreet.dylib -o "$RK_LOG_DIR/libgreet.dylib" src/viewer/greeting.c' \
  '    xcrun clang -arch x86_64 -o "$RK_LOG_DIR/fat-x86_64" src/sample-tool.c "$RK_LOG_DIR/libgreet.dylib"' \
  '    xcrun clang -arch arm64 -o "$RK_LOG_DIR/fat-arm64" src/sample-tool.c' \
  '    lipo -create -output "$RK_LOG_DIR/build/sample-fat" "$RK_LOG_DIR/fat-arm64" "$RK_LOG_DIR/fat-x86_64"' \
  '    echo "$RK_LOG_DIR/build/sample-fat"' \
  '  fi' \
  '  if [ -n "${RKT_SWIFT_MEETS:-}" ]; then' \
  '    : >"$RKT_SWIFT_MEETS/build-started"' \
  '    i=0' \
  '    while [ ! -e "$RKT_SWIFT_MEETS/helper-started" ]; do' \
  '      i=$((i + 1))' \
  '      [ "$i" -lt 600 ] || { echo "the helper'"'"'s build never started beside the app'"'"'s" >&2; return 1; }' \
  '      sleep 0.1' \
  '    done' \
  '  fi' \
  '  if [ -n "${RKT_BUILD_LAST:-}" ]; then' \
  '    i=0' \
  '    while [ ! -e "$RKT_BUILD_LAST/helper-ended" ]; do' \
  '      i=$((i + 1))' \
  '      [ "$i" -lt 600 ] || { echo "the helper'"'"'s build never ended beside the app'"'"'s" >&2; return 1; }' \
  '      sleep 0.1' \
  '    done' \
  '  fi' \
  '  [ -z "${RKT_AFTER_BUILD:-}" ] || echo "build built" >>"$RKT_HOOKS"' \
  '  [ -z "${RKT_SWIFT_LAST:-}" ] || : >"$RKT_SWIFT_LAST/build-ended"' \
  '}' \
  'rkt_after_build() {' \
  '  echo "after build $(printf "%s|" "$@")" >>"$RKT_HOOKS"' \
  '  echo "after build helper ${RK_UPDATE_BUILT:-none}$([ ! -x "${RK_UPDATE_BUILT:-/none}" ] || echo " executable")" >>"$RKT_HOOKS"' \
  '  sh -c '"'"'echo "after build helper, to a command: ${RK_UPDATE_BUILT:-none}"'"'"' >>"$RKT_HOOKS"' \
  '  rk_say "the app'"'"'s step says"' \
  '  echo "the step'"'"'s noise"' \
  '  [ "$RKT_AFTER_BUILD" != fail ] || { false; echo "never reached" >>"$RKT_HOOKS"; }' \
  '  [ "$RKT_AFTER_BUILD" != status ] || return 7' \
  '}' \
  '[ -z "${RKT_AFTER_BUILD:-}" ] || rk_after_build() { rkt_after_build "$@"; }' \
  'rk_preflight() {' \
  '  echo "preflight" >>"$RKT_HOOKS"' \
  '  [ "${RKT_PREFLIGHT_FAILS:-}" != quiet ] || return 1' \
  '  [ -z "${RKT_PREFLIGHT_FAILS:-}${RKT_PREFLIGHT_SAYS:-}" ] || echo "checking for a graphics card"' \
  '  [ -z "${RKT_PREFLIGHT_FAILS:-}" ] || { echo "no graphics card here." >&2; return 1; }' \
  '}' \
  'rk_manifest_fields() { rk_say "Adding the app'"'"'s fields"; [ -z "${RKT_FIELDS_FAIL:-}" ] || return 3; [ -z "${RKT_FIELDS:-}" ] || printf "%s\n" "$RKT_FIELDS"; }' \
  'rkt_lint() {' \
  '  rk_say "lint passed in 0 s"' \
  '  echo "lint noise"' \
  '  echo "lint noise on stderr" >&2' \
  '  echo "lint, straight to the terminal" >&3' \
  '  [ -z "${RKT_LINT_FAILS:-}" ]' \
  '}' \
  'RK_PACKAGE_GATES="${RKT_PACKAGE_GATES-syntax}"' \
  '[ -z "${RKT_OLD_CHECKS:-}" ] || rk_checks() { rk_say "an old check"; }' \
  '[ -z "${RKT_APP_JOB:-}" ] || rk_job() { echo "the app'"'"'s own job $1" >>"$RKT_HOOKS"; }' \
  'RK_BINARY_COPIES="${RKT_COPIES:-}"' \
  'RK_STAGED_PATHS="${RKT_STAGED:-}"' \
  'RK_ALLOWED_LIBRARY_ROOTS="${RKT_LIB_ROOTS:-}"' \
  'RK_ENTITLEMENTS="${RKT_ENTITLEMENTS:-}"' \
  'RK_BUILD_MIN_MACOS="${RKT_BUILD_MIN_MACOS:-}"' \
  'RK_MIN_MACOS="${RKT_MIN_MACOS-14}"' \
  '[ -z "${RKT_ARCHS:-}" ] || RK_ARCHS="$RKT_ARCHS"' \
  '[ -z "${RKT_PIN_SET:-}" ] || RK_RELEASE_SHA1="$RKT_PIN_SET"' \
  'RK_HELPERS="${RKT_HELPERS:-}"' \
  'rk_binary_version() {' \
  '  echo "binary version $1" >>"$RKT_HOOKS"' \
  '  [ -z "${RKT_VERSION_FAILS:-}" ] || { false; echo "never reached" >>"$RKT_HOOKS"; }' \
  '  [ "$1" != sample-copy ] || printf "%s\n" "${RKT_COPY_VERSION-}"' \
  '}' \
  'RK_UPDATE_INSTALLS="${RKT_UPDATE_INSTALLS:-}"' \
  'RK_UPDATE_COMMAND="${RKT_UPDATE_COMMAND:-}"' \
  '[ -z "${RKT_NO_REPO:-}" ] || RK_REPO=""' \
  >>"$app/bin/lib/app.sh"
# The build each case's rk_build runs: a clone of the build made for the same
# setting, in a folder of the spec's own that nothing outlives. The first case
# to need a setting compiles it, through bin/package, and keeps a clone. The key
# is all clang's output depends on: the sources, the architectures, the macOS it
# aims at, the SDK and the compiler, and the build's own text (its flags). A case
# whose subject is the compile (RKT_REAL_BUILD), or brings extra programs in
# (RKT_FOREIGN, RKT_FAT_FOREIGN), compiles for itself and keeps nothing.
export RKT_PREBUILT="$rkt_tmp/prebuilt"
RKT_SDK_ID="$(xcrun --show-sdk-path; xcrun --show-sdk-build-version; xcrun clang --version)"
export RKT_SDK_ID
cat >>"$app/bin/lib/app.sh" <<'EOF'
rkt_build_once() {
  local out="$RK_LOG_DIR/build" key store tmp
  if [ -n "${RKT_REAL_BUILD:-}${RKT_FOREIGN:-}${RKT_FAT_FOREIGN:-}" ]; then rkt_sample_rk_build; return; fi
  key="$({
    printf '%s\n' "archs=${RK_ARCHS:-}" "min=${RK_MIN_MACOS:-}" "target=${MACOSX_DEPLOYMENT_TARGET:-}" "sdkroot=${SDKROOT:-}" "$RKT_SDK_ID"
    declare -f rkt_sample_rk_build
    find src -type f ! -name Info.plist -exec shasum -a 256 {} + | LC_ALL=C sort -k 2
  } | shasum -a 256 | cut -c 1-24)"
  store="$RKT_PREBUILT/$key"
  if [ -d "$store" ]; then
    rk_say "Building sample-tool and Sample Viewer.app, optimized"
    mkdir -p "$out"
    cp -c "$store/sample-tool" "$out/sample-tool"
    ditto "$store/Sample Viewer.app" "$out/Sample Viewer.app"
    cp src/viewer/Info.plist "$out/Sample Viewer.app/Contents/Info.plist"
    echo "$out/sample-tool"
    echo "$out/Sample Viewer.app"
    return
  fi
  rkt_sample_rk_build
  tmp="$RKT_PREBUILT/.$key.$$"
  mkdir -p "$tmp"
  cp -c "$out/sample-tool" "$tmp/sample-tool"
  ditto "$out/Sample Viewer.app" "$tmp/Sample Viewer.app"
  if [ -d "$store" ]; then rm -rf "${tmp:?}"; else mv "$tmp" "$store"; fi
}
EOF
# A gate of the spec's own beside the sample's: its words, then it fails when
# RKT_GATE_FAILS is set, logging each run; and the sample's check, recording.
# The gates read RKT_NARROW, which the Makefile names.
# shellcheck disable=SC2016 # make's own words
printf '%s\n' '' 'RK_GATE_VARIABLES = RKT_NARROW' 'spec-gate:' \
  '	@echo "spec-gate ran" >>"$$RKT_HOOKS"' \
  '	@echo "the gate'"'"'s own words"' \
  '	@[ -z "$$RKT_GATE_FAILS" ]' >>"$app/Makefile"
# Its own installer, so the programs each case builds needn't be named in an
# install.app.sh; "the program list" below holds an assembled one to them.
printf 'installer=own\n' >>"$app/releasekit.conf"
rkt_git -C "$app" commit -qam "sample-tool's hooks for the spec"

out="$rkt_tmp/dist"
unpacked="$rkt_tmp/unpacked"
pkg="$unpacked/sample-tool"
# Usage: package [ENV]...: bin/package --local --sign adhoc, then unpacks it.
package() {
  : >"$RKT_HOOKS"
  : >"$rkt_tmp/logs/codesign"
  rm -rf "${out:?}" "${unpacked:?}"
  rkt_run "$app" env "$@" bin/package --local --sign adhoc --out "$out"
  mkdir -p "$unpacked"
  if [ -f "$out/$RKT_ASSET" ]; then tar -xzf "$out/$RKT_ASSET" -C "$unpacked"; fi
}
flags_of() { codesign -dv "$1" 2>&1 | sed -n 's/^CodeDirectory .*flags=0x[0-9a-f]*(\([^)]*\)).*/\1/p'; }
identifier_of() { codesign -dv "$1" 2>&1 | sed -n 's/^Identifier=//p'; }
manifest_has() { grep -qxF -- "$1" "$pkg/manifest.json"; }
viewer="$pkg/Sample Viewer.app"
line_of() { grep -nF -- "$1" "$rkt_tmp/out" | head -1 | cut -d: -f1; }
manifest_lacks() { ! grep -qF -- "$1" "$pkg/manifest.json"; }
builds() { grep -c '^build' "$RKT_HOOKS" || true; }
# The app's own bundle plist, as it was before any case changed it.
plist="$app/src/viewer/Info.plist"
cp "$plist" "$rkt_tmp/Info.plist"
# Usage: minos_of FILE: each slice's minimum macOS, space-separated.
minos_of() { otool -l "$1" | awk '$1 == "minos" { printf "%s%s", sep, $2; sep = " " }'; }
# Its own TMPDIR, where the helper's build folders are kept.
helper_tmp="$rkt_tmp/helper-tmp"
mkdir -p "$helper_tmp"
update=(TMPDIR="$helper_tmp" RKT_HELPERS="releasekit-update" RKT_UPDATE_INSTALLS="Updates it.")
