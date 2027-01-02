#!/usr/bin/perl
# The file tools a script under test calls, all done by this one process, so a
# script that would start a hundred programs starts none: starting one is what a
# spec's time goes on. test/lib/in-shell.sh starts it, and its functions ask it.
#
# A request is a \3, "ask " and its id, the number of words that follow, then each:
# the caller's folder, its umask, the tool, its arguments. The answer is that id, a
# status, what the tool prints and what it says on stderr. Every part of both ends
# with a NUL. A caller can be killed partway through asking, so a \3 always begins a
# request, and drops one that isn't whole.
#
# It does only the forms it knows, as macOS's own tools do them, and answers
# "real" to any other, for the caller to start the tool itself. in-shell-spec
# holds each form to the tool.
#
# What it removes, makes or changes is always below FOLDER, the spec's own scratch
# folder, and only where the path says so plainly (`plain`): no part of it below
# FOLDER is a link, . or .., and it ends in no slash. A file it writes to or chmods
# has one name alone, since a hard link's other may be outside. Anything else is
# "real", so a wrapper put first on PATH to check what rm removes has its say.
#   - In a tree, a link is removed or copied as a link, and chmod -R leaves it.
#   - cp -R makes a new folder, and tar fills an empty one: no other.
#   - rm, and ln -sfn in a link's place, take a path that is a link itself.
# What it only reads may be anywhere, but is a file or a folder, and nothing of
# /dev, which would be this process's own. A source that is or holds its own target
# is "real" too. No copy carries extended attributes, which ditto and cp do: a case
# about one, a quarantine say, needs the real tool.
# Usage: file-tools.pl FOLDER, its whole path
use strict;
use warnings;
use Cwd ();
use Digest::SHA;
use Fcntl qw(:mode O_CREAT O_EXCL O_WRONLY);
use POSIX ();
use Time::HiRes ();

$| = 1;
binmode $_ for *STDIN, *STDOUT;
$/ = "\0";
my $said;
my $err;

sub fails { $err .= "$_[0]\n"; return 1 }
sub in_folder { my ($from, $to) = @_; return $to unless -d $to; $from =~ s{/+\z}{}; $from =~ s{.*/}{}s; $to =~ s{/+\z}{}; return "$to/$from" }
sub there { return defined((lstat $_[0])[0]) }
# Whether two paths are one file, as it is found following links.
sub same_file { my ($one, $other) = map { join ' ', (stat $_)[0, 1] } grep { -e } @_; return defined $other && $one eq $other }
# The caller's folder, whatever it asks.
my $folder = '';
# Whether each path can be read here: a file or a folder, or nothing at all, which
# the tool says. Read from a pipe, or from stdin, this process would wait for good.
sub readable {
  for my $at (@_) {
    return 0 if $at eq '-' || ($at =~ m{\A/} ? $at : "$folder/$at") =~ m{(?:\A|/)dev/};
    return 0 if there($at) && !-f $at && !-d $at;
  }
  return 1;
}
# ...and all in it, a link being only itself.
sub readable_each {
  my ($at) = @_;
  return 1 if -l $at || -f _;
  return 0 unless -d _;
  opendir my $d, $at or return 0;
  for my $name (grep { $_ ne '.' && $_ ne '..' } readdir $d) { return 0 unless readable_each("$at/$name") }
  return 1;
}
# Usage: into_itself(FROM, TO): TO is FROM, or somewhere in it.
sub into_itself {
  my ($from, $to) = @_;
  $to = "$folder/$to" unless $to =~ m{\A/};
  do { return 1 if same_file($from, $to) } while $to =~ s{/+[^/]*\z}{} && length $to;
  return 0;
}

# FOLDER as given and as it really is, since a caller's own folder may be either.
my $given = $ARGV[0] // '';
$given =~ tr{/}{}s;
$given =~ s{/\z}{};
# abs_path takes an empty path for the current folder.
my $own = $given =~ m{\A/} ? Cwd::abs_path($given) : undef;
die "file-tools.pl: needs the spec's own scratch folder, by its whole path\n" unless defined $own && $own ne '/' && -d $own;
my $own_is = join ' ', (stat $own)[0, 1];

