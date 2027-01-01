# shellcheck shell=bash
# shellcheck disable=SC2154,SC2016 # rkt_tmp is the spec's, the rest in-shell.sh's; jq expands its own
# approval.sh's jq, started once for a whole spec and asked again and again: each
# match is the same program, its texts alone differing, and starting jq is what
# a spec of them spends its time on. It runs that very program, as approval.sh
# hands it over, and any other call starts the real one. approval-spec holds its
# answers to those of a jq started for each.
#
# A spec sources this after in-fork.sh, whose forks it is asked from, one at a
# time, and calls rkt_jq_start once rkt_in_fork_start has run. fds 13 and 14 are its.

# The jq of this spec's, answering as JQ, the path of one, does, from now on.
# PROGRAM is approval.sh's own. Usage: rkt_jq_start JQ PROGRAM
rkt_jq_start() {
  rkt_jq_stop
  rkt_jq_own="$1"
  rkt_jq_program="$2"
  rm -f "${rkt_tmp:?}/jq-asked" "${rkt_tmp:?}/jq-said"
  mkfifo "$rkt_tmp/jq-asked" "$rkt_tmp/jq-said"
  # Opened as in-shell.sh opens the file tools' two.
  {
    # A \1 begins what the program failed with, and a \4 ends each answer.
    "$1" --unbuffered -r '. as {$text, $names, $others, $want, $words} | null | (try ('"$2"'
      ) catch "\u0001\(.)"), "\u0004"' <"$rkt_tmp/jq-asked" >"$rkt_tmp/jq-said" 2>"$rkt_tmp/jq-failed" 16>&- 17>&- 18>&- 19<&- &
    exec 13>"$rkt_tmp/jq-asked" 14<"$rkt_tmp/jq-said"
  } 16<>"$rkt_tmp/jq-asked" 17<>"$rkt_tmp/jq-said"
}
# Ends it: it reads to the end of what it is asked.
rkt_jq_stop() { exec 13>&- 14<&-; }

# TEXT as JSON holds it, in rkt_json; 1 for one with a byte it has no form for here.
rkt_jq_string() {
  local LC_ALL=C
  rkt_json="${1//\\/\\\\}"
  rkt_json="${rkt_json//\"/\\\"}"
  rkt_json="${rkt_json//$'\n'/\\n}"
  rkt_json="${rkt_json//$'\t'/\\t}"
  rkt_json="\"${rkt_json//$'\r'/\\r}\""
  [[ "$rkt_json" != *[$'\001'-$'\037']* ]]
}

# jq, in a fork: status 5 and its line for a program that fails, as the real one.
# Usage: jq() { rkt_jq "$@"; }
rkt_jq() {
  local LC_ALL=C rkt_json rkt_asks="" rkt_name rkt_l
  if [ "$#" != 18 ] || [ "${18}" != "$rkt_jq_program" ] \
    || [ "$1 $2 $3 $4 $6 $7 $9 ${10} ${12} ${13} ${15} ${16}" != "-n -r --arg text --arg names --arg others --arg want --argjson words" ]; then
    rkt_real "$rkt_jq_own" "$@"
    return
  fi
  for rkt_name in 4 7 10 13; do
    rkt_l=$((rkt_name + 1))
    rkt_jq_string "${!rkt_l}" || { rkt_real "$rkt_jq_own" "$@"; return; }
    rkt_asks="$rkt_asks\"${!rkt_name}\":$rkt_json,"
  done
  printf '{%s"words":%s}\n' "$rkt_asks" "${17}" >&13
  while IFS= read -r rkt_l <&14; do
    case "$rkt_l" in
      $'\004') return 0 ;;
      $'\001'*) echo "jq: error (at <unknown>): ${rkt_l#?}" >&2; IFS= read -r rkt_l <&14; return 5 ;;
      *) printf '%s\n' "$rkt_l" ;;
    esac
  done
  return 3
}
