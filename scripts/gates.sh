# shellcheck shell=bash
# What an app's landing script says of a gate's record (README.md, "A gate's record"),
# for it to source: everything else about one is ReleaseKit's own program's
# (Sources/ReleaseTools/Gates), asked through gate-record.

# Usage: rk_gate_say_land_trusted [TARGET]...
# An app's landing script's one line, on stderr, for the make targets it
# isn't running again because a record says each passed on this same tree
# (gate-record --has, which the script asked first); nothing for none, an
# empty word naming none. Every app says it in these words and keeps no copy.
rk_gate_say_land_trusted() {
  local rkg_target rkg_said=""
  for rkg_target in "$@"; do
    [[ -n "$rkg_target" ]] || continue
    rkg_said="$rkg_said${rkg_said:+ and }make $rkg_target"
  done
  [[ -z "$rkg_said" ]] \
    || printf '%s\n' "land: already passed on this same tree (ReleaseKit's record), so not run again: $rkg_said" >&2
}
