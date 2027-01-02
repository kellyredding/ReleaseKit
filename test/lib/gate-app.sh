# shellcheck shell=bash
# shellcheck disable=SC2016,SC2154 # make's own words, and the stand-ins'; rkt_root is helpers.sh's
# A small app with the shared make file, for the specs of what make tells a gate's
# record and of make full-check: the kit's scripts where bin/vendor puts them, each
# a link, so no new file is started, and no more of the app than they ask for. The
# sample app, vendored and packaged for real, is the package and release specs'.
#
# Its bin/package says a toolchain, or nothing: with 1, RKT_NO_TOOLCHAIN set, or as if
# all were well, RKT_SILENT_TOOLCHAIN set.
# Packaging, as bin/install-test asks it, it says which of RKT_ASKED a record
# spares there, and writes an archive of nothing, which its installer test passes.
# Told to leave its own checks for later, it names RKT_LATER's.

# DIR, a new folder: the app, its Makefile the shared file and then LINES,
# committed. Usage: rkt_gate_app DIR LINE...
rkt_gate_app() {
  local rkt_at="$1" rkt_kit="$1/vendor/ReleaseKit"
  shift
  mkdir -p "$rkt_at/bin" "$rkt_kit/bin" "$rkt_kit/scripts" "$rkt_kit/test"
  command ln -s "$rkt_root"/scripts/* "$rkt_kit/scripts/"
  command ln -s "$rkt_root"/{Package.swift,Sources} "$rkt_kit/"
  command ln -s "$rkt_root"/bin/{clean-env,full-check,two-stage,test-limit,keychain-list-guard,install-test} "$rkt_kit/bin/"
  ln -s "$rkt_root/releasekit.mk" "$rkt_kit/releasekit.mk"
  ln -s /usr/bin/true "$rkt_kit/test/installer"
  printf '%s\n' v0.0.0 0123456789012345678901234567890123456789 >"$rkt_kit/VERSION"
  : >"$rkt_at/install.sh"
  printf '%s\n' '#!/bin/dash' \
    'if [ "$1" = --toolchain ]; then [ -z "$RKT_NO_TOOLCHAIN" ] || exit 1; [ -z "$RKT_SILENT_TOOLCHAIN" ] || exit 0; echo "a stand-in toolchain"; exit; fi' \
    'for gate in $RKT_ASKED; do' \
    '  if "${0%/*}/../vendor/ReleaseKit/scripts/gate-record" --has "$gate"; then echo "spared: $gate"; else echo "run: $gate"; fi' \
    'done' \
    'if [ -n "$RK_INSTALL_TEST_GATES_LATER" ]; then for gate in $RKT_LATER; do echo "$gate"; done >"$RK_INSTALL_TEST_GATES_LATER"; fi' \
    'mkdir -p "$5" && : >"$5/example.tar.gz"' >"$rkt_at/bin/package"
  chmod +x "$rkt_at/bin/package"
  # dash, or make starts /bin/sh, its own, for a line, which can take seconds.
  printf '%s\n' 'SHELL := /bin/dash' 'include vendor/ReleaseKit/releasekit.mk' "$@" >"$rkt_at/Makefile"
  rkt_git -C "$rkt_at" init -q
  rkt_git -C "$rkt_at" add -A
  rkt_git -C "$rkt_at" commit -qm "a stand-in app"
}
# How many times the last output holds TEXT. Usage: rkt_times TEXT
rkt_times() {
  local rkt_all rkt_n=0
  rkt_all="$(<"$rkt_tmp/out")"
  while [[ "$rkt_all" == *"$1"* ]]; do
    rkt_all="${rkt_all#*"$1"}"
    rkt_n=$((rkt_n + 1))
  done
  echo "$rkt_n"
}
