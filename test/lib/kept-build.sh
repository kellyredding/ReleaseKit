# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034 # rkt_root and RKT_SDK_ID are set elsewhere, rkt_kept is the spec's to read
# A real build a spec keeps between runs, in the specs' cache (helpers.sh's
# rkt_cache_take and rkt_cache_keep), named for all that goes into it, so a
# changed source, tool or setting builds it again. The spec sources helpers.sh,
# then this.

# shellcheck source=SCRIPTDIR/prebuilt-setup.sh
. "$rkt_root/test/lib/prebuilt-setup.sh"

# Sets rkt_kept to NAME and a checksum of: TOOLS, what the caller asked its own
# tools of themselves; each file at or under the PATHs, its path from FOLDER and
# its bytes; each FILE of this tree named after --; the SDK and C compiler; this
# macOS; and the settings in the environment that choose among those. 1, with
# rkt_kept empty, where one of them can't be told: the spec then builds and
# keeps nothing.
# Usage: rkt_kept_name NAME TOOLS FOLDER PATH... -- FILE...
rkt_kept_name() {
  local name="$1" tools="$2" folder="$3" of=() said
  shift 3
  rkt_kept=""
  while [ $# -gt 0 ] && [ "$1" != -- ]; do of+=("$1"); shift; done
  [ -n "$tools" ] && [ -n "$RKT_SDK_ID" ] && [ ${#of[@]} -gt 0 ] && [ $# -gt 0 ] || return 1
  shift
  said="$({
    printf '%s\n' "$tools" "$RKT_SDK_ID" "${DEVELOPER_DIR-}" "${TOOLCHAINS-}" "${SDKROOT-}" "${MACOSX_DEPLOYMENT_TARGET-}" &&
      (cd "$folder" && find "${of[@]}" -type f -exec shasum -a 256 {} + | LC_ALL=C sort -k 2) &&
      (cd "$rkt_root" && shasum -a 256 test/lib/kept-build.sh "$@") &&
      sw_vers
  } | shasum -a 256)" || return 1
  [ -n "$said" ] || return 1
  rkt_kept="$name-${said:0:24}"
}

# Done with the entry rkt_kept names: a spec whose every check passed keeps
# FOLDER as it, where it was BUILT here; one that failed on a kept build drops
# the entry, so the next run builds again. Usage: rkt_kept_done BUILT FOLDER
rkt_kept_done() {
  [ -n "${rkt_kept:-}" ] || return 0
  if [ "$rkt_failed" = 0 ]; then
    ! $1 || rkt_cache_keep "$rkt_kept" "$2"
  elif ! $1; then
    rm -f "${rkt_cache:?}/${rkt_kept:?}.tar"
  fi
}
