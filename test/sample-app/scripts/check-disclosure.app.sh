# shellcheck shell=bash
# The app's half of its check for private details (README.md, "Private details"),
# which every release needs: one kind and no list, the least a half may hold.
rk_disclosure_kinds() {
  rk_disclosure_homes "home folder" '(?i)example' 'name' 'Shared'
}
