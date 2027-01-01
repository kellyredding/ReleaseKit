# shellcheck shell=bash
# shellcheck disable=SC2154,SC2016 # rkt_tmp is the spec's; the script's own shell expands the guard
# A script under test as a process of its own, for the cases a fork of the spec
# can't show (in-fork.sh says which), held to the same rule as a fork: this
# machine's own op and security are never run, by name or by the path they are
# installed at, and its codesign only ad hoc. A bash started anew reads the file
# BASH_ENV names before its script, so the guard is there in the script and in
# every bash it starts, which looks at what PATH finds at each call: a script may
# change PATH, or run on once the spec's own stand-ins are gone.
#
# A spec sources this after in-fork.sh, and calls rkt_own_start after
# rkt_in_fork_start. What in-fork.sh can't see isn't seen here either, nor what a
# script hands to env -i. Each of the three is a function here whatever PATH holds,
# so `command -v op` finds one: a case about a missing op is a fork's.

# The guard's file, for a case that starts its process itself.
rkt_own_guard=""
# Usage: rkt_own_start
rkt_own_start() {
  rkt_own_guard="$rkt_tmp/own-guard.sh"
  {
    declare -f rkt_adhoc_only
    printf 'rkt_own_refuses() { echo "$1" >>%q; echo "the case would have run this machine'\''s own $1" >&2; return 70; }\n' \
      "$rkt_tmp/logs/refused"
    printf '%s() { rkt_own_refuses %s; }\n' /usr/bin/security security /usr/local/bin/op op /opt/homebrew/bin/op op
    printf '%s\n' '/usr/bin/codesign() { if rkt_adhoc_only "$@"; then command /usr/bin/codesign "$@"; else rkt_own_refuses codesign; fi; }'
    # By name, where PATH finds one that isn't the spec's as it is called.
    printf 'rkt_own_ours() { case "$(type -P "$1")" in "" | %q/*) ;; *) return 1 ;; esac; }\n' "$rkt_tmp"
    printf '%s\n' 'op() { if rkt_own_ours op; then command op "$@"; else rkt_own_refuses op; fi; }' \
      'security() { if rkt_own_ours security; then command security "$@"; else rkt_own_refuses security; fi; }' \
      'codesign() { if rkt_own_ours codesign; then command codesign "$@"; else /usr/bin/codesign "$@"; fi; }'
  } >"$rkt_own_guard"
}

# Runs COMMAND in DIR as rkt_run does, each WORD before -- env's (-i, -u NAME,
# then NAME=VALUE), with the guard. Usage: rkt_own DIR [WORD]... -- COMMAND...
rkt_own() {
  local rkt_dir="$1" rkt_words=()
  shift
  while [ "$1" != -- ]; do rkt_words+=("$1"); shift; done
  shift
  rkt_run "$rkt_dir" env ${rkt_words[@]+"${rkt_words[@]}"} BASH_ENV="$rkt_own_guard" "$@"
  rkt_fork_counts
}
