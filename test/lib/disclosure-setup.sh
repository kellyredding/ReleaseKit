# shellcheck shell=bash
# shellcheck disable=SC2016,SC2034,SC2154 # expanded when it runs; the spec's, or for it
# What disclosure-spec and disclosure-kinds-spec share: a made-up app's check for
# private details, put in a repository or by itself, run with its small tools as
# functions, and each find of its output by kind and place, so that one check holds
# many cases. The spec sets rkt_tmp, here and shell, the bash each check runs under.

# shellcheck source=SCRIPTDIR/in-shell.sh
. "$here/lib/in-shell.sh"
rkt_in_shell_start

export HOME="$rkt_tmp/home" TMPDIR="$rkt_tmp/tmp" GIT_CONFIG_GLOBAL="$rkt_tmp/gitconfig" GIT_CONFIG_NOSYSTEM=1 GIT_EDITOR=: \
  GIT_AUTHOR_NAME=Example GIT_AUTHOR_EMAIL=example@example.com GIT_COMMITTER_NAME=Example GIT_COMMITTER_EMAIL=example@example.com
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE
# A person's own settings for rg, which every check here is to leave unread.
export RIPGREP_CONFIG_PATH="$rkt_tmp/ripgreprc"
mkdir -p "$HOME" "$TMPDIR" "$rkt_tmp/only"
printf '%s\n' '--replace=fine' '--max-count=1' >"$RIPGREP_CONFIG_PATH"
printf '[gc]\n\tauto = 0\n[maintenance]\n\tauto = false\n' >"$GIT_CONFIG_GLOBAL"

core="$(<"$rkt_root/scripts/disclosure-core.sh")"

