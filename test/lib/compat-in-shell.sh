# shellcheck shell=bash
# shellcheck disable=SC2154 # here, rkt_tmp and fakebin are the spec's
# The compat specs' packagings: a whole bin/package with its tools as functions
# (lib/package-in-shell.sh), the app's own rk_build and its bundle among them,
# signed by identity through the stand-in op and security. The goldens hold what
# it says; what real tools make of an app is compat-package-spec's.
#
# A spec sources this after compat-setup.sh, with out set.

# shellcheck source=SCRIPTDIR/package-in-shell.sh
. "$here/lib/package-in-shell.sh"
mkfifo "$rkt_tmp/started"

# In a subshell: the sandbox's guard must go on asking the real security.
(
  # shellcheck source=SCRIPTDIR/in-fork.sh
  . "$here/lib/in-fork.sh"
  rkt_fork_fakes "$fakebin"
  declare -f op security
) >>"$rkt_package_tools"

cat >>"$rkt_package_tools" <<'EOF'

# op is there only where PATH has one, and signing calls security by its path.
type -P op >/dev/null || unset -f op
eval "$(type -P security)() { security \"\$@\"; }"

# Run with -c, as this is, bash says "Done" of a job that ends while the runner
# starts the next, which a script run from its file never does. So no stand-in
# job ends until the runner, all of them started, first asks after one.
exec 11<>"$rkt_tmp/started"
rkt_told=""
kill() {
  [ -n "$rkt_told" ] || { printf '\n\n\n' >&11; rkt_told=1; }
  builtin kill "$@"
}
rkt_job_waits() { read -r -t 600 _ <&11; }
for rkt_name in make swift xcrun; do
  rkt_line="$(declare -f "$rkt_name")"
  eval "rkt_shared_$rkt_name() ${rkt_line#*$'\n'}"
done
make() {
  case "$*" in
    *releasekit-gate-why) ;;
    "--no-print-directory "*) rkt_job_waits ;;
  esac
  rkt_shared_make "$@"
}
swift() {
  case " ${FUNCNAME[*]} " in *" rkp_update_key "*) rkt_job_waits ;; esac
  rkt_shared_swift "$@"
}

# The app's own rk_build, its clang the one below.
rkt_stand_in_build() { rkt_job_waits; rkt_sample_rk_build; }
# A program is the first bytes of a Mach-O file, which the core looks for in a
# bundle, then its slices.
xcrun() {
  local rkt_to="" rkt_made=""
  case "${1:-}" in
    clang)
      while [ $# -gt 0 ]; do
        case "$1" in
          -arch) rkt_made="$rkt_made${rkt_made:+ }$2:$MACOSX_DEPLOYMENT_TARGET"; shift ;;
          -target) rkt_made="${2%%-*}:${2##*macosx}"; shift ;;
          -o) rkt_to="$2"; shift ;;
        esac
        shift
      done
      printf '\xcf\xfa\xed\xfe\nprogram %s\n' "$rkt_made" >"$rkt_to"
      chmod +x "$rkt_to" ;;
    nm) ;;
    *) rkt_shared_xcrun "$@" ;;
  esac
}
rkt_slices() {
  local rkt_kind=""
  rkt_held=""
  {
    read -r rkt_kind rkt_held
    [ "$rkt_kind" = program ] || read -r rkt_kind rkt_held
  } <"$1" || true
  [ "$rkt_kind" = program ]
}

# A bundle's checksum pipes one shasum into another, and the file tools answer
# one caller at a time.
shasum() {
  local rkt_l
  if [ $# != 2 ]; then rkt_tool shasum "$@"; return; fi
  while IFS= read -r rkt_l; do :; done
  printf '%064d  -\n' 0
}

# A signature is a line of the file signed, a bundle's in a file of its own:
# its identifier, its options, its entitlements' file and who signed.
codesign() {
  local rkt_path="${!#}" rkt_id="" rkt_options="" rkt_entitled="" rkt_by="" rkt_at rkt_l rkt_held=""
  rkt_at="$rkt_path"
  [ ! -d "$rkt_path" ] || rkt_at="$rkt_path/Contents/stand-in-signature"
  case " $* " in
    *" --sign "*)
      while [ $# -gt 1 ]; do
        case "$1" in
          --identifier) rkt_id="$2"; shift ;;
          --options) rkt_options="$2"; shift ;;
          --entitlements) rkt_entitled="$2"; shift ;;
          --sign) rkt_by="$2"; shift ;;
        esac
        shift
      done
      [ -n "$rkt_id" ] || rkt_id="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$rkt_path/Contents/Info.plist")"
      printf 'signed|%s|%s|%s|%s\n' "$rkt_id" "${rkt_options:-none}" "$rkt_entitled" "$rkt_by" >>"$rkt_at"
      # As the real one says of what clang signed, which signing leaves out.
      echo "$rkt_path: replacing existing signature" >&2
      return ;;
  esac
  if [ -f "$rkt_at" ]; then
    while IFS= read -r rkt_l; do case "$rkt_l" in "signed|"*) rkt_held="$rkt_l" ;; esac; done <"$rkt_at"
  fi
  [ -n "$rkt_held" ] || { echo "$rkt_path: code object is not signed at all" >&2; return 1; }
  IFS='|' read -r _ rkt_id rkt_options rkt_entitled rkt_by <<<"$rkt_held"
  case " $* " in
    *" --verify "*) ;;
    *" -dv "*)
      printf '%s\n' "Executable=$rkt_path" "Identifier=$rkt_id" "CodeDirectory v=20400 size=1 flags=0x0($rkt_options) hashes=1" >&2
      [ "$rkt_by" = - ] || echo "Authority=$RKT_IDENTITY" >&2 ;;
    *" --entitlements "*) [ -z "$rkt_entitled" ] || printf '%s\n' "$(<"$rkt_entitled")" ;;
    *) echo "no stand-in answer for: codesign $*" >&2; return 99 ;;
  esac
}
EOF
