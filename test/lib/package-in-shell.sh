# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034 # app, out, fakebin and rkt_tmp are the spec's, rkt_status its to read
# The sample app's own bin/package, whole, with the tools it starts as functions
# of its shell (lib/in-shell.sh): a package then starts two programs, not a hundred,
# so a case about what bin/package decides can have one of its own. What only the
# tools can prove (a program's slices, libraries and signature, the archive, what
# git or make says) is a real package's: package-artifacts-system-spec's and
# package-build-paths-spec's, whose tools these follow.
#
# The app's build is one file standing in for sample-tool, no bundle: a line
# "program ARCH:MACOS...", its slices and the macOS each is built for, RKT_SLICES or
# what clang would make of RK_ARCHS and MACOSX_DEPLOYMENT_TARGET. otool, lipo and
# vtool answer from it, codesign signs by adding "signed ID FLAGS", and it loads the
# libraries RKT_LINKS names. The helper's build makes one of the same kind. The
# checkout has no changes unless RKT_CHANGED is set; make has nothing to say against
# a gate, and a gate passes unless RKT_GATE_FAILS names it. gh, swift and
# xcodebuild are the spec's own stand-ins, in $fakebin; with RKT_NO_GH set, this
# machine has no gh. codesign's calls and vtool's
# are in $rkt_tmp/logs. The archive is an empty file, what would be in it copied to
# $rkt_tmp/unpacked.
#
# A spec sources this after its app, $out and $fakebin are made.

if ! declare -F rkt_in_shell >/dev/null; then
  # shellcheck source=SCRIPTDIR/in-shell.sh
  . "$here/lib/in-shell.sh"
  rkt_in_shell_start
fi
mkdir -p "$rkt_tmp/tmp" "$rkt_tmp/stand-in"
: >"$rkt_tmp/stand-in/sample-tool"
chmod 755 "$rkt_tmp/stand-in/sample-tool"

# The commit APP's checkout is on, read from its ref, and asked of git only
# where the ref isn't a file of its own. Usage: rkt_app_head APP
rkt_app_head() {
  local rkt_held=""
  [ ! -f "$1/.git/HEAD" ] || IFS= read -r rkt_held <"$1/.git/HEAD"
  case "$rkt_held" in
    "ref: "*) if [ -f "$1/.git/${rkt_held#ref: }" ]; then IFS= read -r rkt_held <"$1/.git/${rkt_held#ref: }"; else rkt_held=""; fi ;;
  esac
  [ -n "$rkt_held" ] || rkt_held="$(git -C "$1" rev-parse HEAD)"
  printf '%s\n' "$rkt_held"
}

rkt_package_tools="$rkt_tmp/package-tools.sh"
IFS= read -r -d '' rkt_text <<'EOF' || true
# The shared functions by another name, for the forms these leave to them.
for rkt_name in tool cp tr cut sed; do
  rkt_from="$rkt_name"
  [ "$rkt_name" != tool ] || rkt_from=rkt_tool
  rkt_line="$(declare -f "$rkt_from")"
  eval "rkt_shared_$rkt_name() ${rkt_line#*$'\n'}"
