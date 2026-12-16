# shellcheck shell=bash
# shellcheck disable=SC2034 # read by ReleaseKit's cores, sourced after this
# sample-tool's names and hooks, for ReleaseKit's cores. Sourced by bin/package
# and bin/release.

RK_TOOL="sample-tool"
RK_REPO="example/sample-tool"
RK_ASSET="sample-tool-darwin-arm64.tar.gz"
RK_BINARY_ID_PREFIX="com.example.sample-tool"
# RK_MIN_MACOS and RK_ARCHS are set once, in install.app.sh, which bin/package
# and bin/release read them from.
RK_IDENTITY="Sample Tool Release Signing"
RK_SIGNING_OP_ACCOUNT_VAR=SAMPLE_TOOL_SIGNING_OP_ACCOUNT
RK_SIGNING_OP_ITEM_VAR=SAMPLE_TOOL_SIGNING_OP_ITEM
RK_RELEASE_SHA1=""
RK_PIN_WHERE="RK_RELEASE_SHA1 in bin/lib/app.sh"
RK_VERSION_CHECK="src/version.h"

rk_checks() {
  rk_say "Checking sample-tool's source"
  rk_run_logged syntax xcrun clang -fsyntax-only -Wall -Werror src/sample-tool.c src/viewer/viewer.c src/viewer/helper.c
}

# The command-line tool, and Sample Viewer.app: its executable, a helper and a
# library inside, which signing reaches before the bundle. Each for arm64, and
# for Intel too when RK_ARCHS lists it, so it runs here whatever it lists, and
# each for the macOS it runs on, not the one it is built on.
rk_build() {
  local out="$RK_LOG_DIR/build" app cc=(xcrun clang -O2 -Wall -Werror -mmacosx-version-min="$RK_MIN_MACOS" -arch arm64)
  if [[ " ${RK_ARCHS:-} " == *" x86_64 "* ]]; then cc+=(-arch x86_64); fi
  app="$RK_LOG_DIR/build/Sample Viewer.app/Contents"
  mkdir -p "$out" "$app/MacOS" "$app/Helpers" "$app/Frameworks"
  rk_say "Building sample-tool and Sample Viewer.app, optimized"
  rk_run_logged build "${cc[@]}" -o "$out/sample-tool" src/sample-tool.c
  rk_run_logged build-viewer "${cc[@]}" -o "$app/MacOS/Sample Viewer" src/viewer/viewer.c
  rk_run_logged build-helper "${cc[@]}" -o "$app/Helpers/sample-helper" src/viewer/helper.c
  rk_run_logged build-library "${cc[@]}" -dynamiclib \
    -install_name @rpath/libsample.dylib -o "$app/Frameworks/libsample.dylib" src/viewer/greeting.c
  cp src/viewer/Info.plist "$app/Info.plist"
  echo "$out/sample-tool"
  echo "$out/Sample Viewer.app"
}

rk_release_checks() {
  xcrun clang -fsyntax-only -Wall -Werror src/sample-tool.c src/viewer/viewer.c src/viewer/helper.c
}

# ReleaseKit's own checks have passed: the bundle's helper must be there too.
rk_verify() {
  [[ -x "$1/Sample Viewer.app/Contents/Helpers/sample-helper" ]] \
    || { echo "rk_verify: Sample Viewer.app holds no sample-helper" >&2; return 1; }
}

rk_description_preamble() {
  echo "Sample Viewer.app installs into ~/Applications beside the sample-tool command."
}
