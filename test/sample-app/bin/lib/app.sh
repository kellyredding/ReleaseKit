# shellcheck shell=bash
# shellcheck disable=SC2034 # read by ReleaseKit's cores, sourced after this
# sample-tool's names and hooks, for ReleaseKit's cores. Sourced by bin/package
# and bin/release.

RK_TOOL="sample-tool"
RK_REPO="example/sample-tool"
RK_ASSET="sample-tool-darwin-arm64.tar.gz"
RK_BINARY_ID_PREFIX="com.example.sample-tool"
RK_MIN_MACOS=14
RK_IDENTITY="Sample Tool Release Signing"
RK_SIGNING_OP_ACCOUNT_VAR=SAMPLE_TOOL_SIGNING_OP_ACCOUNT
RK_SIGNING_OP_ITEM_VAR=SAMPLE_TOOL_SIGNING_OP_ITEM
RK_RELEASE_SHA1=""
RK_PIN_WHERE="RK_RELEASE_SHA1 in bin/lib/app.sh"
RK_VERSION_CHECK="src/version.h"

rk_checks() {
  rk_say "Checking sample-tool's source"
  rk_run_logged syntax xcrun clang -fsyntax-only -Wall -Werror src/sample-tool.c
}

rk_build() {
  local out="$RK_LOG_DIR/build"
  mkdir -p "$out"
  rk_say "Building sample-tool, optimized"
  rk_run_logged build xcrun clang -O2 -Wall -Werror -o "$out/sample-tool" src/sample-tool.c
  echo "$out/sample-tool"
}

rk_release_checks() {
  xcrun clang -fsyntax-only -Wall -Werror src/sample-tool.c
}
