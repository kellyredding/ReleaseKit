# shellcheck shell=bash
# What the two loaders of a file another app installs share, the key source's
# (key-source-load.sh) and the approval source's (approval-source-load.sh):
# finding it on its path list, refusing one others may write, showing it with
# ~, and finding the command it declares. Internal: an app calls the loaders.

# The first FILE that exists on LIST, entries separated by : as in PATH; 1
# when none does. Usage: rk_source_first LIST
rk_source_first() {
  local rksf_entry
  while IFS= read -r -d : rksf_entry; do
    if [[ -n "$rksf_entry" && -f "$rksf_entry" ]]; then printf '%s' "$rksf_entry"; return 0; fi
  done <<<"$1:"
  return 1
}

# Succeeds when FILE (or what a link names) may be written by its group or by
# anyone. Usage: rk_source_writable FILE
rk_source_writable() {
  local rksf_mode
  rksf_mode="$(ls -lLd -- "$1" 2>/dev/null)" || return 1
  rksf_mode="${rksf_mode%% *}"
  [[ "${rksf_mode:5:1}" == w || "${rksf_mode:8:1}" == w ]]
}

# FILE, with a leading HOME as ~. Usage: rk_source_shown FILE
rk_source_shown() {
  if [[ -n "${HOME:-}" && "$1" == "$HOME"/* ]]; then
    printf '%s' "~${1#"$HOME"}"
  else
    printf '%s' "$1"
  fi
}

# Succeeds when COMMAND is on PATH, or in ~/.local/bin, which is then added to
# PATH last, never first: in front, a tool there would shadow the one already
# on PATH. Usage: rk_source_command COMMAND
rk_source_command() {
  type -P "$1" >/dev/null && return 0
  [[ -n "${HOME:-}" && -x "$HOME/.local/bin/$1" ]] || return 1
  PATH="${PATH:+$PATH:}$HOME/.local/bin"
}
