# shellcheck shell=bash
# The app's choices: releasekit.conf at its root, optional, one KEY=VALUE a
# line, with # comments and blank lines. Each is one of a few values ReleaseKit
# knows; an app's names, paths and lists are RK_ variables its scripts set
# instead. Sourced by every core and by vendor-check.sh. README.md, "Settings
# and hooks", lists each.
#
#   installer=assembled|own            default assembled
#   wrapped=true|false                 default true
#   hardened_runtime=none|bundles|all  default none
#   fetch=gh|curl                      default gh
#   local_sign=op|auto                 default op
#   git_hooks=kit|none                 default kit
#   main_commits=refused|allowed       default refused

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

# Each setting, then every value it takes, its default first.
rk_settings_known() {
  printf '%s\n' \
    'installer assembled own' \
    'wrapped true false' \
    'hardened_runtime none bundles all' \
    'fetch gh curl' \
    'local_sign op auto' \
    'git_hooks kit none' \
    'main_commits refused allowed'
}

# The git hooks an app's .githooks/ holds (git_hooks=kit), on one line.
rk_git_hooks() { echo "pre-commit commit-msg pre-merge-commit pre-push"; }

# The architectures RK_ARCHS lists (default arm64) as people know them, joined
# with "or": "Apple Silicon or Intel". Returns 2, saying so, for a word that
# isn't arm64 or x86_64. Usage: rk_archs_named WHO
rk_archs_named() {
  local who="$1" arch named=""
  for arch in ${RK_ARCHS:-arm64}; do
    case "$arch" in
      arm64) named+="${named:+ or }Apple Silicon" ;;
      x86_64) named+="${named:+ or }Intel" ;;
      *) printf '%s: RK_ARCHS takes arm64 and x86_64, not %s\n' "$who" "$arch" >&2; return 2 ;;
    esac
  done
  [[ -n "$named" ]] || { printf '%s: RK_ARCHS names no architecture\n' "$who" >&2; return 2; }
  printf '%s' "$named"
}

# The SHA-1 of the DER certificate FILE, upper case without colons: what the
# installer and verification hash a signature's extracted certificate to.
# Returns 1, printing nothing, when FILE isn't one, and 2 when its SHA-1 can't be had.
# Usage: rk_certificate_sha1 FILE
rk_certificate_sha1() {
  local sha1
  [[ -f "$1" ]] || return 1
  /usr/bin/openssl x509 -inform DER -noout -in "$1" >/dev/null 2>&1 || return 1
  sha1="$(shasum -a 1 "$1" | cut -d' ' -f1 | tr '[:lower:]' '[:upper:]')"
  [[ "$sha1" =~ ^[0-9A-F]{40}$ ]] || return 2
  printf '%s\n' "$sha1"
}

# NAME's value as the install.app.sh of the app at ROOT sets it, read by
# sourcing that file alone in a shell of nothing else, its output discarded;
# nothing without the file or the name. So install.app.sh sets names and
# defines hooks, and runs nothing else at its top level.
# Usage: rk_install_app_value ROOT NAME
rk_install_app_value() {
  [[ -f "$1/install.app.sh" ]] || return 0
  # shellcheck disable=SC2016 # expanded by the shell it starts
  env -i HOME="${HOME:-}" PATH=/usr/bin:/bin bash -c 'set +eu; . "$1" >/dev/null 2>&1; printf "%s" "${!2-}"' \
    _ "$1/install.app.sh" "$2"
}

# Each NAME's value as rk_install_app_value reads it, all from one shell, in
# order, each ended by a NUL byte, then one more: 1 when that shell got to the end of
# the file, or nothing. A file it can't open, or stops reading at a syntax error or a
# heredoc never closed, gives every name as empty as one that sets none. So the last
# line it is given sets that one (after IFS's third character, a line break). Nothing
# at all without the file. Usage: rk_install_app_values ROOT NAME...
rk_install_app_values() {
  local root="$1"
  shift
  [[ -f "$root/install.app.sh" ]] || return 0
  # shellcheck disable=SC2016 # expanded by the shell it starts
  env -i HOME="${HOME:-}" PATH=/usr/bin:/bin bash -c \
    'set +eu; { rkv_open=1; ! IFS= read -r -d "" rkv_text || rkv_open=; } 2>/dev/null <"$1"; eval "$rkv_text${IFS:2}rkv_whole=\$rkv_open" >/dev/null 2>&1; shift; for rkv_name in "$@"; do printf "%s\0" "${!rkv_name-}"; done; printf "%s\0" "$rkv_whole"' \
    _ "$root/install.app.sh" "$@"
}

