# shellcheck shell=bash
# A gate's record (README.md, "A gate's record"): what scripts/gate-record
# writes when a gate passes on a clean tree, and what bin/package and
# bin/release read to trust it for that exact tree rather than run the gate
# again. Sourced by package-core.sh, release-core.sh and gate-record, and by
# an app's landing script for rk_gate_say_land_trusted. Every name here
# starts with rk_gate_ or rkg_, its locals' too.
#
# A record is one file, this user's alone, in
# ~/Library/Caches/ReleaseKit/gate-records/trees/TREE: GATE+full where a full check
# wrote it, and GATE where the gate was run by itself, so neither is written over the
# other's place. A full check's, which vouches for more, takes the other away. One named
# full-check says a whole run of it ended well, its install test and keychain guard too,
# which belong to no gate. Holding:
#
#   ReleaseKit gate record 3
#   gate GATE
#   tree TREE                the clean tree's id the gate ran on (HEAD^{tree})
#   commit COMMIT            the full commit it ran on
#   trusted by tree          or "trusted by commit": a gate that reads more
#                            than the tree (RK_GATE_BY_COMMIT), or a check
#                            inside the build (rk_gate_check)
#   kit TAG COMMIT           vendor/ReleaseKit/VERSION's two lines
#   written by a full check of GATE...    every gate the app has lists for, or
#                            "written by the gate alone"
#   covers TARGET...         the targets the gate ran, which it vouches for too
#   passed SECONDS           when it passed, seconds since the epoch
#   toolchain
#   LINE...                  bin/package --toolchain's lines (rk_gate_toolchain)
#
# It is trusted only when its tree is the clean tree's (and its commit
# HEAD's, when trusted by commit), its kit and toolchain this machine's now,
# and it and every folder of the store are this user's alone. Either kind will do for
# a package, or for a gate of a release's that has no lists. A full check, and a release
# for the gates one holds, trust only what a full check wrote, and only with a whole run's
# record there too, or each gate would have its own 300 s, and the whole never be held to it.
# Folders of commits, where records before format 2 went, are never read, and go with
# the 30-day sweep.

# The store, under HOME: per user, outside every checkout.
rk_gate_store() { printf '%s\n' "$HOME/Library/Caches/ReleaseKit/gate-records"; }

# Usage: rk_gate_head ROOT: "COMMIT TREE", ROOT's commit and its tree's id,
# when its tree is clean (git status --porcelain empty, untracked files
# included, whatever the person's git settings show), else "-". Every record is
# written and trusted for this.
rk_gate_head() {
  local rkg_head rkg_changes
  # Asked first, as every make asks this and a tree being worked on has changes. Clean
  # only where git said so to its end: MEASURED (/bin/bash 3.2), a bash with no pipe to
  # open for a $(…) gives nothing and goes on, which would read as no changes.
  rkg_changes="$(git -C "$1" status --porcelain --untracked-files=normal 2>/dev/null && echo "all said")" || rkg_changes=""
  if [[ "$rkg_changes" != "all said" ]]; then echo -; return 0; fi
  # Both in one asking, a line each. What git can't name it prints as it was given, and
  # fails: neither is taken for an id.
  rkg_head="$(git -C "$1" rev-parse 'HEAD^{commit}' 'HEAD^{tree}' 2>/dev/null)" || rkg_head=""
  rkg_head="${rkg_head/$'\n'/ }"
  if rk_gate_is_head "$rkg_head"; then echo "$rkg_head"; else echo -; fi
}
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