done
# One at a time may ask the file tools, and bin/package's jobs run beside it: the
# helper's has file tools of its own, started by the first thing its own shell
# asks, and the app's job, or one inside the helper's, has the real ones.
rkt_job_tools=""
rkt_tool() {
  case " ${FUNCNAME[*]} " in
    *" rk_sbs_run "*" rk_sbs_run "*) rkt_real "$@"; return ;;
    *" rkp_update_job "*) ;;
    *" rk_sbs_run "*) rkt_real "$@"; return ;;
    *) rkt_shared_tool "$@"; return ;;
  esac
  if [ -z "$rkt_job_tools" ] && [ "$BASH_SUBSHELL" = 2 ]; then
    # The first helper job of the spec makes their fifos, so a spec that builds no helper starts no mkfifo.
    [ -p "$rkt_tmp/job-asked" ] || command mkfifo "$rkt_tmp/job-asked" "$rkt_tmp/job-said"
    command /usr/bin/perl "$rkt_file_tools" "$rkt_tmp" <"$rkt_tmp/job-asked" >"$rkt_tmp/job-said" &
    exec 13>"$rkt_tmp/job-asked" 14<"$rkt_tmp/job-said"
    rkt_job_tools=started
  fi
  # With a mark of its own too: whether one waits says nothing of the other's tools.
  if [ -n "$rkt_job_tools" ]; then rkt_waiting="$rkt_tmp/job-waiting" rkt_shared_tool "$@" 18>&13 19<&14; else rkt_real "$@"; fi
}
for rkt_name in gh swift xcodebuild; do
  [ ! -f "$rkt_fakebin/$rkt_name" ] || eval "$rkt_name() ( . \"\$rkt_fakebin/$rkt_name\" \"\$@\" )"
done
[ -z "${RKT_NO_GH:-}" ] || { unset -f gh; PATH="${PATH//"$rkt_fakebin:"/}"; }

git() {
  case "$*" in
    "rev-parse HEAD") echo "$rkt_commit" ;;
    "rev-parse --short=12 $rkt_commit") echo "${rkt_commit:0:12}" ;;
    *" rev-parse HEAD^{commit} HEAD^{tree}") printf '%s\n' "$rkt_commit" "$rkt_commit" ;;
    *"status --porcelain --untracked-files=normal") [ -z "${RKT_CHANGED:-}" ] || echo "?? untracked" ;;
    *) rkt_real git "$@" ;;
  esac
}
make() {
  case "$*" in
    *" releasekit-gate-why") : >"$RK_GATE_WHY" ;;
    "--no-print-directory "*) [ "$2" != "${RKT_GATE_FAILS:-}" ] ;;
    *) rkt_real make "$@" ;;
  esac
}
# gh asked with no token of this environment's; and install.app.sh read with nothing
# of this shell's settings or functions, as a shell of its own reads it.
env() (
  case "${*:1:5}" in
    "-u GH_TOKEN -u GITHUB_TOKEN gh") unset -v GH_TOKEN GITHUB_TOKEN; shift 4; "$@"; exit ;;
    "-i HOME="*" PATH="*" bash -c") ;;
    *) rkt_real env "$@"; exit ;;
  esac
  unset -v $(compgen -v RK)
  unset -f $(compgen -A function rk_)
  export HOME="${2#HOME=}" PATH="${3#PATH=}"
  rkt_line="$6"
  shift 7
  eval "$rkt_line"
)
sw_vers() {
  case "$*" in
    -productVersion) echo "$rkt_macos" ;;
    "") printf '%s\n' "ProductVersion: $rkt_macos" "BuildVersion: 1A1" ;;
    *) rkt_real sw_vers "$@" ;;
  esac
}
realpath() { printf '%s\n' "$@"; }
xcode-select() { echo /stand-in/Developer; }

