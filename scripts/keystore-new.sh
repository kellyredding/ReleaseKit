# shellcheck shell=bash
# Makes the release key keystore-core.sh signs with, straight into 1Password:
# a Password item holding the keystore's password, with the PKCS12 keystore
# attached. ReleaseKit's own program does it (Sources/ReleaseTools/Signing): the
# password never reaches a command line or the disk. It reads the item back and
# holds it to the key it made, then prints the certificate's SHA-256, which is
# public, for the app to pin. Sourced last by the app's script for it:
#
#   . "$root/vendor/ReleaseKit/scripts/keystore-new.sh"
#
# The app sets the account's RK_SIGNING_OP_ACCOUNT_VAR and keystore.sh's
# RK_KEYSTORE_ITEM_VAR, RK_KEYSTORE_ALIAS, RK_KEYSTORE_DNAME, and optionally
# RK_KEYSTORE_NOTE and RK_KEYSTORE_TAGS. With the item's variable unset it
# makes the item in the account's built-in vault, titled RK_KEYSTORE_TITLE,
# and prints the reference to set; with it set, it makes that item. An item
# already there is never replaced: a new key couldn't update what the old one
# signed.

rkkn_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=SCRIPTDIR/program.sh
. "$rkkn_dir/program.sh"
# shellcheck source=SCRIPTDIR/app-half.sh
. "$rkkn_dir/app-half.sh"
rk_app_half "${0##*/}" "${rkkn_dir%/scripts}" keystore-new "${0##*/}" "$rkkn_dir" "$@"
