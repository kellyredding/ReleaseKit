# shellcheck shell=bash
# For a case about whom a script would signal: it must be unable to signal
# anything, even when the guard it tests is broken. A shell that has called
# rkt_only_records sends nothing: every signal is a line of a file instead.
#
#   kill                 a function that writes its words, "kill -TERM -- -7000020",
#                        and never calls the builtin. For -0 it answers rkt_there,
#                        which a case defines: here, that nothing is there
#   /usr/bin/perl        the real one, given the script's text with its comments out
#                        and every "kill" in it a sub that writes, "perl -KILL 7000020".
#                        What the system says of a process (proc_info) is made up for
#                        each in RKT_TOLD, "PID SECOND"..., the second it started, or
#                        SECOND/GROUP where it leads no group, or gone, or refused. A
#                        text that still could send a signal is never started:
#                        "refused", and status 98
#   the script itself    may hold no other way to one: a "builtin kill", a killall
#
# A case's shell calls it once the script is sourced, so nothing there replaces
# these, and its made-up processes have numbers macOS never hands out (above
# 99999). Usage: rkt_only_records RECORD SCRIPT

rkt_only_records() {
  local rkt_text
  export RKT_SENT="$1" RKT_TOLD=""
  : >"$RKT_SENT"
  rkt_text="$(<"$2")"
  case "$rkt_text" in
    '' | *"builtin kill"* | *"command kill"* | *"exec kill"* | *pkill* | *killall* | *"enable "* | */bin/kill* | *"unset -f"*)
      rkt_refuses "a way to send a signal that no stand-in is for, in $2"
      exit 98 ;;
  esac
  # Asked with signal 0, which changes nothing should either be the real one.
  kill -0 "$$" || true
  /usr/bin/perl -e 'kill 0, $ARGV[0]; # a kill in a comment' "$$" || true
  if [ "$(<"$RKT_SENT")" != "kill -0 $$"$'\n'"perl 0 $$" ]; then
    echo "the stand-ins for kill aren't in place: $(<"$RKT_SENT")" >&2
    exit 98
  fi
  : >"$RKT_SENT"
}

rkt_refuses() {
  echo "refused: $1" >>"$RKT_SENT"
  echo "refused: $1" >&2
  return 98
}

rkt_there() { return 1; }

kill() {
  echo "kill $*" >>"$RKT_SENT"
  [ "$1" != -0 ] || rkt_there "${!#}"
}

/usr/bin/perl() {
  local rkt_line rkt_code="" rkt_left
  [ "$1" = -e ] || { rkt_refuses "a perl started another way: $1"; return 98; }
  while IFS= read -r rkt_line; do rkt_code+="${rkt_line%%"# "*}"$'\n'; done <<<"$2"
  rkt_code="${rkt_code//kill/rkt_sent}"
  rkt_code="${rkt_code//"syscall(336, 2, "/rkt_told(}"
  # getsid alone is left to ask the system itself.
  rkt_left="${rkt_code//"syscall(310, "/}"
  case "$rkt_left" in
    *kill* | *syscall* | *POSIX* | *system* | *exec* | *eval* | *require* | *qx* | *'`'*)
      rkt_refuses "a perl that could send a signal"
      return 98 ;;
  esac
  command /usr/bin/perl -e 'sub rkt_sent { open my $sent, ">>", $ENV{RKT_SENT} or exit 98; print $sent "perl @_\n"; close $sent; $_[0] ? @_ - 1 : 0 }
    sub rkt_told {
      my %told = split " ", $ENV{RKT_TOLD};
      my $of = $told{$_[0]} // "gone";
      if ($of !~ /^\d/) { $! = $of eq "gone" ? 3 : 1; return -1 }
      my ($second, $group) = split m{/}, $of;
      substr($_[3], 100, 4) = pack "L", $group // $_[0];
      substr($_[3], 120, 8) = pack "Q", $second;
      return 136;
    }
'"$rkt_code" "${@:3}"
}
