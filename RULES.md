# The rules an app's installer and release keep

Every app released this way ships an `install.sh` and a release that keep
these rules, so one installer test (`test/installer`) serves them all, and
one `update` command serves them all too: every app ships ReleaseKit's
`releasekit-update` as a helper, and its own `update` only forwards to it, as
a child, exiting with its status. No app keeps an `update` of its own. An app
may keep its own `install.sh` rather than assemble one from ReleaseKit's, as
long as it keeps these rules: the installer test is what holds it to them.
Each rule names the check of `test/installer`
that holds an installer to it, by the number that check prints, or says why it
is not checked there.

1. **`install.sh` lives at the repository root on the default branch.** It is
   fetched by path with an authenticated `gh`
   (`gh api -H 'Accept: application/vnd.github.raw' repos/OWNER/NAME/contents/install.sh`),
   or, for a public repository whose `releasekit.conf` says `fetch=curl`,
   with `curl`
   (`curl -fsSL https://raw.githubusercontent.com/OWNER/NAME/HEAD/install.sh`),
   and, unless the app's setting says otherwise, runs with the whole script
   inside `{ … }`, so bash reads all of it before running any. Piped into
   bash, a script is run as it arrives: a download cut off partway runs the
   part that came, which can stop an install halfway or run a line cut
   short, and a command in it that reads stdin swallows the rest of the
   script. Inside `{ … }`, a cut-off script is a syntax error and runs
   nothing.
   - Check 6 feeds the script cut in half to `bash -s --`: it must exit
     non-zero and leave nothing under a fresh `HOME`. Then the script's first
     command must open the `{` and its last close it; comments and blank lines
     before and after are free.
   - The setting is `wrapped` in the app's `releasekit.conf`, `true` unless it
     says `wrapped=false`; the vendored `test/installer` reads it, and with
     `false` reports check 6 as not checked. `--wrapped` overrides it. An
     assembled `install.sh` is always wrapped.
   - Where it lives is not checked here: `ReleaseUpdate`'s specs hold
     `releasekit-update`'s fetch to that path.

2. **Tags are `vX.Y.Z`. Each release carries one archive and its `.sha256`,
   with fixed names, and "latest" always means the app's newest release.** The
   archive is a `.tar.gz` holding a `manifest.json` at its top or one folder
   down, with a `"commit"` and a `"dirty": true|false` field.
   - Check 3 installs through a fake `gh` that answers the latest release as
     `v0.0.0` and serves only the archive and its `.sha256`, by name; or,
     with `fetch=curl`, through a fake `curl` that serves only those two, at
     the release's download URLs (`releases/latest/download/NAME`, or
     `releases/download/vX.Y.Z/NAME`). It fails unless the release run
     fetched through the one the setting names.
   - That "latest" is the newest release is not checked here: GitHub decides
     it, from how the release is published.

3. **The checksum is checked before unpacking. A release without one is
   refused, and only `--from` may lack one.**
   - Check 3 installs through a matching checksum.
   - A mismatch or a missing checksum is not checked here: the fake `gh`
     always serves a good one.

4. **Every file is installed by rename, never copied over a running binary.**
   A new file moved over the old one leaves a running copy its pages, and
   macOS sees a fresh signature. A bundle is renamed into place whole, the old
   one moved aside first.
   - Check 4: `--force` must change the installed command's inode.

5. **The install record (`installed-manifest.json`) is written last,** a copy
   of the archive's `manifest.json`, so it never names a half-installed build.
   One of a release made before the repository was renamed may name the
   repository as it is now (`README.md`, "A repository that is renamed").
   - Check 2: after `--from`, the record must equal the archive's manifest.
   - That it is written last is not checked here: it would take stopping an
     install partway.

