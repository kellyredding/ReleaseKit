# shellcheck shell=bash
# The one place that keeps ReleaseKit's own tests from this machine's 1Password,
# GitHub sign-in, keychains and network, whatever stand-in a test forgets. Each
# runs in a macOS sandbox, which everything it starts is in too, however it is
# started: a full path, an empty environment or a git hook leads out of none of
# it. The native tests' process enters it as it starts (Tests/TestGuard), with
# all it runs; a spec run by hand starts itself again in it (helpers.sh).
#
# In it, no op or gh can be found, none of rkt_guard_denied starts, nothing off
# this machine answers, and the account's own keychains and sign-ins can't be
# read or written. The sandbox is macOS's sandbox-exec, its rules written here.
# Bash 3.2 reads this too.
#
# Nor does a run leave a program running, however it ends, a KILL among them: what
# is in its sandbox is its own, and ReleaseKit's program, started beside it, ends
# all of that once the run has ended (test-keep, Sources/ReleaseTools/Runner/Keeper.swift).

# Found by no test, wherever this machine has them.
rkt_guard_hidden=(op gh)
# The system's own: there to be seen, and never started.
rkt_guard_denied=(/usr/bin/security /usr/bin/curl /usr/bin/ssh /usr/bin/scp /usr/bin/sftp /usr/bin/ssh-add /usr/bin/nc)

# Whether this shell is in the sandbox already: it can see the mark and not read it.
rkt_guarded() { [ -e "${RKT_GUARD:-/nowhere}/mark" ] && [ ! -r "$RKT_GUARD/mark" ]; }

# Each of this machine's programs that is hidden, a line each: where PATH or an
# installer puts it, and the file a link there leads to where it has the name too.
# A link to a program of many names is hidden alone. Usage: rkt_guard_finds ACCOUNT
rkt_guard_finds() {
  local IFS=: folder name file
  for folder in $PATH /opt/homebrew/bin /usr/local/bin "$1/.local/bin"; do
    for name in "${rkt_guard_hidden[@]}"; do
      [ -e "$folder/$name" ] || [ -L "$folder/$name" ] || continue
      printf '%s\n' "$folder/$name"
      file="$(/bin/realpath "$folder/$name" 2>/dev/null)" || continue
      [ "${file##*/}" != "$name" ] || printf '%s\n' "$file"
    done
  done
}

# A path as the rules take one.
rkt_guard_quoted() {
  local text="${1//\\/\\\\}"
  printf '"%s"' "${text//\"/\\\"}"
}

