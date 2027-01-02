#!/usr/bin/env bash
# An app's vendored copy of ReleaseKit, in APP/vendor/ReleaseKit, and its
# install.sh. Run through the wrappers bin/vendor writes there:
#
#   vendor/ReleaseKit/bin/check      fails unless every vendored file is the
#                                    tag's (SHA256SUMS) and, for an assembled
#                                    installer, install.sh is the assembly of
#                                    install.app.sh and install-core.sh, and
#                                    the same for scripts/check-disclosure.sh
#                                    when the app has its half, and, unless
#                                    git_hooks=none, .githooks/ holds the
#                                    kit's four hooks and nothing else;
#                                    names each file that isn't, and each
#                                    line of the app's own that starts a
#                                    build without clean-env (build-lines)
#   vendor/ReleaseKit/bin/assemble   writes install.sh again, after an edit to
#                                    install.app.sh (an assembled installer
#                                    only), and scripts/check-disclosure.sh,
#                                    after one to check-disclosure.app.sh
#
# settings prints each choice of the app's releasekit.conf, its value or its
# default; paths, one a line, every path of ReleaseKit's tree this release
# vendors; copy is check without the app's own lines and files; hooks writes the
# kit's four files into .githooks/, or with git_hooks=none takes them away, and
# prints each other file there; disclosure says nothing, and exits 0 only when
# scripts/check-disclosure.sh is the assembly of the app's half.
#
# Usage: vendor-check.sh check|copy|assemble|hooks|disclosure|settings APP
#        vendor-check.sh paths
set -euo pipefail
rkv_kit="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=SCRIPTDIR/program.sh
. "$rkv_kit/scripts/program.sh"
rk_program "" "$rkv_kit" || exit 1
exec "$rk_program_at" vendor-check "$@"
