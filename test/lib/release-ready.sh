# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034 # rkt_tmp is the spec's, the rest are its to read
# The release specs' app with one dry run behind it, for the specs that change one
# thing about a release and look at what it says: the app and its origin, the home
# with make check's record, the signed archive that run left, and what every program
# it started answered (lib/answers.sh). Made once for a working tree, by a dry run with
# every program started (lib/release-ready-make.sh), and kept as the sample app is
# (rkt_cache_keep), under the bytes of every file of this tree, the kit's and the specs'
# alike, and this machine's tools. So a change to any of them makes it again.
# release-core-release-spec makes its own app and releases it with every program real,
# every run.
#
# release-core-setup.sh sources this for a spec that sets rkt_ready=1 first. What makes
# one is a file of its own because it sources that setup too: two files that source
# each other, shellcheck -x follows until it has all the machine's memory.

# The name it is kept under, which holds the umask its files were made with.
# Usage: rkt_ready_key
rkt_ready_key() {
  rkt_ready_path="$PATH" rkt_ready_home="$HOME"
  rkt_snapshot_key
  rkt_ready_entry="release-$({
    printf '%s\n' "$RKT_SNAPSHOT_KEY" "$RKT_SDK_ID"
    builtin umask
    stat -Lf '%N %z %m' /System/Library/CoreServices/SystemVersion.plist "$(command -v jq)" "$(command -v rg)"
  } | shasum -a 256 | cut -c 1-24)"
}
# Whether this tree still goes by that name, worked out again from its files: not once one
# was edited, nor under a name someone set by hand, which no edit would ever change.
# Usage: rkt_ready_still
rkt_ready_still() {
  # shellcheck disable=SC2016 # expanded by the shell it starts, which has no function of answers.sh's
  [ "$(PATH="$rkt_ready_path" HOME="$rkt_ready_home" RKT_SNAPSHOT_KEY="" /bin/bash -c \
    '. "$1/test/lib/helpers.sh"; . "$1/test/lib/release-ready.sh"; rkt_ready_key; printf %s "$rkt_ready_entry"' _ "$rkt_root")" = "$rkt_ready_entry" ]
}

# Puts one in rkt_tmp, as the setup would have left it, made first when none is kept.
# Usage: rkt_ready_take
rkt_ready_take() {
  rkt_ready_key
  if ! rkt_cache_take "$rkt_ready_entry" "$rkt_tmp/ready"; then
    bash "$rkt_root/test/lib/release-ready-make.sh" || { echo "release-ready.sh: the app couldn't be made ready" >&2; exit 1; }
    rkt_cache_take "$rkt_ready_entry" "$rkt_tmp/ready" || { echo "release-ready.sh: the app made ready wasn't kept" >&2; exit 1; }
  fi
  mv "$rkt_tmp"/ready/* "$rkt_tmp/"
  rkt_ready_origin "$rkt_tmp/origin.git"
}
# Says in the app where its origin is, in git's own file. Usage: rkt_ready_origin URL
rkt_ready_origin() {
  local rkt_line rkt_said=""
  while IFS= read -r rkt_line; do
    case "$rkt_line" in *"url = "*) rkt_line="${rkt_line%%url = *}url = $1" ;; esac
    rkt_said="$rkt_said$rkt_line"$'\n'
  done <"$rkt_tmp/app/.git/config"
  printf '%s' "$rkt_said" >"$rkt_tmp/app/.git/config"
}

# Starts answering, and makes each tool a function here too.
rkt_ready_answers() {
  mkdir -p "$rkt_tmp/tmp" "$rkt_tmp/answers"
  # shellcheck source=SCRIPTDIR/in-shell.sh
  . "$here/lib/in-shell.sh"
  # shellcheck source=SCRIPTDIR/answers.sh
  . "$here/lib/answers.sh"
  rkt_in_shell_start
  rkt_answers_start "$rkt_tmp/answers"
  rkt_answers_tools
}

# What is on the app's main pushed to the origin, which reads the app's own objects:
# a push that starts nothing. Usage: rkt_pushed
rkt_pushed() {
  local rkt_head
  rkt_head="$(<"$app/.git/refs/heads/main")"
  mkdir -p "$app/.git/refs/remotes/origin" "$origin/refs/heads"
  printf '%s\n' "$rkt_head" >"$app/.git/refs/remotes/origin/main"
  printf '%s\n' "$rkt_head" >"$origin/refs/heads/main"
}
# All there is in the app committed and pushed, with no record of a gate: for a release
# refused before its gates. Usage: rkt_committed MESSAGE
rkt_committed() {
  rkt_git -C "$app" add -A
  rkt_git -C "$app" commit -qm "$1"
  rkt_pushed
}
# ...and a full check's records written for it, of make check and of the run itself, as on
# the commit before: the gates are release-core-gate-records-spec's subject.
# Usage: rkt_landed MESSAGE
rkt_landed() {
  rkt_committed "$1"
  rkt_vouched
}
# Those records name the swift PATH finds now, which a spec may have put a stand-in for.
rkt_vouched() {
  local rkt_tree rkt_swift rkt_line rkt_record rkt_kept rkt_trees="$HOME/Library/Caches/ReleaseKit/gate-records/trees"
  rkt_tree="$(cd "$app" && git -C "$PWD" rev-parse -q --verify 'HEAD^{tree}')"
  [ ! -e "$rkt_trees/$rkt_tree/check+full" ] || return 0
  rkt_swift="$(cd "$app" && swift --version 2>/dev/null)"
  mkdir -p "$rkt_trees/$rkt_tree"
  chmod 700 "$rkt_trees/$rkt_tree"
  for rkt_kept in check+full full-check; do
    rkt_record=""
    while IFS= read -r rkt_line; do
      case "$rkt_line" in
        "tree "*) rkt_line="tree $rkt_tree" ;;
        "commit "*) rkt_line="commit $(<"$app/.git/refs/heads/main")" ;;
        "swift "*) rkt_line="swift ${rkt_swift%%$'\n'*}" ;;
      esac
      rkt_record="$rkt_record$rkt_line"$'\n'
    done <"$rkt_trees/$rkt_ready_tree/$rkt_kept"
    (umask 077 && printf '%s' "$rkt_record" >"$rkt_trees/$rkt_tree/$rkt_kept")
  done
}
# install.sh and the check for private details, assembled again. Usage: rkt_assemble
rkt_assemble() { (cd "$app" && rkt_answered_exec vendor/ReleaseKit/scripts/vendor-check.sh assemble "$app") >/dev/null; }
# The app and its origin back on the commit of the archive kept, its files as they are
# there. One that git doesn't have stays. Usage: rkt_as_ready
rkt_as_ready() {
  rkt_git -C "$app" reset -q --hard "$rkt_ready_commit"
  rkt_pushed
}
# The archive that dry run left, as it left it, and checked for that commit.
# Usage: rkt_archive_back
rkt_archive_back() {
  rm -rf "${app:?}/dist"
  cp -R "$rkt_tmp/dist-ready" "$app/dist"
}
