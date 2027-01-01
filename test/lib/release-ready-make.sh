#!/usr/bin/env bash
# shellcheck disable=SC2154,SC2034 # the setup's names, and its to read
# Makes the release specs' ready app (release-ready.sh) for this working tree, and
# keeps it, or finds it kept. Specs that start together each run this, and all but the
# first wait for that one's. Usage: release-ready-make.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
rkt_tmp="$(mktemp -d "${TMPDIR:-/tmp}/releasekit-release-ready.XXXXXX")"
trap 'command rm -rf "${rkt_tmp:?}"; rkt_exit_guard' EXIT
# shellcheck source=SCRIPTDIR/helpers.sh
. "$here/lib/helpers.sh"
# shellcheck source=SCRIPTDIR/prebuilt-setup.sh
. "$here/lib/prebuilt-setup.sh"
# shellcheck source=SCRIPTDIR/release-ready.sh
. "$here/lib/release-ready.sh"
rkt_ready_key
rkt_cache_ready || { echo "release-ready-make.sh: there's no folder of this user's alone to keep it in: $rkt_cache" >&2; exit 1; }

# A link that names the one making it: made whole or not at all, so none is read half
# written. One whose maker has gone is taken over, and any at all after an hour.
rkt_making="$rkt_cache/.$rkt_ready_entry.making"
until ln -s "$$" "$rkt_making" 2>/dev/null; do
  [ ! -f "$rkt_cache/$rkt_ready_entry.tar" ] || exit 0
  rkt_maker="$(readlink "$rkt_making")" || rkt_maker=""
  if [ "$SECONDS" -gt 3600 ] || { [ -n "$rkt_maker" ] && ! kill -0 "$rkt_maker" 2>/dev/null; }; then
    rm -f "${rkt_making:?}"
    continue
  fi
  sleep 1
done
trap 'command rm -rf "${rkt_making:?}" "${rkt_tmp:?}"; rkt_exit_guard' EXIT
[ ! -f "$rkt_cache/$rkt_ready_entry.tar" ] || exit 0

# Its builds are kept with it, where its answers say they are. What it asks is asked for
# the first time, so there is nothing to ask again.
unset RKT_PREBUILT_SHARED RKT_ANSWERS_AGAIN
rkt_ready=""
# shellcheck source=SCRIPTDIR/release-core-setup.sh
. "$here/lib/release-core-setup.sh"
printf '../../app/.git/objects\n' >"$origin/objects/info/alternates"
rkt_ready_answers
rkt_answers_untidied "$app/.git"
rkt_answers_untidied "$origin"
# The second reuses the first one's archive, as many cases do, and finds what its fetch
# left, which is in the question of the next.
for rkt_time in first second; do
  : >"$rkt_tmp/real-starts"
  rkt_answered "$app" "${signing[@]}" RKT_RELEASE_GATES=check bin/release --dry-run
  if [ "$rkt_status" != 0 ] || ! rkt_says "Dry run: stopping before the tag"; then
    sed "s/^/        /" "$rkt_tmp/out" >&2
    echo "release-ready-make.sh: its $rkt_time dry run ended with $rkt_status, its words above" >&2
    exit 1
  fi
done
# What the second still starts, on the first one's answers, is what no form of
# answers.pl covers: every release pays it. Each line is written here, and one that
# isn't fails, or a script's new command would only show as time lost.
read -r -d '' rkt_uncovered <<'EOF' || true
EOF
rkt_folder="${rkt_tmp##*/}"
rkt_new="$(LC_ALL=C /usr/bin/comm -13 <(printf '%s\n' "$rkt_uncovered" | LC_ALL=C /usr/bin/sort) \
  <(LC_ALL=C /usr/bin/sed -n -e "s|[^ =<]*/$rkt_folder|TOP|g" -e 's/\.0[0-9]\{5\}/.N/g' -e 's/[0-9a-f]\{40,\}/HASH/g' -e '/^real /p' "$rkt_tmp/real-starts" | LC_ALL=C /usr/bin/sort))"
if [ -n "$rkt_new" ]; then
  printf 'release-ready-make.sh: a release now starts what no form of answers.pl covers. Add the form, with its rows, or the line to the list here:\n%s\n' "$rkt_new" >&2
  exit 1
fi
rm -f "${app:?}/.git/FETCH_HEAD"
rkt_ready_still || { echo "release-ready-make.sh: this tree isn't the one it was made from, so it isn't kept: a file was edited meanwhile, or RKT_SNAPSHOT_KEY was set by hand" >&2; exit 1; }
mkdir "$rkt_tmp/kept"
rkt_ready_origin "none yet"
mv "$app/dist" "$rkt_tmp/kept/dist-ready"
for rkt_part in app origin.git signing-home answers prebuilt; do mv "$rkt_tmp/$rkt_part" "$rkt_tmp/kept/$rkt_part"; done
rkt_cache_keep "$rkt_ready_entry" "$rkt_tmp/kept"
