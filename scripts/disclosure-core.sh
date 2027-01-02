# shellcheck shell=bash
# The shared half of every app's scripts/check-disclosure.sh, which refuses
# private details in what the app's repository publishes. The app's half,
# scripts/check-disclosure.app.sh, comes before it (README.md, "Private
# details"); bin/assemble makes one complete file of the two, since it is also
# run as a lone copy, from a folder with nothing else in it. This reads what the
# app's half says and hands it to ReleaseKit's own program, which looks
# (Sources/ReleaseTools/Disclosure).
#
#   scripts/check-disclosure.sh      every file here git doesn't ignore, as it is now
#   ... --staged                     what the commit being made adds
#   ... --message FILE               a commit's message
#   ... --commits REVISION...        each commit `git rev-list REVISION...` gives
#   ... --push REMOTE                what a push would publish, as pre-push is told it
#   ... --history                    every commit, branch and tag of origin's
#   ... --release                    as with nothing, whatever the environment says
#   ... --release PATH...            as with --file, whatever the environment says
#   ... --file PATH...               these files' text, tracked or not
#   ... --archive ARCHIVE.tar.gz     a release's files, and what it records of them,
#                                    for listed words, home folders, tokens, private
#                                    keys and owners alone; with no app's half too
#
# A find prints its place and its kind, never the text; a file whose name is
# itself a find is given by its number. Exit 0 for clean, 1 for a find, 2 for a
# search that couldn't be made, a missing list among them.

set -euo pipefail

# Says why nothing was proved. MEASURED (/bin/bash 3.2): after an unset variable's
# error, a shell exits with its EXIT trap's status, so one that said nothing would
# end at 0, which is clean.
rkd_ended=""
rkd_refuse() { rkd_ended=1; echo "check-disclosure.sh: $1" >&2; exit 2; }
trap '[ -n "$rkd_ended" ] || rkd_refuse "it ended partway, so nothing is proved clean"' EXIT

case "${BASH_SOURCE[0]}" in */*) rkd_here="${BASH_SOURCE[0]%/*}" ;; *) rkd_here=. ;; esac
rkd_here="$(CDPATH='' cd -- "$rkd_here" && pwd)" || rkd_refuse "its own folder can't be entered"
# bin/assemble writes the program's key into the whole file, and program.sh with
# it. Beside them both, as in ReleaseKit's own checkout, the sources are followed.
if [ -z "${rkd_assembled_key:-}" ]; then
  # shellcheck source=SCRIPTDIR/program.sh disable=SC1091 # an app has none beside it
  . "$rkd_here/program.sh"
fi

# What an app's half calls, in its rk_disclosure_kinds: each takes what its kind is
# called, and, but the first, then what is fine, a pattern for the whole of one.
# README.md's table says what each finds. rk_disclosure_kind takes KIND FILES
# PATTERN [ALLOWED]...: the files it is for ("" for all), from the start of any
# folder or name in a path.
rk_disclosure_kind() { rk_program_say kind kind "$@"; }
rk_disclosure_addresses() { rk_program_say kind addresses "$@"; }
rk_disclosure_emails() { rk_program_say kind emails "$@"; }
rk_disclosure_emails_in_files() { rk_program_say kind emails_in_files "$@"; }
rk_disclosure_homes() { rk_program_say kind homes "$@"; }
rk_disclosure_local_hosts() { rk_program_say kind local_hosts "$@"; }
rk_disclosure_tailnets() { rk_program_say kind tailnets "$@"; }
rk_disclosure_op_accounts() { rk_program_say kind op_accounts "$@"; }
rk_disclosure_op_ids() { rk_program_say kind op_ids "$@"; }
rk_disclosure_references() { rk_program_say kind references "$@"; }
rk_disclosure_clouds() { rk_program_say kind clouds "$@"; }
rk_disclosure_machine_names() { rk_program_say kind machine_names "$@"; }
# These two are looked for in every app: its half calls one only to name the kind,
# or to say what is fine.
rk_disclosure_tokens() { rk_program_say kind tokens "$@"; }
rk_disclosure_keys() { rk_program_say kind keys "$@"; }

rk_program_told=""
# shellcheck disable=SC2154 # RK_PRIVATE_LISTS is the app's half's
for rkd_entry in ${RK_PRIVATE_LISTS[@]+"${RK_PRIVATE_LISTS[@]}"}; do rk_program_say list "$rkd_entry"; done
if declare -F rk_disclosure_kinds >/dev/null; then rk_disclosure_kinds </dev/null; else rk_program_say no-half; fi
# What it says after a find is asked for now, as nothing of this shell is left then.
if declare -F rk_disclosure_advice >/dev/null; then
  set +e
  rkd_advice="$(set -e; rk_disclosure_advice </dev/null; echo .)"
  set -e
  case "$rkd_advice" in *.) rk_program_say advice "${rkd_advice%.}" ;; *) rk_program_say advice-failed ;; esac
fi
rk_program_say end

# scripts/git-hook sources this file to hear the half alone. Never at 0, which
# would say clean wherever that name was set by mistake.
if [ -n "${rkd_half_alone:-}" ]; then
  rkd_ended=1
  printf '%s' "$rk_program_told"
  exit 3
fi

rkd_root="${rkd_here%/*}"
if [ -n "${rkd_assembled_key:-}" ]; then
  # Beside the app's own copy, or in the folder a lone copy is run from.
  rk_program "$rkd_assembled_key" "$rkd_root/vendor/ReleaseKit" "$PWD/vendor/ReleaseKit"
else
  rk_program "" "$rkd_root"
fi || rkd_refuse "its program couldn't be started, so nothing is proved clean"
rkd_ended=1
export RK_DISCLOSURE_HALF="$rk_program_told"
exec "$rk_program_at" check-disclosure "$rkd_root" "$@"
