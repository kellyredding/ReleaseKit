# shellcheck shell=bash
# shellcheck disable=SC2154 # RK_PRIVATE_LISTS is the app's half's
# The shared half of every app's scripts/check-disclosure.sh, which refuses
# private details in what the app's repository publishes. The app's half,
# scripts/check-disclosure.app.sh, comes before it (README.md, "Private
# details"); one complete file is assembled of the two, since it is also run as
# a lone copy, from a folder with nothing else in it.
#
#   scripts/check-disclosure.sh      every file here git doesn't ignore, as it is now
#   ... --staged                     what the commit being made adds
#   ... --message FILE               a commit's message
#   ... --commits REVISION...        each commit `git rev-list REVISION...` gives
#   ... --push REMOTE                what a push would publish, as pre-push is told it
#   ... --history                    every commit, branch and tag of origin's
#   ... --release                    as with nothing, whatever the environment says
#   ... --release PATH...            as with --file, whatever the environment says
#   ... --file PATH...               these files' text, tracked or not
#   ... --archive ARCHIVE.tar.gz     a release's files, and what it records of them,
#                                    for listed words, home folders, tokens, private
#                                    keys and owners alone; with no app's half too
#
# A find prints its place and its kind, never the text; a file whose name is
# itself a find is given by its number. Exit 0 for clean, 1 for a find, 2 for a
# search that couldn't be made, a missing list among them.
# A list of private words has one name a line.

set -euo pipefail
# Bytes, so that no file's encoding stops a tool partway.
export LC_ALL=C
# A push sends the commits themselves, never what `git replace` or a graft shows here.
export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/dev/null
[ "${1:-}" = --push ] || exec </dev/null

# Says why nothing was proved. Never quotes an argument, a term or a path from
# the environment: any of them can hold what is being kept out.
rkd_refuse() { rkd_ended=1; echo "check-disclosure.sh: $1" >&2; exit 2; }

# Whether TEXT, as a $( ) gave it, ends in rkd_end. MEASURED (bash 3.2 and 5.3,
# settings.sh's rk_ask): one bash has no pipe to open for is empty, with status 0.
rkd_marked() { [[ "$1" == "$rkd_end" || "$1" == *$'\n'"$rkd_end" ]]; }

# FILE's text in rkd_text, read by the shell itself, since a $(<FILE) can come back
# empty the same way. Refuses with WHY where it can't be read. Usage: rkd_text_of FILE WHY
rkd_text_of() {
  rkd_text=""
  { IFS= read -r -d '' rkd_text || :; } <"$1" || rkd_refuse "$2, so nothing is proved clean"
}

# --- What an app's half calls, in its rk_disclosure_kinds ---------------------

rkd_kinds=() rkd_files=() rkd_patterns=() rkd_allowed=() rkd_reads=()

# Usage: rk_disclosure_kind KIND FILES PATTERN [ALLOWED]...: a pattern ripgrep
# takes, any case, in the files FILES is for ("" for all): ripgrep's too, its case
# as written, from the start of any folder or name in a path, which is where a "^"
# stands. ALLOWED: the whole of a match.
rk_disclosure_kind() {
  local allow allowed=""
  for allow in "${@:4}"; do allowed+="${allowed:+|}(?:$allow)"; done
  rkd_kinds+=("$1") rkd_files+=("$2") rkd_patterns+=("$3") rkd_allowed+=("$allowed") rkd_reads+=(match)
}

