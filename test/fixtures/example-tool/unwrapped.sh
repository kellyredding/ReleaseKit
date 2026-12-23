#!/usr/bin/env bash
# install.sh without its { … }: what test/installer's cut-in-half check is
# there to catch. A script cut short on its way in runs up to the cut.

set -euo pipefail

REPO="example/example-tool"
ASSET="example-tool-darwin-arm64.tar.gz"
ROOT_DIR="$HOME/.example-tool"
BIN_DIR="$ROOT_DIR/bin"
LOCAL_BIN="$HOME/.local/bin"
INSTALLED_MANIFEST="$ROOT_DIR/installed-manifest.json"
LABEL="com.example.example-tool"

version=""
from=""
preview=false
force=false
register=true
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) version="${2:?--version needs X.Y.Z}"; version="${version#v}"; shift ;;
    --from) from="${2:?--from needs an archive path}"; shift ;;
    --preview|preview) preview=true ;;
    --force|force) force=true ;;
    --no-register) register=false ;;
    *) echo "install.sh: unknown option '$1'" >&2; exit 2 ;;
  esac
  shift
done

say() { printf '%s\n' "$*"; }
die() { printf 'install.sh: %s\n' "$*" >&2; exit 1; }

work="$(mktemp -d "${TMPDIR:-/tmp}/example-tool.XXXXXX")"
trap 'rm -rf "${work:?}"' EXIT

# --- Fetch -------------------------------------------------------------------

if [[ -n "$from" ]]; then
  [[ -f "$from" ]] || die "no archive at $from"
  cp "$from" "$work/$ASSET"
  [[ ! -f "$from.sha256" ]] || cp "$from.sha256" "$work/$ASSET.sha256"
  source_label="$from"
else
  command -v gh >/dev/null || die "the GitHub CLI (gh) is required"
  gh auth status >/dev/null 2>&1 || die "gh is not signed in. Run: gh auth login"
  tag="${version:+v$version}"
  if [[ -z "$tag" ]]; then
    tag="$(gh release view --repo "$REPO" --json tagName --jq .tagName)" \
      || die "could not find the latest release of $REPO"
  fi
  gh release download "$tag" --repo "$REPO" --dir "$work" \
    --pattern "$ASSET" --pattern "$ASSET.sha256" \
    || die "could not download $ASSET from $tag"
  source_label="$REPO@$tag"
fi

if [[ -f "$work/$ASSET.sha256" ]]; then
  (cd "$work" && shasum -a 256 -c "$ASSET.sha256" >/dev/null) \
    || die "checksum mismatch for $ASSET; nothing was installed"
elif [[ -z "$from" ]]; then
  die "no checksum for $ASSET; nothing was installed"
fi

tar -xzf "$work/$ASSET" -C "$work" || die "could not unpack $ASSET"
pkg="$work/example-tool"
[[ -f "$pkg/manifest.json" && -x "$pkg/bin/example-tool" ]] || die "$ASSET is not an example-tool archive"

field() { sed -n "s/^  \"$1\": \"\{0,1\}\([^\",]*\)\"\{0,1\},\{0,1\}$/\1/p" "$2" | head -1; }
new_version="$(field version "$pkg/manifest.json")"
new_commit="$(field commit "$pkg/manifest.json")"
cur_version="not installed"; cur_commit=""; cur_dirty=""
if [[ -f "$INSTALLED_MANIFEST" ]]; then
  cur_version="$(field version "$INSTALLED_MANIFEST")"
  cur_commit="$(field commit "$INSTALLED_MANIFEST")"
  cur_dirty="$(field dirty "$INSTALLED_MANIFEST")"
fi

# Up to date only with the command there to run, and its link reaching it.
if [[ -z "$from" ]] && ! $force && ! $preview \
   && [[ "$cur_commit" == "$new_commit" && "$cur_dirty" != "true" ]] \
   && [[ -f "$BIN_DIR/example-tool" && -x "$BIN_DIR/example-tool" && -x "$LOCAL_BIN/example-tool" ]]; then
  say "example-tool is up to date: $cur_version ($cur_commit)"
  exit 0