# A file's ARCH:MACOS words, in rkt_held. Usage: rkt_slices FILE
rkt_slices() {
  local rkt_kind=""
  rkt_held=""
  read -r rkt_kind rkt_held <"$1" || true
  [ "$rkt_kind" = program ]
}
# What the app's rk_build makes and prints.
rkt_stand_in_build() {
  local rkt_arch rkt_made="${RKT_SLICES:-}"
  if [ -z "$rkt_made" ]; then
    for rkt_arch in ${RK_ARCHS:-arm64}; do rkt_made="$rkt_made${rkt_made:+ }$rkt_arch:${MACOSX_DEPLOYMENT_TARGET:-this-machine}"; done
  fi
  echo "program $rkt_made" >"$rkt_tmp/stand-in/sample-tool"
  echo "$rkt_tmp/stand-in/sample-tool"
}
# The stand-in swift compiles the helper through this.
xcrun() {
  case "$*" in
    "--show-sdk-path") echo /stand-in/sdk ;;
    "--show-sdk-build-version") echo 1A1 ;;
    "clang -target "*"-apple-macosx"*" -x c -o "*" -")
      echo "program ${3%%-*}:${3##*macosx}" >"$7"
      chmod +x "$7" ;;
    *) rkt_real xcrun "$@" ;;
  esac
}
lipo() {
  local rkt_s rkt_all="" rkt_to rkt_said=""
  case "$*" in
    "-archs "*)
      rkt_slices "$2" || return 1
      for rkt_s in $rkt_held; do rkt_said="$rkt_said${rkt_said:+ }${rkt_s%%:*}"; done
      echo "$rkt_said" ;;
    *" -verify_arch "*)
      rkt_slices "$1" || return 1
      case " $rkt_held" in *" $3:"*) ;; *) return 1 ;; esac ;;
    "-create -output "*)
      rkt_to="$3"
      shift 3
      for rkt_s in "$@"; do
        rkt_slices "$rkt_s" || return 1
        rkt_all="$rkt_all $rkt_held"
      done
      echo "program$rkt_all" >"$rkt_to"
      chmod +x "$rkt_to" ;;
    *) rkt_real lipo "$@" ;;
  esac
}
otool() {
  local rkt_s
  case "$*" in
    "-arch all -L "*)
      echo "$4:"
      for rkt_s in ${RKT_LINKS:-}; do printf '\t%s (compatibility version 0.0.0)\n' "$rkt_s"; done ;;
    "-l "*)
      rkt_slices "$2" || return 1
      for rkt_s in $rkt_held; do echo "    minos ${rkt_s#*:}"; done ;;
    *) rkt_real otool "$@" ;;
  esac
}
vtool() {
  local rkt_s
  echo "$*" >>"$RKT_LOGS/vtool"
  rkt_slices "$4" || return 1
  for rkt_s in $rkt_held; do
    [ "${rkt_s%%:*}" != "$2" ] || printf '%s\n' "      cmd LC_BUILD_VERSION" " platform MACOS" "    minos ${rkt_s#*:}"
  done
}
codesign() {
  local rkt_id="" rkt_path="${!#}" rkt_flags="adhoc" rkt_l
  printf '%s\n' "$*" >>"$RKT_LOGS/codesign"
  case " $* " in
    *" --sign - "*)
      while [ $# -gt 0 ]; do
        case "$1" in --identifier) rkt_id="$2" ;; --options) rkt_flags="adhoc,$2" ;; esac
        shift
      done
      echo "signed $rkt_id $rkt_flags" >>"$rkt_path"
      return ;;
  esac
  while read -r rkt_l; do case "$rkt_l" in "signed "*) rkt_id="${rkt_l#signed }" ;; esac; done <"$rkt_path"
  [ -n "$rkt_id" ] || { echo "$rkt_path: code object is not signed at all" >&2; return 1; }
  case " $* " in
    *" --verify "*) ;;
    *" -dv "*) printf '%s\n' "Executable=$rkt_path" "Identifier=${rkt_id% *}" "CodeDirectory v=20400 size=1 flags=0x2(${rkt_id##* }) hashes=1" "Signature=adhoc" >&2 ;;
    *) rkt_real codesign "$@" ;;
  esac
}
# Takes the folders a program was built in out of it: a stand-in's has none. The perl
# by which side-by-side.sh stops a job is the real one.
/usr/bin/perl() { case "$*" in *signal_group*) command /usr/bin/perl "$@" ;; esac; }
/usr/bin/tar() {
  local rkt_word rkt_to=""
  for rkt_word in "$@"; do
    [ "$rkt_to" != next ] || rkt_to="$rkt_word"
    [ "$rkt_word" != -czf ] || rkt_to=next
  done
  while [ "$1" != -C ]; do shift; done
  : >"$rkt_to"
  mkdir -p "$rkt_tmp/unpacked"
  cp -R "$2/$3" "$rkt_tmp/unpacked/$3"
}
du() { printf '4.0K\t%s\n' "${!#}"; }
# clean-env, in front of the helper's build, by the path bin/package gives it.
rkt_line="$rkt_app/vendor/ReleaseKit/scripts/../bin/clean-env"
case "$rkt_line" in *[!A-Za-z0-9._/+-]*) echo "package-in-shell.sh: can't stand in for clean-env at a path with such a character: $rkt_line" >&2; exit 70 ;; *) eval "$rkt_line() { \"\$@\"; }" ;; esac

