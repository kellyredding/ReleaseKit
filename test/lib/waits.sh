# shellcheck shell=bash
# shellcheck disable=SC2154 # rkt_tmp is the spec's
# How a spec and a stand-in it started take turns: by a word, never by a time,
# so no case is up to how busy the machine is. The ten minutes here only end a
# hang, and the case then fails, saying what never came. Waiting for anything
# else is helpers.sh's rkt_await.
#
# A stand-in says a word, and may wait for the spec's, each opened both ways, so
# that neither waits for good to open one whose spec has gone:
#
#   echo running 1<>"$RKT_WORD"
#   read -r -t 600 _ <>"$RKT_GO_ON"
#
# A spec sets rkt_tmp, sources helpers.sh then this, and calls rkt_waits_start;
# fds 12 and 13 are then these waits' own.

# Both fifos are held open here, so a word said is kept until it is read.
# Usage: rkt_waits_start
rkt_waits_start() {
  export RKT_WORD="$rkt_tmp/word" RKT_GO_ON="$rkt_tmp/go-on"
  mkfifo "$RKT_WORD" "$RKT_GO_ON"
  exec 12<>"$RKT_WORD" 13<>"$RKT_GO_ON"
}

# A stand-in has said WORD. Usage: rkt_hears WORD
rkt_hears() {
  local rkt_word=""
  read -r -t 600 rkt_word <&12 || true
  [ "$rkt_word" = "$1" ] || { echo "        never said: $1" >&2; return 1; }
}

# Lets the stand-in that waits for it go on. Usage: rkt_go_on
rkt_go_on() { echo on >&13; }

# The process PID, or the group -PID, has ended. Usage: rkt_ended PID
rkt_ended() { ! kill -0 -- "$1" 2>/dev/null; }