# What the app's checks and build depend on beyond the commit, one fact a line:
# macOS, Xcode's folder, TOOLCHAINS, the SDK, swift, and each of RK_TOOLS, then
# each tool the kit itself runs a gate with (rk_gate_kit_tools) and shellcheck,
# where RK_TOOLS leaves it out: where it resolves, links followed, with that
# file's size and time; a tool named twice, once. A tool that isn't there is
# "none". shellcheck isn't in rk_gate_kit_tools, which a build's preflight needs.
# Usage: rk_gate_toolchain
rk_gate_kit_tools="make"
# The lines COMMAND prints, one for each of N things it is asked of, into the caller's
# rkg_lines; 1 when it fails for any of them, or its lines aren't N, as no one could then
# say which line is whose. Usage: rkg_line_each N COMMAND [ARG]...
rkg_line_each() {
  local rkg_n="$1" rkg_text
  shift
  rkg_lines=()
  rkg_text="$("$@" 2>/dev/null)" || return 1
  while [[ -n "$rkg_text" ]]; do
    rkg_lines+=("${rkg_text%%$'\n'*}")
    [[ "$rkg_text" == *$'\n'* ]] || break
    rkg_text="${rkg_text#*$'\n'}"
  done
  (( ${#rkg_lines[@]} == rkg_n ))
}
# NAME's value in TEXT, sw_vers' "NAME:", blanks and the value, a line each, into the
# caller's rkg_value, or nothing. Usage: rkg_value_of NAME TEXT
rkg_value_of() {
  rkg_value=""
  [[ $'\n'"$2" == *$'\n'"$1:"* ]] || return 0
  rkg_value=$'\n'"$2"
  rkg_value="${rkg_value#*$'\n'"$1:"}"
  rkg_value="${rkg_value%%$'\n'*}"
  rkg_value="${rkg_value#"${rkg_value%%[![:space:]]*}"}"
}
rk_gate_toolchain() {
  local rkg_tool rkg_path rkg_said rkg_seen=" " rkg_value rkg_i rkg_n=0
  local rkg_lines=() rkg_tools=() rkg_paths=() rkg_found=() rkg_reals=() rkg_stats=()
  rkg_said="$(sw_vers 2>/dev/null || true)"
  rkg_value_of ProductVersion "$rkg_said"
  printf 'macos %s ' "$rkg_value"
  rkg_value_of BuildVersion "$rkg_said"
  printf '%s\n' "$rkg_value"
  printf 'developer-dir %s\n' "${DEVELOPER_DIR:-$(xcode-select -p 2>/dev/null || true)}"
  printf 'toolchains %s\n' "${TOOLCHAINS:--}"
  printf 'sdk %s %s\n' "$(xcrun --show-sdk-path 2>/dev/null || true)" "$(xcrun --show-sdk-build-version 2>/dev/null || true)"
  # Captured whole: piped to head, swift could die of SIGPIPE under pipefail.
  rkg_said="$(swift --version 2>/dev/null || true)"
  printf 'swift %s\n' "${rkg_said%%$'\n'*}"
  for rkg_tool in ${RK_TOOLS:-} $rk_gate_kit_tools shellcheck; do
    [[ "$rkg_seen" != *" $rkg_tool "* ]] || continue
    rkg_seen+="$rkg_tool "
    rkg_path="$(command -v "$rkg_tool" 2>/dev/null || true)"
    [[ "$rkg_path" == /* ]] || rkg_path=""
    rkg_tools+=("$rkg_tool")
    rkg_paths+=("$rkg_path")
    [[ -z "$rkg_path" ]] || rkg_found+=("$rkg_path")
  done
  # One realpath and one stat for all that are there, and each by itself where that
  # doesn't give every one of them a line.
  if (( ${#rkg_found[@]} > 0 )); then
    if rkg_line_each "${#rkg_found[@]}" realpath "${rkg_found[@]}"; then
      rkg_reals=("${rkg_lines[@]}")
    else
      for rkg_path in "${rkg_found[@]}"; do rkg_reals+=("$(realpath "$rkg_path" 2>/dev/null || echo "$rkg_path")"); done
    fi
    if rkg_line_each "${#rkg_found[@]}" stat -f '%z %m' "${rkg_reals[@]}"; then
      rkg_stats=("${rkg_lines[@]}")
    else
      for rkg_path in "${rkg_reals[@]}"; do rkg_stats+=("$(stat -f '%z %m' "$rkg_path" 2>/dev/null || echo none)"); done
    fi
  fi
  for rkg_i in "${!rkg_tools[@]}"; do
    if [[ -z "${rkg_paths[rkg_i]}" ]]; then
      printf 'tool %s none\n' "${rkg_tools[rkg_i]}"
    else
      printf 'tool %s %s %s\n' "${rkg_tools[rkg_i]}" "${rkg_reals[rkg_n]}" "${rkg_stats[rkg_n]}"
      rkg_n=$((rkg_n + 1))
    fi
  done
}

# Usage: rk_gate_why: why a gate make ran here and now, in the app's root,
# wouldn't run as the Makefile says, and what to change, as "WHY. CHANGE", or
# nothing when it would. Asks make itself, through releasekit.mk's
# releasekit-gate-why, which reads make's options and RK_GATE_VARIABLES as a
# gate's last line does. What it says stands whatever make exits with: under -q,
# always 1. A make that ends well without running that target would pass every
# gate unrun too (v in MAKEFLAGS prints its version and stops), so that is a why;
# one that fails without running it is a Makefile that has none, and says nothing,
# while one that fails having emptied the file ran it, and it couldn't answer. 1
# when it can't ask.
rk_gate_why() {
  local rkg_file rkg_why="" rkg_change="" rkg_failed=false rkg_opened=""
  local rkg_unrun="make ran nothing when asked how it would run them"
  rkg_file="$(mktemp "${TMPDIR:-/tmp}/releasekit-gate-why.XXXXXX")" && [[ -n "$rkg_file" ]] || return 1
  printf '%s\n' "$rkg_unrun" "Unset MAKEFLAGS" >"$rkg_file"
  RK_GATE_WHY="$rkg_file" make --no-print-directory -s releasekit-gate-why </dev/null >/dev/null 2>&1 || rkg_failed=true
  { rkg_opened=1; IFS= read -r rkg_why || true; IFS= read -r rkg_change || true; } <"$rkg_file" || true
  rm -f "${rkg_file:?}"
  [[ -n "$rkg_opened" ]] || return 1
  case "$rkg_failed $rkg_why" in
    "true $rkg_unrun") rkg_why="" ;;
    "true ") rkg_why="make couldn't say how it would run them" rkg_change="Run make releasekit-gate-why to see why" ;;
  esac
  [[ -z "$rkg_why" ]] || printf '%s. %s\n' "$rkg_why" "$rkg_change"
}

# Usage: rk_gate_lists: the gates the app's Makefile gives lists, which a full check
# holds, into rk_gate_listed; none is an answer too, once make has given it to its end.
# 1 when make couldn't be asked, what it said in rk_gate_lists_said. Asked with none of
# the shell's options to make, as make full-check is run after it.
rk_gate_listed=()
rk_gate_lists_said=""
rk_gate_lists() {
  local rkg_file rkg_words="" rkg_end="" rkg_word rkg_failed=false
  rk_gate_listed=() rk_gate_lists_said=""
  rkg_file="$(mktemp "${TMPDIR:-/tmp}/releasekit-gate-lists.XXXXXX")" && [[ -n "$rkg_file" ]] || return 1
  env -u MAKEFLAGS -u MFLAGS RK_GATE_LISTS="$rkg_file" make --no-print-directory -s releasekit-gate-lists \
    </dev/null >"$rkg_file.said" 2>&1 || rkg_failed=true
  { IFS= read -r rkg_words && IFS= read -r rkg_end; } <"$rkg_file" || true
  # shellcheck disable=SC2034 # read by the caller
  IFS= read -r -d '' rk_gate_lists_said <"$rkg_file.said" || true
  rm -f "${rkg_file:?}" "${rkg_file:?}.said"
  if $rkg_failed || [[ "$rkg_end" != "that is all" ]]; then return 1; fi
  for rkg_word in $rkg_words; do
    rk_gate_name "$rkg_word" || return 1
    rk_gate_listed+=("$rkg_word")
  done
}

# Usage: rk_gate_name WORD: WORD can name a gate or a target it covers.
rk_gate_name() { [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; }

# Usage: rk_gate_private PATH...: each PATH is there, no link, this user's, and
# neither its group nor anyone else may write it. One program for them all.
rk_gate_private() {
  local rkg_path rkg_modes rkg_mode rkg_left="$#" IFS=$'\n'
  for rkg_path in "$@"; do
    [[ -e "$rkg_path" && ! -L "$rkg_path" && -O "$rkg_path" ]] || return 1
  done
  rkg_modes="$(stat -f %Lp "$@" 2>/dev/null)" || return 1
  for rkg_mode in $rkg_modes; do
    [[ "$rkg_mode" =~ ^[0-7]+$ ]] && (( (8#$rkg_mode & 8#022) == 0 )) || return 1
    rkg_left=$((rkg_left - 1))
  done
  # A mode for each: a bash with no pipe to open for the $(…) has none, and goes on.
  (( $# > 0 && rkg_left == 0 ))
}

# Usage: rk_gate_trusted TARGET HEAD KIT TOOLCHAIN [SINCE [full]]
# 0 when a record for HEAD's tree ("COMMIT TREE", as rk_gate_head gives it),
# and for its commit too when the record is trusted by commit, written by this
# KIT with this TOOLCHAIN, no earlier than SINCE (seconds since the epoch, 0
# by default), is of TARGET or covers it, leaving the commit it passed on in
# rk_gate_trusted_commit; 1 otherwise, saying nothing. With full, only one a full check
# wrote.
rk_gate_trusted_commit=""
rk_gate_trusted() {
  local rkg_target="$1" rkg_head="$2" rkg_kit="$3" rkg_toolchain="$4" rkg_since="${5:-0}"
  local rkg_store rkg_dir rkg_file
  rk_gate_trusted_commit=""
  # No kit or toolchain is one that couldn't be read, never the one a record holds.
  rk_gate_is_head "$rkg_head" && [[ -n "$rkg_kit" && -n "$rkg_toolchain" ]] || return 1
  rkg_store="$(rk_gate_store)"
  rkg_dir="$rkg_store/trees/${rkg_head#* }"
  rk_gate_private "${rkg_store%/*}" "$rkg_store" "${rkg_dir%/*}" "$rkg_dir" || return 1
  for rkg_file in "$rkg_dir"/*; do
    # Whether others may write it last, as that alone starts a program: only the record
    # this would trust is asked.
    if [[ -f "$rkg_file" && ! -L "$rkg_file" && -O "$rkg_file" ]] \
       && rkg_holds "$rkg_file" "$rkg_target" "$rkg_head" "$rkg_kit" "$rkg_toolchain" "$rkg_since" "${6:-}" \
       && rk_gate_private "$rkg_file"; then
      return 0
    fi
  done
  rk_gate_trusted_commit=""
  return 1
}

# Usage: rk_gate_said_trusted "COMMIT TARGET"...
# What a core says for the targets a record spared, each passed on this same
# tree at COMMIT (rk_gate_trusted_commit): one line for each commit, in the
# order given, its targets comma-separated in theirs, "Passed before, on this
# same tree (commit COMMIT), so not run again: TARGET, TARGET", COMMIT cut to
# 12 characters; nothing for none. The caller prefixes each line as its own.
rk_gate_said_trusted() {
  local rkg_pair rkg_commit rkg_i rkg_n=0 rkg_commits=() rkg_targets=()
  for rkg_pair in "$@"; do
    rkg_commit="${rkg_pair%% *}"
    rkg_commit="${rkg_commit:0:12}"
    rkg_i=0
    while (( rkg_i < rkg_n )) && [[ "${rkg_commits[rkg_i]}" != "$rkg_commit" ]]; do rkg_i=$((rkg_i + 1)); done
    if (( rkg_i == rkg_n )); then
      rkg_commits[rkg_n]="$rkg_commit"
      rkg_targets[rkg_n]="${rkg_pair#* }"
      rkg_n=$((rkg_n + 1))
    else
      rkg_targets[rkg_i]="${rkg_targets[rkg_i]}, ${rkg_pair#* }"
    fi
  done
  rkg_i=0
  while (( rkg_i < rkg_n )); do
    printf 'Passed before, on this same tree (commit %s), so not run again: %s\n' \
      "${rkg_commits[rkg_i]}" "${rkg_targets[rkg_i]}"
    rkg_i=$((rkg_i + 1))
  done
}

# Usage: rkg_holds FILE TARGET HEAD KIT TOOLCHAIN SINCE KIND
rkg_holds() {
  local rkg_name="${1##*/}" rkg_gate rkg_lines=() rkg_line rkg_covers rkg_passed rkg_commit
  rkg_gate="${rkg_name%+full}"
  rk_gate_name "$rkg_gate" || return 1
  [[ -z "$7" || "$rkg_name" == *+full ]] || return 1
  while IFS= read -r rkg_line || [[ -n "$rkg_line" ]]; do rkg_lines+=("$rkg_line"); done <"$1" || return 1
  (( ${#rkg_lines[@]} >= 10 )) || return 1
  [[ "${rkg_lines[0]}" == "ReleaseKit gate record 3" && "${rkg_lines[1]}" == "gate $rkg_gate" \
     && "${rkg_lines[2]}" == "tree ${3#* }" && "${rkg_lines[5]}" == "kit $4" \
     && "${rkg_lines[7]}" == "covers"* && "${rkg_lines[9]}" == toolchain ]] || return 1
  case "$rkg_name ${rkg_lines[6]}" in
    *"+full written by a full check of "?* | "$rkg_gate written by the gate alone") ;;
    *) return 1 ;;
  esac
  [[ "${rkg_lines[3]}" =~ ^commit\ ([0-9a-f]{40})$ ]] || return 1
  rkg_commit="${BASH_REMATCH[1]}"
  case "${rkg_lines[4]}" in
    "trusted by tree") ;;
    "trusted by commit") [[ "$rkg_commit" == "${3%% *}" ]] || return 1 ;;
    *) return 1 ;;
  esac
  [[ "${rkg_lines[8]}" =~ ^passed\ ([0-9]+)$ ]] || return 1
  rkg_passed="${BASH_REMATCH[1]}"
  (( 10#$rkg_passed >= 10#$6 )) || return 1
  [[ "$(printf '%s\n' "${rkg_lines[@]:10}")" == "$5" ]] || return 1
  rkg_covers=" ${rkg_lines[7]#covers} "
  [[ "$2" == "$rkg_gate" || "$rkg_covers" == *" $2 "* ]] || return 1
  # shellcheck disable=SC2034 # read by the caller of rk_gate_trusted
  rk_gate_trusted_commit="$rkg_commit"
}

# Usage: rk_gate_write GATE HEAD BY KIT TOOLCHAIN [COVERED]...
# Writes GATE's record for HEAD ("COMMIT TREE"), trusted BY "tree" or
# "commit", as a full check's of each of rk_gate_held, or with none there as the
# gate's alone, by rename, in folders made this user's alone; folders of trees,
# or of commits from before, untouched for 30 days go. 1, saying why on
# stderr, when the store isn't this user's alone or can't be written, or KIT or
# TOOLCHAIN is empty, as one is that couldn't be read.
rk_gate_held=""
rk_gate_write() {
  local rkg_gate="$1" rkg_head="$2" rkg_by="$3" rkg_kit="$4" rkg_toolchain="$5" rkg_store rkg_dir rkg_tmp rkg_word
  local rkg_file="$1" rkg_wrote="the gate alone"
  [[ -z "$rk_gate_held" ]] || rkg_file+="+full" rkg_wrote="a full check of $rk_gate_held"
  shift 5
  rk_gate_is_head "$rkg_head" && [[ "$rkg_by" == tree || "$rkg_by" == commit ]] \
    || { echo "rk_gate_write takes a clean HEAD and tree or commit, not '$rkg_head' '$rkg_by'" >&2; return 1; }
  [[ -n "$rkg_kit" && -n "$rkg_toolchain" ]] \
    || { echo "the kit's version or this machine's toolchain couldn't be read" >&2; return 1; }
  rkg_store="$(rk_gate_store)"
  rkg_dir="$rkg_store/trees/${rkg_head#* }"
  [[ -d "${rkg_store%/*/*}" ]] || mkdir -p "${rkg_store%/*/*}" 2>/dev/null || true
  # Asked of all four at once, as they mostly are there. Otherwise one by one, as each
  # is made only in one that is this user's, and the one that isn't is named.
  if ! rk_gate_private "${rkg_store%/*}" "$rkg_store" "${rkg_dir%/*}" "$rkg_dir"; then
    for rkg_word in "${rkg_store%/*}" "$rkg_store" "${rkg_dir%/*}" "$rkg_dir"; do
      [[ -d "$rkg_word" ]] || mkdir -m 700 "$rkg_word" 2>/dev/null || true
      rk_gate_private "$rkg_word" || { echo "$rkg_word isn't this user's alone" >&2; return 1; }
    done
  fi
  # mktemp makes it 600, and making it, as moving it does, gives its folder a new time.
  rkg_tmp="$(mktemp "$rkg_dir/.$rkg_gate.XXXXXX")" || { echo "couldn't write in $rkg_dir" >&2; return 1; }
  if ! {
    printf '%s\n' "ReleaseKit gate record 3" "gate $rkg_gate" "tree ${rkg_head#* }" "commit ${rkg_head%% *}" \
      "trusted by $rkg_by" "kit $rkg_kit" "written by $rkg_wrote"
    printf 'covers %s\n' "$*"
    printf 'passed %s\n' "$(date +%s)"
    printf 'toolchain\n%s\n' "$rkg_toolchain"
  } >"$rkg_tmp" || ! mv -f "$rkg_tmp" "$rkg_dir/$rkg_file"; then
    rm -f "${rkg_tmp:?}"
    echo "couldn't write $rkg_dir/$rkg_file" >&2
    return 1
  fi
  [[ "$rkg_file" == "$rkg_gate" || ! -e "$rkg_dir/$rkg_gate" ]] || rm -f "${rkg_dir:?}/${rkg_gate:?}"
  find "${rkg_dir%/*}" "$rkg_store" -mindepth 1 -maxdepth 1 -type d ! -name trees -mtime +30 -exec rm -rf {} + 2>/dev/null || true
}

# Usage: rk_gate_forget GATE HEAD: takes away the record GATE wrote for itself on HEAD's
# tree ("COMMIT TREE"), if there is one; 1 when it couldn't.
rk_gate_forget() {
  local rkg_store rkg_file
  rk_gate_is_head "$2" || return 0
  rkg_store="$(rk_gate_store)"
  [[ -n "$rkg_store" ]] || return 1
  rkg_file="$rkg_store/trees/${2#* }/$1"
  [[ -e "$rkg_file" || -L "$rkg_file" ]] || return 0
  rm -f "${rkg_file:?}" 2>/dev/null
}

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