# What the sandbox needs, in DIR, a new folder by its real path: the rules, a home,
# what a check of the keychain search list reads in security's place, and what the
# keeper knows the sandbox by and is spoken to through. RKT_GUARD_AROUND, in the
# tests of this alone, names the folder of the sandbox this one is made in: its
# rules are this one's too, so that its keeper knows what is in here for its own.
# Usage: rkt_guard_make DIR
rkt_guard_make() {
  local dir="$1" account file account_rules network mark
  # From the password database: HOME may be anyone's.
  account="$(/usr/bin/perl -e 'print +(getpwuid($<))[7]')" && [ -n "$account" ] || return 1
  mkdir -p "$dir/account/Library/Keychains" "$dir/account/Library/Preferences" || return 1
  : >"$dir/account/Library/Keychains/login.keychain-db"
  : >"$dir/mark"
  : >"$dir/open"
  mkfifo "$dir/asked" "$dir/told" || return 1
  mark="(deny file-read-data (literal $(rkt_guard_quoted "$dir/mark")))"
  cat >"$dir/keychain-list" <<'EOF'
#!/bin/bash -p
[ "$*" = "list-keychains -d user" ] || { echo "security $1: the tests' guard answers for the search list alone" >&2; exit 97; }
printf '    "%s/Library/Keychains/login.keychain-db"\n' "$HOME"
EOF
  chmod +x "$dir/keychain-list"
  if [ -n "${RKT_GUARD_AROUND:-}" ]; then
    cp "$RKT_GUARD_AROUND"/{hidden,denied,rules,keychain-rules} "$dir/" || return 1
    printf '%s\n' "$mark" | tee -a "$dir/rules" >>"$dir/keychain-rules"
    return 0
  fi
  rkt_guard_finds "$account" | sort -u >"$dir/hidden"
  printf '%s\n' "${rkt_guard_denied[@]}" >"$dir/denied"
  network='(deny network-outbound (remote ip) (literal "/private/var/run/mDNSResponder"))
(allow network-outbound (remote ip "localhost:*"))'
  account_rules="(deny file-read* file-write* network-outbound"
  for file in Library/Keychains Library/Preferences/com.apple.security.plist "Library/Group Containers/2BUA8C4S2C.com.1password" \
    .ssh .netrc .config/gh .config/op .op; do
    account_rules="$account_rules (subpath $(rkt_guard_quoted "$account/$file"))"
    # The rules go by where a file really is, which a link may lead to.
    file="$(/bin/realpath "$account/$file" 2>/dev/null)" || continue
    account_rules="$account_rules (subpath $(rkt_guard_quoted "$file"))"
  done
  account_rules="$account_rules)"
  {
    printf '%s\n' '(version 1)' '(allow default)' "$network" "$account_rules"
    while IFS= read -r file; do echo "(deny process-exec* file-read* (literal $(rkt_guard_quoted "$file")))"; done <"$dir/hidden"
    while IFS= read -r file; do echo "(deny process-exec* (literal $(rkt_guard_quoted "$file")))"; done <"$dir/denied"
    printf '%s\n' "$mark"
    # No sandbox starts a program that runs as another user, as ps does, nor one
    # that makes a sandbox of its own, as swift and xcodebuild do for a manifest.
    echo '(allow process-exec* (with no-sandbox) (literal "/bin/ps") (literal "/usr/bin/sandbox-exec"))'
    # Nor does one give a file such a mode unless it is told it may, as a copy of one does.
    echo '(allow file-write-setugid)'
  } >"$dir/rules"
  # For the real security on a throwaway keychain, which Tests/TestGuard alone starts.
  printf '%s\n' '(version 1)' '(allow default)' "$network" "$account_rules" "$mark" '(deny process-exec*)' \
    '(allow process-exec* (literal "/usr/bin/security"))' >"$dir/keychain-rules"
}

# What a test is started with, a line each: NAME=VALUE, or the NAME of a setting
# taken from it, every sign-in and startup file among them. Usage: rkt_guard_settings DIR
rkt_guard_settings() {
  local name
  for name in $(compgen -e); do
    case "$name" in
      OP_* | GH_* | GITHUB_* | *_TOKEN | SSH_* | GIT_SSH* | GIT_ASKPASS | GIT_CONFIG* | XDG_CONFIG_HOME | BASH_ENV | ENV \
        | RK_KEY_SOURCE_PATH | RK_APPROVAL_SOURCE_PATH) echo "$name" ;;
    esac
  done
  printf '%s\n' "RKT_GUARD=$1" "HOME=$1/account" "RK_REAL_HOME=$1/account" "RK_GUARD_SECURITY=$1/keychain-list" \
    GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL=file
}

# For a spec: nothing where it is in the sandbox already, or the spec again, from
# its start, in one. Usage: rkt_guard_enter WORD... , the spec's own
rkt_guard_enter() {
  if rkt_guarded; then
    rkt_guard_keep
    # A spec that makes no folder of its own has no trap to call it in.
    [ -n "$(trap -p EXIT)" ] || trap rkt_guard_leave EXIT
    return 0
  fi
  [ -f "$0" ] || { echo "guard.sh: only a spec that is a file can start again in its sandbox" >&2; exit 1; }
  # The spec's own folder, still empty, which its next start makes again.
  [ -z "${rkt_tmp:-}" ] || rmdir "$rkt_tmp" 2>/dev/null || true
  rkt_guard_become "$BASH" "$0" "$@"
}

# Becomes COMMAND in a new sandbox, which it takes for its own as it starts: it has to be
# a spec or the native tests. Usage: rkt_guard_become COMMAND...
rkt_guard_become() {
  local dir setting
  if ! dir="$(mktemp -d "${TMPDIR:-/tmp}/releasekit-guard.XXXXXX")" || ! dir="$(cd "$dir" && pwd -P)" || ! rkt_guard_make "$dir"; then
    echo "guard.sh: the tests' sandbox couldn't be made, so nothing was run" >&2
    exit 1
  fi
  while IFS= read -r setting; do
    case "$setting" in *=*) export "${setting?}" ;; *) unset "$setting" ;; esac
  done <<<"$(rkt_guard_settings "$dir")"
  # Found out here, where a build of it can make a sandbox of its own.
  if ! RKT_GUARD_KEEPER="$(rkt_guard_program)"; then
    command rm -rf "${dir:?}"
    echo "guard.sh: what ends all that a spec leaves couldn't be found or built, so nothing was run" >&2
    exit 1
  fi
  # The same process all along, which the keeper is then started by.
  export RKT_GUARD_KEEPER RKT_GUARD_MAKER="$$"
  exec /usr/bin/sandbox-exec -f "$dir/rules" "$@"
}

