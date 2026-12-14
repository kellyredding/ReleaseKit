# shellcheck shell=bash
# Whether words approving a release name the app, for the app's rk_approve:
# the hook decides where the words come from, and these decide whether they
# name it. Sourced by release-core.sh before rk_approve runs; an app's own
# specs may source it alone. Needs jq.
#
#   RK_APPROVAL_NAMES   the app's names, comma-separated ("Q+, Q Plus,
#                       q-plus"); the first is the one messages give
#                       (optional; default RK_TOOL)
#
#   rk_words_name_app TEXT
#       Returns 0 when TEXT names the app as a word of its own, 1 when it
#       doesn't, and 2, saying why, when it can't tell (no names, no jq).
#   rk_refuse_unnamed WHAT [WHY]
#       Exits 1 with "bin/release: WHAT doesn't name APP as a word of its
#       own[: WHY]."
#
# A name counts in any case, with any run of whitespace for each space in it,
# beside neither a letter, a digit, "_" or "-", nor any other character one of
# the names holds: "Sample-Tool's" names sample-tool, "sample-tool-x" and
# "mysample-tool" don't, and with "Q+" among the names, "Q++" doesn't name Q+.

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

rk_words_name_app() {
  local names status=0
  names="$(rka_names)"
  if [[ -z "$names" ]]; then
    echo "bin/release: RK_APPROVAL_NAMES, or RK_TOOL without it, names nothing for words to name" >&2
    return 2
  fi
  if ! command -v jq >/dev/null; then
    echo "bin/release: matching words against the app's names needs jq, which is not installed: brew install jq" >&2
    return 2
  fi
  jq -e -n --arg text "${1-}" --arg names "$names" '
    def esc: gsub("(?<c>[^[:alnum:][:space:]])"; "\\\(.c)");
    [$names | splits("\n") | select(length > 0)] as $n
    | ([$n[] | scan("[^[:alnum:][:space:]_-]")] | unique | join("") | esc) as $more
    | ("[^[:alnum:]_\\-" + $more + "]") as $edge
    | ("(^|" + $edge + ")(" + ([$n[] | esc | gsub("\\s+"; "\\s+")] | join("|")) + ")($|" + $edge + ")") as $re
    | $text | test($re; "i")' >/dev/null || status=$?
  case "$status" in
    0|1) return "$status" ;;
    *) echo "bin/release: could not match words against the app's names (jq exited $status)" >&2; return 2 ;;
  esac
}

rk_refuse_unnamed() {
  local what="$1" why="${2:-}" app
  app="$(rka_names | head -1)"
  printf "bin/release: %s doesn't name %s as a word of its own%s.\n" "$what" "${app:-the app}" "${why:+: ${why%.}}" >&2
  exit 1
}
