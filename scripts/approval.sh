# shellcheck shell=bash
# Whether the words approving a release name the app, for the app's
# rk_approve: the hook decides where the words come from, and this decides
# whether they name it, the same in every app. Sourced by release-core.sh
# before rk_approve runs; an app's own specs may source it alone. Needs jq.
#
#   RK_APPROVAL_NAMES   the app's names, comma-separated ("Q+, Q Plus,
#                       q-plus"); the first is the one messages give
#                       (optional; default RK_TOOL)
#
#   rk_refuse_unless_named MESSAGE QUOTED [WHAT]
#       Returns 0 when the whole message approving the release and the words
#       quoted from it both name the app as a word of their own. Otherwise it
#       refuses the release, exiting with one line on stderr:
#       - the message doesn't name it: exit 1, "bin/release: WHAT doesn't name
#         APP as a word of its own, so it approves no release of APP: ask
#         again for approval in words that name APP.";
#       - the message does, the quoted words don't: exit 1, "bin/release: the
#         quoted words don't name APP as a word of its own, though WHAT does:
#         quote the words that name APP, e.g. "…", with no need to ask
#         again.", the example the message's own words around its name;
#       - it can't tell (no names, no jq): exit 2, "bin/release: couldn't tell
#         whether WHAT and the quoted words name APP: REASON.";
#       - fewer than two texts: exit 2, saying the check takes both.
#       WHAT names the message in those lines (default "the approving
#       message"): "message m-1a2b3c", say. An approval with nothing quoted
#       from it, a question answered, passes its whole text as both.
#
# A name counts in any case, with any run of whitespace for each space in it,
# beside neither a letter, a digit, "_" or "-", nor any other character one of
# the names holds: "Sample-Tool's" names sample-tool, "sample-tool-x" and
# "mysample-tool" don't, and with "Q+" among the names, "Q++" doesn't name Q+.
#
# rk_words_name_app and rk_refuse_unnamed, which held one text at a time and
# left which texts to the app, refuse whenever they are called.

# The app's names, one a line, trimmed.
rka_names() {
  local name names=()
  IFS=, read -r -a names <<<"${RK_APPROVAL_NAMES:-${RK_TOOL:-}}"
  for name in ${names[@]+"${names[@]}"}; do
    name="${name#"${name%%[![:space:]]*}"}"
    name="${name%"${name##*[![:space:]]}"}"
    [[ -z "$name" ]] || printf '%s\n' "$name"
  done
}

# The first of the app's names, for the refusals. Not through head: under
# pipefail, a list longer than a pipe holds would end a refusal with SIGPIPE
# before it says anything.
rka_first_name() {
  local app
  app="$(rka_names)"
  app="${app%%$'\n'*}"
  printf '%s' "${app:-the app}"
}

# Whether TEXT names the app as a word of its own: 0 when it does, 1 when it
# doesn't, 2 when it can't tell, leaving why in rka_why. With "example", it
# prints instead the first place it names the app, with up to two words on
# each side and every run of whitespace one space. Usage: rka_names_app TEXT [example]
rka_names_app() {
  local names status=0 out
  rka_why=""
  names="$(rka_names)"
  if [[ -z "$names" ]]; then
    rka_why="RK_APPROVAL_NAMES, or RK_TOOL without it, names nothing for words to name"
    return 2
  fi
  if ! command -v jq >/dev/null; then
    rka_why="matching words against the app's names needs jq, which is not installed: brew install jq"
    return 2
  fi
  out="$(jq -e -n -r --arg text "${1-}" --arg names "$names" --arg want "${2:-}" '
    def esc: gsub("(?<c>[^[:alnum:][:space:]])"; "\\\(.c)");
    [$names | splits("\n") | select(length > 0)] as $n
    | ([$n[] | scan("[^[:alnum:][:space:]_-]")] | unique | join("") | esc) as $more
    | ("[^[:alnum:]_\\-" + $more + "]") as $edge
    | ("[[:alnum:]_\\-" + $more + "]") as $inner
    | ("(?:" + ([$n[] | esc | gsub("\\s+"; "\\s+")] | join("|")) + ")") as $name
    | if $want == "example" then
        # Oniguruma refuses a character class in a look-behind under case
        # folding, so the edge before the name is matched, as a word start.
        ("[^[:alnum:][:space:]_\\-" + $more + "]") as $mark
        | $text
        | [match("(?:^|\\s)(?:\\S+\\s+){0,2}(?:\\S*" + $mark + ")?" + $name + "(?!" + $inner + ")\\S*(?:\\s+\\S+){0,2}"; "i")]
        | if length > 0 then .[0].string | gsub("\\s+"; " ") | ltrimstr(" ") else empty end
      else
        $text | test("(^|" + $edge + ")" + $name + "($|" + $edge + ")"; "i")
      end')" || status=$?
  case "$status" in
    0) [[ "${2:-}" != example ]] || printf '%s' "$out"; return 0 ;;
    1) return 1 ;;
    *) rka_why="jq failed matching words against the app's names"; return 2 ;;
  esac
}

rk_refuse_unless_named() {
  local app what="${3:-the approving message}" status=0 example
  app="$(rka_first_name)"
  if (( $# < 2 )); then
    printf 'bin/release: the approval check gave one text to hold to naming %s, where it takes two: the whole message and the words quoted from it.\n' "$app" >&2
    printf '  rk_approve: call rk_refuse_unless_named MESSAGE QUOTED [WHAT], with an answered question as both.\n' >&2
    exit 2
  fi
  rka_names_app "$1" || status=$?
  if (( status == 0 )); then rka_names_app "$2" || status=$?; status=$(( status == 1 ? 3 : status )); fi
  case "$status" in
    0) return 0 ;;
    1)
      printf "bin/release: %s doesn't name %s as a word of its own, so it approves no release of %s: ask again for approval in words that name %s.\n" \
        "$what" "$app" "$app" "$app" >&2
      exit 1 ;;
    3)
      example="$(rka_names_app "$1" example)" || example=""
      [[ -z "$example" ]] || example=", e.g. \"$example\""
      printf "bin/release: the quoted words don't name %s as a word of its own, though %s does: quote the words that name %s%s, with no need to ask again.\n" \
        "$app" "$what" "$app" "$example" >&2
      exit 1 ;;
    *)
      printf "bin/release: couldn't tell whether %s and the quoted words name %s: %s.\n" "$what" "$app" "${rka_why%.}" >&2
      exit 2 ;;
  esac
}

# The one-text form, which left which texts to check to the app: it refuses,
# saying what the app's check is to call instead. Usage: rka_one_text
rka_one_text() {
  printf "bin/release: the approval check holds a single text to naming %s, which this ReleaseKit refuses: the whole message and the words quoted from it must both name it.\n" \
    "$(rka_first_name)" >&2
  printf '  rk_approve: call rk_refuse_unless_named MESSAGE QUOTED [WHAT] in place of rk_words_name_app and rk_refuse_unnamed.\n' >&2
  exit 2
}
rk_words_name_app() { rka_one_text; }
rk_refuse_unnamed() { rka_one_text; }