# Usage: rk_disclosure_addresses KIND [ALLOWED]...: dotted quads, wherever they
# stand. The whole run of letters, digits, dots and dashes around one is taken,
# after any %2F or \n, and rkd_addresses judges it.
rk_disclosure_addresses() {
  rk_disclosure_kind "$1" "" \
    '(%[0-9A-F]{2}|\\[nrt])?[A-Za-z0-9.-]*[0-9]{1,3}(\.[0-9]{1,3}){3}[A-Za-z0-9.-]*' "${@:2}"
  rkd_reads[${#rkd_reads[@]} - 1]=address
}

# Everyday file names have some of these shapes. An image's that gives its scale is
# fine by itself, and only the app can say which others are its own. An app's older
# check may read this file, so none is written out.

# Usage: rk_disclosure_emails KIND [ALLOWED]...
rk_disclosure_emails() { rkd_emails "" "$@"; }

# Usage: rk_disclosure_emails_in_files KIND [ALLOWED]...: not in a commit's people or
# message, where a contributor's own stands. A ref's name, and a tag, are still read.
rk_disclosure_emails_in_files() { rkd_emails . "$@"; }

# Usage: rkd_emails FILES KIND [ALLOWED]...
rkd_emails() {
  rk_disclosure_kind "$2" "$1" '[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}' '(?i)[^@]*@[0-9]x\.(png|jpe?g|gif|tiff?|pdf)' "${@:3}"
}

# Usage: rk_disclosure_homes KIND [FOLDER]...: a folder in /Users or /home, in any
# case since macOS takes any, wherever in a path they stand, but these.
rk_disclosure_homes() {
  # In /Users a name may start with a mark or any letter, never with what opens a
  # pattern or a template, "<" "%" "(" "[" "{". A link writes "é" as %C3%A9.
  local name='[!#$+.=@^~-]*((?u:[\p{L}\p{M}\p{N}\p{So}_])|[\x80-\xff][a-z0-9_]|%[c-f][0-9a-f]%[89ab])(?u:[\p{L}\p{M}\p{N}._-])*'
  local folder allowed=()
  # The shell's word for whoever runs it names no one.
  # shellcheck disable=SC2016 # a pattern for a literal $
  for folder in '\$USER' "${@:2}"; do allowed+=("/[^/]+/(?:$folder)\\.?"); done
  rk_disclosure_kind "$1" "" "/(Us[e]rs/$name|h[o]me/[a-z0-9_][a-z0-9._-]*)" "${allowed[@]}"
  rkd_reads[${#rkd_reads[@]} - 1]=home
}

# Usage: rkd_named KIND PATTERN END [NAME]...: names that end in END, but these.
rkd_named() {
  local name allowed=()
  for name in "${@:4}"; do allowed+=("[.-]*(?:$name)(?i:$3)"); done
  rk_disclosure_kind "$1" "" "$2$3" ${allowed[@]+"${allowed[@]}"}
}

# Usage: rk_disclosure_local_hosts KIND [HOST]...: a machine's name on its own
# network, but these.
rk_disclosure_local_hosts() { rkd_named "$1" '[a-z0-9-]+' '\.l[o]cal\b' "${@:2}"; }

# Usage: rk_disclosure_tailnets KIND [NAME]...: a tailnet, or a machine on one, but
# these, each the whole of what stands before .ts.net.
rk_disclosure_tailnets() { rkd_named "$1" '[a-z0-9.-]+' '\.ts\.n[e]t(\b|_)' "${@:2}"; }

# Usage: rk_disclosure_op_accounts KIND [ACCOUNT]...: a 1Password sign-in address,
# but these accounts'.
rk_disclosure_op_accounts() { rkd_named "$1" '[a-z0-9_.-]+' '\.1passw[o]rd\.(com|ca|eu)(\b|_)' "${@:2}"; }

# Usage: rkd_led KIND LEAD PATTERN [ALLOWED]...: PATTERN at a word's start or right
# after LEAD, such as a \n written out, whose letter would hide that start. LEAD is
# then part of the find, so each ALLOWED may have it too.
rkd_led() {
  local allow allowed=()
  for allow in "${@:4}"; do allowed+=("(?i:$2)?(?:$allow)"); done
  rk_disclosure_kind "$1" "" "(\\b|$2)$3" ${allowed[@]+"${allowed[@]}"}
}

# Usage: rk_disclosure_op_ids KIND [ALLOWED]...: the shape of a 1Password ID. One of
# letters or of digits alone is a word or a number, and the last two are pieces of
# the program packed in test/forwarder, which every app vendors.
rk_disclosure_op_ids() {
  rk_disclosure_kind "$1" "" '\b[a-z0-9]{26}\b' \
    '[A-Za-z]+' '[0-9]+' '[a]gIqPP72ciiDIufa8k2Vtaklxs' '[3]5ps3VFspWUdm8P1VtdHx7JFe0' "${@:2}"
}

# Usage: rk_disclosure_references KIND [VAULT]...: 1Password references but to
# these vaults, and as ReleaseKit's own scripts write them. A vault can hold a
# space, so one reference's can run into the next: that is a find of its own.
rk_disclosure_references() {
  local vault allowed=('o[p]://(VAULT|<vault>|\(\[\^|[$](rkkn_vault_id|rkkn_vault_name|rksi_vault))')
  for vault in "${@:2}"; do allowed+=("o[p]://(?:$vault)"); done
  rk_disclosure_kind "$1" "" "o[p]://([^/\\s\"'\`)\\]},][^/\"'\`)\\]},]*)?" 'o[p]://' "${allowed[@]}"
  rk_disclosure_kind "$1" "" "o[p]://[^/\"'\`)\\]},]*o[p]://"
}

# Usage: rk_disclosure_clouds KIND [ALLOWED]...: an account's number, a resource's
# name, a host inside a company and a range of addresses, each after KIND. Part of a
# UUID or of a decimal can be twelve digits too, so each of those is taken whole.
rk_disclosure_clouds() {
  rk_disclosure_kind "$1: account number" "" '\b([0-9a-f]{8}(-[0-9a-f]{4}){3}-|[0-9]+\.)?[0-9]{12}(\.[0-9]+)?\b' \
    '(?i)[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9]{12}' '[0-9]+\.[0-9]{12}' '[0-9]{12}\.[0-9]+' "${@:2}"
  rkd_led "$1: resource name" '_|%[0-9a-f]{2}|\\[nrt]' 'a[r]n:[a-z-]*:' "${@:2}"
  rk_disclosure_kind "$1: internal host" "" '[a-z0-9.-]*\.(internal|corp|intranet)\b' "${@:2}"
  rk_disclosure_kind "$1: range of addresses" "" '\b[0-9]{1,3}(\.[0-9]{1,3}){3}/[0-9]{1,2}\b' "${@:2}"
}

# Usage: rk_disclosure_machine_names KIND [ALLOWED]...: this machine's names, read as
# it runs, since a path or a prompt copied from its terminal carries them. One under
# four letters is in ordinary words, and the short host name can be one.
rk_disclosure_machine_names() {
  local key name length unread="this machine's name couldn't be read, so nothing is proved clean"
  for key in ComputerName LocalHostName; do
    name="$(scutil --get "$key" 2>/dev/null)" && [ -n "$name" ] || rkd_refuse "$unread"
    # Here a length counts bytes.
    length="$(printf %s "$name" | LC_ALL=en_US.UTF-8 wc -m)" && [ -n "$length" ] || rkd_refuse "$unread"
    [ "$length" -ge 4 ] || continue
    name="$(printf %s "$name" | sed 's/[][\.*^$+?(){}|#&~-]/\\&/g')" && [ -n "$name" ] || rkd_refuse "$unread"
    # A kind's search folds the case of ASCII alone.
    rk_disclosure_kind "$1" "" "(?u:$name)" "${@:2}"
  done
}

# The next two are looked for in every app. Its half calls one only to name the kind,
# or to say what is fine.
rkd_tokens="" rkd_keys=""

# Usage: rk_disclosure_tokens KIND [ALLOWED]...: an API token. Short words joined by
# dashes, as a style sheet's or a key type's name is, are none. A GitHub app's has
# the app's number and a "_" before the rest.
rk_disclosure_tokens() {
  rkd_tokens=1
  rkd_led "$1" '_|%[0-9a-f]{2}|\\[nrt]' \
    '(sk-[a-z0-9_-]{20,}|gh[a-z]_([0-9]+_)?[a-z0-9]{20,}|github_pat_[a-z0-9_]{20,}|(xox[a-z]|xapp|xwfp)-[a-z0-9-]{10,})' \
    'sk(-[a-z]{1,14}[0-9]{0,5})+' "${@:2}"
  rkd_reads[${#rkd_reads[@]} - 1]=secret
}

# Usage: rk_disclosure_keys KIND [ALLOWED]...: the first line of a private key.
rk_disclosure_keys() {
  rkd_keys=1
  rk_disclosure_kind "$1" "" 'BEGIN [A-Z ]*PRIVATE KEY' "${@:2}"
  rkd_reads[${#rkd_reads[@]} - 1]=secret
}

# --- One text of everything to search, and where each line is from ------------

# git, whatever the person's settings say, running no hook. Its own words can hold
# a private name, so they are dropped, or kept in the file rkd_said names.
rkd_git() {
  git -c core.quotePath=false -c diff.suppressBlankEmpty=false -c core.hooksPath=/dev/null "$@" 2>"${rkd_said:-/dev/null}"
}
rkd_diff=(--unified=0 --patch --full-index --text --no-renames --no-color --no-ext-diff --no-textconv
  --src-prefix= --dst-prefix= --submodule=short --ignore-submodules=none)

# Usage: rkd_part COMMIT WHAT NUMBER NAME HOW: a line starting \002, before each
# part. A space goes before each line of a part's own text, so none reads as one.
rkd_part() { printf '\002%s\037%s\037%s\037%s\037%s\n' "$@"; }
rkd_indent() { tr '\0' '\001' | awk '{ print " " $0 }'; }

# Writes the text, a line of places for each run of its lines from one place,
# and what it counted.
rkd_read() {
  tr '\0' '\001' | awk -v out="$rkd_work" -v end="$rkd_end" '
    function from(at) {
      if (key != last_key || at != last_at + 1) print n + 1 "\037" key "\037" at >places
      last_key = key; last_at = at; n++
    }
    function write(line, at) { from(at); print line >text }
    # MEASURED (macOS 26.6, awk 20200816): gsub takes time by the square of a line,
    # 8 s for 1 MB of NULs, so one of a program, which can be 9 MB, goes in pieces.
    function without_nuls(line, instead,   size, step, i) {
      size = length(line)
      if (size > 4096) {
        step = int(size / 16) + 1
        for (i = 1; i <= size; i += step) without_nuls(substr(line, i, step), instead)
        return
      }
      gsub(/\001/, instead, line)
      printf "%s", line >text
    }
    # A line with a NUL in it, \001 by now, is read as words and as UTF-16.
    function put(line, at) {
      if (!index(line, "\001")) { write(line, at); return }
      from(at); without_nuls(line, ""); print "" >text
      from(at); without_nuls(line, " "); print "" >text
    }
    # In a name, a link or a message, no drawing, a dash is only punctuation.
    function spaced(line, at) { if (gsub(/-/, " ", line)) write(line, at) }
    # A name git adds is a find of its own (-1); any other only hides itself (-2).
    function named(at) {
      put(name, at)
      spaced(name, at)
      if (name ~ /^Users\//) write("/" name, at)
      unnamed = 0
    }
    # A message is wrapped, so a listed name of two words can be on two lines.
    function unwrap() {
      if (wrapped > 1) { joined[++j] = paragraph; joined_key[j] = key; joined_at[j] = start }
      wrapped = 0
    }
    function file_name(line) {
      if (sub(/^diff --git /, "", line)) line = substr(line, 1, (length(line) - 1) / 2)
      else sub(/^diff --(cc|combined) /, "", line)
      if (line ~ /^".*"$/) {
        line = substr(line, 2, length(line) - 2)
        gsub(/\\[abfnrtv]/, " ", line); gsub(/\\"/, "\"", line); gsub(/\\\\/, "\\", line)
      }
      return line
    }
    # The whole of a file git shows no lines of. Its last line proves it was read.
    function whole(id,   read, line, held, n) {
      if (id ~ /^0+$/) return
      if (id !~ /^[0-9a-f]+$/) exit 1
      read = "(git cat-file blob " id " 2>/dev/null && printf \"\\nread\") | tr \"\\0\" \"\\001\""
      while ((read | getline line) > 0) {
        if (n) put(held, n)
        if (n && link) spaced(held, n)
        held = line; n++
      }
      close(read)
      if (held != "read") exit 1
    }
    BEGIN { text = out "/text"; places = out "/places"; printf "" >text; printf "" >places }

    /^\002/ {
      unwrap()
      split(substr($0, 2), part, "\037")
      commit = part[1]; what = part[2]; number = part[3]; name = part[4]; how = part[5]
      key = commit "\037" what "\037" number "\037" name
      at = 0; hunk = 0; unnamed = 0; previous = ""
      seen[how]++
      if (how == "name") named(-1)
      next
    }
    how != "diff" {
      sub(/^ /, "")
      put($0, ++at)
      if (how != "message") next
      if (/^#/) print at >(out "/comments")
      spaced($0, at)
      # A no-break space (\302\240) looks like any other.
      single = $0; gsub(/([ \t\r\f\v]|\302\240)+/, " ", single)
      if (single != $0) { write(single, at); spaced(single, at) }
      if ($0 ~ /^[ \t\r]*$/) { unwrap(); next }
      $0 = single; sub(/^ /, ""); sub(/ $/, "")
      if (!wrapped++) { paragraph = $0; start = at } else paragraph = paragraph " " $0
      next
    }
    # Only a line of a hunk starts with one of these before the next "diff"
    # line. A merge has a column for each parent, and a line new to all is new.
    hunk && /^[-+ \\]/ {
      columns = substr($0, 1, parents)
      if (columns ~ /[-\\]/) next
      if (columns !~ / /) {
        put(substr($0, parents + 1), at)
        if (link) spaced(substr($0, parents + 1), at)
      }
      at++
      next
    }
    /^diff --(git|cc|combined) / {
      # A file that became a link has two of these, and is one file to git.
      if ($0 != previous) { number++; files++ }
      previous = $0; name = file_name($0); hunk = 0; link = 0; unnamed = 1
      key = commit "\037" what "\037" number "\037" name
      next
    }
    / 120000$/ && !hunk { link = 1 }
    /^index / && !hunk { id = $2; sub(/^.*\.\./, "", id) }
    # MEASURED (git 2.54): for a merge, --text counts for nothing.
    /^Binary files / && !hunk {
      if (unnamed) named(-2)
      whole(id)
      next
    }
    /^new file mode / && !hunk { named(-1); next }
    /^@@/ {
      if (unnamed) named(-2)
      match($0, /^@+/); parents = RLENGTH - 1
      at = substr($(parents + 2), 2) + 0; hunk = 1
    }
    END {
      unwrap()
      lines = n + 0
      for (i = 1; i <= j; i++) { key = joined_key[i]; write(joined[i], joined_at[i]) }
      print end >text
      print seen["diff"] + 0, seen["message"] + 0, files + 0, seen["name"] + 0, seen["text"] + 0, lines, n + 1 >(out "/counts")
    }'
}
rkd_counted() { read -r rkd_commits rkd_messages rkd_changed rkd_refs rkd_whole rkd_lines rkd_last <"$rkd_work/counts"; }

# The repository this script is in, wherever it is run from. A hook is given
# GIT_DIR, which must be that one's.
rkd_own_repository() {
  local here="${BASH_SOURCE[0]}" told="${GIT_DIR:-}" own up inside
  case "$here" in */*) here="${here%/*}" ;; *) here=. ;; esac
  CDPATH='' cd -- "$here/.." || rkd_refuse "its own folder can't be entered"
  [ -z "$told" ] || { told="$(git rev-parse --absolute-git-dir 2>/dev/null)" && [ -n "$told" ]; } || told=none
  unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR
  # In .git, where a lone copy may be, git gives --show-cdup no line at all.
  own="$(git rev-parse --absolute-git-dir --show-cdup --is-inside-work-tree --is-shallow-repository \
    --git-path objects --git-path index 2>/dev/null)" || rkd_refuse "it isn't in a git repository"
  { read -r own; read -r up; read -r inside; read -r rkd_shallow; read -r rkd_objects; read -r rkd_index; } <<<"$own" || inside=false
  [ "$up$inside" = true ] || rkd_refuse "it isn't in a folder at the top of its repository"
  [ -z "$told" ] || [ "$told" = "$own" ] || rkd_refuse "git is working on another repository than this script's"
  rkd_own_index="$own/index"
}
# git's id for a tree of no files.
rkd_nothing() { rkd_empty="$(git hash-object -t tree /dev/null)" || rkd_refuse "git couldn't be asked"; }

# How many names, each ended by a NUL, FILE holds, in rkd_n.
rkd_count() {
  rkd_n=0
  while IFS= read -r -d '' _; do rkd_n=$((rkd_n + 1)); done <"$1"
}
# What was read is held to git's own count of it. Usage: rkd_same WHAT READ LISTED
rkd_same() {
  [ "$2" = "$3" ] || rkd_refuse "git lists $3 $1 and $2 were read, so nothing is proved clean"
}

# Usage: rkd_added TREE: what the index holds that TREE doesn't.
rkd_added() {
  { rkd_part "" file 0 "" diff && rkd_git diff-index --cached "${rkd_diff[@]}" "$1"; } | rkd_read \
    || rkd_refuse "what git holds couldn't be read"
  rkd_counted
  rkd_git diff-index --cached --no-renames --ignore-submodules=none --name-only -z "$1" >"$rkd_work/names" \
    || rkd_refuse "the files couldn't be listed"
  rkd_count "$rkd_work/names"
  rkd_same files "$rkd_changed" "$rkd_n"
}

# Every file git would take now, read as a commit of them would hold it:
# through an index and a store of objects of its own, so nothing here changes.
rkd_tree() {
  mkdir "$rkd_work/objects"
  [ ! -f "$rkd_index" ] || cp -p "$rkd_index" "$rkd_work/index"
  case "$rkd_objects" in /*) ;; *) rkd_objects="$PWD/$rkd_objects" ;; esac
  export GIT_INDEX_FILE="$rkd_work/index" GIT_OBJECT_DIRECTORY="$rkd_work/objects" \
    GIT_ALTERNATE_OBJECT_DIRECTORIES="$rkd_objects"
  rkd_said="$rkd_work/said" rkd_git add --all . || rkd_refuse "a file here couldn't be read"
  # MEASURED (git 2.54): git passes over a folder it can't open, and a changed file
  # in one it can't enter, saying so and exiting 0. Its other warnings are harmless.
  rkd_text_of "$rkd_work/said" "what git said couldn't be read"
  case "$rkd_text" in
    *"could not open directory"* | *": Permission denied"* | *": Operation not permitted"*)
      rkd_refuse "a folder here, or a file in one, couldn't be read, so nothing is proved clean"
      ;;
  esac
  rkd_nothing
  rkd_added "$rkd_empty"
  [ "$rkd_n" -gt 0 ] || rkd_refuse "git lists no files, so there was nothing to search"
  rkd_looked="$rkd_n files, each as it is now"
  # A file deleted here is listed twice, and is not one of those read.
  rkd_lookup="(git ls-files -co --exclude-standard; git ls-files -d) | LC_ALL=C sort | uniq -u | sed -n Np"
}

rkd_staged() {
  rkd_on="$(git rev-parse --quiet --verify HEAD 2>/dev/null)" || { rkd_nothing; rkd_on="$rkd_empty"; }
  rkd_added "$rkd_on"
  rkd_looked="$rkd_n files, as staged"
  rkd_lookup="git diff --cached --no-renames --name-only | sed -n Np"
  # git commit -a, or of a file by name, has an index of its own here, gone once
  # the commit is refused. Where a number is shown, rkd_kept_lookup fills this in.
  [ "$rkd_index" -ef "$rkd_own_index" ] || rkd_lookup="$rkd_end"
}

# A tree of that index outlasts it: in git's store, as the commit's own would be,
# until git clears out what nothing uses.
rkd_kept_lookup() {
  local lookup="git diff --cached --no-renames --name-only" tree
  ! tree="$(rkd_git write-tree)" || lookup="git diff-tree -r --no-renames --ignore-submodules=none --name-only $rkd_on $tree"
  rkd_found="${rkd_found%%"$rkd_end"*}$lookup | sed -n Np${rkd_found#*"$rkd_end"}"
}

# Each commit's people, message and diff, from git rev-list's arguments.
rkd_commit_parts() {
  local each='%x02%h%x1f'
  rkd_git rev-list --topo-order --reverse "$@" >"$rkd_work/commits" || return 1
  rkd_git diff-tree --stdin --root -r -c --always --abbrev "${rkd_diff[@]}" --format="\
${each}the author%x1f0%x1f%x1f%n %an <%ae>%n${each}the committer%x1f0%x1f%x1f%n %cn <%ce>%n\
${each}the message%x1f0%x1f%x1fmessage%n%w(0,1,1)%B%w(0,0,0)%n${each}file%x1f0%x1f%x1fdiff" <"$rkd_work/commits"
}

# Each branch's and tag's name, from "refs", and the message of a tag that has
# one, and of a tag it is a tag of.
rkd_ref_parts() {
  local number=0 name object kind
  while IFS=' ' read -r object name; do
    number=$((number + 1)) name="${name#refs/remotes/origin/}"
    name="${name#refs/heads/}" name="${name#refs/tags/}"
    rkd_part "" ref "$number" "$name" name
    while kind="$(rkd_git cat-file -t "$object")" && [ "$kind" = tag ]; do
      rkd_part "" "message of ref" "$number" "$name" message
      rkd_git cat-file tag "$object" >"$rkd_work/tag" || return 1
      # set -e is off here: a condition is calling.
      rkd_indent <"$rkd_work/tag" || return 1
      echo >>"$rkd_work/tags"
      IFS=' ' read -r _ object <"$rkd_work/tag" || return 1
    done
    [ "$kind" = commit ] || return 1
  done <"$rkd_work/refs"
}

rkd_lines_in() {
  rkd_n=0
  while IFS= read -r _; do rkd_n=$((rkd_n + 1)); done <"$1"
}

# Usage: rkd_history REVISION...: with the branches and tags in "refs", if any.
rkd_history() {
  local commits tags
  : >"$rkd_work/tags"
  : >>"$rkd_work/refs"
  { rkd_commit_parts "$@" && rkd_ref_parts; } | rkd_read \
    || rkd_refuse "a commit, a branch or a tag couldn't be read"
  rkd_counted
  commits="$(rkd_git rev-list --count "$@")" || rkd_refuse "the commits couldn't be counted"
  [ "$commits" -gt 0 ] || [ "$rkd_mode" = --push ] || rkd_refuse "git lists no commits, so there was nothing to search"
  rkd_same commits "$rkd_commits" "$commits"
  rkd_lines_in "$rkd_work/tags"
  tags="$rkd_n"
  rkd_same messages "$rkd_messages" "$((commits + tags))"
  rkd_git diff-tree --stdin --root -r -c --no-renames --no-commit-id --ignore-submodules=none --name-only -z \
    <"$rkd_work/commits" >"$rkd_work/names" || rkd_refuse "the commits' files couldn't be listed"
  rkd_count "$rkd_work/names"
  rkd_same "changed files" "$rkd_changed" "$rkd_n"
  rkd_looked="$commits commits, $rkd_messages messages, $rkd_changed changed files"
  rkd_lookup="git diff-tree --root -r -c --no-commit-id --name-only COMMIT | sed -n Np"
  rkd_lines_in "$rkd_work/refs"
  rkd_same "branches and tags" "$rkd_refs" "$rkd_n"
  [ "$rkd_n" = 0 ] || rkd_looked+=", $rkd_n branches and tags"
}

# Usage: rkd_push REMOTE: git tells pre-push a line for each ref on its input,
# and an id all zeros is a deletion's.
rkd_push() {
  local id name revisions=()
  while IFS=' ' read -r _ id name _; do
    case "$id" in *[!0]*) ;; *) continue ;; esac
    echo "$id $name" >>"$rkd_work/refs"
    revisions+=("$id")
  done
  exec </dev/null
  if [ ${#revisions[@]} = 0 ]; then
    rkd_ended=1
    echo "private details: nothing but deletions is being pushed"
    exit 0
  fi
  # For an address, git gives that in a remote's name's place, and no commit is
  # known to be there already.
  case $'\n'"$(rkd_git remote)"$'\n' in
    *$'\n'"$1"$'\n'*) ;;
    *) rkd_refuse "this push is to an address, so what is published there already can't be told: push to a remote by its name (git remote add NAME ADDRESS)" ;;
  esac
  rkd_history "${revisions[@]}" --not --remotes="$1"
  rkd_ref_lookup="Its number, N, is its place in this push."
}

# Each file's text after a part's line, by one cat for them all. That line has
# rkd_end before it, so that no file given can hold one.
rkd_texts() {
  local path shown number=0 all=()
  for path in "$@"; do
    number=$((number + 1)) shown="${path//$'\n'/ }"
    # A file may end partway along a line.
    { [ "$number" = 1 ] || echo; printf %s "$rkd_end"; rkd_part "" "$shown" 0 "$shown" text; } >"$rkd_work/part.$number" || return 1
    case "$path" in /*) ;; *) path="./$path" ;; esac
    all+=("$rkd_work/part.$number" "$path")
    # A thousand names at a time stay within what one program can be given.
    [ $((number % 500)) = 0 ] || [ "$number" = $# ] || continue
    cat "${all[@]}" || return 1
    all=()
  done | tr '\0' '\001' | awk -v mark="$rkd_end" '
    index($0, mark) == 1 { print substr($0, length(mark) + 1); next }
    { print " " $0 }'
}

# An editor's message, less commit -v's diff. Without -v git keeps what is under a
# cut line, so all else is read, a comment too: only git knows which it will keep.
rkd_cut() {
  local mark status=0
  mark="$(rkd_git config --get-regexp '^core\.comment(char|string)$')" || status=$?
  case "$status:$mark" in
    0:*) mark="${mark##*$'\n'}" mark="${mark#* }" ;;
    1:*) mark="#" ;;
    *) mark=auto ;;
  esac
  # For "auto" git picks the mark itself, so nothing is known to be cut.
  [ "$mark" != auto ] || mark=""
  # A pipe closed early would read as a failure, so the diff is read to its end.
  rkd_mark="$mark" awk '
    function keep(   i) { for (i = 1; i <= n; i++) print held[i]; n = 0 }
    BEGIN {
      mark = " " ENVIRON["rkd_mark"]
      if (mark != " ") cut = mark " ------------------------ >8 ------------------------"
    }
    diff { next }
    cut != "" && (n ? index($0, mark) == 1 : $0 == cut) { held[++n] = $0; next }
    n && /^ diff --git / { diff = 1; next }
    { keep(); print }
    END { if (!diff) keep() }'
}

# Usage: rkd_given PATH...: a message, or any file, shown by the path given.
rkd_given() {
  local path number=0
  for path in "$@"; do
    number=$((number + 1))
    [ -f "$path" ] && [ -r "$path" ] || rkd_refuse "file $number of those given can't be read"
  done
  rkd_looked="$number files"
  [ -z "$rkd_own_lists" ] || rkd_looked="$*"
  [ "$rkd_mode" = --file ] || rkd_looked="the commit's message"
  if [ "$rkd_mode" = --file ]; then
    rkd_texts "$@"
  else
    rkd_part "" "the message" 0 "" message
    if [ "${GIT_EDITOR:-}" = : ]; then rkd_indent <"$1"; else rkd_indent <"$1" | rkd_cut; fi
  fi | rkd_read || rkd_refuse "a file given couldn't be read"
  rkd_counted
  [ "$rkd_mode" = --message ] || [ "$rkd_whole" = "$number" ] \
    || rkd_refuse "$number files were given and $rkd_whole were read, so nothing is proved clean"
}

# Usage: rkd_archive ARCHIVE.tar.gz: read from tar's own blocks, since unpacking
# drops what it records of each file, and tar's list shows little of it. An owner
# or an extra record needs no list to be a find, so "recorded" says those itself.
rkd_archive() {
  local entries files
  [ -f "$1" ] && [ -r "$1" ] || rkd_refuse "the archive given can't be read"
  gzip -dc -- "$1" 2>/dev/null | /usr/bin/perl -e '
    use strict;
    my ($archive, $out) = @ARGV;
    binmode STDIN; binmode STDOUT;
    sub take {
      my ($size, $data) = ($_[0], "");
      while (length $data < $size) { read(STDIN, $data, $size - length $data, length $data) or exit 1 }
      return $data;
    }
    # In octal, or, with its top bit set, a number too big for that.
    sub number {
      my $field = $_[0];
      if (ord($field) & 0x80) { my $n = ord($field) & 0x7f; $n = $n * 256 + ord for split //, substr($field, 1); return $n }
      return $field =~ /^\s*([0-7]+)[\s\0]*$/ ? oct $1 : $field =~ /^[\s\0]*$/ ? 0 : exit 1;
    }
    sub anyones {
      my ($user, $group, @numbers) = @_;
      return $user !~ /^(root)?\z/ || $group !~ /^(wheel)?\z/ || grep { !/^0+\z/ } @numbers;
    }
    sub part { print "\002", join("\037", "", @_), "\n" }
    sub text { my $text = $_[0]; $text =~ tr/\0/\001/; $text =~ s/^/ /mg; print $text, $text =~ /\n\z/ ? "" : "\n" }
    # gzip keeps a name or a comment of the file it packed, when it is told one.
    open my $packed, "<:raw", $archive or exit 1;
    read($packed, my $gzip, 4) == 4 or exit 1;
    my $named = ord(substr $gzip, 3) & 0x1c;
    my ($entries, $files, $owned, $extra, $lines, $line, $theirs, %next, %all) = (0, 0, 0, 0, "", "", "");
    while ((my $head = take(512)) ne "\0" x 512) {
      my $sum = unpack("%32C*", substr($head, 0, 148) . " " x 8 . substr($head, 156));
      $sum == number(substr $head, 148, 8) or exit 1;
      my ($name, $uid, $gid, $size, $type, $link, $magic, $user, $group, $prefix) =
        unpack("a100 x8 a8 a8 a12 x12 x8 a1 a100 a8 a32 a32 x16 a155", $head);
      s/\0+\z// for $name, $link, $user, $group, $prefix;
      $_ = number($_) for $uid, $gid, $size;
      $name = "$prefix/$name" if $prefix ne "" && $magic =~ /^ustar/;
      # An extra record has a header of its own, with a name and an owner in it.
      $theirs ||= anyones($user, $group, $uid, $gid);
      $line .= join " ", $user, $group, $uid, $gid, $link, "";
      if ($type =~ /[xg]/) {
        my ($data, $of) = (take($size), $type eq "g" ? \%all : \%next);
        take(-$size % 512);
        while (length $data) {
          $data =~ s/^(\d+) // or exit 1;
          my $rest = $1 - length($1) - 1;
          $rest > 0 && $rest <= length $data or exit 1;
          my $record = substr($data, 0, $rest, "");
          $record =~ s/\n\z// && $record =~ /^([^=]+)=(.*)\z/s or exit 1;
          $of->{$1} = $2;
        }
        $line .= "$name ";
        next;
      }
      my %more = (%all, %next); %next = ();
      if ($type =~ /[LK]/) {
        my $data = take($size); take(-$size % 512);
        $data =~ s/\0+\z//;
        %next = (%more, $type eq "L" ? "path" : "linkpath", $data);
        next;
      }
      $entries++;
      $size = $more{size} // $size;
      $line .= "$name " if exists $more{path};
      $name = $more{path} // $name;
      $owned++ if $theirs || anyones($more{uname} // "", $more{gname} // "", $more{uid} // 0, $more{gid} // 0);
      $extra++ if $name =~ m{(^|/)\._[^/]*\z} || grep { !/^(path|linkpath|size|mtime|uname|gname|uid|gid)\z/ } keys %more;
      $line .= join " ", map { "$_=$more{$_}" } grep { $_ ne "path" } sort keys %more;
      # As in any name, a dash is only punctuation.
      $line =~ s/\n/ /g; $lines .= "$line " . ($line =~ tr/-/ /r) . "\n";
      ($line, $theirs) = ("", "");
      (my $shown = $name) =~ s/[\n\037\002]/ /g;
      part("file", $entries, $shown, "name");
      next unless $type =~ /[0\0]/;
      $files++;
      part("file", $entries, $shown, "text");
      text(take($size)) if $size;
      take(-$size % 512);
    }
    $entries or exit 1;
    # Nothing follows the end but the zeros that fill the last block.
    while (read(STDIN, my $rest, 65536)) { $rest =~ /[^\0]/ and exit 1 }
    part("what is recorded of the entries", 0, "", "text");
    text($lines);
    open my $counts, ">", "$out/archived" or exit 1;
    print $counts "$entries $files\n"; close $counts or exit 1;
    open my $recorded, ">", "$out/recorded" or exit 1;
    print $recorded "\n  an owner or a group other than root and wheel, 0 and 0\n    $owned of the archive\x27s $entries entries\n" if $owned;
    print $recorded "\n  an extra record of a file: its attributes, or a ._ file of them\n    $extra of the archive\x27s $entries entries\n" if $extra;
    print $recorded "\n  a name or a comment in gzip\x27s own header\n    the archive\n" if $named;
    close $recorded or exit 1;' "$1" "$rkd_work" | rkd_read || rkd_refuse "the archive given couldn't be read"
  rkd_counted
  read -r entries files <"$rkd_work/archived" || rkd_refuse "the archive given couldn't be read"
  [ "$rkd_refs" = "$entries" ] && [ "$rkd_whole" = "$((files + 1))" ] \
    || rkd_refuse "the archive holds $entries entries and $rkd_refs were read, so nothing is proved clean"
  rkd_looked="the archive's $entries entries, $files files, and what it records of them"
  rkd_lookup="COPYFILE_DISABLE=1 tar -tzf ARCHIVE | sed -n Np"
}

# Of the kinds only the tokens, the keys and the homes, the kit's own where the app
# has none. MEASURED (35 compiled programs): 7 hold an address's shape, and
# none a token's or a key's.
rkd_archive_kinds() {
  local i n=0 homes=""
  for ((i = 0; i < ${#rkd_kinds[@]}; i++)); do
    case "${rkd_reads[i]}" in home) homes=1 ;; secret) ;; *) continue ;; esac
    rkd_kinds[n]="${rkd_kinds[i]}" rkd_files[n]="${rkd_files[i]}" rkd_patterns[n]="${rkd_patterns[i]}"
    rkd_allowed[n]="${rkd_allowed[i]}" rkd_reads[n]="${rkd_reads[i]}"
    n=$((n + 1))
  done
  rkd_kinds=("${rkd_kinds[@]:0:n}") rkd_files=("${rkd_files[@]:0:n}") rkd_patterns=("${rkd_patterns[@]:0:n}")
  rkd_allowed=("${rkd_allowed[@]:0:n}") rkd_reads=("${rkd_reads[@]:0:n}")
  [ -n "$homes" ] || rk_disclosure_homes "home folder" 'me' 'you' 'someone' '[Ee]xample' 'Shared'
}

# --- Searching it --------------------------------------------------------------

# rg's own message is dropped: it can quote a term.
rkd_rg() { rg --no-config --color never --no-heading --encoding none --text "$@" 2>/dev/null; }

# Usage: rkd_search WHAT LAST FILE ARG...: what rg finds in rkd_hits, each as
# LINE:COLUMN:TEXT, less that last one, LAST of FILE. It is asked for first, so
# that a pattern for nothing at all can't take its place.
rkd_search() {
  rkd_hits="$(rkd_rg --line-number --column --regexp "^$rkd_end\$" "${@:4}" -- "$3")" || rkd_hits=""
  case $'\n'"$rkd_hits" in
    *$'\n'"$2:1:$rkd_end") rkd_hits="${rkd_hits%"$2:1:$rkd_end"}" ;;
    *) rkd_refuse "the search for \"$1\" couldn't be made, so nothing is proved clean" ;;
  esac
}

# Usage: rkd_list KIND VARIABLE PATH FORM CASE: finds an app's list, and leaves
# in terms.N a pattern for each of its words, in numbers.N each one's line.
rkd_list() {
  local list="${!2:-}" shown="\$$2" start="(?i:"
  if [ -z "$list" ] || [ -n "$rkd_own_lists" ]; then
    list="$3" shown="$3"
    [ "${list:0:1}" != "~" ] || list="$HOME${list:1}"
    if [ ! -e "$list" ] && [ ! -L "$list" ]; then
      if [ -n "$rkd_no_list" ]; then
        rkd_waived=1
        rkd_notes+="  $1: NOT LOOKED FOR, as RK_NO_PRIVATE_LIST says there's no list here"$'\n'
      else
        rkd_missing="there's no list of private words at $shown, or named in \$$2"
      fi
      return 0
    fi
  fi
  [ -f "$list" ] && [ -r "$list" ] || rkd_refuse "the list of private words, $shown, can't be read"
  case "$4" in words | patterns) ;; *) rkd_refuse "RK_PRIVATE_LISTS says neither words nor patterns for $shown" ;; esac
  case "$5" in any-case) ;; exact-case) start="(?:" ;; *) rkd_refuse "RK_PRIVATE_LISTS says neither any-case nor exact-case for $shown" ;; esac
  local at="${#rkd_lists[@]}"
  # A word is looked for as it is written, and in a list of patterns as one too.
  # What an "allowed:" line gives is fine by itself, those very words. A no-break
  # space (\302\240) at an end can't be seen, and would keep a word from matching.
  awk -v form="$4" -v start="$start" -v allowed="$rkd_work/allowed" -v terms="$rkd_work/terms.$at" -v numbers="$rkd_work/numbers.$at" '
    BEGIN { printf "" >terms; printf "" >numbers }
    NR == 1 { sub(/^\357\273\277/, "") }
    { gsub(/^([ \t\r\f\v]|\302\240)+|([ \t\r\f\v]|\302\240)+$/, "") }
    /^#/ || $0 == "" { next }
    {
      fine = sub(/^allowed:([ \t]|\302\240)*/, "")
      word = $0
      gsub(/[][\\.*^$+?(){}|#&~-]/, "\\\\&", word)
      # MEASURED (rg 15.1): beside a byte that is not UTF-8 a half never matches; a whole
      # does, where the text itself starts or ends in a letter, a digit or "_". But before
      # the text, \x80 to \xBF pass for part of a letter where an ASCII one is before them.
      if (fine) { if (word != "") print "(?:\\b{start-half}|\\b{start}|(?-u:[0-9A-Za-z_][\\x80-\\xBF]{1,3}))" word "(?:\\b{end-half}|\\b{end})" >>allowed; next }
      print start (form == "patterns" ? "(?:" $0 ")|" : "") word ")" >terms
      print NR >numbers
    }' "$list" || rkd_refuse "the list of private words, $shown, can't be read"
  [ -s "$rkd_work/terms.$at" ] || rkd_refuse "the list of private words, $shown, has none in it"
  rkd_lines_in "$rkd_work/numbers.$at"
  rkd_notes+="  $1: $rkd_n on $shown"$'\n'
  rkd_list_kinds+=("$1") rkd_lists+=("$shown")
}

# Every pattern has to be one alone: "a(" and "b)" together are one, but never
# the other way round, so they are tried backwards. Which it is that's wrong is
# looked for only once one is.
rkd_check_patterns() {
  local i number term file line lines=() unset_out="the patterns couldn't be set out, so nothing is proved clean"
  # MEASURED (/bin/bash 3.2): a loop whose redirection fails is skipped, and set -e carries on.
  for file in "$@"; do
    while IFS= read -r line || [ -n "$line" ]; do lines+=("$line"); done <"$file" || rkd_refuse "$unset_out"
  done
  for ((i = ${#lines[@]} - 1; i >= 0; i--)); do
    printf '%s\n' "${lines[i]}" || rkd_refuse "$unset_out"
  done >"$rkd_work/backwards" || rkd_refuse "$unset_out"
  printf '%s\n' "$rkd_end" >"$rkd_work/end"
  ! rkd_rg --quiet --file "$rkd_work/backwards" --regexp "^$rkd_end" -- "$rkd_work/end" || return 0
  rkd_rg --quiet --regexp "^$rkd_end" -- "$rkd_work/end" || rkd_refuse "rg can't search here, so nothing is proved clean"
  for ((i = 0; i < ${#rkd_kinds[@]}; i++)); do
    rkd_rg --quiet --regexp "(?i:${rkd_patterns[i]})" --regexp "^$rkd_end" -- "$rkd_work/end" \
      || rkd_refuse "the pattern for \"${rkd_kinds[i]}\" isn't one rg can search for"
    [ -z "${rkd_files[i]}" ] || rkd_rg --quiet --regexp "^(?-u:${rkd_files[i]})" --regexp "^$rkd_end" -- "$rkd_work/end" \
      || rkd_refuse "\"${rkd_kinds[i]}\"'s pattern for files isn't one rg can search for"
  done
  for ((i = 0; i < ${#rkd_lists[@]}; i++)); do
    while IFS= read -r -u 3 term && IFS= read -r -u 4 number; do
      printf '%s\n' "$term" >"$rkd_work/term"
      rkd_rg --quiet --file "$rkd_work/term" --regexp "^$rkd_end" -- "$rkd_work/end" \
        || rkd_refuse "line $number of the list of private words, ${rkd_lists[i]}, isn't a pattern rg can search for"
    done 3<"$rkd_work/terms.$i" 4<"$rkd_work/numbers.$i"
  done
  rkd_refuse "rg couldn't search for the patterns, so nothing is proved clean"
}

# A pattern, or a choice in one, that starts with a "/" it can't do without.
rkd_slash='^(\^|\\A|\((\?[a-zA-Z-]*[:)])?|([^()]|\([^()]*\))*\|)*\\?/([^?*|)]|$)'

# Usage: rkd_cover INDEX: writes covered.N, the lines of "paths" that kind's FILES
# matches, once for all the kinds with the same FILES, and leaves N in rkd_covered.
rkd_cover() {
  local rkd_hits
  rkd_covered=0
  while [ "${rkd_files[rkd_covered]}" != "${rkd_files[$1]}" ]; do rkd_covered=$((rkd_covered + 1)); done
  [ ! -e "$rkd_work/covered.$rkd_covered" ] || return 0
  # Each name from the start of every folder in it, a line each.
  [ -n "$rkd_paths" ] || rkd_paths="$(awk -F'\037' -v out="$rkd_work/paths" -v end="$rkd_end" '
    function add(path) { if (!seen[path]++) { print path >out; n++ } }
    {
      path = $5
      if (path in seen) next
      add(path)
      while (at = index(path, "/")) { path = substr(path, at + 1); add(path) }
    }
    END { print end >out; print n + 1 }' "$rkd_work/places")" || rkd_refuse "the files' names couldn't be read"
  rkd_search "the files of ${rkd_kinds[$1]}" "$rkd_paths" "$rkd_work/paths" --regexp "^(?-u:${rkd_files[$1]})"
  printf '%s%s\n' "$rkd_hits" "$rkd_end" >"$rkd_work/covered.$rkd_covered"
}

# The addresses in rkd_hits' runs, a line each. A run that goes on with letters
# or digits is a version or a drawing's numbers. A dash is a minus sign, but
# beside a word or another address.
rkd_addresses() {
  rkd_hits="$(printf '%s' "$rkd_hits" | awk -v mark="$rkd_end" -v quad='[0-9]{1,3}(\\.[0-9]{1,3}){3}' '
    # After words of three letters or more (zm is a drawing), and before a port
    # after a dot, as netstat prints one.
    function is_address(piece) { return piece ~ ("^([A-Za-z][A-Za-z][A-Za-z]+\\.)*" quad "(\\.([^0-9].*|[0-9]{4,5})?)?$") }
    {
      n = index($0, ":"); run = substr($0, n + 1); at = run + 0
      sub(/^[0-9]+:/, "", run)
      # What parts two addresses gives way to as many spaces: each keeps its column.
      gsub(/\.\./, "  ", run); gsub(/ \./, "  ", run)
      if (match(run, /^(%..|\\.)/)) run = substr("   ", 1, RLENGTH) substr(run, RLENGTH + 1)
      parts = split(run, part, / /)
      for (p = 1; p <= parts; p++) {
        count = split(part[p], piece, "-")
        for (i = 1; i <= count; i++) {
          from = at; at += length(piece[i]) + (i < count)
          if (!is_address(piece[i])) continue
          if (i > 1 && piece[i - 1] !~ /(^|\.)([A-Za-z][A-Za-z]+|[A-Za-z][A-Za-z][A-Za-z]+[0-9]+)$/ && !is_address(piece[i - 1])) continue
          if (i < count && piece[i + 1] ~ /^[0-9.]/ && !is_address(piece[i + 1])) continue
          match(piece[i], quad)
          print substr($0, 1, n) from + RSTART - 1 ":" substr(piece[i], RSTART, RLENGTH)
        }
        at++
      }
    }
    END { print mark }')" || rkd_hits=""
  rkd_marked "$rkd_hits" || rkd_refuse "an address couldn't be read"
  rkd_hits="${rkd_hits%"$rkd_end"}"
}

# Drops from rkd_hits each find that an "allowed:" text holds the whole of. A
# home's own shape can take in a full stop.
# Usage: rkd_excuse WHAT READS
rkd_excuse() {
  [ -n "$rkd_fine" ] && [ -n "$rkd_hits" ] || return 0
  rkd_hits="$(printf '%s\n%s' "$rkd_fine" "$rkd_hits" | awk -v mark="$rkd_end" -v reads="$2" '
    $0 == "" { hits = 1; next }
    {
      line = $0 + 0; rest = substr($0, index($0, ":") + 1); from = rest + 0
      sub(/^[0-9]+:/, "", rest); to = from + length(rest)
      if (!hits) { n = ++held[line]; start[line, n] = from; end[line, n] = to; next }
      if (reads == "home" && rest ~ /\.$/) to--
      for (i = 1; i <= held[line]; i++) if (start[line, i] <= from && to <= end[line, i]) next
      print
    }
    END { print mark }')" || rkd_hits=""
  rkd_marked "$rkd_hits" || rkd_refuse "what the lists allow for \"$1\" couldn't be told"
  rkd_hits="${rkd_hits%"$rkd_end"}"
  rkd_hits="${rkd_hits%$'\n'}"
}

# Usage: rkd_keep KIND COVERED LISTED: notes each line in rkd_hits, of "few".
rkd_keep() {
  local number
  while IFS=: read -r number _; do
    [ -z "$number" ] || printf '%s\037%s\037%s\037%s\n' "$((rkd_before + number))" "$1" "$2" "$3"
  done <<<"$rkd_hits" >>"$rkd_work/found"
}

# One search of the whole text finds the few lines that hold anything, for each
# kind, or each term, to be looked for in alone, and in rkd_fine where what the
# lists allow stands in them. Usage: rkd_few WHAT ARG...
rkd_few() {
  rkd_search "$1" "$rkd_last" "$rkd_work/text" "${@:2}"
  [ -n "$rkd_hits" ] || return 1
  rkd_before="$rkd_after"
  rkd_n="$(printf '%s%s\n' "$rkd_hits" "0:1:$rkd_end" | awk -v few="$rkd_work/few" -v lines="$rkd_work/lines" '
    { print $0 + 0 >>lines; sub(/^[0-9]+:[0-9]+:/, ""); print >few }
    END { print NR }')"
  rkd_after=$((rkd_before + rkd_n))
  rkd_fine=""
  [ -s "$rkd_work/allowed" ] || return 0
  # rg takes the first of two that start together, which has to be the longer.
  [ -s "$rkd_work/longest" ] || awk '
    { text[NR] = $0; if (length($0) > most) most = length($0) }
    END { for (n = most; n; n--) for (i = 1; i <= NR; i++) if (length(text[i]) == n) print text[i] }' \
    "$rkd_work/allowed" >"$rkd_work/longest" || rkd_refuse "what the lists allow couldn't be read"
  rkd_search "what the lists allow" "$rkd_n" "$rkd_work/few" --only-matching --file "$rkd_work/longest"
  rkd_fine="$rkd_hits"
}

# Which terms find anything not allowed, by halves: a long list costs a few
# searches, not one a word. One search of them all can't tell, as a word that is
# allowed hides a longer one that isn't. Usage: rkd_narrow FIRST COUNT, of rkd_terms
rkd_narrow() {
  local half=$(($2 / 2))
  printf '%s\n' "${rkd_terms[@]:$1:$2}" >"$rkd_work/term"
  rkd_search "the private lists" "$rkd_n" "$rkd_work/few" --only-matching --file "$rkd_work/term"
  [ -n "$rkd_hits" ] || return 0
  if [ "$2" = 1 ]; then
    rkd_excuse "the private lists" match
    rkd_keep "${rkd_term_kinds[$1]}" "" 1
  else
    rkd_narrow "$1" "$half"
    rkd_narrow "$(($1 + half))" "$(($2 - half))"
  fi
}

rkd_find() {
  local i kind few number term first files=() kinds="$rkd_work/kinds"
  for ((i = 0; i < ${#rkd_kinds[@]}; i++)); do printf '(?i:%s)\n' "${rkd_patterns[i]}"; done >"$kinds"
  for ((i = 0; i < ${#rkd_kinds[@]}; i++)); do
    [ -n "${rkd_files[i]}" ] || continue
    [[ ! "${rkd_files[i]}" =~ $rkd_slash ]] \
      || rkd_refuse "\"${rkd_kinds[i]}\"'s pattern for files has a \"/\" at a start, where no folder or name has one: leave it out"
    printf '^(?-u:%s)\n' "${rkd_files[i]}"
  done >"$rkd_work/covers"
  for ((i = 0; i < ${#rkd_lists[@]}; i++)); do files+=("$rkd_work/terms.$i"); done
  rkd_check_patterns "$kinds" "$rkd_work/covers" ${files[@]+"${files[@]}"}
  # Only of the whole tree can it be said that a kind has no file at all.
  case "$rkd_mode" in
    "" | --release)
      for ((i = 0; i < ${#rkd_kinds[@]}; i++)); do
        [ -n "${rkd_files[i]}" ] || continue
        rkd_cover "$i"
        IFS= read -r first <"$rkd_work/covered.$rkd_covered"
        [ "$first" != "$rkd_end" ] || rkd_notes+="  ${rkd_kinds[i]}: LOOKED FOR IN NO FILE, as its pattern for files matches none here"$'\n'
      done
      ;;
  esac
  : >"$rkd_work/found"
  : >"$rkd_work/lines"
  rkd_after=0
  # MEASURED (19 MB of text, eleven kinds): as Unicode this took 3.5 s, as
  # bytes 0.07 s. The lists stay Unicode, for a name's accents in either case.
  if [ -s "$kinds" ] && rkd_few "anything private" --no-unicode --file "$kinds"; then
    few="$rkd_n"
    for ((i = 0; i < ${#rkd_kinds[@]}; i++)); do
      kind="${rkd_kinds[i]}"
      rkd_search "$kind" "$few" "$rkd_work/few" --no-unicode --only-matching --regexp "(?i:${rkd_patterns[i]})"
      [ -n "$rkd_hits" ] || continue
      [ "${rkd_reads[i]}" != address ] || rkd_addresses
      if [ -n "${rkd_allowed[i]}" ]; then
        rkd_hits="$(printf '%s%s\n' "$rkd_hits" "$rkd_end" \
          | rkd_rg --no-unicode --invert-match --regexp "^[0-9]+:[0-9]+:(?:${rkd_allowed[i]})\$" -)" || rkd_hits=""
        [ "${rkd_hits##*$'\n'}" = "$rkd_end" ] || rkd_refuse "what \"$kind\" allows couldn't be told"
        rkd_hits="${rkd_hits%"$rkd_end"}"
      fi
      rkd_excuse "$kind" "${rkd_reads[i]}"
      [ -n "$rkd_hits" ] || continue
      rkd_covered=""
      [ -z "${rkd_files[i]}" ] || rkd_cover "$i"
      rkd_keep "$kind" "$rkd_covered" ""
    done
  fi
  [ ${#files[@]} -gt 0 ] || return 0
  for i in "${!files[@]}"; do files[i]="--file=${files[i]}"; done
  rkd_few "the private lists" "${files[@]}" || return 0
  rkd_terms=() rkd_term_kinds=()
  for ((i = 0; i < ${#rkd_lists[@]}; i++)); do
    while IFS= read -r -u 3 term && IFS= read -r -u 4 number; do
      rkd_terms+=("$term") rkd_term_kinds+=("${rkd_list_kinds[i]} (line $number of the list)")
    # MEASURED (/bin/bash 3.2): a loop whose redirection fails is skipped, and set -e carries on.
    done 3<"$rkd_work/terms.$i" 4<"$rkd_work/numbers.$i" \
      || rkd_refuse "a list of private words couldn't be read again, so nothing is proved clean"
  done
  rkd_narrow 0 "${#rkd_terms[@]}"
}

# The finds, kind by kind, each place once. A name that is a find, of any kind,
# is shown as its number everywhere.
rkd_report() {
  # No finds, nothing to say but the mark: a search that couldn't be made has
  # refused by now. A list of finds that isn't there is still awk's to refuse.
  [ ! -f "$rkd_work/found" ] || [ -s "$rkd_work/found" ] || { printf '%s\n' "$rkd_end"; return 0; }
  awk -F'\037' -v out="$rkd_work" -v lines="$rkd_lines" -v lookup="$rkd_lookup" -v ref_lookup="$rkd_ref_lookup" -v edited="$rkd_edited" -v end="$rkd_end" '
    # Whether covered.N holds a name, from any folder in it. A file of either
    # kind cut short is no answer.
    function covers(n, path,   line, whole, at) {
      if (!(n in asked)) {
        asked[n] = 1
        if (!paths) while ((getline line <(out "/paths")) > 0) path_at[++paths] = line
        while ((getline line <(out "/covered." n)) > 0) {
          if (line == end) whole = 1
          else if ((line + 0) in path_at) covered[n, path_at[line + 0]] = 1
          else exit 1
        }
        if (!whole) exit 1
      }
      while (!((n, path) in covered)) {
        if (!(at = index(path, "/"))) return 0
        path = substr(path, at + 1)
      }
      return 1
    }
    function place(at,   low, high, middle, run) {
      low = 1; high = runs
      while (low < high) {
        middle = int((low + high + 1) / 2)
        if (start[middle] <= at) low = middle; else high = middle - 1
      }
      split(run_at[low], run, "\037")
      commit = run[2]; what = run[3]; number = run[4]; name = run[5]
      line = run[6] < 0 ? run[6] : run[6] + at - run[1]
    }
    function by_number() { numbered[what == "file" ? "file" : "ref"] = 1; return what " " number }
    BEGIN {
      if (edited) while ((getline at <(out "/comments")) > 0) comment[at] = 1
      while ((getline at <(out "/lines")) > 0) at_of[++few] = at + 0
      # -1 is a file that cannot be opened: with no places, a kind for some files finds none.
      while ((got = (getline run <(out "/places"))) > 0) { run_at[++runs] = run; start[runs] = run + 0 }
      if (got < 0) exit 1
    }
    {
      at = at_of[$1]
      if (!at || !runs) exit 1
      # A paragraph joined up is for the lists: a shape across two lines is none.
      if (at > lines && !$4) next
      place(at)
      if ($3 != "" && !covers($3, name)) next
      found[++n] = at "\037" $2
      if (line < 0) hidden[name] = 1
      if (at <= lines) whole[commit, what, name, $2] = 1
    }
    END {
      for (i = 1; i <= n; i++) {
        split(found[i], find, "\037")
        place(find[1])
        if (line == -2) continue
        # The paragraph says it again only where no line of it did.
        if (find[1] > lines && ((commit, what, name, find[2]) in whole)) continue
        shown = commit (commit == "" ? "" : " ")
        if (line == -1) shown = shown by_number() ": its name"
        else if (!number) shown = shown what ":" line
        else if (name in hidden) shown = shown by_number() ":" line
        else shown = shown (what == "file" ? "" : what " ") name ":" line
        if (seen[find[2], shown]++) continue
        if (find[2] != kind) printf "\n  %s\n", find[2]
        kind = find[2]
        print "    " shown
        if (line in comment) commented = 1
      }
      if (commented) print "\nA line of the message that starts with # may be a comment of git, which names the\nfiles there: git commit -m has none."
      if (numbered["file"]) print "\nA file whose name is itself a find is given by its number, N. In a terminal of your own:\n  " lookup
      if (numbered["ref"]) print "\nSo is a branch or a tag:\n  " ref_lookup
      print end
    }' "$rkd_work/found" || rkd_refuse "what was found couldn't be placed"
}

rkd_usage() {
  rkd_refuse "usage: check-disclosure.sh [--staged | --message FILE | --commits REVISION... | --push REMOTE | --history | --release [PATH...] | --file PATH... | --archive ARCHIVE.tar.gz]"
}

command -v rg >/dev/null || rkd_refuse "ripgrep (rg) isn't installed, so nothing was searched"
rkd_mode="${1:-}" rkd_lookup="" rkd_ref_lookup="" rkd_missing="" rkd_notes="" rkd_paths="" rkd_lists=() rkd_list_kinds=()
[ $# = 0 ] || shift
case "$rkd_mode:$#" in
  :0 | --staged:0 | --history:0 | --release:* | --message:1 | --push:1 | --archive:1) ;;
  --commits:0 | --file:0) rkd_usage ;;
  --commits:* | --file:*) ;;
  *) rkd_usage ;;
esac
# A release is held to the app's own lists, never to one the environment names.
rkd_own_lists=""
case "$rkd_mode" in --release | --archive) rkd_own_lists=1 ;; esac
[ "$rkd_mode" != --release ] || [ $# = 0 ] || rkd_mode=--file
rkd_work="$(mktemp -d "${TMPDIR:-/tmp}/check-disclosure.XXXXXX")" || rkd_refuse "there's no temporary folder to work in"
# Every search also looks for this, the last line of what it reads, so one that
# broke is told from one that found nothing. Each run's own: no file can hold it.
rkd_end="check-disclosure-end-${rkd_work##*.}"
# MEASURED (/bin/bash 3.2): after an unset variable's error, the shell exits with
# this trap's status, 0, which would say clean. So only the end may.
rkd_ended=""
trap 'rm -rf "${rkd_work:?}"; [ -n "$rkd_ended" ] || rkd_refuse "it ended partway, so nothing is proved clean"' EXIT

# The setting for a machine with no list counts only where a person runs this
# by hand or commits: never for a landing, a release or a lone copy.
rkd_no_list="" rkd_waived="" rkd_may_waive=""
case "$rkd_mode" in "" | --staged | --message) rkd_may_waive=1 ;; esac
[ -z "$rkd_may_waive" ] || [ "${RK_NO_PRIVATE_LIST:-}" != 1 ] || rkd_no_list=1
# A comment of git's is in a message only where an editor ran.
rkd_edited=""
[ "$rkd_mode" != --message ] || [ "${GIT_EDITOR:-}" = : ] || rkd_edited=1
for rkd_entry in ${RK_PRIVATE_LISTS[@]+"${RK_PRIVATE_LISTS[@]}"}; do
  IFS='|' read -r rkd_kind rkd_variable rkd_path rkd_form rkd_case <<<"$rkd_entry"
  rkd_list "$rkd_kind" "$rkd_variable" "$rkd_path" "$rkd_form" "$rkd_case"
done
[ "$rkd_no_list" = "$rkd_waived" ] || rkd_refuse "RK_NO_PRIVATE_LIST is for a machine with no list, and every list is here: unset it"
case "$rkd_mode" in
  --file | --message) rkd_given "$@" ;;
  --archive) rkd_archive "$1" ;;
  *)
    rkd_own_repository
    case "$rkd_mode" in
      --staged) rkd_staged ;;
      --commits) rkd_history "$@" ;;
      --push) rkd_push "$1" ;;
      --history)
        [ "$rkd_shallow" = false ] || rkd_refuse "this clone is shallow, so it doesn't hold the whole history"
        rkd_said="$rkd_work/said" rkd_git for-each-ref --format='%(objectname) %(refname)' refs/remotes/origin refs/tags >"$rkd_work/refs" \
          || rkd_refuse "the branches and tags couldn't be listed"
        rkd_text_of "$rkd_work/said" "what git said couldn't be read"
        case "$rkd_text" in
          *"warning: ignoring "*) rkd_refuse "a branch or tag here is broken and git passes it over, so nothing is proved clean" ;;
        esac
        rkd_history --remotes=origin --tags
        rkd_ref_lookup="git for-each-ref refs/remotes/origin refs/tags | sed -n Np"
        ;;
      *) rkd_tree ;;
    esac
    ;;
esac

if [ "$rkd_mode" != --archive ] || declare -F rk_disclosure_kinds >/dev/null; then rk_disclosure_kinds; fi
[ "$rkd_mode" = --archive ] || [ "${#rkd_kinds[@]}" != 0 ] || [ -n "${RK_PRIVATE_LISTS[*]-}" ] \
  || rkd_refuse "the app's half names no kind and no list to look for"
[ -n "$rkd_tokens" ] || rk_disclosure_tokens "API token"
[ -n "$rkd_keys" ] || rk_disclosure_keys "private key"
[ "$rkd_mode" != --archive ] || rkd_archive_kinds
rkd_find
rkd_found="$(rkd_report)"
rkd_marked "$rkd_found" || rkd_refuse "what was found couldn't be placed, so nothing is proved clean"
# The mark is the report's last line. One of git's may stand inside it, as a lookup.
rkd_found="${rkd_found%"$rkd_end"}"
while [[ "$rkd_found" == *$'\n' ]]; do rkd_found="${rkd_found%$'\n'}"; done
case "$rkd_found" in *"$rkd_end"*) rkd_kept_lookup ;; esac
if [ "$rkd_mode" = --archive ]; then
  # Always read: a size asked first would take a file that is gone for one with nothing.
  rkd_text_of "$rkd_work/recorded" "what the archive records couldn't be read"
  while [[ "$rkd_text" == *$'\n' ]]; do rkd_text="${rkd_text%$'\n'}"; done
  [ -z "$rkd_text" ] || rkd_found+="${rkd_found:+$'\n'}$rkd_text"
fi
echo "private details: looked at $rkd_looked"
[ -z "$rkd_found" ] || printf '%s\n' "$rkd_found"
printf '%s' "$rkd_notes"
if [ -n "$rkd_found" ]; then
  printf '\nFAILED: the places above look private.\n'
  # The app's advice is about its repository's text, not what a build wrote.
  if [ "$rkd_mode" != --archive ] && declare -F rk_disclosure_advice >/dev/null; then rk_disclosure_advice; fi
fi
if [ -n "$rkd_missing" ]; then
  printf '\nFAILED: %s. Its words were not looked for.\n' "$rkd_missing"
  [ -z "$rkd_may_waive" ] || printf "On a machine that has no such list, for one run by hand (a landing doesn't take it): RK_NO_PRIVATE_LIST=1\n"
fi
rkd_ended=1
[ -z "$rkd_found" ] || exit 1
[ -z "$rkd_missing" ] || exit 2
echo "clean"
