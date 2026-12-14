# shellcheck shell=bash
# shellcheck disable=SC2154 # the app's settings, set before this is sourced
# Releases the version in the app's VERSION: runs its checks, packages a signed
# archive, verifies it, then tags vX.Y.Z and publishes a GitHub release marked
# latest with the archive and the notes in release-notes/vX.Y.Z.md, which must
# already be committed. Sourced, with the script's own arguments, by the app's
# bin/release:
#
#   . "$root/vendor/ReleaseKit/scripts/release-core.sh" "$@"
#
# The app sets first:
#
#   RK_TOOL              its name, for the release's title and messages; also
#                        its main binary, which must answer --version with
#                        "RK_TOOL X.Y.Z"
#   RK_REPO              owner/name on GitHub
#   RK_ASSET             the archive's name, as bin/package writes it
#   RK_IDENTITY          the signing identity's common name
#   RK_BINARY_ID_PREFIX  each binary is signed as RK_BINARY_ID_PREFIX.<its name>
#   RK_MIN_MACOS         the oldest macOS release it runs on, for the notes
#   RK_VERSION_CHECK     a file holding the version as "X.Y.Z", which must
#                        match VERSION (optional)
#   RK_RELEASE_BRANCH    the branch releases are made from (default main)
#   RK_RECORD_LINE       a line that ends the description and the tag's
#                        message (optional; rk_approve may set it)
#
# with the signing settings signing-env.sh lists, and defines:
#
#   rk_release_checks    every check the release runs before packaging
#
# and, optionally, the approval hook:
#
#   rk_app_option OPTION [VALUE]
#       Takes an option the core doesn't know: returns 0 having set
#       RK_OPTION_TAKES to 1 (the option alone) or 2 (and its value), or
#       non-zero when it doesn't know it either.
#   rk_approve DRY_RUN TOOL VERSION
#       Runs before anything else can refuse the release, DRY_RUN being true
#       or false. A non-zero return refuses it; a line it leaves in
#       RK_RECORD_LINE ends the description and the tag's message.
#
# RK_HELP, when set, is printed after the core's own help.

RK_ROOT="${RK_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
rkr_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

rk_say() { printf '==> %s\n' "$*"; }
rk_die() { printf 'bin/release: %s\n' "$*" >&2; exit 1; }
rk_usage_die() { echo "bin/release: $*" >&2; exit 2; }

rkr_usage() {
  cat <<USAGE
Releases the version in VERSION: checks, packages a signed archive, verifies
it, then tags vX.Y.Z and publishes a GitHub release marked latest with the
archive and the notes in release-notes/vX.Y.Z.md, which must already be
committed.

Usage: bin/release [--dry-run] [--fresh]

  --dry-run   Do everything up to the tag, and stop. Nothing is pushed or
              published; the verified archive is left in dist/.
  --fresh     Rerun the checks and rebuild, even when dist/ already holds an
              archive checked and verified for this commit.

A release right after a dry run of the same commit reuses that run's archive
instead of rerunning every check and rebuilding; it is verified again first.

A failing check stops the release. Fix it and release again: a check is never
rerun until it passes.

Safe to run again. After a failure it finishes what the earlier run left
undone (the tag, its push, the GitHub release); once the release is complete
it says so and exits.

Run it from a real terminal: signing reads the release identity from
1Password, whose approval does not reach a shell without one.
USAGE
  if [[ -n "${RK_HELP:-}" ]]; then
    echo
    printf '%s\n' "$RK_HELP"
  fi
}

set -euo pipefail

for rkr_setting in RK_TOOL RK_REPO RK_ASSET RK_IDENTITY RK_BINARY_ID_PREFIX RK_MIN_MACOS; do
  [[ -n "${!rkr_setting:-}" ]] || rk_usage_die "the app sets no $rkr_setting"
done
declare -F rk_release_checks >/dev/null || rk_usage_die "the app defines no rk_release_checks"

dry_run=false
rkr_fresh=false
while (( $# )); do
  case "$1" in
    --dry-run) dry_run=true ;;
    --fresh) rkr_fresh=true ;;
    -h|--help) rkr_usage; exit 0 ;;
    *)
      RK_OPTION_TAKES=1
      if declare -F rk_app_option >/dev/null && rk_app_option "$@"; then
        (( RK_OPTION_TAKES == 2 )) && shift
      else
        rk_usage_die "unknown option '$1'"
      fi
      ;;
  esac
  shift
done

