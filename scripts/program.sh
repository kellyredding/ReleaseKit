# shellcheck shell=bash
# How a script of the kit's starts ReleaseKit's own program, releasekit, whose
# subcommands decide what these scripts ask (Sources/ReleaseTools). It is built
# where it runs, once for the very sources it is of, and kept in this account's
# ~/Library/Caches/ReleaseKit/programs by a checksum of them, so every checkout
# and app with the same sources shares one. When that is there, nothing else is
# started to find it. bin/vendor puts this text in an app's assembled
# scripts/check-disclosure.sh too, which may run as a lone copy.

# What an app's half says, for the program to read in its environment: a record
# for each call, its words each ended by \037 and itself by \036, in
# rk_program_told. The last says "end", or the program takes none of it.
# Usage: rk_program_say WORD...
rk_program_told=""
rk_program_say() {
  local rkpg_word
  for rkpg_word in "$@"; do
    case "$rkpg_word" in
      *[$'\036\037']*) echo "ReleaseKit: a word of the app's half holds a byte that parts its words, so nothing was looked at" >&2; return 1 ;;
    esac
    rk_program_told+="$rkpg_word"$'\037'
  done
  rk_program_told+=$'\036'
}

# The checksum of all the program is made of, in the kit at ROOT, and of what
# builds it, which a lone copy may be handed by the folder it is run in.
# Usage: rk_program_key ROOT
rk_program_key() {
  local rkpg_sums
  # By bytes, so that the names come in one order everywhere.
  rkpg_sums="$(cd "$1" && export LC_ALL=C && shasum -a 256 Package.swift Sources/ReleaseTools/*.swift Sources/ReleaseTools/*/*.swift \
    Sources/releasekit/*.swift Sources/ReleaseSandbox/*.c Sources/ReleaseSandbox/include/*.h bin/clean-env scripts/ended.sh scripts/program-build scripts/program.sh 2>/dev/null)" && [ -n "$rkpg_sums" ] || return 1
  rkpg_sums="$(printf '%s\n' "$rkpg_sums" | shasum -a 256)" || return 1
  rkpg_sums="${rkpg_sums%% *}"
  [[ "$rkpg_sums" =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s\n' "$rkpg_sums"
}

# Where the programs are kept, in rk_program_store: by this account's own home,
# from the password database and never from HOME, or every sandboxed test would
# build one. git-credentials.sh says why only such a name is expanded.
# RK_PROGRAM_STORE names another for ReleaseKit's own tests of this alone, and
# counts only under their marker, RK_SANDBOX=1.
rk_program_find_store() {
  local rkpg_home="" rkpg_name
  if [ "${RK_SANDBOX:-}" = 1 ] && [ -n "${RK_PROGRAM_STORE:-}" ]; then
    rk_program_store="$RK_PROGRAM_STORE"
    return 0
  fi
  for rkpg_name in "${USER:-}" ""; do
    [ -z "$rkpg_home" ] || break
    [ -n "$rkpg_name" ] || rkpg_name="$(id -un 2>/dev/null)" || return 1
    case "$rkpg_name" in
      '' | -* | *[!A-Za-z0-9._-]*) ;;
      *[!0-9]*) eval "rkpg_home=~$rkpg_name" ;;
    esac
    # USER may say anyone's.
    [[ "$rkpg_home" == /* && -O "$rkpg_home" ]] || rkpg_home=""
  done
  [ -n "$rkpg_home" ] || return 1
  rk_program_store="$rkpg_home/Library/Caches/ReleaseKit/programs"
}

# Whether the program of KEY is there to run, and this account's own.
# Usage: rk_program_there KEY
rk_program_there() {
  local rkpg_file="$rk_program_store/$1/releasekit"
  [ -n "$1" ] && [ -f "$rkpg_file" ] && [ -x "$rkpg_file" ] && [ -O "$rkpg_file" ]
}

# The program, in rk_program_at; 1, having said why, where there is none to run.
# With a KEY, the program of those very sources, built from whichever ROOT has
# them. With "", that of ROOT's sources as they are now: what they last came to
# is kept by ROOT's own path, and holds while they are the same files and none is newer.
# Usage: rk_program KEY ROOT...
rk_program() {
  local rkpg_key="$1" rkpg_file rkpg_kept rkpg_root rkpg_times
  shift
  rk_program_at=""
  rk_program_find_store || { echo "ReleaseKit: this account's home folder couldn't be found, so its program can't be" >&2; return 1; }
  if [ -n "$rkpg_key" ]; then
    for rkpg_root in "$@"; do
      ! rk_program_there "$rkpg_key" || break
      # A lone copy takes another folder's sources only when they are its own.
      if [ -f "$rkpg_root/scripts/program-build" ] && [ "$(rk_program_key "$rkpg_root")" = "$rkpg_key" ]; then
        "$BASH" "$rkpg_root/scripts/program-build" "$rk_program_store" "$rkpg_key" || return 1
      fi
    done
    rk_program_there "$rkpg_key" || {
      echo "ReleaseKit: its program isn't built here for this copy, and the sources it was assembled with aren't beside it or in vendor/ReleaseKit: run the app's own copy of this once, in its checkout, then again" >&2
      return 1
    }
  else
    rkpg_kept="$rk_program_store/at$1/key"
    { IFS= read -r rkpg_key <"$rkpg_kept"; } 2>/dev/null || rkpg_key=""
    # Files put in ROOT's place keep their own times: those bin/vendor writes are as old
    # as their commit, and another checkout moved there has its own. So the very
    # Package.swift that was read has to be there still, held by a link to it.
    [ "${rkpg_kept%/*}/Package.swift" -ef "$1/Package.swift" ] || rkpg_key=""
    # A folder is newer once a file of it is added, taken away or put in another's place,
    # but for a copy that keeps its times (MEASURED: rsync -a, cp -p), as old as it was
    # elsewhere: so each has the very time it was read with too.
    rkpg_times="${rkpg_kept%/*}/times"
    (CDPATH='' cd -- "$1" || exit 1
      for rkpg_file in Package.swift Sources/{ReleaseTools,ReleaseSandbox}{,/*,/*/*} Sources/releasekit{,/*} bin/clean-env scripts/{ended.sh,program-build,program.sh}; do
        [[ "$rkpg_kept" -nt $rkpg_file && ! $rkpg_file -nt $rkpg_times/$rkpg_file && ! $rkpg_file -ot $rkpg_times/$rkpg_file ]] || exit 1
      done) 2>/dev/null || rkpg_key=""
    if ! rk_program_there "$rkpg_key"; then
      "$BASH" "$1/scripts/program-build" "$rk_program_store" "" "$1" || return 1
      { IFS= read -r rkpg_key <"$rkpg_kept"; } 2>/dev/null || rkpg_key=""
      rk_program_there "$rkpg_key" || { echo "ReleaseKit: its program couldn't be found where it was built" >&2; return 1; }
    fi
  fi
  # shellcheck disable=SC2034 # its caller's
  rk_program_at="$rk_program_store/$rkpg_key/releasekit"
}

# Becomes the program of the kit this file is in, with WORD...: the whole of a script
# whose every line is the program's. Usage: rk_program_become WORD...
rk_program_become() {
  rk_program "" "$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)" || exit 1
  exec "$rk_program_at" "$@"
}

# Runs the program of the kit this file is in with WORD..., and is its status.
# Usage: rk_program_ask WORD...
rk_program_ask() {
  if [ -z "${rk_program_asked:-}" ]; then
    rk_program "" "$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)" || return 2
    rk_program_asked="$rk_program_at"
  fi
  "$rk_program_asked" "$@"
}
