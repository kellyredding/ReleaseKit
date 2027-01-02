#!/usr/bin/perl
# What a program answered, given again when it is asked the same: a release asks
# git, codesign, make and the rest some 300 things, most of them the very things the
# release before it asked, and starting a program is what a spec's time goes on.
# test/lib/answers.sh starts this, and its functions ask it.
#
# The rule: a form is answered only when everything it reads is known to be in the key.
# Any other is "real", for the caller to start every time. An answer is the program's
# own: what it printed, its status, the files it wrote and the lines it added to the
# stand-ins' logs. One kept for a form that reads something its row below doesn't name
# is wrong the day that thing changes, and nothing says so, so adding a form is never
# merely a saving. RKT_ANSWERS_AGAIN=1 asks each kept answer of the real program too, and
# a difference fails the spec: MAINTAINING.md says when that has to be run.
#
# A request is the number of its words, then each, every part ended by a NUL, as the
# answer's are. The scratch folder's own path is kept out of every answer and key, so
# an answer holds in another spec's, where the app was unpacked again.
# Usage: answers.pl STORE SCRATCH STAND-INS
use strict;
use warnings;
use Cwd ();
use Digest::SHA qw(sha256_hex);
use POSIX ();
use Storable ();
use Time::HiRes ();

$| = 1;
binmode $_ for *STDIN, *STDOUT;
my ($store, $scratch, $stand_ins) = @ARGV;
my $again = length($ENV{RKT_ANSWERS_AGAIN} // '');
my $physical = Cwd::abs_path($scratch) or die "answers.pl: no folder $scratch\n";
(my $single = $scratch) =~ s{//+}{/}g;
(my $root = Cwd::abs_path($0)) =~ s{/test/fixtures/in-shell/[^/]*\z}{};

# --- The forms that are answered --------------------------------------------------

# Each is a program and all its words: "( -x)?" may be left out, and [^ ] is any
# character of a word, a blank too. What it reads is what its words name:
#   FILE    a file's bytes and mode, and where a link leads
#   FOLDER  the names in a folder, at any depth, each one's kind, and their order
#   CODE    the bytes and modes of a program or a bundle, and of the bundle it is in
#   TREE    a folder's files, as FILE's
#   IN      a folder it works in, and no more
# and, beside it, what else "reads" gives. OUT and "writes" are all it may change, and
# what is there before is in the key too. Every key also holds which program it is, the
# folder it is run in, the umask, this machine's macOS and Xcode, and every setting but
# the specs' own. A path outside the scratch folder is never answered.
my $w = '[^ ]+';
my $git = 'git( -C IN)?';
my $tar = '/usr/bin/tar --uid 0 --gid 0 --uname root --gname wheel --no-xattrs --no-fflags';
# The two lines settings.sh reads install.app.sh with.
my ($one_name, $each_name) = map { s/([^\w ])/\\$1/gr =~ s/ /\\x20/gr } 'set +eu; . "$1" >/dev/null 2>&1; printf "%s" "${!2-}"',
  'set +eu; { rkv_open=1; ! IFS= read -r -d "" rkv_text || rkv_open=; } 2>/dev/null <"$1"; eval "$rkv_text${IFS:2}rkv_whole=\\$rkv_open" >/dev/null 2>&1; shift; for rkv_name in "$@"; do printf "%s\0" "${!rkv_name-}"; done; printf "%s\0" "$rkv_whole"';
my @forms = (
  # Nothing but the system's files and Xcode's.
  ['sw_vers( -(product|build)Version)?'],
  ['xcode-select -p'],
  ['xcrun --show-sdk-(path|build-version)'],
  ['swift --version'],
  # The file.
  ['otool -arch all -L FILE'],
  ['xcrun nm -ap -arch all FILE'],
  ['lipo -archs FILE'],
  ['lipo FILE -verify_arch \w+'],
  ['vtool -arch \w+ -show-build FILE'],
  ['PlistBuddy( -c Print\x20:[\w:]+)+ FILE'],
  # The names.
  ['find FOLDER( -mindepth 1)?( -type [fd]| \( -type f -o -type l \))( \( -name [^ ]+( -o -name [^ ]+)* \))? -print0?'],
  # Its words, and its input or the file, just as they are: its answer may be a length.
  ["grep( -[EFcnoqsvxi]+)* (?!-)$w( FILE)?", filters => 1],
  ["sed( -n)? (?!-)$w( FILE)?", filters => 1, if => \&plain_sed],
  ["awk( -F $w| -F$w| -v \\w+=[^ ]*)* (?!-)$w( FILE)?", filters => 1, if => \&plain_awk],
  ['sort( -[nruz]+| -t [^ ]| -k[\dbdfnr.,]+| -k [\dbdfnr.,]+)*', filters => 1],
  # The repository's refs, settings and hooks, its objects' names, and the person's settings.
  ["$git rev-parse( --abbrev-ref)? HEAD", reads => \&repository],
  ["$git rev-parse HEAD\\^\\{commit\\} HEAD\\^\\{tree\\}", reads => \&repository],
  ["$git rev-parse origin/[\\w.-]+", reads => \&repository],
  ["$git rev-parse --short=12 [0-9a-f]{40}", reads => \&repository],
  ["$git rev-parse -q --verify (HEAD|refs/tags/[\\w.-]+)(\\^\\{(commit|tree)\\})?", reads => \&repository],
  ["$git tag -l", reads => \&repository],
  # ...its index and every file there too.
  ["$git status --porcelain( --untracked-files=normal)?", reads => \&checkout],
  # ...and its origin, answered only where it has nothing to bring (with_origin).
  ['git fetch -q origin [\w.-]+ --tags', reads => \&with_origin, writes => sub { "$_[0]{from}/.git/FETCH_HEAD" }, starts => 1],
  # The Makefile, if it is a plain one, and the kit's own files, if they are this tree's.
  ['make --no-print-directory -n install-test', reads => \&makefile, starts => 1],
  # ...and the same under env, as a release asks it.
  ['env -u MAKEFLAGS -u MFLAGS make --no-print-directory -n install-test', reads => \&makefile, starts => 1],
  ['make --no-print-directory -s releasekit-gate-why', reads => \&makefile, writes => sub { $_[0]{env}{RK_GATE_WHY} }, starts => 1],
  # install.app.sh, if all it does is set names, and no setting but the two its words give.
  ["env -i HOME=[^ ]* PATH=/usr/bin:/bin bash -c $one_name _ FILE RK_\\w+", if => \&plain_settings, no_settings => 1],
  ["env -i HOME=[^ ]* PATH=/usr/bin:/bin bash -c $each_name _ FILE( RK_\\w+)+", if => \&plain_settings, no_settings => 1],
  # vendor-check.sh: the check for private details, its two halves, and releasekit.conf.
  ['bash FILE disclosure IN', reads => \&assembly, starts => 1],
  # That check, if the app's half is a plain one: the lists it names, and what it searches.
  ['bash FILE --release', reads => sub { private_lists(@_), checkout(@_) }, starts => 1],
  ['bash FILE --(release|archive) FILE', reads => \&private_lists, starts => 1],
  # The files it packs, each given one time first, since an archive says each one's.
  ["$tar -czf OUT -C IN TREE"],
  # The stand-ins, as helpers.sh writes them: one of a case's own is never answered.
  ['gh auth status'],
  ["gh release view $w --repo $w --json $w --jq $w", reads => sub { maybe("$_[0]{env}{RKT_STATE}/released") }],
  ['security list-keychains -d user', reads => sub { maybe($_[0]{env}{RKT_KEYCHAIN_LIST}) }],
  ["security list-keychains -d user -s( $w)+", writes => sub { $_[0]{env}{RKT_KEYCHAIN_LIST} }],
  ["security find-identity -p codesigning $w"],
  ["security set-keychain-settings $w"],
  ['security delete-keychain OUT'],
  ['security -i', input => 1, writes => \&keychain_made],
  # A signing isn't here: it writes into what it reads, so no one could look at that again.
  ['codesign --verify( --deep)? --strict CODE'],
  ['codesign -dv --verbose=2 CODE'],
  ['codesign -d --extract-certificates=cert CODE', writes => sub { "$_[0]{from}/cert0" }],
);

# What isn't one of those, wherever that is found out.
sub real { die "real\n" }

# --- What a path holds -------------------------------------------------------------

# The folder as it is on disk, as it was given, and as bash's cd says it.
my %shown = (P => $physical, S => $scratch, C => $single);
my @names = map { ["\1rkt:$_\1", $shown{$_}] } qw(P S C);
sub hide { my ($text) = @_; $text =~ s/\Q$_->[1]\E(?![\w-])/$_->[0]/g for @names; return $text }
sub show { my ($text) = @_; $text =~ s/\x01rkt:([PSC])\x01/$shown{$1}/g; return $text }
sub slurp { return undef if -d $_[0]; open my $in, '<:raw', $_[0] or return undef; local $/; return scalar(<$in>) // '' }
sub entries { opendir my $d, $_[0] or return; return grep { $_ ne '.' && $_ ne '..' } readdir $d }
sub within { my ($from, $at) = @_; return $at =~ m{\A/} ? $at : "$from/$at" }
# Whether PATH is in the scratch folder, as it is said.
sub ours { my ($at) = @_; return 0 if $at =~ m{/\.\.(?:/|\z)|\n}; return scalar grep { $at eq $_->[1] || index($at, "$_->[1]/") == 0 } @names }

# A file's bytes just as they are, but for two whose whole use is to name folders here.
my $names_folders = qr{/(?:\.git/FETCH_HEAD|keychains/list)\z};
my %sum_of;
sub sum_of {
  my ($at, @held) = @_;
  return $sum_of{join "\0", $at, @held[1, 7, 9, 10]} //= do {
    my $text = slurp($at) // real();
    sha256_hex($at =~ $names_folders ? hide($text) : $text);
  };
}
# PATH's files, by name: each one's kind, mode and bytes, or what a link names.
sub held {
  my ($at, $skip) = @_;
  my %held;
  my @left = ('');
  real() unless ours($at);
  while (defined(my $name = shift @left)) {
    my $path = $name eq '' ? $at : "$at/$name";
    my @s = Time::HiRes::lstat($path) or next;
    my $mode = sprintf '%o', $s[2] & 07777;
    if (-l _) { $held{$name} = 'link 0 ' . hide(readlink $path); next }
    if (!-d _) { $held{$name} = "file $mode " . (-f _ ? sum_of($path, @s) : real()); next }
    $held{$name} = "folder $mode";
    real() unless -r $path && -x _;
    push @left, grep { !$skip || $_ !~ $skip } map { $name eq '' ? $_ : "$name/$_" } sort(entries($path));
  }
  return \%held;
}
sub told { my ($held) = @_; return join "\n", map { "$_ $held->{$_}" } sort keys %$held }
# A file that is there, and where a link leads, which has to be one in here too.
sub file {
  my ($at) = @_;
  my $to = Cwd::abs_path($at) // real();
  real() unless ours($at) && ours($to) && -f $to;
  return join ' ', $at, told(held($at)), $to, told(held($to));
}
# ...or that none is there.
sub maybe { my ($at) = @_; real() unless length($at // '') && ours($at); return defined((lstat $at)[0]) ? file($at) : "$at none" }
# One of the kit's own files in the app, which has to be this tree's: what an edited one
# reads, no one here knows.
sub of_kit {
  my ($app, $name) = @_;
  my $text = slurp("$app/vendor/ReleaseKit/$name") // real();
  real() unless $text eq (slurp("$root/$name") // real());
  # Its mode too: make runs one by its path.
  return sprintf '%s %o %s', $name, (stat "$app/vendor/ReleaseKit/$name")[2] & 07777, sha256_hex($text);
}

# The names in a folder, in the order the folder gives them, as a search prints them.
sub names_in {
  my ($at) = @_;
  real() unless ours($at) && -d $at && !-l $at;
  my @said;
  my @left = ('');
  while (defined(my $name = pop @left)) {
    real() unless -r "$at/$name" && -x _;
    for my $one (entries("$at/$name")) {
      my $mode = (lstat "$at/$name$one")[2] // real();
      push @said, "$name$one " . ($mode & 0170000);
      push @left, "$name$one/" if -d _;
    }
  }
  return join "\n", $at, @said;
}
# Code as codesign takes it, which reads a program in a bundle as a part of the outermost
# one, known by its name or its Contents. A file's attributes can hold a signature, or stop
# one, so none may have any but the mark the system puts on what a program makes.
sub code {
  my ($at) = @_;
  real() if !ours($at) || -l $at;
  $at = Cwd::abs_path($at) // real();
  my $whole = $at =~ m{\A(\Q$physical\E/.*?(?:\.(?:app|framework|xpc|appex|bundle|plugin|systemextension)(?=/|\z)|(?=/Contents/)))}i ? $1 : $at;
  in_no_bundle($at) if $whole eq $at && !-d $at;
  my $held = held($whole);
  real() unless %$held;
  for my $name (keys %$held) {
    my ($path, $said) = ($name eq '' ? $whole : "$whole/$name", "\0" x 4096);
    # What a link leads to out of the bundle is in no key.
    real() if -l $path && index(Cwd::abs_path($path) // real(), "$whole/") != 0;
    my $length = syscall(240, $path, $said, 4096, 1); # listxattr, of a link itself
    real() if $length < 0 || grep { $_ ne 'com.apple.provenance' } split /\0/, substr $said, 0, $length;
  }
  return "$whole " . told($held);
}
# MEASURED (macOS 26.6): a folder of any name is a bundle to codesign once it holds a
# program and a property list, there or in a folder of a bundle's, that doesn't name another.
sub in_no_bundle {
  my ($folder, $program) = $_[0] =~ m{\A(.*)/([^/]+)\z}s;
  for my $name (entries($folder)) {
    real() if $name =~ /\A(?:Contents|Resources|Support Files)\z/i;
    next unless $name =~ /\.plist\z/i;
    my ($named) = (slurp("$folder/$name") // '') =~ m{<key>CFBundleExecutable</key>\s*<string>([^<&]+)</string>};
    real() if !defined $named || lc $named eq lc $program;
  }
}
# A folder's files as tar takes them, each name in the order the folder gives it.
sub packed {
  my ($at) = @_;
  my $held = held($at);
  real() unless %$held && !grep { /\Alink / } values %$held;
  # A file with two names is packed once, and then named, and a hole in one is said.
  real() if grep { my @s = lstat($_ eq '' ? $at : "$at/$_"); -f _ && ($s[3] > 1 || $s[12] * 512 < $s[7]) } keys %$held;
  utime 946684800, 946684800, map { $_ eq '' ? $at : "$at/$_" } keys %$held or real();
  return join "\0", $at, told($held), names_in($at);
}

# Which program PROGRAM is: one of the system's by where it really is, its size and when
# it last changed, and a stand-in by its bytes, whatever link leads there.
sub is_program {
  my ($at) = @_;
  $at = Cwd::abs_path($at) // real();
  return ours($at) ? told(held($at)) : join ' ', $at, (Time::HiRes::stat($at))[1, 7, 9, 10];
}
# Whether PROGRAM is the check an agent's shell has in front of rm, by the folder it is kept
# in and its own first lines: it looks at what it is asked to remove, then starts the next
# rm. Any other rm, one that only says it is that check or is kept in such a folder too, isn't.
sub checks_rm {
  my ($at) = @_;
  return 0 if ours($at) || $at !~ m{/rm-guard/[0-9a-f]{32}/rm\z};
  return (slurp($at) // '') =~ m{\A#!/bin/sh\n# Stand-in for rm, first on PATH for Claude's shell commands };
}
# What a program that starts others by name finds: every one in PATH's folders, but the
# system's, which this machine's macOS stands for. A stand-in's key leaves swift out, as
# none starts it (answers-spec holds that) and a spec that fakes it would ask them all anew.
sub on_path {
  my ($env, $stand_in) = @_;
  # "functions()" are those a bash hands on, and what each of them reads, no one here knows.
  real() if grep { length($env->{$_} // '') } qw(BASH_ENV ENV PERL5OPT PERL5LIB functions());
  real() unless -d ($env->{TMPDIR} // '/tmp') && -w _ && -x _;
  my @said;
  for my $folder (split /:/, $env->{PATH} // real(), -1) {
    next if $folder =~ m{\A/(?:usr/)?s?bin\z};
    real() unless ours($folder);
    for my $name (sort(entries($folder))) {
      next if $stand_in && $name eq 'swift';
      my $at = Cwd::abs_path("$folder/$name") // real();
      # Nor what a stand-in of a case's own reads, but for two no script answered here starts.
      real() if ours($at) && $name !~ /\A(?:swift|xcodebuild)\z/ && (slurp($at) // real()) ne (slurp("$stand_ins/$name") // '');
      # The ready app is made with the system's rm first on PATH, and an agent's specs start
      # with that check of it there: all a script answered here removes is what it made, which
      # the check lets go. So the two are said alike, and which one runs is as it was.
      push @said, "$folder/$name " . is_program($name eq 'rm' && checks_rm($at) ? '/bin/rm' : $at);
    }
  }
  return join "\n", @said;
}
# This machine's system and developer tools, which answer for themselves: Xcode's by its
# version, its command-line tools', which have none, by when two of them changed, and git's
# own settings there.
my %machine;
sub machine {
  my $developer = $_[0]{DEVELOPER_DIR} // readlink('/var/db/xcode_select_link') // '';
  return $machine{$developer} //= sha256_hex(join "\0", $<, $developer, (map { slurp($_) // '' } '/System/Library/CoreServices/SystemVersion.plist', "$developer/../version.plist", "$developer/../Info.plist", "$developer/usr/share/git-core/gitconfig"),
    map { join ' ', (Time::HiRes::stat("$developer/usr/bin/$_"))[1, 7, 9, 10] } qw(git swift));
}

# --- What the forms above read ----------------------------------------------------------

# Each is given the question: from, its folder; env, its settings; words; input; and file
# and in, the paths its words named. What "reads" returns goes in the key.

# The script of a filter: its last word but the file.
sub script { my ($asked) = @_; return $asked->{words}[@{$asked->{file}} ? -2 : -1] }
# sed's s, p and d alone, on a line or a pattern or two of them: no r, w or e.
sub plain_sed {
  my $script = script(@_);
  my $part = qr{/(?:[^/\\\n]|\\[^\n])*};
  my $where = qr{(?:\d+|$part/)(?:,(?:\d+|$part/))?};
  # A / in a set is no end of a pattern to sed, and a \\ hides what comes after it here.
  real() if $script =~ m{\\\\|(?<!\\)\[[^\]]*/} || $script !~ m{\A(?:(?:$where)?[pd]|s$part$part/[gp0-9]*|\d+\{$part/d;\})\z};
}
# awk that opens nothing, starts nothing, and asks neither the time nor a setting.
sub plain_awk { real() if script(@_) =~ /getline|system|close|rand|ENVIRON|ARGV|(?<!\|)\|(?!\|)|>(?!=)/ }
# install.app.sh, sourced: names set to plain words, and functions no one calls.
sub plain_settings {
  my $text = slurp($_[0]{file}[0]) // real();
  # But these, which the line that sources it calls.
  real() if $text =~ /^(?:printf|set|shift|read|eval)\(\)/m;
  $text =~ s/^\w+\(\) \{\n.*?^\}\n//msg;
  for (split /\n/, $text) { real() unless /\A\s*(?:#.*)?\z/ || /\A\w+=(?:"(?:[^"`\$\\]|\$HOME\b)*"|'[^']*'|[\w.\/:+-]*)(?:\s+#.*)?\z/ }
}
# A stand-in told to answer otherwise from one call to the next.
sub changes_its_mind { return scalar grep { length($_[0]{"RKT_$_"} // '') } qw(EMPTY_READS EMPTY_FROM SLOW_SET CODESIGN_GATE CODESIGN_REMOVES) }
# security's one command, each word quoted as sign.sh quotes it, and the keychain it makes.
sub keychain_made {
  my ($asked) = @_;
  real() unless $asked->{input} =~ /\A(?:"[^"\\\n]*" )+\n\z/;
  my ($command, @rest) = $asked->{input} =~ /"([^"]*)" /g;
  real() unless $command =~ /\A(?:create-keychain|unlock-keychain|import|set-key-partition-list)\z/;
  return $command eq 'create-keychain' ? $rest[-1] : ();
}

# git's settings, if each is one of these, which name no other file and no program.
sub settings_of {
  my ($at, $must) = @_;
  my $text = slurp($at);
  if (!defined $text) { real() if $must || -e $at; return "$at none" }
  my $in = '';
  for (split /\n/, $text) {
    next if /\A\s*(?:[#;].*)?\z/;
    if (/\A\s*\[(core|maintenance|gc|status|user|(?:remote|branch) "[\w.\/-]+")\]\s*\z/) { ($in) = $1 =~ /\A(\w+)/; next }
    my ($name) = /\A\s*(\w+) = .*[^\\]\z/ or real();
    real() unless "$in.\L$name" =~ /\A(?:core\.(?:repositoryformatversion|filemode|bare|logallrefupdates|ignorecase|precomposeunicode)|remote\.(?:url|fetch)|branch\.(?:remote|merge)|maintenance\.auto|gc\.auto|status\.\w+|user\.(?:name|email))\z/;
  }
  return "$at " . sha256_hex(hide($text));
}
# An object is its name, so the names are enough, and those a repository borrows too.
sub objects_in {
  my ($at) = @_;
  real() unless ours(Cwd::abs_path($at) // real());
  my @said = map { my $in = $_; map { "$in/$_" } sort(grep { !/\A\./ } entries("$at/$in")) } sort(grep { /\A(?:[0-9a-f]{2}|pack|info)\z/ } entries($at));
  return join "\n", @said, map { objects_in(within($at, $_)) } split /\n/, slurp("$at/info/alternates") // '';
}
# GIT_CONFIG_* may lend gh's sign-in, as a package does (git-credentials.sh): none of the
# forms here asks GitHub anything.
sub repository_at {
  my ($asked, $at) = @_;
  my $env = $asked->{env};
  for (grep { /\A(?:GIT_|XDG_CONFIG)/ } keys %$env) {
    real() unless /\AGIT_(?:EDITOR|SEQUENCE_EDITOR|PAGER|MERGE_AUTOEDIT|OPTIONAL_LOCKS|PS1_\w+|TERMINAL_PROMPT|CONFIG_NOSYSTEM|CONFIG_COUNT|CONFIG_VALUE_\d+)\z/ || (/\AGIT_CONFIG_KEY_\d+\z/ && $env->{$_} =~ /\Acredential\./);
  }
  my $git = -e "$at/.git" ? "$at/.git" : $at;
  real() unless ours($git) && !-l $git && -f "$git/HEAD" && -d "$git/refs";
  real() if grep { !/\.sample\z/ } entries("$git/hooks");
  my $home = $env->{HOME} // real();
  return join "\0", settings_of("$git/config", 1), (map { settings_of($_) } '/etc/gitconfig', "$home/.gitconfig", "$home/.config/git/config"),
    (map { "$_ " . (slurp($_) // (-e $_ ? real() : 'none')) } "$home/.config/git/ignore", "$home/.config/git/attributes"),
    told(held($git, qr{\A(?:objects|logs|hooks|index(?:\.lock)?|config|[A-Z]+_HEAD|COMMIT_EDITMSG|gc\.log)\z})), objects_in("$git/objects");
}
sub repository { my ($asked) = @_; return repository_at($asked, $asked->{in}[0] // $asked->{from}) }
sub with_origin {
  my ($asked) = @_;
  my ($url, $more) = (slurp("$asked->{from}/.git/config") // real()) =~ /^\s*url = (.*)$/mg;
  real() if defined $more || !defined $url || $url !~ m{\A/};
  my $read = join "\0", repository($asked), repository_at($asked, $url);
  # Bringing a commit or a tag, it writes objects, refs and logs too, which nothing here
  # names: the real one's.
  my ($here, $there, $branch) = (refs_of("$asked->{from}/.git"), refs_of($url), $asked->{words}[3]);
  real() if ($here->{"refs/remotes/origin/$branch"} // '') ne ($there->{"refs/heads/$branch"} // 'none')
    || grep { m{\Arefs/tags/} && ($here->{$_} // '') ne $there->{$_} } keys %$there;
  return $read;
}
# What each ref of the repository whose git folder is GIT names, loose or packed.
sub refs_of {
  my ($git) = @_;
  my %refs = reverse((slurp("$git/packed-refs") // '') =~ /^([0-9a-f]{40,}) (refs\/\S+)$/mg);
  my @left = ('refs');
  while (defined(my $name = shift @left)) {
    if (-d "$git/$name") { push @left, map { "$name/$_" } entries("$git/$name") }
    else { ($refs{$name}) = (slurp("$git/$name") // real()) =~ /\A(\S*)/ }
  }
  return \%refs;
}
# What is in dist/ is nothing to git only where the app says so and git holds none of it,
# and where it is a folder: `/dist/` passes over no file or link of that name.
sub checkout {
  my ($asked) = @_;
  my $at = $asked->{in}[0] // $asked->{from};
  my $repository = repository($asked);
  real() unless -d "$at/.git";
  # git reads no .gitignore that is a link.
  real() if -l "$at/.gitignore" || -l "$at/dist" || (-e "$at/dist" && !-d _);
  my ($index, $ignored) = (index_of("$at/.git/index"), slurp("$at/.gitignore") // '');
  my $skip = $ignored =~ m{^/?dist/?$}m && $ignored !~ /^!/m && $index !~ m{^\d+ \w+ \d+ \S+ dist(?:/|$)}m ? qr{\A(?:\.git|dist)\z} : qr{\A\.git\z};
  my $held = held($at, $skip);
  # A repository inside this one is read by its own settings, and may be kept elsewhere.
  for (grep { m{/\.git\z} } keys %$held) { real() if $held->{$_} !~ /\Afolder /; settings_of("$at/$_/config", 1) }
  return join "\0", $repository, $index, told($held);
}
# git's index, less the times there, which only save git work.
sub index_of {
  my $held = slurp($_[0]) // return 'no index';
  my ($mark, $version, $count) = unpack 'A4 N N', $held;
  real() unless $mark eq 'DIRC' && ($version == 2 || $version == 3);
  my ($at, @entries) = (12);
  for (1 .. $count) {
    my ($mode, $id, $flags) = unpack 'x24 N x12 H40 n', substr $held, $at, 62;
    my $from = $at + 62;
    my $more = '-';
    if ($flags & 0x4000) { $more = unpack 'n', substr $held, $from, 2; $from += 2 }
    my $end = index $held, "\0", $from;
    push @entries, join ' ', $mode, $id, $flags & 0xf000, $more, substr $held, $from, $end - $from;
    $at += (int(($end - $at) / 8) + 1) * 8;
  }
  # A part after them may say that the rest is in another file.
  while ($at + 20 < length $held) { my ($part, $size) = unpack 'A4 N', substr $held, $at, 8; real() unless $part =~ /\A(?:TREE|REUC|EOIE|IEOT)\z/; $at += 8 + $size }
  return join "\n", @entries;
}

# A Makefile that takes the kit's two targets as they are, runs nothing as it is read, and,
# but in its recipes, writes out every name: one put together is a setting no key would hold.
sub makefile {
  my ($asked) = @_;
  my ($from, $env) = @$asked{qw(from env)};
  real() if ($env->{MAKEFLAGS} // '') !~ /\A[a-zA-Z ]*\z/ || grep { length($env->{$_} // '') } qw(MAKELEVEL MAKEFILES VPATH RK_GATE_VARIABLES);
  # make first looks for a way to make each file it reads, such as a Makefile.sh beside it.
  for ([$from, 'Makefile'], ["$from/vendor/ReleaseKit", 'releasekit.mk']) {
    my ($in, $name) = @$_;
    real() unless join(' ', grep { /\A(?:(?:GNU|s\.)?\Q$name\E|(?:RCS|SCCS)\z)/i } entries($in)) eq $name;
  }
  my $text = slurp("$from/Makefile") // real();
  real() unless join('|', $text =~ /^\s*([-s]?include\b.*?)\s*$/mg) eq 'include vendor/ReleaseKit/releasekit.mk';
  real() if $text =~ /^[^\t#\n]*(?:%|\b(?:install-test|releasekit-gate-why|Makefile|releasekit\.mk)\b)[^=\n]*:|^\s*(?:(?:override|export|define)\s+)*(?:SHELL|VPATH|vpath|MAKE\w*|RK_MK_\w+)\b|^\.\w+(?<!PHONY)\s*:/m;
  my $recipe;
  for (split /\n/, $text) {
    next if /\A\s*(?:#(?:.*[^\\])?)?\z/;
    # A line that starts with a tab is a recipe's only under a rule.
    if (/\A\t/) { real() unless $recipe; next }
    # X := $(X) names what it reads too, if that setting's value runs nothing of its own.
    if (/\A(\w+) := \$\(\1\)\z/ && ($env->{$1} // '') !~ /\$/) { $recipe = 0; next }
    real() if /[\$\\]/;
    $recipe = /\A[^=:]+:[^=]*\z/;
  }
  my @kit = qw(releasekit.mk scripts/gate-record scripts/gates.sh);
  $asked->{says} = join "\n", $text, map { slurp("$root/$_") // real() } @kit;
  return join "\0", file("$from/Makefile"), map { of_kit($from, $_) } @kit;
}

# The sources of the kit's own program in the kit at KIT, by name.
sub swift_in {
  my ($kit) = @_;
  my @found;
  my @left = ('Sources/ReleaseTools', 'Sources/releasekit');
  while (defined(my $at = shift @left)) { for (entries("$kit/$at")) { if (-d "$kit/$at/$_") { push @left, "$at/$_" } elsif (/\.swift\z/) { push @found, "$at/$_" } } }
  return @found;
}
sub assembly {
  my ($asked) = @_;
  my $app = $asked->{in}[0];
  real() unless $asked->{file}[0] eq "$app/vendor/ReleaseKit/scripts/vendor-check.sh";
  $asked->{says} = join "\n", map { slurp("$root/scripts/$_") // real() } qw(vendor-check.sh settings.sh);
  # The program's sources too, as the whole names the program by their checksum (program.sh's
  # rk_program_key): each there or here, so that one more or one less is the real one's.
  my %sources = map { $_ => 1 } map { swift_in($_) } $root, "$app/vendor/ReleaseKit";
  return join "\0", (map { of_kit($app, $_) } (map { "scripts/$_" } qw(vendor-check.sh settings.sh disclosure-core.sh program.sh program-build ended.sh)),
    'bin/clean-env', 'Package.swift', sort keys %sources),
    map { maybe("$app/$_") } qw(vendor/ReleaseKit/VERSION releasekit.conf scripts/check-disclosure.app.sh scripts/check-disclosure.sh);
}
# This tree's core, after an app's half that only names kinds and lists, and the checksum of
# the very program it starts. One that asks for this machine's names is the real one's, as no
# key holds them.
sub private_lists {
  my ($asked) = @_;
  my ($script, $given) = @{$asked->{file}};
  my $text = slurp($script) // real();
  my $core = join '', map { slurp("$root/scripts/$_") // real() } qw(program.sh disclosure-core.sh);
  real() unless $script =~ m{/scripts/check-disclosure\.sh\z} && length $text > length $core && substr($text, -length $core) eq $core;
  # Of no file given, it searches the repository it is in itself.
  real() unless defined $given || $script eq "$asked->{from}/scripts/check-disclosure.sh";
  $asked->{says} = $text;
  real() if length($asked->{env}{RK_PRIVATE_LISTS} // '');
  my @lists;
  my $words = qr{(?:\s+(?:"[^"`\$\\]*"|'[^']*'))*};
  for (split /\n/, substr $text, 0, length($text) - length $core) {
    next if /\A\s*(?:#.*)?\z/ || /\Arkd_assembled_key=[0-9a-f]{64}\z/;
    if (/\ARK_PRIVATE_LISTS=\(((?:"[^"`\$\\]*"\s*)*)\)\z/) { push @lists, map { (split /\|/)[2] // real() } $1 =~ /"([^"]*)"/g; next }
    real() unless /\A(?:rk_disclosure_kinds\(\) \{)?\s*(?::;?|rk_disclosure_(?!machine_names)\w+$words;?)?\s*\}?\z/;
  }
  s{\A~(?=/)}{$asked->{env}{HOME} // real()}e for @lists;
  return join "\0", map { maybe($_) } @lists;
}

# --- A question, its key and its answer ---------------------------------------------------

# Each form as a pattern for its words, a NUL before each, and the kinds of its paths.
my %forms;
for (@forms) {
  my ($said, %is) = @$_;
  my ($name, $words) = $said =~ /\A([^ (]+)(.*)\z/s;
  my @kinds;
  $words =~ s/(?<!\\)\((?!\?)/(?:/g;
  $words =~ s/\b(FILE|FOLDER|CODE|TREE|IN|OUT)\b/push @kinds, $1; '([^ ]+)'/ge;
  $words =~ s/ /\\x{00}/g;
  push @{$forms{$name =~ s{.*/}{}r}}, { %is, kinds => \@kinds, is => qr/\A$words\z/s };
}
sub of_the_system { return $_[0] =~ m{\A/(?:usr/)?(?:s?bin|libexec)/[^/]+\z} }
# Xcode's git, which /usr/bin's only finds and starts: the one rkt_git_link linked.
sub xcodes_git { my ($at, $env) = @_; return $at eq (Cwd::abs_path($env->{RKT_XCODE_GIT} || return 0) // '') }

# All that is known of a question: read, which says what it reads as that is now; now,
# what it said; writes, each path it may change; env, the settings in its key.
sub known_of {
  my ($name, $program, $from, $args, $has, $input, $env) = @_;
  my $at = Cwd::abs_path($program) // real();
  my %asked = (from => $from, env => $env, words => $args, input => $input, says => '');
  if (ours($at)) { $asked{says} = slurp($at) // real(); real() if $asked{says} ne (slurp("$stand_ins/$name") // '') || changes_its_mind($env) }
  # The system's own of these three reads a person's keychains and accounts.
  else { real() if !(of_the_system($at) || ($name eq 'git' && xcodes_git($at, $env))) || $name =~ /\A(?:gh|security|codesign)\z/ }
  my $words = join '', map { "\0$_" } @$args;
  for my $form (@{$forms{$name} // []}) {
    my @paths = $words =~ $form->{is} or next;
    my (%of, @reads);
    for my $i (0 .. $#{$form->{kinds}}) {
      my ($said, $kind) = ($paths[$i] // next, $form->{kinds}[$i]);
      real() if $said =~ /\A-/;
      my $path = within($from, $said);
      real() if $path =~ /\n/;
      if ($kind eq 'IN') { real() unless ours($path) && -d $path }
      elsif ($kind eq 'FILE') { push @reads, sub { file($path) } }
      elsif ($kind eq 'FOLDER') { push @reads, sub { names_in($path) } }
      elsif ($kind eq 'CODE') { push @reads, sub { code($path) } }
      elsif ($kind eq 'TREE') {
        $path = "$of{IN}[0]/$said";
        # Without this, tar packs a file's attributes and its access list too, which no key holds.
        real() unless length($env->{COPYFILE_DISABLE} // '');
        push @reads, sub { packed($path) };
      }
      push @{$of{$kind}}, $path;
    }
    @asked{qw(file in)} = ($of{FILE} // [], $of{IN} // []);
    real() if $has != ($form->{input} || ($form->{filters} && !$of{FILE}) ? 1 : 0);
    # Of a path in either of those two, a filter's answer may be its length.
    real() if $form->{filters} && grep { (Cwd::abs_path($_) // '') =~ $names_folders } @{$asked{file}};
    $form->{if}->(\%asked) if $form->{if};
    my @writes = ($form->{writes} ? $form->{writes}->(\%asked) : (), @{$of{OUT} // []});
    for (@writes) { real() unless length($_ // '') && ours($_) && ours(Cwd::abs_path($_ =~ s{/[^/]*\z}{}r) // real()) && !-l $_ }
    push @reads, sub { $form->{reads}->(\%asked) } if $form->{reads};
    push @reads, sub { on_path($env, ours($at)) } if $form->{starts} || ours($at);
    my $read = sub { join "\0", map { $_->() } @reads };
    my $now = $read->();
    my %before = map { $_ => held($_) } @writes;
    # Which package asks, its process and its time, is never the same twice: that one does is
    # enough, unless what is run says the name. An answer that says it all the same, from a
    # program that came by it another way, isn't kept (ran).
    my $run = $env->{RK_PACKAGE_RUN} // '';
    $env = { %$env, RK_PACKAGE_RUN => 'one' } if length $run && $asked{says} !~ /\bRK_PACKAGE_RUN\b/;
    # A name of the specs' own counts where what is run says it. Every other one does.
    my @env = $form->{no_settings} ? () : grep { !/\A(?:_|SHLVL|PWD|OLDPWD)\z/ && (!/\A(?:RKT_|RK_TIP_|SAMPLE_TOOL_)/ || $asked{says} =~ /\b\Q$_\E\b/) } sort keys %$env;
    return { read => $read, now => $now, writes => \@writes, before => \%before, filters => $form->{filters}, logs => ours($at) ? $env->{RKT_LOGS} // real() : undef,
      env => join("\1", map { "$_=$env->{$_}" } @env), run => $run };
  }
  real();
}

my (%asked, %kept);
my $asks = 0;
sub kept { my ($key) = @_; return $kept{$key} //= -f "$store/$key" ? Storable::retrieve("$store/$key") : undef }
sub logs_of { my ($folder) = @_; return {} unless length($folder // ''); return { map { $_ => -s "$folder/$_" } grep { -f "$folder/$_" } entries($folder) } }

sub give {
  my ($answer) = @_;
  for my $change (@{$answer->{changed}}) {
    my ($at, $kind, $mode, $held) = @$change;
    $at = show($at);
    my $no = sub { die "answers.pl: a kept file couldn't be put back at $at: $!\n" };
    if ($kind eq 'added') { open my $out, '>>:raw', $at or $no->(); print {$out} show($held); close $out or $no->(); next }
    if ($kind eq 'gone') { (-d $at && !-l $at ? rmdir $at : unlink $at) or $no->(); next }
    if ($kind eq 'folder') { -d $at || mkdir $at or $no->(); chmod oct $mode, $at or $no->(); next }
    unlink $at;
    if ($kind eq 'link') { symlink show($held), $at or $no->(); next }
    open my $out, '>:raw', $at or $no->();
    print {$out} $held =~ /\0/ ? $held : show($held);
    close $out or $no->();
    chmod oct $mode, $at or $no->();
  }
  say_it($answer->{status}, show($answer->{out}), show($answer->{err}));
}
sub say_it {
  my ($status, $out, $err) = @_;
  my @parts = split /\0/, $out, -1;
  my $tail = pop(@parts) // '';
  $err =~ tr/\0//d;
  print join "\0", 'have', $status, scalar(@parts), @parts, $tail, $err, '';
}

sub ask {
  my ($from, $umask, $name, $program, $has, @rest) = @_;
  my $input = join "\0", splice @rest, 0, 1 + shift @rest;
  my %env = map { /\A([^=]*)=(.*)\z/s ? ($1, $2) : () } splice @rest, 0, shift @rest;
  shift @rest;
  umask oct $umask;
  my ($held, $known, $key);
  if (my $own = of_the_system($program) ? native($name, $from, \@rest, $has ? $input : undef, \%env) : undef) {
    if (!$again || $own->[2]) { say_it(@$own[0, 1], ''); return }
    $held = { status => $own->[0], out => hide($own->[1]), err => '', changed => [] };
    $known = { read => sub { '' }, now => '', writes => [], before => {} };
  } else {
    $known = eval { known_of($name, $program, $from, \@rest, $has, $input, \%env) };
    if (!$known) { die $@ if $@ ne "real\n"; $asks++; print "real\0"; return }
    # All of a key goes through hide, or it would hold in this folder alone, but for what a
    # filter is given, whose length may be the answer.
    my @words = (scalar(@rest), @rest, "\2", $input);
    $key = sha256_hex(hide(join "\1\1", machine(\%env), is_program($program), $umask, $name, $from, $known->{filters} ? sha256_hex(join "\1\1", @words) : @words,
      "\2", $known->{env}, "\2", $known->{now}, "\2", map { "$_ " . told($known->{before}{$_}) } @{$known->{writes}}));
    $held = kept($key);
    if ($held && !$again) { give($held); return }
  }
  my $id = ++$asks;
  # A job beside others may write anywhere, and no one can say which of them did.
  $asked{$id} = { %$known, key => $key, held => $held, said => join(' ', $name, @rest), logged => logs_of($known->{logs}), all => $again && !$env{RK_SIDE_BY_SIDE_GROUPS} ? everything() : undef };
  open my $out, '>:raw', "$scratch/answers.$id.in" or die "answers.pl: $!\n";
  print {$out} $input;
  close $out;
  print "run\0$id\0";
}
sub ran {
  my ($id, $status) = @_;
  my $asked = delete $asked{$id};
  my ($out, $err) = map { slurp("$scratch/answers.$id.$_") // '' } qw(out err);
  unlink map { "$scratch/answers.$id.$_" } qw(in out err);
  my @changed;
  for my $at (@{$asked->{writes}}) {
    my ($was, $is) = ($asked->{before}{$at}, held($at));
    for my $name (reverse sort grep { !exists $is->{$_} } keys %$was) { push @changed, [hide($name eq '' ? $at : "$at/$name"), 'gone', '', ''] }
    for my $name (sort grep { ($was->{$_} // '') ne $is->{$_} } keys %$is) {
      my $path = $name eq '' ? $at : "$at/$name";
      my ($kind, $mode) = split / /, $is->{$name};
      my $text = $kind eq 'file' ? slurp($path) : $kind eq 'link' ? readlink $path : '';
      push @changed, [hide($path), $kind, $mode, $text =~ /\0/ ? $text : hide($text)];
    }
  }
  my $logs = logs_of($asked->{logs});
  for my $name (sort keys %$logs) {
    my $was = $asked->{logged}{$name} // 0;
    push @changed, [hide("$asked->{logs}/$name"), 'added', '', hide(substr slurp("$asked->{logs}/$name"), $was)] if $logs->{$name} > $was;
  }
  my $answer = { status => $status, out => hide($out), err => hide($err), changed => \@changed };
  compare($asked, $answer, $asks == $id) if $again;
  # Not kept when it couldn't start, a signal ended it or git failed (128), when what it
  # read changed meanwhile, or when it says this folder's name in a way hide doesn't know, or
  # which package asked.
  my ($last) = $physical =~ m{([^/]*)\z};
  my $once = join '|', map { quotemeta } grep { length($_ // '') } $last, $asked->{run};
  if (!$asked->{held} && $status < 126 && !grep({ /$once/ } $answer->{out}, $answer->{err}, map { @$_[0, 3] } @changed)
      && (eval { $asked->{read}->() } // '') eq $asked->{now}) {
    $kept{$asked->{key}} = $answer;
    Storable::nstore($answer, "$store/.$$") && rename "$store/.$$", "$store/$asked->{key}";
  }
  say_it($status, $out, $err);
}

# --- Asked again, under RKT_ANSWERS_AGAIN -------------------------------------------------

# A line in answers.wrong for each thing the real program did that the answer kept for it
# didn't say, and for each file it wrote that its form doesn't name; and one in
# answers.again for each answer compared.
sub compare {
  my ($asked, $answer, $alone) = @_;
  my @apart;
  if (my $held = $asked->{held}) {
    # What is worked out here was never kept, so it proves nothing of one that was.
    note('again', $asked->{said}) if $asked->{key};
    push @apart, "its status is $answer->{status}, and was kept as $held->{status}" if $answer->{status} != $held->{status};
    push @apart, 'its output is another' if $answer->{out} ne $held->{out};
    push @apart, 'what it says on stderr is another' if $answer->{err} ne $held->{err};
    # gzip writes the time in its own header.
    my ($was, $is) = map { +{ map { my @part = @$_; substr($part[3], 4, 4) = '' if $part[0] =~ /\.tar\.gz\z/ && length $part[3] > 8; ($part[0] => join "\0", @part[1 .. 3]) } @{$_->{changed}} } } $held, $answer;
    push @apart, map { "what it wrote in $_ is another" } grep { ($was->{$_} // '') ne ($is->{$_} // '') } sort keys %{{%$was, %$is}};
  }
  if ($alone && $asked->{all}) {
    my ($was, $is) = ($asked->{all}, everything());
    my @may = map { my $at = $_; $at =~ s{\A\Q$_\E(?=/)}{$physical} for $scratch, $single; $at } grep { defined } @{$asked->{writes}}, $asked->{logs};
    for my $at (sort keys %{{%$was, %$is}}) {
      next if ($was->{$at} // '') eq ($is->{$at} // '') || grep { $at eq $_ || index($at, "$_/") == 0 } @may;
      push @apart, "it wrote $at, which its form doesn't name";
    }
  }
  note('wrong', show("$asked->{said}: $_")) for @apart;
}
sub note { my ($to, $line) = @_; $line =~ s/\s+/ /g; open my $out, '>>', "$scratch/answers.$to" or die "answers.pl: $!\n"; print {$out} "$line\n"; close $out }
# Every file in the scratch folder, by when it last changed, but for these tools' own and
# two that nothing reads: xcrun's note of where the tools are, and the empty folder that
# swift --version leaves. git writes its index again to save itself work, so that is what
# it holds, and gives an object it would have written a new time, so that is its name.
sub everything {
  my %all;
  my @left = map { "$physical/$_" } grep { !/\A(?:answers.*|tools-.*|real-starts|waiting|own-rm|out)\z/ } entries($physical);
  while (defined(my $at = shift @left)) {
    next if $at =~ m{/(?:xcrun_db[^/]*|TemporaryDirectory\.\w{6})\z};
    my @s = Time::HiRes::lstat($at) or next;
    if (-d _) { $all{$at} = "folder $s[2]"; push @left, map { "$at/$_" } entries($at) }
    elsif ($at =~ m{\.git/objects/[0-9a-f]{2}/[^/]+\z}) { $all{$at} = 'an object' }
    # A file with links goes by what it holds, not its ctime, which another spec's making
    # or dropping a link moves.
    else { $all{$at} = ($at =~ m{/\.git/index\z} ? eval { index_of($at) } : undef) // join ' ', @s[1, 2, 7, 9], $s[3] > 1 ? sha256_hex(slurp($at) // '') : $s[10] }
  }
  return \%all;
}

# --- What needs no program at all -----------------------------------------------------

# The filters, as the kit and its specs use them, on plain text.
# TEXT of the one file named, else the input; nothing for a file that isn't there.
sub given { my ($from, $files, $in) = @_; return @$files > 1 ? undef : @$files ? (-f within($from, $files->[0]) ? slurp(within($from, $files->[0])) : undef) : $in }
# A set of characters as tr names it, as perl does; nothing for one not known.
sub set_of {
  my ($set) = @_;
  return 'a-z' if $set eq '[:lower:]';
  return 'A-Z' if $set eq '[:upper:]';
  return ' \t\n\r\f\x0b' if $set eq '[:space:]';
  return { '\n' => '\n', '\0' => '\0', '\001' => '\001', '/' => '\/' }->{$set} // ($set =~ m{\A[ "|,:;]\z} ? $set : undef);
}
# A pattern of grep's as perl's: basic unless EXTENDED; nothing for what the two read otherwise.
sub pattern_of {
  my ($pattern, $extended) = @_;
  return undef if $pattern =~ /[^\x20-\x7e]|\\[^.\[\]*^\$\\\/"]|\(\?|[*+?]\?|[*+]\+|\[[^\]]*[\\\[]/;
  return undef if $pattern =~ /\A\^?\*/ || (!$extended && $pattern =~ /.\^/) || ($extended && $pattern =~ /(?:\A|[(|])[*+?{]|\{/);
  $pattern =~ s/([+?(){}|])/\\$1/g unless $extended;
  $pattern =~ s/([\@%#])/\\$1/g;
  $pattern =~ s/\$(?!\z|\||\))/\\\$/g;
  return eval { qr/$pattern/ };
}
sub filter {
  my ($name, $from, $args, $in) = @_;
  my @args = @$args;
  my (%o, $pattern);
  my $takes = { grep => 'Am', head => 'n', tail => 'n', cut => 'dfc', tr => '' }->{$name} // return undef;
  while (@args && $args[0] =~ /\A-(.+)/s) {
    my $o = $1;
    shift @args;
    last if $o eq '-';
    if ($name =~ /\A(?:head|tail)\z/ && $o =~ /\A\d+\z/) { $o{n} = $o; next }
    while (length $o) {
      my $one = substr $o, 0, 1, '';
      if (index($takes, $one) >= 0) { $o{$one} = length $o ? $o : shift(@args) // return undef; last }
      return undef unless index({ grep => 'qxFcEvn', head => '', tail => '', cut => '', tr => 'd' }->{$name}, $one) >= 0;
      $o{$one} = 1;
    }
  }
  if ($name eq 'tr') {
    my @sets = map { set_of($_) // return undef } @args;
    return undef if !defined $in || $in =~ /[^\x00-\x7f]/;
    if ($o{d}) { return undef unless @sets == 1; $in =~ s/[$sets[0]]//g; return [0, $in] }
    return undef unless @sets == 2 && ("@args" eq '[:lower:] [:upper:]' || !grep { /\A\[/ } @args);
    eval "\$in =~ tr/$sets[0]/$sets[1]/; 1" or return undef;
    return [0, $in];
  }
  $pattern = shift(@args) // return undef if $name eq 'grep';
  # A word after the files that is an option still, which macOS's own take.
  return undef if grep { /\A-/ } @args;
  my $text = given($from, \@args, $in) // return undef;
  return undef if $text =~ /\0/ || ($text =~ /[^\x00-\x7f]/ && !$o{F} && $name =~ /grep|cut/);
  my @lines = $text =~ /[^\n]*\n|[^\n]+\z/g;
  if ($name eq 'head' || $name eq 'tail') {
    my $n = $o{n} // 10;
    return undef unless $n =~ /\A[1-9]\d*\z/;
    return [0, join '', @lines <= $n ? @lines : $name eq 'head' ? @lines[0 .. $n - 1] : @lines[-$n .. -1]];
  }
  # A last line with no line break, which cut and grep each treat in a way of their own.
  return undef if length $text && $text !~ /\n\z/ && $name eq 'cut';
  chomp @lines;
  if ($name eq 'cut') {
    if (exists $o{c}) {
      my ($n) = $o{c} =~ /\A1-([1-9]\d?)\z/ or return undef;
      return exists $o{f} || exists $o{d} ? undef : [0, join '', map { substr($_, 0, $n) . "\n" } @lines];
    }
    my ($first, $open) = ($o{f} // '') =~ /\A([1-9])(-?)\z/ or return undef;
    my $by = $o{d} // "\t";
    return undef if length $by != 1;
    my $part = sub {
      my ($line) = @_;
      my @field = split /\Q$by\E/, $line, -1;
      return @field < 2 ? $line : join $by, grep { defined } $open ? @field[$first - 1 .. $#field] : $field[$first - 1];
    };
    return [0, join '', map { $part->($_) . "\n" } @lines];
  }
  return undef if $pattern eq '' || $pattern =~ /\n/ || ($o{A} // '1') !~ /\A\d+\z/ || exists $o{m} || ($o{c} && $o{q});
  my $is = $o{F} ? qr/\Q$pattern\E/ : pattern_of($pattern, $o{E}) // return undef;
  $is = qr/\A(?:$is)\z/ if $o{x};
  my ($hits, $left, $last, $out) = (0, 0, -1, '');
  for my $i (0 .. $#lines) {
    my $hit = $lines[$i] =~ $is ? 1 : 0;
    $hit = 1 - $hit if $o{v};
    $hits += $hit;
    $left = $hit ? 1 + ($o{A} // 0) : $left;
    next unless $left > 0;
    $left--;
    $out .= "--\n" if $o{A} && $last >= 0 && $last < $i - 1;
    $out .= ($o{n} ? $i + 1 . ($hit ? ':' : '-') : '') . "$lines[$i]\n";
    $last = $i;
  }
  return [$hits ? 0 : 1, $o{q} ? '' : $o{c} ? "$hits\n" : $out];
}

# What is worked out here, from the files as they are now, and never kept: a status, what
# is printed, and 1 after them where the real program would say something else. The clock a
# build reads stands still and a signing's random word is always one word, as a stand-in's
# would be, or no package would be the same twice. A wait is cut short, and the names of
# new temporary files count up, so that one run's are the next one's.
sub native {
  my ($name, $from, $args, $in, $env) = @_;
  my ($first, $last) = @$args ? @$args[0, -1] : ('', '');
  my $at = within($from, $last);
  if ($name eq 'cat' && !grep { /\A-/ || !-f within($from, $_) } @$args) {
    my @text = @$args ? map { slurp(within($from, $_)) } @$args : $in;
    return grep({ !defined } @text) ? undef : [0, join '', @text];
  }
  return [0, readlink($at) . "\n"] if $name eq 'readlink' && @$args == 1 && -l $at;
  return [0, join '', map { Cwd::abs_path(within($from, $_)) . "\n" } @$args]
    if $name eq 'realpath' && @$args && !grep { /\A-/ || !-e within($from, $_) } @$args;
  if ($name eq 'stat' && @$args > 2 && "@$args[0, 1]" eq '-f %z %m') {
    my @held = map { [(lstat within($from, $_))[7, 9]] } @$args[2 .. $#$args];
    return [0, join '', map { "@$_\n" } @held] unless grep { !defined $_->[0] } @held;
  }
  return [0, time . "\n", 1] if $name eq 'date' && "@$args" eq '+%s';
  return [0, "2000-01-01T00:00:00Z\n", 1] if $name eq 'date' && "@$args" eq '-u +%Y-%m-%dT%H:%M:%SZ';
  return [0, '0123456789abcdef' x 3 . "\n", 1] if $name eq 'openssl' && "@$args" eq 'rand -hex 24';
  if ($name eq 'sleep' && @$args == 1 && $last =~ /\A0?\.\d+\z/) { select undef, undef, undef, 0.02; return [0, '', 1] }
  return [0, join '', map { "$_\0" } sort split /\0/, $in] if $name eq 'sort' && "@$args" eq '-z' && ($env->{LC_ALL} // '') eq 'C' && defined $in;
  if ($name eq 'shasum' && $first eq '-a' && ($args->[1] // '') =~ /\A(?:1|256)\z/) {
    my $sum = Digest::SHA->new($args->[1]);
    return [0, $sum->add($in)->hexdigest . "  -\n"] if @$args == 2 && defined $in;
    # The file a redirection named, which bash had opened, so it is there.
    return [0, $sum->addfile(within($from, $1), 'b')->hexdigest . "  -\n", 1] if @$args == 3 && $last =~ /\A<(.*)/s;
  }
  if ($name eq 'mktemp' && $last =~ /\A(.*?)X{6,}\z/s && ours(within($from, $1)) && (@$args == 1 || (@$args == 2 && $first eq '-d'))) {
    my ($start, $n) = ($1, 0);
    for (1 .. 100000) {
      my $new = sprintf '%s%06d', $start, ++$n;
      my $to = within($from, $new);
      return [0, "$new\n", 1] if @$args == 2 ? mkdir $to, 0700 : sysopen my $made, $to, POSIX::O_CREAT() | POSIX::O_EXCL() | POSIX::O_WRONLY(), 0600;
      return undef unless $!{EEXIST};
    }
    return undef;
  }
  return filter($name, $from, $args, $in);
}

{
  local $/ = "\0";
  while (defined(my $count = <STDIN>)) {
    chomp $count;
    my ($how, @word) = map { my $word = <STDIN>; exit unless defined $word; chomp $word; $word } 1 .. $count;
    local $/ = "\n";
    if ($how eq 'ask') { ask(@word) } elsif ($how eq 'ran') { ran(@word) }
  }
}