# Usage: script_at PATH HALF-LINE...: a check of that half, there.
script_at() { printf '%s\n' '#!/usr/bin/env bash' "${@:2}" "$core" >"$1"; }
# Usage: repo_at DIR HALF-LINE...: a repository with a check of that half, which
# git ignores, and nothing else; the one looked in from now on. As git init makes
# one, without its start.
repo_at() {
  app="$1" script="$1/scripts/check-disclosure.sh"
  mkdir -p "$app/.git/objects" "$app/.git/refs/heads" "$app/.git/info" "$app/scripts"
  echo 'ref: refs/heads/main' >"$app/.git/HEAD"
  printf '[core]\n\trepositoryformatversion = 0\n\tbare = false\n' >"$app/.git/config"
  echo /scripts/ >"$app/.git/info/exclude"
  script_at "$script" "${@:2}"
}
# Usage: put PATH LINE...
put() {
  case "$1" in */*) [ -d "$app/${1%/*}" ] || mkdir -p "$app/${1%/*}" ;; esac
  printf '%s\n' "${@:2}" >"$app/$1"
}

# What a check calls beside lib/in-shell.sh's: each start noted, or what would be
# one, and the only two forms of cat and tr it has, by bash. Any other program isn't
# on its PATH, so one it starts that isn't counted fails it.
IFS= read -r -d '' given <<'EOF' || :
started() { echo "$1" >>"$rkt_tmp/starts"; }
git() { started git; command git "$@"; }
rg() { started rg; command rg "$@"; }
awk() { started awk; command awk "$@"; }
gzip() { started gzip; command gzip "$@"; }
mktemp() { started mktemp; rkt_tool mktemp "$@"; }
mkdir() { started mkdir; rkt_tool mkdir "$@"; }
rm() { started rm; rkt_tool rm "$@"; }
cp() { started cp; command cp "$@"; }
touch() { started touch; : >>"$1"; }
cat() {
  local given_file given_text
  started cat
  for given_file in "$@"; do
    given_text=""
    [ "$given_file" != - ] || given_file=/dev/stdin
    while IFS= read -r -d '' given_text; do printf '%s\0' "$given_text"; done <"$given_file" || return 1
    printf %s "$given_text"
  done
}
tr() {
  local given_text=""
  started tr
  [ "$#$1$2" = '2\0\001' ] || { command tr "$@"; return; }
  while IFS= read -r -d '' given_text; do printf '%s\001' "$given_text"; done
  printf %s "$given_text"
}
EOF
for setting in GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM RIPGREP_CONFIG_PATH; do given+="export $setting=$(printf %q "${!setting}")"$'\n'; done
printf '%s' "$given" >"$rkt_tmp/given.sh"
for tool in git rg awk gzip mktemp mkdir rm cp touch cat tr; do ln -s "$(type -P "$tool")" "$rkt_tmp/only/$tool"; done

# Usage: [with=LINES] [path=PATH] look [ARG]...: the check, run from another
# repository, LINES run first in its shell, after $stand_ins, the spec's for each.
look() {
  printf '%s\n' ". $(printf %q "$rkt_tmp/given.sh")" "export GIT_EDITOR=:" "${stand_ins:-}" "${with:-}" >"$rkt_tmp/case.sh"
  : >"$rkt_tmp/starts"
  rkt_in_shell "$shell" "$HOME" "${path:-$rkt_tmp/only}" "$rkt_tmp/case.sh" "$script" "$@"
  read_out
}

everything=""
# What was said, in $out, and each find in it, a line of KIND|PLACE, in $found; $left
# is those no case has named yet.
read_out() {
  local line kind=""
  out="" found=$'\n'
  while IFS= read -r line || [ -n "$line" ]; do
    out+="$line"$'\n'
    case "$line" in
      "    "*) found+="$kind|${line#    }"$'\n' ;;
      "  "[!\ ]*) kind="${line#  }" ;;
    esac
  done <"$rkt_tmp/out"
  left="$found"
  everything+="$out"
}
shown() { printf '%s' "$out" >&2; return 1; }
# Usage: by_name FOLDER [ARCHIVE]: a file given by its number, N, is <NAME> in $found
# from now on, by the command the check gives for that. Leaves each name in named.N.
by_name() {
  local name from to lookup="${out%% | sed -n Np*}"
  lookup="${lookup##*$'\n'  }" named_count=0 named=()
  lookup="${lookup/ARCHIVE/${2:-}}"
  while IFS= read -r name; do
    named_count=$((named_count + 1)) from="file $named_count:" to="<$name>:"
    named[named_count]="$name"
    found="${found//$from/$to}"
  done <<<"$(cd "$1" && eval "$lookup")"
  left="$found"
}
# Usage: number_of NAME: what by_name was given it as.
number_of() { local i; for i in "${!named[@]}"; do [ "${named[i]}" != "$1" ] || echo "$i"; done; }

# Usage: hits KIND|PLACE...: each was found.
hits() {
  local each
  for each in "$@"; do
    case "$found" in *$'\n'"$each"$'\n'*) ;; *) echo "        not found: $each" >&2; shown; return ;; esac
    case "$left" in *$'\n'"$each"$'\n'*) left="${left%%$'\n'"$each"$'\n'*}"$'\n'"${left#*$'\n'"$each"$'\n'}" ;; esac
  done
}
# Nothing was found that no case has named, and what was is the exit's.
no_more() { [ "$rkt_status$left" = $'1\n' ] || { printf '        exit %s, and not looked for:%s' "$rkt_status" "$left" >&2; shown; }; }
# Usage: finds KIND|PLACE...: these, and no other.
finds() { hits "$@" && no_more; }
# Usage: on FILE: the lines of FILE with a find, in $lines.
on() {
  local each
  lines=" "
  while IFS= read -r each; do
    case "$each" in *"|$1:"*) lines+="${each##*:} "; hits "$each" ;; esac
  done <<<"$found"
}
# Usage: none_in FILE
none_in() { case "$found" in *"|$1:"*) shown ;; esac; }
clean() { [ "$rkt_status" = 0 ] && [[ "$out" == *$'\nclean\n' ]] && [ "$found" = $'\n' ] || shown; }
# Usage: refuses TEXT: exit 2, saying it, and never clean.
refuses() { [ "$rkt_status" = 2 ] && rkt_says "$1" && [[ $'\n'"$out" != *$'\nclean\n'* ]] || shown; }

# Where each check is run from, never its own repository.
repo_at "$rkt_tmp/elsewhere" "rk_disclosure_kinds() { rk_disclosure_kind odd '' 'o[d]dity'; }"
put scripts/a fine
cd "$rkt_tmp/elsewhere" || exit
