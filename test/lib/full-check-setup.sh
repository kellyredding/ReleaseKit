# shellcheck shell=bash
# shellcheck disable=SC2154,SC2016 # here and rkt_tmp are the spec's, and the words the guard's own
# For a spec that runs the release of an app vendored for it: the full check that release
# asks for installs the app for real, and looks at the keychain list. Here it is a
# stand-in, started as the real one is. The spec sets rkt_tmp, then sources this.

# The list the keychain guard reads, never this machine's: its sandbox's login keychain,
# as the guard looks for it.
printf '%s\n' '#!/bin/dash' 'printf "    \"%s\"\n" "$HOME/Library/Keychains/login.keychain-db"' >"$rkt_tmp/guard-security"
chmod 755 "$rkt_tmp/guard-security"
export RK_GUARD_SECURITY="$rkt_tmp/guard-security"

# The stand-in (fixtures/full-check-stand-in) in APP's vendored kit, and the real one
# beside it. Usage: rkt_stand_in_full_check APP
rkt_stand_in_full_check() {
  local rkt_bin="$1/vendor/ReleaseKit/bin"
  mv "$rkt_bin/full-check" "$rkt_bin/full-check-real"
  cp "$here/fixtures/full-check-stand-in" "$rkt_bin/full-check"
  chmod 755 "$rkt_bin/full-check"
}
