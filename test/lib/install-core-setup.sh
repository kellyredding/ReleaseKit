# shellcheck shell=bash
# shellcheck disable=SC2016,SC2154,SC2034 # expanded when the installer runs; rkt_tmp, rkt_root are the spec's, the rest are its to read
# What the install-core-*-spec files share: the stand-in app's installer,
# assembled as bin/vendor assembles one, a plain signed archive, a sandboxed
# HOME's installs of it, (install_core_full_setup) an archive with a bundle, its
# hooks and a fake lsregister, and (install_core_keeps_setup) builds signed with a
# stand-in identity. The spec sets rkt_tmp and sources helpers.sh before this.

# What it reads, as cat says it, without starting cat.
rkt_text() {
  local text=""
  IFS= read -r -d '' text || true
  printf '%s' "$text"
}
# A file of stand-ins for lib/in-shell.sh: those of BASE, and the functions it
# reads, which come in their place. Usage: standing_in FILE BASE <<LINES
standing_in() { { printf '%s\n' "$(<"$2")"; rkt_text; } >"$1"; }
# What each such file here begins with: the file tools unpack into an empty folder
# alone, and link only to a whole path, where the installer names a folder.
IFS= read -r -d '' folder_forms <<'EOF' || true
tar() {
  [ "$#${1:-}${3:-}" = 4-xzf-C ] || { rkt_real tar "$@"; return; }
  rkt_tool mkdir "$4/unpacked" && rkt_tool tar -xzf "$2" -C "$4/unpacked" \
    && rkt_tool mv "$4/unpacked/example-tool" "$4/example-tool" && rkt_tool rmdir "$4/unpacked"
}
ln() { case "$#${!#}" in 2*/) rkt_tool ln "$1" "$2${1##*/}" ;; *) rkt_tool ln "$@" ;; esac; }
EOF