# ReleaseKit's own program, by its path: RKT_GUARD_KEEPER's; the last `swift build`'s,
# where the keeper's own sources are no newer, which spares a spec that starts no other a
# build of a minute; or this tree's, from the store a spec's scripts have theirs in
# (helpers.sh). Usage: rkt_guard_program
rkt_guard_program() (
  root="$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)" || exit 1
  [ -z "${RKT_GUARD_KEEPER:-}" ] || { printf '%s\n' "$RKT_GUARD_KEEPER"; exit 0; }
  built="$root/.build/debug/releasekit"
  for file in "$root/Package.swift" "$root/Sources/ReleaseSandbox"{,/*,/*/*} "$root/Sources/ReleaseTools/Runner"{,/*}; do
    [ "$built" -nt "$file" ] || { built=""; break; }
  done
  [ ! -x "$built" ] || { printf '%s\n' "$built"; exit 0; }
  # shellcheck source=SCRIPTDIR/../../scripts/program.sh
  . "$root/scripts/program.sh" \
    && RK_SANDBOX=1 RK_PROGRAM_STORE="${RKT_PROGRAM_STORE:-$root/.build/programs}" rk_program "" "$root" && printf '%s\n' "$rk_program_at"
)

# In the process that made the sandbox, and once: starts what ends all this run
# leaves, and waits until it looks. Usage: rkt_guard_keep
rkt_guard_keep() {
  [ "${RKT_GUARD_MAKER:-}" = "$$" ] && [ -n "${RKT_GUARD_KEEPER:-}" ] || return 0
  # By a shell that ends at once: as a job of this one, a spec's wait would wait for it,
  # and its clean-up, which ends each job still running, would end it.
  rkt_guard_kept="$("$RKT_GUARD_KEEPER" test-keep "$RKT_GUARD" "$$" </dev/null >/dev/null & echo "$!")"
  unset RKT_GUARD_KEEPER
  rkt_guard_hear 9<>"$RKT_GUARD/told" || true
  [ "$rkt_guard_said" = ready ] || {
    command rm -rf "${RKT_GUARD:?}"
    echo "guard.sh: what ends all that a spec leaves couldn't be started, so nothing was run" >&2
    exit 1
  }
}
# The next line the keeper says at 9, in rkt_guard_said: none once it has gone, or in a
# minute. Usage: rkt_guard_hear
rkt_guard_hear() {
  local tries
  for ((tries = 0; tries < 60; tries++)); do
    ! read -r -t 1 rkt_guard_said <&9 || return 0
    # Only asked about, by a number that may be another's by then: it is waited for a little longer.
    builtin kill -0 "$rkt_guard_kept" 2>/dev/null || break
  done
  read -r -t 1 rkt_guard_said <&9 || rkt_guard_said=""
}

# Last in a spec's EXIT trap: what the spec left running is ended, and the sandbox's
# folder goes. Where it can't all be known for the spec's own, or ended, that has been
# said, and the spec fails. Usage: rkt_guard_leave
rkt_guard_leave() {
  [ "${RKT_GUARD_MAKER:-}" = "$$" ] || return 0
  unset RKT_GUARD_MAKER
  rkt_guard_said=""
  # in-shell.sh's file tools end as these close, and would be named as left.
  exec 16>&- 17>&- 18>&- 19>&-
  # Open at both ends here, before it is asked, so that neither is waited for.
  { { echo ended >&8 && rkt_guard_hear; } 8<>"$RKT_GUARD/asked" 9<>"$RKT_GUARD/told"; } 2>/dev/null || true
  [ "$rkt_guard_said" != clean ] || return 0
  [ "$rkt_guard_said" = left ] || {
    command rm -rf "${RKT_GUARD:?}"
    echo "guard.sh: what ends all that a spec leaves has gone, so some of it may be running" >&2
  }
  exit 1
}
