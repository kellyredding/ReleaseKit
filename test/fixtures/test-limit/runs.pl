#!/usr/bin/perl
# The shapes a run's processes take, for LimitTests and KeeperTests in
# Tests/ReleaseToolsTests:
#
#   runs.pl SHAPE NAME [WORD]...
#
# Each process notes its number in $RKT_CASE/pids/NAME, and ends by itself once
# its case's folder has gone.
use strict;
use warnings;
use POSIX ();

my ($what, @words) = @ARGV;
my $case = $ENV{RKT_CASE};

sub note {
  my $name = shift;
  open my $out, '>>', "$case/pids/$name" or exit 1;
  syswrite $out, "$$\n";
  close $out;
}
# Waits out its case, ten minutes at most.
sub rest { for (1 .. 1200) { exit if !-d "$case/pids"; select undef, undef, undef, 0.5 } exit }
sub deaf { $SIG{$_} = 'IGNORE' for qw(TERM INT HUP) }
sub closes { POSIX::close($_) for 3 .. 255 }
sub touch { open my $out, '>', $_[0] }
# This process and one below it, both noted.
sub pair { my $name = shift; note($name); if (!fork) { note($name) } rest() }

my %shape = (
  rest => sub { pair(@_) },
  deaf => sub { deaf(); pair(@_) },
  # Its parent has gone.
  orphan => sub { exit if fork; deaf(); pair(@_) },
  # In a session of its own, so a group too, and its parent gone.
  'leaves-group' => sub { exit if fork; POSIX::setsid(); deaf(); pair(@_) },
  # Every file but the three closed, in a session of its own, its parent there.
  'closes-files' => sub {
    my $name = shift;
    if (!fork) { POSIX::setsid(); closes(); deaf(); pair($name) }
    wait;
  },
  # Both, and its parent gone, once a look has seen it ("looked").
  'closes-leaves' => sub {
    my $name = shift;
    if (fork) { for (1 .. 12000) { exit if !-d "$case/pids" || -e "$case/looked"; select undef, undef, undef, 0.05 } exit }
    POSIX::setsid(); closes(); deaf();
    note($name);
    if (!fork) { note($name); rest() }
    select undef, undef, undef, 0.05 while getppid() != 1 && -d "$case/pids";
    touch("$case/orphaned");
    rest();
  },
  # As one that Swift's Process starts, which starts another and ends at once:
  # every file closed, a group whose first process has gone, and no parent.
  'starter-gone' => sub {
    my $name = shift;
    setpgrp 0, 0;
    closes();
    exit if fork;
    deaf();
    pair($name);
  },
  # A program that makes a daemon of itself as it starts: no parent, a session of its
  # own and every file closed before any look.
  detached => sub {
    my $name = shift;
    exit if fork;
    POSIX::setsid(); closes(); deaf();
    exit if fork;
    pair($name);
  },
  # Its parent gone, and waiting for good on a pipe no one writes, by a program that
  # can't end by itself: the alarm it keeps does, ten minutes on.
  pipe => sub {
    my $name = shift;
    exit if fork;
    deaf();
    POSIX::mkfifo("$case/$name.pipe", 0600);
    alarm 600;
    note($name);
    exec '/bin/cat', "$case/$name.pipe";
  },
  # A daemon's: a session of its own and every file closed, with two below it.
  # WORD is for its command line.
  daemon => sub {
    my $name = shift;
    POSIX::setsid(); closes(); deaf();
    note($name);
    pair($name) if !fork;
    rest();
  },
);

die "runs.pl: nothing here is called $what\n" if !$shape{$what};
$shape{$what}->(@words);
