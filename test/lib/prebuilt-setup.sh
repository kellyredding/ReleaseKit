# shellcheck shell=bash
# shellcheck disable=SC2154 # rkt_tmp is the part's
# The build each case's rk_build runs, for the package, release-core and compat
# parts: a clone of the build made for the same setting, in a folder of the
# spec's own that nothing outlives. The first case to need a setting compiles
# it, through the app's own rk_build, and keeps a clone. The key is all clang's
# output depends on: the sources, the architectures, the macOS it aims at, the
# SDK and the compiler, and the build's own text (its flags). A case whose
# subject is the compile (RKT_REAL_BUILD), or brings extra programs in
# (RKT_FOREIGN, RKT_FAT_FOREIGN), compiles for itself and keeps nothing. Where
# lib/package-in-shell.sh has defined a build of its own, that runs instead.
#
# A setup sources this after the spec's rkt_tmp is set, and where its app's
# bin/lib/app.sh already holds `eval "rkt_sample_$(declare -f rk_build)"`, the
# sample's build under another name, appends the function with
# `rkt_prebuilt_install "$app/bin/lib/app.sh"`, and has its rk_build call
# rkt_build_once where it called rkt_sample_rk_build.

# The store is the spec's own, unless the runner made one for the whole run
# (RKT_PREBUILT_SHARED, a folder of this user's and no link): the key holds all
# the build depends on, so every spec that needs a setting takes it from the one
# first made. A spec run alone keeps its own.
if [ -d "${RKT_PREBUILT_SHARED:-}" ] && [ ! -L "$RKT_PREBUILT_SHARED" ] && [ -O "$RKT_PREBUILT_SHARED" ]; then
  export RKT_PREBUILT="$RKT_PREBUILT_SHARED"
else
  export RKT_PREBUILT="$rkt_tmp/prebuilt"
fi

# RKT_SDK_ID, exported: the SDK and compiler a build depends on. Worked out once,
# here, by the first spec to need it; the runner sets it before it starts the
# specs, as it does RKT_SNAPSHOT_KEY.
rkt_sdk_id() {
  [ -z "${RKT_SDK_ID:-}" ] || return 0
  RKT_SDK_ID="$(xcrun --show-sdk-path; xcrun --show-sdk-build-version; xcrun clang --version)"
  export RKT_SDK_ID
}
rkt_sdk_id

# Usage: rkt_prebuilt_install APP_SH
rkt_prebuilt_install() {
  cat >>"$1" <<'EOF'
rkt_build_once() {
  local out="$RK_LOG_DIR/build" key store tmp
  if declare -F rkt_stand_in_build >/dev/null; then rkt_stand_in_build; return; fi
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
  # Published by a link, which fails harmlessly when another spec's came first
  # (a second mv onto a folder would nest inside it); the folder stays, and goes
  # with the store.
  ln -s ".$key.$$" "$store" 2>/dev/null || true
}
EOF
}
