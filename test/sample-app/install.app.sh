# shellcheck shell=bash
# shellcheck disable=SC2034 # read by install-core.sh, assembled after this
# Installs or updates sample-tool, ReleaseKit's stand-in app:
#
#   gh api -H 'Accept: application/vnd.github.raw' repos/example/sample-tool/contents/install.sh | bash

RK_TOOL="sample-tool"
RK_REPO="example/sample-tool"
RK_ASSET="sample-tool-darwin-arm64.tar.gz"
RK_ROOT_DIR="$HOME/.sample-tool"
RK_MIN_MACOS=14

# A launch agent a real app would restart here; the sandbox flag leaves
# launchd alone, which test/installer checks.
rk_after_install() {
  $RK_REGISTER || return 0
  if launchctl print "gui/$(id -u)/com.example.sample-tool" >/dev/null 2>&1; then
    rk_step "sample-tool's agent is loaded"
  fi
}
