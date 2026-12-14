# shellcheck shell=bash
# How a build fetches a private package: it borrows gh's GitHub sign-in for
# that build alone, through the environment of the calling process, and writes
# nothing to git's global, system or repository config, which is why it is not
# `gh auth setup-git`. Sourced by package-core.sh, which calls
# rk_git_credentials_from_gh before the app's checks and build; an app's own
# scripts and Makefile may source it too. It needs bash (macOS's /bin/sh, which
# make runs recipes with, is bash).
#
# It exports into the caller, so call it in the process that builds, or in a
# subshell around the build. In a Makefile, one prefix for each build command:
#
#   GH_GIT = . vendor/ReleaseKit/scripts/git-credentials.sh && rk_git_credentials_from_gh make &&
#   build:
#   	$(GH_GIT) swift build -c release

# Once gh says it is signed in, exports after any entries GIT_CONFIG_COUNT
# already holds, which stay, its own two, in this order:
#
#   GIT_CONFIG_KEY_n=credential.https://github.com.helper
#   GIT_CONFIG_VALUE_n=                      (empties github.com's helper
#                                            list, so the keychain isn't asked)
#   GIT_CONFIG_KEY_n+1=credential.https://github.com.helper
#   GIT_CONFIG_VALUE_n+1=!gh auth git-credential
#
# and GIT_CONFIG_COUNT=n+2 and GIT_TERMINAL_PROMPT=0 (a missing sign-in fails
# rather than prompts). When its two are already the last entries, as under a
# build that called it before, it adds nothing. Signed out, or with no gh, it
# says in one line to sign gh in and returns 1; a GIT_CONFIG_COUNT that isn't a
# count returns 1 too. It never asks gh for a token.
# Usage: rk_git_credentials_from_gh <the caller's name>
rk_git_credentials_from_gh() {
  local key=credential.https://github.com.helper helper='!gh auth git-credential'
  local n="${GIT_CONFIG_COUNT:-0}" k0 v0 k1 v1
  case "$n" in
    *[!0-9]*)
      echo "$1: GIT_CONFIG_COUNT is '$n', not a count of git config entries" >&2
      return 1
      ;;
  esac
  if ! gh auth status >/dev/null 2>&1; then
    echo "$1: gh is not signed in, and the build fetches private packages with it. Run: gh auth login" >&2
    return 1
  fi
  n=$((10#$n))
  # Lent already, by the build that called this one.
  if [ "$n" -ge 2 ]; then
    k0="GIT_CONFIG_KEY_$((n - 2))" v0="GIT_CONFIG_VALUE_$((n - 2))"
    k1="GIT_CONFIG_KEY_$((n - 1))" v1="GIT_CONFIG_VALUE_$((n - 1))"
    if [ "${!k0-}" = "$key" ] && [ "${!v0-x}" = "" ] && [ "${!k1-}" = "$key" ] && [ "${!v1-}" = "$helper" ]; then
      export GIT_TERMINAL_PROMPT=0
      return 0
    fi
  fi
  export GIT_CONFIG_COUNT=$((n + 2))
  export "GIT_CONFIG_KEY_$n=$key"
  export "GIT_CONFIG_VALUE_$n="
  export "GIT_CONFIG_KEY_$((n + 1))=$key"
  export "GIT_CONFIG_VALUE_$((n + 1))=$helper"
  export GIT_TERMINAL_PROMPT=0
}

# xcodebuild with Xcode's source control set to the system's git, which reads
# the variables above; Xcode's built-in git asks the keychain, and can hang
# there. Usage: rk_xcodebuild ARG...
rk_xcodebuild() { xcodebuild -scmProvider system "$@"; }
