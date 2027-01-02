# shellcheck shell=bash
# shellcheck disable=SC2031 # rk_program_at is set in the very shell that reads it, by rka_program
# What an app's rk_approve, or an installed approval source's, calls to hold the
# words approving a release to naming the app, and what bin/release says of who
# releases. The hook decides where the words come from; ReleaseKit's own program
# decides whether they name it (Sources/ReleaseTools/Release), the same in every
# app. Sourced by release-core.sh before rk_approve runs; an app's own specs may
# source it alone. README.md, "Words that name the app", says which words do.
#
#   RK_APPROVAL_NAMES   the app's names, comma-separated, never their spoken
#                       forms; the first is the one messages give (optional;
#                       default RK_DISPLAY_NAME and RK_TOOL, in that order)
#   RK_APPROVAL_OTHER_APPS  other apps' names, comma-separated, that one of the
#                       app's names could be taken for a word of (optional; none)
#
#   rk_refuse_unless_named MESSAGE QUOTED [WHAT]
#       Returns 0 when the whole message approving the release and the words
#       quoted from it both name the app as a word of their own; else it refuses
#       the release, exiting 1 with a line on stderr, or 2 when it can't tell or
#       was given one text. WHAT names the message in that line (default "the
#       approving message"). An approval with nothing quoted from it, a question
#       answered, passes its whole text as both.
#   rk_refuse_unrelayed DRY_RUN APP FORMS
#       For rk_approve when none of its approval's options were given: refuses a
#       real release in an agent's shell (CLAUDECODE set), exit 1, FORMS being
#       how the app's check takes a relayed word.
#   rk_confirm_at_terminal DRY_RUN APP VERSION
#       For bin/release when nothing else approves a release: returns 0 only for
#       a dry run, or on yes typed at the terminal it runs in, never in an
#       agent's shell.
#   rk_relay_help APP FORMS
#       Prints what bin/release --help says of who releases.
#
# It gives an approval source rk_app_name too (settings.sh).

# Found beside this file by bash alone.
rka_scripts=.
[[ "${BASH_SOURCE[0]}" != */* ]] || rka_scripts="${BASH_SOURCE[0]%/*}"
rka_scripts="$(CDPATH='' cd -- "${rka_scripts:-/}" && pwd)"
# shellcheck source=SCRIPTDIR/settings.sh
. "$rka_scripts/settings.sh"
# shellcheck source=SCRIPTDIR/program.sh
. "$rka_scripts/program.sh"

# The program, or the shell ends: nothing else here may approve a release.
rka_program() {
  rk_program "" "${rka_scripts%/*}" && return 0
  echo "bin/release: ReleaseKit's program couldn't be started, so nothing is approved" >&2
  exit 2
}
# Asks it of the app's names and TEXTs, on its input, as an argument can be read
# by any program here. Usage: rka_ask MODE [TEXT]...
rka_ask() {
  rka_program
  printf '%s\0' "${RK_DISPLAY_NAME:-}" "${RK_TOOL:-}" "${RK_APPROVAL_NAMES:-}" "${RK_APPROVAL_OTHER_APPS:-}" "$@" end \
    | "$rk_program_at" approval words
}
# The app's names, and the other apps', one a line; and each NAME, trimmed, once.
rka_names() { rka_ask names; }
rka_other_apps() { rka_ask others; }
rka_name_lines() { rka_ask lines "$@"; }

rk_refuse_unless_named() {
  local rka_status=0
  rka_ask texts "$@" || rka_status=$?
  (( rka_status == 0 )) || exit "$rka_status"
}

# The one-text forms, which left which texts to check to the app.
rk_words_name_app() { rka_ask "old form" || true; exit 2; }
rk_refuse_unnamed() { rk_words_name_app; }

# The key source's own help line, as it words it, or nothing: the key source is
# loaded for it first, saying nothing, in a subshell of its own. Never in an if
# or a ||, where bash would drop set -e inside the key source's slot; the
# caller's errexit is given back as found.
rka_key_source_line() {
  local rka_errexit=false rka_line
  [[ $- != *e* ]] || rka_errexit=true
  set +e
  rka_line="$(
    if ! declare -F rk_key_source_help_line >/dev/null; then
      # shellcheck source=SCRIPTDIR/signing-env.sh
      . "$rka_scripts/signing-env.sh" 2>/dev/null
    fi
    rk_key_source_help_line
  )"
  if $rka_errexit; then set -e; fi
  [[ -z "$rka_line" ]] || printf '%s\n' "$rka_line"
}

rk_refuse_unrelayed() {
  local rka_line
  [[ "${1:-}" != true && -n "${CLAUDECODE:-}" ]] || return 0
  rka_line="$(rka_key_source_line)"
  rka_program
  CLAUDECODE="$CLAUDECODE" "$rk_program_at" approval unrelayed "${1:-}" "${2:-the app}" "${3:-}" "$rka_line" || true
  exit 1
}

rk_confirm_at_terminal() {
  local rka_status=0
  [[ "${1:-}" != true ]] || return 0
  rka_program
  CLAUDECODE="${CLAUDECODE:-}" "$rk_program_at" approval confirm false "${2:-the app}" "${3:-}" || rka_status=$?
  (( rka_status == 0 )) || exit "$rka_status"
}

rk_relay_help() {
  local rka_line
  rka_line="$(rka_key_source_line)"
  rka_program
  "$rk_program_at" approval help "${1:-the app}" "${2:-}" "$rka_line"
}