# The stand-in's installer, with LINEs of install.app.sh after its names.
# Usage: assembled FILE [LINE]...
install_core="$(<"$rkt_root/scripts/install-core.sh")"
case "$install_core" in '#!'*) install_core="${install_core#*$'\n'}" ;; esac
assembled() {
  local file="$1"
  shift
  {
    printf '%s\n' '#!/usr/bin/env bash' '{' 'rki_fetch=gh'
    printf '%s\n' 'RK_TOOL="example-tool"' 'RK_REPO="example/example-tool"' \
      'RK_ASSET="example-tool-darwin-arm64.tar.gz"' 'RK_ROOT_DIR="$HOME/.example-tool"' 'RK_MIN_MACOS=14'
    [ $# -eq 0 ] || printf '%s\n' "$@"
    printf '%s\n%s\n}\n' "$(<"$rkt_root/scripts/ended.sh")" "$install_core"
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
  # RKT_UPDATE_FIELD set: the manifest holds releasekit-update's settings, or that
  # itself, where it is an object.
  {
    printf '{\n  "version": "0.0.1",\n  "commit": "0123456789ab",\n'
    case "${RKT_UPDATE_FIELD:-}" in
      '') ;;
      '{'*) printf '  "update": %s,\n' "$RKT_UPDATE_FIELD" ;;
      *) printf '  "update": {"command": "example-tool update", "repository": "example/example-tool"},\n' ;;
    esac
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

# Gives full_archive's DIR, or archived's, the list bin/package writes of its other
# files, signed ad hoc, and archives it again. Usage: listed DIR [COMMIT] [VERSION]
listed() {
  local dir="$1" pkg="$1/stage/example-tool" f
  rm -f "${pkg:?}/files.sha256" "${pkg:?}/files.sha256.signature"
  (
    cd "$pkg" || exit 1
    echo "files of example-tool ${3:-0.0.2} (${2:-0123456789ac})"
    find . \( -path ./bin -o -path './*.app' -o -path ./files.sha256 \) -prune -o -type f -print0 | xargs -0 shasum -a 256
    find . \( -path ./bin -o -path './*.app' \) -prune -o -type l -print | while IFS= read -r f; do echo "link  $f -> $(readlink "$f")"; done
  ) >"$dir/files.sha256"
  mv "$dir/files.sha256" "$pkg/files.sha256"
  # For a spec whose codesign does nothing.
  : >"$pkg/files.sha256.signature"
  codesign --force --sign - --detached "$pkg/files.sha256.signature" "$pkg/files.sha256"
  archive_again "$dir"
}
# Usage: archive_again DIR: its stage as it is now
archive_again() { (cd "$1/stage" && COPYFILE_DISABLE=1 tar -czf "$1/example-tool-darwin-arm64.tar.gz" example-tool); }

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

# The latest release of the installed commit, what runs a release install of it
# into $h, and what a repair spec asks of each run: stage, names, rearchive,
# releases, stamps, shapes, settled, previewed, mends and refuses. Each installer is
# a process of its own with its tools as functions, so the spec starts
# lib/in-shell.sh before this; $releasing is a file of those it calls beside them,
# and standing_in makes one with more. The spec sets sh, its installer; h, the HOME;
# and whole, the shapes of a whole install. Usage: install_core_release_setup
install_core_release_setup() {
  # The full archive with a helper, a second binary and an installed script that runs.
  full_archive "$rkt_tmp/full" one two
  stage="$rkt_tmp/full/stage/example-tool"
  for b in example-helper example-other; do cp "$stage/bin/example-tool" "$stage/bin/$b"; done
  printf '#!/bin/dash\n' >"$stage/skills/one/run.sh"
  chmod 755 "$stage/skills/one/run.sh"
  ln -s SKILL.md "$stage/skills/one/README.md"
  rearchive
  releasing="$rkt_tmp/releasing.sh"
  # Signed ad hoc, as its binaries are, and no copy of the app running.
  {
    printf '%s\n' "$folder_forms"
    rkt_text <<'EOF'
gh() {
  local rkt_f
  case "$1 $2" in
    "auth status") ;;
    "release view") echo v0.0.2 ;;
    "release download")
      while [ "$1" != --dir ]; do shift; done
      for rkt_f in example-tool-darwin-arm64.tar.gz example-tool-darwin-arm64.tar.gz.sha256; do cp "$rkt_tmp/full/$rkt_f" "$2/$rkt_f"; done ;;
    *) return 1 ;;
  esac
}
codesign() { echo "Signature=adhoc" >&2; }
ps() { :; }
awk() { :; }
EOF
  } >"$releasing"
  names=('RK_BINARIES="example-tool example-other"' 'RK_HELPERS="example-helper"' 'RK_INSTALLED_PATHS="skills lib/source.sh lib/never-staged.sh"')
}
# Usage: rearchive: the stage as it is now, as the latest release's archive
rearchive() {
  (cd "$rkt_tmp/full/stage" && COPYFILE_DISABLE=1 tar -czf "$rkt_tmp/full/example-tool-darwin-arm64.tar.gz" example-tool)
  (cd "$rkt_tmp/full" && shasum -a 256 example-tool-darwin-arm64.tar.gz >example-tool-darwin-arm64.tar.gz.sha256)
}
# Usage: releases INSTALL-SH [OPTION]...: a release run into $h
releases() {
  local script="$1"
  shift
  mkdir -p "$h"
  rkt_in_shell /bin/bash "$h" /usr/bin:/bin:/usr/sbin:/sbin "${stand_ins:-$releasing}" "$script" --no-register "$@"
}
stamps() { rkt_tool listed '%N %i %Fm %Lp' "$h"; }