# Each NAME the app sets once, in an assembled installer's install.app.sh,
# where the installer needs it, for the script that sources this too: unset
# or empty where the script sees it, it takes install.app.sh's value. Set in
# both, the two must be the same words, or it returns 2, saying so as WHO, so
# the build and the installer never disagree. Nothing with installer=own, no
# install.app.sh or no ROOT: the app sets each where its scripts see it. The
# file is read once, in one shell, for every NAME.
# Usage: rk_settings_from_installer WHO ROOT NAME...
rk_settings_from_installer() {
  local who="$1" root="$2" name here there here_words there_words rksf_values=() rksf_i=0
  shift 2
  [[ -n "$root" && "$(rk_setting installer "$root")" == assembled && -f "$root/install.app.sh" ]] || return 0
  while IFS= read -r -d '' there; do rksf_values+=("$there"); done < <(rk_install_app_values "$root" "$@")
  for name in "$@"; do
    there="${rksf_values[rksf_i]-}"
    rksf_i=$((rksf_i + 1))
    [[ -n "${there//[[:space:]]/}" ]] || continue
    here="${!name-}"
    read -r -a here_words <<<"$here"
    read -r -a there_words <<<"$there"
    if [[ -z "${here//[[:space:]]/}" ]]; then
      printf -v "$name" '%s' "$there"
    elif [[ "${here_words[*]}" != "${there_words[*]}" ]]; then
      printf "%s: %s is '%s' in the app's settings but '%s' in install.app.sh: set it once, in install.app.sh, which %s reads it from.\n" \
        "$who" "$name" "$here" "$there" "$who" >&2
      return 2
    fi
  done
}

# The names an assembled installer's install.app.sh shares with the app's
# scripts, which the app sets once, there: the app's names, where it runs,
# what it installs, the identity its installer may pin by name and whether it
# registers its bundles with Launch Services. The pin itself is not among
# them: RK_CERTIFICATE is read where signing reads it (signing-env.sh), from
# the same app's install.app.sh, and RK_RELEASE_SHA1, which bin/assemble
# writes, never.
rk_settings_shared_names() {
  printf '%s\n' RK_TOOL RK_DISPLAY_NAME RK_REPO RK_ASSET RK_IDENTITY RK_MIN_MACOS RK_ARCHS \
    RK_BINARIES RK_HELPERS RK_PRIVACY_GRANTS RK_LAUNCH_SERVICES
}

# The shared names (rk_settings_shared_names) from the install.app.sh of the
# app at ROOT, as rk_settings_from_installer takes them, read in one shell:
# first thing in bin/package, bin/release and bin/signing-identity, and in
# signing-env.sh for sign.sh and an app's own signing script. Once a run: again
# for the same ROOT, it reads nothing. Returns 2, saying so as WHO, for a name
# set to other words in the app's settings. Usage: rk_settings_shared WHO ROOT
rk_settings_shared() {
  [[ -z "$2" || "${rk_settings_shared_root-}" != "$2" ]] || return 0
  local rkss_names=() rkss_name
  while IFS= read -r rkss_name; do rkss_names+=("$rkss_name"); done < <(rk_settings_shared_names)
  rk_settings_from_installer "$1" "$2" "${rkss_names[@]}" || return 2
  rk_settings_shared_root="$2"
}

