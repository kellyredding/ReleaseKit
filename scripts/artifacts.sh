# shellcheck shell=bash
# shellcheck disable=SC2154 # the app's settings, set before this is sourced
# What signing reads of an app's artifacts while it is still shell: sign.sh alone
# sources this, after settings.sh. What packaging and a release look at is
# ReleaseKit's own program's (Sources/ReleaseTools/Artifacts). An artifact is a
# bare binary, staged in the archive folder's bin/, or a .app bundle, staged at
# the archive folder's top.

rk_is_bundle() { [[ -d "$1" && ! -L "$1" && "$1" == *.app ]]; }

# Whether FILE is Mach-O, thin or universal, by its first four bytes in the
# file's order, the six update-forward.sh's rk_update_forward_runnable takes
# (which says why): thin cffaedfe, cefaedfe, feedfacf and feedface; universal
# cafebabe and cafebabf, always big-endian on disk. Read in bash, with no
# process: in the C locale -n counts bytes, and -d '' stops at a NUL, which
# bash 5 would otherwise drop, so a short file or one with a NUL in its first
# four bytes never matches, as with od. Returns 2, saying so, for one that can't
# be opened, which may be a program: a caller passes over only a 1.
rk_is_macho() {
  local LC_ALL=C magic="" opened=""
  [[ -f "$1" && ! -L "$1" ]] || return 1
  { opened=1; IFS= read -r -n 4 -d '' magic || true; } 2>/dev/null <"$1" || true
  [[ -n "$opened" ]] || { printf "%s can't be read, so whether it is a program isn't known\n" "$1" >&2; return 2; }
  case "$magic" in
    $'\xcf\xfa\xed\xfe'|$'\xce\xfa\xed\xfe'|$'\xfe\xed\xfa\xcf'|$'\xfe\xed\xfa\xce') return 0 ;;
    $'\xca\xfe\xba\xbe'|$'\xca\xfe\xba\xbf') return 0 ;;
  esac
  return 1
}

# A key's value in a property list, or nothing. Usage: rk_plist_value PLIST KEY
rk_plist_value() { /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true; }

# TEXT's lines but its empty ones, into the array rk_listed, by bash alone.
# Never a `<<<`: MEASURED (/bin/bash 3.2), one with no file to open for it says
# so and skips its loop, and set -e goes on. Usage: rk_list_lines TEXT
rk_list_lines() {
  local IFS=$'\n' globs=true
  [[ $- != *f* ]] || globs=false
  set -f
  # shellcheck disable=SC2206 # split at its line breaks
  rk_listed=($1)
  if $globs; then set +f; fi
}

# The same for a list that ends by the line ".", as each function here that lists a
# bundle prints once it has listed everything: 1 without it. Its status alone won't
# do: MEASURED (bash 3.2 and 5.3), a $( ) bash has no pipe to open for is empty with
# status 0, as if there were nothing to list. Usage: rk_list_whole TEXT
rk_list_whole() {
  [[ $'\n'"$1" == *$'\n.' ]] || return 1
  rk_list_lines "${1%.}"
}

# Every Mach-O file inside BUNDLE, its main executable too, one a line, then ".".
# Fails when it can't look at all of it, as rk_bundle_code does, whatever it has
# printed: a caller takes the list whole (rk_list_whole) before it acts on any of it.
rk_bundle_macho() (
  set -o pipefail
  if [[ -d "$1/Contents" ]]; then
    { find "$1/Contents" -type f -print0 && printf '.\0'; } | rk_macho_among || exit 1
  fi
  echo .
)
# The Mach-O files among the paths it reads, each ended by a NUL, one a line; 1 when it
# can't tell of one, or the last path isn't ".". Every path is read before any file is
# opened: MEASURED (bash 3.2), with no file left to keep its input in, a loop goes on
# reading the file rk_is_macho opened, whose own text may hold a "." that ends the list.
# Nor is "." alone a list: an app holds a file at least, and a find with no file left to
# open says nothing and passes. Usage: rk_macho_among <PATHS
rk_macho_among() {
  local path status whole=false paths=()
  while IFS= read -r -d '' path; do
    if [[ "$path" == . ]]; then whole=true; break; fi
    paths+=("$path")
  done
  $whole && (( ${#paths[@]} > 0 )) || return 1
  for path in "${paths[@]}"; do
    status=0
    rk_is_macho "$path" || status=$?
    case "$status" in
      0) printf '%s\n' "$path" || return 1 ;;
      1) ;;
      *) return 1 ;;
    esac
  done
}

