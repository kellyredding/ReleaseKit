# shellcheck shell=bash
# One at a time over FILE's lock, on descriptor 8, which this shell and all it
# starts hold until the last of them ends, however it ends. Taking another
# lets go of the one before. Asked for from inside the process that holds it,
# which ends only after this one, it fails rather than wait for ever: FILE
# holds the id of the shell that took it, and a waiter looks for that among the
# processes that started it. Usage: rk_lock FILE WHAT
rk_lock() {
  mkdir -p "$(dirname "$1")"
  # Opened without emptying it, or a waiter would wipe the holder's id.
  exec 8<>"$1" || { echo "couldn't lock $1" >&2; return 1; }
  # shellcheck disable=SC2016 # perl's own
  /usr/bin/perl -e '
    use strict;
    use Fcntl ":flock";
    my ($file, $what) = @ARGV;
    open(my $f, "+<&=", 8) or exit 1;
    # Held from before the lock is taken until the id is written, and while one is
    # read, so the id read is always that of whoever took the lock last.
    open(my $door, "<", $file =~ m{^(.*)/}s ? $1 || "/" : ".") or exit 1;
    my (%above, $looked, $said);
    while (1) {
      flock($door, LOCK_EX) or exit 1;
      last if flock($f, LOCK_EX | LOCK_NB);
      $!{EWOULDBLOCK} or exit 1;
      my $held = "";
      sysseek($f, 0, 0);
      sysread($f, $held, 32);
      my $when = (stat $f)[9];
      flock($door, LOCK_UN);
      # Each process above the shell that asks, and when it began.
      if (!$looked++) {
        my %all;
        my $now = time;
        for (`/bin/ps -axo pid=,ppid=,etime=`) {
          my ($pid, $up, $age) = split;
          my ($s, $m, $h, $d) = reverse split /[-:]/, $age;
          $all{$pid} = [$up, $now - $s - 60 * $m - 3600 * ($h // 0) - 86400 * ($d // 0)];
        }
        my $pid = ($all{getppid()} || [0])->[0];
        while ($pid > 1 && $all{$pid} && !$above{$pid}) { $above{$pid} = $all{$pid}[1]; $pid = $all{$pid}[0] }
      }
      # Ids are used again, so one counts only for a process that had begun when it
      # was written, by clocks of whole seconds.
      my $holder = $held =~ /^(\d+)\n/ ? $1 : 0;
      if ($above{$holder} && $above{$holder} <= $when + 2) {
        print STDERR "couldn\x27t lock $file for a $what: one that started it holds that until it ends (process $holder), so this would wait for ever\n";
        exit 2;
      }
      if (!$said++) {
        my $line = "Waiting for another $what in this checkout\n";
        # A job of bin/package says it on descriptor 3 too, its terminal, since a log is
        # shown only once it fails. By number: a handle on it would close it after.
        if ($ENV{RK_PACKAGE_RUN}) { local $SIG{PIPE} = "IGNORE"; require POSIX; POSIX::write(3, $line, length $line) }
        print STDERR $line;
      }
      select(undef, undef, undef, 0.2);
    }
    truncate($f, 0);
    sysseek($f, 0, 0);
    syswrite($f, getppid() . "\n") or exit 1;' "$1" "$2" \
    || { [ $? = 2 ] || echo "couldn't lock $1" >&2; return 1; }
}

# Whose build is at PATH, in a record beside it: the bin/package run that made
# it, or nothing. A build calls it before it touches PATH, and with "passed" as
# its last step. Usage: rk_made PATH [passed]
rk_made_record() { printf '%s/.%s.made\n' "$(dirname "$1")" "$(basename "$1")"; }
rk_made() { mkdir -p "$(dirname "$1")" && printf '%s\n' "${2:+${RK_PACKAGE_RUN:-}}" >"$(rk_made_record "$1")"; }
