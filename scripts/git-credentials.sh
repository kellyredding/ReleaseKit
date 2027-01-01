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
# subshell around the build. In a Makefile, releasekit.mk's GH_GIT does so, in
# front of each build command:
#
#   build:
#   	$(GH_GIT) $(RK_CLEAN_ENV) swift build -c release

# Exports after any entries GIT_CONFIG_COUNT already holds, which stay, its own
# three, in this order, each for credential.https://github.com.helper:
#
#   GIT_CONFIG_VALUE_n=      (empties github.com's helper list, so the keychain
#                            isn't asked)
#   GIT_CONFIG_VALUE_n+1=!HOME='<the real home>' gh auth git-credential
#   GIT_CONFIG_VALUE_n+2=    a helper that gives nothing, and says to sign gh in
#
# and GIT_CONFIG_COUNT=n+3 and GIT_TERMINAL_PROMPT=0 (a missing sign-in fails
# rather than prompts). git asks for a sign-in only once GitHub has refused to go
# on without one, and asks the third only when gh gave none, or GitHub didn't take
# what it gave: so a public package is fetched with no sign-in at all, and the one
# that can't be says what to do, right above git's own error, never to someone who
# is only offline. When its three are already the last entries, as under a build
# that called it before, it adds nothing. It never asks gh for a token.
#
# The same three whether gh is signed in or not, so none of this is a choice: a
# sign-in that is there is always lent. Without one it says so first, in one
# line, and returns 0. gh's own check asks GitHub, so it fails offline too, in
# words that aren't those for signed out, and then nothing is said. A
# GIT_CONFIG_COUNT that isn't a count, or a home it can't find, returns 1.
#
# gh runs, for its sign-in check and for git alike, with HOME the user's real
# home, whatever HOME the build has: a build under a sandboxed HOME (a signing
# spec's, say) still reaches gh's own sign-in, which a sandboxed HOME's
# keychain search list can't. The real home comes from the password database,
# through bash's ~name expansion for the name `id -un` gives, never from HOME;
# it is single-quoted in the helper, so a path with spaces or quotes holds.
# The rest of gh's environment is the caller's, less, for the check alone, a token
# there, which clean-env keeps from the build. RK_REAL_HOME, when set, is
# taken as the real home instead; it is for ReleaseKit's tests alone, which
# give a stand-in, and no app sets it.
# Usage: rk_git_credentials_from_gh <the caller's name>
rk_git_credentials_from_gh() {
  local key=credential.https://github.com.helper helper real="${RK_REAL_HOME:-}" name
  local n="${GIT_CONFIG_COUNT:-0}" k0 v0 k1 v1 k2 v2 said q="'\\''"
  # bin/clean-env lets this very text through, and no other helper but gh's.
  # shellcheck disable=SC2016 # expanded by the shell git runs it in
  local asks='!f() { [ "$1" = store ] || echo "GitHub wants a sign-in for this, and gh has none it takes. Run: gh auth login" >&2; }; f'
  case "$n" in
    *[!0-9]*)
      echo "$1: GIT_CONFIG_COUNT is '$n', not a count of git config entries" >&2
      return 1
      ;;
  esac
  if [ -z "$real" ]; then
    name="$(id -un 2>/dev/null)" || name=
    # Only a name of these characters is expanded, so eval runs nothing else,
    # and never one that starts with - or is all digits: MEASURED (bash 3.2 and
    # 5.3), ~- is OLDPWD and ~0, ~00 and ~-0 are PWD, folders that exist.
    case "$name" in
      '' | -* | *[!A-Za-z0-9._-]*) ;;
      *[!0-9]*) eval "real=~$name" ;;
    esac
  fi
  case "$real" in
    /*) [ -d "$real" ] || real= ;;
    *) real= ;;
  esac
  if [ -z "$real" ]; then
    echo "$1: couldn't find this user's home folder, where gh keeps its GitHub sign-in" >&2
    return 1
  fi
  helper="!HOME='${real//\'/$q}' gh auth git-credential"
  if ! command -v gh >/dev/null 2>&1; then
    echo "$1: gh isn't installed, so this goes on with no GitHub sign-in: a private package can't be fetched" >&2
  # A token in the environment would answer for a sign-in, and no build is given one.
  elif said="$(HOME="$real" env -u GH_TOKEN -u GITHUB_TOKEN gh auth status 2>&1 || true)" && [[ "$said" == *"You are not logged into any"* ]]; then
    echo "$1: gh isn't signed in, so this goes on with no GitHub sign-in: a private package can't be fetched" >&2
  fi
  n=$((10#$n))
  # Lent already, by the build that called this one.
  if [ "$n" -ge 3 ]; then
    k0="GIT_CONFIG_KEY_$((n - 3))" v0="GIT_CONFIG_VALUE_$((n - 3))"
    k1="GIT_CONFIG_KEY_$((n - 2))" v1="GIT_CONFIG_VALUE_$((n - 2))"
    k2="GIT_CONFIG_KEY_$((n - 1))" v2="GIT_CONFIG_VALUE_$((n - 1))"
    # Untraced: a helper of the caller's own may hold a token.
    if (set +x; [ "${!k0-}" = "$key" ] && [ "${!v0-x}" = "" ] && [ "${!k1-}" = "$key" ] && [ "${!v1-}" = "$helper" ] \
      && [ "${!k2-}" = "$key" ] && [ "${!v2-}" = "$asks" ]); then
      export GIT_TERMINAL_PROMPT=0
      return 0
    fi
  fi
  export GIT_CONFIG_COUNT=$((n + 3))
  export "GIT_CONFIG_KEY_$n=$key"
  export "GIT_CONFIG_VALUE_$n="
  export "GIT_CONFIG_KEY_$((n + 1))=$key"
  export "GIT_CONFIG_VALUE_$((n + 1))=$helper"
  export "GIT_CONFIG_KEY_$((n + 2))=$key"
  export "GIT_CONFIG_VALUE_$((n + 2))=$asks"
  export GIT_TERMINAL_PROMPT=0
}
