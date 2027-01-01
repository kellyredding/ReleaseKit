# shellcheck shell=bash
# One at a time over FILE's lock, on descriptor 8, which this shell and all it
# starts hold until the last of them ends, however it ends. Taking another
# lets go of the one before. Usage: rk_lock FILE WHAT
rk_lock() {
  mkdir -p "$(dirname "$1")"
  exec 8>"$1" || { echo "couldn't lock $1" >&2; return 1; }
  /usr/bin/perl -e 'use Fcntl ":flock"; open(my $f, ">&=", 8) or exit 1; flock($f, LOCK_EX | LOCK_NB) and exit 0;
    print STDERR "Waiting for another $ARGV[0] in this checkout\n"; flock($f, LOCK_EX) or exit 1' "$2" \
    || { echo "couldn't lock $1" >&2; return 1; }
}