cd "$RK_ROOT"
version="$(tr -d '[:space:]' < VERSION)"
tag="v$version"
release_notes="release-notes/$tag.md"
RK_RECORD_LINE="${RK_RECORD_LINE:-}"

# --- The app's approval, before anything else ---------------------------------

# Called bare, not in an if or a ||, so set -e holds inside the hook too; the
# trap says why the run ended however the hook ends it.
if declare -F rk_approve >/dev/null; then
  rkr_approving=true
  trap '$rkr_approving && echo "bin/release: not approved; nothing was tagged or published." >&2' EXIT
  rk_approve "$dry_run" "$RK_TOOL" "$version"
  rkr_approving=false
  trap - EXIT
fi

# --- Everything that can refuse a release, before the slow parts -----------

[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || rk_die "VERSION holds '$version', not a version like 1.2.3."
if [[ -n "${RK_VERSION_CHECK:-}" ]]; then
  rkr_source_version="$(grep -Eo '"[0-9]+\.[0-9]+\.[0-9]+"' "$RK_VERSION_CHECK" 2>/dev/null | head -1 | tr -d '"' || true)"
  [[ "$rkr_source_version" == "$version" ]] \
    || rk_die "$RK_VERSION_CHECK says ${rkr_source_version:-nothing} but VERSION says $version. Bump both."
fi
rkr_main="${RK_RELEASE_BRANCH:-main}"
rkr_branch="$(git rev-parse --abbrev-ref HEAD)"
[[ "$rkr_branch" == "$rkr_main" ]] || rk_die "releases are made from $rkr_main (currently on $rkr_branch)."
[[ -z "$(git status --porcelain)" ]] || rk_die "the working tree has changes."
git fetch -q origin "$rkr_main" --tags
[[ "$(git rev-parse HEAD)" == "$(git rev-parse "origin/$rkr_main")" ]] \
  || rk_die "$rkr_main is not origin/$rkr_main. Pull, or push what is unpushed, and release again."
[[ -s "$release_notes" ]] \
  || rk_die "$release_notes is missing. Write the notes with the version bump, and release once they are on $rkr_main."
gh auth status >/dev/null 2>&1 || rk_die "gh is not signed in. Run: gh auth login"

# --- What an earlier run of this version already did ------------------------

rkr_head="$(git rev-parse HEAD)"
rkr_tag_commit="$(git rev-parse -q --verify "refs/tags/$tag^{commit}" || true)"
if [[ -n "$rkr_tag_commit" && "$rkr_tag_commit" != "$rkr_head" ]]; then
  rk_die "$tag already exists at ${rkr_tag_commit:0:12}, not this commit (${rkr_head:0:12}). Bump VERSION first."
fi
rkr_tag_pushed=false
if [[ -n "$rkr_tag_commit" ]] && git ls-remote --exit-code -q --tags origin "refs/tags/$tag" >/dev/null; then
  rkr_tag_pushed=true
fi

# Complete means published with both files fully uploaded. Anything less, such
# as the draft gh leaves when an upload fails, is finished rather than recreated.
rkr_release_state=none
if rkr_found="$(gh release view "$tag" --repo "$RK_REPO" --json isDraft,assets \
                  --jq '"\(.isDraft) \([.assets[] | select(.state == "uploaded") | .name] | sort | join(" "))"' 2>&1)"; then
  if [[ "$rkr_found" == "false $RK_ASSET $RK_ASSET.sha256" ]]; then
    rkr_release_state=complete
  else
    rkr_release_state=partial
  fi
elif [[ "$rkr_found" != "release not found" ]]; then
  rk_die "could not look up the $tag release: $rkr_found"
fi

if [[ "$rkr_release_state" == complete && "$rkr_tag_commit" == "$rkr_head" ]]; then
  rk_say "$RK_TOOL $version is already released from ${rkr_head:0:12}: https://github.com/$RK_REPO/releases/tag/$tag"
  exit 0
fi

# The platform, the tools and the signing settings, refused here rather than
# after the checks have run for minutes.
command -v op >/dev/null || rk_die "the 1Password CLI (op) is not installed."
"$RK_ROOT/bin/package" --preflight || exit 1
# shellcheck source=SCRIPTDIR/signing-env.sh
. "$rkr_dir/signing-env.sh"
rk_require_signing_env bin/release
rk_require_pin bin/release

rk_say "Releasing $RK_TOOL $version"
if [[ -n "$rkr_tag_commit" ]]; then
  if $rkr_tag_pushed; then rkr_left="tagged and pushed"; else rkr_left="tagged, not pushed"; fi
  if [[ "$rkr_release_state" != none ]]; then rkr_left="$rkr_left, with an incomplete GitHub release"; fi
  rk_say "Finishing an earlier run that left $tag $rkr_left"
elif [[ "$rkr_release_state" != none ]]; then
  rk_say "Finishing an earlier run that left an incomplete $tag GitHub release"
fi

# --- Check and package, unless a dry run already did for this commit -------

# Written only after a run's checks pass and its archive verifies, holding the
# commit it was for. A new commit, a changed archive or --fresh means a full run.
rkr_dist="$RK_ROOT/dist"
rkr_stamp="$rkr_dist/.checked-commit"
rkr_reuse=false
if ! $rkr_fresh && [[ -f "$rkr_stamp" && -f "$rkr_dist/$RK_ASSET" && -f "$rkr_dist/$RK_ASSET.sha256" ]] \
   && [[ "$(cat "$rkr_stamp")" == "$rkr_head" ]]; then
  rkr_reuse=true
fi

if $rkr_reuse; then
  rk_say "Reusing the archive a dry run checked and built for ${rkr_head:0:12} (--fresh to redo)"
else
  # Passing checks can print a great deal to stderr, so their output is kept
  # in a log shown only on failure. A failing check is fixed, never rerun past.
  rk_say "Running every check"
  rkr_check_log="$(mktemp "${TMPDIR:-/tmp}/$RK_TOOL-release-checks.XXXXXX")"
  # Called bare in a subshell, so set -e holds inside: a failing command in
  # rk_release_checks fails the release even when it isn't the last.
  set +e
  (set -e; rk_release_checks) > "$rkr_check_log" 2>&1
  rkr_checked=$?
  set -e
  if (( rkr_checked != 0 )); then
    tail -40 "$rkr_check_log" >&2
    rk_die "a check failed; nothing was packaged. Fix it, then release again. Full log: $rkr_check_log"
  fi
  rm -f "${rkr_check_log:?}"
  # A check that writes into the tree would make packaging refuse it, so name
  # the file here rather than leave that refusal to explain itself.
  [[ -z "$(git status --porcelain)" ]] \
    || rk_die "the checks modified the working tree:"$'\n'"$(git status --short)"

  rk_say "Packaging"
  rm -rf "${rkr_dist:?}"
  "$RK_ROOT/bin/package" --sign op --out "$rkr_dist"
fi

# --- Verify, always: a reused archive is checked as hard as a new one -------

rk_say "Verifying the archive"
rkr_verify="$(mktemp -d)"
trap 'rm -rf "${rkr_verify:?}"' EXIT
(cd "$rkr_dist" && shasum -a 256 -c "$RK_ASSET.sha256" >/dev/null) || rk_die "checksum does not match"
tar -xzf "$rkr_dist/$RK_ASSET" -C "$rkr_verify"
rkr_pkg="$rkr_verify/$RK_TOOL"
[[ -f "$rkr_pkg/manifest.json" ]] || rk_die "the archive holds no $RK_TOOL/manifest.json"
rkr_manifest="$(cat "$rkr_pkg/manifest.json")"
[[ "$rkr_manifest" == *"\"version\": \"$version\""* ]] || rk_die "manifest is not version $version"
[[ "$rkr_manifest" == *'"dirty": false'* ]] || rk_die "the archive was built from a dirty tree"
[[ "$rkr_manifest" == *"\"commit\": \"${rkr_head:0:12}\""* ]] \
  || rk_die "the archive was not built from ${rkr_head:0:12}; run with --fresh"
[[ -x "$rkr_pkg/bin/$RK_TOOL" ]] || rk_die "the archive holds no bin/$RK_TOOL"
rkr_have="$("$rkr_pkg/bin/$RK_TOOL" --version </dev/null)"
[[ "$rkr_have" == "$RK_TOOL $version" ]] || rk_die "$RK_TOOL reports '$rkr_have', not '$RK_TOOL $version'"
rkr_n=0
for rkr_binary in "$rkr_pkg"/bin/*; do
  rkr_name="$(basename "$rkr_binary")"
  rkr_libs="$(otool -L "$rkr_binary")"
  [[ "$rkr_libs" != *"/opt/homebrew/"* && "$rkr_libs" != *"/usr/local/"* ]] \
    || rk_die "$rkr_name links a library outside the system:"$'\n'"$rkr_libs"
  codesign --verify --strict "$rkr_binary" || rk_die "$rkr_name does not verify"
  # Captured before matching: under pipefail, `| grep -q` exits on its match,
  # codesign dies of SIGPIPE writing the lines after it, and the check fails.
  rkr_signature="$(codesign -dv --verbose=2 "$rkr_binary" 2>&1)"
  [[ "$rkr_signature" == *$'\n'"Authority=$RK_IDENTITY"$'\n'* ]] || rk_die "$rkr_name is not signed by $RK_IDENTITY"
  [[ "$rkr_signature" == *$'\n'"Identifier=$RK_BINARY_ID_PREFIX.$rkr_name"$'\n'* ]] \
    || rk_die "$rkr_name is not signed as $RK_BINARY_ID_PREFIX.$rkr_name"
  # The name alone can be forged by any identity; the pin can't.
  rkr_certs="$rkr_verify/certs-$rkr_n"
  mkdir "$rkr_certs"
  (cd "$rkr_certs" && codesign -d --extract-certificates=cert "$rkr_binary" >/dev/null 2>&1)
  [[ -f "$rkr_certs/cert0" ]] || rk_die "no certificate could be read from $rkr_name's signature"
  rkr_sha1="$(shasum -a 1 "$rkr_certs/cert0" | cut -d' ' -f1 | tr '[:lower:]' '[:upper:]')"
  [[ "$rkr_sha1" == "$RK_RELEASE_SHA1" ]] \
    || rk_die "$rkr_name is signed by certificate $rkr_sha1, not the pinned $RK_RELEASE_SHA1"
  rkr_n=$((rkr_n + 1))
done
echo "    archive verified: $RK_TOOL $version, signed by $RK_IDENTITY ($rkr_sha1)"
printf '%s\n' "$rkr_head" > "$rkr_stamp"

# --- Release description ---------------------------------------------------

# The summary is written by hand with the version bump, so it is reviewed
# before it is published; this only adds the install steps.
rkr_notes="$rkr_verify/notes.md"
{
  echo "Install or update:"
  echo
  echo '```bash'
  echo "gh api -H 'Accept: application/vnd.github.raw' repos/$RK_REPO/contents/install.sh | bash"
  echo '```'
  echo
  echo "Needs \`gh\`, signed in with access to $RK_REPO. Apple Silicon, macOS $RK_MIN_MACOS or later."
  echo "Install with the script, not a browser download: $RK_TOOL is self-signed,"
  echo "and macOS blocks a browser download of it."
  echo
  echo "## What's new"
  echo
  cat "$release_notes"
  if [[ -n "$RK_RECORD_LINE" ]]; then
    echo
    echo "$RK_RECORD_LINE"
  fi
} > "$rkr_notes"

if $dry_run; then
  rk_say "Dry run: stopping before the tag. Archive: $rkr_dist/$RK_ASSET"
  rk_say "The release description would be:"
  echo
  cat "$rkr_notes"
  exit 0
fi

# --- Tag and publish -------------------------------------------------------

if [[ -z "$rkr_tag_commit" ]]; then
  rk_say "Tagging $tag"
  rkr_tag_message=(-m "$RK_TOOL $version")
  [[ -z "$RK_RECORD_LINE" ]] || rkr_tag_message+=(-m "$RK_RECORD_LINE")
  git tag -a "$tag" "${rkr_tag_message[@]}"
fi
if ! $rkr_tag_pushed; then
  rk_say "Pushing $tag"
  git push -q origin "$tag"
fi

# Marked latest explicitly, both ways: install.sh installs whatever is latest.
if [[ "$rkr_release_state" == none ]]; then
  rk_say "Publishing the GitHub release"
  gh release create "$tag" --repo "$RK_REPO" --title "$RK_TOOL $version" --notes-file "$rkr_notes" --latest \
    "$rkr_dist/$RK_ASSET" "$rkr_dist/$RK_ASSET.sha256"
else
  rk_say "Finishing the GitHub release"
  gh release upload "$tag" --repo "$RK_REPO" --clobber "$rkr_dist/$RK_ASSET" "$rkr_dist/$RK_ASSET.sha256"
  gh release edit "$tag" --repo "$RK_REPO" --title "$RK_TOOL $version" --notes-file "$rkr_notes" --draft=false --latest
fi

rk_say "Released $tag: https://github.com/$RK_REPO/releases/tag/$tag"
exit 0
