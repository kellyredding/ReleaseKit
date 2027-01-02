# shellcheck shell=bash
# What the two loaders of a file another app installs share, the key source's
# (key-source-load.sh) and the approval source's (approval-source-load.sh), while
# those are shell: whether another user could change it, ReleaseKit's own program
# says (Sources/ReleaseTools/SourceFile.swift). Internal: an app calls the loaders.

# shellcheck source=SCRIPTDIR/program.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/program.sh"

# The first FILE that exists on LIST, entries separated by : as in PATH; 1
# when none does. Usage: rk_source_first LIST
rk_source_first() {
  local rksf_entry
  while IFS= read -r -d : rksf_entry; do
    if [[ -n "$rksf_entry" && -f "$rksf_entry" ]]; then printf '%s' "$rksf_entry"; return 0; fi
  done <<<"$1:"
  return 1
}

# Succeeds when FILE may not be sourced into a shell that reads the release key, as
# another user could change it or no one can say, and rk_source_say_unsafe then says
# why on stderr. Usage: rk_source_unsafe FILE
rk_source_unsafe() { ! rk_program_ask source-file "" "" "$1" 2>/dev/null; }
# Usage: rk_source_say_unsafe CONTEXT WHAT FILE
rk_source_say_unsafe() { rk_program_ask source-file "$1" "$2" "$3" || true; }

# FILE, with a leading HOME as ~, HOME's own path or the one its links lead
# to. Usage: rk_source_shown FILE
rk_source_shown() {
  local rksf_home
  for rksf_home in "${HOME:-}" "$(CDPATH='' cd -P -- "${HOME:-/nonexistent}" 2>/dev/null && pwd -P)"; do
    [[ -n "$rksf_home" && "$rksf_home" != / ]] || continue
    if [[ "$1" == "$rksf_home" || "$1" == "$rksf_home"/* ]]; then
      printf '%s' "~${1#"$rksf_home"}"
      return 0
    fi
  done
  printf '%s' "$1"
}

# Succeeds when COMMAND is on PATH, or in ~/.local/bin, which is then added to
# PATH last, never first: in front, a tool there would shadow the one already
# on PATH. Usage: rk_source_command COMMAND
rk_source_command() {
  type -P "$1" >/dev/null && return 0
  [[ -n "${HOME:-}" && -x "$HOME/.local/bin/$1" ]] || return 1
  PATH="${PATH:+$PATH:}$HOME/.local/bin"
}