6. **`--from` always installs. A release is up to date when it is the same
   commit with no local edits and everything the install puts in place is
   there and can be run,** and the installer says it "is up to date". With a
   file gone, a program without its execute bit, or something else where one
   belongs (a folder, which passes for executable, a pipe, a link), it installs
   again as `--force` would, so a person told to run the app's `update` for a
   missing file needs no other word; once it has, the release is up to date.
   Any install puts the file itself there, never inside a folder in its place:
   it replaces one that is empty, and an installer may refuse one that holds
   anything, or any where a command's link goes, which may be the person's,
   changing nothing and saying so. It judges
   by what installing that release puts in place, never by a file the release
   doesn't hold or the app has retired, which would install again on every
   update. The assembled installer mends a damaged record the same way: one
   that isn't JSON with a version and a commit, or can't be read.
   - Check 2 installs with `--from`; check 3 runs the same release again and
     expects "up to date", with no expected path's inode or time moved. Then
     it breaks all of this at once and runs the release again, which must put
     each back: an empty folder in place of the binary `--version-cmd` runs
     and of each `--helper`, and that binary's link and each bundle the
     archive holds deleted.
   - Any one of them broken alone, a program without its execute bit, and
     "up to date" once it is mended are not checked here:
     `test/install-core-repair-spec` holds the assembled installer to each.
   - The record is not checked here: `test/install-core-record-spec` holds the
     assembled installer to it.

7. **`--preview` changes nothing, and `--force` reinstalls.** A preview says
   "nothing was changed".
   - Check 5: `--preview` must say so, and nothing under `HOME` may move.
   - Check 4: `--force` must exit 0 and reinstall.