cp() {
  [ "$1" != -p ] || shift
  rkt_shared_cp "$@"
}
date() {
  case "$*" in
    "-u +%Y-%m-%dT%H:%M:%SZ") echo 2001-02-03T04:05:06Z ;;
    +%s) echo $((981173106 + SECONDS)) ;;
    *) rkt_tool date "$@" ;;
  esac
}
dirname() {
  case "$#$1" in
    1?*/*[!/]) printf '%s\n' "${1%/*}" ;;
    *) rkt_real dirname "$@" ;;
  esac
}
cat() {
  local rkt_l
  if [ $# != 1 ] || [ ! -f "$1" ]; then rkt_real cat "$@"; return; fi
  while IFS= read -r rkt_l; do printf '%s\n' "$rkt_l"; done <"$1"
  printf '%s' "$rkt_l"
}
tr() {
  local rkt_t=""
  case "$*" in
    "-d [:space:]" | "-d  ")
      IFS= read -r -d '' rkt_t || true
      if [ "$2" = " " ]; then printf '%s' "${rkt_t// /}"; else printf '%s' "${rkt_t//[[:space:]]/}"; fi ;;
    *) rkt_shared_tr "$@" ;;
  esac
}
cut() {
  local rkt_l
  case "$*" in
    -f1) while IFS= read -r rkt_l; do printf '%s\n' "${rkt_l%%$'\t'*}"; done ;;
    "-c 1-16") while IFS= read -r rkt_l; do printf '%s\n' "${rkt_l:0:16}"; done ;;
    *) rkt_shared_cut "$@" ;;
  esac
}
grep() {
  local rkt_l rkt_any=1
  case "$*" in
    "-v replacing existing signature")
      while IFS= read -r rkt_l; do
        case "$rkt_l" in *"$2"*) ;; *) printf '%s\n' "$rkt_l"; rkt_any=0 ;; esac
      done
      return "$rkt_any" ;;
    "-q unable to spawn process.*MetalToolchain "*)
      while IFS= read -r rkt_l; do
        case "$rkt_l" in *"unable to spawn process"*MetalToolchain*) return 0 ;; esac
      done <"$3"
      return 1 ;;
    *) rkt_real grep "$@" ;;
  esac
}
sed() {
  local rkt_l
  case "$*" in
    "/'rk_sbs_interrupt [A-Z]*'/d")
      while IFS= read -r rkt_l; do
        case "$rkt_l" in *"'rk_sbs_interrupt "*) ;; *) printf '%s\n' "$rkt_l" ;; esac
      done ;;
    "s/,/, /g") while IFS= read -r rkt_l; do printf '%s\n' "${rkt_l//,/, }"; done ;;
    *) rkt_shared_sed "$@" ;;
  esac
}
EOF
{
  printf 'rkt_app=%q rkt_fakebin=%q rkt_commit=%q rkt_file_tools=%q\n' "$(cd "$app" && pwd)" "$fakebin" \
    "$(rkt_app_head "$app")" "$rkt_root/test/fixtures/in-shell/file-tools.pl"
  printf '%s' "$rkt_text"
} >"$rkt_package_tools"

# bin/package so, with --local --sign adhoc --out unless OPTIONs say otherwise,
# under this bash, given this spec's exported RK_ and RKT_ settings and ENV, each
# NAME=VALUE. What it says is in $rkt_tmp/out; sets rkt_status.
# package_over does the same with what an earlier one left in $out.
# Usage: package_in_shell [ENV]... [-- OPTION...]
package_over() { local rkt_keep_out=1; package_in_shell "$@"; }
package_in_shell() {
  local rkt_name rkt_options=(--local --sign adhoc --out "$out")
  {
    for rkt_name in $(compgen -e); do
      case "$rkt_name" in RK_* | RKT_*) printf 'export %s=%q\n' "$rkt_name" "${!rkt_name}" ;; esac
    done
    while [ $# -gt 0 ] && [ "$1" != -- ]; do
      printf 'export %s=%q\n' "${1%%=*}" "${1#*=}"
      shift
    done
    # From its own folder, which is where it takes itself to be by a bare $0.
    printf '. %q\ncd %q\n' "$rkt_package_tools" "$app/bin"
  } >"$rkt_tmp/case.sh"
  [ $# -eq 0 ] || { shift; rkt_options=("$@"); }
  : >"$RKT_HOOKS"
  : >"$rkt_tmp/logs/codesign"
  : >"$rkt_tmp/logs/vtool"
  # A helper's job stopped as it waited never took its mark back.
  : >"$rkt_tmp/job-waiting"
  [ -n "${rkt_keep_out:-}" ] || rm -rf "${out:?}"
  rm -rf "${rkt_tmp:?}/unpacked"
  rkt_in_shell "$BASH" "$HOME" "$PATH" "$rkt_tmp/case.sh" "$app/bin/package" "${rkt_options[@]}"
}
# Usage: log_has LOG TEXT: whether that one of $rkt_tmp/logs holds TEXT anywhere.
log_has() { [[ "$(<"$rkt_tmp/logs/$1")" == *"$2"* ]]; }
# Whether codesign was asked to sign anything.
signed_any() { log_has codesign --sign; }
# Usage: built_for FILE: a stand-in program's slices, "ARCH:MACOS" words.
built_for() {
  local kind slices
  read -r kind slices <"$1" && [ "$kind" = program ] && echo "$slices"
}
# Usage: signed_as FILE: the identifier a stand-in program was last signed as.
signed_as() {
  local kind id as=""
  while read -r kind id _; do [ "$kind" != signed ] || as="$id"; done <"$1"
  echo "$as"
}

# From here on each package_in_shell runs in a fork of the spec's own shell, the
# latest bash, made like a new one and given the same (lib/in-fork.sh, sourced
# and rkt_in_fork_start called before), rather than a bash started for it.
# Usage: rkt_package_forks
rkt_package_forks() {
  rkt_case=0
  # Usage: rkt_in_shell SHELL HOME PATH STAND-INS SCRIPT [ARG]...
  # shellcheck disable=SC2329 # called by package_in_shell
  rkt_in_shell() {
    local rkt_home="$2" rkt_path="$3"
    shift 3
    rkt_case=$((rkt_case + 1))
    rkt_fork "$app" -i HOME="$rkt_home" PATH="$rkt_tmp/own-rm:$rkt_path" TMPDIR="$rkt_tmp/tmp" LANG=en_US.UTF-8 \
      GIT_CONFIG_NOSYSTEM=1 -- rkt_forked "$@"
  }
}
# Usage: rkt_forked STAND-INS SCRIPT [ARG]...
rkt_forked() {
  # A fork's $$ is the spec's, so each package has seconds of its own: bin/package
  # names its run by the two, and no two runs may share a name.
  SECONDS=$((rkt_case * 3600))
  # $0 as that bash would have it, by which bin/package finds its app.
  BASH_ARGV0=bash
  [ "$0" = bash ] || { echo "package-in-shell.sh: a fork needs bash 5, which can set \$0" >&2; exit 70; }
  # shellcheck source=/dev/null
  . "$1"
  rkt_script="$2"
  shift 2
  # shellcheck source=/dev/null
  . "$rkt_script" "$@"
}