fi

say "Installing example-tool $new_version ($new_commit) over $cur_version, from $source_label"
if $preview; then
  say "Preview only: nothing was changed."
  exit 0
fi

# --- Install -----------------------------------------------------------------

mkdir -p "$BIN_DIR" "$LOCAL_BIN"
install -m 755 "$pkg/bin/example-tool" "$BIN_DIR/.example-tool.new"
# mv would move the new file into a folder there; rmdir takes only an empty one.
if [[ -d "$BIN_DIR/example-tool" ]]; then rmdir "${BIN_DIR:?}/example-tool"; fi
mv -f "$BIN_DIR/.example-tool.new" "$BIN_DIR/example-tool"
ln -sfn "$BIN_DIR/example-tool" "$LOCAL_BIN/.example-tool.new"
mv -f "$LOCAL_BIN/.example-tool.new" "$LOCAL_BIN/example-tool"
say "  Installed $BIN_DIR/example-tool, linked into $LOCAL_BIN"

# --- The background service --------------------------------------------------

# A launch agent that runs the installed command. A sandboxed install
# (--no-register) loads nothing into this machine's launchd.
if $register; then
  agents="$HOME/Library/LaunchAgents"
  plist="$agents/$LABEL.plist"
  mkdir -p "$agents" "$ROOT_DIR/logs"
  cat >"$plist.new" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$BIN_DIR/example-tool</string>
    <string>serve</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>$ROOT_DIR/logs/service.log</string>
  <key>StandardErrorPath</key>
  <string>$ROOT_DIR/logs/service.log</string>
</dict>
</plist>
PLIST
  mv -f "$plist.new" "$plist"
  # Unloaded first, so launchd reads the new plist rather than the one it holds.
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  if launchctl bootstrap "gui/$(id -u)" "$plist"; then
    say "  Started the background service, $LABEL"
  else
    say "  The background service did not start; run: launchctl bootstrap gui/$(id -u) $plist"
  fi
fi

# Last, so the record never names a half-installed build.
cp "$pkg/manifest.json" "$INSTALLED_MANIFEST.new"
mv -f "$INSTALLED_MANIFEST.new" "$INSTALLED_MANIFEST"

# --- Next steps --------------------------------------------------------------

say ""
say "example-tool $new_version is installed."
if [[ "$cur_version" == "not installed" ]]; then
  say "First time here? example-tool --help lists its commands."
else
  say "Restart a running example-tool now, so it runs the version just installed."
fi

# What the new install looks like from a new shell. A problem found here is
# for reading, and never fails an install that is done.
say ""
say "Checking the install:"
case ":$PATH:" in
  *":$LOCAL_BIN:"*) say "  On PATH:   $LOCAL_BIN" ;;
  *) say "  On PATH:   no; add $LOCAL_BIN to PATH in your shell's profile" ;;
esac
if answer="$("$BIN_DIR/example-tool" --version 2>&1)"; then
  say "  Version:   $answer"
else
  say "  Version:   the installed command did not answer --version: $answer"
fi
if ! $register; then
  say "  Service:   left alone (--no-register)"
elif launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
  say "  Service:   loaded as $LABEL, logging to $ROOT_DIR/logs/service.log"
else
  say "  Service:   not loaded; it starts at the next sign-in"
fi
if [[ -L "$LOCAL_BIN/example-tool" && "$(readlink "$LOCAL_BIN/example-tool")" == "$BIN_DIR/example-tool" ]]; then
  say "  Command:   $LOCAL_BIN/example-tool links to $BIN_DIR/example-tool"
else
  say "  Command:   $LOCAL_BIN/example-tool is not the link this installer made"
fi
say "  Record:    $INSTALLED_MANIFEST"

say ""
say "Update later with: example-tool update (or this script with --force to reinstall)."
say "To remove it, unload $LABEL and delete $ROOT_DIR and $LOCAL_BIN/example-tool."
say "Releases: https://github.com/$REPO/releases"
exit 0