# The code nested in BUNDLE, deepest first, so each piece is signed before
# whatever holds it: every Mach-O file but the bundle's own main executable,
# and every nested bundle that holds code, then ".". Usage: rk_bundle_code BUNDLE
rk_bundle_code() (
  set -o pipefail
  bundle="$1" main="" code=""
  [[ -d "$bundle/Contents" ]] || { echo .; exit 0; }
  exe="$(rk_plist_value "$bundle/Contents/Info.plist" CFBundleExecutable)"
  [[ -z "$exe" ]] || main="$bundle/Contents/MacOS/$exe"
  programs="$(rk_bundle_macho "$bundle")" || exit 1
  folders="$(find "$bundle/Contents" -mindepth 1 -type d \( -name '*.app' -o -name '*.framework' \
               -o -name '*.xpc' -o -name '*.appex' -o -name '*.bundle' -o -name '*.plugin' \
               -o -name '*.systemextension' \) -print && echo .)" || exit 1
  rk_list_whole "$programs" || exit 1
  for path in ${rk_listed[@]+"${rk_listed[@]}"}; do
    [[ "$path" == "$main" ]] || code+="$path"$'\n'
  done
  rk_list_whole "$folders" || exit 1
  for path in ${rk_listed[@]+"${rk_listed[@]}"}; do
    [[ $'\n'"$programs" != *$'\n'"$path"/* ]] || code+="$path"$'\n'
  done
  printf '%s' "$code" | awk -F/ '{ print NF "\t" $0 }' | LC_ALL=C sort -t $'\t' -k1,1nr -k2 | cut -f2- || exit 1
  echo .
)

# Whether the app's hardened_runtime setting asks for it on KIND, binary or
# bundle (a bundle's nested code goes with its bundle): from the releasekit.conf
# at the root rk_settings_app_root finds, RK_ROOT, else the app this copy is
# vendored into, so a vendored sign.sh run without RK_ROOT signs and verifies
# as bin/package does. Ends the shell when it can't be read: "no" would sign without
# the runtime, and the check after it, losing the same answer, would pass that.
rk_runtime_wanted() {
  local root="${RK_ROOT:-}"
  if [[ -n "$root" ]] || { rk_ask rk_settings_app_root && root="$rk_answer"; }; then
    rk_ask rk_setting hardened_runtime "$root" || true
  fi
  case "$rk_answer" in
    all) return 0 ;;
    bundles) [[ "$1" == bundle ]] ;;
    none) return 1 ;;
    *) echo "${0##*/}: the app's hardened_runtime setting couldn't be read, so nothing more was signed or checked" >&2; exit 1 ;;
  esac
}

# The identifier PATH is signed as: a bundle's own CFBundleIdentifier (a
# framework's is under Resources), a file's RK_BINARY_ID_PREFIX.<its name>.
# Usage: rk_code_identifier PATH
rk_code_identifier() {
  local plist
  if [[ -d "$1" ]]; then
    for plist in "$1/Contents/Info.plist" "$1/Resources/Info.plist"; do
      if [[ -f "$plist" ]]; then rk_plist_value "$plist" CFBundleIdentifier; return 0; fi
    done
  else
    printf '%s.%s' "$RK_BINARY_ID_PREFIX" "${1##*/}"
  fi
}

# Returns 2, saying why, unless every RK_ENTITLEMENTS word is IDENTIFIER=PLIST,
# the plist a property list. A relative PLIST is under the app's root
# (rk_settings_app_path: RK_ROOT, else the app this copy is vendored into).
# Usage: rk_entitlements_check WHO
rk_entitlements_check() {
  local who="$1" word file
  for word in ${RK_ENTITLEMENTS:-}; do
    if [[ ! "$word" =~ ^[^=/]+=.+$ ]]; then
      echo "$who: RK_ENTITLEMENTS takes IDENTIFIER=PLIST words, not '$word'" >&2
      return 2
    fi
    file="$(rk_entitlements_path "${word#*=}")"
    plutil -lint -s "$file" >/dev/null 2>&1 \
      || { echo "$who: RK_ENTITLEMENTS gives ${word%%=*} $file, which is no property list" >&2; return 2; }
  done
}
rk_entitlements_path() { rk_settings_app_path "$1"; }

# The entitlements file RK_ENTITLEMENTS gives IDENTIFIER, or nothing.
# Usage: rk_entitlements_for IDENTIFIER
rk_entitlements_for() {
  local word
  for word in ${RK_ENTITLEMENTS:-}; do
    if [[ "${word%%=*}" == "$1" ]]; then rk_entitlements_path "${word#*=}"; return 0; fi
  done
}

# The same for what is at PATH, signed as IDENTIFIER (its own when that is empty), into
# rk_answer; ends the shell when it can't be told, as code signed without its
# entitlements still verifies. Usage: rk_entitlements_of PATH IDENTIFIER
rk_entitlements_of() {
  local id="$2"
  rk_answer=""
  [[ -n "${RK_ENTITLEMENTS:-}" ]] || return 0
  if [[ -n "$id" ]] || { rk_ask rk_code_identifier "$1" && id="$rk_answer"; }; then
    if rk_ask rk_entitlements_for "$id"; then return 0; fi
  fi
  echo "${0##*/}: the entitlements RK_ENTITLEMENTS gives ${1##*/} couldn't be read, so nothing more was signed or checked" >&2
  exit 1
}
