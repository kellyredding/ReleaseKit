# shellcheck shell=bash
# How a build fetches a private package: it borrows gh's GitHub sign-in for
# that build alone, through the environment of the calling process, and writes
# nothing to git's global, system or repository config, which is why it is not
# `gh auth setup-git`. An app's own scripts and Makefile may source it. What is
# lent, ReleaseKit's own program says (Sources/ReleaseTools/Checks): three entries
# for github.com's helper, after any the caller set, and no prompt.
#
# It exports into the caller, so call it in the process that builds, or in a
# subshell around the build. In a Makefile, releasekit.mk's GH_GIT does so, in
# front of each build command:
#
#   build:
#   	$(GH_GIT) $(RK_CLEAN_ENV) swift build -c release
#
# It needs bash, as macOS's /bin/sh is, which make runs recipes with.
#
# Lends the same whether gh is signed in or not, saying so in one line where it
# isn't. Returns 1, having said why, when nothing can be lent: a GIT_CONFIG_COUNT
# that isn't a count, or a home it can't find.
# Usage: rk_git_credentials_from_gh <the caller's name>
rk_git_credentials_from_gh() {
  local rkgc_lent rkgc_line
  # Of a bash of its own, as /bin/sh reads less.
  # shellcheck disable=SC2016 # expanded by the bash it starts
  rkgc_lent="$(/bin/bash -c '. "$1/program.sh" && rk_program_become git-credentials "$2"' _ \
    "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" "$1")" || return 1
  case "$rkgc_lent" in
    *end) ;;
    *) echo "$1: gh's sign-in couldn't be lent" >&2; return 1 ;;
  esac
  while IFS= read -r rkgc_line; do
    # shellcheck disable=SC2163 # the variable it names
    [ "$rkgc_line" = end ] || export "$rkgc_line"
  done <<EOF
$rkgc_lent
EOF
}