# The root of the app whose install.app.sh a script of the app's own reads
# the shared names and signing's pin from, through a core it sources
# (signing-env.sh, device-push.sh), whose releasekit.conf sign.sh reads, and
# that a path of the app's is under (rk_settings_app_path): RK_ROOT when set;
# else the app these scripts are vendored into, found from where
# this file is (APP/vendor/ReleaseKit/scripts), never from the working
# directory. Nothing in ReleaseKit's own checkout, which is no app's.
# Usage: rk_settings_app_root
rk_settings_app_root() {
  local rksa_dir
  if [[ -n "${RK_ROOT:-}" ]]; then printf '%s' "$RK_ROOT"; return 0; fi
  rksa_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" && [[ -n "$rksa_dir" ]] || return 1
  [[ "$rksa_dir" == */vendor/ReleaseKit/scripts ]] || return 0
  printf '%s' "${rksa_dir%/vendor/ReleaseKit/scripts}"
}

# Returns 2, saying so as WHO, where RK_ROOT names another folder than the app's
# own and the app shares its repository, whose one copy of ReleaseKit it reaches by
# a link, APP/vendor/ReleaseKit: the other app beside it would lend its name, its
# certificate and its choices to what is signed. An app with a repository to itself
# has no link, and its RK_ROOT is followed wherever it points.
# Usage: rk_settings_own_root WHO
rk_settings_own_root() {
  local rkso_app
  rkso_app="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" && [[ -n "$rkso_app" ]] || return 2
  [[ "$rkso_app" == */vendor/ReleaseKit/scripts ]] || return 0
  rkso_app="${rkso_app%/vendor/ReleaseKit/scripts}"
  [[ -n "${RK_ROOT:-}" && -L "$rkso_app/vendor/ReleaseKit" && ! "$RK_ROOT" -ef "$rkso_app" ]] || return 0
  printf '%s: RK_ROOT is %s, but this is the ReleaseKit of the app in %s, so nothing was signed: unset RK_ROOT.\n' "$1" "$RK_ROOT" "$rkso_app" >&2
  return 2
}

