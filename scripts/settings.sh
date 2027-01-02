# shellcheck shell=bash
# The app's choices (releasekit.conf) and what its install.app.sh shares with its
# scripts, for the scripts that are still shell: each function here asks
# ReleaseKit's own program, which decides (Sources/ReleaseTools/Settings), and goes
# with the last script that calls it. README.md, "Settings and hooks", lists each.

# shellcheck source=SCRIPTDIR/program.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/program.sh"

# The app's name in words, the same in every core and every file another app
# installs (an approval source's lines): RK_DISPLAY_NAME, else RK_TOOL, else
# "this app". Usage: rk_app_name
rk_app_name() { printf '%s' "${RK_DISPLAY_NAME:-${RK_TOOL:-this app}}"; }

# What COMMAND prints, into rk_answer as $( ) gives it; 1, and no answer, when it
# fails or can't be asked. A $( ) alone won't do where an empty answer lets something
# by: MEASURED (bash 3.2 and 5.3), one bash has no pipe to open for is empty, with
# status 0. Never for a hook, as set -e is off in COMMAND. Usage: rk_ask COMMAND ARGUMENT...
rk_ask() {
  rk_answer="$("$@" && echo .)" && [[ "$rk_answer" == *. ]] || { rk_answer=""; return 1; }
  rk_answer="${rk_answer%.}"
  while [[ "$rk_answer" == *$'\n' ]]; do rk_answer="${rk_answer%$'\n'}"; done
}