# Builds signed with a stand-in release identity, ad hoc ones, and what installs
# them into $h under $shell, each a person's own way: takes, released, typed. Each
# installer is a process of its own with its tools as functions, so the spec starts
# lib/in-shell.sh before this; $signing is a file of the two it calls beside them,
# codesign and gh, whose latest release is the build $HOME/latest names. The spec
# sets h and shell. A build is its commit, whose archive and install.sh are in
# $builds/COMMIT. Usage: install_core_keeps_setup
install_core_keeps_setup() {
  builds="$rkt_tmp/builds"
  asset=example-tool-darwin-arm64.tar.gz
  signing="$rkt_tmp/signing.sh"
  mkdir -p "$builds"
  {
    printf '%s\nrkt_builds=%q rkt_asset=%q\n' "$folder_forms" "$builds" "$asset"
    rkt_text <<'EOF'
codesign() {
  local rkt_a
  for rkt_a in "$@"; do
    case "$rkt_a" in --extract-certificates=*) printf 'the stand-in certificate' >"${rkt_a#--extract-certificates=}0" ;; esac
  done
  case " $* " in *" -dv "*) echo "Authority=Example Release Signing" >&2 ;; esac
}
gh() {
  local rkt_f
  case "$1 $2" in
    "release view") echo v1.2.0 ;;
    "release download")
      while [ "$1" != --dir ]; do shift; done
      for rkt_f in "$rkt_asset" "$rkt_asset.sha256"; do cp "$rkt_builds/$(<"$HOME/latest")/$rkt_f" "$2/$rkt_f"; done ;;
  esac
}
EOF
  } >"$signing"
  stand_in_pin="$(printf 'the stand-in certificate' | shasum -a 1 | cut -d' ' -f1 | tr '[:lower:]' '[:upper:]')"
}
# COMMIT's build, its installer ending in a line of its own, so no two are the
# same file. Usage: build COMMIT [signed|dirty|adhoc] [LINE of install.app.sh]...
build() {
  local commit="$1" how="${2:-signed}" dir="$builds/$1" pkg="$builds/$1/stage/example-tool" b
  shift $(($# > 1 ? 2 : 1))
  mkdir -p "$pkg/bin"
  for b in example-tool ${RKT_ALSO_BUILDS:-}; do
    printf '#!/bin/dash\necho "%s %s"\n' "$commit" "$RANDOM$RANDOM" >"$pkg/bin/$b"
    chmod 755 "$pkg/bin/$b"
  done
  {
    printf '{\n  "version": "1.2.0",\n  "commit": "%s",\n  "dirty": %s,\n' "${commit%-*}" "$([ "$how" = dirty ] && echo true || echo false)"
    printf '  "built_at": "%s",\n' "$RANDOM$RANDOM$RANDOM"
    if [ "$how" = adhoc ]; then printf '  "signing": "adhoc"\n}\n'
    else printf '  "signing": "op",\n  "certificate_sha1": "%s"\n}\n' "$stand_in_pin"; fi
  } >"$pkg/manifest.json"
  (cd "$dir/stage" && COPYFILE_DISABLE=1 tar -czf "$dir/$asset" example-tool)
  (cd "$dir" && shasum -a 256 "$asset" >"$asset.sha256")
  assembled "$dir/install.sh" "$@"
  echo "# the installer of $commit" >>"$dir/install.sh"
}
# Usage: runs INSTALL-SH [OPTION]...: in the sandbox $h, under $shell, with what
# $stand_ins names, or $signing, in place of a tool.
runs() {
  mkdir -p "$h"
  rkt_in_shell "$shell" "$h" /usr/bin:/bin:/usr/sbin:/sbin "${stand_ins:-$signing}" "$@"
}
# Usage: takes COMMIT [OPTION]...: its own installer, --from its archive.
takes() {
  local commit="$1"
  shift
  runs "$builds/$commit/install.sh" --from "$builds/$commit/$asset" --no-register "$@"
}
# Usage: released COMMIT [OPTION]...: it is the latest release, installed as one.
released() {
  local commit="$1"
  shift
  mkdir -p "$h"
  echo "$commit" >"$h/latest"
  runs "$builds/$commit/install.sh" --no-register "$@"
}
# Usage: way_back FOLDER WHAT [ROOT]: the line, by folder and "1.2.0 (…)"'s words.
way_back() {
  local at="${3:-~/.example-tool}/packages/$1"
  printf 'To go back to 1.2.0 (%s), the app only and never its data: bash %s/install.sh --from %s/%s' "$2" "$at" "$at" "$asset"
}
# Runs the command of a way-back line in a shell of its own, as a person pastes it,
# `bash` there being $shell with what an install has here. Usage: pasted LINE
pasted() {
  printf '%s --no-register\n' "${1#*: }" >"$rkt_tmp/pasted.sh"
  printf 'bash() { rkt_in_shell_exec %q "$HOME" "$PATH" %q "$@"; }\n' "$shell" "${stand_ins:-$signing}" >"$rkt_tmp/pasting.sh"
  rkt_in_shell "$shell" "$h" /usr/bin:/bin:/usr/sbin:/sbin "$rkt_tmp/pasting.sh" "$rkt_tmp/pasted.sh"
}
# The same of the line the last output printed.
typed() {
  local line said=""
  while IFS= read -r line; do case "$line" in "To go back to "*) said="$line" ;; esac; done <"$rkt_tmp/out"
  pasted "$said"
}
# What the packages folder $kept holds, "NAME=COMMIT" words, a folder with no
# whole package of a build made here, and anything else there, by name alone.
packages() {
  local d f commit said=""
  for d in "$kept"/* "$kept"/.[!.]*; do
    [ -e "$d" ] || continue
    said="$said${said:+ }${d##*/}"
    for commit in "$builds"/*; do
      ! whole "$d" "${commit##*/}" || said="$said=${commit##*/}"
    done
  done
  echo "$said"
}
# Usage: whole FOLDER COMMIT: FOLDER holds all of that build, byte for byte.
whole() {
  cmp -s "$1/$asset" "$builds/$2/$asset" && cmp -s "$1/install.sh" "$builds/$2/install.sh" \
    && cmp -s "$1/$asset.sha256" "$builds/$2/$asset.sha256" && cmp -s "$1/manifest.json" "$builds/$2/stage/example-tool/manifest.json"
}
# Usage: holding WORDS: the packages kept are just those, and COMMIT is what is
# installed. holding "installed=b previous=a" b
holding() {
  local now
  now="$(packages)"
  [ "$now" = "$1" ] && cmp -s "$h/.example-tool/installed-manifest.json" "$builds/$2/stage/example-tool/manifest.json" \
    && cmp -s "$h/.example-tool/bin/example-tool" "$builds/$2/stage/example-tool/bin/example-tool" && return 0
  echo "        kept: $now; the last output:" >&2
  sed 's/^/        /' "$rkt_tmp/out" >&2
  return 1
}

