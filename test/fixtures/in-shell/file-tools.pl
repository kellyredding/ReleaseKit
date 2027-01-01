#!/usr/bin/perl
# The file tools a script under test calls, all done by this one process, so a
# script that would start a hundred programs starts none: starting one is what a
# spec's time goes on. test/lib/in-shell.sh starts it, and its functions ask it.
#
# A request is the number of its words, then each: the caller's folder, its
# umask, the tool, its arguments. The answer is a status, what the tool prints
# and what it says on stderr. Every part of both ends with a NUL.
#
# It does only the forms it knows, as macOS's own tools do them, and answers
# "real" to any other, for the caller to start the tool itself. in-shell-spec
# holds each form to the tool. It removes and writes only in FOLDER, the spec's own
# scratch folder: any other place is "real" too, so the rm on PATH, and whatever a
# person or a tool has put before it to check what is removed, still has its say.
# Usage: file-tools.pl FOLDER
use strict;
use warnings;
use Cwd ();
use Digest::SHA;
use Fcntl qw(:mode O_CREAT O_EXCL O_WRONLY);
use POSIX ();

$| = 1;
binmode $_ for *STDIN, *STDOUT;
$/ = "\0";
my $said;
my $err;

sub fails { $err .= "$_[0]\n"; return 1 }
sub in_folder { my ($from, $to) = @_; return $to unless -d $to; $from =~ s{/+\z}{}; $from =~ s{.*/}{}; $to =~ s{/+\z}{}; return "$to/$from" }
my $own = Cwd::abs_path($ARGV[0]) or die "file-tools.pl: no folder $ARGV[0]\n";
# Whether each path is in that folder, or is it, by where its own folder really is.
sub ours {
  for my $at (@_) {
    my ($up, $name) = $at =~ m{\A(?:(.*)/)?([^/]+)/*\z}s or return 0;
    return 0 if $name eq '.' || $name eq '..';
    $up = !defined $up ? '.' : length $up ? $up : '/';
    # A folder that isn't there: the nearest one above it that is.
    while (!-d $up) { return 0 unless $up =~ s{/+[^/]*\z}{} && length $up && $up !~ m{(?:\A|/)\.\.\z} }
    my $real = Cwd::abs_path($up) // return 0;
    return 0 unless "$real/$name" eq $own || "$real/" =~ m{\A\Q$own\E/};
  }
  return 1;
}
sub there { return defined((lstat $_[0])[0]) }

sub copy_bytes {
  my ($from, $to, $mode) = @_;
  open my $in, '<:raw', $from or return fails("cp: $from: $!");
  return fails("cp: $from is a directory (not copied).") if -d $in;
  $mode = (stat $in)[2] & 0777 unless defined $mode;
  sysopen my $out, $to, O_WRONLY | O_CREAT, $mode or return fails("cp: $to: $!");
  truncate $out, 0;
  local $/;
  print {$out} scalar <$in>;
  close $out or return fails("cp: $to: $!");
  return 0;
}
sub copy_tree {
  my ($from, $to) = @_;
  if (-l $from) { return symlink(readlink $from, $to) ? 0 : fails("cp: $to: $!") }
  return copy_bytes($from, $to) unless -d $from;
  my $mode = (stat $from)[2] & 07777;
  my $made = mkdir $to, 0700;
  return fails("cp: $to: $!") unless $made || -d $to;
  opendir my $d, $from or return fails("cp: $from: $!");
  my $bad = 0;
  for my $name (grep { $_ ne '.' && $_ ne '..' } readdir $d) { $bad |= copy_tree("$from/$name", "$to/$name") }
  chmod $mode & ~umask, $to if $made;
  return $bad;
}
sub remove_tree {
  my ($at) = @_;
  return unlink($at) ? 0 : fails("rm: $at: $!") if -l $at || !-d $at;
  opendir my $d, $at or return fails("rm: $at: $!");
  my $bad = 0;
  for my $name (grep { $_ ne '.' && $_ ne '..' } readdir $d) { $bad |= remove_tree("$at/$name") }
  return $bad if $bad;
  return rmdir($at) ? 0 : fails("rm: $at: $!");
}
sub make_parents {
  my ($at) = @_;
  return 0 if -d $at;
  my ($up) = $at =~ m{\A(.+)/[^/]+/*\z};
  if (defined $up) { my $bad = make_parents($up); return $bad if $bad }
  return mkdir($at, 0777) || -d $at ? 0 : fails("mkdir: $at: $!");
}
sub change_mode {
  my ($how, $at, $deep) = @_;
  return fails("chmod: $at: $!") unless -e $at;
  my $mode = (stat _)[2] & 07777;
  my $to = $how eq 'go-w' ? $mode & ~022 : $how eq '+x' ? $mode | (0111 & ~umask) : oct $how;
  return fails("chmod: $at: $!") unless chmod $to, $at;
  return 0 unless $deep && -d $at;
  opendir my $d, $at or return fails("chmod: $at: $!");
  my $bad = 0;
  for my $name (grep { $_ ne '.' && $_ ne '..' } readdir $d) { $bad |= change_mode($how, "$at/$name", 1) unless -l "$at/$name" }
  return $bad;
}
sub sum_of { my ($bits, $at) = @_; my $sum = eval { Digest::SHA->new($bits)->addfile($at, 'b')->hexdigest }; return $sum }

# A gzipped archive's files, folders and links, as bsdtar writes one.
sub unpack_archive {
  my ($from, $to) = @_;
  require IO::Uncompress::Gunzip;
  my $all;
  return fails("tar: Error opening archive: $from") unless -f $from && IO::Uncompress::Gunzip::gunzip($from => \$all, Transparent => 0) && length $all;
  my ($at, $long) = (0, undef);
  while ($at + 512 <= length $all) {
    my $head = substr $all, $at, 512;
    last if $head =~ /\A\0+\z/;
    my ($name, $mode, $size, $kind, $link, $magic, $prefix) = unpack 'Z100 A8 x16 A12 x20 a1 Z100 a8 x80 Z155', $head;
    return fails("tar: Unrecognized archive format") unless $magic =~ /\Austar/;
    ($size) = map { oct } $size =~ /([0-7]+)/;
    my $body = substr $all, $at + 512, $size;
    $at += 512 + 512 * POSIX::ceil($size / 512);
    if ($kind eq 'x') { $long = $1 if $body =~ /^\d+ path=(.*)$/m; next }
    return undef unless $kind =~ /\A[0\x005 2]\z/;
    $name = defined $long ? $long : length $prefix ? "$prefix/$name" : $name;
    $long = undef;
    return undef if $name =~ m{\A/|(?:\A|/)\.\.(?:/|\z)};
    $name =~ s{/+\z}{};
    ($mode) = map { oct($_) & 0777 & ~umask } $mode =~ /([0-7]+)/;
    my $put = "$to/$name";
    if ($kind eq '5') { make_parents($put); chmod $mode, $put; next }
    my ($up) = $put =~ m{\A(.*)/}; make_parents($up); unlink $put;
    if ($kind eq '2') { symlink $link, $put or return fails("tar: $put: $!"); next }
    open my $out, '>:raw', $put or return fails("tar: $put: $!");
    print {$out} $body; close $out; chmod $mode, $put;
  }
  return 0;
}

# What `plutil -extract KEY raw` says of a JSON file's own field, or nothing.
sub json_field {
  my ($key, $at, $string) = @_;
  require JSON::PP;
  open my $in, '<:raw', $at or return 1;
  local $/;
  my $held = eval { JSON::PP->new->decode(scalar <$in>) };
  # plutil reads property lists and looser JSON too: the real one answers those.
  return undef unless ref $held eq 'HASH';
  return 1 unless exists $held->{$key};
  my $value = $held->{$key};
  if (JSON::PP::is_bool($value)) { return 1 if $string; $said = ($value ? 'true' : 'false') . "\n"; return 0 }
  return undef if ref $value || !defined $value;
  # A number, and not a string, when JSON writes it back without quotes.
  return 1 if $string && JSON::PP->new->allow_nonref->encode($value) !~ /\A"/;
  return undef if $value =~ /[^\x20-\x7e]/;
  $said = "$value\n";
  return 0;
}

# The installer's own look at what is left of a record outside its strings.
my $outside = q{s/"([^"\[:cntrl:]]|\\\\["\/bfnrtu])*"//g; s/true|false|null//g};

my %tool = (
  mv => sub {
    shift @_ if @_ && $_[0] eq '-f';
    return undef unless @_ == 2 && $_[0] !~ /\A-/ && ours(@_);
    my ($from, $to) = ($_[0], in_folder(@_));
    return fails("mv: rename $from to $to: No such file or directory") unless there($from);
    return rename($from, $to) ? 0 : fails("mv: rename $from to $to: $!");
  },
  rm => sub {
    my $how = shift;
    return undef unless $how =~ /\A-(?:f|rf|fr)\z/ && !grep({ /\A-|\A\z/ } @_) && ours(@_);
    my $bad = 0;
    for my $at (@_) {
      next unless there($at);
      if ($how eq '-f' && -d _) { $bad |= fails("rm: $at: is a directory"); next }
      $bad |= remove_tree($at);
    }
    return $bad;
  },
  mkdir => sub {
    my $parents = $_[0] eq '-p' ? shift : '';
    return undef if !@_ || grep { /\A-|\A\z/ } @_;
    my $bad = 0;
    for my $at (@_) { $bad |= $parents ? make_parents($at) : mkdir($at, 0777) ? 0 : fails("mkdir: $at: $!") }
    return $bad;
  },
  rmdir => sub {
    return undef if !@_ || grep({ /\A-|\A\z/ } @_) || !ours(@_);
    my $bad = 0;
    for my $at (@_) { $bad |= rmdir($at) ? 0 : fails("rmdir: $at: $!") }
    return $bad;
  },
  ln => sub {
    my $how = $_[0] =~ /\A-(.*)/ ? do { shift; $1 } : '';
    return undef unless @_ == 2 && $how =~ /\A(?:|s|sfn)\z/ && ours($_[1]);
    my ($from, $to) = @_;
    $to = in_folder($from, $to) unless $how eq 'sfn' && -l $to;
    unlink $to if $how eq 'sfn' && there($to) && !-d _;
    return ($how ? symlink($from, $to) : link($from, $to)) ? 0 : fails("ln: $to: $!");
  },
  cp => sub {
    my $deep = $_[0] =~ /\A-c?R\z/ ? shift : '';
    return undef unless @_ == 2 && $_[0] !~ /\A-/ && ours($_[1]);
    my $to = in_folder(@_);
    return fails("cp: $_[0]: No such file or directory") unless there($_[0]);
    return $deep ? copy_tree($_[0], $to) : copy_bytes($_[0], $to);
  },
  chmod => sub {
    my $deep = $_[0] eq '-R' ? shift : '';
    my $how = shift;
    return undef unless defined $how && $how =~ /\A(?:[0-7]{3}|go-w|\+x)\z/ && @_ && !grep({ /\A-|\A\z/ } @_) && ours(@_);
    my $bad = 0;
    for my $at (@_) { $bad |= change_mode($how, $at, $deep) }
    return $bad;
  },
  cmp => sub {
    return undef unless @_ == 3 && shift eq '-s' && !grep { $_ eq '-' } @_;
    my @held;
    for my $at (@_) {
      open my $in, '<:raw', $at or return 2;
      return 2 if -d $in;
      local $/;
      push @held, scalar(<$in>) // '';
    }
    return $held[0] eq $held[1] ? 0 : 1;
  },
  install => sub {
    return undef unless @_ == 4 && $_[0] eq '-m' && $_[1] =~ /\A[0-7]{3}\z/ && ours($_[3]);
    my (undef, $mode, $from, $to) = @_;
    $to = in_folder($from, $to);
    unless (-f $from) { fails("install: $from: No such file or directory"); return 71 }
    unlink $to;
    my $bad = copy_bytes($from, $to, 0600);
    return $bad || (chmod(oct $mode, $to) ? 0 : fails("install: $to: $!"));
  },
  mktemp => sub {
    return undef unless @_ == 2 && $_[0] eq '-d' && $_[1] =~ /\A(.*?)X{6,}\z/s;
    my @letters = ('a' .. 'z', 'A' .. 'Z', 0 .. 9);
    for (1 .. 100) {
      my $at = $1 . join '', map { $letters[rand @letters] } 1 .. 6;
      if (mkdir $at, 0700) { $said = "$at\n"; return 0 }
    }
    return fails("mktemp: mkdtemp failed on $_[1]: $!");
  },
  tar => sub { return @_ == 4 && $_[0] eq '-xzf' && $_[2] eq '-C' && ours($_[3]) ? unpack_archive($_[1], $_[3]) : undef },
  shasum => sub {
    return undef unless @_ >= 3 && $_[0] eq '-a' && $_[1] =~ /\A(?:1|256)\z/ && !grep { /\A-./ } $_[-1];
    my (undef, $bits, @rest) = @_;
    if (@rest == 1) {
      my $sum = sum_of($bits, $rest[0]);
      return fails("shasum: $rest[0]: $!") unless defined $sum;
      $said = "$sum  $rest[0]\n";
      return 0;
    }
    return undef unless @rest == 2 && $rest[0] eq '-c';
    open my $in, '<:raw', $rest[1] or return fails("shasum: $rest[1]: $!");
    local $/ = "\n";
    my $bad = 0;
    while (my $line = <$in>) {
      return undef unless $line =~ /\A([0-9a-f]{40,64})  (.+)\n?\z/;
      my ($want, $at) = ($1, $2);
      my $sum = sum_of($bits, $at);
      my $good = defined $sum && $sum eq $want;
      $said .= "$at: " . ($good ? 'OK' : defined $sum ? 'FAILED' : 'FAILED open or read') . "\n";
      $bad = 1 unless $good;
    }
    return $bad;
  },
  plutil => sub {
    return undef unless @_ >= 6 && $_[0] eq '-extract' && $_[1] =~ /\A\w+\z/ && $_[2] eq 'raw';
    my (undef, $key, undef, @rest) = @_;
    my $string = $rest[0] eq '-expect' ? splice(@rest, 0, 2) eq 'string' : 0;
    return undef unless @rest == 4 && "@rest[0 .. 2]" eq '-o - --';
    return json_field($key, $rest[3], $string);
  },
  stat => sub {
    return undef unless @_ == 3 && $_[0] eq '-f' && $_[1] =~ /\A%(?:m|Lp)\z/;
    my @held = lstat $_[2] or return fails("stat: $_[2]: stat: $!");
    $said = ($_[1] eq '%m' ? $held[9] : sprintf '%o', $held[2] & 0777) . "\n";
    return 0;
  },
  date => sub {
    return undef unless @_ == 3 && $_[0] eq '-r' && $_[1] =~ /\A\d+\z/ && $_[2] =~ /\A\+(.*)/s;
    $said = POSIX::strftime($1, localtime $_[1]) . "\n";
    return 0;
  },
  # The one sed the server does: what it prints goes to a pipe.
  sed => sub {
    return undef unless @_ == 3 && $_[0] eq '-E' && $_[1] eq $outside;
    open my $in, '<:raw', $_[2] or return fails("sed: $_[2]: $!");
    local $/ = "\n";
    while (my $line = <$in>) {
      $line =~ s/"(?:[^"\\\x00-\x1f\x7f]|\\["\/\\bfnrtu])*"//g;
      $line =~ s/true|false|null//g;
      return undef if $line =~ /\0/;
      $said .= $line;
    }
    return 0;
  },
  # Not a tool: the first COUNT bytes of FROM as TO, a copy cut short.
  'cut-short' => sub {
    open my $in, '<:raw', $_[1] or return fails("$_[1]: $!");
    read $in, my $held, $_[0];
    open my $out, '>:raw', $_[2] or return fails("$_[2]: $!");
    print {$out} $held;
    return close($out) ? 0 : 1;
  },
);

while (defined(my $count = <STDIN>)) {
  chomp $count;
  my @word = map { my $w = <STDIN>; exit unless defined $w; chomp $w; $w } 1 .. $count;
  my ($folder, $umask, $name, @args) = @word;
  ($said, $err) = ('', '');
  my $status;
  if ($tool{$name} && @args && chdir $folder) {
    umask oct $umask;
    $status = $tool{$name}->(@args);
  }
  print defined $status ? "$status\0$said\0$err\0" : "real\0\0\0";
}
