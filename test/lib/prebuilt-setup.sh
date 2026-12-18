# shellcheck shell=bash
# shellcheck disable=SC2154 # rkt_tmp is the part's
# The build each case's rk_build runs, for the package, release-core and compat
# parts: a clone of the build made for the same setting, in a folder of the
# spec's own that nothing outlives. The first case to need a setting compiles
# it, through the app's own rk_build, and keeps a clone. The key is all clang's
# output depends on: the sources, the architectures, the macOS it aims at, the
# SDK and the compiler, and the build's own text (its flags). A case whose
# subject is the compile (RKT_REAL_BUILD), or brings extra programs in
# (RKT_FOREIGN, RKT_FAT_FOREIGN), compiles for itself and keeps nothing.
#
# A setup sources this after the spec's rkt_tmp is set, and where its app's
# bin/lib/app.sh already holds `eval "rkt_sample_$(declare -f rk_build)"`, the
# sample's build under another name, appends the function with
# `rkt_prebuilt_install "$app/bin/lib/app.sh"`, and has its rk_build call
# rkt_build_once where it called rkt_sample_rk_build.

export RKT_PREBUILT="$rkt_tmp/prebuilt"
RKT_SDK_ID="$(xcrun --show-sdk-path; xcrun --show-sdk-build-version; xcrun clang --version)"
export RKT_SDK_ID

# Usage: rkt_prebuilt_install APP_SH
rkt_prebuilt_install() {
  cat >>"$1" <<'EOF'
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
}
