# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034 # rkt_tmp is the part's; the rest is for the specs to read
# What the vendor-*-spec files share: a snapshot of this working tree with the
# repository's own tooling committed at a fixed time, a fresh or vendored copy
# of the sample app, and the offline environment. The spec sets rkt_tmp, and
# sources helpers.sh, before this. Parts that only read the snapshot take the one
# their spec made (RKT_SNAPSHOT_SHARED, exported).

snapshot="${RKT_SNAPSHOT_SHARED:-$rkt_tmp/snapshot}"
# The repository's own tooling at the root, the workspace config and its local
# settings (which git ignores, so a snapshot of what is not ignored lacks it),
# both in the tag: a vendored copy must hold neither. Spelled apart so this
# file names no tool. Committed at a fixed time, so the tag is the same commit
# in every part, and the sample app vendored from it comes from the cache.
if [ -z "${RKT_SNAPSHOT_SHARED:-}" ]; then
  rkt_snapshot "$snapshot"
  printf 'commands:\n' >"$snapshot/.k""x"
  printf 'commands:\n' >"$snapshot/.k""x.local"
  rkt_git -C "$snapshot" add -f ".k""x" ".k""x.local"
  GIT_AUTHOR_DATE="1700000000 +0000" GIT_COMMITTER_DATE="1700000000 +0000" \
    rkt_git -C "$snapshot" commit -qm "the repository's own tooling"
  rkt_git -C "$snapshot" tag -f v0.0.0 >/dev/null
fi

# A fresh copy of the sample app, not yet vendored. Usage: fresh_app DIR
fresh_app() {
  rm -rf "${1:?}"
  mkdir -p "$1"
  (cd "$here/sample-app" && tar -cf - .) | tar -xf - -C "$1"
}

# Every proxy a fetch could use is a port nothing listens on, so anything
# SwiftPM tried to fetch would fail the build, as it does a URL dependency's.
# clean-env, in front of the build, is told to keep them, and that the git SwiftPM and
# the helper run reads neither the system's config nor HOME's, which is the account's
# here (helpers.sh). Usage: offline COMMAND...
offline_env=(http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 HTTP_PROXY=http://127.0.0.1:9
  HTTPS_PROXY=http://127.0.0.1:9 ALL_PROXY=http://127.0.0.1:9 all_proxy=http://127.0.0.1:9 GIT_TERMINAL_PROMPT=0
  GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
  RK_CLEAN_KEEP="http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY all_proxy GIT_CONFIG_NOSYSTEM GIT_CONFIG_GLOBAL")
offline() { env "${offline_env[@]}" "$@"; }

# The sample app vendored from the snapshot, as bin/vendor writes it.
# Usage: vendored_app DIR
vendored_app() {
  fresh_app "$1"
  "$snapshot/bin/vendor" "$1" v0.0.0 >/dev/null
}