# rkt_in_shell and rkt_in_shell_exec with no bash started: the script in a fork of
# this shell made like a new one (in-fork.sh), since an install apiece is hundreds
# of starts. For a spec that sources that, so its shell is the bash a case names.
# The installer's lock is answered without its perl too, but while $rkt_tmp/two
# is there: another install may hold it then.
# rkt_in_new_shell stays a bash started anew, for a case that signals the
# installer: MEASURED (/bin/bash 3.2), a fork of a shell with an EXIT trap never
# runs its own when a TERM ends it.
# Usage: install_core_forks, after install_core_keeps_setup
install_core_forks() {
  local rkt_def
  rkt_def="$(declare -f rkt_in_shell_exec)"
  eval "rkt_in_new_shell_exec ${rkt_def#rkt_in_shell_exec }"
  rkt_def="$(declare -f rkt_in_shell)"
  rkt_def="rkt_in_new_shell ${rkt_def#rkt_in_shell }"
  eval "${rkt_def//rkt_in_shell_exec/rkt_in_new_shell_exec}"
  rkt_fork_dir="" rkt_fork_own="$(cd -P "$rkt_tmp" && pwd -P)"
  mkfifo "$rkt_tmp/pid"
  exec 14<>"$rkt_tmp/pid"
  printf 'rkt_two=%q\n' "$rkt_tmp/two" >>"$signing"
  rkt_text >>"$signing" <<'EOF'
# Where no other holds it, what the real one answers on an open fd 9.
/usr/bin/perl() {
  if [ ! -e "$rkt_two" ] && [ "$*" = '-e open(my $d, "<&=", 9) or exit 2; exit(flock($d, 6) ? 0 : 1)' ]; then
    { : <&9; } 2>/dev/null
  else
    rkt_real /usr/bin/perl "$@"
  fi
}
EOF
  # What the fork runs once it is like a new shell: the stand-ins, then the script.
  # shellcheck disable=SC2329 # rkt_fork_as_new calls it
  rkt_installs() {
    # The one the file tools make files under.
    rkt_umask="$(builtin umask)"
    # shellcheck source=/dev/null
    [ -z "$1" ] || . "$1"
    rkt_script="$2"
    shift 2
    # shellcheck source=/dev/null
    . "$rkt_script" "$@"
  }
  # shellcheck disable=SC2329 # the specs call it
  rkt_in_shell_exec() {
    [ "$1" -ef "$BASH" ] || { echo "install_core_forks: $1 is not the bash forked" >&2; exit 70; }
    local rkt_home="$2" rkt_path="$3"
    shift 3
    rkt_fork_as_new "$PWD" -i HOME="$rkt_home" PATH="$rkt_tmp/own-rm:$rkt_path" TMPDIR="$rkt_tmp/tmp" LANG=en_US.UTF-8 \
      -- rkt_installs "$@"
    exit
  }
  # As in-shell.sh's, returning once every process the script started has ended,
  # by the end of a pipe they hold (17). rkt_self is the script's pid, which a
  # stop kills, read from a fifo since bash 3.2 can't name a fork's own.
  # shellcheck disable=SC2034,SC2329 # rkt_self is for a stand-in, and the specs call it
  rkt_in_shell() {
    rkt_status="$({
      (read -r rkt_self <&14; rkt_in_shell_exec "$@") >"$rkt_tmp/out" 2>&1 </dev/null &
      echo "$!" >&14
      ended=0
      wait "$!" 2>/dev/null || ended=$?
      echo "$ended"
    } 17>&1)"
    # One killed as it waited never took its mark back, and what it asked of the
    # file tools last is done once they answer this.
    : >|"$rkt_waiting"
    rkt_tool stat -f %Lp "$rkt_tmp" >/dev/null
  }
}

