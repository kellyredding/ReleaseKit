# shellcheck shell=bash
# Whether a checkout is as new as origin's, asked before anything is built from
# it to install, sign or push to a device (README.md, "Old code is refused").
# Sourced by package-core.sh and device-push.sh, after settings.sh. Every name
# here starts with rk_checkout_ or rkcc_, its locals' too.

# 0 when WHAT, a package or a push, may be built from the checkout at ROOT; 1,
# saying why as WHO, when it is on development or the release branch
# (RK_RELEASE_BRANCH, else main) and behind origin's. Another branch, a detached
# HEAD, no checkout, no origin, or no such branch there has nothing to compare.
# Usage: rk_checkout_current WHO ROOT package|push
rk_checkout_current() {
  local rkcc_who="$1" rkcc_root="$2" rkcc_branch rkcc_asked=true rkcc_ahead rkcc_behind rkcc_own="" rkcc_how
  ! rkcc_is_test "$3" || return 0
  rk_ask rkcc_head "$rkcc_root" || { rkcc_say "couldn't read which branch this checkout is on; nothing was built. Try again."; return 1; }
  rkcc_branch="${rk_answer#refs/heads/}"
  case "$rk_answer" in
    refs/heads/development | "refs/heads/${RK_RELEASE_BRANCH:-main}") ;;
    *) return 0 ;;
  esac
  rk_ask rkcc_fetch "$rkcc_root" "$rkcc_branch" || rk_answer=failed
  case "$rk_answer" in
    fetched) ;;
    gone) return 0 ;;
    *)
      if rk_ask rkcc_origin "$rkcc_root" && [[ "$rk_answer" == none ]]; then return 0; fi
      rkcc_asked=false ;;
  esac
  rk_ask rkcc_apart "$rkcc_root" "$rkcc_branch" || rk_answer=""
  if ! $rkcc_asked; then
    if [[ "$rk_answer" == none ]]; then
      rkcc_say "couldn't ask origin for $rkcc_branch (offline, or not signed in?), and it was never fetched here, so nothing says whether this checkout is behind; going on."
      return 0
    fi
    rkcc_say "couldn't ask origin for $rkcc_branch (offline, or not signed in?); going by the last fetch."
  fi
  rkcc_ahead="${rk_answer%%$'\t'*}" rkcc_behind="${rk_answer##*$'\t'}"
  if [[ ! "$rkcc_ahead" =~ ^[0-9]+$ || ! "$rkcc_behind" =~ ^[0-9]+$ ]]; then
    rkcc_say "couldn't compare this checkout with origin's $rkcc_branch; nothing was built. Try again."
    return 1
  fi
  (( rkcc_behind > 0 )) || return 0
  rkcc_how="pull --ff-only"
  if (( rkcc_ahead > 0 )); then
    rkcc_own=", with $(rkcc_commits "$rkcc_ahead") of its own"
    rkcc_how="pull --rebase --autostash"
  fi
  rkcc_say "this checkout is $(rkcc_commits "$rkcc_behind") behind origin's $rkcc_branch$rkcc_own, so this would build old code; nothing was built. Run this, then try again:"
  printf '    git -C %q %s origin %s\n' "$rkcc_root" "$rkcc_how" "$rkcc_branch" >&2
  return 1
}
rkcc_say() { printf '%s: %s\n' "$rkcc_who" "$1" >&2; }
rkcc_commits() { if (( $1 == 1 )); then printf '1 commit'; else printf '%s commits' "$1"; fi; }

# RK_SANDBOX marks every test, and everything make runs. Nothing packaged under
# it can be installed, but make may run a real push, so there HOME decides too.
rkcc_is_test() {
  [[ -n "${RK_SANDBOX:-}" ]] || return 1
  [[ "$1" == push ]] || return 0
  # A sandbox is a HOME that isn't this account's own, which comes from the
  # password database (git-credentials.sh says why only such a name is expanded).
  local rkcc_real="${RK_REAL_HOME:-}" rkcc_user
  if [[ -z "$rkcc_real" ]]; then
    rkcc_user="$(id -un 2>/dev/null)" || rkcc_user=""
    case "$rkcc_user" in
      '' | -* | *[!A-Za-z0-9._-]*) ;;
      *[!0-9]*) eval "rkcc_real=~$rkcc_user" ;;
    esac
  fi
  [[ "$rkcc_real" == /* && -d "$rkcc_real" && -d "$HOME" && ! "$HOME" -ef "$rkcc_real" ]]
}

# What rk_ask asks: each always says something, so silence is no answer.
rkcc_head() { git -C "$1" symbolic-ref -q HEAD 2>/dev/null || echo none; }
rkcc_origin() { if git -C "$1" config --get remote.origin.url >/dev/null 2>&1; then echo some; else echo none; fi; }
# Commits only here, a tab, commits only there; none without a copy of origin's.
rkcc_apart() { git -C "$1" rev-list --left-right --count "HEAD...refs/remotes/origin/$2" 2>/dev/null || echo none; }

# Fetches BRANCH alone, by the person's own sign-in: fetched, gone when origin
# has no such branch, or failed. What git says is never shown: origin's address
# may hold a token. In a session of its own, git and ssh find no terminal to ask
# at, and all of it ends after 30 seconds, or with a Ctrl-C.
# Usage: rkcc_fetch ROOT BRANCH
rkcc_fetch() {
  # git's words go to a file, and fd 3 is closed: an ssh kept open for the next
  # connection would hold a pipe, and whoever reads it, until it ends.
  # shellcheck disable=SC2016 # perl's own
  LC_ALL=C GIT_TERMINAL_PROMPT=0 /usr/bin/perl -e '
    use POSIX ();
    my $limit = shift;
    $SIG{CHLD} = "DEFAULT";
    open(my $said, "+>", undef) or die;
    my ($pid, $late, $signal) = (0, 0, "");
    # TERM first, which has git take its lock files away.
    my $end = sub { return if !$pid; my $how = $late++ ? "KILL" : "TERM"; kill $how => -$pid, $pid; alarm 2 };
    $SIG{ALRM} = $end;
    for (qw(INT TERM HUP)) { $SIG{$_} = sub { $signal = $_[0]; $end->() } }
    defined($pid = fork) or die;
    if (!$pid) {
      POSIX::setsid();
      open(STDIN, "<", "/dev/null"); open(STDOUT, ">", "/dev/null"); open(STDERR, ">&", $said);
      exec { $ARGV[0] } @ARGV;
      POSIX::_exit(127);
    }
    alarm $limit if !$late;
    1 until waitpid($pid, 0) == $pid;
    my $ok = $? == 0;
    # Waited for, its number may be another process by now: signalled no more.
    $pid = 0;
    alarm 0;
    if ($signal) { $SIG{$signal} = "DEFAULT"; kill $signal => $$ }
    seek($said, 0, 0);
    my $gone = grep { /find remote ref/ } <$said>;
    print $ok ? "fetched\n" : $gone ? "gone\n" : "failed\n";
  ' 30 git -C "$1" fetch --quiet --no-tags --no-prune --no-recurse-submodules --no-auto-maintenance --no-write-fetch-head \
    origin "+refs/heads/$2:refs/remotes/origin/$2" 2>/dev/null 3>&- || echo failed
}
