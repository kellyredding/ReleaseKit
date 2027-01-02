# shellcheck shell=bash
# shellcheck disable=SC2016,SC2030,SC2031,SC2329 # other programs' texts; and each stand-in is a shell of its own, called by what is under test
# xcodebuild, xcodegen, lsregister, gh and the app's bin/package for
# xcode-build-spec: functions where the script under test has its tools as
# functions, and programs, each a link to the file program beside this one, where
# make and the kit's real scripts start them. What each is told is a line in
# RKT_CALLS, in order, and RKT_ variables say how it goes.

called() { echo "$*" >>"$RKT_CALLS"; }
# Whether NAME is in the environment, which a shell's own variable isn't.
given() { [[ $'\n'"$(compgen -e)"$'\n' == *$'\n'"$1"$'\n'* ]]; }
# Waits for FILE, or for the spec to be gone, starting nothing: each look ends in a
# read of the spec's fifo RKT_NAP, where nothing is ever written, that times out. An
# hour at most, for a spec killed outright, whose folder stays. Only for a shell no
# signal is sent to: the held xcodebuild below waits in perl. Usage: until_there FILE
until_there() {
  local by=$((SECONDS + 3600))
  until [ -e "$1" ] || [ ! -e "$RKT_CALLS" ]; do
    [ "$SECONDS" -lt "$by" ] || return 1
    read -r -t 0.05 _ <>"$RKT_NAP" || true
  done
}
# Leaves a process running until RKT_RELEASE is there, its id in FILE, holding what a
# program started here would. MEASURED (bash 3.2): what is closed for a function stays
# open by a number of 10 or more, and a program it starts gets that, so those go; last
# of them 17, whose end says a build as functions is over. It is a program, since what
# one started here holds is the point, and ends on its own once RKT_CALLS is gone. It
# writes the id itself, once it holds no more than it will, and this waits for that.
# Usage: leaves FILE
leaves() {
  (exec /usr/bin/perl -e 'use POSIX (); POSIX::close($_) for 10 .. 16, 18 .. 255, 17; alarm 3600;
    open my $id, ">", $ARGV[2] or die; print $id "$$\n"; close $id;
    select(undef, undef, undef, 0.05) until -e $ARGV[0] || !-e $ARGV[1]' "$RKT_RELEASE" "$RKT_CALLS" "$1") </dev/null >/dev/null 2>&1 &
  until [ -s "$1" ] || ! kill -0 "$!" 2>/dev/null; do read -r -t 0.05 _ <>"$RKT_NAP" || true; done
}

# Makes what RKT_MAKES names, or the scheme's app or program, registering an app.
# RKT_XCODE is how it goes wrong: fails, nothing, empty (the program has nothing in
# it), plain (it can't be run), saves (the environment it was given), metal, or hold
# (until RKT_RELEASE, once the app is there; told to stop, it first ends what it is
# at, which makes the app once more).
xcodebuild() (
  set -eu
  scheme="" configuration="" folder="" project="" held="$*"
  called "xcodebuild $*"
  for name in ARCHS XCODE_XCCONFIG_FILE RK_ROOT RK_ARCHS; do ! given "$name" || called "xcodebuild was given $name"; done
  called "git entries ${GIT_CONFIG_COUNT:-0}"
  while [ $# -gt 0 ]; do
    case "$1" in
      -scheme) scheme="$2" ;; -configuration) configuration="$2" ;; -derivedDataPath) folder="$2" ;; -project) project="$2" ;;
    esac
    shift
  done
  [ -f "$project/project.pbxproj" ] || { echo "no project: $held" >&2; exit 66; }
  makes="${RKT_MAKES:-}"
  [ -n "$makes" ] || case "$scheme" in ExampleApp | "Example Tool") makes="Example Tool.app" ;; *) makes="$scheme" ;; esac
  products="$folder/Build/Products/$configuration"
  # Asked first, since where this is a program, as in the part whole, so is mkdir.
  [ -d "$products" ] && [ -d "$folder/Logs" ] || mkdir -p "$products" "$folder/Logs"
  [ ! -e "$products/$makes" ] || called "the last $makes was still there"
  echo log >"$folder/Logs/log"
  case "${RKT_XCODE:-}" in
    fails) echo "error: it doesn't compile"; exit 65 ;;
    nothing) echo made >"$folder/Build/other"; exit 0 ;;
    metal)
      echo "error: unable to spawn process '/var/MetalToolchain/usr/bin/metal' (No such file or directory)"
      mkdir -p "$folder/Build/Intermediates.noindex/XCBuildData"
      exit 65 ;;
    # As env would print it.
    saves) for name in $(compgen -e); do printf '%s=%s\n' "$name" "${!name}"; done >"$folder/Build/saved" ;;
  esac
  case "$makes" in
    *.app)
      mkdir -p "$products/$makes/Contents/MacOS"
      echo '<plist version="1.0"><dict><key>CFBundleExecutable</key><string>Example Tool</string></dict></plist>' >"$products/$makes/Contents/Info.plist"
      program_at "$products/$makes/Contents/MacOS/Example Tool"
      echo "$(cd "$products" && pwd -P)/$makes" >>"$RKT_LS" ;;
    *) for one in $makes; do program_at "$products/$one"; done ;;
  esac
  if [ "${RKT_XCODE:-}" = hold ]; then
    # What started it ends first, as it may or may not at a signal to them all: then
    # only its output, which it holds open, says it is still at work. It goes on for 5 s,
    # or until the clean-up takes the app away, which has to wait for it.
    again() {
      trap '' INT TERM HUP
      # Two programs, on purpose: the signal went to the whole group, so the shell to
      # end may be dead and reaped already, its number another program's. ps says whose
      # parent it is at this moment, and 1 is sent nothing. A number noted earlier
      # would be fewer programs, and the rule on ending processes comes first.
      command /usr/bin/perl -e 'my $up = getppid; ($up) = `/bin/ps -o ppid= -p $up` =~ /(\d+)/; kill KILL => $up if ($up // 0) > 1;
        for (1 .. 100) { last if !-e $ARGV[0]; select undef, undef, undef, 0.05 }' "$products/$makes"
      mkdir -p "$products/$makes"
      echo "$(cd "$products" && pwd -P)/$makes" >>"$RKT_LS"
      exit 1
    }
    trap again INT TERM HUP
    # The signal ends the wait below too: set -e would end this before the trap, and so
    # would what bash says of it, written to a pipe nobody reads any more.
    trap '' PIPE
    : >"$RKT_HELD"
    # In a program, not in this shell: the signal cases send it INT, TERM and HUP as it
    # waits, and bash 5.3.9 spins for good where a trap that starts during a timed read
    # is still at work when the read's time is up, at the shell's next $( ).
    command /usr/bin/perl -e 'alarm 3600; select(undef, undef, undef, 0.05) until -e $ARGV[0] || !-e $ARGV[1]' \
      "$RKT_RELEASE" "$RKT_CALLS" || true
  fi
  called "xcodebuild ended"
)
program_at() {
  printf '%s\n' '#!/bin/dash' 'echo "$1"' >"$1"
  [ "${RKT_XCODE:-}" != empty ] || : >"$1"
  [ "${RKT_XCODE:-}" = plain ] || chmod 755 "$1"
}