8. **A sandbox flag keeps the install away from launchd and any other system
   registration.** The test passes it with `--pass`.
   - Check 7: the fake `launchctl`, `lsregister` and `security` must never
     have been called, and the fake `codesign` only asked to show or verify a
     signature. `lsregister` is faked by name on `PATH`: an installer that
     calls it by its full path is held to the rule by its sandbox flag alone.
   - And a test's install never reaches the real home: every spec and test
     harness sets `RK_SANDBOX`, which `test/installer` sets on every run, and
     the assembled installer then installs only into a sandboxed `HOME`,
     refusing before anything otherwise; with the app's root variable
     (`RK_ROOT_VAR`) set away from `RK_ROOT_DIR` it refuses too. An app's own
     `install.sh` keeps the same rule. Not checked by `test/installer`, which
     always runs sandboxed: `test/install-core-spec` holds the assembled
     installer to it.
   - And a test's update never replaces the installed app, its marker set or
     not: with `HOME` this account's own, `releasekit-update` refuses an
     update before anything is fetched when `RK_SANDBOX` is set, or when it
     isn't the installed copy's (a test's copy of a build) while the app is
     installed there. Not checked by `test/installer` or `test/forwarder`:
     the helper is the kit's, built from the vendored source that
     `bin/check` holds to the tag, and `ReleaseUpdate`'s specs hold it to
     this.

9. **Nothing the app keeps across installs (its state, its keychain items) is
   touched.**
   - Check 1 seeds each `--keep` path with random bytes; check 7 compares
     them byte for byte.

10. **A release is signed with the app's own identity, verified before it is
    tagged, and installed through `gh` or `curl`, never a browser,** which
    would quarantine a self-signed binary. Every artifact is signed with it,
    each bundle with every piece of its nested code. An installer may refuse
    anything not signed with the pinned certificate.
    - Not checked here: signing belongs to the app's package script, and the
      test installs an archive signed ad hoc through a fake `gh` or `curl`.
      An installer that refuses it is given the app's certificate and
      identity's name with `--certificate` and `--authority`, which the fake
      `codesign` shows as the archive's.

11. **A release's checks are deterministic: a failing check stops the release
    and is fixed, never rerun past.** A check that passes on a second try
    without a change is a flaw in the check or in what it checks, and a
    release is no time to ship either.
    - Not checked here: `release-core.sh` stops at the first failing check,
      and its spec holds it to that; rerunning past one is a person's act.

12. **A helper, a binary only the app's own commands run, is installed into
    the app's bin folder beside its main binary, by rename, and never linked
    onto `PATH`; the install record is written in the folder above that bin
    folder.** `releasekit-update` relies on all three: the app's `update`
    finds it beside its own executable, it reads its settings from the record
    in the folder above its own, and on `PATH` it would be a command no one is
    meant to type.
    - Checks 2 and 4, given `--helper PATH` for each helper: `PATH` must be an
      executable file, not a link, in the folder holding the binary
      `--version-cmd` runs when that is given; `.local/bin/NAME` must not be
      there, and no link under `HOME` may reach it; and the
      `installed-manifest.json` in the folder above `PATH`'s must equal the
      archive's manifest. Check 4 also wants `--force` to change its inode.
    - Every app's release ships `releasekit-update`, so every app's install
      test names it with `--helper`; a run without `--helper` is not held to
      this rule.

13. **The app's `update` only forwards to `releasekit-update`, through
    ReleaseKit's forwarder, and when it can't, says one of ReleaseKit's two
    lines.** It runs the helper beside its program, links resolved, as a child, with every word
    after `update` (or after the flag an app's update is, `--update`), as
    given and unparsed, and exits with its status, 128 + N after a signal N.
    A signal to its whole process group reaches it and the helper both
    (Ctrl-C at the terminal, a hang-up when the terminal closes, a TERM): it
    waits out SIGINT, SIGQUIT, SIGHUP and SIGTERM while the helper runs, the
    helper getting their defaults, so it ends only once the helper has, with
    128 + N (130 after Ctrl-C). One sent to it alone, a lone TERM included,
    it waits out the same way and never passes on: the helper runs on to its
    end, and it exits with the helper's status. An update is stopped by
    signalling its process group, which reaches the helper's installer too.
    The helper starts with SIGPIPE at its default, set back first where the
    program's runtime ignores it.
    A program may exec `/bin/bash` with ReleaseKit's forwarder in its place,
    which keeps its process and runs the helper as its child.
    With none there, it exits 1, printing nothing on stdout and on stderr
    only this line, word for word, `FOLDER` the folder its program is in and
    `APP` the app's name:
    `Error: there's no releasekit-update in FOLDER, so this copy of APP can't update itself; run the installed copy's update, or install APP again.`
    With one there that can't be run (not executable, not a program, or
    one the system won't start), it runs nothing and exits 1 the same way,
    saying only this line, word for word, never the system's words for why:
    `Error: FOLDER/releasekit-update is there but can't be run, so this copy of APP can't update itself; install APP again.`
    To know that the system starts it, it first runs the helper once with
    `--start-check` alone, its input `/dev/null` and its output and errors
    its own, and anything but the helper's answer, `releasekit-update
    starts`, exit 0, is one that can't be run. It hands over only through
    ReleaseKit's forwarder, which does all of it, and no app words or copies
    either line, or the check, itself. A bash program calls
    `update-forward.sh`'s `rk_update_forward`, and gets a step of its own
    after the update, once the helper has ended or when none started, from
    `rk_after_update`; a program in another language execs
    `/bin/bash -c TEXT releasekit-forward update APP PROGRAM WORDS`, `TEXT`
    that file's text, embedded when it is built, exactly as the README gives
    it (a Swift program through ReleaseKit's library `ReleaseForward`, which
    has no step after the update), a Crystal one through the vendored
    `scripts/update-forward.cr`, its step after the update an
    `rk_after_update` in `TEXT` ahead of the file's. One that runs it, and
    finds `/bin/bash`
    itself can't be started (its update's exec, or its doctor's, fails), runs
    nothing and exits 1, saying only this line, word for word, for its update
    and its doctor alike, never the system's words for why (the line is
    `scripts/update-forward-no-bash.txt`'s, embedded when it is built, never
    typed):
    `Error: /bin/bash can't be started, so this copy of APP can't update itself or check its install.`
    Its `doctor`, when it has one, hands to the helper the same way, through
    ReleaseKit's forwarder, `--doctor` its first word: it waits out SIGINT,
    SIGQUIT, SIGHUP and SIGTERM while the helper runs, one sent to it alone
    included, never passing one on, and only once the helper has ended adds
    its own checks. It then exits with the helper's status when that isn't 0
    (1 when a check of the kit's is off, 128 + N after a signal N), else 1
    when one of its own is off, else 0. A bash program calls
    `rk_doctor_forward_all "$0" OWN_CHECKS WORDS`, which runs its function
    `OWN_CHECKS` after the helper and exits so; a program in another language execs
    `/bin/bash -c TEXT releasekit-forward doctor --own-checks ENTRY APP PROGRAM WORDS`
    and traps nothing itself: bash, in the program's own process, waits the
    four out while the helper runs, then execs `PROGRAM ENTRY STATUS`, the
    program's own checks given the helper's status, which exit by the same
    rule (with no checks of its own, it leaves out `--own-checks ENTRY`, and
    bash exits with the helper's status). It
    says ReleaseKit's doctor lines on stderr, word for word, with none there:
    `Error: there's no releasekit-update in FOLDER, so this copy of APP can't check its install; run the installed copy's doctor, or install APP again.`
    and with one there that can't be run:
    `Error: FOLDER/releasekit-update is there but can't be run, so this copy of APP can't check its install; install APP again.`
    It takes `--json` among its words and passes it on, naming it in its
    help, and prints each check of its own in the line form: `ok`, `info`,
    `warn` or `off`, spaces, then the text. The forwarder makes the JSON of
    both parts from those lines, with the plain doctor's exit status, or 1
    for a 0 when a part's checks never arrived or can't be read, so no app
    writes any of it. `ReleaseForward` and `update-forward.cr` print an `off`
    check for an empty list of the app's own, so such a doctor is never 0,
    plain or with `--json`; one given no list at all is the helper's alone.
    So two ways reach ReleaseKit's
    doctor in every app: `APP doctor`, the helper's `--doctor` and then the
    app's own checks, and `APP update --doctor [--apps-dir DIR]`, the
    helper's alone, since the update passes `--doctor` through like any word.
    Every way to the doctor says the doctor's lines: given `--doctor` as its
    first word, the update says the doctor's two above in place of its own,
    word for word, exit 1 the same.
    - Not checked by `test/installer`: the app's program is, by
      `test/forwarder --app APP PROGRAM` (`make forwarder-test`), on a copy
      of it alone in a folder with a stand-in helper beside it, run with
      `update` (or the words `--update-command` gives, an app's flag). Check 1: the
      helper runs as its child, never exec'd, and it waits for it, through
      this release's forwarder, never a copy, which the stand-in tells by the
      release the forwarder names to it; 2: the
      words after `update`, `--doctor` first among them, and stdin, reach the
      helper as given, SIGPIPE at its default; 3: it exits
      with the helper's status; 4: 128 + N after a signal N ends the helper,
      and after each of SIGINT (Ctrl-C), SIGQUIT, SIGHUP and SIGTERM to its
      whole process group, 128 + N once the helper has ended; and a SIGINT
      and a SIGTERM sent to it alone never reach the helper, which runs on to
      its end, the program exiting with its status, and given `--doctor` (or
      `--doctor-command`), the same for its doctor, which exits with the
      helper's status, its own checks after;
      5: with no helper there, it exits 1 with that line alone, on stderr,
      and with one there that isn't executable, is but isn't a program, or
      passes for one but won't start (a program built for another
      architecture, a Mach-O magic number with no NUL byte after it), it
      never runs the update with it and exits 1 with the second line alone,
      and `update --doctor` the same with each doctor line in their place;
      given `--doctor`, 6 to 8 hold its doctor the same way, both doctor
      lines included; and given `--after-removes PATH`, 9 holds its step
      after the helper to running once the helper has ended, and when none
      started too, so nothing it held outlives an update that never started;
      without it, 9 is reported not checked; given `--doctor`, 10 holds
      `doctor --json` to one JSON object with both parts and the plain
      doctor's exit status, saying when there is no helper or one that can't
      be run, and fails a program whose list of its own checks comes back
      empty.

14. **A release on someone's word goes only on words that name the app: the
    whole message approving it and the words quoted from it, both.** Every
    app whose release goes on an approver's word passes both texts to
    ReleaseKit's one check, `rk_refuse_unless_named MESSAGE QUOTED [WHAT]`,
    from its own `rk_approve` or its installed approval source's, and never
    chooses which texts to check itself; an answered question, with nothing
    quoted from it, is passed as both. So a quote cut short inside a longer
    name never releases the app, a message about another tool approves no
    release of it, and a badly cut quote is refused with how to quote
    better rather than a new ask.
    - Not checked by `test/installer`: `ApprovalTests` holds the check to every
      combination of the two texts, and `ReleaseTests` holds `bin/release` to it. The one-text functions earlier releases
      gave refuse whenever they are called.

15. **No release goes out unsearched: every one looks for private details in
    the app's files, in the archive, and in the tag's message and the release's
    description, by the app's own check.** An app with no half of that check
    (`scripts/check-disclosure.app.sh`), or whose `scripts/check-disclosure.sh`
    isn't what the half assembles to, releases nothing, and a dry run refuses in
    the same words.
    - Not checked by `test/installer`: `ReleaseTests` holds
      `bin/release` to it, and to the
      archive's, the tag's and the description's part.