# Each path, what it is, its mode and what a link names, so nothing is left
# over and nothing is of another kind. Usage: shapes FOLDER
shapes() { rkt_tool listed '%N %HT %Lp %Y' "$1"; }
# Whether the last output holds LINE, a whole line, and how many name a repair.
# Usage: says_line LINE
says_line() {
  local line
  while IFS= read -r line; do [ "$line" != "$1" ] || return 0; done <"$rkt_tmp/out"
  return 1
}
repairs_said() {
  local line n=0
  while IFS= read -r line; do case "$line" in *"Repairs:"*) n=$((n + 1)) ;; esac; done <"$rkt_tmp/out"
  echo "$n"
}
# The next release run says up to date and moves nothing. Usage: settled INSTALL-SH
settled() {
  local before
  before="$(stamps)"
  releases "$1"
  test "$rkt_status" = 0 && rkt_says "example-tool is up to date: 0.0.2 (0123456789ac)" && rkt_not_says "Repairs:" \
    && test "$(stamps)" = "$before"
}
# Usage: previewed PATH SAID: a preview says "Repairs:   PATH (SAID)" and changes nothing.
previewed() {
  # shellcheck disable=SC2034 # read by the eval'd check below
  local before line="  Repairs:   $h/$1 ($2)"
  before="$(stamps)"
  releases "$sh" --preview
  rkt_check "$1 ($2): a preview says so, and changes nothing" \
    eval 'test "$rkt_status" = 0 && says_line "$line" && rkt_says "Preview only: nothing was changed." && test "$(stamps)" = "$before"'
}
# Usage: mends WHAT PATH SAID: with PATH broken already, a release run says
# "Repairs:   PATH (SAID)" once and leaves all as the first install did, and the
# next is up to date.
mends() {
  # shellcheck disable=SC2034 # read by the eval'd checks below
  local line="  Repairs:   $h/$2 ($3)"
  releases "$sh"
  rkt_check "$1: a release run says so in one line, and installs" \
    eval 'test "$rkt_status" = 0 && says_line "$line" && test "$(repairs_said)" = 1 \
      && rkt_says "example-tool 0.0.2 (0123456789ac) is installed."'
  rkt_check "$1: put back, and then up to date with nothing moved" eval 'test "$(shapes "$h")" = "$whole" && settled "$sh"'
}
# Usage: refuses WHAT PATH NAME [OPTION]...: an install refuses for the folder at
# PATH, in one line, having changed nothing.
refuses() {
  # shellcheck disable=SC2034 # read by the eval'd check below
  local what="$1" before line="install.sh: $h/$2 is a folder where $3 belongs. It may be yours, so it was left as it is and nothing was installed: move it away, then run the install again."
  shift 3
  before="$(stamps)"
  releases "$sh" "$@"
  rkt_check "$what, ${1:-a release run}: refused, nothing changed" \
    eval 'test "$rkt_status" = 1 && says_line "$line" && rkt_not_says "Installed " && test "$(stamps)" = "$before"'
}
