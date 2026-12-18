# shellcheck shell=bash
# shellcheck disable=SC2016,SC2154,SC2034 # expanded when the installer runs; rkt_tmp, rkt_root are the spec's, the rest are its to read
# What the install-core-*-spec files share: the stand-in app's installer,
# assembled as bin/vendor assembles one, a plain signed archive, a sandboxed
# HOME's installs of it, and (install_core_full_setup) an archive with a bundle,
# its hooks and a fake lsregister. The spec sets rkt_tmp and sources
# helpers.sh before this.

# The stand-in's installer, with LINEs of install.app.sh after its names.
# Usage: assembled FILE [LINE]...
assembled() {
  local file="$1"
  shift
  {
    printf '%s\n' '#!/usr/bin/env bash' '{' 'rki_fetch=gh'
    printf '%s\n' 'RK_TOOL="example-tool"' 'RK_REPO="example/example-tool"' \
      'RK_ASSET="example-tool-darwin-arm64.tar.gz"' 'RK_ROOT_DIR="$HOME/.example-tool"' 'RK_MIN_MACOS=14'
    [ $# -eq 0 ] || printf '%s\n' "$@"
    sed '1{/^#!/d;}' "$rkt_root/scripts/install-core.sh"
    printf '}\n'
  } >"$file"
}
install_sh="$rkt_tmp/install.sh"
assembled "$install_sh"

# The archive, its binaries each signed, as every archive bin/package writes
# is: the preview shows who signed. Usage: archived DIR BINARY...
archived() {
  local dir="$1" b
  shift
  rm -rf "${dir:?}"
  mkdir -p "$dir/stage/example-tool/bin"
  for b in "$@"; do
    cp /usr/bin/true "$dir/stage/example-tool/bin/$b"
    codesign --force --sign - "$dir/stage/example-tool/bin/$b" 2>/dev/null
  done
  # RKT_UPDATE_FIELD set: the manifest holds releasekit-update's settings.
  {
    printf '{\n  "version": "0.0.1",\n  "commit": "0123456789ab",\n'
    [ -z "${RKT_UPDATE_FIELD:-}" ] || printf '  "update": {"command": "example-tool update"},\n'
    printf '  "dirty": false\n}\n'
  } >"$dir/stage/example-tool/manifest.json"
  (cd "$dir/stage" && COPYFILE_DISABLE=1 tar -czf "$dir/example-tool-darwin-arm64.tar.gz" example-tool)
}
archived "$rkt_tmp/plain" example-tool
archive="$rkt_tmp/plain/example-tool-darwin-arm64.tar.gz"
home="$rkt_tmp/home"
mkdir -p "$home" "$rkt_tmp/tmp"

# Usage: installs HOME INSTALL-SH ARCHIVE [OPTION]...
installs() {
  local run_home="$1" script="$2" from="$3"
  shift 3
  mkdir -p "$run_home"
  rkt_run "$rkt_tmp" env -i HOME="$run_home" PATH=/usr/bin:/bin:/usr/sbin:/sbin TMPDIR="$rkt_tmp/tmp" LANG=en_US.UTF-8 \
    bash "$script" --from "$from" --no-register "$@"
}

# An archive with a binary, a bundle, a staged folder of two files and a file
# whose mode a checkout under umask 002 gives it. Usage: full_archive DIR [SKILL]...
full_archive() {
  local dir="$1" pkg skill
  shift
  rm -rf "${dir:?}"
  pkg="$dir/stage/example-tool"
  mkdir -p "$pkg/bin" "$pkg/Example.app/Contents/MacOS" "$pkg/lib"
  cp /usr/bin/true "$pkg/bin/example-tool"
  codesign --force --sign - "$pkg/bin/example-tool" 2>/dev/null
  cp /usr/bin/true "$pkg/Example.app/Contents/MacOS/Example"
  printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<plist version="1.0"><dict>' \
    '<key>CFBundleExecutable</key><string>Example</string>' \
    '<key>CFBundleIdentifier</key><string>com.example.example-tool</string></dict></plist>' >"$pkg/Example.app/Contents/Info.plist"
  codesign --force --sign - "$pkg/Example.app" 2>/dev/null
  for skill in "$@"; do mkdir -p "$pkg/skills/$skill"; echo "$skill" >"$pkg/skills/$skill/SKILL.md"; done
  [ $# -eq 0 ] || chmod -R g+w "$pkg/skills"
  if [ -z "${RKT_NO_LIB:-}" ]; then echo "a source" >"$pkg/lib/source.sh"; chmod 664 "$pkg/lib/source.sh"; fi
  printf '{\n  "version": "0.0.2",\n  "commit": "0123456789ac",\n  "dirty": false,\n  "bundles": [\n    %s\n  ]\n}\n' \
    '{"name": "Example.app", "identifier": "com.example.example-tool", "version": "0.0.2", "sha256": "0"}' >"$pkg/manifest.json"
  (cd "$dir/stage" && COPYFILE_DISABLE=1 tar -czf "$dir/example-tool-darwin-arm64.tar.gz" example-tool)
}

# The full archive, the installer with the app's paths, Launch Services and its
# two hooks, a fake lsregister that logs (its dump naming two build folders'
# copies of the bundle and an unrelated one), and what runs them: full, full_sh,
# fakes, full_installs, logged and mode_of. Usage: install_core_full_setup
install_core_full_setup() {
  full_archive "$rkt_tmp/full" one two
  full="$rkt_tmp/full/example-tool-darwin-arm64.tar.gz"
  hooks=('rk_before_record() {'
    '  echo "before first=$RK_FIRST_INSTALL previous=$RK_PREVIOUS_VERSION register=$RK_REGISTER lib=$([ -f "$RK_ROOT_DIR/lib/source.sh" ] && echo in) app=$([ -d "$RK_APPS_DIR/Example.app" ] && echo in) record=$([ -f "$RK_ROOT_DIR/installed-manifest.json" ] && echo there)" >>"$HOME/hooks.log"'
    '  rk_step "the app set itself up"'
    '  [ ! -e "$HOME/fail-before" ] || { false; echo "never reached" >>"$HOME/hooks.log"; }'
    '}'
    'rk_after_install() {'
    '  echo "after first=$RK_FIRST_INSTALL previous=$RK_PREVIOUS_VERSION record=$([ -f "$RK_ROOT_DIR/installed-manifest.json" ] && echo there)" >>"$HOME/hooks.log"'
    '  [ ! -e "$HOME/fail-after" ]'
    '}')
  full_sh="$rkt_tmp/full.sh"
  assembled "$full_sh" 'RK_INSTALLED_PATHS="skills lib/source.sh"' 'RK_LAUNCH_SERVICES=true' "${hooks[@]}"
  fakes="$rkt_tmp/fakes"
  mkdir -p "$fakes"
  cat >"$fakes/lsregister" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$HOME/lsregister.log"
[ "$1" = -dump ] || exit 0
printf '%s\n' "path:          /Users/example/Library/Developer/Xcode/DerivedData/Example-abc/Build/Products/Debug/Example.app (0x1a2)" \
  "path:          /Users/example/Library/Developer/Xcode/DerivedData/Example-abc/Build/Products/Release/Example.app (0x1a3)" \
  "path:          /Users/example/Applications/Other.app (0x1a4)" \
  "path:          $HOME/Applications/Example.app (0x1a5)" \
  "path:          $HOME/Elsewhere/Example.app (0x1a6)" \
  "path:          /Volumes/Gone/Example.app (0x1a7)"
EOF
  chmod +x "$fakes/lsregister"
}
# Usage: full_installs HOME INSTALL-SH ARCHIVE [OPTION]..., registering unless told not to.
full_installs() {
  local run_home="$1" script="$2" from="$3"
  shift 3
  mkdir -p "$run_home"
  : >"$run_home/hooks.log"
  rkt_run "$rkt_tmp" env -i HOME="$run_home" PATH="$fakes:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$rkt_tmp/tmp" LANG=en_US.UTF-8 \
    bash "$script" --from "$from" "$@"
}
logged() { grep -qxF -- "$1" "$h/hooks.log" || { sed 's/^/        /' "$h/hooks.log" "$rkt_tmp/out" >&2; return 1; }; }
mode_of() { stat -f %Lp "$1"; }
