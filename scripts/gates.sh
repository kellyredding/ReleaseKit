# shellcheck shell=bash
# A gate's record (README.md, "A gate's record"), for an app's landing script
# (rk_gate_say_land_trusted) and for the cores that are still shell, whose functions
# here ask ReleaseKit's own program (Sources/ReleaseTools/Gates) and go with the last
# script that calls them. Every name starts with rk_gate_ or rkg_, its locals' too.

# shellcheck source=SCRIPTDIR/program.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/program.sh"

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

# Usage: rk_gate_head ROOT: "COMMIT TREE", ROOT's commit and its tree's id, when its
# tree is clean, else "-".
rk_gate_head() { rk_program_ask gates head "$1" || echo -; }
# Usage: rk_gate_is_head WORDS: WORDS are "COMMIT TREE", as rk_gate_head gives them.
rk_gate_is_head() { [[ "$1" =~ ^[0-9a-f]{40}\ [0-9a-f]{40}$ ]]; }

# Usage: rk_gate_kit SCRIPTS: the kit SCRIPTS belongs to, as its VERSION names
# it (tag and commit), or "unvendored" outside an app.
rk_gate_kit() {
  local rkg_tag="" rkg_commit=""
  if [[ -f "$1/../VERSION" ]]; then
    { read -r rkg_tag || true; read -r rkg_commit || true; } <"$1/../VERSION"
  fi
  printf '%s %s\n' "${rkg_tag:-unvendored}" "${rkg_commit:--}"
}

# What the app's checks and build depend on beyond the commit, one fact a line.
# Usage: rk_gate_toolchain
# shellcheck disable=SC2034 # the preflight's
rk_gate_kit_tools="make"
rk_gate_toolchain() { rk_program_ask gates toolchain "${RK_TOOLS:-}"; }

# Usage: rk_gate_why: why a gate make ran here and now, in the app's root, wouldn't
# run as the Makefile says, and what to change, as "WHY. CHANGE", or nothing when it
# would. 1 when it can't ask.
rk_gate_why() { rk_program_ask gates why; }

# Usage: rk_gate_lists: the gates the app's Makefile gives lists, which a full check
# holds, into rk_gate_listed; none is an answer too. 1 when make couldn't be asked,
# what it said in rk_gate_lists_said.
rk_gate_listed=()
rk_gate_lists_said=""
rk_gate_lists() {
  local rkg_said rkg_word
  rk_gate_listed=() rk_gate_lists_said=""
  if ! rkg_said="$(rk_program_ask gates lists 2>&1 && echo "that is all")" || [[ "$rkg_said" != *"that is all" ]]; then
    # shellcheck disable=SC2034 # read by the caller
    rk_gate_lists_said="$rkg_said"
    return 1
  fi
  for rkg_word in ${rkg_said%"that is all"}; do rk_gate_listed+=("$rkg_word"); done
}

# Usage: rk_gate_name WORD: WORD can name a gate or a target it covers.
rk_gate_name() { [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; }

# Usage: rk_gate_trusted TARGET HEAD KIT TOOLCHAIN [SINCE [full]]
# 0 when a record says TARGET passed on HEAD's tree, by this KIT with this TOOLCHAIN,
# no earlier than SINCE, leaving the commit it passed on in rk_gate_trusted_commit; 1
# otherwise, saying nothing. With full, only one a full check wrote.
rk_gate_trusted_commit=""
rk_gate_trusted() {
  rk_gate_trusted_commit="$(rk_program_ask gates trusted "$1" "$2" "$3" "$4" "${5:-0}" "${6:-}")" || rk_gate_trusted_commit=""
  [[ -n "$rk_gate_trusted_commit" ]]
}

# Usage: rk_gate_said_trusted "COMMIT TARGET"...
# What a core says for the targets a record spared: one line for each commit, in the
# order given, its targets comma-separated in theirs; nothing for none.
rk_gate_said_trusted() { (( $# == 0 )) || rk_program_ask gates said "$@"; }

# Usage: rk_gate_write GATE HEAD BY KIT TOOLCHAIN [COVERED]...
# Writes GATE's record for HEAD, trusted BY "tree" or "commit", as a full check's of
# each of rk_gate_held, or with none there as the gate's alone. 1, saying why, when it
# couldn't.
rk_gate_held=""
rk_gate_write() { rk_program_ask gates write "$1" "$2" "$3" "$4" "$5" "$rk_gate_held" "${@:6}"; }

# Usage: rk_gate_begin HEAD GATE...: puts by the records of the GATEs about to run on
# HEAD's tree, so one that fails leaves none; 1 when one couldn't be taken away.
rk_gate_begin() { rk_program_ask gates begin "$@"; }
