#!/usr/bin/perl
# What test-limit-spec's runs are made of, and how it waits for them and judges
# them: one program that forks and seldom starts another, since starting one is
# what a spec's time goes on. Every process here ends by itself once its case's
# folder has gone, so the spec ends nothing by its number.
#
#   runs.pl case -- COMMAND...     becomes COMMAND in a group of its own, what it
#                                  says in the case's out and err, beside three
#                                  that are none of its run's ("bystanders"): one
#                                  in COMMAND's own group, one in a group of its
#                                  own, and one that holds the run's mark open,
#                                  under another number ("held" is there once it
#                                  does)
#   runs.pl SHAPE NAME [WORD]...   processes of a run, noted under NAME (below)
#   runs.pl until FILE             ends once FILE is there
#   runs.pl ready WHAT...          waits for each WHAT: "pids CASE N", N noted in
#                                  all, each then kept in CASE/began with its
#                                  start, parent and group; "looked CASE NAMES", a
#                                  look of the run's has seen each of NAMES', and
#                                  fails once three looks have not; "gone CASE",
#                                  none but the bystanders runs; "file PATH";
#                                  "empty DIR"; "says FILE TEXT"
#   runs.pl left CASE...           CASE/left/NAME: what still runs of each NAME,
#                                  "stopped" after one held suspended
#
# The case's folder is RKT_CASE, and a process notes itself in its pids/NAME.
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
# Waits out its case, an hour at most.
sub rest { for (1 .. 7200) { exit if !-d "$case/pids"; select undef, undef, undef, 0.5 } exit }
sub deaf { $SIG{$_} = 'IGNORE' for qw(TERM INT HUP) }
sub until_there { for (1 .. 72000) { exit if !-d "$case/pids"; return if -e $_[0]; select undef, undef, undef, 0.05 } exit 1 }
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
  # Both, and its parent gone, once a look has seen it.
  'closes-leaves' => sub {
    my $name = shift;
    if (fork) { until_there("$case/looked"); exit }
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
  # A daemon's: a session of its own and every file closed, with two below it.
  # WORD is for its command line. Its $0 is left alone: ps would show a
  # shortened one followed by the environment.
  daemon => sub {
    my $name = shift;
    POSIX::setsid(); closes(); deaf();
    note($name);
    pair($name) if !fork;
    rest();
  },
);

# PID to its state, start, parent and group.
sub table {
  local $ENV{LC_ALL} = 'C';
  local $ENV{TZ} = 'UTC0';
  my %at;
  open my $ps, '-|', '/bin/ps', '-A', '-o', 'pid=,ppid=,pgid=,stat=,lstart=' or exit 1;
  while (<$ps>) { my ($pid, $up, $group, $state, @start) = split; $at{$pid} = [$state, join('_', @start), $up, $group] }
  return \%at;
}
sub lines { open my $in, '<', $_[0] or return; chomp(my @lines = <$in>); return @lines }
sub names { map { s{.*/}{}r } glob "$_[0]/pids/*" }
# NAME's processes that still run, each by when it started once that is kept.
sub living {
  my ($case, $name, $at) = @_;
  my %began = map { (split)[0, 1] } lines("$case/began/$name");
  return grep { $at->{$_} && $at->{$_}[0] !~ /^Z/ && (!$began{$_} || $began{$_} eq $at->{$_}[1]) } lines("$case/pids/$name");
}
# Each look renames a new file to seen, so a new inode is a new look.
my %looks;
# 1 when it is so, 0 when not yet, -1 when it never will be.
sub is_so {
  my ($kind, $of, $more) = @_;
  if ($kind eq 'pids') {
    return 0 if $more > map { lines("$of/pids/$_") } names($of);
    my $at = table();
    for my $name (names($of)) {
      open my $out, '>', "$of/began/$name" or exit 1;
      print $out join(' ', $_, @{ $at->{$_} || ['', 'gone', 0, 0] }[1 .. 3]), "\n" for lines("$of/pids/$name");
    }
    return 1;
  }
  if ($kind eq 'looked') {
    my ($file) = glob "$of/tmp/test-limit.*/seen";
    my $inode = $file && (stat $file)[1] or return 0;
    my $saw = $looks{$of} ||= [$inode, 0];
    @$saw = ($inode, $saw->[1] + 1) if $saw->[0] != $inode;
    my %seen = map { $_ => 1 } lines($file);
    for (map { lines("$of/began/$_") } split ' ', $more) {
      my ($pid, $start) = split;
      return $saw->[1] < 3 ? 0 : -1 if !$seen{"seen $pid $start"};
    }
    return 1;
  }
  if ($kind eq 'gone') { my $at = table(); return !grep { $_ ne 'bystanders' && living($of, $_, $at) } names($of) }
  if ($kind eq 'file') { return -e $of ? 1 : 0 }
  if ($kind eq 'empty') { my @in = glob "$of/*"; return @in ? 0 : 1 }
  if ($kind eq 'says') { return (grep { $_ eq $more } lines($of)) ? 1 : 0 }
  die "runs.pl: no wait is called $kind\n";
}

if ($what eq 'case') {
  shift @words;
  # Started in the background, where a shell has INT and QUIT ignored.
  $SIG{$_} = 'DEFAULT' for qw(INT QUIT);
  setpgrp 0, 0;
  # Before any fork, so none of them holds the spec's own output open.
  open STDOUT, '>', "$case/out" or exit 1;
  open STDERR, '>', "$case/err" or exit 1;
  if (!fork) { note('bystanders'); rest() }
  if (!fork) {
    exit if fork;
    setpgrp 0, 0;
    note('bystanders');
    rest();
  }
  if (!fork) {
    exit if fork;
    setpgrp 0, 0;
    note('bystanders');
    my @mark;
    for (1 .. 72000) { last if (@mark = glob "$case/tmp/test-limit.*/mark") || !-d "$case/pids"; select undef, undef, undef, 0.05 }
    # A run may be over, its mark gone with it, before this has looked.
    my $held;
    touch("$case/held") if @mark && open $held, '<', $mark[0];
    rest();
  }
  exec { $words[0] } @words or exit 127;
} elsif ($what eq 'until') {
  until_there($words[0]);
} elsif ($what eq 'ready') {
  # Ten minutes at least for all of them: a guard against a hang alone.
  my $turns = 12000;
  while (@words) {
    my @wait = splice @words, 0, $words[0] =~ /^(pids|looked|says)$/ ? 3 : 2;
    my $so;
    until ($so = is_so(@wait)) {
      if (!$turns--) { print STDERR "        timed out waiting for: @wait\n"; exit 1 }
      select undef, undef, undef, 0.05;
    }
    if ($so < 0) { print STDERR "        three looks have not seen them: @wait\n"; exit 1 }
  }
} elsif ($what eq 'left') {
  my $at = table();
  for my $of (@words) {
    for my $name (names($of)) {
      open my $out, '>', "$of/left/$name" or exit 1;
      print $out $_, ($at->{$_}[0] =~ /^T/ ? ' stopped' : ''), "\n" for living($of, $name, $at);
    }
  }
} elsif ($shape{$what}) {
  $shape{$what}->(@words);
} else {
  die "runs.pl: nothing here is called $what\n";
}
