# shellcheck shell=bash
# How a build fetches a private package: it borrows gh's GitHub sign-in for
# that build alone, through the environment of the calling process, and writes
# nothing to git's global or repository config, which is why it is not
# `gh auth setup-git`. Sourced by package-core.sh, which calls
# rk_git_credentials_from_gh before the app's checks and build; an app's own
# scripts may source it too.

# Exports, in this order, once gh says it is signed in:
#
#   GIT_CONFIG_COUNT=2
#   GIT_CONFIG_KEY_0=credential.https://github.com.helper
#   GIT_CONFIG_VALUE_0=                      (empties github.com's helper
#                                            list, so the keychain isn't asked)
#   GIT_CONFIG_KEY_1=credential.https://github.com.helper
#   GIT_CONFIG_VALUE_1=!gh auth git-credential
#   GIT_TERMINAL_PROMPT=0                    (a missing sign-in fails rather
#                                            than prompts)
#
# Signed out, it says in one line to sign gh in, and returns 1. It never asks
# gh for a token. Usage: rk_git_credentials_from_gh <the caller's name>
rk_git_credentials_from_gh() {
  if ! gh auth status >/dev/null 2>&1; then
    echo "$1: gh is not signed in, and the build fetches private packages with it. Run: gh auth login" >&2
    return 1
  fi
  export GIT_CONFIG_COUNT=2
  export GIT_CONFIG_KEY_0=credential.https://github.com.helper
  export GIT_CONFIG_VALUE_0=
  export GIT_CONFIG_KEY_1=credential.https://github.com.helper
  export GIT_CONFIG_VALUE_1='!gh auth git-credential'
  export GIT_TERMINAL_PROMPT=0
}

# xcodebuild with Xcode's source control set to the system's git, which reads
# the variables above; Xcode's built-in git asks the keychain, and can hang
# there. Usage: rk_xcodebuild ARG...
rk_xcodebuild() { xcodebuild -scmProvider system "$@"; }
