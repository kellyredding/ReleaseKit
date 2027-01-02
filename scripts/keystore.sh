# shellcheck shell=bash
# shellcheck disable=SC2154 # the app's settings, set before this is sourced
# A release key for a build for another platform, a PKCS12 keystore kept in
# 1Password beside its password, as the app's signing identity is: what an app's
# own script may ask of one (its device script's check of an installed package,
# say). Sourced after signing-env.sh; ReleaseKit's own program answers
# (Sources/ReleaseTools/Signing). The app sets, where keystore-core.sh and
# keystore-new.sh see them too (its shared signing settings):
#
#   RK_KEYSTORE_ITEM_VAR      the name of the variable holding the key's item,
#                             op://VAULT/ITEM, in RK_SIGNING_OP_ACCOUNT_VAR's
#                             account; set in the maintainer's shell profile
#   RK_KEYSTORE_CERT_SHA256   the key's certificate SHA-256, lower case without
#                             colons (keystore-core.sh)
#   RK_KEYSTORE_ALIAS         the key's alias in the keystore
#   RK_KEYSTORE_SIGNING_NAME  the signing's name, given to the key source
#                             (keystore-core.sh)
#   RK_KEYSTORE_LABEL         what is signed, to whoever approves it
#                             (keystore-core.sh)
#   RK_KEYSTORE_FILE_VAR      the names of the variables the build reads the
#   RK_KEYSTORE_PASSWORD_VAR  keystore's path and its password from
#                             (keystore-core.sh)
#   RK_KEYSTORE_TITLE         the item's title when keystore-new.sh makes it in
#                             the account's built-in vault
#   RK_KEYSTORE_DNAME         the new key's subject (keystore-new.sh)
#   RK_KEYSTORE_NOTE          the new item's note (keystore-new.sh; optional)
#   RK_KEYSTORE_TAGS          the new item's tags, words (keystore-new.sh;
#                             optional)
#
# keytool is JAVA_HOME's when JAVA_HOME is set, else the one on PATH.

rk_keystore_keytool() { printf '%s' "${JAVA_HOME:+$JAVA_HOME/bin/}keytool"; }

# Exits 2 naming each setting the caller needs that is unset or malformed,
# never echoing a value. FOR is build (keystore-core.sh, the default),
# throwaway (keystore-core.sh --throwaway) or make (keystore-new.sh, for which
# an unset item variable means the account's built-in vault). With the item
# set, RK_ITEM_VAULT and RK_ITEM_TITLE hold its vault and title.
# Usage: rk_keystore_check_settings WHO [build|throwaway|make]
rk_keystore_check_settings() {
  rkse_ask "${2:-build}" "$1" RK_KEYSTORE_ALIAS RK_KEYSTORE_FILE_VAR RK_KEYSTORE_PASSWORD_VAR RK_KEYSTORE_SIGNING_NAME \
    RK_KEYSTORE_LABEL RK_KEYSTORE_CERT_SHA256 RK_KEYSTORE_ITEM_VAR RK_KEYSTORE_TITLE RK_KEYSTORE_DNAME RK_KEYSTORE_NOTE \
    RK_KEYSTORE_TAGS RK_SIGNING_OP_ACCOUNT_VAR || exit 2
}

# The certificate SHA-256 of the key at FILE, as keytool shows it: upper case,
# colons between bytes; nothing, and 1, when PASSWORD doesn't open it. The
# password is in the environment of the two programs that need it, never an
# argument. Usage: rk_keystore_fingerprint FILE PASSWORD
rk_keystore_fingerprint() { RKKS_STOREPASS="$2" rk_program_ask keystore-fingerprint "$RK_KEYSTORE_ALIAS" "$1" || return 1; }

# The same, lower case without colons, as RK_KEYSTORE_CERT_SHA256 pins it.
# Usage: rk_keystore_sha256 FILE PASSWORD
rk_keystore_sha256() {
  local found
  found="$(rk_keystore_fingerprint "$1" "$2")" && [[ -n "$found" ]] || return 1
  printf '%s\n' "$found" | tr -d ':' | tr '[:upper:]' '[:lower:]'
}