# Usage: plain(PATH, whether PATH may itself be a link)
sub plain {
  my ($at, $link_too) = @_;
  $at = "$folder/$at" unless $at =~ m{\A/};
  $at =~ tr{/}{}s;
  my ($top) = grep { 0 == index $at, "$_/" } $given, $own;
  return 0 unless defined $top && $own_is eq join ' ', map { $_ // '' } (stat $top)[0, 1];
  my @part = split m{/}, substr($at, 1 + length $top), -1;
  return 0 if !@part || grep { $_ eq '' || $_ eq '.' || $_ eq '..' } @part;
  while (@part) {
    $top .= '/' . shift @part;
    # Nothing is there yet, so nothing below it is either.
    return $!{ENOENT} || $!{ENOTDIR} ? 1 : 0 unless there($top);
    return $link_too && !@part if -l _;
  }
  return 1;
}
# Usage: one_name(PATH): plain, and a file there has no second name.
sub one_name { my ($at) = @_; return plain($at) && (!there($at) || -d _ || 1 == (lstat _)[3]) }
# Usage: one_name_each(PATH): the files below it too, but for links.
sub one_name_each {
  my ($at) = @_;
  return 1 if -l $at;
  return 1 == (lstat _)[3] unless -d _;
  opendir my $d, $at or return 0;
  for my $name (grep { $_ ne '.' && $_ ne '..' } readdir $d) { return 0 unless one_name_each("$at/$name") }
  return 1;
}

# NEW: TO must not be there yet, not even as a link.
sub copy_bytes {
  my ($from, $to, $mode, $new) = @_;
  open my $in, '<:raw', $from or return fails("cp: $from: $!");
  return fails("cp: $from is a directory (not copied).") if -d $in;
  $mode = (stat $in)[2] & 0777 unless defined $mode;
  sysopen my $out, $to, O_WRONLY | O_CREAT | ($new ? O_EXCL : 0), $mode or return fails("cp: $to: $!");
  truncate $out, 0;
  local $/;
  print {$out} scalar <$in>;
  close $out or return fails("cp: $to: $!");
  return 0;
}
sub copy_tree {
  my ($from, $to) = @_;
  if (-l $from) { return symlink(readlink $from, $to) ? 0 : fails("cp: $to: $!") }
  return copy_bytes($from, $to, undef, 1) unless -d $from;
  my $mode = (stat $from)[2] & 07777;
  mkdir $to, 0700 or return fails("cp: $to: $!");
  opendir my $d, $from or return fails("cp: $from: $!");
  my $bad = 0;
  for my $name (grep { $_ ne '.' && $_ ne '..' } readdir $d) { $bad |= copy_tree("$from/$name", "$to/$name") }
  chmod $mode & ~umask, $to;
  return $bad;
}
# As ditto copies: each mode as it was, whatever the umask, but for a setuid, setgid
# or sticky bit, which it drops, and each date but a link's.
sub copy_exactly {
  my ($from, $to) = @_;
  my $mode = (lstat $from)[2] & 0777;
  my @dates = (Time::HiRes::lstat($from))[8, 9];
  if (-l $from) {
    my $was = umask ~$mode & 0777;
    my $made = symlink readlink($from), $to;
    my $why = $!;
    umask $was;
    return $made ? 0 : fails("ditto: $to: $why");
  }
  my $bad = 0;
  if (-d $from) {
    mkdir $to, 0700 or return fails("ditto: $to: $!");
    opendir my $d, $from or return fails("ditto: $from: $!");
    for my $name (grep { $_ ne '.' && $_ ne '..' } readdir $d) { $bad |= copy_exactly("$from/$name", "$to/$name") }
  } else { $bad = copy_bytes($from, $to, 0600, 1) }
  unless ($bad) { chmod $mode, $to; Time::HiRes::utime($dates[0], $dates[1], $to) }
  return $bad;
}
# Calls EACH with every path at and under AT, a folder before what it holds, and
# what stat calls its kind.
my @kinds = ([S_IFREG, 'Regular File'], [S_IFDIR, 'Directory'], [S_IFLNK, 'Symbolic Link'], [S_IFIFO, 'Fifo File'], [S_IFSOCK, 'Socket']);
sub walk {
  my ($at, $each) = @_;
  my @held = lstat $at or return fails("$at: $!");
  my ($kind) = map { $_->[1] } grep { S_IFMT($held[2]) == $_->[0] } @kinds;
  $each->($at, $kind // 'Something Else');
  return 0 unless S_ISDIR($held[2]);
  opendir my $d, $at or return fails("$at: $!");
  my $bad = 0;
  for my $name (grep { $_ ne '.' && $_ ne '..' } readdir $d) { $bad |= walk("$at/$name", $each) }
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
  my ($up) = $at =~ m{\A(.+)/[^/]+/*\z}s;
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

# A gzipped archive's files, folders and links, as bsdtar writes one: whole, each
# link's name in its header, and with the empty block that ends it.
sub unpack_archive {
  my ($from, $to) = @_;
  require IO::Uncompress::Gunzip;
  my $all;
  return undef unless readable($from);
  return fails("tar: Error opening archive: $from") unless -f $from;
  return undef unless IO::Uncompress::Gunzip::gunzip($from => \$all, Transparent => 0) && length $all;
  my ($at, $long) = (0, undef);
  while (1) {
    return undef if $at + 512 > length $all;
    my $head = substr $all, $at, 512;
    last if $head =~ /\A\0+\z/;
    my ($name, $mode, $size, $kind, $link, $magic, $prefix) = unpack 'Z100 A8 x16 A12 x20 a1 Z100 a8 x80 Z155', $head;
    return undef unless $magic =~ /\Austar/ && $size =~ /\A([0-7]+)\s*\z/;
    $size = oct $1;
    my $body = substr $all, $at + 512, $size;
    return undef if length $body < $size;
    $at += 512 + 512 * POSIX::ceil($size / 512);
    if ($kind eq 'x') {
      return undef if $body =~ /^\d+ linkpath=/m;
      $long = $1 if $body =~ /^\d+ path=(.*)$/m;
      next;
    }
    return undef unless $kind =~ /\A[0\x005 2]\z/;
    $name = defined $long ? $long : length $prefix ? "$prefix/$name" : $name;
    $long = undef;
    return undef if $name =~ m{\A/|(?:\A|/)\.\.(?:/|\z)};
    $name =~ s{/+\z}{};
    ($mode) = map { oct($_) & 0777 & ~umask } $mode =~ /([0-7]+)/;
    my $put = "$to/$name";
    # A link this archive has just made is one too. The real tar then unpacks it
    # all again, over what is there.
    return undef unless plain($put);
    # The real tar closes a folder only once all in it is written.
    return undef if $kind eq '5' && ($mode & 0700) != 0700;
    if ($kind eq '5') { make_parents($put); chmod $mode, $put; next }
    my ($up) = $put =~ m{\A(.*)/}s; make_parents($up); unlink $put;
    if ($kind eq '2') { symlink $link, $put or return fails("tar: $put: $!"); next }
    sysopen my $out, $put, O_WRONLY | O_CREAT | O_EXCL or return fails("tar: $put: $!");
    print {$out} $body; close $out; chmod $mode, $put;
  }
  return 0;
}

# An XML property list that is one dictionary of plain strings, or nothing.
sub flat_plist {
  my ($text) = @_;
  my %held;
  return undef unless $text =~ s{\A<\?xml[^>]*\?>\s*(?:<!DOCTYPE[^>]*>\s*)?<plist version="1\.0">\s*<dict>}{};
  while ($text =~ s{\A\s*<key>([^<&]*)</key>\s*<string>([^<&]*)</string>}{}) { $held{$1} = $2 }
  return $text =~ m{\A\s*</dict>\s*</plist>\s*\z} ? \%held : undef;
}

# What `plutil -extract KEY raw` says of a JSON file's own field, or nothing.
sub json_field {
  my ($key, $at, $string) = @_;
  return undef unless readable($at);
  require JSON::PP;
  open my $in, '<:raw', $at or return 1;
  local $/;
  my $text = <$in> // '';
  # Read as a big number, one that isn't whole stays apart from one that is, 1.0
  # from 1, which plutil doesn't print alike, and is left to the real one below.
  my $held = $text =~ /\A<\?xml/ ? flat_plist($text) : eval { JSON::PP->new->allow_bignum->decode($text) };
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
    return undef unless @_ == 2 && $_[0] !~ /\A-/ && plain($_[0]) && plain($_[1]);
    my ($from, $to) = ($_[0], in_folder(@_));
    return fails("mv: rename $from to $to: No such file or directory") unless there($from);
    return undef if into_itself($from, $to);
    return 0 if rename $from, $to;
    # The real one copies to another volume.
    return $!{EXDEV} ? undef : fails("mv: rename $from to $to: $!");
  },
  rm => sub {
    my $how = shift;
    return undef unless $how =~ /\A-(?:f|rf|fr)\z/ && !grep { /\A-/ || !plain($_, 1) } @_;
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
    return undef if !@_ || grep { /\A-/ || !plain($_) } @_;
    my $bad = 0;
    for my $at (@_) { $bad |= $parents ? make_parents($at) : mkdir($at, 0777) ? 0 : fails("mkdir: $at: $!") }
    return $bad;
  },
  rmdir => sub {
    return undef if !@_ || grep { /\A-/ || !plain($_) } @_;
    my $bad = 0;
    for my $at (@_) { $bad |= rmdir($at) ? 0 : fails("rmdir: $at: $!") }
    return $bad;
  },
  ln => sub {
    my $how = $_[0] =~ /\A-(.*)/ ? do { shift; $1 } : '';
    return undef unless @_ == 2 && $how =~ /\A(?:|s|sfn)\z/ && plain($_[1], $how eq 'sfn');
    my ($from, $to) = @_;
    return undef if $from eq $to || (there($to) && -d _) || (!$how && !plain($from));
    unlink $to if $how eq 'sfn' && there($to);
    return ($how ? symlink($from, $to) : link($from, $to)) ? 0 : fails("ln: $to: $!");
  },
  cp => sub {
    my $deep = $_[0] =~ /\A-c?R\z/ ? shift : '';
    return undef unless @_ == 2 && $_[0] !~ /\A-/ && plain($_[1]);
    my $to = in_folder(@_);
    # With a slash after it, cp -R copies what is in the folder, not the folder.
    return undef if $deep ? $_[0] =~ m{/\z} || !plain($to) || there($to) : !one_name($to);
    return undef if !readable($_[0]) || into_itself($_[0], $to) || ($deep && there($_[0]) && !readable_each($_[0]));
    return fails("cp: $_[0]: No such file or directory") unless there($_[0]);
    return $deep ? copy_tree($_[0], $to) : copy_bytes($_[0], $to);
  },
  chmod => sub {
    my $deep = $_[0] eq '-R' ? shift : '';
    my $how = shift;
    return undef unless defined $how && $how =~ /\A(?:[0-7]{3}|go-w|\+x)\z/ && @_ && !grep { /\A-/ || !one_name($_) || $deep && there($_) && !one_name_each($_) } @_;
    my $bad = 0;
    for my $at (@_) { $bad |= change_mode($how, $at, $deep) }
    return $bad;
  },
  cmp => sub {
    return undef unless @_ == 3 && shift eq '-s' && readable(@_);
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
    return undef unless @_ == 4 && $_[0] eq '-m' && $_[1] =~ /\A[0-7]{3}\z/ && plain($_[3]);
    my (undef, $mode, $from, $to) = @_;
    $to = in_folder($from, $to);
    return undef if !one_name($to) || !readable($from) || into_itself($from, $to);
    unless (-f $from) { fails("install: $from: No such file or directory"); return 71 }
    unlink $to;
    my $bad = copy_bytes($from, $to, 0600, 1);
    return $bad || (chmod(oct $mode, $to) ? 0 : fails("install: $to: $!"));
  },
  mktemp => sub {
    my $folder_too = $_[0] eq '-d' ? shift : '';
    return undef unless @_ == 1 && $_[0] =~ /\A([^-].*?)(X{6,})\z/s;
    my ($start, $random) = ($1, length $2);
    return undef unless plain($_[0]);
    my @letters = ('a' .. 'z', 'A' .. 'Z', 0 .. 9);
    for (1 .. 100) {
      my $at = $start . join '', map { $letters[rand @letters] } 1 .. $random;
      if ($folder_too ? mkdir $at, 0700 : sysopen my $out, $at, O_WRONLY | O_CREAT | O_EXCL, 0600) { $said = "$at\n"; return 0 }
    }
    return fails("mktemp: " . ($folder_too ? 'mkdtemp' : 'mkstemp') . " failed on $_[0]: $!");
  },
  tar => sub {
    return undef unless @_ == 4 && $_[0] eq '-xzf' && $_[2] eq '-C' && plain($_[3]);
    opendir my $d, $_[3] or return undef;
    return undef if grep { $_ ne '.' && $_ ne '..' } readdir $d;
    return unpack_archive($_[1], $_[3]);
  },
  shasum => sub {
    return undef unless @_ >= 3 && $_[0] eq '-a' && $_[1] =~ /\A(?:1|256)\z/ && $_[-1] !~ /\A-/ && readable($_[-1]);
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
      return undef unless readable($at);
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
    return undef unless @rest >= 3 && "@rest[0, 1]" eq '-o -';
    splice @rest, 0, $rest[2] eq '--' ? 3 : 2;
    return undef unless @rest == 1 && $rest[0] !~ /\A-/;
    return json_field($key, $rest[0], $string);
  },
  ditto => sub {
    return undef unless @_ == 2 && $_[0] !~ /\A-/ && !-l $_[0] && !there($_[1]) && plain($_[1]);
    my ($up) = $_[1] =~ m{\A(.+)/[^/]+\z}s;
    return undef unless (!defined $up || -d $up) && readable($_[0]);
    unless (-e $_[0]) { return fails("ditto: can't get real path for source '$_[0]'") }
    # Looked for from where TO really is: a folder above may go by another name too.
    my $into = Cwd::abs_path($up // '.');
    # ditto keeps a tree's second names, which this copy would part.
    return undef if !defined $into || into_itself($_[0], $into) || !readable_each($_[0]) || !one_name_each($_[0]);
    return copy_exactly(@_);
  },
  readlink => sub {
    return undef unless @_ == 1 && $_[0] !~ /\A-/;
    my $to = readlink $_[0];
    return 1 unless defined $to;
    $said = "$to\n";
    return 0;
  },
  # A line for each, which in-shell.sh's find ends with a NUL as an answer can't
  # hold one: a name with a line break is the real one's.
  find => sub {
    return undef unless @_ == 5 && "@_[1 .. 4]" eq '! -type d -print0' && $_[0] !~ m{\A-|/\z} && readable($_[0]);
    my $odd = 0;
    my $bad = walk($_[0], sub { my ($at, $kind) = @_; $odd = 1 if $at =~ /\n/; $said .= "$at\n" if $kind ne 'Directory' });
    return $odd ? undef : $bad;
  },
  stat => sub {
    my ($option, $format, @paths) = @_;
    return undef unless @paths && $option eq '-f' && $format =~ /\A%(?:m|Lp)\z/;
    my $bad = 0;
    for my $at (@paths) {
      my @held = lstat $at or do { $bad = fails("stat: $at: stat: $!"); next };
      $said .= ($format eq '%m' ? $held[9] : sprintf '%o', $held[2] & 0777) . "\n";
    }
    return $bad;
  },
  date => sub {
    return undef unless @_ == 3 && $_[0] eq '-r' && $_[1] =~ /\A\d+\z/ && $_[2] =~ /\A\+(.*)/s;
    $said = POSIX::strftime($1, localtime $_[1]) . "\n";
    return 0;
  },
  # The one sed the server does: what it prints goes to a pipe.
  sed => sub {
    return undef unless @_ == 3 && $_[0] eq '-E' && $_[1] eq $outside && readable($_[2]);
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
  # Not a tool: a line for FOLDER and each path in it, FORMAT with stat's words
  # filled in (%N from the folder, as find in it says it) and %sum, a file's
  # SHA-256, sorted by their bytes.
  listed => sub {
    my ($format, $folder) = @_;
    return undef unless @_ == 2 && readable($folder);
    $folder =~ s{(?<=.)/+\z}{};
    my @line;
    my $bad = walk($folder, sub {
      my ($at, $kind) = @_;
      my @held = Time::HiRes::lstat($at);
      my %is = (N => '.' . substr($at, length $folder), i => $held[1], Fm => sprintf('%.9f', $held[9]), z => $held[7],
        Lp => sprintf('%o', $held[2] & 0777), HT => $kind, Y => $kind eq 'Symbolic Link' ? readlink $at : '');
      $is{sum} = $kind eq 'Regular File' ? sum_of(256, $at) // 'unreadable' : '' if $format =~ /%sum/;
      (my $line = $format) =~ s/%(sum|N|i|Fm|z|Lp|HT|Y)/$is{$1}/g;
      push @line, "$line\n";
    });
    $said = join '', sort @line;
    return $bad;
  },
  # Not a tool: the first COUNT bytes of FROM as TO, a copy cut short. So "real"
  # fails, no program having that name.
  'cut-short' => sub {
    return undef unless @_ == 3 && one_name($_[2]) && readable($_[1]) && !into_itself($_[1], $_[2]);
    open my $in, '<:raw', $_[1] or return fails("$_[1]: $!");
    read $in, my $held, $_[0];
    open my $out, '>:raw', $_[2] or return fails("$_[2]: $!");
    print {$out} $held;
    return close($out) ? 0 : 1;
  },
);

my ($id, @word);
while (defined(my $next = <STDIN>)) {
  # No NUL: whoever wrote it has gone, and what there is of it may be half a path.
  last unless chomp $next;
  # The end of a word cut short may come before it.
  if ($next =~ /\x03ask ([^\x03]*)\z/) { ($id, @word) = $1; next }
  push @word, $next;
  next unless defined $id && @word > $word[0];
  (undef, $folder, my ($umask, $name, @args)) = @word;
  @word = ();
  ($said, $err) = ('', '');
  my $status;
  if ($tool{$name} && @args && $folder =~ m{\A/} && chdir $folder) {
    umask oct $umask;
    $status = $tool{$name}->(@args);
  }
  print "$id\0", defined $status ? "$status\0$said\0$err\0" : "real\0\0\0";
  undef $id;
}