# As the real one is: a project in --project's folder or this one, made of what
# project.yml says, and a file it includes, and the source files there are, those
# beside the app's folder where it names ../Shared, taking the old one away but for
# the packages' versions. RKT_GEN_FAILS fails it or, when it is "place", only in the
# app's own folder.
xcodegen() (
  set -eu
  called "xcodegen $*"
  dir="" up="" package="" beside=()
  while [ $# -gt 0 ]; do case "$1" in --project) dir="$2/" up=../../../ ;; esac; shift; done
  case "${RKT_GEN_FAILS:-},$dir" in 1,* | place,) echo "xcodegen's own words: a bad line" >&2; exit 1 ;; esac
  said="$(<project.yml)"
  if [[ "$said" == *"include: "* ]]; then
    more="${said#*include: }"
    said+=$'\n'"$(<"${more%%$'\n'*}")"
  fi
  [[ "$said" != *../Shared* ]] || beside=(../Shared/*)
  [[ "$said" != *packages:* ]] || package="L = { isa = XCLocalSwiftPackageReference; relativePath = \"${up}../Shared\"; };"
  project="${dir}ExampleApp.xcodeproj"
  versions=project.xcworkspace/xcshareddata/swiftpm/Package.resolved
  kept=""
  [ ! -f "$project/$versions" ] || kept="$(<"$project/$versions")"
  [ ! -e "$project" ] || rm -rf "$project"
  mkdir -p "$project/${versions%/*}" "$project/xcshareddata/xcschemes"
  [ -z "$kept" ] || printf '%s\n' "$kept" >"$project/$versions"
  {
    printf '// %s\n' "${said//$'\n'/$'\n'// }" Sources/* ${beside[@]+"${beside[@]}"}
    echo "{ objects = { $package P = { isa = PBXProject; mainGroup = M; }; M = { isa = PBXGroup; children = ( ); }; }; rootObject = P; }"
  } >"$project/project.pbxproj"
  echo "<Workspace/>" >"$project/project.xcworkspace/contents.xcworkspacedata"
  echo "<Scheme/>" >"$project/xcshareddata/xcschemes/ExampleApp.xcscheme"
)

# Launch Services' list is RKT_LS, a path a line. It keeps one whose files are
# gone, whatever it is told, and takes a link for what it leads to. With
# RKT_LS_LEAVES a file, the first asked leaves a process running, its id there.
lsregister() {
  local there=gone record="${2%/*}/.${2##*/}.made" run="" one left=""
  [ -z "${RKT_LS_LEAVES:-}" ] || [ -s "$RKT_LS_LEAVES" ] || leaves "$RKT_LS_LEAVES"
  [ ! -d "$2" ] || there=there
  called "lsregister $1 ${2##*/}, $there"
  [ ! -f "$record" ] || read -r run <"$record" || true
  [ -z "$run" ] || called "its record still named a build"
  [ "$1 $there" = "-u there" ] || return 1
  there="$(cd "$2" && pwd -P)"
  while IFS= read -r one; do [ "$one" = "$there" ] || left+="$one"$'\n'; done <"$RKT_LS"
  printf '%s' "$left" >"$RKT_LS"
}

gh() {
  called "gh $*"
  [ -z "${RKT_SIGNED_OUT:-}" ] || { echo "You are not logged into any GitHub hosts. To log in, run: gh auth login" >&2; return 1; }
  [ "$1 $2" = "auth status" ]
}

# The app's own bin/package, which names a toolchain, as a record with none is never
# trusted. With RKT_PAUSES it says it is there, and waits. With
# RKT_DIES, as a function, it ends the build itself, as a mistake in that would.
package() {
  called "package $*"
  # shellcheck disable=SC2154 # unset, which is the mistake
  [ -z "${RKT_DIES:-}" ] || : "$rkt_never_set"
  [ -z "${RKT_NO_METAL:-}" ] || { echo "no Metal here" >&2; return 1; }
  [ -z "${RKT_PAUSES:-}" ] || { : >"$RKT_PAUSES"; until_there "$RKT_PAUSES.go"; }
  [ "${1:-}" != --toolchain ] || echo "swift (stand-in)"
}