# Each word the program answers, into rk_told; its status, having said why, when it
# refuses. Usage: rk_settings_ask WORD...
rk_settings_ask() {
  local rkst_word rkst_last=""
  rk_told=()
  while IFS= read -r -d '' rkst_word; do rk_told+=("$rkst_word"); done \
    < <(rk_program_ask settings "$@" && printf 'end\0' || printf '%s\0' "$?")
  (( ${#rk_told[@]} > 0 )) || return 2
  rkst_last="${rk_told[${#rk_told[@]}-1]}"
  unset "rk_told[${#rk_told[@]}-1]"
  [[ "$rkst_last" == end ]] || return "$rkst_last"
}

# The git hooks an app's .githooks/ holds (git_hooks=kit), on one line.
rk_git_hooks() { echo "pre-commit commit-msg pre-merge-commit pre-push"; }

# Each setting's name, one a line.
rk_settings_known() { printf '%s\n' installer wrapped hardened_runtime fetch local_sign git_hooks main_commits; }

# The architectures RK_ARCHS lists (default arm64) as people know them, joined
# with "or"; 2, saying so, for a word that isn't arm64 or x86_64.
# Usage: rk_archs_named WHO
rk_archs_named() { rk_settings_ask archs "$1" "${RK_ARCHS:-arm64}" || return 2; printf '%s' "${rk_told[0]}"; }

# The SHA-1 of the DER certificate FILE, upper case without colons. Returns 1,
# printing nothing, when FILE isn't one, and 2 when its SHA-1 can't be had.
# Usage: rk_certificate_sha1 FILE
rk_certificate_sha1() { rk_settings_ask certificate "$1" || return $?; printf '%s\n' "${rk_told[0]}"; }

# NAME's value as the install.app.sh of the app at ROOT sets it; nothing without
# the file or the name. Usage: rk_install_app_value ROOT NAME
rk_install_app_value() {
  [[ -f "$1/install.app.sh" ]] || return 0
  # shellcheck disable=SC2016 # expanded by the shell it starts
  env -i HOME="${HOME:-}" PATH=/usr/bin:/bin bash -c 'set +eu; . "$1" >/dev/null 2>&1; printf "%s" "${!2-}"' \
    _ "$1/install.app.sh" "$2"
}

# Each NAME the app sets once, in an assembled installer's install.app.sh, for the
# script that sources this too: unset or empty where the script sees it, it takes
# install.app.sh's value. Set in both, the two must be the same words, or it returns
# 2, saying so as WHO. Usage: rk_settings_from_installer WHO ROOT NAME...
rk_settings_from_installer() {
  local who="$1" root="$2" name rksf_given=() rksf_i
  shift 2
  [[ -n "$root" && -f "$root/install.app.sh" ]] || return 0
  for name in "$@"; do rksf_given+=("$name" "${!name-}"); done
  rk_settings_ask taken "$who" "$root" "${rksf_given[@]}" || return 2
  for ((rksf_i = 0; rksf_i < ${#rk_told[@]}; rksf_i += 2)); do printf -v "${rk_told[rksf_i]}" '%s' "${rk_told[rksf_i+1]}"; done
}

# The shared names from the install.app.sh of the app at ROOT, once a run. Returns
# 2, saying so as WHO, for a name set to other words in the app's settings.
# Usage: rk_settings_shared WHO ROOT
rk_settings_shared() {
  [[ -n "$2" && "${rk_settings_shared_root-}" != "$2" ]] || return 0
  rk_settings_from_installer "$1" "$2" RK_TOOL RK_DISPLAY_NAME RK_REPO RK_ASSET RK_IDENTITY RK_MIN_MACOS RK_ARCHS \
    RK_BINARIES RK_HELPERS RK_PRIVACY_GRANTS RK_LAUNCH_SERVICES || return 2
  rk_settings_shared_root="$2"
}

# The root of the app whose settings count: RK_ROOT when set; else the app these
# scripts are vendored into, never the working directory's. Nothing in ReleaseKit's
# own checkout, which is no app's. Usage: rk_settings_app_root
rk_settings_app_root() {
  local rksa_dir
  if [[ -n "${RK_ROOT:-}" ]]; then printf '%s' "$RK_ROOT"; return 0; fi
  rksa_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" && [[ -n "$rksa_dir" ]] || return 1
  [[ "$rksa_dir" == */vendor/ReleaseKit/scripts ]] || return 0
  printf '%s' "${rksa_dir%/vendor/ReleaseKit/scripts}"
}

# Returns 2, saying so as WHO, where RK_ROOT names another folder than the app's
# own and the app shares its repository, by a link to its one copy of ReleaseKit
# (AppRoot.held says why). Usage: rk_settings_own_root WHO
rk_settings_own_root() {
  local rkso_app
  rkso_app="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" && [[ -n "$rkso_app" ]] || return 2
  [[ "$rkso_app" == */vendor/ReleaseKit/scripts ]] || return 0
  rkso_app="${rkso_app%/vendor/ReleaseKit/scripts}"
  [[ -n "${RK_ROOT:-}" && -L "$rkso_app/vendor/ReleaseKit" && ! "$RK_ROOT" -ef "$rkso_app" ]] || return 0
  printf '%s: RK_ROOT is %s, but this is the ReleaseKit of the app in %s, so nothing was signed: unset RK_ROOT.\n' "$1" "$RK_ROOT" "$rkso_app" >&2
  return 2
}

# PATH, a file of the app's that its settings name: as it is when absolute; else
# under the root rk_settings_app_root finds. Usage: rk_settings_app_path PATH
rk_settings_app_path() {
  if [[ "$1" == /* ]]; then printf '%s' "$1"; return 0; fi
  rk_ask rk_settings_app_root || return 1
  printf '%s/%s' "${rk_answer:-$PWD}" "$1"
}

# The shared names from the install.app.sh of the app rk_settings_app_root finds;
# nothing when it finds none. Usage: rk_settings_shared_app WHO
rk_settings_shared_app() {
  local rkss_root
  rkss_root="$(rk_settings_app_root)"
  [[ -z "$rkss_root" ]] || rk_settings_shared "$1" "$rkss_root"
}

# The pin the installer of the app at ROOT holds, into rk_pin_sha1, and the
# RK_CERTIFICATE it names, into rk_pin_certificate; both empty when it pins nothing.
# Returns 2, saying why as WHO, when that can't be known. Usage: rk_install_app_pins WHO ROOT
rk_install_app_pins() {
  # shellcheck disable=SC2034 # its caller's
  rk_pin_certificate="" rk_pin_sha1=""
  rk_settings_ask pins "$1" "$2" || return 2
  # shellcheck disable=SC2034
  rk_pin_certificate="${rk_told[0]}" rk_pin_sha1="${rk_told[1]}"
}

# The setting's value from ROOT's releasekit.conf, or its default; 1 when the conf
# can't be read. Usage: rk_setting KEY ROOT
rk_setting() { rk_settings_ask choice "$1" "${2:-}" || return 1; printf '%s' "${rk_told[0]}"; }

# Returns 2, naming each line of ROOT's releasekit.conf that isn't a setting and a
# value it takes. Usage: rk_settings_check WHO ROOT
rk_settings_check() { rk_program_ask settings check "$1" "${2:-}" || return 2; }
