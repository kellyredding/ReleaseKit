# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034 # rkt_tmp, rkt_root and h are the spec's, the rest are its to read
# install-core-setup.sh for a spec of many installs: the same names, but each
# installer runs with its tools as functions (in-shell.sh, and stand-ins in
# fixtures/in-shell/install-tools.sh), so one starts next to nothing where it
# started about fifty programs. It sources both, in place of the setup; each
# installer is still a process of its own, under /bin/bash.

# Without the // that a TMPDIR ending in a / leaves.
rkt_tmp="${rkt_tmp//\/\///}"
# shellcheck source=SCRIPTDIR/in-shell.sh
. "$rkt_root/test/lib/in-shell.sh"
mkdir -p "$rkt_tmp/tmp"
rkt_in_shell_start
# Nothing reads a signature but the installers' own stand-in, so none is made.
# shellcheck disable=SC2329 # the setup calls it
codesign() { :; }
# shellcheck source=SCRIPTDIR/install-core-setup.sh
. "$rkt_root/test/lib/install-core-setup.sh"

# What the next installs find in their environment beside HOME, PATH and TMPDIR,
# as NAME=VALUE, and the file of their stand-ins.
ins_env=()
ins_stand_ins="$rkt_root/test/fixtures/in-shell/install-tools.sh"

# The setup's assembled, with LINEs put into the installer it made already.
ins_text="$(<"$install_sh")"
ins_names="${ins_text%%RK_MIN_MACOS=14*}RK_MIN_MACOS=14"
ins_text="${ins_text#"$ins_names"$'\n'}"
assembled() {
  local file="$1"
  shift
  printf '%s\n' "$ins_names" "$@" "$ins_text" >"$file"
}

# Usage: ins_runs HOME INSTALL-SH [ARG]...
ins_runs() {
  local pair
  mkdir -p "$1"
  {
    for pair in ${ins_env[@]+"${ins_env[@]}"}; do printf 'export %s=%q\n' "${pair%%=*}" "${pair#*=}"; done
    printf 'ins_fakes=%q\n. %q\n' "${fakes:-}" "$ins_stand_ins"
  } >"$rkt_tmp/given.sh"
  rkt_in_shell /bin/bash "$1" /usr/bin:/bin:/usr/sbin:/sbin "$rkt_tmp/given.sh" "${@:2}"
}
installs() { ins_runs "$1" "$2" --from "$3" --no-register "${@:4}"; }
full_installs() {
  mkdir -p "$1"
  : >"$1/hooks.log"
  ins_runs "$1" "$2" --from "$3" "${@:4}"
}

# An older copy of the program at PATH, by the name ps shows, started from a
# subshell, so launchd is its parent, as it is of what launchd starts: ended, it is
# gone, never a zombie that kill -0 still finds. Its pid is in running_pid. It reads
# a fifo only the spec writes, so it runs until ended, however long an install takes.
# Any a case leaves, the spec ends as it exits: OBSERVED (macOS 26.6, busy), a
# reader isn't always woken when the last writer of its fifo is gone.
# Usage: older_copies_setup, once, in place of the spec's trap; then old_copy_runs PATH [WORD]
older_copies_setup() {
  older_copies=""
  # `command`, since the function ends this shell when the file tools have ended.
  trap 'older_copies_end; command rm -rf "${rkt_tmp:?}"; rkt_exit_guard' EXIT
  mkfifo "$rkt_tmp/hold"
  exec 16<>"$rkt_tmp/hold"
}
copy_of() { exec -a "$1" /bin/cat "${@:2}" <"$rkt_tmp/hold" >/dev/null 2>&1 16>&- 18>&- 19<&-; }
old_copy_runs() {
  (copy_of "$@" & echo $! >"$rkt_tmp/old.pid")
  read -r running_pid <"$rkt_tmp/old.pid"
  old_copy_shown "$running_pid" 1 "$*"
}
# Notes a copy just started, and waits until ps shows it. Usage: as shown_as
old_copy_shown() {
  older_copies="$older_copies$1 $2 $3"$'\n'
  rkt_await shown_as "$@"
}
# Ends each still running that ps still shows as the one started, since another
# process may have its pid by now.
older_copies_end() {
  local pid parent command
  while read -r pid parent command; do
    if [ -n "$pid" ] && ! gone "$pid" && shown_as "$pid" "$parent" "$command"; then rkt_kill TERM "$pid"; fi
  done <<<"$older_copies"
}
# Usage: shown_as PID PARENT COMMAND: what ps shows of PID.
shown_as() {
  local parent command
  read -r parent command <<<"$(ps -o ppid=,command= -p "$1" || true)"
  [ "$parent $command" = "$2 $3" ]
}
gone() { ! kill -0 "$1" 2>/dev/null; }

# What the checks read of a file, by default the last output, in this shell.
# Usage: last_lines COUNT
last_lines() {
  local line all=() i
  while IFS= read -r line || [ -n "$line" ]; do all+=("$line"); done <"$rkt_tmp/out"
  i=$((${#all[@]} > $1 ? ${#all[@]} - $1 : 0))
  while [ "$i" -lt "${#all[@]}" ]; do
    printf '%s\n' "${all[i]}"
    i=$((i + 1))
  done
}
# The number of each line matching the glob GLOB. Usage: lines_like GLOB [FILE]
lines_like() {
  local line n=0
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    # shellcheck disable=SC2053 # a glob, as asked
    [[ "$line" != $1 ]] || echo "$n"
  done <"${2:-$rkt_tmp/out}"
}
# Usage: count_like GLOB [FILE]: how many lines match.
count_like() {
  local found
  found="$(lines_like "$@")"
  # shellcheck disable=SC2086 # a word for each
  set -- $found
  echo $#
}
# Usage: has_line TEXT [FILE]: a whole line of it is TEXT.
has_line() {
  local line
  while IFS= read -r line || [ -n "$line" ]; do [ "$line" != "$1" ] || return 0; done <"${2:-$rkt_tmp/out}"
  return 1
}
# Usage: nothing_in FOLDER
nothing_in() {
  local f
  for f in "$1"/* "$1"/.[!.]*; do
    if [ -e "$f" ] || [ -L "$f" ]; then return 1; fi
  done
}
logged() {
  has_line "$1" "$h/hooks.log" && return 0
  sed 's/^/        /' "$h/hooks.log" "$rkt_tmp/out" >&2
  return 1
}