# PATH, a file of the app's that its settings name (RK_CERTIFICATE,
# RK_ENTITLEMENTS' plists): as it is when absolute; else under the root
# rk_settings_app_root finds, never the working directory, wherever the
# script runs from. Under the working directory only in ReleaseKit's own
# checkout without RK_ROOT, as before. Usage: rk_settings_app_path PATH
rk_settings_app_path() {
  if [[ "$1" == /* ]]; then printf '%s' "$1"; return 0; fi
  rk_ask rk_settings_app_root || return 1
  printf '%s/%s' "${rk_answer:-$PWD}" "$1"
}

# The shared names (rk_settings_shared) from the install.app.sh of the app
# rk_settings_app_root finds, first thing in a core that names the app;
# nothing when it finds none. Returns 2, saying so as WHO, as
# rk_settings_shared does. Usage: rk_settings_shared_app WHO
rk_settings_shared_app() {
  local rkss_root
  rkss_root="$(rk_settings_app_root)"
  [[ -z "$rkss_root" ]] || rk_settings_shared "$1" "$rkss_root"
}

# The pin the installer of the app at ROOT holds, into rk_pin_sha1: the SHA-1 of the
# certificate its install.app.sh names in RK_CERTIFICATE, under ROOT, or its
# RK_RELEASE_SHA1; rk_pin_certificate is that RK_CERTIFICATE. Both empty when it pins
# nothing, which only a file read to its end can say. Returns 2, saying why on stderr
# as WHO, when there is no such file, as an assembled installer has one, when it can't
# be read whole, when it names both, a path outside ROOT, a file that isn't there or
# one that isn't a DER certificate. Usage: rk_install_app_pins WHO ROOT
rk_install_app_pins() {
  local who="$1" root="$2" status=0 whole=""
  rk_pin_certificate="" rk_pin_sha1=""
  if [[ ! -f "$root/install.app.sh" ]]; then
    echo "$who: install.app.sh isn't there, so whether the installer pins a certificate isn't known." >&2
    return 2
  fi
  # Each value ends by a NUL, so one cut short, or never sent, fails its read. Said by
  # whole: MEASURED (bash 5.3), with no file left for the <( ), an if ! of it passes.
  { IFS= read -r -d '' rk_pin_certificate && IFS= read -r -d '' rk_pin_sha1 && IFS= read -r -d '' whole; } \
    < <(rk_install_app_values "$root" RK_CERTIFICATE RK_RELEASE_SHA1) || true
  if [[ "$whole" != 1 ]]; then
    rk_pin_certificate="" rk_pin_sha1=""
    echo "$who: install.app.sh couldn't be read whole, so whether it pins a certificate isn't known. A syntax error in it, or an exit at its top level, ends the reading early." >&2
    return 2
  fi
  [[ -n "$rk_pin_certificate" ]] || return 0
  if [[ -n "$rk_pin_sha1" ]]; then
    echo "$who: install.app.sh sets both RK_CERTIFICATE and RK_RELEASE_SHA1: keep RK_CERTIFICATE alone, and bin/assemble writes its SHA-1." >&2
    return 2
  fi
  if [[ "$rk_pin_certificate" == /* || "/$rk_pin_certificate/" == */../* ]]; then
    echo "$who: install.app.sh's RK_CERTIFICATE is $rk_pin_certificate: it takes a path under the app's root." >&2
    return 2
  fi
  if [[ ! -f "$root/$rk_pin_certificate" ]]; then
    echo "$who: install.app.sh's RK_CERTIFICATE names $rk_pin_certificate, which isn't there." >&2
    return 2
  fi
  rk_pin_sha1="$(rk_certificate_sha1 "$root/$rk_pin_certificate")" || status=$?
  if (( status == 1 )); then echo "$who: $rk_pin_certificate isn't a DER certificate." >&2; return 2; fi
  if (( status != 0 )) || [[ -z "$rk_pin_sha1" ]]; then
    echo "$who: the SHA-1 of $rk_pin_certificate couldn't be worked out, so the pin isn't known." >&2
    return 2
  fi
}

# The conf file of the app at ROOT, or nothing without a ROOT.
# Usage: rk_settings_file ROOT
rk_settings_file() { [[ -z "$1" ]] || printf '%s/releasekit.conf' "$1"; }

# Prints the setting's value from ROOT's releasekit.conf, or its default; 1 when the
# conf can't be read. Usage: rk_setting KEY ROOT
rk_setting() {
  local key="$1" conf="${2:+$2/releasekit.conf}" value="" line default="" rks_known=()
  if [[ -f "$conf" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      if [[ "$line" == "$key="* ]]; then value="${line#*=}"; fi
    done < "$conf" || return 1
  fi
  while IFS=$' \t\n' read -r -a rks_known; do
    if [[ "${rks_known[0]-}" == "$key" ]]; then default="${rks_known[1]-}"; fi
  done < <(rk_settings_known)
  printf '%s' "${value:-$default}"
}

# Returns 2, naming each line of ROOT's releasekit.conf that isn't a setting
# and a value it takes. Usage: rk_settings_check WHO ROOT
rk_settings_check() {
  local who="$1" conf line key value bad=() known rksc_known=() rksc_i rksc_hit rksc_takes=""
  conf="$(rk_settings_file "$2")"
  [[ -f "$conf" ]] || return 0
  known="$(rk_settings_known)"
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in ''|'#'*) continue ;; esac
    key="${line%%=*}"
    value="${line#*=}"
    rksc_hit=false
    if [[ "$line" == *=* ]]; then
      while IFS=$' \t\n' read -r -a rksc_known; do
        [[ "${rksc_known[0]-}" == "$key" ]] || continue
        for ((rksc_i = 1; rksc_i < ${#rksc_known[@]}; rksc_i++)); do
          if [[ "${rksc_known[rksc_i]}" == "$value" ]]; then rksc_hit=true; fi
        done
      done <<<"$known"
    fi
    $rksc_hit || bad+=("$line")
  done < "$conf"
  (( ${#bad[@]} == 0 )) && return 0
  printf '%s: releasekit.conf: not a setting: %s\n' "$who" "${bad[@]}" >&2
  while IFS=$' \t\n' read -r -a rksc_known; do
    rksc_takes+="${rksc_takes:+, }${rksc_known[0]}="
    for ((rksc_i = 1; rksc_i < ${#rksc_known[@]}; rksc_i++)); do
      rksc_takes+="${rksc_known[rksc_i]}${rksc_known[rksc_i + 1]+|}"
    done
  done <<<"$known"
  printf '%s: it takes %s\n' "$who" "$rksc_takes" >&2
  return 2
}
