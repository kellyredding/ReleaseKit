# ReleaseKit

Packages, signs, releases, installs and updates a macOS command-line app
through GitHub, for apps whose repositories may be private. An app keeps only
its own names, its build and its checks; ReleaseKit holds the rest:

- **`scripts/`**, the bash cores an app's `bin/package`, `bin/release`,
  `bin/signing-identity` and `install.sh` are built over. An app vendors them;
  nothing is fetched while it builds.
- **`releasekit-update`**, every app's `update` command, which installs the
  latest release (or one by `--version`) through the repository's
  `install.sh`, or packages and installs a checkout with `--local`: a helper
  `bin/package` builds from the Swift library **`ReleaseUpdate`** and ships in
  every app's archive. No app keeps an `update` of its own; its `update` only
  forwards to the helper.
- **`ReleaseForward`**, the small Swift library a Swift program's `update` and
  `doctor` forward with, and **`scripts/update-forward.cr`**, the one file a
  Crystal program's do.
- **`RULES.md`**, the rules every app's installer and release keep, and
  **`test/installer`**, which checks an `install.sh` against them in a
  sandboxed `HOME`.
- **The git hooks** ("Git hooks"): no commit on `main`, no merge commit, the
  rules for a commit's message and the lines it adds, and the check for
  private details.

It names no app. Every way one app differs from another is a name it sets, a
choice it makes in `releasekit.conf`, or a hook it defines, each listed once,
under "Settings and hooks" below, and the same in every app.

## Status

v0.11.0. Holds what one or more command-line binaries and `.app` bundles
need: building, signing each artifact, an optional launch agent restarted by
the app's own installer step, and updates. Pin it exactly, and expect
breaking changes in minor versions while the major version is zero.

### What the next release breaks

An app moving from 0.11 changes what this touches:

- **The git hooks are the kit's** ("Git hooks"): `bin/vendor` writes
  `.githooks/pre-commit`, `commit-msg`, `pre-merge-commit` and `pre-push`, over
  any the app had, and `vendor/ReleaseKit/bin/check` fails on one edited or
  missing, and on any other file there. Every app gets the message rules and
  refuses a commit on `main` and a merge commit, one that had neither rule too.
  As it moves, an app:
  - says in `releasekit.conf` only what differs: `main_commits=allowed` where
    its work lands on `main`, or `git_hooks=none` to take no hooks, as a
    repository shared with other people may. `git_hooks=none`, like any line
    new here, goes in the same commit as the vendoring: v0.11.0 refuses a line
    it doesn't know, and going back to it means taking the line out;
  - moves what is its own (ids it refuses, files it skips, a check of a line)
    into `scripts/git-hook.app.sh`, and deletes its own copy of the message
    rules and the tests of what is now the kit's;
  - has a `scripts/check-disclosure.sh` ("Private details"), which each hook
    that ran it refuses without;
  - turns the hooks on in each checkout, `make hooks`, where it didn't;
  - copies `vendor/ReleaseKit/` too in a test of its own that copies
    `.githooks/` into a scratch repository, and words the commits such a test
    makes so the rules pass them;
  - has a script of its own that read its copy of the rules, a landing's say,
    call `git-hook range` instead.
- **Old code is refused** ("Old code is refused", under "Packaging"): `APP update
  --local`, `bin/package` run by hand and a push to a client device stop on a
  `development` or release branch that is behind `origin`'s, where 0.11 built
  it without a word. An app changes nothing, unless it sets `RK_RELEASE_BRANCH`
  in `bin/release` alone: that moves to where `bin/package` and the push script
  see it too.
- **An install from a file keeps its package, and says how to go back** ("The
  way back"): `install.sh --from`, and so `APP update --local`, of a package
  signed with the release identity keeps it and its `install.sh` under
  `RK_ROOT_DIR/packages`, with the one before it, where 0.11 kept neither. An
  install over one of those prints a line more, right under "APP … is
  installed.", with the command that puts it back. It takes the room of two
  packages at most, and nothing for a machine that only takes releases. An app
  with an assembled installer changes nothing but its vendored copy and the
  `install.sh` assembled from it, unless it lists `packages`, or a path in it, in
  `RK_INSTALLED_PATHS` or `RK_RETIRED_PATHS`, which is now refused, or a test of
  its own holds every line of such an install or every file under its root. One
  that keeps packages by hand in `packages/installed` or `packages/previous`
  stops: the installer needs both places, takes a folder there with a
  `manifest.json` for its own, which it removes in time, and moves any other
  aside. One that keeps its own `install.sh` changes nothing, and has no way
  back of the kit's.
- **The check for private details looks for API tokens and private keys in
  every app** ("Private details"), where 0.11 left both to the app's half. An
  app whose half has a rule for either drops it, or each find is named twice,
  and a test of its own looks for `API token` and `private key`, or for the
  name its half gives `rk_disclosure_tokens` and `rk_disclosure_keys`. More is a
  token than most halves held: any `gh?_` one, `github_pat_`, an `sk-` key with a
  dash in it, and Slack's `xapp-` and `xwfp-`. A release's archive is held to
  both.
- **The check for private details and the git hooks are ReleaseKit's own
  program** ("ReleaseKit's own program"), which each machine builds from the
  vendored source, once for a release of the kit, the first time a hook, a check
  or a release asks for it, some 20 seconds. So a machine that commits to an app
  needs Xcode's command-line tools, and none needs `rg` any more. An app changes
  nothing in its halves, unless a pattern of one is a form listed under "Private
  details", or its `rk_disclosure_advice` does more than print: it is asked
  before the search now. In an app with an `rk_commit_line`, what that refuses is
  said after the kit's own refusals, not line by line among them.
- **A release without a check for private details is refused** ("Private
  details"), and so is a dry run, before anything is built or signed: in an app
  with no `scripts/check-disclosure.app.sh`, 0.11 released without a word of its
  files never having been searched. Such an app writes that file, runs
  `vendor/ReleaseKit/bin/assemble` (or vendors again, where its own installer
  left it without one) and commits both files before its next release, as does a
  scratch app that a test of its own releases. Refused too is a
  `scripts/check-disclosure.sh` that isn't what its half assembles to, or was
  never assembled: a test that puts a stand-in there writes a half instead.
  `bin/package` by itself searches nothing, as before, and publishes nothing.
- **A release's tag message and description are searched too** ("Private
  details"), a dry run's as well, where 0.11 looked at neither. What an app's
  approval leaves in `RK_RECORD_LINE`, or its `rk_description_preamble` prints, is
  then held to its lists: one that names a person or a place on them gets an
  `allowed:` line there, or other words.
- **A stopped job's grace before `KILL` is 2 seconds, not 10** ("Running checks
  side by side"), and the `KILL` reaches the jobs of a run nested in it too,
  which could outlive the stop. An app changes nothing, unless a check or a
  build of its own takes longer than that to clean up once stopped, by a Ctrl-C
  or by another's failure: it sets `RK_SIDE_BY_SIDE_GRACE`. One that makes a
  real signing a job takes it out.
- **Two of its rules let no everyday file name through by themselves:**
  `rk_disclosure_local_hosts` finds `settings.local.json`, and
  `rk_disclosure_homes` finds `ui/home/Screen.swift`, takes `/Users` in any
  case, and finds a name there that starts with `.`, `$` or an accented letter.
  An app that has such names says in its half that they are fine ("Private
  details" has each), in the commit that vendors the release, or its `make
  check`, hooks and release stop at them. A rule of its own for `/Users` in
  another case, or for those names, goes. A release's archive is held to the
  homes too.
- **The general rules an app's half spelled out are ReleaseKit's to keep:**
  `rk_disclosure_op_accounts`, `_op_ids`, `_tailnets`, `_clouds`,
  `_machine_names` and `_emails_in_files` ("Private details"). An app calls one
  in place of its own rule, and a test of its own looks for the kind it then
  names. Until it does, its own rule works as before. What an app allowed for
  ReleaseKit's own files, two pieces of `test/forwarder` and three variables of
  its scripts, it drops: the kit allows them to `_op_ids` and `_references`
  itself, though a rule of the app's own for IDs still needs the first two.
- **`releasekit.mk` marks everything make runs as a test, and sets `GH_GIT`**
  ("In every app", "Fetching private packages"), where each app wrote both. An
  app drops its `export RK_SANDBOX := 1` and its `GH_GIT = …`. A Makefile in a
  folder below that set either, or `RK_CLEAN_ENV`, includes `releasekit.mk` by
  its own path in their place.
- **`make hooks` is the kit's** ("In every app"), and make stops, naming the
  line, in an app that still has a target of its own by that name, or by any
  other this release adds: as it moves, an app deletes each, in the commit that
  vendors the release.
- **`make wiring-check` is the kit's** ("An app's wiring check"), both its
  runs, where some apps left the second out, or half of it. An app deletes its
  own and sets `RK_WIRING_NAMES`, `RK_WIRING_APPROVES` and `RK_WIRING_REFUSES`.
  One that sets `RK_APPROVAL_OTHER_APPS` sets `RK_WIRING_OTHER_APPS` too.
- **`make scripts-lint` is the kit's** ("In every app"), and finds the scripts
  itself, where an app kept a list or had no such check. An app deletes its
  own, adds the target to its `make check`, and fixes what `shellcheck` finds
  in the scripts nobody linted before, in the commit that vendors the release.
  Checks then need `shellcheck` wherever they run, and stop at once without it.
- **`make install-test` breaks an install once** ("The installer test"), all of
  its programs, the command's link and its bundles together, where 0.11 broke
  each in turn and ran the installer after every one. Check 3's second line
  begins `3 all broken at once` now. An app with an assembled installer changes
  nothing: ReleaseKit's own specs hold that installer to each one broken alone.
  One that keeps its own `install.sh` (`installer=own`) has only the one repair
  checked, so one that notices some broken things and not others can pass; no
  app keeps its own as this release is made.
- **A gate records nothing with any of twelve more variables set, and no release
  or package runs then** ("A gate's record"), whatever the app names: those
  that change the gates or builds of every app that has such a thing, such as
  `CRYSTAL_OPTS`, under which a build can write nothing and pass. An app drops
  them from its `RK_GATE_VARIABLES`, and keeps only its own. A test of its own
  that sets `RK_CLEAN_KEEP` and runs `bin/package` over a copy of the app adds a
  line to that copy's Makefile, which "A gate's record" gives.
- **A Swift app's `update` and `doctor` come from a library,
  `ReleaseForward`** ("A Swift program"), where 0.11 had each app embed the
  forwarder and exec bash with it itself. The app depends on
  `vendor/ReleaseKit` by its path, makes one `Forwarder`, and drops its copy:
  the plugin or Makefile step that wrote the script into a source, the program
  that step ran, the `execv` and what surrounds it, and its tests of them,
  which ReleaseKit's specs and `make forwarder-test` cover. A build step that
  embeds files of the app's own keeps those alone. The lines, the statuses and
  the JSON are the same script's, and a person reads nothing different but for
  an empty list of checks (below). Two things differ underneath: what the
  program printed before it hands over is never lost when its output is a file
  or a pipe, and the helper starts with `SIGPIPE` at its default even when
  whatever started the app ignores it.
- **A Crystal app's `update` and `doctor` come from one file, the vendored
  `scripts/update-forward.cr`** ("A Crystal program"), where 0.11 had each app
  embed the forwarder and exec bash with it itself. The app requires the file,
  makes one `ReleaseKit::Forwarder`, and drops its copy: what read the two files,
  the `Process.exec` and what surrounds it, its doctor's exit status and line
  form, its own pattern that prints `~` for the home folder, and its tests of
  them, which ReleaseKit's specs and `make forwarder-test` cover. What its
  doctor checks, and its step after an update, stay its own. The lines, the
  statuses and the JSON are the same script's. Two things a person may see
  differ: a check whose text has line breaks is printed on one line, and an
  empty list of checks is no pass (below). And the helper starts with no signal
  blocked, whatever started the app. An app that still embeds the script itself
  passes the forwarder test as before, and one in neither language changes
  nothing.
- **An empty list of an app's own checks is an `off` one** on `ReleaseForward`
  and `update-forward.cr`, saying `APP's own checks printed no checks`: its
  doctor exits 1, plain and with `--json`, or with the helper's status when
  that isn't 0, and `make forwarder-test`'s check 10 fails it. An app with no
  checks of its own gives no list, stays ok and passes.
- **`APP doctor --json` is never ok without every part's checks** ("The doctor
  as JSON"): where a part printed none, or a first line that can't be read as
  one, 0.11 said so in an `off` check beside `"ok": true`, and exited 0. It now
  says `"ok": false` and exits 1. An app that passes `make forwarder-test`
  changes nothing.
- **`bin/spec-split` never runs a spec program from an earlier run** ("Splitting
  a Crystal app's specs"). Under 0.11, with `CRYSTAL_OPTS=--no-codegen` set,
  Crystal built nothing and passed, and so did the specs, on the program the
  last run left. Crystal is now given `bin/clean-env`'s short list, and a second
  run in the same build folder waits for the first, or, started inside the first,
  exits 2 and says so. A build that reads a
  variable of the app's own names it in `RK_CLEAN_KEEP`; any other app changes
  nothing.
- **A new identity or key is made only when 1Password has none**
  (`bin/signing-identity create`, `keystore-new.sh`): any failed look for it
  counted as none, and made a second one. Now `op item get` must say that it
  isn't an item, and `op item list` must succeed and name no such title, both
  asked with `--include-archive`, so one in the Archive counts and is said to be
  there; anything else makes nothing and shows what `op` said. A test's stand-in
  `op` says so on stderr, and answers `item list --format json`, `[]` where there
  is nothing.
- **An approval that may mean another app is refused** ("Words that name the
  app"): with `RK_APPROVAL_OTHER_APPS="ab-cd"`, "release ab, cd" and "the cd for
  ab" released `ab`, and "ship ab" on one line with "Cd can wait" on the next
  released `ab-cd`. Now words with the rest of such a name right by the app's
  approve nothing and are asked for again, and no name is read over a line break,
  a comma, the end of a sentence or a dash with a space beside it. An app whose
  wiring check has such words under `--approves` takes them out.
- **An `install.app.sh` that can't be read whole is refused** ("The installer"),
  where a syntax error, an `exit` at its top level or a reading that failed passed
  for an installer that pins nothing. An app takes such an `exit` out.
- **An answer that never came is a refusal,** where 0.11 took silence for a good
  one: `git` failing to say what changed, `gh` saying nothing of a release, a
  setting or an installed manifest that can't be read. Packaging, signing, a
  release, an install and a device push stop and say so, or build again. An app
  changes nothing, unless a test's stand-in `git` fails at `git status` or its
  stand-in `gh` answers `release view` with nothing.
- **A release holds to what git has and to the last full check** ("Releasing"). It
  refuses a file git was told to overlook, and notes that aren't committed, before
  anything slow, and reuses no dry run's archive
  once a full check has failed on that tree since, or another of its gates has run
  there and isn't on record as passed from then. Nor is a gate recorded while git is
  told to overlook a file. An `rk_approve` that turns
  `set -e` off refuses by what it returns, as any other does, and an approval source
  that exits as it is read ends the release, a dry run too. An app changes nothing.
- **A bundle whose code can't all be listed is refused** ("Signing"), by the
  signing, by `bin/package` and by `bin/release`, where 0.11 signed and passed
  what it had found, and so is a program `otool` can't read. An app changes
  nothing.
- **`bin/package` removes the archive it is about to write,** and its checksum,
  before it builds, and leaves neither when it fails, where an earlier one
  stayed to be installed by the next line. A dry run's archive is still there
  for its release, but a `bin/package` into `dist/` in between, failed or not,
  has the release package again. An app changes nothing.
- **A build over `keystore-core.sh` names what it makes** ("A release key for
  another platform"): the app adds one line to its build script,
  `RK_KEYSTORE_ARTIFACTS=other/app/build/outputs/apk/release/app-release.apk`,
  the path of its own APK under the app's root, or the build is refused, exit 2,
  a `--throwaway` one too. The old file is removed before anything else, and
  there is a file afterwards only when the build passed, so a plain `adb
  install` after one that failed finds nothing. `device-push.sh` removes
  `RK_DEVICE_ARTIFACT` before it builds as well, which needs no change.
- **Signing refuses another app's `RK_ROOT`,** as `bin/signing-identity` does,
  for an app that reaches one copy of ReleaseKit by a link, as two apps in one
  repository do. An app with a repository to itself changes nothing: its
  `RK_ROOT` is followed as before.
- **A second Ctrl-C can't leave a key on disk:** the folder that holds one goes
  first, whatever comes meanwhile, in `bin/signing-identity create` and the two
  scripts for another platform's key too, as in signing. An app changes nothing.
- **A script of the kit's that dies partway fails** ("A script that cleans up
  after itself"), where macOS's own bash ended it with 0: packaging, a release,
  an install, signing and every check, among them the installer and forwarder
  tests. An app changes a hook of its own that ends one of them with `exit 0`,
  an `rk_approve` above all, which now refuses: it returns instead. An
  assembled `install.sh` holds `ended.sh` too, and a script of the app's that
  sources `keystore-new.sh` ends with it, as `keystore-core.sh`'s always has.
  The app's own scripts with an `EXIT` trap have the same fault until they end
  the same way.
- **A build goes on without `gh`'s sign-in** ("Fetching private packages"), saying
  so in one line, where 0.11 refused it, and `bin/package --local` with no `gh` at
  all. One that needs a private package fails at the fetch, and says to run
  `gh auth login`. `bin/release` still refuses. Three entries are lent where there
  were two, so an app changes nothing unless a test of its own counts them, or
  holds a signed-out build to being refused.
- **A `--local` package signed with the release identity is refused when the
  checkout changes while it is being built** ("Packaging"), where 0.11 marked it
  as built with uncommitted changes and asked for the key all the same. Package,
  or `APP update --local`, again with nothing else writing there. One that began
  with changes is signed as before, and so is one signed ad hoc. An app changes
  nothing, unless a test of its own holds the old way.
- **The Makefile of an app built with Xcode is the kit's** ("An app built with
  Xcode"), where each app had its own `xcodebuild`, `xcodegen` and `lsregister`
  lines. The Makefile beside `project.yml` becomes the app's name and an
  `include`, and keeps its smoke test and its icon. make stops at an app's own `build`,
  `release`, `generate` or `clean` beside it. Each root line that runs that
  Makefile gains `-f Makefile`. What a person notices:
  - **A build that fails or is stopped leaves no app to open,** where the last
    one stayed. The failure says so.
  - **A build, or `make clean`, is refused while the app it would remove is
    running from that folder.** Quit it first. An installed copy is never meant.
  - **The first build starts over:** Xcode's files in `build/` go, once. Copy the
    last release's `*.dSYM` out of `build/Build/Products/Release` first, where that
    is the only copy.
  - **A second build in one checkout waits,** saying so, on a package's terminal
    too, and waits for a smoke test the first one is running as well.
  - **A package refuses an app it didn't build itself** ("Packaging"): one that
    another build took the place of meanwhile, or whose target isn't in
    `RK_PACKAGE_JOBS`.
  - **A release refuses a package or a source from outside the repository,** and
    so does a build signed ahead for one, which leaves `--local` out. A script that
    signs ahead with `--local` takes it out. `APP update --local` allows one still.
- **Every app build checks the app's JavaScript** ("JavaScript in an app"), where
  an app had a checker of its own or none. As it moves, an app:
  - deletes its checker, the target that ran it and the least number of scripts
    it asked for, which nothing replaces;
  - takes `node` out of `RK_TOOLS` and its own tests where nothing else needs it;
  - marks each string the build now names: in a file with a marked script, every
    other `"""` string that is JavaScript;
  - writes each mark as `// js-validate` alone on its line, and puts one named in
    a sentence in backticks: `js validate` and `validate-js` count too;
  - mends what is now read that a checker of its own may not have: each `.js`
    file, but a `.min.js`, in the folder that holds `project.yml` and in what the
    project takes from beside it.

- **An app names what its checks run, and the kit makes the checks** ("Every check
  at once"): every build first, then every test, for 300 seconds at most. As it
  moves, an app:
  - writes two lists for each gate, `RK_BUILDS_check` and `RK_TESTS_check`, and the
    same for `app-check`, and names any other gate in `RK_MORE_GATES`;
  - deletes its own `check`, `app-check` and such a gate's target, or make stops
    and names its line;
  - takes out `RK_FULL_CHECK_UNIT`, `RK_FULL_CHECK_APP` and `RK_FULL_CHECK_INSTALL`,
    which are refused: the install test runs by itself;
  - gives each test that compiles something a target of its own for the build.

  Until it has lists, `make check` is refused. A check over the 300 seconds fails,
  and nothing raises them. So does one where a job is a test run that ran no test,
  as with a `--filter` that matches none ("Builds, then tests on a clock").
  `make full-check` no longer trusts a gate run by itself
  ("A gate's record").
- **A release asks for a full check** ("Releasing"), where it took each gate's own
  record. With none on this same tree, `bin/release` runs `make full-check` itself
  before anything is signed, a dry run too, so it can take as long as that does. An
  app changes nothing in `bin/release`. Its release steps run `make full-check`
  first, to have a failure before anyone is asked to approve, and a test of its own
  that runs `bin/release` in a scratch copy has a full check's records there, the run's
  own too, or a stand-in `vendor/ReleaseKit/bin/full-check`.
- **What was signed is held to the pin again** ("Signing"), each signature's own
  certificate, and a package whose pin changes as it builds isn't signed. An app's test
  that signs with a stand-in `codesign` has it write the pinned certificate to `cert0`
  for `codesign -d --extract-certificates=cert PATH`. The functions of
  `signing-env.sh` and `sign.sh` that this page doesn't name are gone.
- **A renamed repository's former names go in `install.app.sh`** ("The
  installer"), `RK_FORMER_REPOS="example/old-name"`, and the record of a release made
  under one then holds the name of now. An app that was never renamed changes
  nothing. One that was, with releases from before it, adds the line, or those no
  longer install.
- **An archive lists its files, signed** ("The list of an archive's files"): two
  files more at its top, `files.sha256` and `files.sha256.signature`, signed with the
  programs in the one signing. What `RK_INSTALLED_PATHS` names is installed only as
  the list has it, and an installer with a pin reads the manifest only as the list
  has it. What an app does:
  - **every app with a pin** (`RK_CERTIFICATE`, or `RK_RELEASE_SHA1`, in
    `install.app.sh`) **that has released before this names those archives in
    `RK_EARLIER_ARCHIVES`,** in the commit that vendors this release, whether or not
    it sets `RK_INSTALLED_PATHS`. Without that, its `install.sh` installs no release
    until its next one is made, a first install and every `APP update` included, and
    no older one after. `vendor/ReleaseKit/bin/check` fails until it is set, where the
    checkout has the app's release tags;
  - one that stages a link leading out of what it stages, or to nothing, or a name
    with a control character, a `\` or a ` -> ` in it, changes that: `bin/package`
    refuses it;
  - a test of its own that holds the archive's very layout takes the two files in,
    and a stand-in `codesign` gives the real one `--detached SIGNATURE FILE` too, or
    answers for it. One that changes an archive's manifest and installs it with a pin
    lists and signs it again;
  - one whose `rk_binary_version` reads what signing makes reads something else: it is
    asked before the signing now.

  Any other app changes nothing, and a person notices nothing.
- **An assembled `install.sh` always runs under macOS's own bash** ("The
  installer"), where 0.11 ran under whichever was given it. An app whose
  `install.app.sh` uses what only a newer bash has rewrites that, as it already
  failed on a machine with no other. A test of its own that runs `install.sh` with
  functions in place of its tools puts programs first on `PATH` instead, since a
  function doesn't reach the bash that runs it, and one that reads its text finds
  more lines above `rki_fetch=`. To see each command run, `bash -x` has to be given
  the text between `9<<` and its end. An app with its own `install.sh` changes
  nothing.

What it adds, each additive:

- **`jq` and a tool's random password are needed no more** to make an identity or a
  release key for another platform, nor to build with a `--throwaway` one.

- **The check for code Swift miscompiles** ("Code Swift miscompiles"): the
  vendored copy brings the two lint rules, their tests and the two canaries,
  with `make releasekit-sweep` and `make releasekit-canary`. An app with copies
  of its own drops them as it takes these.

### What 0.11.0 breaks

An app moving from 0.10 changes what each of these touches:

- **A release is up to date only with all it installs there and able to run**
  (`RULES.md`, rule 6; "The installer"): an update of an install missing a
  binary, a helper, a bundle, a command's link or an installed path, or
  holding one that can't be run or something else in its place, now installs
  the same release again, where 0.10 said it was up to date and left it. Its
  summary has one line more then, `Repairs:   PATH (missing)`, `(can't be
  run)` or `(something else is there)`. `make install-test`'s check 3 holds
  every app's installer to it, an empty folder where a program belongs
  included, and prints a second line. An app with
  an assembled installer changes nothing but its vendored copy and the
  `install.sh` assembled from it. One that keeps its own `install.sh`
  (`installer=own`) and judges by its record alone now fails that check: it
  looks at what it installs too before it says "up to date". An
  `rk_before_record` that removes something the installer installs would have
  every update install again, so such an app stops shipping the file instead.
- **Every install puts each file where it belongs, or refuses** ("The
  installer"): with a folder in a program's place, 0.10 moved the new file
  into it and said it was installed. An empty one is now replaced, and one
  holding something else, or any folder where a command's link goes, refuses
  the install, nothing changed, naming the folder to move away. An app with
  an assembled installer changes nothing. One that keeps its own
  `install.sh` replaces an empty folder too, or fails check 3.
- **A damaged install record is mended** ("The installer"): 0.10 called an
  install with one cut short, or edited into something else, up to date, and
  failed, `--force` too, over one it couldn't read. `install.sh` now installs
  again, saying `Repairs:   PATH (damaged)` or `(can't be read)`. The app's
  `update` reads its settings from that record, so with none it can read it
  still can't start: it and the doctor now end "install the app again with its
  install.sh, as its update needs that record". Where only those settings are
  damaged, which a plain `install.sh` calls up to date, both say `install.sh
  --force` in its place: the doctor said `ok` in 0.10, and the update only
  what it couldn't read. An app changes nothing, unless a test or a page of
  its own quotes the old lines.
- **The doctor's line for a program that isn't a file, or can't be run, is
  off** ("`releasekit-update --doctor`"), where 0.10 said `ok` for a link to
  the same build and for a helper without its execute permission. An app
  changes nothing.
- **The doctor names the command that mends what an update calls up to
  date** ("`releasekit-update --doctor`"): a program, helper or bundle there
  but changed, or a damaged record, ended "install the app again" in 0.10, and
  the app's `update` then said it was up to date. An app changes nothing,
  unless a test or a page of its own quotes the old ending.
- **The doctor prints `~` for the home folder** ("`releasekit-update
  --doctor`"), where 0.10 printed its full path, the account's name in it. An
  app changes nothing, unless a test of its own looks for a full path in the
  doctor's output: it looks for `~/…` where that path is inside the `HOME`
  the doctor ran with.
- **The doctor says nothing of a bundle's own registration for an app whose
  installer doesn't register bundles** (`RK_LAUNCH_SERVICES` unset or
  `false`; "`releasekit-update --doctor`"), where 0.10 said `off` until macOS
  registered it by itself. `bin/package` records the setting in the manifest
  (`launch_services`), which the doctor reads from the install record. An app
  that turned it on only to quiet the doctor turns it off again.
  One that keeps its own `install.sh` changes nothing, and is still held to
  being registered unless it sets `RK_LAUNCH_SERVICES=false` where
  `bin/package` sees it. A field of the app's own by that name is refused.
- **Every app's `doctor` takes `--json`** ("The doctor as JSON"), which
  ReleaseKit's forwarder makes from the lines both parts print, and `make
  forwarder-test`'s check 10, given `--doctor` (or `--doctor-command`), holds
  it to it. An app with a doctor passes `--json` on with the words it gives
  the forwarder, names it in its help, and prints each check of its own, at
  least one, in the line form (`ok`, `info`, `warn` or `off`, spaces, then
  the text; no columns, and nothing else ahead of the first). One whose
  doctor made a JSON of its own drops it, and what reads that reads the
  kit's instead. A bash program also calls
  `rk_doctor_forward_all "$0" OWN_CHECKS "$@"` in place of
  `rk_doctor_forward` and the lines after it. One in another language
  changes nothing else: its `ENTRY STATUS` is as it was. An app with no
  doctor changes nothing: `APP update --doctor --json` comes with the
  vendored copy.
- **`releasekit-update` is built with a short list of variables**, and an
  app's own builds are to be too ("What a build is given"): Xcode and SwiftPM
  save the environment they are given in their build folders, credentials
  included. An app puts `$(RK_CLEAN_ENV)` in front of every `xcodebuild`,
  `swift build`, `swift test` and `swift run` in its Makefile, after
  `$(GH_GIT)`, and `vendor/ReleaseKit/bin/clean-env` in front of one in a
  script. A test of its own whose stand-in `swift` or `xcodebuild` reads
  variables names them in `RK_CLEAN_KEEP`, or the stand-in finds them unset.
  So does a spec that `swift test` runs, and one that skips without its
  variable then skips, passing: the variable is named there too, or goes
  after the wrapper, `$(RK_CLEAN_ENV) NAME=VALUE swift test`. A `gh` signed
  in only by a token in a variable fetches nothing for such a build: sign it
  in with `gh auth login`. A build folder from before the move keeps what it
  saved until it is deleted.
- **`vendor/ReleaseKit/bin/check`, and so the app's `make check`, fails on a
  line of the app's own that starts a build without `clean-env`** ("What a
  build is given"), naming each: `App/Makefile:12: xcodebuild starts with no
  clean-env in front, …`. `bin/vendor` names the same lines as it vendors the
  release, and still vendors it. An app puts `$(RK_CLEAN_ENV)` (or the path the
  line gives) right in front of the tool, or in front of what a variable holds
  where it is set. `$(RK_CLEAN_ENV)` in a Makefile that neither includes
  `releasekit.mk` nor sets it is empty, so its line fails too. A line that must
  go without says why, at its end or in a comment right above:
  `# RK_NO_CLEAN_ENV: REASON`.
- **Signing hands `security` its passwords on standard input** ("Signing"),
  so four of its commands now arrive as one line to `security -i`, where 0.10
  gave them as arguments: `create-keychain`, `unlock-keychain`, `import` and
  `set-key-partition-list`. An app changes nothing in how it signs, unless its
  identity's password holds a line break or is longer than about 3,500
  characters, which now refuses the signing before a keychain is made. A test
  of its own that signs through a stand-in `security` teaches it to read them,
  as its first line, or the stand-in refuses `-i` and the test fails:
  `if [ "$1" = -i ]; then IFS= read -r line; eval "set -- $line"; fi`, which
  is enough for a made-up password with no `$` or backquote in it. A stand-in
  `op` that answers `bin/signing-identity create` answers `item template get
  Password` too, and reads the new item from its standard input.
- **A shell trace (`bash -x`) stops where a script first holds a password**
  ("A signing key for a script of the app's own"), saying "Shell tracing is
  off from here: what follows holds a password.", where 0.10 printed the
  password in the trace. `rk_signing_obtain` and `rk_signing_at_machine` leave
  it off in the script that calls them, too. An app changes nothing, unless a
  script of its own holds a password before those calls or without them (from
  an `op read` of its own, or `rk_op_ask`): it runs `set +x` itself first.
- **Words that name the app only as an owner approve no release** ("Words
  that name the app"): 0.10 took "release Sample-Tool's diff fix" for words
  naming `sample-tool`. "Approve Sample-Tool's release" and "Sample-Tool's
  ready, ship it" are refused with it, and so is a question worded that way,
  answered. An app changes nothing, unless a question it asks, or a test of
  its own, names the app only so: it names it of its own too, "Do you approve
  releasing Sample-Tool?"
- **A release's description says how to update** ("Releasing"), for every app
  that ships `releasekit-update`: "Later updates: `example-tool update`.",
  after the app's own `rk_description_preamble` and before the notes, with the
  command the app's update already goes by (`RK_UPDATE_COMMAND`). In 0.10 an
  app that wanted it printed it itself. An app whose `rk_description_preamble`
  says how to update, in these words or its own, drops that line as it moves,
  and the whole hook where it printed nothing else. Until it does, the
  description says it twice, and nothing is refused. Any other app changes
  nothing, unless a test of its own holds the whole description: it adds the
  line.
- **A release whose checkout changes while it is being built is refused**
  ("Packaging"), naming the commit it moved to and each file: 0.10 read both
  once, before the build, so an edit or a commit made during it shipped marked
  clean. A `--local` package is marked as built with uncommitted changes
  instead. An app changes nothing, unless its own build, gates, package jobs or
  `rk_after_build` write into the checkout: what they write is ignored by git,
  or the same bytes as what is committed, or no release of it goes on. A new
  file git doesn't ignore counts whatever the person's git settings show, for
  a gate's record too ("A gate's record"), where 0.10 missed one under
  `status.showUntrackedFiles=no`.
- **A program ships without the folders it was built in** ("Packaging"): 0.10
  shipped the app's folder and the account's home wherever a compiler or the
  linker had written them, and that account as each file's owner. A program's
  message that names its source now shows underscores where the folder was. The
  build itself is left as it was, for a debugger. An app changes nothing to get
  it, unless a program of its own opens a file by the path it was built at,
  which only the machine that built it had, or a test of its own looks for such
  a path in what `bin/package` wrote.
- **A release's archive is checked for private details, and every release needs
  `rg`** ("Private details"), an app without a check of its own included: one
  that holds a listed word, a home folder, a named owner or an extra record is
  refused before the tag, a dry run's too. An app changes nothing in its scripts
  to get it. Install `rg` where releases are made (`brew install ripgrep`): a
  release without it is refused before any gate runs. An app that lists private
  words has each list there too, at the path its half names, or its release is
  refused, whatever `RK_NO_PRIVATE_LIST` says. So a release 0.10 let through can
  now be stopped by a word only the build writes; by a home folder in a file
  that is no program, which `bin/package` leaves alone, or in a library built
  elsewhere, which the app's half can allow; and by a listed word of three or
  four letters that turns up in a program by chance, which goes in a list of
  patterns, asking for text before it. Link `rg` into the `PATH` of a release
  test of the app's own that holds only stand-ins. Such a test that packs an
  archive again gives `tar` the owner `bin/package` does: `--uid 0 --gid 0
  --uname root --gname wheel --no-xattrs --no-fflags`.

What it adds, each additive:

- **An app's builds run through `RK_PACKAGE_JOBS`** ("Packaging"), which 0.10
  kept for a build `rk_after_build` runs: a make target for each program and
  bundle, side by side with the gates and `releasekit-update`, one failing
  stopping the rest and named once with its log. An app that starts a runner
  of its own in `rk_build` names its builds there, a phony target for every
  path it ships, and has `rk_build` only print their paths, dropping its
  `rk_job`, its `rk_side_by_side` and any look of its own at what they made;
  until it does, it packages as before. A job's log is
  `$RK_LOG_DIR/jobs/TARGET.log`, where that runner wrote
  `$RK_LOG_DIR/NAME.log`, so an `rk_after_build` that reads one reads the new
  path. The line naming the jobs is now `==> Building: make TARGET, make
  TARGET`, where it was `==> Running beside the build: …`, so a test of the
  app's own that looks for the old words looks for these. A test of its own
  that a failed build packages nothing starts over an earlier build's files:
  from a clean tree, it can't show that old ones stay out.
- **An app's other launch agents are restarted and said by their own name
  and command** (`RK_EXTRA_LAUNCH_AGENTS`, "The installer"). An app that
  sets only `RK_LAUNCH_AGENT`, `RK_LAUNCH_AGENT_BINARY` and
  `RK_RESTART_COMMAND` gets the closing lines it did, word for word. One
  that left `RK_RESTART_COMMAND` unset because a helper's launch agent needed
  a command of its own may set both now.
- **A Crystal app's specs run as several processes side by side through
  the kit's `bin/spec-split`,** vendored with the rest ("Splitting a Crystal
  app's specs"): built beside the app's own build, dealt by their past times,
  each process in a short `TMPDIR` of its own, the run failing unless every
  listed example ran exactly once. An app with a splitter of its own moves
  onto it and drops its copy, its specs reading the run's shared folder as
  `RK_SPEC_SHARED_DIR`; an app that runs none, or has no Crystal, changes
  nothing.
- **One check for private details, in every app** ("Private details"): an app
  with one of its own writes `scripts/check-disclosure.app.sh` with its kinds,
  what is fine and its lists, vendors, and drops its copy. It takes the variable
  for a machine with no list, and those naming its lists, out of
  `RK_GATE_VARIABLES`: the release runs the check itself with neither. A test
  that gives it an empty list puts a made-up word in. In a commit's or a tag's
  message, a listed name of two words is found with two spaces, a tab or a
  line's end between them too. An app without that file changes nothing.
- **An app's check of its build looks for saved credentials,**
  `vendor/ReleaseKit/test/saved-env` ("What a build is given").

### What 0.10.0 breaks

An app moving from 0.9 changes what each of these touches:

- **`rk_op_hook` is gone from what a key source may call** ("The 1Password
  wait, for a key source"). It has run nothing since 0.7.0 took away the one
  app hook it ran, `rk_fetch_failed`. A key source that still calls it, or
  guards on it, defines nothing in an app on 0.10.0, so it loads as `old`:
  the app says "Signing at this machine: the key source at FILE doesn't
  define what APP's signing needs; install it again", and the key comes from
  1Password at this machine, as with no key source. Nothing is refused and
  nothing goes unsigned. A key source drops its calls and the name from its
  guard, and its new file is installed before the apps that load it move to
  0.10.0, or they sign at this machine until it is. An app's own code
  changes nothing unless it calls the hook itself, and a key source's own
  check that reads `scripts/key-source-api.sh` finds the name gone from
  `RK_KEY_SOURCE_API_CALLS`.
- **A gate's record is trusted by the clean tree, not the commit** ("A
  gate's record"), so a commit amended or rebased without changing a file
  runs none of the gates its first commit passed. A gate whose result reads
  more than the tree (commit subjects, tags, `git describe`, `git log`) is
  named in the Makefile's new `RK_GATE_BY_COMMIT`, or its record vouches for
  a commit it never ran on; with none, the app changes nothing. Records an
  older kit wrote are never read, so each gate runs once after the move.
  What a record spared is said `==> Passed before, on this same tree (commit
  COMMIT), so not run again: TARGETS`, a line for each commit, in place of
  `Already passed on this commit`, so a test of the app's own that looks for
  the old words looks for these.
- **A landing script's line for the gates a record spared it is the kit's,
  `rk_gate_say_land_trusted`** ("A gate's record"). An app whose landing
  script says `land: already passed on this same tree (ReleaseKit's record),
  so not run again: …` itself drops its copy of the line, sources
  `vendor/ReleaseKit/scripts/gates.sh` and calls the kit's with the targets
  it trusted. An app without one changes nothing.
- **The "bash can't be started" line moved out of `scripts/update-forward.sh`'s
  `printf`, into `scripts/update-forward-no-bash.txt`** ("A program in
  another language"), a printf format that `rk_update_forward_no_bash_line`
  now reads; the words don't change. A program that reads the line out of
  `update-forward.sh` when it is built (a macro that searches the file for
  it, say), or that copies it, finds it gone from there: its build stops, or
  it keeps a copy that goes stale. It embeds the new file instead, as that
  section's examples do: Crystal, `RK_NO_BASH =
  {{ read_file("#{__DIR__}/../vendor/ReleaseKit/scripts/update-forward-no-bash.txt") }}`
  and `STDERR.print(RK_NO_BASH % "Example Tool")`, `print` and never `puts`,
  as the file ends in its newline; Swift, the file written into a source of
  its own as a raw string literal, said with
  `rkNoBash.replacingOccurrences(of: "%s", with: "Example Tool")`. A bash
  app changes nothing but its vendored copy.
- **A build that needs Xcode's components depends on the kit's check,
  `make releasekit-xcode-components`** ("In every app"), which runs the new
  `bin/package --xcode-components` in the preflight's words and asks
  `xcodebuild` once an Xcode. An app whose build keeps a check of its own in
  front of it (its own `xcodebuild -showComponent`, stamp and words) drops
  it, and its build target depends on the kit's (`build:
  releasekit-xcode-components`). An app that sets no `RK_XCODE_COMPONENTS`
  changes nothing.

### What 0.9.0 breaks

An app moving from 0.8 changes what each of these touches:

- **An app's `update` asks the helper `--start-check` before it runs it,
  and a helper that passes for a program but that the system won't start
  is one that can't be run** ("The app's `update` forwards to it"): built
  for another architecture, or a Mach-O magic number with no Mach-O behind
  it, the update says ReleaseKit's second line and exits 1, never the
  system's or bash's words. Before, bash said why itself and exited 126, or
  ran a file with no NUL byte as a script of its own, exiting 0 as if it had
  updated. `make forwarder-test`'s check 5 puts both beside the program, so
  a forwarder of the app's own that only checks the first bytes now fails
  it, and moves onto ReleaseKit's, `/bin/bash -c TEXT releasekit-forward
  update APP PROGRAM WORDS` (below: no app keeps a copy). A bash app on
  `rk_update_forward`, and a program already on `releasekit-forward`,
  changes nothing but its vendored copy. A stand-in
  helper in an app's own tests answers `--start-check` alone with
  `releasekit-update starts`, exit 0, or the update takes it for one that
  can't be run.
- **Every release installs its own signed archive in a throwaway home before
  the tag** ("Releasing"): once the archive is verified and `rk_verify` has
  run, a dry run's and a reused archive's too, `bin/release` runs the app's
  `make install-test` handed that archive (`RK_INSTALL_TEST_ARCHIVE`), which
  packages nothing, and a failure stops the release before anything is
  tagged or published, its log shown. It adds the installs alone, about 7 s
  for ReleaseKit's sample app. A release whose Makefile has no
  `install-test` target is refused before anything is signed, so every app
  includes `releasekit.mk` ("In every app") and sets `RK_INSTALL_TEST_ARGS`.
  An app that ran `install-test` as a release gate of its own drops it from
  `RK_RELEASE_GATES`, where it built the app a second time beside the other
  gates. An installer that pins its certificate needs nothing new: the
  archive carries the real signature, which `--certificate` and
  `--authority` show as it is. A spec of the app's own that runs a real
  `bin/release` with a stand-in `codesign` gives `RK_INSTALL_TEST_ARGS` a
  `--certificate` the stand-in's pin matches, or its install fails.
- **A new optional setting, `RK_PACKAGE_JOBS`,** names make targets
  `bin/package` runs beside the build every time, which no gate's record
  spares ("Packaging"): a build that `rk_after_build` then runs, a smoke
  test's say, moves there from a package gate, where a record of `make
  check` skipped it and left the step nothing to run. `make install-test`
  now trusts the real home's record for its commit, so a package gate `make
  check` covers isn't run again there. An app with neither changes nothing.
- **An app's doctor says a line of its own for a helper there that can't be
  run** ("The app's `doctor`, when it has one"): `Error: FOLDER/releasekit-update
  is there but can't be run, so this copy of APP can't check its install;
  install APP again.`, where 0.8.0's `rk_doctor_forward` and
  `releasekit-forward doctor` said there was none. It asks `--start-check`
  first too. `make forwarder-test`'s check 8, given `--doctor`, holds each
  of check 5's four to it, so a doctor of the app's own that says the missing
  helper's line, or the update's, for one now fails it; a doctor on
  `rk_doctor_forward` or `releasekit-forward doctor` changes nothing.
- **`APP update --doctor` says the doctor's lines, never the update's**
  ("Two ways reach ReleaseKit's doctor"): with no helper beside the program,
  `Error: there's no releasekit-update in FOLDER, so this copy of APP can't
  check its install; run the installed copy's doctor, or install APP
  again.`, and with one that can't be run, `Error:
  FOLDER/releasekit-update is there but can't be run, so this copy of APP
  can't check its install; install APP again.`, each exit 1 as before, where
  0.8.0 said the update's two ("… can't update itself; …"). `make
  forwarder-test`'s check 5 runs `update --doctor` with each of its five, so
  a forwarder of the app's own that says the update's lines alone now
  fails it, and moves onto ReleaseKit's (below). A bash app on
  `rk_update_forward`, and a program on `releasekit-forward update`,
  changes nothing but its vendored copy; a test of the app's own that held `update --doctor` to the update's
  line now wants the doctor's.
- **`local_sign` defaults to `op`, for every app, bundle or not**
  ("Choices"): a `--local` build without `--sign`, `APP update --local`
  included, is signed with the release identity, through `op` or a key
  source, or refused before it builds when there is neither, never signed ad
  hoc. An app's installer that holds the archive to its pin refuses an ad
  hoc archive anyway, so the fallback only put the refusal off until the
  install. Every app drops its `local_sign=op` line, which now says what the
  default does. An app that wants the ad hoc fallback on a machine with
  neither `op` nor a key source sets `local_sign=auto`; a spec of the app's
  own that ran `bin/package --local` without `--sign` on such a machine, and
  wanted it signed ad hoc, passes `--sign adhoc` as `make install-test` does,
  or sets that line.
- **A new optional hook, `rk_after_update STATUS`,** runs the app's own step
  once, just before the update exits: once the helper has ended, however it
  ended, given its status, and when none started (none beside the program,
  or one that can't be run), given the word `not-started`, after
  ReleaseKit's line, the update still exiting 1 ("Hooks"). An app that lets
  go of something after its update (a mark that an install is under way,
  say) moves it there, so nothing it held outlives an update that never
  started: a program that execs bash for `releasekit-forward update` never
  gets control back, so its step goes in the text it gives bash, ahead of
  the file's ("A program in another language"), and a bash app defines it
  before `rk_update_forward`, or keeps an `EXIT` trap, which lets go at the
  same moments. A step that reads `STATUS` as a number first checks for
  `not-started`. The app names the file it removes in
  `RK_FORWARDER_TEST_ARGS`, `--after-removes PATH`, and `make
  forwarder-test`'s new check 9 holds the step to it, wanting the file gone
  once the update has ended whether a helper started or not, so a forwarder
  of the app's own that keeps it when none started fails it. An app with no
  such step changes nothing.
- **A program that runs ReleaseKit's forwarder through `/bin/bash` says the
  kit's line when bash itself can't be started** ("A program in another
  language"): `Error: /bin/bash can't be started, so this copy of APP can't
  update itself or check its install.`, exit 1, for its update's exec and
  its doctor's alike, where 0.8.0 gave it no words and it said its
  own, or nothing. A bash app changes nothing.
- **A stand-in helper in an app's own tests that does its work on any
  words still passes the start check, by doing that work during it**
  ("The app's `update` forwards to it"): the update runs it once with
  `--start-check` alone before the run with the update's words, and a
  stand-in that says `releasekit-update starts` and exits 0 whatever it is
  given, then logs, writes or installs as it would for an update, is taken
  for one that starts, having done that work once already, so a test of
  the app's own that counts its runs or reads what it did sees the check's
  run as well. A stand-in answers `--start-check` given alone with exactly
  `releasekit-update starts`, exit 0, and does nothing else; only other
  words get its work.
- **The forwarder and packaging take the same six Mach-O magic numbers,**
  read in the file's byte order: `cffaedfe`, `cefaedfe`, `feedfacf`,
  `feedface`, `cafebabe` and `cafebabf`. The forwarder now takes a thin
  big-endian Mach-O (`feedfacf`, `feedface`), where 0.8.0 said its second
  line for one; packaging's `rk_is_macho`, and so signing and the release's
  verification, now takes a universal file with 64-bit offsets
  (`cafebabf`), and no longer a byte-swapped universal header (`bebafeca`),
  which never occurs on disk. An app on ReleaseKit's forwarder changes
  nothing but its vendored copy.
- **Every core reads `install.app.sh`'s shared names from the app it is
  vendored into, `RK_ROOT` or not**
  ("Set once, in `install.app.sh`"): `signing-env.sh`, `device-push.sh`,
  `keystore-core.sh` and `keystore-new.sh` as well as `bin/package`,
  `bin/release` and `bin/signing-identity`, where 0.8.0 read them only
  under an `RK_ROOT` the script set. A script of the app's own that sets one
  of them to other words than `install.app.sh`'s is now refused, exit 2,
  as the cores refuse it; one that left a name to `install.app.sh`, a push
  script's display name say, now gets it. A test of the app's own that
  sources a vendored core with stand-in names (`RK_IDENTITY`, say) sets its
  own `RK_ROOT` to a temporary root, so the app's `install.app.sh` isn't
  read against them; an app drops any line that sourced `install.app.sh`
  into its own settings to reach the names.
- **Signing finds the certificate pin, and a relative entitlements plist,
  under the app's root, from any folder** ("Signing"): `RK_CERTIFICATE` is
  read from the `install.app.sh` of the app the vendored copy sits in, and
  the certificate and each `RK_ENTITLEMENTS` plist are found under that
  root, never the working directory, where 0.8.0 read the pin only under an
  `RK_ROOT` the script set and found both files from wherever it ran. A
  script of the app's own that signs, run from another folder, now signs
  with the pin; one that set the certificate in its own settings to another
  file than `install.app.sh`'s is refused, exit 2, as before; one that
  counted on a path being read from the folder it ran in names it from the
  app's root, or sets `RK_ROOT`, which still wins.
- **A vendored `sign.sh` run with no `RK_ROOT` reads the app's
  `releasekit.conf`,** from the same root: it signs, and verifies, with the
  hardened runtime `hardened_runtime` asks for, where it signed with none
  before, and refuses a line it doesn't know, naming it, exit 2, as every
  core refuses one. A script of the app's own that signs this way changes
  nothing once its `releasekit.conf` says what it means; a test of the app's
  own that signs with stand-in choices sets an `RK_ROOT` of its own.
- **ReleaseKit's forwarder waits out a lone `TERM`, as 0.8.0's did** ("The
  app's `update` forwards to it"): sent to the forwarder alone, not its
  process group, it reaches neither the helper nor its installer, so the
  helper runs on to its end and the update exits with the helper's status.
  An app whose own forwarder passed a lone `TERM` on to its helper and
  exited 143, with a spec of its own holding it to that, changes that spec
  when it moves onto `rk_update_forward` or `releasekit-forward update`: it
  sends the `TERM` to the process group, `kill -s TERM -- -PGID`, and
  expects 143 once the helper has ended, or sends it to the forwarder alone
  and expects the helper's status. `make forwarder-test`'s check 4 now sends
  a `SIGINT` and a `SIGTERM` to the program alone, so a forwarder of the
  app's own that passes either on to its helper fails it, and moves onto
  ReleaseKit's (below). An app on ReleaseKit's forwarder with no such spec
  changes nothing.
- **An app's doctor waits out a signal sent to it alone, as its update does,
  and exits with the helper's status** ("The app's `doctor`, when it has
  one"): it hands to the helper through ReleaseKit's forwarder, waiting out
  `SIGINT`, `SIGQUIT`, `SIGHUP` and `SIGTERM` while the helper runs, then
  adds its own checks, and exits with the helper's status when that isn't
  0, else 1 when one of its own is off, else 0. In 0.8.0 `rk_doctor_forward`
  waited out nothing, and the README gave a program running
  `releasekit-forward doctor` no traps, so a lone Ctrl-C or `TERM` ended the
  doctor at once and left the helper running with nothing waiting for it.
  `make forwarder-test`'s check 4, given `--doctor` (or `--doctor-command`),
  now sends its lone `SIGINT` and `SIGTERM` to the doctor too, so a doctor
  that doesn't forward that way fails it: a program in another language
  execs `/bin/bash -c TEXT releasekit-forward doctor --own-checks ENTRY APP
  PROGRAM WORDS` and traps nothing, its own checks moving to `PROGRAM ENTRY
  STATUS`, which bash execs once the helper has ended, given its status ("A
  program in another language"); a doctor that turned the helper's status
  into 1 exits with it; and a doctor of the app's own that passes a lone
  signal on, ends before the helper, or execs it moves onto the kit's
  forwarder. The form changed again before 0.9.0 was tagged: a program that
  runs `releasekit-forward doctor` as its child with the four trapped around
  it, as this README gave it for a while, passes check 4 but now fails check
  6, the helper bash's child rather than the program's, so it drops its traps
  and the child and execs as above. A bash app on `rk_doctor_forward`
  changes nothing but its vendored copy, and, where an off check of its own
  sets the status to 1
  whatever the helper's was (0.8.0's `own_checks || status=1`), keeps a
  status of the helper's that isn't 0 instead (`if ! own_checks && [
  "$status" = 0 ]; then status=1; fi`). An app with no doctor changes
  nothing.
- **An app's `update` hands over only through ReleaseKit's forwarder, never
  a copy of it or of its lines** (`RULES.md`, rule 13; "A program in
  another language"), as its doctor does: where 0.8.0 let a program in
  another language copy the update's two lines and the start check in place
  of running the kit's forwarder, it now execs `/bin/bash -c TEXT
  releasekit-forward update APP PROGRAM WORDS`, `TEXT` the vendored
  `update-forward.sh` embedded when it is built, exactly as the README gives
  it. An app with its own copy of the lines or of the forwarder, in any
  language, drops it and runs the kit's: a bash program
  `rk_update_forward`, any other that exec. What it held around the update
  it lets go of in an `rk_after_update` in `TEXT`. `make forwarder-test`
  now fails a copy (below). A bash app on `rk_update_forward`, and a
  program already on `releasekit-forward update`, changes nothing.
- **A forwarder of the app's own, in any language, now fails `make
  forwarder-test`** ("The forwarder test"): ReleaseKit's forwarder names its
  release to the helper on every run, and the test's stand-in requires it,
  so a copy that keeps every check, or the kit's forwarder embedded from
  another release (a copy of the text kept in the app's own tree), fails
  check 1, and given `--doctor` a doctor's fails check 6, each saying the
  program's update or doctor doesn't hand over through this release's
  forwarder. The app drops its copy and runs the kit's, as above, embedding
  the vendored file each time it builds. A bash app on `rk_update_forward`
  and `rk_doctor_forward`, and a program that embeds the vendored file for
  `releasekit-forward`, changes nothing.
- **`RK_APPROVAL_NAMES` defaults to `RK_DISPLAY_NAME` and `RK_TOOL`, in
  that order, a name the two share counted once** ("Words that name the
  app"), where 0.8.0's default was `RK_TOOL` alone: words naming the app by
  its display name now approve its release without the setting, and
  without it the refusals name the display name, the first. An app whose
  `RK_APPROVAL_NAMES` lists only those two names drops the line. An app
  that relies on its display name not counting, one shared with another app,
  say, sets `RK_APPROVAL_NAMES` to the names that count, `RK_TOOL` alone
  among them.
- **A release nothing approves asks for `yes` at the terminal** ("Who may
  release"): with no `rk_approve` of the app's own and no approval source
  (`RK_APPROVAL_SOURCE_PATH` unset), a real release goes on only once the
  person running it types `yes` at the terminal it runs in, and is refused,
  exit 1, with no terminal to type at and in an agent's shell, `yes` typed
  or not, where 0.8.0 released with no check at all. A dry run goes on as
  before. A person releasing at their own terminal types `yes`; a script of
  the app's own that ran a real release with no approval check gives it a
  terminal, or the app an approval check; a test of the app's own that ran
  one with a stand-in `gh` defines a stand-in `rk_approve`. An app with an
  approval check, its own or a source's, changes nothing.
- **An app's `update` and `doctor` start the helper with `SIGPIPE` at its
  default** ("The app's `update` forwards to it"), and `make
  forwarder-test`'s checks 2 and 6 hold them to it. A program whose runtime
  ignores `SIGPIPE` as it starts, Crystal's, handed that on to bash, the
  helper and its installer, so they erred writing to a closed pipe where
  they would end; it now fails those checks until it sets `SIGPIPE` back
  just before it execs bash, for its update and its doctor alike
  (`Signal::PIPE.reset`, "A program in another language"). bash can't do it
  for the program. A bash app, and a program that
  leaves `SIGPIPE` alone, changes nothing.
- **`bin/package` aims every build at `RK_MIN_MACOS`** ("Every build aims at
  `RK_MIN_MACOS`"): it exports `MACOSX_DEPLOYMENT_TARGET` as
  `RK_MIN_MACOS.0`, replacing any value the environment held, for its hooks,
  gates, jobs and build, so a program whose build names no macOS of its own
  is built for the oldest the app runs on, where 0.8.0 built it for the
  machine that built it and, with `RK_ARCHS` set, refused it on a newer one.
  An app drops its own pin for what `bin/package` builds, or keeps it as
  `?=` for builds outside it. An app whose Makefile sets the target with `=`
  keeps its own value, since a Makefile's `=` beats the environment, and
  changes nothing until it makes that `?=`.
- **A test's update never replaces the installed app**
  ("`releasekit-update`, every app's `update`"): with `HOME` this account's
  own, `releasekit-update` refuses an update, exit 1, before anything is
  fetched or run, when `RK_SANDBOX` is set, or when it isn't the installed
  copy's (a test's copy of a build, with a record of its own beside it)
  while the app is installed in that home. Before, a spec that ran its
  build's update with the real `HOME` and no stand-in `gh` or `curl` on
  `PATH` replaced the installed app with the latest release. A test of the
  app's own that ran an update from a copy with the real `HOME`, against a
  stand-in `gh` or `curl`, now gets the line, and gives the run a sandboxed
  `HOME` (`rk_sandbox_home`, or a scratch folder of its own). A person's or
  an agent's `APP update` runs the installed copy and changes nothing.
- **`RK_OP_ENDED` can now be `noaccount` or `noitem`** ("The 1Password wait,
  for a script of the app's own"); a key source that reads it by name treats
  any value it doesn't know as an error.
- **`bin/package` and `bin/release` ask whether the checks would run as
  their Makefile says every time, a trusted record or not** ("A gate's
  record"): one of `RK_GATE_VARIABLES` set in the environment, or a make
  option in `MAKEFLAGS`, is refused before anything builds even when every
  gate's record is trusted or there is no gate to run, where 0.8.0 asked
  only when a gate was left to run, so `rk_build`'s own make could read the
  variable, build into another folder, and leave packaging an older build
  to sign under this commit's manifest. A run
  that set one of them, `APP update --local` from a shell that exports it
  say, unsets it first. An app changes nothing.
- **A test's sandbox no longer hands on this machine's installed key and
  approval sources** ("Signing"): `rk_sandbox_home` unsets
  `RK_KEY_SOURCE_PATH` and `RK_APPROVAL_SOURCE_PATH`, so a signing an app's
  own test runs after it never loads the key source a shell profile exports,
  another app's installed file, which could send a real signing request: it
  loads only what the app's settings name, its default path under the
  sandboxed `HOME` say, as on a machine with no profile setting.
  `bin/install-test` takes the same sandbox. A test that set either path
  before `rk_sandbox_home`, to a stand-in of its own or a file that isn't
  there, now loses it, and sets it after the call instead; one that unset
  them after the call may drop that line. `wiring-check --sandbox` still
  reads the two paths its caller set. An app whose tests set neither path
  changes nothing.

### What 0.8.0 breaks

An app moving from 0.7 changes what each of these touches:

- **An app whose gates read a variable the environment could set names it,
  once, in `RK_GATE_VARIABLES`,** a Makefile variable beside
  `RK_INSTALL_TEST_ARGS` (`RK_GATE_VARIABLES = TOOLS SPEC_FILTER`). A gate
  run with one of them set in its environment, empty included, records
  nothing, saying so in one line, and its release runs it again ("A gate's
  record"). Name each variable a gate, or a script it runs, reads from the
  environment that changes what is checked or built, one the Makefile sets
  with `?=` included, and no other ("In every app"); one the Makefile sets
  with `=`, `:=` or `override` needs no naming, since the environment can't
  change it. An app that names none records as 0.7.0 did, guarded against
  make's own options and command-line variables alone, since the kit can't
  know what its Makefile reads.
- **`bin/release` and `bin/package` refuse to run a gate that wouldn't run
  as its Makefile says,** for the reasons a gate's last line refuses to
  record one: one of `RK_GATE_VARIABLES` set in the environment, or
  `MAKEFLAGS` telling make to ignore failures, take targets as up to date,
  read another makefile, let the environment override the Makefile or not
  run its commands. They refuse before any gate runs, in one line saying
  what to unset ("the checks wouldn't run as their Makefile says: TOOLS is
  set in the environment. Unset TOOLS, then release again."), a dry run
  included, so neither a release nor a package goes on as if a narrowed
  gate had passed. A gate whose record holds isn't run, so nothing is
  refused for it; a release or package with no gate left to run goes on.
  Before, an app on 0.7.0 ran its gates as the environment said. They ask
  make through `releasekit.mk`'s new `releasekit-gate-why` target, so an
  app's Makefile keeps no target of that name.
- **A new optional hook, `rk_after_build ARTIFACT...`,** runs a step of the
  app's own once the build, `releasekit-update` and the gates have all
  ended, before anything is signed ("Packaging"): a smoke run that wants the
  machine to itself, or needs the built helper (`RK_UPDATE_BUILT`), moves
  there from the end of `rk_build`, where it ran beside the other jobs and
  couldn't wait for the helper. An app that defines none changes nothing.
- **A run of `rk_side_by_side` nested inside a job (an `rk_job` of the app's
  own inside `rk_build`, say) leaves the job's job control off,** as the job
  had it, whether the outer run is a core's, `bin/side-by-side`'s or the
  app's own. Before, it left it on, so whatever the job ran after the nested
  run went in a process group of its own, and the outer run's stop, a
  failure's or an interrupt's, left it running. Nothing for an app to
  change; a job that works around it can drop the workaround.
- **The app's own last line after an install moves to a new optional hook,
  `rk_next_step`,** which the assembled installer runs after its closing
  lines ("Restarted APP …", "… restart APP now …", "Open APP with: …"), with
  `RK_RESTART_NEEDED` saying whether one said to restart the app now
  ("The installer"). A next step printed from `rk_after_install` still reads
  before them, where a line like "there's nothing more to do" contradicts a
  restart line that follows; an app moves it, in every app the same.
- **A gate's record holds `make` as it holds each of `RK_TOOLS`,** whether
  the app lists it or not, since the kit runs every gate with it, so a
  `make` changed since a record was written no longer lets it be trusted
  ("A gate's record"). A record written on 0.7.0 by an app whose `RK_TOOLS`
  lacks `make` holds another toolchain, so its gate runs again once, and is
  recorded anew. An app may drop `make` from `RK_TOOLS`.
- **Every name an assembled installer shares is read from `install.app.sh`,
  all ten, by every script that needs one** ("Settings and hooks", "Set once,
  in `install.app.sh`"): `RK_TOOL`, `RK_DISPLAY_NAME`, `RK_REPO`, `RK_ASSET`,
  `RK_IDENTITY`, `RK_MIN_MACOS`, `RK_ARCHS`, `RK_BINARIES`, `RK_HELPERS` and
  `RK_PRIVACY_GRANTS`, where 0.7.0 read only the architectures, the
  floor, the helpers and the grants there. `bin/release`, `bin/signing-identity` and
  `signing-env.sh` read them too. Set in the app's own settings to other
  words than `install.app.sh`'s, one is refused, exit 2; the same words still
  pass. An app drops its second copy of each, and any line that sources
  `install.app.sh` into its settings to reach them. An app that set
  `RK_PRIVACY_GRANTS` empty where `bin/package` sees it, beside an
  `install.app.sh` that names a grant, now records the grant.
- **`APP update --local` takes a checkout only when its `install.sh` names
  the app's repository and archive,** each as a word of its own, beside its
  markers ("ReleaseUpdate"): another app's checkout, which holds the same
  `bin/package` and `install.sh`, is refused in one line before it is
  packaged, where before it was built and then refused for its archive's
  name. An assembled `install.sh` always names both, so an app changes
  nothing, and may drop the marker of its own it added to
  `RK_UPDATE_MARKERS` for that (or keep it, which still holds); an app with
  its own `install.sh` makes sure it names both.
- **A new optional name in `install.app.sh`, `RK_RETIRED_PATHS`,** removes
  the paths under `RK_ROOT_DIR` an older install left and this one no longer
  installs, before `rk_before_record` ("The installer"). An app that removes
  such a file in a hook of its own moves it there and drops the hook's
  removal (its `make install-test` keeps naming it with `--retired`); an app
  that names none changes nothing.
- **An app's `update` waits out SIGHUP and SIGTERM too, beside SIGINT and
  SIGQUIT** (`RULES.md`, rule 13): a hang-up or a `TERM` to its process
  group ends it only once the helper has, with 128 + N, and `make
  forwarder-test`'s check 4 sends each of the four to the whole group, so
  an `update` that waits out only SIGINT and SIGQUIT now fails it. A bash
  app on `rk_update_forward` changes nothing; a program with a forwarder of
  its own adds the two signals to those it ignores around the wait (and
  gives the helper their defaults), or drops it for ReleaseKit's own,
  `/bin/bash -c TEXT releasekit-forward update APP PROGRAM WORDS`, the
  vendored `update-forward.sh` embedded when it is built ("A program in
  another language"), which waits out all four for it.
- **An app whose update and doctor are flags** (`example-tool --update`,
  `example-tool --doctor`) sets `RK_UPDATE_COMMAND` to its update, and
  `make forwarder-test` takes both with `--update-command` and
  `--doctor-command`, so it is held to rule 13 as every app is; it stops
  reading its own options at the flag, since check 2's first words after it,
  `--version 1.2.3`, must reach the helper. An app whose update is a word
  changes nothing.
- **Nothing changes for an installed key source's path, now documented as
  free to come from the environment** ("An installed key source"): an app
  whose repository should name no other app's file sets
  `RK_KEY_SOURCE_PATH="${EXAMPLE_TOOL_KEY_SOURCE_PATH:-}"`, or nothing at all
  with `RK_KEY_SOURCE_PATH` exported, in each signer's shell profile, as
  0.7.0 already allowed.
- **A run of `rk_side_by_side` nested inside a job ends once and at once when
  the outer run stops it,** on bash 5.3 as on 3.2: it no longer takes the
  outer run's traps, which bash 5.3 shows inside a job, for its caller's, so
  it stops its own jobs, says "Interrupted: …" once and ends by the signal.
  Before, it ran its interrupt again and again until the outer run killed it
  at the end of the grace, printing thousands of "Interrupted." lines (Ctrl-C
  during a package whose `rk_build` runs one). And a stop's grace,
  `RK_SIDE_BY_SIDE_GRACE`, is kept by the clock as well as by its count of
  polls, so a busy machine no longer stretches 10 s past 20. Nothing for an
  app to change; a job that works around either can drop the workaround.

### What 0.7.0 breaks

An app moving from 0.6 changes what each of these touches:

- **An install goes only forward onto a release that ships
  `releasekit-update`:** an archive without it is refused like one without
  any other helper the installer names, a release from before the app
  shipped it included, which installed without it before. An app whose
  releases all ship it changes nothing.
- **`rk_fetch_failed` is gone:** no app's advice follows ReleaseKit's own
  lines when 1Password at this machine gives up, which say in plain words
  what went wrong. Signing never calls the hook, nor does
  `rk_signing_at_machine`, and `rk_op_hook`, through which a key source ran
  it, now runs nothing, so a key source that still calls it signs and fails
  as one that doesn't. An app drops its definition, which is never called
  and never refused, and a key source drops its calls (and `rk_op_hook` from
  its guard, if it calls it nowhere else). The key source contract loses the
  hook: a removal, allowed while the major version is zero, never a change of
  what a name means ("The 1Password wait, for a key source").
- **The line for a key source that can't be used changes, in every app:**
  "Signing at this machine: the key source at FILE is older than APP's
  signing; install it again" becomes "Signing at this machine: the key
  source at FILE doesn't define what APP's signing needs; install it again",
  since the loader can't tell which side is older. The state is still `old`,
  and the key still comes from 1Password at this machine. An app's own test
  that pins the old words (of an installed key source that fails or lacks a
  function) takes the new ones; nothing else changes.
- **An app's checks are make targets, and the kit runs them** ("A gate's
  record"). `rk_checks` and `rk_release_checks` are refused, exit 2, saying
  what to set instead: the release's checks are `RK_RELEASE_GATES` (required),
  which `bin/release` runs side by side, and the package's are
  `RK_PACKAGE_GATES`, which `bin/package` runs beside the build and
  `releasekit-update`. A check that isn't a make target yet becomes one; what
  `rk_checks` did to prepare the build (generating a project, say) moves into
  `rk_build`.
- **Each gate `RK_RELEASE_GATES` names ends with `@$(RK_GATE_PASSED)`,**
  naming after it the targets it ran (`@$(RK_GATE_PASSED) $(CHECKS)`), so a
  release of the commit it passed on, clean, trusts its record rather than
  run it, and the package step trusts it for each target it covers. A gate
  without the line still works; it just runs every time.
- **`rk_build` runs as a job beside the gates and `releasekit-update`,** with
  no input, its output but its list of artifacts in its job's log, and file
  descriptor 3 the terminal's, as in every hook. An `rk_job` the app defines
  for a run of its own inside `rk_build` keeps working there.
- **An app's own tests of its `bin/package` and `bin/release`** that define
  the two old hooks set the two names instead.
- **An app's `update` says ReleaseKit's second line for a helper that is
  there but can't be run** (`RULES.md`, rule 13), exit 1, and `make
  forwarder-test`'s check 5 now plants one that isn't executable and one
  that isn't a program. An app on `rk_update_forward` changes nothing. A
  program in another language says the first line only when nothing is at
  the helper's path, and the second, word for word, in place of its own
  words or the system's when starting the helper fails; one whose way of
  starting a program runs a file that isn't one through a shell (Crystal's
  `Process` does) checks it first, as "`releasekit-update`, every app's
  `update`" says.

### What 0.6.0 breaks

An app moving from 0.5 changes what each of these touches:

- **The whole message and the words quoted from it both name the app,** held
  together by ReleaseKit's one check, `rk_refuse_unless_named MESSAGE QUOTED
  [WHAT]` ("Words that name the app"), and every app's release script, its
  own `rk_approve` or its installed approval source's, passes it both texts.
  `rk_words_name_app` and `rk_refuse_unnamed`, which held one text at a time
  and left which texts to the app, refuse whenever they are called, exit 2,
  saying what to call instead. An approval source moves its guard's names to
  the new function and installs again; an answered question with nothing
  quoted from it is passed as both.
- **The refusal of an agent's unrelayed release and the help about it are
  the kit's:** an app's own copy goes, its `rk_approve` calling
  `rk_refuse_unrelayed` and its `rk_approval_help` calling `rk_relay_help`
  ("Words that name the app"); what signing involves moves to the key
  source's optional `rk_key_source_help`.
- **`RK_MIN_MACOS`, `RK_ARCHS`, `RK_HELPERS` and `RK_CERTIFICATE` are set
  once,** in an assembled installer's `install.app.sh`: set as well in the
  app's own settings to other words, they are refused ("set it once, in
  install.app.sh"). The same words in both still work; drop the second.
- **No app runs its doctor after an install** ("The installer"), and an
  installer without a pin of its own holds each artifact to the pin the
  archive's manifest records, refusing one signed otherwise.
- **`releasekit-update --doctor` says the pin is unknown, off, for a record
  from a release built on 0.4,** which holds none, until the app is updated.
- **A test's install goes only into a sandboxed `HOME`:** with `RK_SANDBOX`
  set (every spec harness sets it), or the app's root variable
  (`RK_ROOT_VAR`, which an app whose commands read one now names) pointed
  away from `RK_ROOT_DIR`, the installer refuses otherwise.
- **A copy still running the build from before an install is restarted, or
  the line says it must be now:** "Restart APP when you're ready …" is gone;
  an app whose launch agent runs its bundle names it in `RK_LAUNCH_AGENT`,
  and drops any restart of its own it no longer needs.
- **`bin/vendor` runs only from a clean checkout at the tag it vendors,** and
  the vendored `bin/check` fails on a copy missing a path its release vendors.

### What 0.5.0 breaks

An app moving from 0.4 changes what each of these touches:

- **No app's tips.** `RK_TIP_<NAME>` is gone: no core reads it or prints it
  after a refusal. ReleaseKit checks the names of `releasekit.conf`'s lines,
  never of an `RK_` variable, so a tip an app still sets is ignored rather
  than refused: remove it. Where a hint is right for every app, the
  refusal says it itself ("releases are made from main (currently on
  BRANCH). Merge into main, then release from it.", "the working tree has
  changes. Commit them, then release again."); advice of the app's own
  belongs in its own docs, or in `rk_preflight`'s reason.
- **`RK_MIN_MACOS` is a whole major version** (`15`, never `15.0`).
- **The build's programs and the installer's lists are held to each other**
  with `installer=assembled`: a program in one and not the other refuses
  the build ("Settings and hooks", `RK_BINARIES`).
- **An installed key source or approval source another user could change is
  never loaded:** one its group or anyone may write, one another user owns,
  or one below a folder, up to `/`, that others may write or that another
  user than root owns ("An installed key source").

## Requirements

- macOS 14+ on Apple Silicon, with Xcode's command-line tools
- `gh`, signed in, for releases, for a build that fetches a private package, and
  for installs unless the app says `fetch=curl`
- 1Password's `op` for signing with a release identity, unless the app's key
  source hook gets the key another way
- `shellcheck` wherever an app's checks run, for `make scripts-lint`
- Swift tools 6.0 (language mode 5), to build `releasekit-update`, and ReleaseKit's
  own program wherever an app's hooks, its check for private details or a release
  runs
- `ast-grep` for an app that sweeps its Swift ("Code Swift miscompiles")
- Crystal only for an app whose program is written in it or whose Makefile
  runs `bin/spec-split`, and for the kit's own checks ("The gate")

## How an app uses it

### Vendoring the scripts

From a ReleaseKit checkout at that very tag, on a clean tree:

```bash
git checkout vX.Y.Z
bin/vendor ~/path/to/app vX.Y.Z
```

`bin/vendor` refuses a checkout whose commit isn't the tag's ("this
ReleaseKit checkout is at v0.4.0, abc1234, not v0.5.0 (def5678), so it would
vendor another release's files; check out v0.5.0 here …"), since which paths
a release vendors is that release's own: a checkout at another tag would take
another set. The vendored `bin/check` holds a copy to its release's paths
too, naming each one missing, however the copy was written.

An untagged commit of `main` is vendored the same way, named by its full sha,
from a clean checkout at that very commit, which must be on the checkout's
`origin/main` (pushed, so anyone can fetch what `VERSION` names):

```bash
git checkout main && git pull --ff-only
bin/vendor ~/path/to/app "$(git rev-parse HEAD)"
```

`VERSION`'s first line is then `main`, saying the copy is untagged, and its
second the full commit, as for a tag; the vendored `bin/check`, a gate's
record and the assembled `install.sh`'s header read the first line only as
the copy's name. A short sha, a branch name or a commit `origin/main` doesn't
hold is refused. Every app words its commit of the copy the same way:
`chore(deps): vendor ReleaseKit X.Y.Z` for a tag, and
`chore(deps): vendor ReleaseKit main at COMMIT` for a commit of `main`,
`COMMIT` its first 12 characters, as `bin/vendor`'s last line says it.

`bin/vendor` copies that tag's (or commit's) `scripts/`, `test/installer`,
`test/forwarder`, `test/saved-env`, `bin/side-by-side`,
`bin/keychain-list-guard`, `bin/install-test`, `bin/full-check`,
`bin/two-stage`, `bin/test-limit`, `bin/spec-split`, `bin/clean-env`,
`releasekit.mk`, `releasekit-xcode.mk`, `Lint/rules/`, `Lint/rule-tests/`, `Lint/Canary/`,
`Package.swift` and `Sources/`
(the source of `ReleaseUpdate`, `ReleaseForward` and ReleaseKit's own program,
without their specs) into
the app's `vendor/ReleaseKit/`, with `VERSION` holding the tag (or `main`)
and, on its second line, the commit, and `SHA256SUMS` each file's checksum, and writes
`vendor/ReleaseKit/bin/check`: it fails, naming the file, when a vendored
file isn't the tag's (or commit's), and, naming the line, when one of the
app's own starts a build without `clean-env` ("What a build is given"). It fails
too for a pinned installer that names no archives from before they were listed
(`RK_EARLIER_ARCHIVES`, "The installer"). bin/vendor writes the app's four git hooks into `.githooks/` too ("Git hooks"). The app
commits `vendor/ReleaseKit/` as it is and never edits it. `bin/package` builds
`releasekit-update` from it there, so nothing is fetched to build it, offline
included, and the vendoring is its one pin.

### ReleaseKit's own program

What the git hooks refuse and what the check for private details finds is decided
by one program, `releasekit`, whose source is vendored with the scripts. Nobody
runs it by name: `scripts/git-hook` and `scripts/check-disclosure.sh` read the
app's halves, which stay bash, and start it. It ships in no app.

The first of them to run on a machine builds it, with `swift` behind `clean-env`,
and says so. That takes some 20 seconds, and nothing is fetched. It is kept in
`~/Library/Caches/ReleaseKit/programs/`, by a checksum of its source, so every
checkout and every app on the same release of the kit share one build, a sandboxed
test's `HOME` changes nothing, and one that is there is started at once. Two that
want it at the same moment make one build. Anything there may be deleted: it is
built again. A build that fails refuses the commit, the check or the release.

### In every app

The same commands, under the same names, wherever an app is checked, from
`vendor/ReleaseKit/releasekit.mk`, which the app's Makefile includes:

```make
include vendor/ReleaseKit/releasekit.mk
RK_INSTALL_TEST_ARGS = --expect .example-tool/bin/example-tool --version-cmd .local/bin/example-tool \
    --helper .example-tool/bin/releasekit-update
RK_FORWARDER_TEST_ARGS = --app "Example Tool" .build/release/example-tool
RK_BUILDS_check = tool-build specs-build
RK_TESTS_check = lint specs-run releasekit-check wiring-check scripts-lint forwarder-test
RK_WIRING_NAMES = Example Tool, example-tool
RK_WIRING_APPROVES = release Example Tool
RK_WIRING_REFUSES = release it now
```

- **`make releasekit-check`** runs `vendor/ReleaseKit/bin/check`, and the
  app's `make check` runs it with the app's own checks.
- **`make install-test`** runs `vendor/ReleaseKit/bin/install-test
  $(RK_INSTALL_TEST_ARGS)`: in a sandbox `HOME`, under the keychain guard
  (`rk_sandbox_guard`, below), it packages with `bin/package --local --sign
  adhoc`, gh's sign-in still lent through the real home, and a gate of
  `RK_PACKAGE_GATES` that the real home's record says passed on this very
  commit isn't run again ("A gate's record"), then runs
  `vendor/ReleaseKit/test/installer` on the one archive that wrote, with the
  app's `install.sh`, `--pass --no-register`, and then the app's own
  arguments (`--expect`, `--absent`, `--keep`, `--version-cmd`, `--helper`,
  `--retired` for each file it no longer installs, and `--certificate` with
  `--authority` for an installer that pins). It exits with the installer
  test's status. Given a ready archive in `RK_INSTALL_TEST_ARCHIVE`, it
  packages nothing and tests that archive instead, in the same sandbox, under
  the same guard, with the same arguments: every release runs it so, on the
  archive it has just signed and verified ("Releasing"), so the target is
  one no app goes without. A check that builds before it tests takes the two
  apart: `install-test --archive-only DIR` packages into `DIR`, a folder of that
  run's own, and stops, and `RK_INSTALL_TEST_ARCHIVE` then hands that archive to
  the run that tests it. `RK_INSTALL_TEST_GATES_LATER`, a file's whole path, has
  that package write the names of the `RK_PACKAGE_GATES` still to run there,
  one a line, instead of running them, for whoever asked to run them with the
  tests: heeded for the install test's own ad hoc package alone, refused
  otherwise, and no record is written for a gate that didn't run. `--version-cmd` names the link on `PATH`
  (`.local/bin/APP`), the command a person types, and `--expect` the root's
  own file (`.APP/bin/APP`), as above, never the other way round: through
  the link, `--version` proves the link runs the installed binary, each
  `--helper` is held beside the file the link resolves to, and `--force`'s
  rename is read through it, while the root's file, an `--expect`, is held
  unmoved by the up-to-date run. The other way, `--expect` takes a link to
  nothing, or to another copy, and that run's check holds the link, not the
  binary.
- **`make forwarder-test`** runs `vendor/ReleaseKit/test/forwarder
  $(RK_FORWARDER_TEST_ARGS)`, `--app APP`, `--doctor` when the app has a
  doctor, `--update-command` and `--doctor-command` when they are flags
  (`--update-command "example-tool --update"`), and the app's built program: it holds the program's `update`, and
  its `doctor`, to `RULES.md`'s rule 13 ("The forwarder test", below). The app's `make check` runs it after its build.
- **`make check`, `make app-check` and `make full-check`** run what the app's lists
  name: the first two one gate each, the last every gate and the install test, every
  build before any test and the tests for 300 seconds at most ("Every check at
  once", below). No app writes a `check` or a full check of its own.
- **`make releasekit-xcode-components`** runs the app's `bin/package
  --xcode-components`: whether this machine's Xcode has each component the
  app's build needs (`RK_XCODE_COMPONENTS`), refused in the preflight's
  words, exit 1. A build target that needs them depends on it (`build:
  releasekit-xcode-components`), and an app keeps no check of its own. It asks
  `xcodebuild` every time, two or three seconds, as a build of
  `releasekit-xcode.mk`'s does. Run from outside make, `bin/package
  --xcode-components` asks once an Xcode: a pass is stamped for the Xcode it
  passed on, its folder (`DEVELOPER_DIR`, else `xcode-select -p`) and its
  `version.plist`'s checksum, under
  `~/Library/Caches/ReleaseKit/xcode-components/`, and another Xcode, or this
  one updated, asks again. The preflight asks every time, and stamps a pass
  too. Under `RK_SANDBOX`, which both make files set for all they run, nothing is
  stamped or trusted unless `HOME` is a sandbox. An app that sets no components
  has no use for it.
- **`make releasekit-sweep`** and **`make releasekit-canary`** are for an app
  with Swift ("Code Swift miscompiles").
- **`make hooks`** turns on the git hooks in `.githooks/` for this checkout,
  once in each. It fails unless git will run all four from there: one missing
  or not executable, or an app in a folder below the top of its checkout, where
  git never looks, turns nothing on. Such an app takes none
  (`git_hooks=none`), and then it says so, and where that checkout's own are
  turned on, and passes.
- **`make wiring-check`** holds the app to its wiring to the kit ("An app's
  wiring check", below), and the app's `make check` runs it.
- **`make scripts-lint`** runs `shellcheck` over every shell script git tracks,
  and the app's `make check` runs it. It finds them by their first line, a
  shell's `#!` or a `# shellcheck shell=bash`, and by the names `.sh` and
  `.bash`, so `install.sh` and the git hooks are among them, and no app keeps a
  list. It leaves out a folder named `vendor`, whose own repository lints it.
  What a script may break says so in the script (`# shellcheck disable=…`): a
  `.shellcheckrc` and `SHELLCHECK_OPTS` count for nothing. With no script found
  it fails. Without `shellcheck`, `make check` and `make full-check` stop before
  their first check, as does a release that runs one; a target that only builds
  never asks for it.
- **Everything make runs is marked a test** (`RK_SANDBOX=1`, exported to every
  target), so an install one reaches goes only into a sandboxed `HOME`, or is
  refused. So a target never runs `install.sh` to install the app on this
  machine.
- **`$(GH_GIT)`** goes in front of each command that fetches a private package,
  and lends it `gh`'s sign-in ("Fetching private packages", below).
- **`$(RK_GATE_PASSED)`** ends each target of the app's own that its package runs
  as a gate (`RK_PACKAGE_GATES`), naming the targets it ran: on a clean tree it
  records the gate as passed on that commit, so the release and its package step
  don't run it, or what it covers, again ("A gate's record", below). `make check`
  and the other gates made of lists record themselves.
- **`$(RK_CLEAN_ENV)`** goes in front of every `xcodebuild` and `swift build`,
  so no credential in the environment is saved in a build folder;
  `make releasekit-check` fails on a line without it ("What a build is given",
  below).
- **`RK_GATE_VARIABLES`** names, once, every variable of its own the app's
  gates and builds read that the environment could set to change what they
  check, what they build or where they write (`RK_GATE_VARIABLES = TOOLS`),
  beside those the kit names for every app ("A gate's record", below): a
  gate run with one set there records nothing, and `bin/release` and
  `bin/package` refuse to run then, every package or release, a trusted
  record or not. So it names no other: never one `bin/package`, or a script
  or Makefile of the app's own, always sets (`MACOSX_DEPLOYMENT_TARGET`,
  which would refuse every package), nor `CRYSTAL_CACHE_DIR`, which moves
  only Crystal's cache.
- **`releasekit-gate-why`** is the cores' own: `bin/release` and
  `bin/package` run it before every package or release, to ask make whether
  the gates would run as the Makefile says. No app runs it, or keeps a target of its
  name.

Including the fragment leaves the app's default goal its own, wherever the
`include` sits, under macOS's make 3.81.

An app's own target named `hooks`, `wiring-check` or `scripts-lint` stops make,
saying its line to delete, so neither stands in for the other unseen. A
Makefile in a folder below includes the fragment too, by its own path, for
`GH_GIT` and `RK_CLEAN_ENV`.

### An app's wiring check

Of its own tests of ReleaseKit, an app keeps one: that it is wired to the
kit, through `make wiring-check`, the same in every app. It replaces the app's
own tests that load its key source or its approval source, or hold words to
its names: ReleaseKit's specs cover how each loads and each rule, and the
app's check covers only that its scripts bring them in.

```make
RK_WIRING_NAMES = Example Tool, example-tool
RK_WIRING_APPROVES = release Example Tool
RK_WIRING_REFUSES = release it now
```

Each is the words themselves, with no quotes around them: the app's names,
comma-separated, a message that approves its release, and one that doesn't, best
one that names an app whose name is like its own. Without any of the three it
fails. It runs `vendor/ReleaseKit/scripts/wiring-check --sandbox` twice:

- **with no key source or approval source named,** whatever the shell's profile
  says: each is `none`, so the app names none of its own, and the names and
  both messages are held to the app's;
- **with one of each named that isn't there:** each is `missing`, so the app
  takes the ones a signer's profile names.

Two more settings are for an app that differs. `RK_WIRING_OTHER_APPS` is its
`RK_APPROVAL_OTHER_APPS`, comma-separated, held to be empty without it. An app
with a source of its own, which no profile's replaces, gives the state it loads
in, `RK_WIRING_KEY_SOURCE = ready` or `RK_WIRING_APPROVAL_SOURCE = ready` (`own`
for a hook of its own), held both times.

Each runs the app's `bin/package` (for `--key-source`) and `bin/release` (for
the rest) as themselves, each in a shell of its own, until each sources its
core, which never runs: the kit's loaders run in its place, so the app's
names and hooks are read as at a release. One line for each check, `ok` or
`FAIL` first:

- each script sources this copy's core, `package-core.sh` or
  `release-core.sh`, and reads the app's settings as the cores do,
  `releasekit.conf` and `install.app.sh`'s shared names, and `bin/package`
  its signing settings too;
- given `--names` as well as `--key-source`, as in the first of those runs, each
  word of `RK_PACKAGE_GATES` and `RK_PACKAGE_JOBS` is a `.PHONY` target of the
  app's `Makefile` with a recipe or prerequisites, since `make` leaves any other
  alone once a file has its name, and an old program ships. One `make` reads the
  `Makefile` for them all and runs nothing;
- `RK_KEY_SOURCE_STATE` is `--key-source`'s once `rk_key_source_load` has
  loaded the key source as a signing with `op` does (`own`, `none`,
  `missing`, `writable`, `old`, `no-command` or `ready`), and
  `RK_APPROVAL_SOURCE_STATE` is `--approval-source`'s once
  `rk_approval_source_load` has (`own`, `none`, `missing`, `writable`, `old`
  or `ready`), a `FAIL` saying the loader's line;
- `--names` and `--other-apps` (comma-separated, `""` for none) are the
  names `RK_APPROVAL_NAMES` and `RK_APPROVAL_OTHER_APPS` give the check, read
  as it reads them;
- each `--approves MESSAGE` approves a release and each `--refuses MESSAGE`
  approves none, held by `rk_refuse_unless_named` as an answered question
  is, the message as both texts.

It exits 1 when a check failed, 2 for words it doesn't take. Nothing builds
or signs, no secret is read and nothing asks: a key source is loaded, never
asked for a key, and `op` or `security` called while the settings load
fails the check. It runs with the caller's environment, so a profile's
`RK_KEY_SOURCE_PATH` or `RK_APPROVAL_SOURCE_PATH` counts as at a release; a
test that wants the same answer on every machine unsets them, or sets them
to a file of its own. `--sandbox` runs it in a sandboxed `HOME`
(`rk_sandbox_home`), failing if this machine's keychain search list changed,
so a source the app finds under `HOME` reads as `missing` there; the two
paths the caller set, which `rk_sandbox_home` unsets for a test, still count
with it. `--root`,
`--package` and `--release` name another root or other scripts. The app's
own files its scripts source, `bin/lib/app.sh` say, are sourced through a
function, so, as an installed source does, they use no `declare` or `local`
at their top level.

### Git hooks

Every app's git hooks are the kit's. `bin/vendor` writes four files into
`.githooks/`, over an app's own hooks of those names, a few lines each, and each
runs `vendor/ReleaseKit/scripts/git-hook` with its own name.
`vendor/ReleaseKit/bin/check` fails on one that is edited, missing or can't be
run, and on any other file there. Each checkout turns them on once, with `make
hooks`, which sets git's `core.hooksPath` to `.githooks`. git reads that from
the top of the checkout, so an app in a folder below it says `git_hooks=none`.
git is never pointed at the vendored folder: a branch from before the copy lacks
it, and git runs no hook there without a word.

| Hook | What it refuses |
|---|---|
| `pre-commit` | a commit on `main`; what the check for private details finds in what is staged; the commit that finishes a merge stopped on a conflict; an added line that breaks a rule |
| `commit-msg` | a message that breaks a rule; what the check finds in it |
| `pre-merge-commit` | a merge commit |
| `pre-push` | what the check finds in any commit, message, branch or tag going out |

Every refusal ends with a line naming the hook.

git runs neither `pre-commit` nor `commit-msg` for a `git cherry-pick`,
`git revert` or `git am` that applies cleanly, nor for `git am --continue`, so
each of these can still commit on `main`. After a conflict, `git cherry-pick
--continue`, `git revert --continue` and `git commit` run `pre-commit`, which
refuses there.

**The rules every app keeps:**

- A subject of 72 characters at most, `<type>(<scope>): <description>`, the
  type one of `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test` and
  `chore`, the scope optional.
- A body line of 80 characters at most.
- No words in a message that mean nothing once merged: `PR #`, "stacked on",
  "in the next PR" and its like, "added in PR", "before PR", "after PR", "This
  commit" (or change, PR, branch), `Phase `, "v2 plan", "pitch line", "per plan
  §" or "per plan v2".
- No attribution: a `Co-Authored-By:` line, "Generated with", or an
  assistant's no-reply address. A program's name alone is fine.
- No added line holding "Phase 2", "PR #4", "per plan v2" or "per plan §", or
  "v2 plan".

A message's comment lines and a verbose commit's diff aren't read, and a
subject git writes (`Merge `, `fixup! `, `squash! `, `amend! `, `Revert "`,
`Reapply "`) lets its whole message through. Of a commit's lines, only those it
adds are read, in files added, changed or renamed, so an older line stays until
its code is next touched. Markdown and `vendor/ReleaseKit/` are never read.

**The choices,** in `releasekit.conf`. `main_commits=allowed` lets a repository
whose work lands on `main` commit there, as ReleaseKit's own does.
`git_hooks=none` is an app with no hooks, such as a repository shared with other
people: `bin/vendor` writes none and removes any of the kit's it finds, and
`bin/check` looks at none. It is the only way to have none: a missing file is a
failure, never a choice. No choice lets a merge commit through.

**The private details** in the three hooks that look for them are the app's
own check's, `scripts/check-disclosure.sh` ("Private details"). Without it each
of the three refuses, saying so.

**The app's half** is optional, `scripts/git-hook.app.sh`: bash that sets
names and may define one function, sourced by each hook and by the range mode.

```bash
# scripts/git-hook.app.sh

# Each list of ids is a pattern (bash's extended regular expression) and then
# its sentence, in turn; %s in a sentence is what was found. An id is matched as
# a word of its own, and the examples pass.
RK_COMMIT_MESSAGE_IDS=('job-[0-9a-f]{8}' 'job id %s; say why in words')
RK_COMMIT_LINE_IDS=('job-[0-9a-f]{8}' 'job id %s: only one machine knows it; say why in words')
RK_COMMIT_ID_EXAMPLES=(job-00000000)
# Files by glob from the repository's root, a * taking any folders too.
RK_COMMIT_SKIP_FILES=('test/fixtures/*' bin/test-words)
RK_COMMIT_COMMENT_FILES=('spec/*')

# A check of the app's own on each added line.
rk_commit_line() {
  local branch='Branch [0-9]+ of [0-9]+'
  [[ ! $2 =~ $branch ]] ||
    rk_commit_refuse "\"${BASH_REMATCH[0]}\" means nothing once merged"
  case "$2" in
    *fit"("*) rk_commit_refuse "a focused test in $1 would run alone" ;;
  esac
}
```

- **Skipped files** are left out of the rules for added lines alone; the check
  for private details has its own half.
- **Comment files** are read in their comments alone, for tests whose strings
  are data: from `#` (never `#{`) outside a string, or `//` in `.swift`, `.kt`,
  `.kts`, `.java`, `.js`, `.mjs`, `.cjs`, `.jsx`, `.ts`, `.tsx`, `.c`, `.h`,
  `.m`, `.mm`, `.go` and `.rs` files, and whole for a line of a `/* */` block.
- **`rk_commit_line FILE TEXT`** is called for each added line the rules read,
  with its file and its text, the comment alone in a comment file. It calls
  `rk_commit_refuse SENTENCE` for each thing wrong, which prints the file, the
  line and the sentence, and it returns 0: any other status refuses the commit,
  saying the check failed. It runs under `set -euo pipefail`, one bash over every
  line, so it looks cheaply first. What it refuses is said after the kit's own.
- A half that doesn't load, or holds a pattern bash can't read, refuses. Once
  it is loaded the kit sets `set -euo pipefail` again.
- A half sets no trap, since one could let a commit through unchecked: calling
  `trap`, as it loads or in `rk_commit_line`, refuses.

**A range of commits,** for a landing script, which `--no-verify` can't get
past:

```bash
vendor/ReleaseKit/scripts/git-hook range BASE [TIP]    # TIP is HEAD when left out
```

It holds each commit of `BASE..TIP` to the message rules, and refuses a merge
commit among them, then holds the lines added from where the two part to `TIP`
to the rules for lines. It names a commit by its id alone, and doesn't run the
check for private details, which a landing calls itself. It exits 0 for clean,
1 for a refusal and 2 for what it couldn't read.

### Private details

An app whose repository others can read keeps private details out of it with
one script, `scripts/check-disclosure.sh`, the same in every app but for what
it looks for. It searches text, file names, what links point at, commit
messages, authors, and the names of branches and tags, for two things: shapes
(an address, a token), which can stand in the script, and words on a list kept
outside the repository. A find prints its place and its kind, never the text.

The app writes its half, and `bin/vendor` assembles the whole from it,
`program.sh` and `disclosure-core.sh`; `vendor/ReleaseKit/bin/assemble` does again
after an edit to the half, and `vendor/ReleaseKit/bin/check` refuses any other
edit. It is one complete file, since a landing tool may run a lone copy of it. It
names the very build of ReleaseKit's program it was assembled with, which a lone
copy starts too: where that isn't built yet, one run from the app's checkout builds
it, and any other refuses, saying so.

```bash
# scripts/check-disclosure.app.sh

# KIND|VARIABLE|FILE|words or patterns|any-case or exact-case, a line a list.
RK_PRIVATE_LISTS=(
  "word on the private list|EXAMPLE_TOOL_PRIVATE_LIST|~/.config/example-tool/private-words.txt|words|any-case"
)

rk_disclosure_kinds() {
  # Each with the values that are fine, a pattern for the whole of one.
  rk_disclosure_addresses "network address" '127\.0\.0\.1' '0\.0\.0\.0' '192\.0\.2\.[0-9]+'
  rk_disclosure_emails "email address" '(?i)[^@]*@([a-z0-9-]+\.)*example\.(com|org|net)' 'git@github\.com'
  rk_disclosure_homes "home folder" '(?i)example' 'name' 'Shared'
  rk_disclosure_references "1Password vault" '(?i)vault|example' '[^A-Za-z0-9].*'
  rk_disclosure_op_accounts "1Password account" '(?i)example'
  # KIND, the files it is for (from any folder of a path; "" for all), PATTERN, what is fine.
  rk_disclosure_kind "host in a fixture" "fixtures/" '://[a-z0-9.-]+' '(?i)://([a-z0-9-]+\.)*example\.com'
}

# Optional: what to do about a find, in the app's own words. It is asked for before
# the search and printed after any find, so have it only print, and say two things: take a listed word out and never add it to
# any file in the repository, since only an `allowed:` line in the private list
# itself excuses one; and allowing a value here is only for a find by its shape.
rk_disclosure_advice() {
  echo "An example uses a placeholder: example.com, /Users/example."
  echo "A listed word: take it out, and never add it to any file in this repository. Only an \"allowed:\" line in the private list itself excuses one."
}
```

**API tokens and private keys are looked for in every app,** whatever its half
says, as `API token` and `private key`. The half calls `rk_disclosure_tokens`
or `rk_disclosure_keys` only to name one otherwise, or to say what is fine. The
rest are the half's to call, each as `rk_disclosure_NAME KIND [FINE]…`:

| `rk_disclosure_…` | Finds | Leaves alone by itself | `FINE` is |
|---|---|---|---|
| `tokens` | GitHub's (`ghp_`, `gho_` and the like, an app's `ghs_` with its number first, `github_pat_`), `sk-` keys with dashes in them or none, Slack's `xox?-`, `xapp-` and `xwfp-`; each right after a `_`, a percent code such as `%0A` or a written `\n` too | short words joined by dashes, `sk-fading-circle-before` | the whole token |
| `keys` | the first line of a private key, of any kind | a public key, a certificate | the whole of `BEGIN … KEY` |
| `emails` | any address | an image's name with its scale, `icon@2x.png` | the whole address |
| `emails_in_files` | any address in a file or its name, in a branch's name, and in a tag's name, message and tagger; none in a commit's author, committer or message, so a contributor's commits pass | as `emails` | the whole address |
| `addresses` | IPv4 | a version, a drawing's numbers | the whole address |
| `homes` | a folder in `/Users` or `/home`, in any case, wherever in a path; in `/Users`, one whose name starts with `.`, `$` or an accented letter too | `/Users/<name>`, `/Users/$USER`, a pattern such as `/Users/[^/]+`, a sandbox's `home/.config` | the folder's name |
| `local_hosts` | a name ending in `.local` | `~/.local/bin` | the name before `.local` |
| `references` | a vault in an `op://` reference | the references in ReleaseKit's own files | the vault |
| `op_accounts` | a 1Password sign-in address, `my.` too | `<account>.1password.com` | all before `.1password` |
| `op_ids` | 26 letters and digits, as a 1Password ID is | letters alone, digits alone, two pieces of ReleaseKit's own files | the whole ID |
| `tailnets` | a tailnet, or a machine on one, under `ts.net` | `<host>.<tailnet>.ts.net` | all before `.ts.net`, `([a-z0-9-]+\.)*example` say |
| `clouds` | an account's twelve digits, a resource's `arn:`, a host under `.internal`, `.corp` or `.intranet`, a range such as `192.0.2.0/24`; each is a kind of its own, `KIND: account number` say | a UUID's last part, a decimal | the whole of any of them |
| `machine_names` | this machine's own two names, read as the check runs | a name under four letters, the short host name | the whole name |

- **`machine_names` refuses,** never clean, when it can't read a name. It knows
  the machine it runs on alone, so it finds a prompt or a path copied from that
  one's terminal, as it is committed there.
- **An everyday file name can have one of these shapes,** and the half says which
  are fine: `settings.local.json` is `settings` to `local_hosts`, and
  `ui/home/Screen.swift` is `'Screen\.swift'` to `homes`.
- **What is fine matches the whole of what was found,** so it never excuses the
  rest of its line, nor a file by its name. A pattern is written as ripgrep takes
  one, and is so it doesn't find itself (`l[o]cal`). What is looked for is in any
  case, and what is fine in its own, unless it says `(?i)`.
- **A letter, a digit and a word's edge** (`\w`, `\d`, `\s`, `\b`) are ASCII's in a
  kind's pattern, and any alphabet's after `(?u:` and in a list of patterns.
- **Where a pattern differs from ripgrep's own reading:**
  - An accented letter, or any other character past ASCII, is one character to `.`
    and to a set such as `[^/]`, where it was each of its bytes, and it can be
    written in a set (`[é]`) or as `\p{L}`. `\x80` to `\xff` stand for a byte that
    is no UTF-8, and never for a part of a letter.
  - In a list of patterns, `.` takes a byte that is no UTF-8 too.
  - Refused, each by its kind or its line, where ripgrep took them: a repeat of a
    repeat (`a++`, `a**`), sums of sets (`[a-z&&[^b]]`, `--` and `~~`), the flags
    `x`, `U` and `R`, a repeat over 1000, and a pattern for a kind or a list that
    can match nothing at all (`x*`).
  - A pattern that takes over a minute on one line refuses, as `(.*,)*;` may on a
    line of a megabyte. ripgrep's time never grew so.
- **The files a kind is for** are such a pattern too, its case as written, tried
  from the start of each folder and name in a path.
  `fixtures/` takes in `fixtures/a` and `lib/fixtures/a`, and `^fixtures/` the
  same: a landing tool gives full paths, so none can mean the top folder alone.
  Every Kotlin file is `[^/]*\.kt$`, where `\.kt$` is only a file named `.kt`.
  One that can't be read, or that has a `/` at a start, is refused. One
  that matches no file here is no failure, but the check of the whole tree says
  its kind was looked for in none.
- **Leave `.invalid` addresses out of what is fine:** a landing tool may test the
  script with one, and stops every landing when it isn't found.
- **A list can hold what is fine too,** `allowed: TEXT`: those very words, with no
  letter, digit or `_` touching them, and only for a find that lies wholly within
  them. So `allowed: example-tool` excuses neither an address nor a home folder
  that holds it.
- **A list needs `allowed: Name <address>` for its commits' author,** as git
  writes one, or `--push` and `--commits` refuse every commit. That address by
  itself, in a file, is still a find.
- **A list** has one name a line, since two names in one pattern that overlap in
  the text can hide each other: with `wombat|bat-den` and `allowed: wombat`,
  `wombat-den` isn't found. Blank lines and lines starting with `#` don't count.
  In a list of patterns, each is looked for as a pattern and as written. The
  variable names another file for one run. A missing or empty list, or a line
  that is no pattern, is refused. In a commit's or a tag's message, whatever
  white space parts a name's words counts as one space, the end of a line too;
  in a file, two spaces hide it.
- **Binary files are searched too,** a release's compiled programs among them,
  and a short word can turn up in one by chance. Write it plainly all the same,
  like any other entry. If a chance match ever stops a clean release, add an
  `allowed:` line for the text that matched: the word, with any letters, digits
  and `_` touching it.
- **On a machine with no list,** such as that of someone building a public app,
  `RK_NO_PRIVATE_LIST=1 make check` goes on without it for that run, and says
  the words weren't looked for. It counts only by hand and at a commit, where a
  refusal offers it, and is refused where the lists are.
- **Not found:** an IPv6 address, a home folder joined by dashes
  (`-Users-example-app`), one in `/Users` whose name starts as a pattern or a
  template does (`<`, `%`, `(`, `[` or `{` among them), and an address that
  reads as a version or a drawing's numbers: `192.0.2.5-50`,
  `192.0.2.5-2030-01-02.log`, `-192.0.2.5`, `host--192.0.2.5`, `ip.192.0.2.5`,
  `db1-192.0.2.5`, `192.0.2.5.80`.
- **It exits** 0 for clean, 1 for a find, and 2 when anything couldn't be
  searched, which is never clean.

The kit's hooks call it at a commit and a push ("Git hooks"): `--staged`,
`--message` and `--push`. The app calls it in two places of its own:

```make
audit:                       # every file git doesn't ignore, as it is now
	./scripts/check-disclosure.sh
```

```bash
# its landing script, before anything moves: each commit origin doesn't have yet,
# landed here before or not, by the app's own list, whatever the shell names;
# with none, --commits has nothing to read and refuses
unset EXAMPLE_TOOL_PRIVATE_LIST
new=(HEAD --not --remotes=origin)
[ "$(git rev-list --count "${new[@]}")" = 0 ] || scripts/check-disclosure.sh --commits "${new[@]}" || exit 1
```

A hook runs only where `git config core.hooksPath .githooks` has turned it on,
so a landing script calls the check itself. A word added in one commit and
taken out in the next is found, and so is one in a message. A push to an address
instead of a remote's name is refused, since git can't tell what is there already.

**Every release runs it,** `bin/release` itself, before anything is built: over
the whole tree with the app's own lists, whatever a gate's record, a variable
or `RK_NO_PRIVATE_LIST` says. An app sets nothing for that, and its own release
tests put a made-up list in their sandboxed `HOME`.

**An app with no half releases nothing,** since nothing would look in its files:
`bin/release` refuses, a dry run too, naming the file to write. The least a half
holds is one kind, and no list:

```bash
rk_disclosure_kinds() { rk_disclosure_homes "home folder" '(?i)example' 'name' 'Shared'; }
```

It refuses a `scripts/check-disclosure.sh` that isn't the assembly of the half and
ReleaseKit's own too, as `vendor/ReleaseKit/bin/check` does, before running it:
one edited by hand may look for nothing and say all is well.

**And over the archive,** once it is packaged and before it is unpacked or
anything is tagged, a dry run's and a reused one's too (`--archive
ARCHIVE.tar.gz`): every file in it, and what the archive records of each, its
name, its owner and where a link points.

- **It looks for the listed words, home folders, API tokens and private keys
  alone,** since a shape such as an address's turns up in a compiled program by
  chance. An owner or a group other than `root` and `wheel`, and an extra record
  of a file's attributes, are finds too. What the half says is fine of a token or
  a key is fine here as well.
- **The home folders that are fine** are those the app's half gives
  `rk_disclosure_homes`. In an app whose half never calls it, they are
  `me`, `you`, `someone`, `example` (or `Example`) and `Shared`. A library built
  elsewhere can name that machine's home, such as a build service's: the half of
  an app that ships one allows it.
- **`bin/package` leaves none of this machine's folders in a program**
  ("Packaging"), so a find is most often a word the app itself says, or a path in
  a file that is no program.
  A listed word that belongs there, the app's own repository say, gets an
  `allowed:` line in the list.

**And over the tag's message and the release's description,** for all the app
looks for but a kind it limits to certain files, a dry run's too (`--release
PATH…`, which is `--file` by the app's own lists, whatever the environment says).
They hold words no file here does: the line an approval leaves in
`RK_RECORD_LINE`, in both, and what `rk_description_preamble` prints. The tag's
message is searched before anything is built, the description once the archive is
verified, and both before anything is tagged. A refusal says which of the two it
was in. A tag an earlier run made and never pushed keeps its message, so the
refusal of one says to delete that tag and release again.

**Over everything ever published,** once, from a fresh clone, so that what is
read is what the server has:

```bash
git clone https://github.com/example/example-tool.git fresh
fresh/scripts/check-disclosure.sh --history
```

It says how many commits, messages, changed files, branches and tags it read,
and refuses when that isn't what git lists.

### The installer

`install.sh` is fetched alone (`gh api …/contents/install.sh | bash`), so it
can't load other files. By default bin/vendor assembles it from the app's
`install.app.sh` and ReleaseKit's `install-core.sh`, inside one `{ … }`.
Whichever bash it is given to, as a file or piped, macOS's own, `/bin/bash` 3.2,
runs it, with the same words, input, environment and status, so `install.app.sh`
is written for that one alone. `vendor/ReleaseKit/bin/check` fails when `install.sh` isn't that assembly, and
`vendor/ReleaseKit/bin/assemble` writes it again after an edit to
`install.app.sh`. `install.app.sh` sets the app's names and may define a hook:

```bash
RK_TOOL="example-tool"
RK_REPO="example/example-tool"
RK_ASSET="example-tool-darwin-arm64.tar.gz"
RK_ROOT_DIR="$HOME/.example-tool"
RK_MIN_MACOS=14
# RK_BINARIES="example-tool example-other"    # default: RK_TOOL
# RK_HELPERS="releasekit-update"              # installed, never linked

# RK_INSTALLED_PATHS="skills lib/key-source.sh"   # staged, installed under RK_ROOT_DIR
# RK_EARLIER_ARCHIVES="9f86d081…"                  # releases from before files.sha256
# RK_RETIRED_PATHS="lib/old-helper.sh"             # left by an older install, removed
# RK_LAUNCH_SERVICES=true                          # register each bundle
# RK_LAUNCH_AGENT="com.example.example-tool"       # restarts a copy running from before
# RK_LAUNCH_AGENT_BINARY="example-tool"            # the agent runs this binary, not a bundle
# RK_RESTART_COMMAND="example-tool service restart"   # named when a restart is left to do
# RK_EXTRA_LAUNCH_AGENTS=(                         # other agents: BINARY|LABEL|NAME|COMMAND
#   "example-helper|com.example.example-helper|Example Helper|example-tool helper restart"
# )

# Called once everything is in place, before the record; a failure fails the
# install. RK_REGISTER is false under --no-register, the sandbox flag;
# rk_say and rk_step print.
rk_before_record() {
  "$RK_ROOT_DIR/bin/example-tool" setup </dev/null >/dev/null
  rk_step "Set up example-tool"
}
# Called once the install record is written; its status is ignored.
rk_after_install() {
  "$RK_ROOT_DIR/bin/example-tool" migrate </dev/null >/dev/null
}
# Called last of all, after the kit's closing lines; its status is ignored.
# RK_RESTART_NEEDED is true once a closing line said to restart the app now.
rk_next_step() {
  if $RK_FIRST_INSTALL; then rk_say "Start example-tool with: example-tool start"; fi
}
```

It installs each binary into `RK_ROOT_DIR/bin`, linked into `~/.local/bin`,
each helper `RK_HELPERS` names into `RK_ROOT_DIR/bin` too, never linked (a
link of its name there to it, left by an older install, is removed), and each
`.app` bundle the archive holds into `RK_APPS_DIR`
(`~/Applications` by default), each renamed into place. Its closing lines,
after `rk_after_install` and before only `rk_next_step`'s, are the same in
every app, so no app prints its own. An
install never leaves a running app of the build before it mismatched with
the command it just replaced, silently: for each bundle a copy of which is
still running the build from before the install (a process that ran its
executable, from the installed bundle's `Contents/MacOS`, before the
install, and still runs after the hooks), the installer restarts it through
its launch agent when the app names one (`RK_LAUNCH_AGENT`, `launchctl
kickstart -k`, never under `--no-register`). It then waits up to 10 seconds,
by the clock, for those old processes to end, and only once they have says
"Restarted APP, so it runs the version just installed." When the app has no
launch agent, `launchctl` fails, or an old process still runs after the wait
(the agent runs something other than the bundle, or the person opened the
app themselves), it says plainly that it must be restarted now: "APP is still
running the build from before this install, while its command is the one
just installed[, and launchctl couldn't restart it]: restart APP now, or the
two stay mismatched." That holds whichever build is newer: a release older
than the running copy is installed the same way. A copy a hook restarted or
quit is opened as any other.

A launch agent may run one of the archive's binaries rather than a bundle:
the app names it with `RK_LAUNCH_AGENT_BINARY`, one of `RK_BINARIES` or
`RK_HELPERS`, beside `RK_LAUNCH_AGENT`. A copy launchd started (its parent
is pid 1) still running that binary from `RK_ROOT_DIR/bin`, as it was before
the install, is restarted and waited for the same way, after the bundles,
and said the same way by the app's name; a copy a person or a command
started, the update that runs the install among them, is left alone, and
one whose old processes have all ended says nothing, as there is nothing to
open. A bundle then has no launch agent of its own. Whenever a line says the
app must be restarted now, an app that names what restarts it,
`RK_RESTART_COMMAND="example-tool service restart"`, gets one more line,
once, after the app's own: "Restart APP with: example-tool service restart".
Without it, there is no such line. Otherwise the line is "Open APP with: open
~/Applications/APP.app" (a path that needs quotes is quoted whole, `open
"$HOME/Applications/A Name.app"`, so it pastes into a shell as one word), or
with `RK_OPEN_COMMAND` when the app sets it (once,
for the app). `APP` is `RK_DISPLAY_NAME` (else `RK_TOOL`), or each bundle's
own name when there are several. An archive without a bundle has neither.

An app may run more under launch agents of their own, each restarted by a
command of its own (a helper, say). It names each in
`RK_EXTRA_LAUNCH_AGENTS`, a bash array, an element each,
`BINARY|LABEL|NAME|COMMAND`: one of `RK_BINARIES` or `RK_HELPERS` that no
other agent runs, its launch agent's label, its name in the lines, and what
restarts it, which may be left off (`BINARY|LABEL|NAME`). After the app's
lines, a copy launchd started still running each from before the install is
restarted through its own agent, waited for and said as the app's binary
is, by its own name ("Restarted Example Helper, …", "… restart Example
Helper now, …"), then, when it must be restarted now and names a command,
"Restart Example Helper with: example-tool helper restart". An element that
breaks those rules is refused before anything. An app that sets none gets
the lines above, word for word.

A release run (no `--from`, no `--force`) of the commit the record names, with
no local edits, says "APP is up to date" and installs nothing, but only once it
has looked at what installing that archive puts in place: each binary and
helper there, a file itself and executable, each command's link in
`~/.local/bin` reaching a file that runs, each bundle there, a folder, with its
main executable, and each file of `RK_INSTALLED_PATHS` the archive holds. When
one is missing, can't be run or has something else in its place (a folder, a
pipe, or in the bin folder a link, which the app's `update` would look past for
its helper), it goes on and installs, exactly as `--force` does, a running copy
restarted or named as above, and its summary says why in one line, the first it
found: `Repairs:   PATH (missing)`, `(can't be run)` or `(something else is
there)`. A preview shows the same line. The next run is up to date. It looks at
no signature and no contents, which are the doctor's to check: an app's own
developer install leaves a build of its own under the release's record, and an
update of that release leaves it there, `--force` replacing it. It never takes
for missing a retired path, a binary the installer no longer names or a path
the archive doesn't hold. A record that isn't one, as the doctor judges it
(JSON with a version and a commit), is mended the same way, `Repairs:   PATH
(damaged)`, or `(can't be read)`; its version, for `RK_PREVIOUS_VERSION`, is
read as far as it still shows. A link of the person's own in `~/.local/bin`, to
something else that runs, is left as it is; a link or bundle the person removed
or moved is put back, as every update puts it back.

Every install replaces what it finds in a file's place, a link as a link and
never what it reaches. A folder in a program's place in the bin folder goes
only when it is empty, or holds nothing but the file an older `--force` moved
into it, and one in the record's place the same way. One that holds anything
else, and any folder where a command's link
goes, may be the person's, so the install is refused before anything changes, a
preview too: "PATH is a folder where NAME belongs. It may be yours, so it was
left as it is and nothing was installed: move it away, then run the install
again." A bundle, or a path of `RK_INSTALLED_PATHS`, is replaced whole,
whatever is in its place.

An archive without a binary or helper the installer names, or without a
bundle its manifest's `bundles` lists, is refused, nothing installed: a
release from before the app shipped `releasekit-update` included, so an
install goes only forward onto a release that ships it. It runs on the
architectures `RK_ARCHS` lists (`arm64` by default). With `fetch=curl` it
fetches a public repository's release with `curl` from the release's download
URLs, and is itself fetched with `curl` from the default branch
(`curl -fsSL https://raw.githubusercontent.com/OWNER/NAME/HEAD/install.sh | bash`).
An `install.app.sh` that sets `RK_RELEASE_SHA1`, and `RK_IDENTITY` with it,
installs nothing that isn't signed with that certificate, by that name, an
archive from `--from` included. In place of `RK_RELEASE_SHA1` it may name the
certificate itself, `RK_CERTIFICATE=certificates/release.der`, a DER file
under the app's root: `bin/assemble` writes its SHA-1 into the assembly's
header as `RK_RELEASE_SHA1`, and the installer never reads the file, which
wherever `install.sh` is piped in would be whatever sits in that folder.
`bin/check` fails, naming the pin, when the written-in SHA-1 isn't the file's;
both set, a path outside the root, a file that isn't there or isn't DER are
refused by `bin/assemble` and `bin/check` alike; and `bin/release` refuses,
before anything slow, an `install.sh` pinned to another certificate than the
one the release is signed and verified against. `install.app.sh` sets names
and defines hooks, and runs nothing else at its top level: ReleaseKit's tools
read a name from it in a shell of its own. One that can't be read to its end, for
an `exit` there, a syntax error or a file that can't be opened, is refused by
`bin/assemble`, `bin/check` and `bin/release`, never taken to pin nothing. With more than one binary, the summary says
`Binaries:  N in DIR (linked into ~/.local/bin)` and the install `Installed N
binaries`; one binary keeps its `Binary:` and `Installed NAME` lines, and each
helper its own. The summary's "Signed by:" line names one
signer, or, when the archive's artifacts aren't all signed by one, each
signer with what it signed.

**With a pin, the manifest is held to the archive's signed list too** ("The list of
an archive's files"), once the programs and the list itself have been held to the pin,
and before any field of it is used or shown, in a preview as in an install. One that
isn't as it is listed, or isn't listed, installs nothing: "what ASSET holds isn't what
its files.sha256 lists".

**An app with a pin names its archives from before the list** in
`RK_EARLIER_ARCHIVES`, in `install.app.sh`. An installer with a pin of its own takes
an archive that has no list, as each has that was made before ReleaseKit wrote one,
only where that names it by its SHA-256. Any other installs nothing: "ASSET is not a
release archive of APP (no files.sha256, and RK_EARLIER_ARCHIVES doesn't name it)". So
every app with a pin that has released before names each earlier release it still wants
to install, its latest among them, in the commit that vendors ReleaseKit's first
release with the list:

```bash
# 1.1.0 and 1.2.0
RK_EARLIER_ARCHIVES="
  9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08
  60303ae22b998861bce3b28f33eec1be758a213c86c93c076dbe9f558c11c752
"
```

Each is what `shasum -a 256 ARCHIVE` prints of the archive as it was released. Leave
the line there once newer releases are out, for who goes back to one of these. An app
with no pin, and one whose every release has the list, sets none, and a package kept
for the way back needs no name, as it goes back with the `install.sh` it came with.
`vendor/ReleaseKit/bin/check` fails on a pin with no such line once the checkout's own
tags (`vX.Y.Z`) hold a release from before the list, and names the first. It asks no
network, so a checkout with no tags is told nothing: run it where they are
(`git fetch --tags`) as the app vendors the release.

Beyond its binaries, helpers and bundles, in this order:

- **`RK_INSTALLED_PATHS`**, paths of the archive folder (as `RK_STAGED_PATHS`
  staged them), are installed at the same path under `RK_ROOT_DIR`, each
  renamed into place as a bundle is, a folder replaced whole, with group and
  other write cleared (`chmod -R go-w`), and from the app's own folders
  holding it up to `RK_ROOT_DIR` too, so a checkout's `664` or a `umask` of
  `002` never installs it writable by others: a file another app sources is
  refused when it, or a folder above it, is. `HOME`, a folder holding
  `~/.local/bin` and one that isn't the user's are never changed; the loader
  names such a folder, with its fix. Each says `Installed PATH`. An archive without
  one leaves the installed copy as it is, and nothing else under
  `RK_ROOT_DIR` the list doesn't name is touched.
  Never `bin/`, `packages/`, the record or a bundle.

  What the archive holds at these paths must be what its `files.sha256` lists
  there, each file, each link and nothing else, and the list's signature is held
  to the pin as a program's is ("The list of an archive's files"). Otherwise
  nothing is installed: "what ASSET holds isn't what its files.sha256 lists".
- **`RK_RETIRED_PATHS`**, paths under `RK_ROOT_DIR` an older install left
  and this one no longer installs (a script under `lib/`, a binary of `bin/`
  the app dropped), are removed, each said `Removed PATH, which APP no
  longer installs`, a link as a link and a folder whole; one not there says
  nothing. A path below a folder under `RK_ROOT_DIR` that is a link is never
  reached through it, which could remove what lies outside the root: it is
  left, and said so ("Left PATH, …: a folder above it is a link"). One that is
  absolute, has an empty, `.` or `..` part, or is a path this installer
  installs (`bin/` itself, a binary's or a helper's place, `packages/`, the
  record, or one of `RK_INSTALLED_PATHS`, inside one or holding one) is refused
  before anything. A preview removes nothing. So an app retiring a file names it
  here, keeps no hook of its own for it, and names it to the installer test
  with `--retired` ("The installer test").
- **`RK_LAUNCH_SERVICES=true`** registers each bundle it installed with Launch
  Services (`lsregister -f`) and unregisters every copy of it in an Xcode
  build folder (`…/Build/Products/*/NAME.app`), saying `Unregistered PATH`,
  unless `--no-register`. A registration that fails says so in a line and
  never fails the install: the bundle registers when it first opens.
  `bin/package` records the setting in the manifest, `"launch_services":
  true` or `false`, for the doctor, which holds a bundle to being registered
  only when the installer registers it.
- **`rk_before_record`** runs once all of that is in place and before the
  record is written, in a subshell under `set -e`, its lines through
  `rk_step`. A failure fails the install, nothing new is recorded, and the
  installer says "the install's last step failed (above), so it wasn't
  recorded; run the install again, with --force if it says it's up to date."
  It runs under `--no-register` too, reading `RK_REGISTER`.
- Then the record, "NAME VERSION is installed.", the way-back line ("The way
  back"), the `PATH` line, and `rk_after_install`, whose status is ignored.

**The way back.** An install from a file (`--from`, and so `APP update
--local`) of a package signed with the release identity keeps that package, and
the `install.sh` that installed it, in the app's own folder, and the one it
replaced beside it:

```text
~/.example-tool/packages/   only this account can open it
  installed/                the signed package installed now
  previous/                 the signed package before it
     each: example-tool-darwin-arm64.tar.gz, its .sha256, install.sh, manifest.json
```

Whenever `previous/` holds one, the line right under "… is installed." puts it
back, pasted as it is:

```text
To go back to 1.2.0 (0123456789ab), the app only and never its data: bash ~/.example-tool/packages/previous/install.sh --from ~/.example-tool/packages/previous/example-tool-darwin-arm64.tar.gz
```

It reads `1.2.0 (0123456789ab, uncommitted changes)` for a build with changes,
and its paths are quoted when they need it. Nothing is built or signed again, no
approval is asked, and it works when the installed command won't start. The kept
`install.sh` is the one that installed that package, since a newer one may refuse
it (a program it lacks, another pin). The build it leaves is then the way back, so
the next line goes forward again. An install that fails once files have begun to
change ends with the same line for the package that was there, in `installed/`.

- **What pushes one out:** only another signed build. The same package again, or
  the same clean commit packaged again, takes the place of its own older copy.
  One signed ad hoc is never kept, and the last signed one stays the way back
  through any number of them. A release is not kept, since GitHub has it: over a
  local install, that one is its way back; over another release, there is none,
  and `APP update --version X.Y.Z` installs an older one.
- **What isn't kept says so:** "This package couldn't be kept in
  ~/.example-tool/packages, so the next install can't offer a way back to it."
  The install stands. It is so when there is no room, when something else is
  where the folder goes or the folder can't be changed, for an `install.sh` piped
  in with `--from`, which has no file to keep, and while another install is
  keeping one. `previous/` is still right then, unless nothing in the folder can
  be changed, or another install was at work there.
- **Two installs at once:** neither waits for the other or fails for the packages
  kept. Only one touches them, so none is ever part one build and part another,
  and the other says its own couldn't be kept.
- **An install stopped partway** (a signal, a machine that went down) leaves each
  package kept before it whole, but the one it was pushing out, once its own is
  recorded. The next install finishes what it left.
- **It restores programs, not data.** Where the build left behind moved its store
  to a form the older one can't read, going back doesn't move it again: an app
  with such a store checks it before a person goes back.
- **An `install.sh` from before packages were kept** keeps nothing. After one has
  installed another build, the next install drops both packages rather than offer
  one that isn't what it replaced; after one has gone back to `previous/`, that is
  still known. The first install onto this release has nothing behind it.
- **Packages kept by hand** don't belong in `installed/` or `previous/`, and an
  app that keeps them there should stop. A folder there with a `manifest.json`
  counts as the installer's own: offered, and removed in time, whoever made it.
  One without is never offered and never removed: it stays where it is until its
  place is needed, then is moved whole to `packages/by-hand-N`. Any other file
  beside a package goes where that goes, and to `by-hand-N` once it is removed.

Deleting `packages/` is always safe for the app, but what is in a `by-hand-N`
there is the person's own, perhaps their only copy. Removing the app's folder
removes it all. Neither an update that says "up to date" nor the doctor looks
in `packages/`.

**A test's install never reaches this account's own home.** Every spec and
test harness sets `RK_SANDBOX` (`rk_sandbox_home` exports it, and
`test/installer` and `bin/install-test` set it): the installer then refuses,
before touching anything, unless `HOME` is a sandbox, never this account's
own home, which it reads from the password database (bash's `~name` for `id
-un`), never from `HOME`. And an app whose own commands read their root from
a variable names it, `RK_ROOT_VAR=EXAMPLE_TOOL_ROOT` in `install.app.sh`: set
to anything but `RK_ROOT_DIR` (a trailing `/` aside, so `$HOME/.example-tool/`
is the same), as a test that sandboxed the app's root and
not `HOME` sets it, the install is refused, naming the variable. So a spec
that runs a stale update, which fetches and runs `install.sh`, can't replace
the live app with an old release. An install with neither, a person's own,
goes on as ever. A test that sets neither and runs its build's update with
the real `HOME` is refused before the installer, by `releasekit-update`
itself ("`releasekit-update`, every app's `update`"). `RK_ROOT_DIR` is the app's default, under `HOME`, never read
from that variable.

**No app runs its doctor after an install;** the doctor is on demand only,
and an app's `rk_after_install` never runs it. The installer's own checks
cover what matters right after an install: the record, written last from the
archive it verified; each artifact's signer against the pin, the installer's
own or, without one, the one the archive's manifest records, which the record
keeps (an archive signed otherwise is refused before anything is installed);
each privacy grant ("A privacy grant the app holds"); and, with
`RK_LAUNCH_SERVICES=true`, each bundle registered at its path, the Xcode
builds' copies unregistered, and any other copy by its name still on disk,
which can open in its place, named in a line: "Another APP.app is registered
at PATH and may open in its place; remove it, or run lsregister -u on it".

Both hooks read `RK_FIRST_INSTALL`, `true` when nothing of the app's was
there before (no record, and none of its binaries, helpers or bundles at
their places), and `RK_PREVIOUS_VERSION`, the record's version, empty without
one. Neither hook words the closing lines, which are the kit's, the same in
every app, after `rk_after_install` (above): a bundle a copy of which still
runs the build from before the install is restarted through
`RK_LAUNCH_AGENT`, and said restarted only once its old processes have ended
("Restarted APP, so it runs the version just installed."), or, with no
launch agent, when `launchctl` fails or when an old process outlasts the
wait, named as needing a restart now ("APP is still running the build from
before this install …: restart APP now, or the two stay mismatched."), then
"Restart APP with: COMMAND" when the app sets `RK_RESTART_COMMAND`; any
other is "Open APP with: …". The binary a launch agent runs
(`RK_LAUNCH_AGENT_BINARY`) is restarted and said the same way, so an app
whose agent runs a binary drops its own restart and its own words about it,
and so is each of its other launch agents (`RK_EXTRA_LAUNCH_AGENTS`), by its
own name and command.

**The app's own last line goes in `rk_next_step`,** which runs after the
closing lines, last of all, in a subshell under `set -e`, its status
ignored. So a line saying what to do next ("This machine is set up; there's
nothing more to do.") never reads before one saying the app must be
restarted now, which it would contradict. It reads what the other two hooks
do, and `RK_RESTART_NEEDED`, `true` once a closing line said the app (or a
bundle of it, or another of its launch agents) must be restarted now, else
`false`, so its words can agree:
"Once APP restarts, …". Every app gets the same order, one with no bundle
too. A line printed from `rk_after_install` still comes before the closing
lines, so an app's next step moves out of it.
A latest release without the archive, as while one is being published, is
refused with "the latest NAME release has no ASSET; if one is being
published, try again in a few minutes".

A preview (`--preview`) ends "Preview only: nothing was changed. Run without
--preview to install." Whatever runs `install.sh` may name the command that
installs what the preview showed in `RK_INSTALL_RERUN`, in its environment, and
the line then reads "Run COMMAND to install." `releasekit-update` does so; an
`install.app.sh` never sets it, and a value holding a control character is
ignored. An installer that doesn't read it ignores it, where an option it
didn't know would refuse.

**A repository that is renamed.** The installer takes a release whose update
settings (the manifest's `update`) are those of `RK_REPO`; any other is refused,
nothing installed: "ASSET is not a release archive of APP (its update settings
aren't those of OWNER/NAME)". So the app that changes `RK_REPO` names what it was
in the same commit, `RK_FORMER_REPOS="example/old-name"`, each former name a word.
Then:

- an install from before the rename updates as ever, as GitHub sends the old name on
  to the new one, and the release it installs is recorded under the new;
- a release made under an old name still installs, the latest until the next one
  is made, and any older one with `APP update --version X.Y.Z`. Its record is its
  manifest but for the repository, which is `RK_REPO`'s name;
- `APP update --local` takes a checkout from after the rename, which names both.

GitHub sends the old name on only while no repository has it, so never give it to
another. A package kept for the way back goes back with the `install.sh` it came
with, and so records the name that one had. An app with no `releasekit-update`, and
so no such settings, names none.

An app may keep its own `install.sh` instead, as long as it keeps
`RULES.md`; it says so with `installer=own`, and bin/vendor then leaves out
`install-core.sh` and assembles nothing. Its `update` is never its own:
every app ships `releasekit-update`, and its `update` only forwards to it
("`releasekit-update`, every app's `update`").

### A privacy grant the app holds

macOS ties a privacy grant a bundle holds (Full Disk Access, say) to the
signature it was given for. When the signature changes (an ad hoc build
installed over a signed one, or a new release identity), macOS stops
matching the grant without a word: its switch in System Settings reads off,
and the app is asked again. An app whose bundle holds such a grant says so in
`install.app.sh`:

```bash
RK_PRIVACY_GRANTS="full-disk-access"
```

After an install, once `rk_after_install` has run and before the closing
lines ("The installer"), the assembled installer reads the last half
hour of the privacy log (`log show`, which asks for no permission) for macOS's
privacy service, `tccd`, failing to match the grant to each bundle it
installed, by its `CFBundleIdentifier` (`Failed to match existing code
requirement for subject ID and service kTCCServiceSystemPolicyAllFiles`). A
read takes seconds, so it reads the log once, for every bundle and grant
together, and for each failure it finds says one line:

```text
Full Disk Access for Example Tool is stale: macOS no longer matches it to Example Tool's signature. Renew it in System Settings › Privacy & Security › Full Disk Access: remove Example Tool, add ~/Applications/Example.app back, and switch it on.
```

Only a failure newer than the install before this one counts: an older
failure was about another signature. The log's local times are compared with
the install record's. The doctor's `ok` line says "no failed match since it
was installed".

The install is the stale line's one owner on an install or an update, never
the doctor too. No app's hook runs the doctor ("The installer"), and should
one still, the installer guards it: while `rk_before_record` and
`rk_after_install` run, the
installer sets `RK_INSTALL_OWNS_PRIVACY=true` in their environment, so an
app's doctor that a hook runs (`releasekit-update --doctor` inside it) leaves
the grants to the install, which says any stale one itself once its hooks
are done. The line is said once, and the log read once, whatever runs the
doctor. No app sets it.
It never changes the grant itself. It says nothing when the log shows no
such failure or can't be read, and reads nothing under `--no-register`, the
sandbox's flag, so the installer test never reads it. A failure is logged
once the app has run under the new signature, so a grant this very install
leaves stale is named by the next one. `full-disk-access` is the one grant it
knows; any other word is refused before anything is installed.
`RK_PRIVACY_LOG` stands in for `/usr/bin/log` in ReleaseKit's own tests
alone; no app sets it. An app that keeps its own `install.sh` keeps its own
check.

`bin/package` records the grants in the manifest, `"privacy_grants":
"full-disk-access"`, from `RK_PRIVACY_GRANTS` where it sees it or, unset
there, from an assembled installer's `install.app.sh`, and refuses a word it
doesn't know. So `releasekit-update --doctor` reads the same log the same
way, for each installed bundle and each grant the install record names, and
reports a stale grant as off in the installer's line, word for word, whenever
it runs: the app's name from the record's `update` settings (`display_name`,
`RK_DISPLAY_NAME`) for its one bundle, else each bundle's own, and the
bundle's path with `~` for the home folder. A record written before
`bin/package` recorded the name names each bundle by its own.

### Packaging

The app's `bin/package` sets its names, names its checks and its builds, says
where the builds leave what they made, and sources the core with its own
arguments:

```bash
#!/usr/bin/env bash
root="$(cd "$(dirname "$0")/.." && pwd)"
RK_TOOL="example-tool"
RK_ASSET="example-tool-darwin-arm64.tar.gz"
RK_BINARY_ID_PREFIX="com.example.example-tool"   # each binary: PREFIX.<its name>
# RK_MIN_MACOS and RK_ARCHS: set once, in install.app.sh, which this reads
# (with an assembled installer, RK_TOOL and RK_ASSET may be left to it too)
RK_TOOLS="swift"                                 # beyond the core's own tools
RK_PACKAGE_GATES="sweep specs-optimized"         # its checks, make targets
RK_PACKAGE_JOBS="tool-release app-release"       # its builds, make targets
rk_build() {                                     # prints the path of each thing they make
  echo "$root/tool/.build/release/example-tool"
  echo "$root/app/build/Build/Products/Release/Example Tool.app"
}
. "$root/bin/lib/signing.sh"                     # the app's signing settings, below
. "$root/vendor/ReleaseKit/scripts/package-core.sh" "$@"
```

and its Makefile holds the builds, phony, each into a folder of its own:

```make
.PHONY: tool-release app-release
tool-release:
	$(GH_GIT) $(RK_CLEAN_ENV) swift build --package-path tool -c release --product example-tool
app-release:
	$(MAKE) -C app -f Makefile release
```

`-f Makefile` stays in each line that runs another folder's: without it, in a
folder that lost its Makefile and kept a build, make takes the `build` folder for
the target, already made, and passes.

An artifact is a bare binary or a `.app` bundle. `rk_build` prints each one's
path; a bundle's `CFBundleIdentifier` must be `RK_BINARY_ID_PREFIX` or under
it. The core stamps each bundle's `Info.plist` in the archive, before it is
signed, so the app's builds only build: `CFBundleShortVersionString` and
`CFBundleVersion` are `VERSION`'s, and `RKBuildCommit` the commit it was
built from, the manifest's `commit`. It checks the stamp after signing, and
the release checks it again, against `VERSION` and the commit it releases. The core writes one
archive, `RK_TOOL/` holding `bin/<each binary>`, each bundle, whatever
`RK_STAGED_PATHS` stages, `VERSION`, `manifest.json` and the signed list of its
files ("The list of an archive's files"), and its `.sha256`.
`--local` allows a dirty tree, and a source or a package from outside the
repository ("An app built with Xcode"), and signs with the release identity, through
`op` or a key source, never falling back to ad hoc (`local_sign=op`, the
default), unless `local_sign=auto` lets it sign ad hoc without either;
`--sign op|adhoc` picks the signing, `--preflight` checks only the
machine and tools, `--toolchain` prints what a gate's record holds of
them, and `--xcode-components` checks only Xcode's components
(`RK_XCODE_COMPONENTS`, "In every app"). `test/sample-app` is a whole
app, with a bundle, whose few seconds of build `rk_build` runs itself.

**What ships doesn't say where it was built,** since a home folder holds its
account's name and a release can be public. In the copy it stages, before
anything is signed, the core takes the linker's list of sources and object files
out of each program (`strip -S`: functions keep their names, for a crash report,
and a dSYM made from the build still matches). Where a compiler wrote the app's
folder or this account's home into one, it puts as many characters that name
nothing, so an error message that names its source shows
`/____________/src/example-tool.swift:8`. A program with neither is staged as it
was built. The archive gives every file's owner as `root` and its group as
`wheel`, with no attribute or flag of the file's. What isn't a program is left
alone: a bundle's other files, and whatever `RK_STAGED_PATHS` stages.

**The list of an archive's files,** `files.sha256`, names each file beside its
programs and its bundles: `VERSION`, `manifest.json` and what was staged. The manifest
holds the signed programs' checksums, so both are made partway through the signing,
once the programs are signed, and the list is signed last, by the same identity, into
`files.sha256.signature` beside it: one signing, so no one is asked twice.
Its first line says what it is of, and each other line is a file's checksum, as
`shasum` prints it, or a link and where it leads:

```text
files of example-tool 1.2.3 (0123456789ab)
9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08  ./VERSION
60303ae22b998861bce3b28f33eec1be758a213c86c93c076dbe9f558c11c752  ./lib/key-source.sh
2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae  ./manifest.json
link  ./skills/one/README.md -> SKILL.md
```

The release holds the archive to it, and so does the installer ("The installer").
By hand: `codesign --verify --detached files.sha256.signature files.sha256`, in the
archive's folder. What no line can say is refused before the signing: a name or a
link's target with a control character, a `\` or a ` -> ` in it, a link that leads out
of the archive or to nothing, and anything that is no file, folder or link.

**The checks, the builds and the helper run side by side** through the kit's
runner ("Running checks side by side"), once the preflight, the tree, the
signing settings and gh's sign-in have passed: a job for each of
`RK_PACKAGE_GATES` (`make --no-print-directory TARGET` at the app's root)
that no gate's record says passed on this very tree ("A gate's record"),
each of `RK_PACKAGE_JOBS`, run the same way every time, `build`, which runs
`rk_build`, and `releasekit-update` when the app ships it.
The first failure stops the rest, each job keeps a log of its own, and
nothing is staged or signed unless every one passed:

```text
==> Packaging example-tool 1.2.0 (0123456789ab), signing: op
==> Passed before, on this same tree (commit 0123456789ab), so not run again: make sweep
==> Checking beside the build: make specs-optimized
==> Building: make tool-release, make app-release
==> Building ReleaseKit's releasekit-update
    build passed in 0 s
    releasekit-update passed in 6 s
    tool-release passed in 10 s
    specs-optimized passed in 12 s
    app-release passed in 50 s
5 jobs passed side by side in 50 s
==> Signing example-tool (op)
```

**An app's builds are package jobs,** make targets in `RK_PACKAGE_JOBS`, one
for each program or bundle, never a runner of the app's own. Unlike a gate, a
build is no check, so no gate's record ever spares one, and `make check`
having passed changes nothing for it. One that fails stops the others at once
and is named once, with its log:

```text
    build passed in 0 s
    app-release FAILED in 9 s (exit 2)
    tool-release stopped after 9 s

--- app-release failed; its log, 3 lines, /tmp/…/jobs/app-release.log:
…

1 of 3 jobs failed side by side in 9 s: app-release; stopped: tool-release. Logs: /tmp/…/jobs
bin/package: app-release failed; nothing was packaged or signed.
```

Each job's log is `$RK_LOG_DIR/jobs/TARGET.log`, a gate's too, which
`rk_after_build` may read; the folder goes once the package is written, and
stays when it fails.

- **`rk_build` only prints the paths of what they make,** relative to the
  app's root or whole. It runs beside them, as the `build` job, which so passes
  at once, and never looks at the files, which may be missing still or an
  earlier build's. The core reads the paths only once every job has passed,
  and refuses one that is no built binary or `.app` bundle then, naming it.
- **Every path it prints needs its target in `RK_PACKAGE_JOBS`, and each
  target must be phony** (`.PHONY` in the Makefile, and in any Makefile it
  hands the build to). Of a build that isn't the kit's, the core can't tell a file
  built just now from one an earlier build left: a path whose target isn't named,
  or whose target make takes for up to date, as it does one with no `.PHONY` and a
  file or folder of its name, ships that earlier build as this commit's.
- **Each build writes a folder of its own,** as any two jobs do.
- **Two builds from one generated project** must see that it is generated once,
  before either reads it, since each job is a make of its own, so a target both
  depend on would write it under the other. `releasekit-xcode.mk` does so for an
  Xcode project ("An app built with Xcode").
- **What a build of the kit's made ships only if this very run built it**
  (`releasekit-xcode.mk`). Each such build leaves a record beside its product,
  `.Example Tool.app.made`, naming the package it ran under, or none when it was
  run by hand, and the core reads it before it copies the product and after. So an
  app that another build of the checkout has swapped in, or is still writing, stops
  the package before anything is signed, and so does one whose target was left out
  of the jobs or did nothing:

  ```text
  bin/package: Example Tool.app isn't the one this package built: another build in this checkout took it, so package again.
    If nothing else was building here, none of RK_PACKAGE_JOBS built it: name its target there, and in .PHONY.
  ```

  A build of another kind beside it, Debug say, changes nothing. What has no record
  ships as it always did.
- **A job is no gate's target and no gate is a job,** so a target runs once.
  Neither may be `build` or `releasekit-update`, the run's own jobs.

`rk_build` runs in a subshell under `set -e`, its input `/dev/null`, its
stdout the list of artifacts and its stderr its log; `rk_say` reaches the
terminal from it as from any hook. An app with one short build may run it
there instead of naming a job. One that runs its builds there through a runner
of its own packages as it always did, its `rk_job` put back inside the `build`
job, since the kit's run defines one of its own; but a build that fails is
then said twice, by its runner and as `build`, and stops the gates and the
helper only once its own run has ended.

A tree with changes (`--local`) trusts no record, so every gate runs. Run by
`bin/release`, which has run the preflight already, `bin/package` skips it
("Releasing").

**A step of the app's own after the build** (a smoke run of what was built,
say, which wants a machine the builds no longer load) goes in
`rk_after_build`, never at the end of `rk_build`, which can't wait for the
other jobs. The core runs it once every job has ended, the builds and
`releasekit-update` all built and every gate passed, and before anything
is signed, so the slow jobs stay side by side and the step runs alone after
them. It is given each path `rk_build` printed, in its order, as its
arguments, and the built helper's path in `RK_UPDATE_BUILT`, exported (empty
when the app ships no helper):

```bash
rk_after_build() {                               # each artifact rk_build printed
  rk_say "Smoke-testing the release build"
  "$root/bin/smoke" --release "$1" --helper "$RK_UPDATE_BUILT"
}
```

It runs in a subshell under `set -e`, its input `/dev/null`, its output in
`after-build.log` under `RK_LOG_DIR`, shown only when it fails, and `rk_say`
reaching the terminal. A non-zero status stops the packaging with that
status, nothing signed: `bin/package: the app's own step after the build
failed; nothing was packaged or signed. Its log: PATH`.

**A build that only the step runs** (its smoke test's, say) is a package job
too, beside the others, though `rk_build` never prints it, since it isn't
shipped. Once every job has passed, the step runs it where the app's Makefile
put it; when one fails, `rk_after_build` never runs:

```bash
RK_PACKAGE_JOBS="tool-release app-release smoke-build"
rk_after_build() {
  rk_say "Smoke-testing the release build"
  "$root/.build/smoke/smoke" --release "$1" --helper "$RK_UPDATE_BUILT"
}
```

**Old code is refused.** Before anything is built, and before 1Password is asked,
`bin/package` fetches the branch the checkout is on from `origin` and refuses
when the checkout is behind it, with the one command that mends it. A landing
that pushes to `origin` from somewhere else leaves a checkout behind, and an
install from there would quietly go back to old code:

```text
bin/package: this checkout is 2 commits behind origin's development, so this would build old code; nothing was built. Run this, then try again:
    git -C /Users/example/my-app pull --ff-only origin development
```

With commits of its own as well, it says so, and the command is `pull --rebase
--autostash`, which keeps them.

- **Two branches are held to `origin`'s:** the release branch
  (`RK_RELEASE_BRANCH`, else `main`) and `development`, each to its own branch
  there. `development` is named because that is where work lands in an app whose
  `main` moves only at a release, as the git hooks have it, so it is the branch
  such an app is installed from. Any other branch and a detached HEAD go on, as
  does a branch `origin` doesn't have, a checkout with no `origin`, and a folder
  that is no git checkout. Uncommitted changes are allowed with `--local`, and
  marked, as ever.
- **Offline, an install still works:** when `origin` can't be asked, or hasn't
  answered in 30 seconds, it says so in a line and goes by the last fetch.
- **The fetch is the person's own,** by their own git sign-in, which is never
  asked for at the terminal. It moves `origin`'s branch in the checkout, brings no
  tag, and touches nothing else.
- **A test never asks,** and is never refused: a package under `RK_SANDBOX`,
  which `make install-test`, the sandbox an app's tests take and everything make
  runs all set. So a target that packages for real isn't held to this. Nor does a
  release's own package ask, as `bin/release` has held its commit to `origin`'s.

A push to a client device is held to the same ("A build on a client device").

**The checkout is read twice:** the commit it is on and whether its files are
that commit's own (`git status --porcelain` empty, untracked files included
whatever the person's git settings show, as a gate's record reads the tree),
before anything builds and again just before the signing, once every job and
`rk_after_build` have ended and what they built, and each of
`RK_STAGED_PATHS`, is copied for the archive. So an edit or a commit someone
else makes in it during a build of minutes never ships marked clean. A package
to be signed with the release identity, a release or a `--local` one that began
with no changes, is refused before the key is asked for, naming what changed:

```text
bin/package: the checkout changed while it was being built, so what was built isn't commit 0123456789ab; nothing was packaged or signed. Since it began:
    now on commit ba9876543210
     M src/example-tool.swift
  Package again with nothing else writing in the checkout. If nothing else was, the app's own build or checks did: have git ignore a new file they write, and commit a tracked one as they write it.
```

A `--local` package signed ad hoc goes on, marked as one of a checkout with
uncommitted changes, on the commit it began on (`"dirty": true` in the
manifest), a commit made meanwhile included, since what was built is neither's:

```text
==> The checkout changed while it was being built, so this is marked as 0123456789ab with uncommitted changes. Since it began:
     M src/example-tool.swift
```

A `--local` package that began with changes is marked so already, and is signed
either way, nothing more said: that is how `APP update --local` installs work in
progress. So
whatever the app's build and checks write in the checkout is ignored by git,
or comes out the same as what is committed (a project's generated
`Info.plist`, a lockfile). An edit undone before the second look isn't seen.

Nor does a package see one made after it, while the signing waits for an
approval, say. That touches nothing that ships but what is read from the
checkout only then: each `RK_ENTITLEMENTS` plist and `releasekit.conf`, as the
code is signed. So leave those as they are until the package is written. A release
looks once more before it publishes, and refuses an edit to any file that is still there ("Releasing").

**`RK_INSTALL_TEST` tells the hooks and jobs which run this is:** `true` in
the run `make install-test` starts, `false` in every other, a real package
and a release included, whatever the environment held. `rk_build`,
`rk_after_build` and each package job read it, so a step only a release
needs, its smoke test say, may stand aside in the install test, which checks
the installer, not the build:

```bash
rk_after_build() {
  [[ "$RK_INSTALL_TEST" != true ]] || return 0   # every real package runs it
  "$root/.build/smoke/smoke" --release "$1"
}
```

`bin/install-test` names its own process in `RK_INSTALL_TEST_RUN`, and
`bin/package` sets `true` only when that is its parent and it packages
`--local`; no app sets either.

**Every build aims at `RK_MIN_MACOS`:** `bin/package` exports
`MACOSX_DEPLOYMENT_TARGET` as `RK_MIN_MACOS.0` (`15.0`), replacing any value
the environment held, before its preflight, so its hooks, gates, jobs and
`rk_build` all run with it. clang reads it whenever its command line names no
macOS of its own, and so does every build that links through it, so a program
built on a newer macOS than the app runs on is built for the older one, and
the app keeps no pin of its own. It doesn't reach every build (MEASURED,
macOS 26.6, Apple clang 21, GNU Make 3.81 and Swift 6.4.4, but for Xcode):

- `swift build` follows the package's own `platforms` floor in
  `Package.swift`, whatever the variable says, unless a triple names another;
- an Xcode project's own deployment target outranks the environment
  (inferred from the order Xcode reads its build settings in, not measured);
- builds outside `bin/package` (a developer install, the app's specs, a
  `make` run by hand) don't get it, and are built for the machine that builds
  them unless they name a macOS themselves;
- a Makefile that sets `MACOSX_DEPLOYMENT_TARGET` with `=` beats the
  environment, so its own value reaches the build, where one set with `?=`
  takes `bin/package`'s; clang's own `-mmacosx-version-min` beats it too.
  Set with `?=`, it still never goes in `RK_GATE_VARIABLES`: `bin/package`
  would find its own value set, and refuse every run.

Those floors stay the app's own, and with `RK_ARCHS` set, packaging and the
release still refuse any slice built for a newer macOS than `RK_MIN_MACOS`
("Names").

The manifest records how it was signed, `"signing": "op"` or `"adhoc"`, and,
signed with the release identity, that identity's pin, the SHA-1 signing held
its certificate to (`RK_RELEASE_SHA1`, or `RK_CERTIFICATE`'s), as
`"certificate_sha1": "SHA1"` on the next line; an ad hoc build records none.
An install keeps it in its record, and `releasekit-update --doctor` holds
each signer to it. The release refuses an archive whose pin isn't its own.
The manifest records each artifact. One binary's checksum is
`binary_sha256`, several are `binaries_sha256` (`name:sha256` pairs), and each
bundle is a line of `bundles`, with its name, identifier, version and
checksum: SHA-256 over one line for each file and link in it, sorted by path,
`<file's SHA-256> ./<path>` or `link ./<path> -> <target>`. Three more are
the manifest's own, after the checksums, each one line:

- `"archs": "arm64 x86_64"`, a string of `RK_ARCHS`'s words in its order
  (`"arm64"` unset);
- `"min_macos": "15"`, `RK_MIN_MACOS` as the app sets it, a whole major
  version (anything else is refused);
- `"binary_versions": {"example-tool": "1.2.0", "example-other": "0.3.1"}`,
  by name, whenever `bin/` holds `RK_TOOL`: `RK_TOOL`'s is `VERSION`'s,
  another binary's what the app's `rk_binary_version NAME` prints (`X.Y.Z`),
  and a binary it prints nothing for, a helper, or every other one without
  the hook, isn't listed.

The release verifies each against the app's settings and asks each listed
binary its `--version`, and the installer refuses a machine the archive's own
`archs` or `min_macos` rules out ("this archive runs on arm64 only; this
machine is x86_64. Nothing was installed."). With `releasekit-update` among `RK_HELPERS`, `update` holds its
settings, one line of JSON ("`releasekit-update`, every app's
`update`"); then come the app's own fields, then `bundles`.

### An app built with Xcode

An app with an XcodeGen `project.yml` keeps no build lines of its own. The whole
Makefile beside `project.yml`, for an app that only builds:

```make
RK_XCODE_APP = Example Tool
include ../vendor/ReleaseKit/releasekit-xcode.mk
```

and with a smoke test, whose own target says how it is run:

```make
RK_XCODE_APP = Example Tool
RK_XCODE_SCHEME = ExampleApp
include ../vendor/ReleaseKit/releasekit-xcode.mk

.PHONY: smoke check
smoke:
	$(call rk_xcode_build,ExampleSmoke,Debug) --run $(RK_XCODE_PRODUCTS)/Debug/ExampleSmoke "$(abspath ../fixtures/export.json)"
check: build smoke
```

| Target | What it does |
|---|---|
| `build` (the default) | the app, Debug, for this machine |
| `release` | the app, Release, for the architectures `install.app.sh`'s `RK_ARCHS` lists |
| `generate` | the Xcode project alone, to open in Xcode. A build does it too |
| `clean` | takes the built apps out of Launch Services, then removes `build` |

| Setting | Default | What it is |
|---|---|---|
| `RK_XCODE_APP` | required | the bundle's name, without `.app` |
| `RK_XCODE_SCHEME` | `RK_XCODE_APP` | the app's scheme |

Each goes before or after the `include`, and the environment sets neither. There
are no others, since the rest is said once already: the version in `VERSION`, the
architectures in `install.app.sh`, Xcode's components in `bin/package`
(`RK_XCODE_COMPONENTS`), and whether packages are fetched in the project XcodeGen
makes.

- **Another scheme:** `$(call rk_xcode_build,SCHEME,Debug|Release[,PRODUCT...[,FOLDER]])`.
  `PRODUCT` is each program it makes (by default one named as the scheme), and
  `FOLDER` a folder under `build/`, for a build that runs beside another.
  `$(RK_XCODE_PRODUCTS)` is `build/Build/Products`, and a `FOLDER`'s is
  `build/FOLDER/Build/Products`.
- **`--run COMMAND` runs what was built, on the same line,** and the next build in
  that folder waits until it has ended. On a line of its own it isn't waited for,
  and that build, which removes what it is about to make, can take the program
  away from under it. `COMMAND` can't build into its own folder, nor can anything a
  build of its own runs. Several commands
  go in a target of their own: `--run make --no-print-directory smoke-run`.
  A target that only runs what an earlier one built starts
  `$(call rk_xcode_run[,FOLDER[,Release]])`. A build that waits says so, on a package's
  terminal too, where its log isn't shown:

  ```text
  Waiting for another build into ExampleApp/build in this checkout
  ```

- **Name such a target in `.PHONY`:** beside a folder named `Smoke`, make takes
  `smoke` for a file that is up to date, and runs nothing.

**What is at a product's path is this build's, or nothing.** The last one is
removed first, and what a failed or stopped build left goes too:

```text
xcode-build: the last build's Example Tool.app was removed before this one began, and this one didn't pass, so there's none in ExampleApp/build/Build/Products/Debug until a build passes.
```

- **Each app is out of Launch Services** before it is removed and again as soon as
  Xcode, which registers each one it builds, is done, so a development build is
  never opened in the installed copy's place.
- **A build killed before it has cleaned up leaves its app,** at its path and in
  Launch Services, until the next build or `make clean`: one ended by `kill -9`, or
  one that a package stops because another of its jobs failed and that takes longer
  than the runner's 2 seconds to clean up, as it may on a busy machine ("Running
  checks side by side"). No package ships it ("Packaging").
- **A build that passes and made nothing, or another name, fails.**
- **A mistake in the app's JavaScript stops an app's build** before Xcode starts
  ("JavaScript in an app").
- **A running app is never removed:** the build is refused, naming it, its path and
  the process. Any program in it counts, a helper too, but only one running from
  that very folder.
- **Xcode's files in `build` are this checkout's own.** In a folder with no record
  of its checkout, or another's, they are removed once, the apps among them
  named. A folder of the app's own in `build` stays.
- **Nothing outside `build` is touched:** a link where a build would write, `build`
  itself or a folder Xcode makes in it, refuses the build, and one in place of the
  app is removed by itself, what it leads to left as it is.
- **It saves no credential:** every build is behind `bin/clean-env` and looked
  through by `test/saved-env` ("What a build is given").

**Sources and packages beside the app's folder** go in `project.yml` by their path
(`../Shared`, `path: ../SharedKit`). The project is made again when a file there
comes or goes, and Xcode compiles what changed. A gate's record is of the whole
repository, so a change there ends it. **A package outside the repository**
(`path: ../../OtherPackage`, to try a change in it) is in neither: git sees no
change there, so a check's record still holds, and a package is marked as a clean
commit though it holds code no commit has. Every build says so, on a package's
terminal too:

```text
xcode-build: this builds from ../../OtherPackage, outside this repository: no check's record and no package's commit says what was in it
```

It says the same of a source file or folder there, of a link to one, in the app's
sources or in a package of the repository's, and of a package that one of those
takes in turn, which is known once Xcode has built. The repository is git's, so a
folder higher in it than the one that holds `vendor` is within. A file that only a
build setting or a script of the app's names isn't seen.

**A release takes none of it,** nor does a build signed ahead for one: the package
stops before the approval is asked for, naming each.

```text
xcode-build: this builds from ../../OtherPackage, outside this repository, and a release, or a build signed ahead for one, takes nothing from there: no commit says what was in it. Bring it into the repository, or name a version of it that is published.
```

What tells them apart is `--local`. `bin/package --local`, which `APP update
--local` runs, packages a person's checkout and lets it through, saying so;
without `--local` a package is a release's, or signed ahead for one. So a script
that signs a build ahead leaves `--local` out. `bin/package` tells its builds
which it is in `RK_PACKAGE_OUTSIDE`, `refused` or `allowed`, whatever the shell
says; no app sets it.

**A tracked `Package.resolved`:** Xcode rewrites it when `project.yml` asks for
another version, so a commit that moves a package carries that file too. One left
out stops the package once it is built, before anything is signed ("Packaging").

**A new app's first files,** from which `make -C ExampleApp` builds before there is a
`bin/package`:

```text
VERSION                       0.1.0
install.app.sh                RK_TOOL, RK_ARCHS and the rest ("The installer")
vendor/ReleaseKit/            written by bin/vendor
ExampleApp/project.yml        below
ExampleApp/ExampleApp/        the Swift
ExampleApp/Makefile           the two lines above, and RK_XCODE_SCHEME = ExampleApp
.gitignore                    ExampleApp/build/ and ExampleApp/*.xcodeproj/
```

```yaml
name: ExampleApp
options:
  deploymentTarget:
    macOS: "15.0"
targets:
  ExampleApp:
    type: application
    platform: macOS
    sources: [ExampleApp]
    info:
      path: ExampleApp/Info.plist
      properties:
        CFBundleShortVersionString: $(MARKETING_VERSION)
    settings:
      base:
        PRODUCT_NAME: Example Tool
        PRODUCT_BUNDLE_IDENTIFIER: com.example.example-tool
```

Then the root Makefile, beside `releasekit.mk`'s `include`:

```make
.PHONY: app-build app-release app-clean
app-build app-release app-clean: app-%: ; $(MAKE) -C ExampleApp -f Makefile $*
RK_BUILDS_app-check = app-build
```

With a smoke test, its build goes with the app's and its run among the tests:

```make
# ExampleApp/Makefile
.PHONY: smoke-build smoke-built
smoke-build: ; $(call rk_xcode_build,ExampleSmoke,Debug)
smoke-built: ; $(call rk_xcode_run) $(RK_XCODE_PRODUCTS)/Debug/ExampleSmoke "$(abspath ../fixtures/export.json)"

# Makefile
.PHONY: app-check-build app-smoke-run
app-check-build: ; $(MAKE) -C ExampleApp -f Makefile build smoke-build
app-smoke-run:   ; $(MAKE) -C ExampleApp -f Makefile smoke-built
RK_BUILDS_app-check = app-check-build
RK_TESTS_app-check = app-smoke-run
```

`rk_xcode_run` refuses there unless this check's own build made what is in the
folder, Debug; a Release one is `$(call rk_xcode_run,FOLDER,Release)`. Keep each
`-f Makefile` ("Packaging").

and `bin/package`:

```bash
RK_TOOLS="xcodebuild xcodegen"
RK_PACKAGE_JOBS="app-release"
rk_build() { echo "$root/ExampleApp/build/Build/Products/Release/Example Tool.app"; }
```

### JavaScript in an app

Xcode takes JavaScript held in a Swift string for plain text, so a mistake in it
shows only when a page runs it. Mark each such string with a line of its own
above its declaration:

```swift
enum PageScripts {
    // js-validate
    static let show = """
    document.getElementById(\(id)).scrollIntoView();
    """
}
```

Before each app build, `scripts/js-check` reads the folder that holds
`project.yml`, and each source and package the project takes from beside it, and
says how many scripts it checked. An app sets nothing up, and can't turn it off:
one with no script passes and says 0. A mistake stops the build, with no app at
its path:

```text
ExampleApp/PageScripts.swift:4: show: SyntaxError: Unexpected token ';'
    document.getElementById(\(id)).scrollIntoView(;
js-check: 1 script checked, mistakes found: 1
```

- **What it reads:** each marked `"""` string, with any opened on its closing
  line (`""" + """`), and each `.js` file but a `.min.js`. Not what is in a
  `node_modules`, a `*.xcodeproj`, a name starting with a dot or the app folder's
  own `build`.
- **What it doesn't read:** `.mjs`, `.cjs`, `.html` and `.JS` files, and a
  package beside the app's folder that only another package takes.
- **How:** the string is read as Swift makes it, then parsed by JavaScriptCore,
  the engine a web view runs, and never run. So it
  finds mistakes of syntax alone.
- **As a page's script,** not a module or a function's body: `import`, `export`,
  and a `return` or `await` outside a function are refused.
- **`\(…)` is read as `0`,** so put one where a value can stand:
  `window[\(name)]`, not `window.\(name)`. A `"""` string or a `/* ) */` comment
  inside one isn't read, and fails.
- **A mark it can't read fails:** one written another way (`js_validate`,
  `validate-js`) or beside code, one on a `#"""` string, and one with no `"""`
  string within the three lines below it, before a second `let`, `var` or
  `func`. Put a mark named in a sentence in backticks.
- **Some it doesn't see at all:** a misspelt one (`js-valdate`), one in
  backticks, and one on a line of a `/* */` block with no `*`. Only the count
  shows it.
- **In a file with a marked script, every other `"""` string that is JavaScript
  must be marked too:** one that parses and holds a `;`, `(` or `=`. Marking it
  passes. A `#"""` string isn't looked at.
- **A script with no mark passes if it doesn't parse,** since it can't be told
  from HTML: a new one, say, or a broken `#else` copy.

`vendor/ReleaseKit/scripts/js-check --list`, in the folder that holds
`project.yml`, names each script it finds there. Name a folder beside it too with
`js-check --list . ../Shared`.

### Fetching private packages

A build borrows `gh`'s GitHub sign-in for itself alone, and this is the one
way it does. Before the app's checks and build, `bin/package` exports for that
process only, after any `GIT_CONFIG_COUNT` entries already set, which stay:

```bash
GIT_CONFIG_COUNT=3                                      # with none set before
GIT_CONFIG_KEY_0=credential.https://github.com.helper
GIT_CONFIG_VALUE_0=                                     # no keychain helper
GIT_CONFIG_KEY_1=credential.https://github.com.helper
GIT_CONFIG_VALUE_1="!HOME='/Users/name' gh auth git-credential"  # the real home
GIT_CONFIG_KEY_2=credential.https://github.com.helper
GIT_CONFIG_VALUE_2="!f() { …; }; f"                     # asked when gh gave none: says to sign in
GIT_TERMINAL_PROMPT=0                                   # fail, never prompt
```

`gh` runs with `HOME` the user's real home, for `gh auth status` and for git
alike, whatever `HOME` the build has, so a build under a sandboxed `HOME`
(a signing spec's, say) still uses `gh`'s own sign-in and never a token. The
real home comes from the password database (bash's `~name` for the name
`id -un` gives), never from `HOME`, single-quoted so spaces and quotes hold;
the rest of `gh`'s environment is the build's. `RK_REAL_HOME` replaces it for
ReleaseKit's own tests only; no app sets it. A home it can't find refuses,
as does a user name that starts with `-` or is all digits, which bash would
read as another folder. Called again when its three entries are already the last
ones, it adds nothing.

**Signed in, the sign-in is always lent,** and no app, setting or variable turns
that off. **Without one the build goes on all the same,** so anyone can build an
app whose packages are public, and anyone offline who has them already. It is said
in one line, and GitHub is asked with no sign-in, never the keychain:

| | What is said, and what happens |
|---|---|
| Signed in | Nothing. A package that wants the sign-in gets it |
| Signed out, or no `gh` | `make: gh isn't signed in, so this goes on with no GitHub sign-in: a private package can't be fetched` (or `gh isn't installed`). Then a package GitHub won't give fails the build, and the error holds `GitHub wants a sign-in for this, and gh has none it takes. Run: gh auth login` |
| Signed in through `GH_TOKEN` or `GITHUB_TOKEN` alone | As signed out: no build is given either, so `gh` would have none to lend |
| Signed in, and GitHub no longer takes it | The same error, where a package wants it |
| Offline | Nothing of a sign-in. What isn't here already fails with git's own words, `Could not resolve host` |

A release still needs `gh` signed in ("Releasing"). No git
config file is written, so `gh auth setup-git` isn't needed, and no token is
printed. The helper is `rk_git_credentials_from_gh` in
`scripts/git-credentials.sh`, and needs bash. `releasekit.mk` sets `GH_GIT` to
it, which an app's Makefile puts in front of each build command:

```make
build:
	$(GH_GIT) $(RK_CLEAN_ENV) swift build -c release
```

### What a build is given

`xcodebuild`, `swift build` and `swift test` save the environment they are
given in their build folders: `xcodebuild` in its build description's
attachments, SwiftPM in a file for each plugin it compiles
(`plugins/cache/NAME-state.json`). A credential a shell exports is saved with
the rest, and stays until the folder is deleted. So each of those commands
starts behind `bin/clean-env`, which gives it a short list of variables and
nothing else:

```make
build:
	$(GH_GIT) $(RK_CLEAN_ENV) swift build -c release
```

An app on `releasekit-xcode.mk` writes none of this: its builds start behind
it already ("An app built with Xcode"). `RK_CLEAN_ENV` is `releasekit.mk`'s; a
script, or a Makefile that doesn't include it, names
`vendor/ReleaseKit/bin/clean-env` itself. It goes right in front of the tool,
after `GH_GIT`, whose sign-in it passes on, and never earlier: every bash
script started on the way loads `BASH_ENV`'s file, which may export the
credentials again. It is started as a command of its own, never as `bash
clean-env`, which it refuses for the same reason. `bin/package` builds
`releasekit-update` behind it. Signing, installing and releasing run outside
it and keep their variables.

It keeps, each as given:

- `HOME`, `USER`, `LOGNAME`, `SHELL`, `PATH`, `TMPDIR`, `LANG`, `LC_ALL` and
  `LC_CTYPE`;
- `DEVELOPER_DIR`, `TOOLCHAINS`, `SDKROOT` and `MACOSX_DEPLOYMENT_TARGET`,
  since a build without them quietly makes something else;
- `GH_CONFIG_DIR`, `XDG_CONFIG_HOME`, `GIT_TERMINAL_PROMPT` and the entries of
  `GIT_CONFIG_COUNT` that lend `gh`'s sign-in ("Fetching private packages"),
  which hold commands, never a token. Any other entry may hold one (a
  header, a URL), so it is left out, and one line says how many were.
  `GIT_CONFIG_COUNT` in `RK_CLEAN_KEEP` keeps them all;
- `RK_SANDBOX`, the marker that keeps a test's install out of this account's
  own home;
- `CLAUDECODE`, which Claude Code sets in every shell it runs, so what a build
  starts is still known as an agent's, and refused a live install or a release
  no person approved;
- `NSUnbufferedIO`, which `bin/two-stage` sets for its tests alone;
- each variable `RK_CLEAN_KEEP` names.

Anything else that steers a build is left out too: `XCODE_XCCONFIG_FILE`,
`SWIFT_EXEC`, or a tool manager's own settings, say. A build that needs one
names it in `RK_CLEAN_KEEP`, or is given it in the command's own line,
`$(RK_CLEAN_ENV) NAME=VALUE xcodebuild …`. **Neither is ever for a secret:**
what is kept is saved to disk, and shows in `ps`. A proxy (`HTTPS_PROXY`)
isn't kept, since its URL may hold a password: name it in `RK_CLEAN_KEEP`
where it holds none, and give one that does to git's own `http.proxy`, which
`HOME` still reaches.

**Specs run by `swift test` get the short list too.** One that reads a
variable finds it unset, and a spec that skips itself without its variable
then skips, passing. So a variable set on the command moves after the wrapper
(`$(RK_CLEAN_ENV) EXAMPLE_LIVE_TESTS=1 swift test`), and those a program in
front of it exports (a test server's address, say) are named in
`RK_CLEAN_KEEP`.

A script the build runs partway through (an Xcode phase, a package's plugin)
gets the same short list, with no `BASH_ENV`, `ENV` or `ZDOTDIR` to load
anything from. A zsh script still loads `~/.zshenv`, which `HOME` leads it to,
so a credential doesn't belong there. `crystal build`, `swiftc` and a script
run by `swift FILE.swift` keep no build folder of this kind and need no
wrapper.

**`vendor/ReleaseKit/bin/check` fails on a line that starts a build without
it,** by reading the app's files alone, through
`vendor/ReleaseKit/scripts/build-lines`:

- **Which files:** those git tracks that are a Makefile or `*.mk`, a shell
  script by its name or first line, or a CI file (`.github/`, `.circleci/`,
  `.gitlab-ci.yml`), but nothing in a folder named `vendor`, whose files are
  another repository's to fix.
- **What a build is:** `swift build`, `swift test` and `swift run`, and every
  `xcodebuild` but one that asks something (`-version`, `-list`,
  `-showComponent` and the like) or only cleans, which save nothing. A comment,
  a quoted message, a here-document and the words of an `echo` or a `grep` are
  none.
- **What covers it:** `clean-env` earlier in the same command, with anything
  between. A variable counts as what it holds, where it is used: `$(CLEAN_ENV)
  $(SWIFT_BUILD)` is covered, whatever their names, and `$(SWIFT_BUILD)` alone
  isn't.

Where the text can't say, it leans to naming the line: `xcodebuild $(ARGS)` is
a build, and so is a line that only a `clean-env` in another file covers. A
line meant to go without it, a test's stand-in or a machine that holds no
credential, says why, at its end or in a comment right above, and a mark on a
variable holds for every line that uses it:

```make
# RK_NO_CLEAN_ENV: a stand-in swift, which saves nothing
	swift build
```

A mark with no reason, or that leaves nothing out, is refused. What it can't
see passes: a command kept in a quoted string that something else runs, one put
together as it runs (`swift "$1"`), and one in a file of another kind, a Swift
or a Ruby script's. A variable named `clean_env` whose value a script takes from
outside is taken at its word. `vendor/ReleaseKit/scripts/build-lines --list .`
prints every build line it sees, and how each is covered.

**The app's check of its build proves it,** through
`vendor/ReleaseKit/test/saved-env FOLDER... -- COMMAND`, which every build of
`releasekit-xcode.mk`'s goes through:

```make
program-check:
	@$(GH_GIT) vendor/ReleaseKit/test/saved-env .build -- $(RK_CLEAN_ENV) swift build
```

It goes around the build itself, never a `$(MAKE)`: make runs a line that holds
`$(MAKE)` even under `make -n`, where nothing is built, so `saved-env` would
find nothing written and fail.

It runs the command with a value made up for the run in one more variable,
then looks for that value in every file written in each folder since, as text,
in UTF-16 and in gzip files. It passes when none holds it, and otherwise
exits 1, naming each file and never what it holds. A folder nothing was
written in, or a file it can't read, fails too, since it proves nothing. The
command's own failure is passed on as it is. Files an earlier build left are
never read: what they hold stays until they are deleted.

It can't fail on a build that saves nothing either way, a Swift package with no
plugin, say, which passes with `clean-env` or without. What holds such a build
to it is `bin/check`'s look at its line, or a test of the app's own that runs
the recipe with a stand-in `swift` that notes what it was given.

### Releasing

The app's `bin/release` sets `RK_TOOL`, `RK_REPO`, `RK_ASSET`,
`RK_IDENTITY`, `RK_BINARY_ID_PREFIX`, `RK_MIN_MACOS` (read from an
assembled installer's `install.app.sh`, where it is set once) and, optionally,
`RK_VERSION_CHECK` (a file whose version must match `VERSION`),
`RK_RELEASE_GATES` (every check the release runs, make targets) and sources
`release-core.sh` the same way. It refuses, before anything slow, unless the
tree is clean on `main` and pushed, git was told to overlook no file there
(`--assume-unchanged`, `--skip-worktree` or a sparse checkout, where its status
says nothing of an edit), the notes in `release-notes/vX.Y.Z.md`
are committed, `gh` is signed in, the app has a check for private details and its files
pass it ("Private details"), the tag is free, this machine can build it
(`bin/package --preflight`, the one preflight of the release) and the
signing settings are set.

Then it asks for a full check. Every gate that has lists ("Every check at once"),
whether `RK_RELEASE_GATES` names it or not, needs a record a full check wrote on this
very tree: one from the gate run by itself won't do, as each alone has 300 seconds of
its own. Nor will any of them without the record that the last full check there ended
well as a whole, its install test and keychain guard too. With any of them missing it
says which, and why, and runs `make full-check` once, alone, in a dry run as in a
release, before it packages or signs anything or asks 1Password. What that leaves out is
under "Every check at once". If it fails, or is stopped at its limit, the release ends
there, the check's own `full check:` lines the last thing said, and the same release
again asks for another. If it passes, the records are looked for again, and the release
goes on only with each of them there: a file or a commit changed meanwhile leaves none
for this tree.

Any other gate of `RK_RELEASE_GATES`, one no lists are for, runs unless a record of
its own says it passed on this very tree ("A gate's record"), side by side, each
`make --no-print-directory TARGET` with a log of its own shown only when it fails.
Then it packages. `--fresh` trusts no record from before it began: it runs the full
check whatever is recorded, telling it so with `RK_FULL_CHECK_SINCE`. A gate that
writes into the tree stops it, naming the files, and one that wouldn't run as its Makefile says
(one of `RK_GATE_VARIABLES` set in the environment, a make option in
`MAKEFLAGS`) is refused before any runs, a trusted record or not. A checkout
that changes while it is packaged stops it too, naming what changed, before
anything is signed ("Packaging"), and so does a source or a package from outside
the repository ("An app built with Xcode").

Only the commit the release checked and was approved for is signed, tagged and
published. A checkout that has moved to another by the time it packages, signs or tags
stops it, naming both, whatever is recorded of the other: `bin/release: the checkout is on
commit 0123456789ab now, not 89abcdef0123, the one this release checked and was approved
for, so nothing was packaged or signed.` So does a file changed, staged, added or left
there untracked, before the key is asked for ("Packaging") or while it is waited for and
after, a dry run too. The archive made meanwhile is never reused:

```text
bin/release: the checkout changed while this release was made, so nothing was tagged or published:
 M releasekit.conf
  Put it back, or commit it, then release again. If nothing else was writing in the checkout, the release was: have git ignore dist/, and whatever the app's own checks and hooks write.
```

And only the very archive it checked is published. The release packages in a folder of
its own, takes the archive's checksum there, and looks at, installs and uploads that one
alone, `dist/` getting a copy. So whatever is put in `dist/` meanwhile, by a `bin/package`
there say, is never published.

With a full check that passed on record:

```text
==> Releasing example-tool 1.2.0
==> Passed before, on this same tree (commit 0123456789ab), so not run again: make check, make app-check
==> Running every other check side by side: make server-test
    server-test passed in 21 s
1 job passed side by side in 21 s
==> Packaging
```

With no full check that passed on record:

```text
==> Running make full-check, before anything is signed: no full check is recorded on this same tree, for make check, make app-check. This takes minutes.
full check: failed test app-smoke-run
full check: FAILED
bin/release: the full check didn't pass, so nothing was packaged or signed. Fix it, then release again. Its own last words:
full check: failed test app-smoke-run
full check: FAILED
```

It then verifies the archive: its checksum, that it holds no private detail
("Private details"), its manifest, the main binary's
`--version`, and each artifact's checksum against the manifest, its libraries
(system ones only, or under `RK_ALLOWED_LIBRARY_ROOTS`), its architectures
(a slice for each `RK_ARCHS` lists, when the app sets it), and its signature (by
`RK_IDENTITY`, its certificate the pinned one, as its identifier, with the
hardened runtime as `hardened_runtime` says), a bundle's version and every
piece of its nested code too, and every other file against the archive's signed
list of them. Once that passes, the app's `rk_verify` runs, if
it has one. Then the app's installer is tested on that very archive, signed
with the real key: `make install-test`, `RK_INSTALL_TEST_ARCHIVE` naming it, which installs it five ways in a
throwaway home and builds nothing ("In every app", "The installer test"),
its log shown only when it fails, which stops the release, nothing tagged
or published. A Makefile without the target is refused before anything is
signed.

```text
==> Running the app's own verification
==> Installing the archive in a throwaway home: make install-test
    install-test passed in 7 s
```

Only then is it tagged and published, marked latest, its
description the install steps (through `gh` or `curl`, as `fetch` says, for
the architectures `RK_ARCHS` lists), the app's `rk_description_preamble`, how
to update, and the notes. How to update is ReleaseKit's own line, the same in
every app, which no app writes itself: "Later updates: `example-tool
update`.", the command the one the archive's manifest gives
`releasekit-update` (`RK_UPDATE_COMMAND`, `RK_TOOL update` unless the app sets
another). An archive that ships no `releasekit-update` has no update to name,
so its description has no such line. A failing check stops the release, and is
fixed, never rerun past. Run again after a failure, it finishes what was left.

`bin/release --dry-run` does all of it up to the tag and stops, leaving the
verified archive in `dist/`. A real release of the same commit then reuses
that archive instead of running the checks and building again (`==> Reusing
the archive a dry run checked and built for 0123456789ab`), verifying it
again first, as hard as a new one, and installing it again; `--fresh` builds
it anew. It reuses that very archive, by its checksum, and no other: after a
`bin/package` into `dist/`, `--local` or not, it runs the checks and packages
again. Nor does it reuse it once the full check's record is gone, as one that failed
on this same tree since takes it away, nor once a gate of `RK_RELEASE_GATES` with no
lists has been run there by `make` since without a record that it passed: it says so,
and runs its checks again. A release that doesn't reuse it takes the dry run's stamp away before it
does anything else, so a `--fresh` that fails leaves nothing for the next one to
reuse. In order, a release:

1. refuses whatever it can before anything slow, the check of its files and of
   the tag's message for private details, the Makefile's `install-test` target
   and `bin/package --preflight` among it;
2. unless it reuses a dry run's archive, runs the full check when a record of it is
   missing, then its other gates side by side, those a record doesn't spare, and only
   then packages and signs the archive;
3. checks the archive for private details, verifies it, then runs the app's
   `rk_verify`;
4. installs the archive in a throwaway home, `make install-test`;
5. checks the description for private details and that the checkout is still that
   commit's, every file of it, then writes `dist/.checked-commit`, the stamp a
   later release's reuse reads: the commit, and the archive's checksum;
6. stops there for a dry run; otherwise tags, pushes the tag and publishes.

### Running checks side by side

An app's checks, and the builds a package waits on, can run at once rather
than one after another. Each job runs in a process group of its own, with its
output in a log of its own, so no two jobs' output mixes, as it would under
`make -j`: macOS's `make` 3.81 has no `--output-sync`. The runner, and what
`bin/test-limit`, `bin/two-stage`, `bin/full-check`, `bin/spec-split` and
`make releasekit-canary` do, is ReleaseKit's own program, which Swift builds
once on each machine, the first time it is asked for.

**From a Makefile,** `vendor/ReleaseKit/bin/side-by-side [--stop-on-failure]
TARGET...` runs `make TARGET` for every target at once, in the folder it is
run from. Its logs go in a folder it makes under `TMPDIR`
(`releasekit-side-by-side.*`), removed when every target passes and kept when
one fails. It exits 0 when every target passed, 1 when one failed and 2 when
it couldn't run them. A script that runs it, a landing's say, gets every target
run as its Makefile says: a `MAKEFLAGS` in the shell, which could tell make to
run nothing and pass, counts only from a make above it.

```make
PARTS := hooks-test release-test contracts

scripts-test: scripts-prepare
	@vendor/ReleaseKit/bin/side-by-side $(PARTS)
```

What must happen first (a download two checks share, a package resolve) goes
in a target that runs before it, and jobs that would write one folder need a
folder each: the runner can't know either.

**From a hook,** source `vendor/ReleaseKit/scripts/side-by-side.sh`, define
`rk_job NAME`, which runs the job `NAME`, and call
`rk_side_by_side [--stop-on-failure] LOGDIR NAME...`:

```bash
. "$root/vendor/ReleaseKit/scripts/side-by-side.sh"
rk_after_build() {
  rk_job() { "$root/.build/smoke/$1"; }
  rk_side_by_side --stop-on-failure "$RK_LOG_DIR" windows sync >&3
}
```

`bin/package` and `bin/release` run an app's gates this way, and
`bin/package` its builds (`RK_PACKAGE_JOBS`, "Packaging"), so an app's hooks
call it only for a run of their own, as `rk_after_build` above does, never for
a build in `rk_build`.

- **`rk_job NAME`** runs one job, a command or several, in a subshell of its
  own under `set -e`, its input `/dev/null`, its stdout and stderr in
  `LOGDIR/NAME.log`. Its status is the job's. Every local of the runner's
  starts with `rk_sbs_`, so `rk_job` sees the caller's variables.
- **Call `rk_side_by_side` bare,** never in an `if`, `||` or `&&`: there bash
  ignores `set -e` in everything the call runs, a job's own subshell
  included, so a job whose failing command isn't its last would pass. It
  refuses such a call. A bare call that fails ends a caller under `set -e`
  (the hook stops, and its logs stay); to read the status, put
  `set +e` around it.
- **Each `NAME` names its log,** so it can't be empty or hold `/`, and none
  may repeat. `LOGDIR` must exist.
- **`--stop-on-failure`** stops the rest at the first failure.
- **A stop** sends `TERM` to each job's process group, which holds the job and
  all it started that stayed there. Once those groups are gone, or
  `RK_SIDE_BY_SIDE_GRACE` seconds (2) are up, it sends `KILL` to any still
  there, and then to the groups of the jobs of any run nested in a job. Neither goes
  to a number that macOS says another program has been given since, and neither
  reaches a process that put itself in a group of its own, such as a build
  tool's daemon, or what a test tool keeps to clean up after a `KILL`: it ends
  when it chooses. How long a stop takes depends on how busy the machine is.
  A job is called by its own status only if it had written it before the stop
  began: any later, a 0 too, it is stopped, since a program may answer `TERM`
  by ending well with its work unfinished.
  Something else may end the run first, as a landing tool does that kills the
  runner 5 seconds after asking its checks to stop. `bin/side-by-side`, and
  `bin/two-stage` for its builds, start a process of their own beside the jobs,
  which then stops those still running the same way. A hook's run that is killed
  with its shell has none, so a job of its that ignores `TERM`, a nested run's too,
  may be left running. An app whose jobs need longer to
  clean up sets `RK_SIDE_BY_SIDE_GRACE` where the outermost run sees it, since
  that run kills a nested run's jobs at the end of its own wait, and has such a
  tool wait longer too. `bin/spec-split` as another runner's job is the
  exception: its dry run and processes get no grace, whatever this says
  ("Splitting a Crystal app's specs").
- **A run nested in a job** tells each run around it the groups of its jobs, in a
  `NAME.groups` beside that run's log, by `RK_SIDE_BY_SIDE_GROUPS`, which the
  runner sets in each job. One started without that variable, behind
  `bin/clean-env` say, still stops its own jobs at a `TERM`, but one that ignores
  it can outlive them both.
- **A real signing is never a job,** nor part of one: a `KILL` partway through
  would end it before its cleanup, and could leave its unlocked keychain on the
  disk and on the keychain search list. `bin/package` signs only once every job
  has ended, so never give the runner a target that packages with the release
  identity, or that releases.
- **An interrupt** (Ctrl-C, `TERM` or `HUP`) stops every job the same way and
  says which it stopped, then ends the caller by that same signal, as it would
  have ended without the runner (status 130 for Ctrl-C). A caller with a trap
  of its own for that signal has it run instead, and should the caller go on,
  `rk_side_by_side` returns 130.

It returns 0 when every job passed, 1 when any failed, with `RK_FAILED`
naming them and `RK_STOPPED` those the first failure stopped, each in the
order given, and 2 when it couldn't run them, saying why on stderr. Beside
each log, `NAME.status` holds the job's status and seconds. It runs under
macOS's `/bin/bash` 3.2 and bash 5.

Everything else it prints goes to stdout, so `>&3` takes it all to the
terminal from a hook whose output is logged. A line for each job as it ends,
then, once all have ended, each failed job's log, then one line for the run:

```
    lint passed in 2 s
    contracts passed in 9 s
    specs FAILED in 31 s (exit 2)
    scripts-test passed in 40 s

--- specs failed; its log has 1520 lines, /tmp/…/specs.log. Its FAIL and error: lines:
212:FAIL a case early in the run
1388:error: cannot find 'example' in scope
--- the last 60 lines of specs's log:
…

1 of 4 jobs failed side by side in 41 s: specs. Logs: /tmp/…
```

A failed job's log is shown whole when it is 200 lines or fewer. A longer one
shows its lines holding `FAIL` or `error:`, numbered (the first 60, and how
many more), then its last 60 lines: a tail alone would hide a failure early in
a long log. After a log where Xcode couldn't start a Metal tool that has moved
since the last build, as a restart can leave it, it names the saved build plan
to delete (`Build/Intermediates.noindex/XCBuildData`), and deletes nothing.
With every job passing, the last line is
`4 jobs passed side by side in 38 s`; after a stop it adds
`; stopped: NAMES` before the logs, and `; left running: NAMES` for any it
couldn't safely kill, as can happen where macOS won't say whose a number is.

### A script that cleans up after itself

Under macOS's own bash, a script with `set -e` and an `EXIT` trap that dies of
an unset variable, a missing sourced file, a write to a readonly or a syntax
error ends with 0: whatever ran it goes on as if it had passed. Every script of
ReleaseKit's with a clean-up ends through `scripts/ended.sh`, and an app's own
can:

```bash
. "$root/vendor/ReleaseKit/scripts/ended.sh"
tmp=""
rk_on_exit '[ -z "$tmp" ] || rm -rf "${tmp:?}"'   # in place of trap … EXIT
tmp="$(mktemp -d "${TMPDIR:-/tmp}/example.XXXXXX")"
# …
rk_done                                           # last of all
```

- **`rk_on_exit CLEANUP`** runs `CLEANUP`, a function or a line of commands,
  however the script ends, with its status in `rk_end_status`. A second call
  replaces the first. `CLEANUP`'s own status changes nothing, but an `exit` in
  it is the script's.
- **`rk_done [STATUS]`** ends the script, with 0 by default, and is the only way
  to end one with 0 after `rk_on_exit`: a bare `exit 0`, or reaching the end
  without it, is a failure, said in one line, so a forgotten one shows at the
  first run. Any other status, Ctrl-C and a signal end it as they always did.
- **A subshell** is judged by its own `rk_on_exit` when it calls one, and is as
  it always was when it doesn't.

### Every check at once

An app names what each of its checks runs, and `releasekit.mk` makes the checks.
Two lists for a gate, of make targets: what compiles, and what tests it.

```make
RK_MORE_GATES = server-test             # above the include: a gate beside the kit's two
include vendor/ReleaseKit/releasekit.mk
RK_BUILDS_check = tool-build specs-build
RK_TESTS_check = lint specs-run releasekit-check wiring-check scripts-lint forwarder-test
RK_BUILDS_app-check = app-check-build
RK_TESTS_app-check = app-smoke-run
RK_COUNTED_app-check = ExampleSmoke     # programs whose tests must show up
RK_TESTS_server-test = server-run
```

- **`make full-check`** runs every gate that has lists, and the install test:
  every build side by side, then, once all have passed, every test side by side, for
  300 seconds at most, and ends with the `full check: ` lines ("Builds, then tests
  on a clock", next). A target two gates name runs once.
- **`make check`**, `make app-check` and each of `RK_MORE_GATES` runs that gate alone,
  the same way, and ends `PASSED IN PART`, naming the others as not asked for.
- **The install test is two of a full check's jobs, and no app lists it:** its
  archive is made with the builds, and installed with the tests. Each of the
  package's own checks (`RK_PACKAGE_GATES`) that is still to run joins the tests,
  unless a list names it.
- **Each job is `make TARGET`,** as from a shell: make's options to the check (`-j`'s
  job server, `-i`, `-k`) reach none. A test only runs what a build made: a test
  that compiles counts against the 300 seconds.
- **Each gate is recorded when its every job passed** ("A gate's record"), in a run
  where another gate failed too. One with a job that failed, was stopped or never
  started isn't, and a run stopped at its limit, or by Ctrl-C, records none at all.
  A record that should have been written and couldn't be fails the run: `full check:
  no record check, the tree changed while it ran, …`.
- **The run itself is recorded too, only when all of it ended well,** the install test and
  the keychain guard included, which belong to no gate. That record goes as the next full
  check on the same tree begins, so it always speaks for the last one. Its own words
  aren't shown: the last line stays how the run ended.
- **Where the last whole run on this same tree passed, `make full-check` leaves out each
  gate,** and runs the install test and the rest: `full check: not run check, passed
  before on this same code, commit 1a2b3c4d5e6f`, ending `PASSED IN PART`, which counts
  as a whole run that passed. Where none did, it leaves out nothing, and says so if a
  run that failed has recorded a gate: `==> Running every check again: some passed before
  on this same code, but no whole run has`. Nor does it ever leave out a gate for passing
  by itself, by `make check`. With such a gate left out, an app over its 300 seconds
  would pass in parts, each on a clock of its own. A package trusts every record.
- **The whole run is inside the keychain guard**
  (`vendor/ReleaseKit/bin/keychain-list-guard`), which fails it when the keychain
  search list changed.
- **Refused, saying what to write:** a gate with no list; a list for a gate there is
  none of, as a misspelt one is; a list, or `RK_MORE_GATES`, from the shell or make's
  command line, which could pass a check with half its jobs; `RK_TEST_LIMIT` or
  `RK_SCREEN_LIMIT`, anywhere, since nothing changes the 300 seconds; a target of the
  app's own named as one of these gates; and the `RK_FULL_CHECK_` settings of before.

### Builds, then tests on a clock

`vendor/ReleaseKit/bin/two-stage` runs a project's builds side by side, then,
only once every build passed, its tests side by side, and ends with fixed lines,
each starting `full check: `: the compile time, the running time with its limit
and the load, the ten slowest tests, each failed, skipped and left-out thing,
and `PASSED`, `PASSED IN PART`, `FAILED` or `STOPPED at the limit`.

In an app `releasekit.mk` runs it, from the app's lists. A project with no
`releasekit.mk` runs it itself:

```make
check:
	@vendor/ReleaseKit/bin/two-stage \
	  --builds "app specs-build" --tests "lint specs-run app-smoke-run" \
	  --counted "ExampleSmoke"
```

```text
full check: compile time 134 s, 2 builds
full check: running time 212 s, limit 300 s, load 14 to 31
full check: all tests added up 1840 s, 912 tests
full check: slowest test 41.2 s, spec/install_spec.cr:40 installs over an old copy
full check: PASSED
```

- **Each name is a job,** `make NAME`, or with `--with "PROGRAM ARG"`,
  `PROGRAM ARG NAME`. A test only runs what a build already made.
  A run that names no builds and no tests is refused, whatever `--not-run` holds.
- **Builds that write in the same folder take turns.** The kit's do, by its
  lock; others have to be one job in `--builds`, or wait for each
  other by their own means.
- **The tests have 300 seconds,** under `bin/test-limit` (next). `--limit S`
  is for a run that wants less: `--limit` only lowers that, and no option or
  variable raises it or turns it off. At the limit everything the tests started
  is ended. A failed test stops no other. Tests on a screen, an emulator or a
  client are tests like the others, on the same clock.
- **`--counted "NAME..."` names the programs whose tests must show up.** A job
  that dies early and still reports success is otherwise one passing test, and so
  is a script that runs none of its checks. Each NAME needs a line of a test job's
  output that holds nothing else, `NAME: N passed, M failed`, or, for a NAME that is
  a test job, result files or a test tool's own lines (below) with a test that
  passed. With neither, with 0 passed, or
  with M above 0 in a job that passed, the run fails. One job may print several
  names. A run that leaves a job out with `--not-run` leaves its names out too.
- **`--not-run "NAME|WHY"`** names what this run leaves out, and why. A pass
  then ends `PASSED IN PART`. A skipped or pending test fails the run.
- **A build may add tests,** a line each, in the file `RK_MORE_TESTS` names: each not
  named already runs with the rest.
- **`--passed "PROGRAM ARG..."`** is run once the tests are over, before the lines
  are printed, with one more argument: a file that names each job that passed, a line
  each, by the runner's own answer. What it prints is among the lines, and the run
  fails when it does. It isn't run after a stop.
- **A test job says what each test took** in the file `RK_TESTS_FILE` names,
  in JUnit XML in the folder `RK_JUNIT_DIR` names (the job makes it, and may
  give each task a folder in it, as Gradle's results are copied), or by XCTest's
  own lines in its output. With none of these the job is one test. The file's
  format is at the top of the script.
- **A test run that ran no test fails,** with nothing to name: `full check: failed
  test unit-run, no test ran`. Its own lines say so, XCTest's `Executed 0 tests`,
  `swift test`'s `No matching test cases were run`, Crystal's `0 examples` or
  Gradle's `> Task :app:testDebugUnitTest NO-SOURCE`, or its JUnit XML with no
  test in it, or the file or folder above, made and left empty. One run that ran
  some is enough for a job of several. A lint or a script is no test run, and
  stays one test. A job that hands over nothing and prints none of these can't be
  told from one: name it in `--counted`, or have it make the folder before it
  copies.
- **Gradle's test tasks are read from its task lines,** as Gradle 9.7.1 prints
  them: `test`, `test…UnitTest` and `connected…AndroidTest`, of any module, and
  no other task. One that ends `NO-SOURCE` ran none. One with nothing after its
  name only cancels that, so an app with one empty module passes: it is no test
  shown, to `--counted` or for a folder made and left empty.
  A task that only gathers others cancels nothing: `connectedAndroidTest`, and
  `test` in a module that has printed a `test…UnitTest` line. A test task
  `UP-TO-DATE` or `FROM-CACHE` says neither, so beside an empty module a job
  that hands over no results fails: a full check has to make its tests run.
- **Gradle's `--quiet` prints no task lines,** so an empty run under it still
  passes: such a job still goes in `--counted`.
- **Swift Testing's tests are read from its lines too,** as Swift 6.4.4 words them: each
  named by its function or the name it was given, with no suite, since the lines
  name none, and timed; a skipped or cancelled one fails the run, and a known issue
  doesn't. Its tests run at once, so the seconds of one still running at the limit
  can read low. Words it doesn't know, a later Swift's say, count for no test: a job
  that shows no other is one test if its last line says some ran, and fails if not.
- **XCTest's tests under `swift test --parallel`** aren't read one by one: the job is
  one test, and passes `--counted` when its output says that some ran.
- **Results are read only from a folder made for the run,** so
  an earlier run's never count. A job that copies them out of a tool's own folder
  clears that folder first.
- **Every job has the run's id in `RK_CHECK_RUN`,** so a build can mark what it
  makes and a test can refuse what this run didn't build. `bin/clean-env` drops
  it, with `RK_TESTS_FILE` and `RK_JUNIT_DIR`: a job that goes through it hands
  on by name the ones it needs.
- **`BASH_ENV` is cleared for the tests,** never for the builds: the file it
  names loads in every bash script a test starts, and can put real programs
  ahead of the test's stand-ins.
- **`NSUnbufferedIO=YES` is set for the tests,** never for the builds, and
  `bin/clean-env` keeps it: without it `swift test` holds back all it prints to a
  file until it ends, and a run stopped at the limit can't name the test that was
  running. An app writes nothing for it, and a value of its own holds.
- **It exits 0 only for the two passes,** 1 for a failure or a stop, its logs
  kept, and 2 when it can't run. An interrupt ends it by that signal, with no
  last line.

It needs ReleaseKit's program beside it (`scripts/program.sh`, `Package.swift`
and `Sources/`), and nothing to install but Swift.

### Ending a run with all it started

`vendor/ReleaseKit/bin/test-limit` runs a command, for so long at most, and ends
everything it started:

```text
test-limit [--limit SECONDS] [--running FILE] [--spare TEXT]... -- COMMAND [ARG]...
```

- **COMMAND runs in a session of its own, with no input and no terminal,** so a
  test that opens `/dev/tty` fails. One that makes a terminal of its own, as
  `expect` does, works.
- **It is stopped** at its limit, by an INT, TERM or HUP to `test-limit`, and by
  the death of `test-limit` or of what started it, up to the first `make`.
  What it started is ended then, and when it ends by itself.
- **It exits as COMMAND did;** 124 when it went over its limit; by the signal it
  was sent; 2 when it can't run it. Leave `--limit` out and there is none.
- **`--running FILE`** gets a line for each process running when it was stopped.
  **`--spare TEXT`** leaves running a process whose command line holds TEXT, and
  what that one started, but never COMMAND itself.
- **What it can't reach:** a process that closed the files it was handed, began a
  session of its own and lost its parent, all between two looks; another user's;
  and what COMMAND asked another program to start, such as the tests under
  a Gradle daemon that was there before the run. A full check runs Gradle with
  `--no-daemon` for that. Nor can it tell one of the run's sessions from one a
  stranger began under its number once it had ended, and left a process in.
- **What it can't tell it leaves running, and names:** a process whose command line
  the system doesn't give, which may be a daemon other work shares, and one shown as
  started by the run but older than the run or than that parent, as one can be when
  the clock was set back.

### A Crystal app's specs, side by side

An app whose program is written in Crystal runs its specs through
`vendor/ReleaseKit/bin/spec-split`, from its Makefile's `test` target, as
several processes side by side, dealt by the time each example took before,
and keeps no splitter of its own. "Splitting a Crystal app's specs", under
"Settings and hooks", has its words and all it does.

### Code Swift miscompiles

Built with optimization, Swift loses a value in two shapes of closure
([swiftlang/swift#92698](https://github.com/swiftlang/swift/issues/92698)),
which an unoptimized build runs right:

- a closure that returns a tuple built around a throwing `await` in
  `do`/`catch`
- an async closure that returns a `var` it reassigns on one path

ReleaseKit vendors both halves of the answer: the two ast-grep rules that
refuse the shapes (`Lint/rules/`), with their tests (`Lint/rule-tests/`), and a
canary for each, a small program that shows whether this compiler still does
it (`Lint/Canary/`). An app keeps no copy of either, and no script or test of
its own for them. In its Makefile:

```make
RK_SWEEP_FOLDERS = Sources Tests
RK_TESTS_check = releasekit-sweep releasekit-canary   # beside the app's other tests
```

and in `bin/package`, so no package goes without them:

```bash
RK_TOOLS="ast-grep"   # with any other tools it names
RK_PACKAGE_GATES="releasekit-sweep releasekit-canary"
```

- **`make releasekit-sweep`** refuses either shape in every Swift file git
  keeps, or would, under each folder of `RK_SWEEP_FOLDERS` (words, from the
  folder make runs in), the kit's own canaries aside. The folders come from
  the Makefile or make's command line, never from the environment. Code of the
  app's own in a folder named `Canary` is refused, naming the file, since the
  rules leave such a folder alone. It needs `ast-grep`, which the app names in
  `RK_TOOLS`, so a gate's record holds it. The sweep refuses without it there:
  a record would outlive a change of `ast-grep`.
- **The sweep fails, saying why, rather than pass without having looked:** with
  no folder named, one that doesn't exist or holds no Swift file it reads, a
  submodule or another repository inside one or a link to a folder there (git
  lists none of their files), a file ast-grep passed over, an ast-grep that no
  longer finds the shapes, or rules that no longer pass their own tests. What
  git ignores isn't read, and none of git's `*_PATHSPECS` settings changes what
  is. An app with ast-grep rules of its own keeps its `sgconfig.yml` and its
  target for those alone.
- **`make releasekit-canary`** builds each canary at `-O` and runs it, and says
  of each shape whether this Swift is fixed or affected.
  It exits 0 when each is fixed or affected: an affected one only warns, on the
  terminal from a package's gate too. The `var` shape crashing by SIGSEGV,
  SIGBUS, SIGILL, SIGTRAP or SIGABRT is affected. It exits non-zero when one
  couldn't tell: it didn't build, crashed elsewhere, took more than 120 s to
  build or to run, or answered anything else, or the `swift` on `PATH` is
  another compiler than `xcrun swiftc`, which it asks. Each such shape it
  calls unknown, never fixed.

The rules and the canaries change together, here: once a compiler says fixed,
an app still sweeps until ReleaseKit drops the rule.

### A gate's record

A check that passed on a clean tree isn't run again by a package of a commit
with that same tree: the commit itself, or one amended or rebased without
changing a file. Nor by its release, but where that asks for a full check (the
table below). The proof is a record of the gate, for that exact tree. A
gate made of lists ("Every check at once") is recorded as its run ends, covering each
of its jobs. A target of the app's own, such as one its package runs as a gate,
records itself in its last line:

```make
sweep: lint
	tool/bin/sweep
	@$(RK_GATE_PASSED) lint
```

**There are two kinds, and both can be there at once.** One says a full check held the
gate: `make full-check`, with every gate the app has. The other says the gate passed
when it was run by itself, `make check` say, or by its own last line.

| | A full check's | The gate's by itself |
|---|---|---|
| A package or an install from a checkout | trusts it | trusts it |
| `make full-check` | trusts it, once a whole run passed | runs the gate again |
| A release, for a gate that has lists | trusts it, once a whole run passed | runs the full check |
| A release, for any other gate | none is written | trusts it |

A full check is what holds the whole app to its 300 seconds, so it only leaves out what
another full check ran, and a release needs one ("Releasing"). A gate run by itself never
takes a full check's record away; a full check's takes the other's place.

**A full check that ended well records itself as well,** as `full-check`, since each gate
is recorded even where the run then failed: at another gate, the install test or the
keychain guard. Without that record, a full check trusts no gate's, and a release only
that of a gate with no lists. The next full check on the same tree takes it away as it
begins, so one that fails, or that Ctrl-C stops, leaves none.

- **Written only by a pass.** `RK_GATE_PASSED`, from `releasekit.mk`, runs
  `vendor/ReleaseKit/scripts/gate-record --passed TARGET COVERED...`, the
  gate's name being the target's own (`$@`). Make stops a recipe at its first
  failing line, so the last line runs only once everything before it passed;
  a failed gate can never write one. Run outside make, the command refuses,
  exit 2.
- **Only for a make that ran the gate as its Makefile says.** A make told to
  ignore failing commands (`-i`), to let the environment override the
  Makefile (`-e`), to take targets as up to date or changed (`-o`, `-W`), to
  read a makefile it was named (`-f`) or not to run its commands (`-n`, `-t`,
  `-q`), or given a variable on its command line (`make check TOOLS=one`) or in
  a shell's `MAKEFLAGS`, `make full-check`'s own make included, may have run
  less than the gate or let a failure through, so nothing is
  recorded and one line says why: `check ran, but make was given a variable
  on its command line, so it wasn't recorded`. The make's status stands. The
  command reads what every make above it was told from `MAKEFLAGS`, and the
  top-level make's own command line, which alone holds `-f`, `-o` and `-W`,
  from that process; when it can't find it, nothing is recorded either. `-k`
  changes nothing here: a failing line still ends its recipe, and a target
  whose prerequisite failed never starts its own.
- **Only for a make whose environment left the gate as written.** A variable
  the gates read, set in the environment (`TOOLS=one make check`), can narrow
  a gate as one on the command line does, and make can't tell it from
  `PATH`. So the app names those variables once in its Makefile,
  `RK_GATE_VARIABLES = TOOLS`, and a gate run with any of them, or of the
  kit's own below, set in the
  first make's environment, empty included, records nothing, saying `check
  ran, but TOOLS was set in its environment, so it wasn't recorded`; the
  make's status stands. `releasekit.mk` asks make itself, `$(origin VAR)` as
  the recipe runs, the whole Makefile read: one the Makefile sets with `=`,
  `:=` or `override` wins over the environment and records, as one nobody
  set does, while one it sets with `?=` loses to the environment and
  doesn't. `RK_SWEEP_FOLDERS` counts as one of them, named or not ("Code
  Swift miscompiles"). The first make's answer is handed down
  (`RK_GATE_ENVIRONMENT`), so a make a gate starts in the app's folder doesn't
  take a default the Makefile exported for set from outside. One that changes
  nothing checked or built isn't named, nor one `bin/package` sets itself ("In every app"). An
  app that names none is still held to the kit's: what else a Makefile, or a
  script it runs, reads, the kit can't know.
- **The variables the kit names for every app,** since they change the gates or
  builds of any that has such a thing, so no app names them:
  - `BUILDDIR`, and `SHARDS_BIN_PATH` for `shards build`: where a build writes,
    so the last one at the usual place ships;
  - `CRYSTAL_OPTS`: options to every `crystal` command. With `--no-codegen` a
    build writes nothing and passes, and the last one ships;
  - `SPEC_SPLIT` and `SPEC_FOCUS_NO_FAIL`: a slice of Crystal's specs alone, or
    the focused ones alone, passes;
  - `CRYSTAL`: the compiler `shards build` runs;
  - `SHARDS_OPTS`, `SHARDS_OVERRIDE` and `SHARDS_INSTALL_PATH`: which libraries
    are built in, and from where;
  - `CRYSTAL_PATH`, where it looks in any folder before `lib`, so another
    version of a library is checked and ships. A tool manager sets it with `lib`
    first, which changes nothing and isn't counted;
  - `RK_CLEAN_KEEP`: what a build is given and saves to disk. A test of the
    app's own that sets it for its stand-in tools and runs `bin/package` adds
    `RK_CLEAN_KEEP := $(RK_CLEAN_KEEP)` to the Makefile of its scratch copy,
    never to the app's;
  - `MAKEFILES`: makefiles make reads before the app's own;
  - `MAKE` and `MAKE_COMMAND`: what `$(MAKE)` in a recipe starts, so with
    `true` in either it runs nothing and passes;
  - `VPATH`: another folder make looks in, where a file with a check's name has
    make take that check as done, unless it is in `.PHONY`;
  - `RK_SWEEP_FOLDERS`: the folders the sweep looks in.

  A Makefile never adds to one with `+=` (`CRYSTAL_OPTS += …`): make then takes
  the variable for the Makefile's own, the shell's words still in it, and the
  gate is recorded. `override TOOLS += …`, on a variable the app names itself or
  exports, does the same.
- **Only for the clean tree make started on.** `releasekit.mk` reads the
  tree once, as the first make in the app's folder reads the Makefile: the
  commit and its tree's id (`git rev-parse 'HEAD^{tree}'`) when the tree is
  clean (`git status --porcelain` empty, untracked files included, whatever
  the person's git settings show, and no file git was told to overlook, by
  `--assume-unchanged`, `--skip-worktree` or a sparse checkout), exported
  (`RK_GATE_START`, `RK_GATE_ROOT`) so the makes a gate starts there inherit
  it. The last line reads the tree again. Clean and the same tree: recorded,
  saying `check passed on 0123456789ab: recorded, so a package of it won't run it
  again`. A tree that had changes from the start records nothing and says
  nothing; one that changed while the gate ran records nothing and says
  `check passed, but the tree changed while it ran, so it wasn't recorded for
  the tree it started on (commit 0123456789ab)`. Either way the gate passed,
  so its status stands.
- **By commit, for a gate that reads more than the tree.** A gate whose
  result can change with the commit while every file stays the same (it
  reads commit subjects, tags, `git describe` or `git log`) is named in the
  Makefile, `RK_GATE_BY_COMMIT = changelog-check`, as is a target a gate
  covers that does. Its record, and that of a gate covering it, is trusted
  only on the commit it passed on as well as its tree. A check inside the
  build (below) is always held by commit too.
- **Per user, outside the tree, never committed:**
  `~/Library/Caches/ReleaseKit/gate-records/trees/TREE/GATE`, or `GATE+full` for a
  gate a full check held, and `full-check` for the run itself, the folders `700` and
  the record `600`, written by rename. A folder of a tree no record has touched for 30 days is removed when one is written, as is a folder of a
  commit, where a kit before 0.10.0 kept its records, which no kit now reads.
- **Taken away as the gate runs again:** a gate that is run by itself, or by a full
  check, takes its own record for that tree away as it begins, so a pass from before
  never stays there after a failure. One that isn't run, because its own recipe asks
  `$(RK_GATE_HAS)` of it and its record holds, keeps it, and one that passes keeps
  what a full check said of it too. Any other target that asks while it runs is told
  no, as it may be a part of what then fails.
- **What it holds:** the gate, the tree's id, the full commit it ran on,
  whether it is trusted by tree or by commit, the kit
  (`vendor/ReleaseKit/VERSION`'s tag, or `main`, and commit), the targets it covers, when
  it passed, and the toolchain as the app's `bin/package --toolchain` prints
  it: macOS's version and build, Xcode's folder (`DEVELOPER_DIR`, else
  `xcode-select -p`), `TOOLCHAINS`, the SDK's path and build, `swift
  --version`'s first line, and each of `RK_TOOLS`, then `make`, which the kit
  runs every gate with, and `shellcheck`, which `make scripts-lint` runs, when
  `RK_TOOLS` leaves it out, where it resolves,
  links followed, with that file's size and time (`none` when it isn't
  there); a tool named twice is held once. So no app names `make` or
  `shellcheck` in `RK_TOOLS` for its records' sake.
- **Trusted only for its tree, as it is now.** `bin/release` trusts a gate
  of `RK_RELEASE_GATES` that has no lists, and `bin/package` a gate of
  `RK_PACKAGE_GATES`, when a record for `HEAD`'s tree, the tree clean, is of
  that target or covers it (and is for `HEAD` itself, when trusted by commit),
  and its kit and toolchain are this machine's now; any other runs as before.
  One that has lists needs more for a release ("Releasing"). A record, its
  tree's folder or the store that another user could change, or that is a
  link, is never trusted, nor written through. `bin/release --fresh` trusts
  none; the package step it starts then trusts only records written since
  the release began, its own gates' own.
- **A check inside the build keeps a record the same way, by commit.** A
  check `rk_build` runs itself, a spec of the optimized build say, goes
  through `rk_gate_check NAME COMMAND...`, called bare: on a clean tree, a
  record of `NAME` for this tree, kit and toolchain stands in for it, the
  check's own record only on this commit as well, since the Makefile's
  `RK_GATE_BY_COMMIT` isn't read there (`==> Passed before, on this same
  tree (commit 0123456789ab), so not run again: NAME`); otherwise `COMMAND` runs, a failure failing the build, and once it
  passes with the tree still the clean commit the package began on, `NAME`'s
  record is written (`==> NAME passed on 0123456789ab: recorded`). A tree
  with changes runs it and records nothing, and a release's `--fresh` trusts
  only what it wrote itself.
- **A Makefile asks a record too:** `vendor/ReleaseKit/scripts/gate-record
  --has TARGET`, `$(RK_GATE_HAS) TARGET` in a recipe, exits 0 when a record
  `bin/package` would trust says `TARGET` passed on this clean tree (its
  own or one covering it), and 1 otherwise, saying nothing, so a recipe
  skips work a record covers:
  `@$(RK_GATE_HAS) specs || $(RK_CLEAN_ENV) swift test`. It only reads.
- **A landing script says ReleaseKit's line for what a record spared it.** A
  script of the app's own that lands a branch (`scripts/land`, say) and
  skips a gate `gate-record --has` vouches for sources
  `vendor/ReleaseKit/scripts/gates.sh` and calls
  `rk_gate_say_land_trusted TARGET...` with the targets it isn't running
  again, which says on stderr `land: already passed on this same tree
  (ReleaseKit's record), so not run again: make check and make app-check`,
  and nothing for none. The script asks the record itself; the words are the
  kit's, and the app keeps no copy of them.
- **Trusted by `make install-test` too, from the real home.** Its package
  runs with `HOME` a sandbox, whose store is empty, so `bin/install-test`
  copies the real home's records for `HEAD`'s tree into it first, only where
  the store would be trusted there: every folder of it and each record this
  user's alone, no link. The real home is found from the password database,
  never from `HOME`, as gh's sign-in is ("Fetching private packages"). The
  package then holds each copy to the same clean tree, commit when trusted
  by commit, kit and toolchain, so `make check` then `make install-test` on
  a clean tree runs the package gates `make check` covers once. Nothing is
  written to the real home's store.
- **Trusted by `make full-check` too,** where a full check wrote it and the last whole run
  on this clean tree passed, for each of its gates, which aren't run again ("Every check
  at once").
- **Nor run narrowed by a release or a package.** A gate `bin/release` or
  `bin/package` runs itself is trusted as a record is, and the make of an
  app's build, a job of `RK_PACKAGE_JOBS` or one `rk_build` runs itself, may
  read the variables the app names too, so every package or release, a trusted
  record or not, asks make the same question a gate's last line asks, through
  `releasekit.mk`'s `releasekit-gate-why` target, and refuses on any answer,
  before anything runs or builds, a dry run included: `bin/release: the checks
  wouldn't run as their Makefile says: TOOLS is set in the environment. Unset
  TOOLS, then release again.` A make option in `MAKEFLAGS` is refused the
  same way, saying to unset it, one that has make run nothing and so answer
  nothing (`v`) included. With every gate trusted from its record, or
  none to run, it is asked all the same, since the build still runs; only a
  release reusing the archive a dry run checked and built, which builds
  nothing, isn't asked again, and its install test heeds no `MAKEFLAGS`. A gate
  without the record line is held to it as well, since the run is the release's
  own.
- **A guard against accident, not against forgery.** No option, setting or
  variable of ReleaseKit's skips a check without a record, and only the
  tree, the commit, the kit and the toolchain decide whether a record holds.
  The guard covers a make run with the wrong options, given a variable on
  its command line or in `MAKEFLAGS`, or run with a variable the app names in
  `RK_GATE_VARIABLES` set in its environment, whether a person's make runs
  the gate or a release's or package's does. It can't cover a variable the
  app didn't name, nor a record made on purpose without the gate: anyone who
  runs `gate-record` by hand, inside a make of their own, or hands it the
  variables `releasekit.mk` exports, writes one. The record keeps an ordinary
  run, or a make run another way than its Makefile says, from vouching for a
  gate that didn't pass as written; it can't stop someone who means to forge
  one.

So a release right after a full check passed on the same tree runs none of its
gates, and one that runs the full check itself writes the records its own package
step then trusts for the targets each gate covers. A gate without the line, or
lists, still runs, every time.

### Signing

Each release is signed with one self-signed identity, kept in 1Password and
made with `bin/signing-identity create` (over `scripts/signing-identity`). The
app sets the names of the two variables that locate it, set in the
maintainer's own shell profile, and pins its certificate:

```bash
RK_SIGNING_OP_ACCOUNT_VAR=EXAMPLE_TOOL_SIGNING_OP_ACCOUNT   # its value: the op account
RK_SIGNING_OP_ITEM_VAR=EXAMPLE_TOOL_SIGNING_OP_ITEM         # its value: op://VAULT/ITEM
RK_IDENTITY="Example Tool Release Signing"
RK_RELEASE_SHA1="…"   # bin/signing-identity show prints it
# or, in its place, the certificate itself, which bin/signing-identity create writes,
# set here only with its own install.sh (an assembled one's install.app.sh holds it):
# RK_CERTIFICATE=certificates/release.der
```

`RK_CERTIFICATE` is a path under the app's root. With an assembled installer,
signing reads it from `install.app.sh` when the app's settings pin nothing by
SHA-1, and both are found as the names `install.app.sh` shares are ("Set
once, in `install.app.sh`"): under `RK_ROOT` when it is set, else in the app
the vendored copy sits in, never the working directory. So `sign.sh`, or a
script of the app's own that signs, sourced from the vendored copy with no
`RK_ROOT`, finds and checks the pin wherever it runs from. Set in the app's
settings to another file than `install.app.sh`'s, it is refused, exit 2,
before 1Password is asked. The app's `releasekit.conf` is found the same way:
`sign.sh` from the vendored copy with no `RK_ROOT` signs with the hardened
runtime its `hardened_runtime` asks for, and refuses a line it doesn't know,
exit 2, as `bin/package` does.

`bin/signing-identity pin` prints the pinned SHA-1, `RK_RELEASE_SHA1`'s or
the certificate's, with neither `op` nor the two variables, for a line that
enrols the identity elsewhere (`--pin "sha1:$(bin/signing-identity pin)"`).

Signing fetches the identity into a throwaway keychain, checks it is the
pinned one, signs, checks that each signature is by that very certificate, and
deletes the keychain. The login keychain is never used. A package works its pin out
before it builds, and isn't signed if the app pins another by then.
While it signs, the throwaway keychain is on the user keychain search list:
every `security` call goes through the one `security` found on `PATH` when the
signing starts, and when it ends, Ctrl-C included, the throwaway keychain is
taken off the list as it is then, leaving any other keychain on it, and
deleted. Once that cleanup begins, Ctrl-C can't stop it until the keychain is
gone; only then does a key source hear how the signing ended, so Ctrl-C can
still stop its report. The list is never set
empty or to a keychain that doesn't exist. A list with no keychain on it that
exists refuses the signing before the key is asked for, so no one approves a
signing that can't happen, and again, on the list as it is then, before the
keychain is added. A list whose other keychains are gone by the end is put
back without them, or left as it is, with one line saying so.

No password is an argument of a program signing runs, since every program on
the machine can read another's arguments in the process list: `security` reads
the identity's password and the throwaway keychain's on its standard input
(`security -i`), and `bin/signing-identity create` gives `op` the
new one the same way, and `openssl` by a pipe. One such line holds 4,094 bytes and no line break, so a
password with a line break, or longer than about 3,500 characters, refuses the
signing before a keychain is made: "Nothing was signed: 1Password's password
holds a line break or is too long, so macOS's security command can't be given
it safely." Any other character is passed as it is.

**An app that signs on its own,** outside `sign.sh`, and changes the keychain
search list should do the same: find `security` once, as an absolute path, and
make every call through it, so a call can never reach another `security` than
the one that read the list; add and remove only its own keychain, on the list
as read at that moment, never a copy read earlier; never set an empty list or
one naming a keychain that doesn't exist; ignore Ctrl-C through its cleanup
until its keychain is deleted, reporting anything only after that; give
`security` a password on its standard input, never as an argument; and run its
tests with `HOME` set to a sandbox, since `security` keeps the user search
list under `HOME`.

**An app's own tests that run signing code** take the sandbox and guard
ReleaseKit's specs use, from `vendor/ReleaseKit/scripts/sandbox-home.sh`:

```bash
. "$root/vendor/ReleaseKit/scripts/ended.sh"
. "$root/vendor/ReleaseKit/scripts/sandbox-home.sh"
rk_on_exit 'rm -rf "${tmp:?}"; rk_sandbox_guard'
rk_sandbox_home "$tmp/home"
# … the test, then, last of all:
rk_done
```

`ended.sh` is what keeps a test that dies partway from passing ("A script that
cleans up after itself").

- **`rk_sandbox_home DIR`** reads this machine's search list, makes `DIR` a
  home with `Library/Preferences` and an empty
  `Library/Keychains/login.keychain-db` (signing wants the list to name a
  keychain that exists), and exports `HOME` as `DIR`. `RK_SANDBOX_REAL_HOME`
  is `HOME` as it was. It also unsets this machine's installed key source
  and approval source, `RK_KEY_SOURCE_PATH` and `RK_APPROVAL_SOURCE_PATH`,
  which a shell profile exports for every app and which point at another
  app's installed files: a signing the test runs would otherwise load that
  key source and could send a real signing request. These two
  (`rk_sandbox_machine_settings` lists them) are all it unsets; the app's own
  settings, set before or after, stay. A test that signs through a stand-in
  key source or approval source of its own sets it after `rk_sandbox_home`:

  ```bash
  rk_sandbox_home "$tmp/home"
  export RK_KEY_SOURCE_PATH="$tmp/key-source.sh"   # the test's stand-in, never the profile's
  ```
- **`rk_sandbox_list_same`** returns 0 when this machine's list is as it was
  read and still names its login keychain (or there is no sandbox), 1
  otherwise, saying nothing.
- **`rk_sandbox_guard`**, last in the test's clean-up, exits 1 when it
  isn't, saying so, whatever the test's own status; otherwise that status
  stands.

**From a Makefile,** `vendor/ReleaseKit/bin/keychain-list-guard COMMAND
[ARG...]` runs the command, reading the user search list
(`/usr/bin/security list-keychains -d user`) before and after it, and fails
when the list changed or no longer names the login keychain, showing it
before and after. It never sets the list and puts nothing back. It exits with
the command's status, 1 when the list isn't as it was, and 2 for usage.
`RK_GUARD_SECURITY` replaces `/usr/bin/security` for ReleaseKit's own tests
alone; no app sets it.

A bare binary is signed as `RK_BINARY_ID_PREFIX.<its name>`. A bundle is
signed inside-out: each piece of its nested code first, deepest first, then
the bundle itself, as its `CFBundleIdentifier`. When its code can't all be
listed (a file that can't be opened, a tool that fails), the signing refuses,
and so does each check of the bundle, since macOS takes a bundle signed over a
piece that was missed. Nothing is signed with the
hardened runtime unless `hardened_runtime` asks for it, on bundles and their
nested code or on every artifact. Code signed with it carries the
entitlements `RK_ENTITLEMENTS` gives the identifier it is signed as, and
verification holds it to them; entitlements for code signed without the
hardened runtime are refused.

While 1Password's prompt is unanswered, signing asks again, every 3 seconds
for up to 2 minutes from the first ask (`RK_SIGNING_WAIT`), never cutting
short an ask already running. When `op` says its
CLI isn't signed in ("not currently signed in", "account is not signed in"),
which no approval changes, it stops at once: "Nothing was signed: 1Password's
CLI isn't signed in at this machine…". With no `op` on `PATH` at all it stops
at once too: "Nothing was signed: 1Password's CLI (op) isn't installed at this
machine…". Whichever way 1Password at this machine gives up for good,
ReleaseKit's own lines say in plain words what went wrong, and no app adds
advice of its own after them.

### A signing key for a script of the app's own

A script of the app's that needs the signing key without `sign.sh` (a build
for another platform, say) gets it the way signing does, so a key source
takes it as it takes signing's: it sources
`vendor/ReleaseKit/scripts/signing-env.sh`, which needs none of the signing
settings until a function that reads them is called, and reads the names an
assembled installer's `install.app.sh` shares (`RK_TOOL` among them), and the
pin `RK_CERTIFICATE` names, from the app it is vendored into, with no
`RK_ROOT` to set ("Set once, in
`install.app.sh`"), and runs
`rk_signing_obtain SIGNING LABEL WHAT FETCH FILE`. That loads the app's key
source (its own `rk_key_source`, or the file `RK_KEY_SOURCE_PATH` names),
shows the key source's own line on where the key comes from, and calls
`rk_key_source SIGNING LABEL WHAT FETCH FILE`; with no key source it runs
`rk_signing_at_machine LABEL FETCH` (below). `SIGNING` is the name the key
source knows the signing by, `LABEL` and `WHAT` what whoever approves it
sees, `FETCH` the script's function that reads the key from 1Password into
`FILE` and the script's variables, and `FILE` where a key source writes a key
it got some other way.

- **Call it bare, under `set -e`.** It returns 0 with `RK_KEY_VIA` set:
  `local` when `FETCH` ran here and read the key, or `remote` when the key
  source wrote `FILE` and set `RK_KEY_PASSWORD`, the key's password, which the
  script takes and clears. Any other status is the key source's own, or 1
  from 1Password at this machine, and is returned as it is, with or without
  `set -e`; in an `if`, `||` or `&&`, bash would drop `set -e` inside the key
  source and every hook it runs.
- **`TMPDIR` is the script's own work folder meanwhile,** as `sign.sh` makes
  it the signing's: a key source keeps what it makes there, and the script
  removes it with its folder. Give the script's `TMPDIR` back once it
  returns.
- **After a `remote` key, `rk_signing_done SIGNING signed|failed [MESSAGE]`,**
  once, last of all, from the script's clean-up once its key file and
  folder are gone, with how the signing ended. It runs the key source's
  `rk_key_done` in a subshell under `set -e`, ignores its status and leaves
  the script's `set -e` as it found it. After a `local` key there is nothing
  to report.
- **Shell tracing (`bash -x`) is off from this call on,** and from
  `rk_signing_at_machine`'s, since the script then holds the password; a
  script that holds one before them or without them (from an `op read` of its
  own, or `rk_op_ask`) turns it off itself first, with `set +x`.
- **The key is the script's to check.** `sign.sh` holds a key to the pin; a
  script signing something else checks its own, and names a `remote` key's
  source as `RK_KEY_SOURCE_NAME` says (`the key source` when unset).

```bash
. "$root/vendor/ReleaseKit/scripts/signing-env.sh"
. "$root/vendor/ReleaseKit/scripts/ended.sh"
example_fetch() {
  op read --account "$account" --out-file "$work/key.p12" "$item/key.p12" >/dev/null || return
  example_password="$(op read --account "$account" "$item/password")" || return
}
example_finish() {
  rm -rf "${work:?}"
  [[ "${RK_KEY_VIA:-}" == remote ]] || return 0
  if (( rk_end_status == 0 )); then rk_signing_done example-signing signed
  else rk_signing_done example-signing failed "the build failed"; fi
}
RK_KEY_VIA=""
work="$(mktemp -d "${TMPDIR:-/tmp}/example-build.XXXXXX")"
rk_on_exit example_finish
example_tmpdir="${TMPDIR:-/tmp}"
export TMPDIR="$work"
rk_signing_obtain example-signing "example-tool for the other platform" "commit $commit" example_fetch "$work/key.p12"
TMPDIR="$example_tmpdir"
if [[ "$RK_KEY_VIA" == remote ]]; then
  example_password="$RK_KEY_PASSWORD" RK_KEY_PASSWORD=""
fi
# … the build, then, last of all:
rk_done
```

Before anything slow, it may ask whether anything could sign at all
(`rk_key_source_can_take`, "An installed key source").

### A release key for another platform

A build for another platform signed with a key of its own (a PKCS12
keystore that a build tool such as Gradle reads) needs no script of the
app's beyond its settings and one hook. Its build script sources
`keystore-core.sh` last; its key script sources `keystore-new.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
. "$root/bin/lib/signing.sh"                     # the app's signing settings, below
export JAVA_HOME="${JAVA_HOME:-/path/to/a/jdk}"  # keytool is JAVA_HOME's, or PATH's
RK_KEYSTORE_ARTIFACTS=other/app/build/outputs/apk/release/app-release.apk   # what it makes to install
rk_keystore_build() { "$root/other/gradlew" --console=plain --no-daemon -p "$root/other" assembleRelease; }
. "$root/vendor/ReleaseKit/scripts/keystore-core.sh" "$@"
```

```bash
RK_KEYSTORE_ITEM_VAR=EXAMPLE_TOOL_KEY_OP_ITEM          # its value: op://VAULT/ITEM
RK_KEYSTORE_CERT_SHA256="…"                            # the key script prints it
RK_KEYSTORE_ALIAS=example_tool
RK_KEYSTORE_SIGNING_NAME=example-tool-other-release
RK_KEYSTORE_LABEL="example-tool for the other platform"
RK_KEYSTORE_FILE_VAR=EXAMPLE_TOOL_KEYSTORE             # what the build reads
RK_KEYSTORE_PASSWORD_VAR=EXAMPLE_TOOL_KEYSTORE_PASSWORD
RK_KEYSTORE_TITLE="Example Tool Release Key"           # for the key script
RK_KEYSTORE_DNAME="CN=Example Tool"
```

`RK_KEYSTORE_ARTIFACTS`, above, names what the build makes to be installed.

**`keystore-core.sh [--throwaway]`**, in order:

1. **The old build goes:** each file of `RK_KEYSTORE_ARTIFACTS` is removed
   before anything else can refuse or fail, and again when the run ends unless
   the build passed. So an `adb install` of it, in a make target of the app's
   own say, finds what was just built or nothing. Each is a file inside the
   app's own folder: one reached through a link, a folder, or a path that leads
   out of it refuses the build, exit 2, with nothing removed, and so does a
   build that names none.
2. **The settings** (`rk_keystore_check_settings WHO`): exits 2 naming each
   one unset or malformed, never echoing a value. `WHO` is the script's
   name.
3. **What it needs:** `keytool`, then, unless a key source could take the
   signing now (`rk_key_source_can_take RK_KEYSTORE_SIGNING_NAME`), `op`:
   "WHO: needs the 1Password CLI, op", exit 1, before anything slow.
4. **A work folder** under `TMPDIR`, removed when the run ends, however it
   ends.
5. **The key,** through `rk_signing_obtain`, called bare, with `TMPDIR` the
   work folder while it runs: from 1Password at this machine (the item's
   `keystore` file and `password` field) or from the key source. A key
   source's status other than 0 ends the run with that status.
6. **The pin:** the keystore's certificate SHA-256 must be
   `RK_KEYSTORE_CERT_SHA256`, or "Nothing was signed: the release key's
   password from FROM didn't open it." or "Nothing was signed: the release
   key from FROM has certificate SHA, not the pinned PIN.", exit 1. `FROM` is `1Password`, or a `remote`
   key's `RK_KEY_SOURCE_NAME` (`the key source`).
7. **The build:** the two variables exported, every `OP_` variable unset,
   then `rk_keystore_build`, in a subshell under `set -e`; its status is the
   run's, but 1 when it passes without having made each file of
   `RK_KEYSTORE_ARTIFACTS`.
8. **The report:** after a `remote` key, once the folder is gone and the
   password variable unset, `rk_signing_done` with `signed`, or `failed` and
   "the build failed", "the build made no FILE", "the release key's password
   didn't open it" or "the release key isn't the pinned one".

`--throwaway` skips 3, 5, 6 and 8: it makes a key for the run with `keytool`
(`CN=throwaway`, two days, its password made at random), never reads
1Password or a key source, and deletes the key with the folder. What it
builds is signed by a certificate nothing pins, so `rk_keystore_build`, which
sees `RK_KEYSTORE_THROWAWAY=true`, writes it where nothing installs it as the
release, or the app's install step checks the pin.

**`keystore-new.sh`** makes the key straight into 1Password, for the app's
key script, run by the app's maintainer from a terminal. With the item's
variable unset it makes the item in the account's built-in vault, titled
`RK_KEYSTORE_TITLE`; set, it makes that item. It needs `keytool` and
`op`, waits for 1Password's approval (`rk_wait_for_op`),
refuses an item already there ("A new key couldn't update an app the old one
signed"), makes a 4096-bit RSA key for `RK_KEYSTORE_DNAME`, creates a
Password item from 1Password's template (its password the keystore's, given
to `op` on its input, `RK_KEYSTORE_NOTE` its note and
`RK_KEYSTORE_TAGS` its tags) with the keystore attached, reads both back and
refuses a key that doesn't match, then prints the next steps and the
certificate's SHA-256, with colons and as `RK_KEYSTORE_CERT_SHA256` pins it.

`scripts/keystore.sh` holds what a script of the app's own may ask, once it has
sourced `signing-env.sh`: `rk_keystore_check_settings WHO [build|throwaway|make]`,
`rk_keystore_fingerprint FILE PASSWORD` (keytool's form) and
`rk_keystore_sha256 FILE PASSWORD` (the pin's), the password reaching
`keytool` through its environment.

### The 1Password wait, for a script of the app's own

`rk_signing_at_machine LABEL FETCH` is 1Password at this machine alone, as
`rk_signing_obtain` asks it with no key source. A script of the app's own
calls it itself only for what no key source gives (an item other than the
signing key, say): it asks, says, waits and gives up exactly as signing does,
reading `RK_SIGNING_WAIT` and `RK_SIGNING_TRIES`, and returns 0 once `FETCH`
succeeds, 1 otherwise.

`FETCH` is the name of a function in the script's own shell. It reads what it
needs with `op`, sets the script's variables and writes its files, and returns
non-zero at its first failing `op` call, with `op`'s error on stderr. It runs
inside an `if`, so `set -e` is off in it: end each `op` call with `|| return`.

```bash
. "$root/vendor/ReleaseKit/scripts/signing-env.sh"
example_fetch() {
  example_password="$(op read --account "$account" "$item/password")" || return
}
rk_signing_at_machine "example-tool for the other platform" example_fetch
```

`rk_wait_for_op WHO` is for a script that runs `op` commands of its own that
aren't a signing (making an item, say), as `bin/signing-identity` does: it asks
`op vault list` for the app's account until 1Password approves this shell, so
the script's own `op` calls that follow find it approved. `WHO` names the
script in its lines.

- **It needs the account.** `RK_SIGNING_OP_ACCOUNT_VAR` names the variable
  that holds it; without the setting, or with that variable unset, it refuses
  at once, before asking, saying which to set.
- **It waits as signing does:** `RK_SIGNING_WAIT` (default 120 seconds, a bad
  value warned of and the default kept) and `RK_SIGNING_PAUSE` (default 3
  seconds between asks), with `RK_OP_WAIT_TRIES`, a whole number above 0,
  capping the asks; any other value of it is no cap.
- **Its lines,** on stderr: "Approve the 1Password prompt to continue..."
  after the first failed ask, "Waiting up to 2 minutes for it; Ctrl-C
  stops." before the first pause, and "WHO: 1Password never approved this
  shell." when the wait or the tries run out.
- **Without `op` it stops at once,** after one ask, with signing's line for a
  missing `op`: "Nothing was signed: 1Password's CLI (op) isn't installed at
  this machine, so nothing can provide what WHO needs."
- **When `op` says its CLI isn't signed in,** which no approval changes, it
  stops at once, at the first ask or partway through the wait, with signing's
  lines for it: "Nothing was signed: 1Password's CLI isn't signed in at this
  machine, so no approval can provide what WHO needs. op said: ERROR" and "Check
  that the 1Password app is running and unlocked, with its command-line
  integration on, then run it again." It stops so too, with signing's line
  for it, when `op` finds no such account (`noaccount`, below).
- **It returns 0 or 1 and calls no hook,** so `rk_wait_for_op WHO || exit 1`
  is safe, and the script says anything only it knows itself.

```bash
. "$root/vendor/ReleaseKit/scripts/signing-env.sh"
rk_wait_for_op bin/new-key || exit 1
op item create --account "${!RK_SIGNING_OP_ACCOUNT_VAR}" --category "API Credential" --title "example-tool key"
```

The wait itself is `scripts/op-ask.sh`, which `signing-env.sh` sources and a
script may use alone for lines of its own. Every name it has starts with
`rk_op_` or `RK_OP_`, its locals' too, so `FETCH` sees the script's variables;
it sets no shell option and no trap, prints only to stderr, and reads only its
own `RK_OP_` inputs, never the app's settings:

| Input | Unset | Set |
|---|---|---|
| `RK_OP_WAIT` | 120 | seconds to wait, from the first ask; anything but a whole number above 0, empty included, is warned of before the first ask, and 120 holds |
| `RK_OP_TRIES` | no cap | a whole number above 0 caps the asks; anything else is no cap |
| `RK_OP_PAUSE` | 3 | seconds between asks, a fraction allowed; empty or not a number is 3. Never more than what is left of the wait |
| `TMPDIR` | `/tmp` | where `op`'s errors are kept while it asks, as `releasekit-op.*`, removed on every return |

A script maps its settings onto them in locals, an unset one as the default
itself (`local RK_OP_WAIT="${RK_SIGNING_WAIT-120}"`), never as a bare
`local`, which bash 3.2 reads as set and empty.

- **`rk_op_ask LABEL FETCH [STOP]`** asks until `FETCH` succeeds (0), or
  returns 1 with `RK_OP_ERROR`, the last line `op` printed, and `RK_OP_ENDED`:
  `signedout` (asked once, nothing said), `noaccount` (`op` said "no account
  found for filter", the account named isn't on this machine: asked once,
  nothing said), `noitem` (`op` said "isn't an item in", in a vault or in
  any, the item named isn't in 1Password: asked once, nothing said),
  `missing` (`FETCH` returned 127, a command not found, so no `op` on `PATH`:
  asked once, nothing said), `stopped` (`STOP ERROR`, called inside an `if`
  after any failure but a signed-out, no-account, no-item or missing one,
  succeeded; nothing said of that failure) or `never` (the wait or the tries
  ran out). It says
  each of these at most once: the bad wait before the first ask, "Approve the
  1Password prompt to sign LABEL (op said: ERROR)" after the first failure,
  and "Waiting up to 2 minutes for it; Ctrl-C stops." before the first pause.
  The wait is checked only between asks, never cutting one short. It prints
  no last line and calls no hook.
- **`rk_op_say_ended LABEL`** prints signing's last lines for how it ended:
  for `signedout`, "Nothing was signed: 1Password's CLI isn't signed in at
  this machine, so no approval can provide what LABEL needs. op said: ERROR"
  and `RK_OP_SIGN_IN_ADVICE`; for `noaccount`, "Nothing was signed: the
  1Password account this app names isn't on this machine, so no approval can
  provide what LABEL needs. op said: ERROR"; for `noitem`, "Nothing was
  signed: the item this app names isn't in 1Password, so no approval can
  provide what LABEL needs. op said: ERROR"; for `missing`, "Nothing was signed:
  1Password's CLI (op) isn't installed at this machine, so nothing can
  provide what LABEL needs."; for `never`, "1Password never provided what
  LABEL needs. Last error from op: ERROR"; for `stopped`, nothing.
- **`RK_OP_SIGN_IN_ADVICE`**: "Check that the 1Password app is running and
  unlocked, with its command-line integration on, then run it again."
- **The pieces:** `rk_op_signed_out ERROR` (succeeds on `op`'s words for a
  CLI that isn't signed in), `rk_op_ended_by ERROR` (prints `signedout`,
  `noaccount` or `noitem` for an error no approval changes, failing for any
  other), `rk_op_now` (`date +%s`), `rk_op_sleep SECONDS`,
  `rk_op_bound` (prints the wait, returning 1 for a bad `RK_OP_WAIT`),
  `rk_op_left START BOUND` (0 when the clock can't be read),
  `rk_op_pause START BOUND`, `rk_op_wait_words SECONDS` ("2 minutes",
  "90 seconds"), `rk_op_say_waiting BOUND` and `rk_op_say_bad_wait VALUE`.
  `date` and `sleep` are found on `PATH` at each call, so a test's own replace
  them.

### An installed key source

Another app may install a key source for every app to share: a bash file
that defines the key source hook. One name says where the file lives,
`RK_KEY_SOURCE_PATH`: a path, or several separated by `:` as in `PATH`, the
first that exists the one loaded. A later one is an older release's file,
kept so the line about a file that is too old can still name it. The file
names itself and declares the command it runs; the app sets neither.

**An app reads the path from the signer's shell profile,** with no variable
of its own and no default path, so its repository names no other app's file.
Each signer's profile exports it, once, for every app on the machine:

```bash
export RK_KEY_SOURCE_PATH="$HOME/.example-signer/lib/key-source.sh"   # in each signer's shell profile
```

The loader reads `RK_KEY_SOURCE_PATH` as the shell holds it when it loads,
so a value in the environment wins wherever the app's settings set none.
Unset there, there is no key source (`none`, below), and the key comes from
1Password at this machine, as for an app that names none. An app that keeps
its own checkout's copy of the file, the one that installs it, say, may set
the path outright in its settings instead, so its own release signs through
the copy it is releasing rather than the one installed:

```bash
RK_KEY_SOURCE_PATH="$root/lib/key-source.sh"   # the checkout's own copy, never the profile's
```

`bin/package` loads it before the app's checks and build whenever it will
sign with `op` (never with `--sign adhoc`, `--preflight` or `--help`), so a
line about it comes before the build, and `local_sign=op`, the default,
counts a ready one as a key source; signing loads it when it gets the key (`rk_signing_obtain`)
otherwise, as when `sign.sh` runs alone. Both go through
`rk_key_source_load`, which an app's own script may also call. It loads once:
called again, or in a subshell after, it answers as before and says nothing.
It returns 0 only when the file is ready, and leaves what it decided in
`RK_KEY_SOURCE_STATE`:

- `own`: the app defines `rk_key_source` itself, or any of the other four
  functions below, which wins; the file is never sourced, so nothing of the
  app's is replaced or removed.
- `none` (no path) or `missing` (nothing there): nothing is said, and the key
  comes from 1Password at this machine.
- `writable`: another user could change the file, so it is never sourced
  into the shell that reads the key. Its group or anyone may write it (or the
  file a link names): "Signing at this machine: the key source at FILE can be
  changed by users other than its owner, so it wasn't loaded; to load it, run:
  chmod go-w FILE". It belongs to another user than the one running: "… the
  key source at FILE belongs to OWNER, not USER, so it wasn't loaded; install
  it again as USER". Or its group or anyone may write a folder above it (or
  above the file a link names, or any other on the way to it), up to
  `/`, one that isn't root's with the
  sticky bit, as `/tmp` is: "… the key source at FILE is in FOLDER, which
  users other than its owner can change, so it wasn't loaded; to load it,
  run: chmod go-w FOLDER". Or a folder above it (or above the file a link
  names), up to `/`, belongs to another user than the one running and root,
  who could rename the file away and put another in its place: "… the key
  source at FILE is in FOLDER, which belongs to OWNER, not USER, so it wasn't
  loaded; install it again in a folder of USER's own".
- `old`: the file returned non-zero when sourced, or lacks one of the
  functions below (one guarded on a function this ReleaseKit hasn't defines
  nothing, so reads as this): "Signing at this machine: the key source at
  FILE doesn't define what APP's signing needs; install it again", saying
  what it found rather than guessing which of the two is older.
- `no-command`: the command the file declares is neither on `PATH` nor in
  `~/.local/bin`: "Signing at this machine: the key source at FILE needs
  COMMAND, which isn't on PATH or in ~/.local/bin".
- `ready`: the file's functions are the key source hook. A command it found
  only in `~/.local/bin` has that folder added to `PATH`, last, so nothing
  else there shadows a tool `PATH` already has. It stays there for the rest
  of `bin/package`, the app's checks and build included, or, loaded by a
  signing alone (`sign.sh`), for that signing.

`FILE` is shown with `~` for `HOME`, and `APP` is `RK_DISPLAY_NAME` (or
`RK_TOOL`, or `this app`). Each line goes to stderr, once, and then the key
comes from 1Password at this machine, with whatever a file that can't be used
defined, and the two names it may set, put back as they were.

**The file,** sourced inside a function with `set -u` off and its output on
stderr, prints nothing, sets no shell option and no trap, uses no `declare`
or `local` at its top level (each would make a variable of the loader's), and
returns 0. It defines:

- `rk_key_source` and `rk_key_done`, as above;
- `rk_key_source_possible SIGNING`, 0 when it could take that signing now,
  either because it is where the signing goes or because it stands ready to
  take it when 1Password at this machine fails.

It may also define `rk_key_source_way SIGNING LABEL`, printing one line in its
own words saying where this signing's key is about to come from; signing
shows that line as it is, just before the hook runs, and says nothing of its
own there. And it may define `rk_key_source_help`, printing one line in its
own words about how a release's signing reaches its approver: `bin/release`
shows its first line as it is where its help and its refusal of an agent's
release speak of signing ("Words that name the app"), in a subshell under
`set -e`, and prints nothing there without one, or when it fails. A hook's
wording comes from the hook itself, so ReleaseKit adds none to it.

It may set two names: `RK_KEY_SOURCE_COMMAND`, the command its functions run,
and `RK_KEY_SOURCE_NAME`, its name in the messages about a `remote` key. It
sets no other `RK_` name. Its first line is one `declare -F` over every
ReleaseKit function it calls, then `|| return 0`, so in an app whose
ReleaseKit lacks one it defines nothing, and reads as too old there rather
than failing partway.

**`rk_key_source_can_take SIGNING`** loads the key source and returns 0 when
it is ready (or the app's own) and its `rk_key_source_possible SIGNING`
returns 0 having printed nothing; 1 otherwise. It prints nothing but the
load's one line, and leaves `set -e` as it found it. A script of the app's
own asks it before anything slow, to refuse at once when neither the key
source nor `op` could sign:

```bash
if ! rk_key_source_can_take example-signing && ! command -v op >/dev/null; then
  echo "build: needs the 1Password CLI, op" >&2
  exit 1
fi
```

### An installed approval source

Another app may install an approval source for every app to share: a bash
file that defines the approval hooks, `rk_app_option` and `rk_approve`, with
the words it takes and the rule it holds them to. One name says where the
file lives, `RK_APPROVAL_SOURCE_PATH`: a path, or several separated by `:`,
the first that exists the one loaded. As for a key source, an app reads it
from the signer's shell profile, with no variable of its own and no default
path, and a value in the environment wins wherever the app's settings set
none; an app that keeps its own checkout's copy of the file may set the path
outright instead ("An installed key source").

```bash
export RK_APPROVAL_SOURCE_PATH="$HOME/.example-approver/lib/approval-source.sh"   # in each signer's shell profile
```

Unset there, there is no approval source (`none`, below).

`bin/release` loads it through `rk_approval_source_load` once its own
`rk_say`, `rk_die` and `rk_usage_die`, `approval.sh` and `RK_DISPLAY_NAME`
are in place, so the file's guard finds them, and before it reads its
options, so the file's `rk_app_option` takes them. It loads once, and leaves
what it decided in `RK_APPROVAL_SOURCE_STATE`:

- `own`: the app defines `rk_app_option`, `rk_approve` or
  `rk_approval_help` itself; the file is never sourced.
- `none`: no path; no approval check, as without `rk_approve`, so a real
  release goes on only on `yes` typed at the terminal, never in an agent's
  shell ("Who may release").
- `missing`, `writable` or `old`: one line naming the file ("Approving at
  this machine: there's no approval source at FILE", "… can be changed by
  users other than its owner, so it wasn't loaded; to load it, run: chmod
  go-w FILE", or the key source's other three lines for another user's file,
  a folder others may write and a folder another user owns, and for `old`,
  "… is a different version from what APP's release takes; update whichever
  of the two is older", since a file guarded on a function this ReleaseKit
  lacks, from a later release, reads as `old` too). A dry run
  goes on with no approval check; a real release is refused: "bin/release:
  no approval source could be loaded, so nothing can approve this release; a
  dry run needs none." An app that names a
  source has said its releases need one.
- `ready`: the file's functions are the hooks. A command it declares that is
  neither on `PATH` nor in `~/.local/bin` gets one line ("… needs COMMAND,
  which isn't on PATH or in ~/.local/bin"), and the file is ready all the
  same: it checks its command where it needs it. One found only in
  `~/.local/bin` has that folder added to `PATH`, last.

`FILE` is shown with `~` for `HOME`; each line goes to stderr, once.

**The file,** sourced inside a function with `set -u` off and its output on
stderr, prints nothing, sets no shell option and no trap, uses no `declare`
or `local` at its top level (each would make a variable of the loader's),
gives every name of its own a prefix of its own (never a bare `message` or
`words`, and never the core's `version`: it reads the version from
`rk_approve`'s third argument), and returns 0. Its first line is one
`declare -F` over every ReleaseKit function it calls, then `|| return 0`, so
in an app whose ReleaseKit lacks one it reads as too old. It names the app
only as `rk_app_name` prints it, in its own lines and those it passes
`rk_refuse_unrelayed` and `rk_relay_help`, keeping no helper of its own for
it, and holds the words approving a release to naming it through
`rk_refuse_unless_named` alone, never matching names itself.

### What an approval source and ReleaseKit hold each other to

An installed approval source runs inside apps on other ReleaseKit releases
than the one it was built against, so what each side holds the other to is
a fixed list, kept from 0.5.0 on: a later release may add names, but never
changes what one means, and a changed function is a function of a new name,
which the loader then requires. A name taken off the list is refused when
called, never given another meaning: 0.6.0 took off the two that held one
text at a time ("What 0.6.0 breaks"). The list is also
`scripts/approval-source-api.sh`, vendored with the scripts, for the file's
own check.

- **Functions it may call:** `rk_die MESSAGE`, `rk_say MESSAGE`,
  `rk_usage_die MESSAGE`, `rk_refuse_unless_named MESSAGE QUOTED [WHAT]`,
  from 0.6.0, `rk_refuse_unrelayed DRY_RUN APP FORMS` and
  `rk_relay_help APP FORMS`, and, from the release after 0.6.0,
  `rk_app_name` (the app's name in words: `RK_DISPLAY_NAME`, else `RK_TOOL`,
  else `this app`), as `bin/release` and `approval.sh` give them.
- **Functions it defines:** `rk_app_option OPTION [VALUE]` (0 having set
  `RK_OPTION_TAKES` to 1 or 2, non-zero for "not mine"),
  `rk_approve DRY_RUN TOOL VERSION` (non-zero, or an exit, refuses; it may
  set `RK_RECORD_LINE`, which ends the description and is the tag's second
  message), and, optionally, `rk_approval_help` (lines `bin/release --help`
  prints after the app's own help).
- **Names it reads:** `RK_APPROVAL_NAMES`, `RK_DISPLAY_NAME` and `RK_TOOL`.
- **Names it sets:** `RK_OPTION_TAKES` and `RK_RECORD_LINE`, from its
  functions, and `RK_APPROVAL_SOURCE_COMMAND`, the command its functions
  run, at its top level.

### The 1Password wait, for a key source

An installed key source runs inside apps on other ReleaseKit releases than
the one it was built against, older and newer, so what it may use of the
wait is a fixed list, kept from 0.4.0 on: a later release may add names, but
never changes what one of these means, and a new behaviour gets a new name.
One is taken away only as a break its README's "What X breaks" records, as
0.7.0 took away the app's hook a key source ran ("What 0.7.0 breaks") and
0.10.0 the function it ran it through ("What 0.10.0 breaks"). A key source
guards on each function it calls (its first line), so in an app whose
ReleaseKit lacks one, a name taken away included, it reads as too old. The
list is also `scripts/key-source-api.sh`, vendored with the scripts, which a
key source's own check may source from an app's `vendor/ReleaseKit/scripts/`
to hold its file to these names.

What ReleaseKit asks of a key source is kept the same way: each function's
name and arguments (`rk_key_source SIGNING LABEL WHAT FETCH FILE`,
`rk_key_done SIGNING signed|failed [MESSAGE]`,
`rk_key_source_possible SIGNING`, `rk_key_source_way SIGNING LABEL`, and,
from 0.6.0, `rk_key_source_help`, optional, a new name beside the others) and
what its status and output mean, `RK_KEY_VIA`'s two words and
`RK_KEY_PASSWORD`, what `RK_KEY_SOURCE_COMMAND` and `RK_KEY_SOURCE_NAME`
say, and how the file is loaded ("An installed key source"). A change to one
is a function of a new name, which the loader then requires, so an older
file reads as too old rather than being called the old way.

- **Functions:** `rk_op_ask LABEL FETCH [STOP]`, `rk_op_say_ended LABEL`,
  `rk_op_signed_out ERROR`,
  `rk_signing_at_machine LABEL FETCH`, and the clock's: `rk_op_now`,
  `rk_op_sleep SECONDS`, `rk_op_left START BOUND`, `rk_op_pause START BOUND`,
  `rk_op_bound`, `rk_op_wait_words SECONDS` and `rk_op_say_waiting BOUND`,
  each as "The 1Password wait, for a script of the app's own" says.
- **Inputs:** `RK_OP_WAIT`, `RK_OP_TRIES` and `RK_OP_PAUSE`, read as its table
  says (unset, empty or a bad value alike), and `TMPDIR`.
- **Outputs:** `RK_OP_ERROR`, and `RK_OP_ENDED`: empty, `signedout`,
  `noaccount` (from 0.9.0), `noitem` (from 0.9.0), `missing`, `stopped` or
  `never`.
- **Contracts:** `FETCH`'s and `STOP`'s, and `rk_op_say_ended`'s lines for each
  ending, as given there.
- **Constant:** `RK_OP_SIGN_IN_ADVICE`.

**Its settings are signing's.** It maps them onto the wait as signing does,
the defaults written out, so `RK_SIGNING_WAIT`, `RK_SIGNING_TRIES` and
`RK_SIGNING_PAUSE` govern its ask at this machine too, and it has no setting
of its own that asks differently for one signing than for another:

```bash
local RK_OP_WAIT="${RK_SIGNING_WAIT-120}" RK_OP_TRIES="${RK_SIGNING_TRIES-}" RK_OP_PAUSE="${RK_SIGNING_PAUSE-}"
```

**One rule for every signing.** When its `rk_key_source_possible` says it
could take the signing, it asks 1Password at this machine with a `STOP` that
always succeeds, so any failure there, an unapproved prompt included, goes to
it at once, as does a signed-out or missing `op`, no such account or no such
item, which end the ask before `STOP`; it says so in a line of its own. When it couldn't, it waits as
signing does and ends with `rk_op_say_ended`, whose lines say in plain words
what went wrong; no app's advice follows them.

### A build on a client device

An app whose build for another platform runs on a client device puts its
latest build on one over USB in one step, from the client's push script
(`other/bin/push`, or a Makefile target that runs it) built over
`scripts/device-push.sh`. The client gives its names and its build; the core
decides what to build, install and open:

```bash
#!/usr/bin/env bash
set -euo pipefail
client="$(cd "$(dirname "$0")/.." && pwd)"
. "$client/bin/lib/app.sh"                           # the client's own settings, below
rk_device_build() { "$client/bin/build-release"; }   # the release build, over keystore-core.sh
. "$client/../vendor/ReleaseKit/scripts/device-push.sh" "$@"
```

```bash
# shellcheck shell=bash
# other/bin/lib/app.sh: the client's own settings
client="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
. "$client/../bin/lib/signing.sh"                    # shared with the host: RK_KEYSTORE_CERT_SHA256, the release key's pin
sdk="${EXAMPLE_SDK:-/path/to/the/sdk}"
RK_DEVICE_DISPLAY_NAME="Example Client"              # the app's name when unset
RK_DEVICE_PACKAGE=com.example.tool
RK_DEVICE_ARTIFACT="$client/app/build/outputs/apk/release/app-release.apk"
RK_DEVICE_SOURCES=("$client/app/src" "$client/app/build.gradle.kts" "$client/gradle")
RK_DEVICE_ADB="$sdk/platform-tools/adb"              # adb on PATH when unset
RK_DEVICE_APKSIGNER="$sdk/build-tools/36.0.0/apksigner"
```

**The client's own settings.** A client build keeps a settings file of its
own, `<client>/bin/lib/app.sh`, beside its scripts, as the app keeps
`bin/lib/app.sh`: its name, package, build file and sources, and anything
else only the client's scripts read (a debug build, say). Its push, release
build and key scripts source it, never the host's settings, and each still
defines its own hooks. It shares only the signing and keystore settings with
the host, sourcing the shared signing file the host's settings load too: the
1Password account, the key source, and the release key and its pin.
ReleaseKit never reads the file itself; the core takes its names as the push
script sets them.

**A push never sets `RK_DISPLAY_NAME`.** That is the app's own name, set once
with the names the installer shares ("Set once, in `install.app.sh`"), and
with an assembled installer a push that sets it to other words is refused,
exit 2. The build on the device is named by `RK_DEVICE_DISPLAY_NAME`, set in
the client's own settings, in the push's "building …" and "opened … on …"
lines; unset, it is `RK_DISPLAY_NAME`, else `RK_TOOL`, else
`RK_DEVICE_PACKAGE`.

First, a push from a checkout that is behind `origin` is refused, as a package is
("Old code is refused", under "Packaging"), before the device is looked for. A
Makefile target may run a push, and make marks all it runs a test, so here
`RK_SANDBOX` means one only where `HOME` is a sandbox too.

Then, in order, each step's line starting `==`:

1. **The device:** the app's `rk_device_connect`, given the script's
   arguments, prints the device's serial and, after a tab, its name (it may
   connect first, and ask on stderr). Without the hook, the one device `adb
   devices` lists as ready, or the one `RK_DEVICE_SERIAL` names, its name its
   model; the script then takes no arguments.
2. **The build,** only when there is none yet, when a file under
   `RK_DEVICE_SOURCES` is newer than it, or when `apksigner` doesn't show it
   signed with the release key (`RK_DEVICE_CERT_SHA256`, else
   `RK_KEYSTORE_CERT_SHA256`), saying which. The old build is removed, then
   `rk_device_build` builds it, in a subshell under `set -e`, so one that fails
   or writes nothing leaves nothing to install, and a new build that still isn't signed with
   the release key is refused, nothing installed. `RK_DEVICE_CERT_SHA256=none`
   is for a build no release key signs (a debug build, under a package name of
   its own): its signature is never read.
3. **The install,** `adb install -r`, unless the device already has this very
   build: the SHA-256 of the package's first file there (`pm path`) is the
   build's.
4. **Open it:** `am start -n RK_DEVICE_LAUNCH` (`PACKAGE/.MainActivity` by
   default), then a line to turn wireless debugging off when the device is
   attached over the network.

Each refusal is one line in plain words, naming no app and no device but by
its serial: no device attached, several (set `RK_DEVICE_SERIAL`), one that
hasn't allowed USB debugging from this computer, a build that failed or isn't
signed with the release key, an install the device refused, an app the
device couldn't open. It exits 0 once the app is open, 2 for a setting or an
argument it can't take, 1 for a refusal, and otherwise with the status of
`rk_device_connect`, `rk_device_build` or `adb install`, unchanged. It never
stops adb's server, which a device attached over the network drops with, nor
a build tool's daemon.

## Adopting ReleaseKit: a checklist

1. Pick a tag, or a pushed commit of `main`. From a clean ReleaseKit
   checkout at it, run `bin/vendor ~/path/to/app vX.Y.Z` (or the commit's
   full sha; "Vendoring the scripts"). Commit `vendor/ReleaseKit/` as it is,
   and never edit it.
2. Write `releasekit.conf` with only the choices that differ from the
   defaults ("Choices"):
   - `installer` and `wrapped`, for the installer (step 7);
   - `hardened_runtime`: `none` unless the app wants the hardened runtime on
     its bundles or on everything;
   - `fetch=curl` when the repository is public and installs with `curl`
     rather than a signed-in `gh`;
   - `local_sign`: nothing, since a `--local` build is signed with the release
     identity or fails, never ad hoc (`op`, the default: an installer that
     holds the archive to its pin refuses an ad hoc one, and an app's
     permissions may hang on its signature); `local_sign=auto` only for an
     app that wants a `--local` build signed ad hoc on a machine with neither
     `op` nor a key source.
3. Set the required names: `RK_TOOL`, `RK_REPO`, `RK_ASSET`,
   `RK_BINARY_ID_PREFIX`, `RK_MIN_MACOS`, `RK_IDENTITY`, `RK_RELEASE_SHA1`
   (or `RK_CERTIFICATE`, the certificate itself, which with an assembled
   installer goes in `install.app.sh` alone, step 7) and the two
   `RK_SIGNING_OP_*_VAR`. Then set any optional name the app
   needs, each in the script that reads it ("Settings and hooks"). Where its
   messages should read differently from `RK_TOOL`: `RK_DISPLAY_NAME` for its
   name, `RK_DESCRIPTION_NOUN` for what the release description calls it,
   `RK_SIGNING_LABEL` for what whoever approves a signing sees, and
   `RK_SIGNING_PROGRESS_LABEL` for the "Signing …" line. `RK_ARCHS` when it
   runs on Intel too, or to have each artifact's slices checked: an app's
   own check of each binary's slices is replaced by `RK_ARCHS`, so drop it
   from the app's checks and from what it adopts. Likewise drop the app's
   own pin of the macOS its programs are built for (`-mmacosx-version-min`,
   or a `MACOSX_DEPLOYMENT_TARGET` of its own in a Makefile or script):
   `bin/package` aims every build at `RK_MIN_MACOS` ("Every build aims at
   `RK_MIN_MACOS`"). A build outside `bin/package` that must run on an older
   macOS than the one building it keeps its pin as a Makefile's `?=`, which
   `bin/package`'s value replaces, never `=`, which beats it. With an assembled
   installer, set `RK_MIN_MACOS` and `RK_ARCHS` once, in `install.app.sh`
   (step 7), and nowhere else: `bin/package` and `bin/release` read them
   there, and refuse them set to other words in the app's own settings. With
   its own installer, set them where `bin/package` and `bin/release` both see
   them. Then `RK_BUILD_MIN_MACOS` when it builds on a newer macOS
   than it runs on, and `RK_ENTITLEMENTS` when code signed with the hardened
   runtime needs entitlements.
4. Write `bin/package`: name its checks before signing in
   `RK_PACKAGE_GATES` and its builds in `RK_PACKAGE_JOBS`, make targets both,
   and define `rk_build`, which prints the path of each program and bundle
   those builds make, plus `rk_preflight`, `rk_manifest_fields` and
   `rk_after_build` (a step once everything is built) if needed, then source
   `package-core.sh "$@"`. The core runs the builds side by side with the
   gates, so the app starts no runner of its own for them, inside `rk_build`
   or anywhere, and `rk_build` never looks at what they make ("Packaging").
   Every path `rk_build` prints needs its target in `RK_PACKAGE_JOBS`, and each
   target must be phony, or an earlier build's file ships as this commit's.
   Each target only builds, into a folder of its own, and does first what it
   needs (a generated project, say, written once when two builds read it). An
   app that wrote its version or commit into a bundle's `Info.plist` itself
   stops, since the core stamps each bundle (`RKBuildCommit` for the commit).
   Have git ignore `dist/`, where a release puts its archive, and what the builds,
   the checks and the hooks write, or no release goes on.
   A build with Xcode is `releasekit-xcode.mk`'s, whose two lines are the app's
   Makefile ("An app built with Xcode"), never `xcodebuild` lines of its own.
5. Write `bin/release`: name every check the release runs, make targets, in
   `RK_RELEASE_GATES`, define `rk_verify` and `rk_description_preamble` if
   needed (never to say how to update, which the description says itself),
   then source `release-core.sh`. Each is one of the gates made of the app's lists
   ("Every check at once"), which record themselves ("A gate's record").
6. Decide who may release. To release on someone's word, define `rk_approve`,
   with `rk_app_option` for its options, or load an installed approval
   source, whose path each signer's shell profile exports
   (`RK_APPROVAL_SOURCE_PATH`, "An installed approval source"). Without
   them, anyone who can sign can release from their own terminal, typing
   `yes` when asked, and no agent can ("Who may release"). When that word
   must name the app, set `RK_APPROVAL_NAMES` to every name it goes by
   (unless `RK_DISPLAY_NAME` and `RK_TOOL` are its only ones), and have
   `rk_approve` pass both the whole message and the words quoted from it to
   `rk_refuse_unless_named`
   ("Words that name the app"), every app's release script alike, rather
   than matching names itself or checking only one of them.
7. Choose the installer:
   - **Assembled:** write `install.app.sh` (with `rk_after_install` if
     needed, and `rk_next_step` for the app's own last line, never printing
     how to open or restart the app, which the
     installer's closing lines say, with `RK_OPEN_COMMAND` when `open` and
     the bundle's path isn't how it opens, `RK_LAUNCH_AGENT` when a launch
     agent runs the app (and `RK_LAUNCH_AGENT_BINARY` when it runs a binary
     rather than the bundle) in place of a restart of its own,
     `RK_RESTART_COMMAND` when the app has a command that restarts it,
     `RK_EXTRA_LAUNCH_AGENTS` when another launch agent runs a binary of
     its own, `RK_MIN_MACOS` and `RK_ARCHS`, set
     here alone as in step 3, and `RK_CERTIFICATE` (or
     `RK_RELEASE_SHA1`) and `RK_IDENTITY` if it must refuse anything not
     signed with the pinned certificate), then run
     `vendor/ReleaseKit/bin/assemble`, and again after changing `fetch` or
     the certificate.
   - **Your own:** set `installer=own`, and keep `RULES.md`, fetching as
     `fetch` says.
8. Make the signing identity with `bin/signing-identity create`, and pin its
   SHA-1, or commit the certificate it writes at `RK_CERTIFICATE`. To get the key from a key source another app installs, set
   nothing: each signer's shell profile exports `RK_KEY_SOURCE_PATH` to its
   file, and the app keeps no variable of its own and no default path for it
   ("An installed key source"). To get it some other way of the app's own,
   define `rk_key_source`, plus `rk_key_done` if the key comes back as `remote`,
   and, if it should, name that source in messages with `RK_KEY_SOURCE_NAME`.
   A script of the app's own that
   needs the signing key without `sign.sh` gets it through
   `rk_signing_obtain`, called bare, with `rk_signing_done` after a `remote`
   key ("A signing key for a script of the app's own"), so a key source takes
   it as it takes signing's; one that reads something else from 1Password
   waits through `rk_signing_at_machine` ("The 1Password wait, for a script
   of the app's own"). Never a loop of its own.
9. Give every build command in the Makefile the `$(GH_GIT)` prefix, which
   `releasekit.mk` sets (step 10), so it borrows gh's sign-in. `bin/package`
   already does this for its own checks and build. Put `$(RK_CLEAN_ENV)` after
   it, right in front of every `xcodebuild`, `swift build` and `swift test`, and
   `vendor/ReleaseKit/bin/clean-env` in front of one in a script; run the
   app's check of its build under
   `vendor/ReleaseKit/test/saved-env`; and name in `RK_CLEAN_KEEP`, in the
   app's own tests, what a stand-in for either tool reads. `releasekit-check`
   names each line that goes without, unless `# RK_NO_CLEAN_ENV: REASON` says
   why ("What a build is given").
10. Include `vendor/ReleaseKit/releasekit.mk` in the Makefile ("In every
    app"), set `RK_INSTALL_TEST_ARGS`, `RK_WIRING_NAMES`, `RK_WIRING_APPROVES`
    and `RK_WIRING_REFUSES`, and name what its checks run in `RK_BUILDS_check` and
    `RK_TESTS_check`, `releasekit-check`, `wiring-check` and `scripts-lint` among the
    tests, and the same for `app-check` and any gate of `RK_MORE_GATES` ("Every check
    at once"), never a `check`, a full check or a runner of its own (a Crystal app's
    specs through `vendor/ReleaseKit/bin/spec-split`, "Splitting a Crystal app's
    specs", never a splitter of its own). End each target of its own in
    `RK_PACKAGE_GATES` with `@$(RK_GATE_PASSED)`. Name in `RK_GATE_VARIABLES` every
    variable of its own that the environment could set to change what those gates
    check or what its builds make, and no other: none the kit names for every app ("A
    gate's record"), and never `MACOSX_DEPLOYMENT_TARGET`, which `bin/package` sets
    itself, nor `CRYSTAL_CACHE_DIR`, which moves only
    Crystal's cache. Wrap the app's own signing
    tests in `vendor/ReleaseKit/bin/keychain-list-guard`, or give them
    `rk_sandbox_home` and `rk_sandbox_guard` ("Signing"). An installer that
    refuses anything not signed with its pinned certificate is given
    `--certificate` (the app's public certificate, DER) and `--authority` (its
    identity's name), so the ad hoc archive passes. Set `RK_SANDBOX` in every
    spec harness (`rk_sandbox_home` does), and name the app's root variable,
    if its commands read one, with `RK_ROOT_VAR` in `install.app.sh`, so no
    test can install into this account's own home ("The installer").
    To get the certificate, run
    `codesign -d --extract-certificates=PREFIX ARTIFACT` on any artifact a
    release signed. It writes the certificate as `PREFIX0`; commit that file.
11. Run the gates: `make check`, `make install-test`,
    `bin/package --preflight` and `bin/release --dry-run`, which runs `make
    install-test` again on its signed archive. Do it before the first real
    release. Keep `install-test` out of `RK_RELEASE_GATES`: the release
    already installs the archive it ships, and a gate would build it again.
12. Give the app its `update` command, the same in every app, Swift
    included: it ships `releasekit-update` ("`releasekit-update`, every
    app's `update`"). It sets `RK_HELPERS` once (in `install.app.sh` with an
    assembled installer, which `bin/package` reads it from, and nowhere
    else) and `RK_UPDATE_INSTALLS` where `bin/package` sees it, its
    installer keeps the helper unlinked, and its own `update` only forwards
    to it, as a child, exiting with its status. No app keeps an `update` of
    its own, nor calls `ReleaseUpdate` itself, nor words or copies its
    refusal when the helper is missing or can't be run: it hands over only
    through ReleaseKit's forwarder, a bash program calling the vendored
    `rk_update_forward`, one in another language exec'ing
    `/bin/bash -c TEXT releasekit-forward update APP PROGRAM WORDS` with the
    vendored `update-forward.sh` embedded ("A program in another
    language"), which a Swift program does with `ReleaseForward` ("A Swift
    program") and a Crystal one with `scripts/update-forward.cr` ("A Crystal
    program"). Add `--helper` with the helper's installed path
    (`.example-tool/bin/releasekit-update`, say) to `RK_INSTALL_TEST_ARGS`,
    and set `RK_FORWARDER_TEST_ARGS` to `--app APP` and the built program, so
    `make install-test` and `make forwarder-test` hold both. The app's
    doctor, if it has one, runs `releasekit-update --doctor` (with
    `--apps-dir` when it sets `RK_APPS_DIR`; the pin comes from the install
    record, so it passes none) through the same forwarder,
    `rk_doctor_forward_all`, or an exec of `releasekit-forward doctor
    --own-checks ENTRY` ("The app's `doctor`, when it has one"), passes
    `--json` on to it and names it in its help, and adds
    only its own checks, in the line form, never
    its own of the record, versions, stamps, signer, privacy grants or
    Launch Services. The doctor is on demand only: an app's
    `rk_after_install` never runs its doctor, since the installer's own
    checks cover the moment after an install ("The installer").
13. Report anything the app needs that has no name, choice or hook. Never
    patch `vendor/ReleaseKit/` to work around one.
14. If the app puts a build on a client device over USB, the client keeps
    its own settings in `<client>/bin/lib/app.sh`, which sets the
    `RK_DEVICE_` names (`RK_DEVICE_DISPLAY_NAME` for the build's name, never
    `RK_DISPLAY_NAME`) and sources the shared signing settings, and its push
    script sources that file, defines `rk_device_build` (and
    `rk_device_connect`, when it connects or finds the device its own way)
    and sources `scripts/device-push.sh "$@"` ("A build on a client device"),
    keeping no build check, install check or opening of its own.
15. If the app's bundle holds a privacy grant (Full Disk Access), set
    `RK_PRIVACY_GRANTS` in `install.app.sh` and assemble again ("A privacy
    grant the app holds"), so an install names a grant macOS no longer
    matches to its signature. An app that keeps its own `install.sh` keeps
    its own check.
16. Write `scripts/check-disclosure.app.sh`, which the kit's hooks run and no
    release goes on without, and call `scripts/check-disclosure.sh` from `make
    check` and the landing script ("Private details"). Turn the hooks on in each
    checkout, `make hooks` (step 10), say in `releasekit.conf` only what differs
    (`main_commits`, or `git_hooks=none`), and write
    `scripts/git-hook.app.sh` only for rules of the app's own ("Git hooks").
17. If the app has a developer install of its own (a Makefile's `install`
    target that copies a checkout's build into place), run
    `vendor/ReleaseKit/scripts/install-guard` first in it, with `--live` for
    each folder of the live install, `--writes-home` if it writes under
    `HOME`, its name and each destination ("The guard on an agent's
    developer install"), keeping no guard of its own.
18. If the app has Swift, take the sweep and the canaries ("Code Swift
    miscompiles"), keeping no copy of either.

## Settings and hooks

The whole list, in one place: what an app sets or defines, and what
ReleaseKit does with it. Names are `RK_` variables the app's scripts set
before sourcing a core; choices are lines of `releasekit.conf`; hooks are bash
functions the app defines before sourcing a core. Nothing else of an app's
reaches ReleaseKit.

### Names

| Name | Read by | Required | What it is |
|---|---|---|---|
| `RK_TOOL` | every core | yes | the app's name: the archive's folder, and its main binary, which answers `--version` with `RK_TOOL X.Y.Z` |
| `RK_DISPLAY_NAME` | every core | no (`RK_TOOL`) | its name in messages, the release's title and the tag's message |
| `RK_DESCRIPTION_NOUN` | release | no (`RK_DISPLAY_NAME`) | what the release's description calls it: "NOUN is self-signed" (`the app`, say) |
| `RK_REPO` | release, installer; package with `releasekit-update` | yes | `owner/name` on GitHub |
| `RK_FORMER_REPOS` | installer | no (none) | names `RK_REPO` had before the repository was renamed, each `owner/name`, words: a release made under one installs, and its record takes `RK_REPO`'s ("A repository that is renamed"). Anything else, `RK_REPO` itself too, is refused before anything |
| `RK_ASSET` | package, release, installer | yes | the archive's name, as releases carry it |
| `RK_BINARY_ID_PREFIX` | package, release, signing | yes | each binary's identifier is `PREFIX.<its name>`; each bundle's is the prefix or under it |
| `RK_MIN_MACOS` | package, release, installer | yes | the oldest macOS it runs on (a whole major version, `15`), and builds on unless `RK_BUILD_MIN_MACOS` says otherwise; the manifest's `min_macos`. Every build `bin/package` runs aims at it: `MACOSX_DEPLOYMENT_TARGET` is exported as `RK_MIN_MACOS.0`, replacing an inherited value, for its hooks, gates, jobs and build, and a build's own setting (`swift build`'s platforms, an Xcode project's, a Makefile's `=`, clang's `-mmacosx-version-min`) outranks it ("Every build aims at `RK_MIN_MACOS`"). With an assembled installer it is set once, in `install.app.sh`: `bin/package` and `bin/release` read it there when the app's own settings leave it unset, and refuse it set there to other words ("set it once, in install.app.sh"), as with `RK_ARCHS` |
| `RK_BUILD_MIN_MACOS` | package | no (`RK_MIN_MACOS`) | the oldest macOS it builds on, when that is newer than the one it runs on |
| `RK_ARCHS` | package, release, installer | no (`arm64`) | the architectures it runs on, `arm64`, `x86_64` or both: the installer refuses any other machine, and the release description names them ("Apple Silicon or Intel"). Set, packaging and release verification refuse any Mach-O file of an artifact without a slice for each (others are allowed), and any slice built for a newer macOS than `RK_MIN_MACOS` (`vtool -show-build`'s `minos`), or a bundle whose `LSMinimumSystemVersion` is newer, compared as versions (`15.0` is 15; an older floor runs, so it is never an exact match), `vtool` joining the tools checked; unset, nothing is checked. The manifest's `archs` either way. An app's own check of each binary's slices is replaced by it. With an assembled installer it is set once, in `install.app.sh`, where `bin/package` and `bin/release` read it, as `RK_MIN_MACOS` is: the build, the release and the installer never disagree on it |
| `RK_PRIVATE_LISTS` | `check-disclosure.sh`, set in its app's half | no | the app's lists of private words, each `KIND\|VARIABLE\|FILE\|words or patterns\|any-case or exact-case` ("Private details") |
| `RK_NO_PRIVATE_LIST` | `check-disclosure.sh`, from the environment | no | `1` for one run by hand, or one commit, on a machine with no such list. No app sets it |
| `RK_COMMIT_MESSAGE_IDS`, `RK_COMMIT_LINE_IDS` | git hooks, set in the app's half | no (none) | ids refused in a commit's message, or on an added line, each matched as a word of its own: a bash array, a pattern and then its sentence in turn ("Git hooks") |
| `RK_COMMIT_ID_EXAMPLES` | git hooks, set in the app's half | no (none) | made-up ids that pass, a bash array |
| `RK_COMMIT_SKIP_FILES` | git hooks, set in the app's half | no (none) | globs of files whose added lines aren't read, a bash array |
| `RK_COMMIT_COMMENT_FILES` | git hooks, set in the app's half | no (none) | globs of files whose added lines are read in their comments alone, a bash array |
| `RK_TOOLS` | package | no | commands its checks and build need, beyond the core's; a gate's record holds where each resolves, and `make` and `shellcheck` too, which the kit runs gates with, listed or not ("A gate's record") |
| `RK_PACKAGE_GATES` | package | no (none) | its checks before signing, make targets (words: letters, digits, `.`, `_`, `-`; never `build` or `releasekit-update`), each run as `make --no-print-directory TARGET` beside the build and `releasekit-update`, unless a gate's record says it passed on this very tree ("Packaging", "A gate's record"); `make` joins the tools the preflight checks |
| `RK_PACKAGE_JOBS` | package | no (none) | its builds: a make target for each program and bundle it ships, whose paths `rk_build` prints, and for one only `rk_after_build` runs (a smoke test's, say), in the same words as `RK_PACKAGE_GATES`, none of them one of its gates, each run as `make --no-print-directory TARGET` beside the others, `releasekit-update` and the gates every time: no gate's record spares one, and a failing one stops the package, named with its log, nothing signed ("Packaging"); `make` joins the tools the preflight checks |
| `RK_INSTALL_TEST` | `rk_build`, `rk_after_build`, package jobs; set by `bin/package` | — | `true` in the run `bin/install-test` starts (`RK_INSTALL_TEST_RUN`, its process id, which no app sets), `false` in every other, whatever the environment held: a step only a real package needs reads it ("Packaging"). No app sets it |
| `RK_INSTALL_TEST_ARCHIVE` | `bin/install-test`; set by `bin/release` | no (none) | a ready archive for `make install-test` to test in place of packaging the checkout: `bin/release` sets it to the archive it has just signed and verified ("Releasing"); a path to no file is refused, exit 2. An app sets it only to test an archive it already has by hand |
| `RK_RELEASE_GATES` | release | yes | every check the release runs, make targets: those that have lists by a full check, unless its record of them is there, and any other side by side before packaging, unless a gate's record says it passed on this very tree; `--fresh` trusts none ("Releasing") |
| `RK_FULL_CHECK_SINCE` | `bin/full-check`, set by `bin/release --fresh` | — | the time, in whole seconds since 1970, that a full check trusts records from, so it can only have more run; anything else is refused, exit 2. No app sets it |
| `RK_RELEASE_RUN` | package, set by `bin/release` | — | `bin/release`'s process id, then the time `--fresh` trusts records from (`0` without it), then the commit it checked and was approved for, for the `bin/package` it runs itself: that run skips the preflight `bin/release` ran, and refuses a checkout on any other commit, and leaves it to the release to say where the archive is. Any other process's value, a nested run's included, changes nothing. No app sets it |
| `RK_XCODE_COMPONENTS` | package | no (none) | Xcode's components its build needs (`MetalToolchain`, say), words: the preflight asks `xcodebuild -showComponent NAME` for each, `xcodebuild` joining the tools it checks, and refuses one that isn't "Status: installed": "this machine can't build NAME: Xcode's COMPONENT component isn't installed. Run: xcodebuild -downloadComponent COMPONENT." `bin/package --xcode-components` asks only that, in the same words, trusting a pass stamped for this Xcode, and `make releasekit-xcode-components` runs it for a build target that depends on it ("In every app") |
| `RK_BINARY_COPIES` | package, release | no | `COPY=SOURCE` words: `bin/COPY` is the signed `SOURCE` copied after signing, carrying its signature |
| `RK_STAGED_PATHS` | package, release | no | `SRC=DEST` words: `SRC`, under the app's root, staged as `DEST` in the archive folder, as it is, and named in the archive's signed list of its files ("The list of an archive's files"). Never `bin/`, a bundle, `VERSION`, `manifest.json`, `files.sha256` or `files.sha256.signature` |
| `RK_ALLOWED_LIBRARY_ROOTS` | package, release | no (none) | roots under Homebrew or `/usr/local` an artifact may load libraries from |
| `RK_ENTITLEMENTS` | package, release, signing | no (none) | `IDENTIFIER=PLIST` words: the code signed as `IDENTIFIER` (a bundle's `CFBundleIdentifier`, a binary's `PREFIX.<its name>`) carries `PLIST`'s entitlements, a path under the app's root. Given only with the hardened runtime, so one for code `hardened_runtime` leaves off is refused; verification holds the code to them |
| `RK_VERSION_CHECK` | release | no | a file whose version must match `VERSION`: its top-level `version:` key's, read as `version: X.Y.Z` and `version: "X.Y.Z"` alike (single quotes too, a trailing `# comment` aside), an indented one, such as a dependency's, never; a file without that key (a source file) gives its first `"X.Y.Z"` |
| `RK_RELEASE_BRANCH` | release, package, `device-push.sh` | no (`main`) | the branch releases are made from; a package or a push from it, or from `development`, is refused when the checkout is behind `origin`'s ("Packaging"), so it is set where all three see it |
| `RK_RECORD_LINE` | release | no | a line that ends the description and is the tag's second message, each checked for private details before anything is tagged |
| `RK_APPROVAL_NAMES` | release | no (`RK_DISPLAY_NAME`, then `RK_TOOL`, a name the two share counted once) | the app's names, comma-separated (`Q+, Example Tool`), one of which the whole message approving a release and the words quoted from it must each hold as a word of its own: `rk_refuse_unless_named` matches them however speech-to-text spells them (any case and spacing, a symbol's spoken word), so it lists no spoken forms (`Q Plus`, `q-plus`), and its refusals give the first |
| `RK_APPROVAL_OTHER_APPS` | release | no (none) | other apps' names, comma-separated (`ab-cd` for an app named `ab`), that hold one of the app's names as a word of their own: where the app's name stands only inside one of them, however speech-to-text spells it ("ab cd", "abcd"), the words name that app, not this one, and `rk_refuse_unless_named` refuses them saying so ("Words that name the app") |
| `RK_HELP` | release | no | printed after `bin/release --help` |
| `RK_APPROVAL_SOURCE_PATH` | release | no (none) | where an installed approval source lives, a file another app installs that defines `rk_app_option` and `rk_approve`: a path, or several separated by `:`, the first that exists the one loaded ("An installed approval source"). Read from the signer's shell profile, as `RK_KEY_SOURCE_PATH` is, with no variable of the app's own and no default path. Named and not loaded, a real release is refused; a dry run goes on. Unset, with no `rk_approve` of the app's own, a real release goes on only on `yes` typed at the terminal, never in an agent's shell |
| `RK_IDENTITY` | release, signing, installer | yes (no, in the installer) | the signing identity's common name; in `install.app.sh`, with `RK_RELEASE_SHA1`, the name each artifact must be signed by |
| `RK_RELEASE_SHA1` | release, signing, installer | yes (no, in the installer) | the identity's certificate SHA-1, upper case, no colons. Release refuses before anything slow without it, and verification holds every artifact's signature to it; in `install.app.sh`, the certificate every artifact must be signed with, or nothing is installed. `bin/package` records it in the manifest as `certificate_sha1` when it signs with the release identity, and `releasekit-update --doctor` holds each signer to the install record's copy, so no app passes it there |
| `RK_CERTIFICATE` | package, release, signing, installer (read by `bin/assemble`) | no | the pinned certificate, a DER file under the app's root: its SHA-1 is the pin wherever `RK_RELEASE_SHA1` would be, and `bin/assemble` writes it into `install.sh`. Set in place of `RK_RELEASE_SHA1`, never beside it; `bin/signing-identity create` writes it, and `bin/signing-identity pin` prints its SHA-1. With an assembled installer it is set once, in `install.app.sh`: signing (`bin/package`, `bin/release`, `bin/signing-identity`, `sign.sh` and a script of the app's own that sources `signing-env.sh`) reads it there when the app's own settings pin nothing by SHA-1, from the app's root as the shared names are found, never the working directory, and refuses it set there to another file |
| `RK_PIN_WHERE` | signing | no (`the certificate RK_CERTIFICATE`, or `RK_RELEASE_SHA1 in the app's settings`) | where the app keeps its pin, for messages |
| `RK_SIGNING_OP_ACCOUNT_VAR` | signing | yes | the name of the variable holding the 1Password account |
| `RK_SIGNING_OP_ITEM_VAR` | signing | yes | the name of the variable holding the identity's item, `op://VAULT/ITEM` |
| `RK_SIGNING_NAME` | signing | no (`RK_TOOL`) | the signing's name, given to the key source hook |
| `RK_SIGNING_LABEL` | package, signing | no (`RK_DISPLAY_NAME`) | what is signed, as whoever approves it sees it (a bundle's name, say): the key source's `LABEL` and "Approve the 1Password prompt to sign LABEL" |
| `RK_SIGNING_PROGRESS_LABEL` | package | no (`RK_SIGNING_LABEL`) | what bin/package's "Signing LABEL (op)" line names (a bundle and the binaries beside it, say) |
| `RK_SIGNING_WAIT` | signing | no (`120`) | how long, in seconds, 1Password at this machine is waited for, from the first ask, by signing and `bin/signing-identity` alike: they ask again every 3 seconds until it is up, never cutting short an ask already running, so the longest wait is this plus one ask. Once an ask has failed and another will follow, they say so: "Waiting up to 2 minutes for it; Ctrl-C stops.", the time worded from this setting ("90 seconds" for 90). Set this to wait longer or shorter. `RK_SIGNING_TRIES` (`RK_OP_WAIT_TRIES` for `bin/signing-identity`), a whole number above 0, also caps the asks; any other value of it is no cap. Set to anything but a whole number above 0 (empty included), it is warned of in one line before the first ask, even one that succeeds, `The signing wait "VALUE" isn't a number of seconds; waiting the default 2 minutes.`, and the default holds. These, and `RK_SIGNING_PAUSE` (the seconds between asks, default 3), govern a key source's ask at this machine too, when it waits on 1Password through `rk_op_ask` as `rk_signing_at_machine` does ("The 1Password wait, for a key source") |
| `RK_KEY_SOURCE_PATH` | signing | no (none) | where an installed key source lives, a file another app installs: a path, or several separated by `:`, the first that exists the one loaded ("An installed key source"). Read from the signer's shell profile, which exports it, with no variable of the app's own and no default path, so the app's repository names no file; a value in the environment wins wherever the app's settings set none, and an app that keeps its own checkout's copy may set it outright |
| `RK_KEY_SOURCE_NAME` | signing | no (`the key source`) | for an app's own `rk_key_source`, its name in messages about a key it gave as `remote`: "NAME's identity isn't the pinned …", "the password from NAME didn't open …". An installed key source's file names itself, so an app that loads one leaves this unset |
| `RK_KEYSTORE_ITEM_VAR` | keystore | yes, for a key for another platform | the name of the variable holding its item, `op://VAULT/ITEM`, in `RK_SIGNING_OP_ACCOUNT_VAR`'s account; `keystore-new.sh` makes one in the built-in vault while it is unset ("A release key for another platform") |
| `RK_KEYSTORE_CERT_SHA256` | keystore | yes, for its build | the key's certificate SHA-256, lower case without colons, as `keystore-new.sh` prints it |
| `RK_KEYSTORE_ARTIFACTS` | keystore | yes, for its build | each file the build makes to be installed, a bash array or words, a relative one under the app's root: removed before anything else and again unless the build passes, and a build that passes without making it fails; only files inside the app's own folder, never through a link |
| `RK_KEYSTORE_ALIAS` | keystore | yes | the key's alias in the keystore |
| `RK_KEYSTORE_SIGNING_NAME` | keystore | yes, for its build | the signing's name, given to the key source |
| `RK_KEYSTORE_LABEL` | keystore | yes, for its build | what is signed, as whoever approves it sees it |
| `RK_KEYSTORE_FILE_VAR`, `RK_KEYSTORE_PASSWORD_VAR` | keystore | yes, for its build | the names of the two variables the build reads the keystore's path and password from; never `OP_` ones |
| `RK_KEYSTORE_TITLE` | `keystore-new.sh` | with no item set | the new item's title in the account's built-in vault |
| `RK_KEYSTORE_DNAME` | `keystore-new.sh` | yes | the new key's subject, `CN=…` |
| `RK_KEYSTORE_NOTE`, `RK_KEYSTORE_TAGS` | `keystore-new.sh` | no | the new item's note, and its tags (words) |
| `RK_ROOT_DIR` | installer | yes | where it installs, under `HOME`: its `bin/`, `installed-manifest.json` and `packages/` are the installer's own ("The way back") |
| `RK_BINARIES` | installer | no (`RK_TOOL`) | the binaries it installs and links into `~/.local/bin`. With `installer=assembled`, `bin/package` and the release's verification hold the build to it and `RK_HELPERS`, reading them from `install.app.sh`: a program the build made that neither names ("…, so no install would put it in place"), or one either names that the build didn't make, is refused, each named on a line of its own |
| `RK_HELPERS` | package, installer | no (none) | binaries of the archive's `bin/` that only the app's own commands run (an update helper, say): installed into `RK_ROOT_DIR/bin` and signed with the rest, never linked into `~/.local/bin`, and never asked `--version`, so an app's own version checks skip them. None may be `RK_TOOL` or in `RK_BINARIES`; a build or archive without one is refused, a release from before the app shipped it included ("The installer"). `releasekit-update` is ReleaseKit's own, which `bin/package` builds ("`releasekit-update`, every app's `update`"); any other is a binary the app's builds make. With an assembled installer it is set once, in `install.app.sh`: `bin/package` reads it there when the app's own settings leave it unset, and refuses it set there to other words |
| `RK_UPDATE_INSTALLS` | package | with `releasekit-update` | what an install replaces, in its help: a line, or several separated by newlines, each within 80 columns |
| `RK_UPDATE_COMMAND` | package | no (`RK_TOOL update`) | what the user types to update, in `releasekit-update`'s help and lines (its usage, its refusals, a preview's rerun line, its doctor's), and in the release description's "Later updates" line ("Releasing"), which `bin/release` reads from the archive's manifest: a flag, `example-tool --update`, for an app whose update is one. Such an app gives the same words to `make forwarder-test` as `--update-command`, and its doctor's as `--doctor-command` ("The forwarder test"); `APP --update --doctor` then runs the kit's doctor alone |
| `RK_UPDATE_MARKERS` | package | no (`bin/package install.sh`) | files whose presence makes a checkout the app's, for `releasekit-update --local`, which also takes a checkout only when its `install.sh` names `RK_REPO` and `RK_ASSET`, each as a word of its own: an assembled one always does, so every app's checkout is told from another app's without a marker of its own, and one an app sets still holds |
| `RK_APPS_DIR` | installer | no (`~/Applications`) | where each bundle installs; an app that sets it passes it to `releasekit-update --doctor` as `--apps-dir` |
| `RK_INSTALLED_PATHS` | installer | no (none) | paths of the archive folder, as `RK_STAGED_PATHS` staged them, installed at the same path under `RK_ROOT_DIR`, renamed into place, with group and other write cleared; an archive without one leaves the installed copy; each file must be as the archive's `files.sha256` lists it; `bin/`, `packages/`, the record or a bundle is refused ("The installer") |
| `RK_EARLIER_ARCHIVES` | installer | no (none) | with a pin, the SHA-256s, words, in lower case, of the archives released before ReleaseKit wrote a `files.sha256`, which install as they are; any other with no list is refused. Every app with a pin that released before it sets this, or `bin/check` fails where the release tags are ("The installer") |
| `RK_RETIRED_PATHS` | installer | no (none) | paths under `RK_ROOT_DIR`, words, that an older install left and this one no longer installs: each removed before `rk_before_record`, a link as a link, never through a folder under the root that is a link, and never a path the installer installs, or one in `packages/`, which is refused before anything ("The installer"); the installer test's `--retired` holds them |
| `RK_LAUNCH_AGENT` | installer | no (none) | the label of the launch agent that runs the app's bundle, or the binary `RK_LAUNCH_AGENT_BINARY` names: a copy still running the build from before an install is restarted through it (`launchctl kickstart -k gui/UID/LABEL`), unless `--no-register`, and said restarted only once its old processes have ended, within 10 seconds; without it, when that fails, or when one still runs, the closing line says the app must be restarted now ("The installer") |
| `RK_LAUNCH_AGENT_BINARY` | installer | no (none: the agent runs the bundle) | the binary of `RK_BINARIES` or `RK_HELPERS` that `RK_LAUNCH_AGENT`'s launch agent runs, in place of a bundle: a copy launchd started (parent pid 1) still running it from `RK_ROOT_DIR/bin` from before an install is restarted and said as a bundle's is, by the app's name; one a person or a command started is left alone. Set without `RK_LAUNCH_AGENT`, or to another name, the install is refused before anything ("The installer") |
| `RK_RESTART_COMMAND` | installer | no (none, and no such line) | what restarts the app, in one more closing line, once, after the app's own, "Restart APP with: COMMAND", whenever a line says the app must be restarted now |
| `RK_EXTRA_LAUNCH_AGENTS` | installer | no (none) | the app's other launch agents, each restarted by its own name and command (a helper's, say): a bash array, an element each, `BINARY\|LABEL\|NAME\|COMMAND`, `BINARY` one of `RK_BINARIES` or `RK_HELPERS` that no other agent runs, `LABEL` its agent's, `NAME` its name in the lines and `COMMAND`, which may be left off, what restarts it. After the app's closing lines, a copy launchd started still running `BINARY` from before an install is restarted through `LABEL`, or said to need it now, as `RK_LAUNCH_AGENT_BINARY`'s is, by `NAME`, then "Restart NAME with: COMMAND" when it must be and names one. An element that breaks those rules is refused before anything ("The installer") |
| `RK_ROOT_VAR` | installer | no (none) | the name of the variable the app's own commands read their root from: set to anything but `RK_ROOT_DIR` (a trailing `/` aside: `/x/` is `/x`), as a test sandboxing the root sets it, the install is refused before anything ("The installer") |
| `RK_SANDBOX` | installer, package, `device-push.sh`, read from the environment | — | the marker every spec and test harness sets (`rk_sandbox_home` exports it): an install under it goes only into a sandboxed `HOME`, never this account's own, or is refused before anything; and a package under it never asks `origin` whether the checkout is behind, nor does a push under it with `HOME` a sandbox ("Packaging"). No app's settings set it |
| `RK_LAUNCH_SERVICES` | installer, package | no (`false`; in package, an assembled installer's) | `true`: each bundle is registered with Launch Services, and its copies in Xcode build folders unregistered, unless `--no-register`. `bin/package` records it for the doctor, which says nothing of a bundle's own registration when it is `false`; with `installer=own` it is recorded only when set where `bin/package` sees it. Any other word is refused |
| `RK_OPEN_COMMAND` | installer | no (`open` and each bundle's path) | what opens the app, in the installer's closing line "Open APP with: COMMAND" when the archive holds a bundle and no copy of it from before the install still runs |
| `RK_PRIVACY_GRANTS` | installer, package | no (none; in package, an assembled installer's) | the privacy grants the app's bundles hold, words: `full-disk-access`. After an install, unless `--no-register`, one line for each the privacy log shows macOS failing to match to a bundle's signature in the last half hour, since the install before, saying to renew it in System Settings; the grant is never changed ("A privacy grant the app holds"). Any other word is refused |
| `RK_FIRST_INSTALL`, `RK_PREVIOUS_VERSION` | installer, set for the app's hooks | — | `true` when nothing of the app's was there before, else `false`; the record's version before this install, empty without one |
| `RK_INSTALL_TEST_ARGS` | `make install-test` (`releasekit.mk`), and every release's run of it | no | a Makefile variable: the app's own arguments to the installer test (`--expect`, `--absent`, `--keep`, `--version-cmd`, `--helper`, `--retired`, `--certificate`, `--authority`), after `--pass --no-register`. An app that retires a file it used to install names it with `--retired`, and keeps no spec of its own for the removal ("The installer test") |
| `RK_BUILDS_check`, `RK_TESTS_check`, and the same for `app-check` and each of `RK_MORE_GATES` | `make check` and the rest (`releasekit.mk`) | for the gate | Makefile variables: the gate's jobs, make targets, those that compile and then those that test, which have 300 s together with every other gate's in a full check. Refused from the shell or make's command line ("Every check at once") |
| `RK_COUNTED_check`, and the same for the others | the same | no (none) | a Makefile variable: the programs of that gate whose tests must show up, by a line `NAME: N passed, M failed` or result files ("Builds, then tests on a clock") |
| `RK_MORE_GATES` | `releasekit.mk` | no (none) | a Makefile variable, set above the `include`: the names of the app's gates beside `check` and `app-check`, each of which then has its two lists |
| `RK_SWEEP_FOLDERS` | `make releasekit-sweep` (`releasekit.mk`) | for the sweep | a Makefile variable: the folders of the app's Swift, words, that the sweep reads for the shapes Swift miscompiles; with none the sweep fails. Never taken from the environment: set there, it is ignored, and counts as one of `RK_GATE_VARIABLES` ("Code Swift miscompiles") |
| `RK_XCODE_APP` | `releasekit-xcode.mk` | for an app built with Xcode | a Makefile variable: the bundle's name, without `.app` ("An app built with Xcode") |
| `RK_XCODE_SCHEME` | `releasekit-xcode.mk` | no (`RK_XCODE_APP`) | a Makefile variable: the app's scheme |
| `RK_WIRING_NAMES`, `RK_WIRING_APPROVES`, `RK_WIRING_REFUSES` | `make wiring-check` (`releasekit.mk`) | for the check | Makefile variables, each the words themselves with no quotes: the app's names, comma-separated, as `RK_APPROVAL_NAMES` (or `RK_DISPLAY_NAME` and `RK_TOOL`) gives them, a message that approves its release and one that doesn't ("An app's wiring check") |
| `RK_WIRING_OTHER_APPS` | `make wiring-check` (`releasekit.mk`) | with `RK_APPROVAL_OTHER_APPS` | a Makefile variable: the same names, comma-separated; without it, the app is held to naming none |
| `RK_WIRING_KEY_SOURCE`, `RK_WIRING_APPROVAL_SOURCE` | `make wiring-check` (`releasekit.mk`) | no (`none`, then `missing` with one named that isn't there) | Makefile variables: the state a key source or an approval source of the app's own loads in, whatever a profile names, `ready` or `own` |
| `RK_GATE_VARIABLES` | a gate's last line (`releasekit.mk`, `gate-record`) | no (none) | a Makefile variable: the variables of the app's own, words, that its gates and builds, or the scripts they run, read and the environment could set to change what is checked or built, and no other: never one `bin/package` sets itself (`MACOSX_DEPLOYMENT_TARGET`), nor `CRYSTAL_CACHE_DIR`, which moves only Crystal's cache ("In every app"), nor one the kit names for every app, such as `BUILDDIR` or `CRYSTAL_OPTS`, which counts as these do ("A gate's record"). A gate run with one of them set in the first make's environment, as make's `$(origin VAR)` tells it, records nothing, saying "GATE ran, but VAR was set in its environment, so it wasn't recorded"; one the Makefile sets with `=`, `:=` or `override` isn't set from outside. `bin/release` and `bin/package` refuse to run with one set there, every package or release, a trusted record or not, before anything runs: "the checks wouldn't run as their Makefile says: VAR is set in the environment. Unset VAR, then release again." Unset, only the kit's, make's options and command-line variables stop a record or a run ("A gate's record") |
| `RK_GATE_BY_COMMIT` | a gate's last line (`releasekit.mk`, `gate-record`) | no (none) | a Makefile variable: the gates, words, and the targets a gate covers, that read more than the tree (commit subjects, tags, `git describe`, `git log`), so a pass can't vouch for another commit with the same files. A record of one, or of a gate covering one, is trusted only on the commit it passed on, as well as its tree; every other record is trusted on any commit with the same clean tree, after an amend or a rebase that changed no file ("A gate's record") |
| `RK_CLEAN_KEEP` | `bin/clean-env`, read from the environment | no (none) | variables, words, that a build is given beside `bin/clean-env`'s own short list ("What a build is given"): what a test's stand-in `swift` or `xcodebuild` reads, or what an app's build truly needs. Never a secret: the build saves it to disk. A word that isn't a variable's name is refused, exit 2, without showing it |
| `RK_NO_CLEAN_ENV` | `bin/check`, read from the app's files | no (none) | not a variable but a comment, `# RK_NO_CLEAN_ENV: REASON`, at the end of a line that starts a build or right above it: the line is meant to go without `bin/clean-env`, for that reason ("What a build is given"). One with no reason, or that leaves no build line out, is refused |
| `RK_SPEC_SHARED_DIR` | the app's specs; set by `bin/spec-split` | — | in a split run, one folder every process of the run shares, the dry run's too, empty at its start and removed at its end: where a spec keeps what every process may reuse (a stand-in program written once and linked from each process, so the machine checks it at its first start alone). Unset in a run of one process, where a spec keeps its own. No app sets it ("Splitting a Crystal app's specs") |
| `RK_SIDE_BY_SIDE_GRACE` | side by side | no (`2`) | seconds a stopped job's process group has after `TERM` before `KILL`, by the clock, up to one more, though a busy machine can send the `KILL` later; anything but a whole number is warned of in one line, and 2 holds; a `bin/spec-split` that is another runner's job gives its dry run and processes none |
| `RK_SIDE_BY_SIDE_GROUPS` | side by side, set by the runner in each job | — | the files, one a line, where a run nested in the job notes each of its jobs' process groups, `+` as it starts, with the time, and `-` as it ends, for the runs around it to kill with the rest at a stop. No app sets it |
| `RK_DEVICE_PACKAGE` | `device-push.sh` | yes, for a push | the app's package name on a client device ("A build on a client device") |
| `RK_DEVICE_DISPLAY_NAME` | `device-push.sh` | no (`RK_DISPLAY_NAME`, else `RK_TOOL`, else `RK_DEVICE_PACKAGE`) | the build's name in the push's "building …" and "opened … on …" lines, set in the client's own settings; a push never sets `RK_DISPLAY_NAME`, the app's own name |
| `RK_DEVICE_ARTIFACT` | `device-push.sh` | yes, for a push | the build's file, which `rk_device_build` writes and the push installs |
| `RK_DEVICE_SOURCES` | `device-push.sh` | yes, for a push | what the build is made from, files or folders: a bash array, one path an element, so a path may hold a space (`RK_DEVICE_SOURCES=("$root/src" "$root/build.gradle")`), or words: the build is stale when a file under one is newer than it; one that isn't there is refused |
| `RK_DEVICE_LAUNCH` | `device-push.sh` | no (`RK_DEVICE_PACKAGE/.MainActivity`) | what opens the app on the device, `PACKAGE/ACTIVITY` as `am start -n` takes it |
| `RK_DEVICE_CERT_SHA256` | `device-push.sh` | no (`RK_KEYSTORE_CERT_SHA256`) | the release key's certificate SHA-256, lower case without colons, that a build must be signed with to be current or installed; `none` for a build no release key signs, whose signature is then never read |
| `RK_DEVICE_ADB`, `RK_DEVICE_APKSIGNER` | `device-push.sh` | no (the SDK's under `ANDROID_HOME`, `platform-tools/adb` and the newest `build-tools/*/apksigner`; else `adb` and `apksigner` on `PATH`) | the device bridge, and what reads a build's signature |
| `RK_DEVICE_SERIAL` | `device-push.sh` | no | which device to install on when several are attached and the app has no `rk_device_connect` |

**Set once, in `install.app.sh`.** With an assembled installer, eleven names
are the installer's as well as the scripts': `RK_TOOL`, `RK_DISPLAY_NAME`,
`RK_REPO`, `RK_ASSET`, `RK_IDENTITY`, `RK_MIN_MACOS`, `RK_ARCHS`,
`RK_BINARIES`, `RK_HELPERS`, `RK_PRIVACY_GRANTS` and `RK_LAUNCH_SERVICES`. The
app sets each once, in `install.app.sh`, and every core that names the app
reads all eleven from it first, in one shell, before anything else: `bin/package`, `bin/release`, `bin/signing-identity`,
`device-push.sh` and `signing-env.sh`, so `sign.sh`, `keystore-core.sh`,
`keystore-new.sh` and a script of the app's own that signs as well. Each
finds the app's `install.app.sh` itself: under `RK_ROOT` when it is set (an
app's own `RK_ROOT` still wins, and still means its root), else in the app
the vendored copy sits in (`APP/vendor/ReleaseKit/scripts/`), never the
working directory, so a script of the app's own sets no `RK_ROOT` for them,
wherever it runs from. Sourced from ReleaseKit's own checkout, which is no
app's, without `RK_ROOT`, a core reads none, and the caller's settings stand
as they are. A name the
app's own settings leave unset or empty takes `install.app.sh`'s value; one
set there too must be the same words, spacing aside, or the run is refused,
exit 2, before anything: "bin/package: RK_ASSET is 'A' in the app's settings
but 'B' in install.app.sh: set it once, in install.app.sh, which bin/package
reads it from." `RK_CERTIFICATE` is read from it where signing needs it
(`signing-env.sh`), from the same `install.app.sh`, found the same way, and
its file under the same root, never the working directory, so a script of
the app's own that signs sets no `RK_ROOT` for the pin either, and `sign.sh`
reads the app's `releasekit.conf` at that root too.
`RK_RELEASE_SHA1`, which `bin/assemble` writes into `install.sh`, is read
never: the pin keeps its own rules (`RK_CERTIFICATE`, above). With
`installer=own`, the app sets each where its scripts see it.

`bin/package` gives the app's build `RK_ROOT` (its root), `RK_LOG_DIR`,
`rk_say` and `rk_run_logged NAME COMMAND...`, with gh's sign-in lent. An app's
own scripts and Makefile source `scripts/git-credentials.sh` for
`rk_git_credentials_from_gh WHO` (the `GH_GIT` prefix, above).

**A hook's own lines.** `bin/package` and `bin/release` each open file
descriptor 3 on their own output before running any hook, and `rk_say TEXT`
writes `==> TEXT` there. So a line a hook says with `rk_say` reaches the
terminal as it runs, from a hook whose output is logged (`rk_build`, a job
of the package's run, a step of `rk_run_logged`) or captured
(`rk_manifest_fields`, `rk_description_preamble`) too, while everything else
the hook prints stays in its log, shown only when it fails. A command a hook
runs may write there itself, `>&3`, as may a gate's make target that
`bin/package` runs, where the descriptor is open, though not under a bare
`make`.

### Choices: `releasekit.conf`

At the app's root, optional, one `KEY=VALUE` a line, with `#` comments.
bin/vendor, `bin/check`, `bin/package`, `bin/release`, `sign.sh` and the git
hooks each refuse a line they don't know, naming it.

| Choice | Values | Default | What it says |
|---|---|---|---|
| `installer` | `assembled`, `own` | `assembled` | whether bin/vendor assembles `install.sh` or the app keeps its own |
| `wrapped` | `true`, `false` | `true` | whether the vendored `test/installer` holds `install.sh` to `RULES.md`'s rule 1: the whole script inside `{ … }`, so a download cut off partway runs nothing |
| `hardened_runtime` | `none`, `bundles`, `all` | `none` | what is signed with the hardened runtime: nothing, bundles and their nested code, or every artifact; verification holds each signature to it both ways |
| `fetch` | `gh`, `curl` | `gh` | how a release installs: through a signed-in `gh` (a private repository's), or through `curl` from a public repository's raw `install.sh` and the release's download URLs. It decides the release description's install steps and whether they say `gh` is needed, what the assembled installer fetches with (assemble again after changing it), and what the vendored `test/installer` holds an installer to. and how the app's `update`, `releasekit-update`, fetches `install.sh` |
| `local_sign` | `op`, `auto` | `op` | how `bin/package --local` signs without `--sign`, `APP update --local` included: with the release identity or not at all (`op`, every app's default, bundle or not: refused before building when there is neither `op` nor a key source hook, the app's own or an installed one that is ready, which is then asked for the key); or with the release identity when `op` is installed or, without it, when the key source could take this signing now (`rk_key_source_can_take`), ad hoc otherwise (`auto`, which never refuses for want of `op`, for an app that wants that fallback). `--sign adhoc` still signs ad hoc |
| `git_hooks` | `kit`, `none` | `kit` | whether bin/vendor writes the kit's git hooks into `.githooks/` and `bin/check` holds them there ("Git hooks"); `none` is the one way an app has no hooks |
| `main_commits` | `refused`, `allowed` | `refused` | whether a commit may be made on `main`, as in a repository whose work lands there |

### Hooks

Every hook but `rk_build` is optional. `rk_checks` and `rk_release_checks`
are gone: an app that defines either is refused, exit 2, and names its checks
in `RK_PACKAGE_GATES` and `RK_RELEASE_GATES` instead.
A core never calls a hook in an `if`, `||` or `&&`, where bash would drop
`set -e` inside it, but for two whose non-zero status is an answer:
`rk_app_option`, and `rk_key_source_possible`, which a caller of
`rk_key_source_can_take` tests in an `if`, so it answers with its status
alone.

| Hook | Called by | When | What it returns |
|---|---|---|---|
| `rk_build` | package | as the `build` job, beside the app's builds (`RK_PACKAGE_JOBS`), the package's gates and `releasekit-update`, in a subshell under `set -e`, its input `/dev/null` and its stderr its job's log | prints the path of each artifact those builds make, one a line, and nothing else on stdout; the core reads them once every job has passed, so it looks at none, and stamps each bundle's version and commit (`RKBuildCommit`) itself; non-zero stops the package, the other jobs too |
| `rk_after_build ARTIFACT...` | package | once every job of the run has ended (the builds, `releasekit-update`, the gates), before anything is signed, in a subshell under `set -e`, its input `/dev/null`, its output in its own log; given each path `rk_build` printed, and `RK_UPDATE_BUILT`, the built helper's path, exported (empty without one) | non-zero stops the package with that status, its log shown ("Packaging") |
| `rk_preflight` | package | with `--preflight` and before every build, in a subshell | non-zero refuses: "this machine can't build NAME: REASON.", the reason being the last line it printed (on stdout or stderr), if any |
| `rk_manifest_fields VERSION` | package | once everything is staged, before the signing, in a subshell | prints fields of the app's own, one a line, each `"key": <one line of JSON>`; a field the manifest owns (`archs`, `min_macos` and `binary_versions` among them), or what a property list can't hold (`null`), is refused |
| `rk_binary_version NAME` | package | once everything is staged, before the signing, for each binary in `bin/` but `RK_TOOL` and the helpers, in a subshell under `set -e` | prints its version, `X.Y.Z` (a suffix after `-` or `+` allowed), for the manifest's `binary_versions`, which the release holds to its `--version`'s last word; nothing leaves it out; anything else, or a failure, refuses the build |
| `rk_app_option OPTION [VALUE]` | release | for an option the core doesn't know | 0 having set `RK_OPTION_TAKES` to 1 or 2; non-zero when it doesn't know it either |
| `rk_approve DRY_RUN TOOL VERSION` | release | before anything else can refuse | non-zero, or an exit, refuses; may set `RK_RECORD_LINE` |
| `rk_approval_help` | release | for `--help`, after `RK_HELP`, in a subshell under `set -e`; an installed approval source's, or the app's own | prints its lines; its status is ignored |
| `rk_verify PKG VERSION` | release | once ReleaseKit's verification passes, before the tag, in a subshell; `PKG` is the unpacked archive folder | 0 goes on; anything else stops the release, its own output saying why |
| `rk_description_preamble VERSION` | release | writing the description, in a subshell | prints Markdown placed after the install steps and before the "Later updates" line and the notes, never saying how to update itself ("Releasing"); non-zero stops the release |
| `rk_key_source SIGNING LABEL WHAT FETCH FILE` | signing | to get the key, instead of 1Password at this machine | see below |
| `rk_key_source_possible SIGNING` | `rk_key_source_can_take` | asked whether the key source could take `SIGNING` now, in a subshell under `set -e` (which bash 5 ignores there when the caller tests it in an `if`, so it answers with its status alone); it prints nothing and must end on its own. An installed key source must define it | 0 when it could take it now; anything else, or anything printed, is "it couldn't" |
| `rk_key_source_way SIGNING LABEL` | signing | once a signing has a key source hook, just before `rk_key_source`, in a subshell under `set -e`, the caller's `set -e` given back as found; it must end on its own. Optional: an app's own hook or an installed key source may define it | prints, on stdout, one line in the key source's own words saying where the key is about to come from, for `LABEL`; its first line is shown on stderr as it is, and nothing when it prints nothing, fails or isn't defined. It runs apart from `rk_key_source`, so nothing it learns reaches the hook, and a source that asks something in both may hear two answers |
| `rk_key_source_help` | release (`rk_relay_help`, `rk_refuse_unrelayed`) | for `bin/release --help` and its refusal of an agent's unrelayed release, the key source loaded first when signing hasn't yet, in a subshell under `set -e`. Optional: an app's own hook or an installed key source may define it | prints, on stdout, one line in the key source's own words about how a release's signing reaches its approver; its first line is shown as it is, and nothing when it prints nothing, fails or isn't defined |
| `rk_key_done SIGNING signed\|failed [MESSAGE]` | signing | once, after a `remote` key, last of all, once the throwaway keychain is deleted and off the search list, with the caller's `TMPDIR` back, however the key source ended; it must end on its own, and Ctrl-C still stops it | ignored |
| `rk_before_record` | installer | once every binary, helper, bundle and installed path is in place and Launch Services has them, before the record is written, in a subshell under `set -e`, `--no-register` too; it reads `RK_REGISTER`, `RK_FIRST_INSTALL` and `RK_PREVIOUS_VERSION` | non-zero fails the install, and nothing new is recorded |
| `rk_after_install` | installer | once the install record is written, in a subshell; it reads what `rk_before_record` does; the installer's closing lines, which open or restart the app or say it must be restarted now, come after it, so it prints none of them, nor the app's next step | ignored: it never fails an install that is done |
| `rk_next_step` | installer | last of all, after the closing lines, in a subshell under `set -e`; it reads what `rk_after_install` does, and `RK_RESTART_NEEDED` (`true` once a closing line said the app, or another of its launch agents, must be restarted now) | prints the app's own last line, what to do next; its status is ignored |
| `rk_after_update STATUS` | update (`rk_update_forward`, and `releasekit-forward update`) | once, just before the update exits: once the helper has ended, however it ended (an exit of any status, a signal, Ctrl-C), `STATUS` the helper's, which the update exits with (`update --doctor --json` makes a helper's 0 a 1 when it printed no check that can be read, and gives the step that 1); and when no helper started (none beside the program, or one that can't be run), `STATUS` the word `not-started`, never a number a helper could exit with, after ReleaseKit's line, the update still exiting 1. In a subshell under `set -e`, its input and output the update's, with `SIGINT`, `SIGQUIT`, `SIGHUP` and `SIGTERM` as the program had them before the update, so Ctrl-C stops it; it must end on its own. A bash program defines it before calling `rk_update_forward`; a Crystal program gives its body to `update` ("A Crystal program"); a program in another language puts it in the text it gives bash, ahead of `update-forward.sh`'s ("A program in another language") | lets go of what the app held around the update (a mark that an install is under way, say), whether a helper started or not; its status is ignored, and the update's exit is the helper's, or 1 when none started |
| `rk_keystore_build` | `keystore-core.sh` | once the key is checked against the pin (or made, with `--throwaway`), its path and password exported in the variables `RK_KEYSTORE_FILE_VAR` and `RK_KEYSTORE_PASSWORD_VAR` name, no `OP_` variable left, in a subshell under `set -e`, its output the terminal's; `RK_KEYSTORE_THROWAWAY` is `true` with `--throwaway` | its status is the run's |
| `rk_disclosure_kinds` | `check-disclosure.sh` | once, before it searches | calls `rk_disclosure_kind` and its like for each kind of detail ("Private details"); required in an app's half |
| `rk_disclosure_advice` | `check-disclosure.sh` | once, before it searches; optional | prints what to do about a find, never what was found. That is shown after any find, so have it say that a listed word is taken out and never added to any file in the repository, since only an `allowed:` line in the private list itself excuses one, and that allowing a value in the app's half is only for a find by its shape; it has to succeed, or the check ends 2 in place of 1 |
| `rk_commit_line FILE TEXT` | git hooks (`pre-commit`, `git-hook range`), defined in the app's half; optional | for each added line the rules read, its comment alone in a comment file | calls `rk_commit_refuse SENTENCE` for each thing wrong, and returns 0; any other status refuses ("Git hooks") |
| `rk_job NAME` | `rk_side_by_side` | for each job, all at once, each in a subshell under `set -e` and a process group of its own, its input `/dev/null` and its output in `LOGDIR/NAME.log` | non-zero fails the job |
| `rk_device_build` | `device-push.sh` | only when the build is missing, older than its sources or not signed with the release key, in a subshell under `set -e`, its output the terminal's | non-zero ends the push with its status, nothing installed; a build it leaves unsigned by the release key is refused |
| `rk_device_connect [ARG]...` | `device-push.sh` | first, given the push script's arguments, in a subshell under `set -e`; optional | prints the device's serial, then a tab and its name, on stdout; non-zero ends the push with its status, unchanged |

**The key source hook.** ReleaseKit decides nothing about where a key comes
from but 1Password at this machine; an app that gets it another way supplies
`rk_key_source`, or loads an installed key source that defines it ("An
installed key source"). Its whole answer is one of two words in `RK_KEY_VIA`, with
status 0:

- `local`: it ran `FETCH` in this shell, at this machine, which read
  1Password into `FILE` and the password (`rk_signing_at_machine LABEL FETCH`
  does that, with retries while 1Password's prompt is up);
- `remote`: it wrote `FILE` itself and set `RK_KEY_PASSWORD`.

Either way ReleaseKit never reads 1Password again, and checks the identity
against the pin. Any other status refuses the signing, and is the exit status
of `sign.sh`, `bin/package` and `bin/release`, unchanged: ReleaseKit gives no
code a meaning of its own, so whichever codes a hook returns reach whoever ran
it. A hook that would rather fall back to 1Password than refuse runs
`rk_signing_at_machine` itself and answers `local`. `LABEL` is
`RK_SIGNING_LABEL`, and `WHAT` says what is signed (`RK_DISPLAY_NAME VERSION
(commit)`), for whoever approves it. Messages about a `remote` key name its
source as `RK_KEY_SOURCE_NAME` says. While the hook runs, `TMPDIR` is a
folder of the signing's own, removed when the signing ends, Ctrl-C included.

**Who may release.** ReleaseKit decides nothing about it either; an app that
wants a check supplies `rk_approve`, with `rk_app_option` for the options it
reads, or loads an installed approval source. Without either, nothing can
take an approver's word, so a real release goes on only on the word of the
person running it, typed at the terminal it runs in: `bin/release` asks on
stderr, and only `yes` (in any case) goes on.

```text
Release NAME VERSION? With no approval source, it goes on your word alone. Type yes to release it:
```

Any other answer refuses it, exit 1, nothing tagged or published:

```text
bin/release: not approved, as only yes releases NAME; nothing was tagged or published.
```

In an agent's shell (`CLAUDECODE` set, as Claude Code sets it in each shell
it runs) it is refused without asking, a terminal and a typed `yes`
notwithstanding, and so it is with no terminal to type at (its input isn't
one), each exit 1.

**It comes first, before the full check a release may run** ("Releasing"). An approval
check only reads words already given, and asks nobody anything. The question above is
asked there too, so a `yes` typed at it is given before that check has run: run `make
full-check` first. Nothing is signed until it has passed.

The two refusals:

```text
bin/release: a release of NAME goes only on its approver's word, and with no approval source nothing can take that word from an agent. Run bin/release --dry-run, which needs none, and show what it prints.
bin/release: with no approval source, a release of NAME goes on only on a yes typed at a terminal, and there's none here. Run it from a terminal, or run bin/release --dry-run, which needs none.
```

`NAME` is the app's name, `RK_DISPLAY_NAME`, else `RK_TOOL`. A dry run asks
nothing and goes on. So a person releases at their own terminal as before,
and an agent releases only relayed, through an approval check.

**Words that name the app.** A release on someone's word goes only on words
about this app: the whole message approving it, and the words quoted from
that message, must both name the app, so a quote cut short inside a longer
name ("release sample-tool" from "release sample-tool-extras's fix") never
releases it. ReleaseKit holds that rule, the same in every app: every app's
`rk_approve`, its own or an installed approval source's, passes both texts
to one function `bin/release` gives it, from `scripts/approval.sh`, which asks
ReleaseKit's own program, and decides nothing about which texts to check:

```bash
rk_refuse_unless_named "$message" "$quoted_words" "message $message_id"
```

`rk_refuse_unless_named MESSAGE QUOTED [WHAT]` returns 0 when both hold one of
`RK_APPROVAL_NAMES` as a word of its own (without it, `RK_DISPLAY_NAME` or
`RK_TOOL`, in that order). A name counts however
speech-to-text spells it, every form derived from the name itself, so an app
lists no spoken forms of its own:

- **In any case:** "SAMPLE-tool", "sAmPlE-ToOl".
- **With any spacing** wherever the name has a space, a `-`, a `_` or a
  boundary between two of its characters: any run of spaces, one `-`, one `_`
  (with spaces around it or not), or nothing. "sample tool", "sample_tool" and
  "sampletool" each name `sample-tool`.
- **With a symbol's spoken word in its place,** from ReleaseKit's one table:
  `+` plus, `&` and, `@` at, `#` sharp or hash, `.` dot, `/` slash. "Q plus",
  "Q +", "Q+", "q_plus" and "Q-PLUS" each name `Q+`.

**A name never runs on** over a line break, a comma, the end of a sentence or a
`-` with a space beside it, where one thing ends and another may begin: "ship
sample" on one line and "Tool can wait" on the next don't name `sample-tool`,
nor do "sample, tool", "sample. Tool" and "sample - tool".

It must still name the app as a whole: beside punctuation or in quotation
marks, but not beside a letter, a digit, `_`, `-` or any other character
one of the names holds. "sample", "sample-tool-extras", "sample tool-extras"
and "mysample-tool" don't name `sample-tool`, and "Q++", "Q+1" and "Q +1"
don't name `Q+`.

**Nor does it name the app as an owner,** with a straight apostrophe or a
curly one: "release Sample-Tool's diff fix" is about something of the app's,
and so is "release Sample Tools' fix" for an app named `Sample Tools`. The
app must be named of its own as well: "Sample-Tool's notes look good, release
Sample-Tool". The check can't tell an owner from a plain yes worded with one,
so "approve Sample-Tool's release" and "Sample-Tool's ready, ship it" are
refused too, which costs only asking again.

**Another app's name may hold the app's as a word of its own,** speech-to-text
spelling `ab-cd` "ab cd" for an app named `ab`. The app names those other
apps in `RK_APPROVAL_OTHER_APPS`, comma-separated as `RK_APPROVAL_NAMES` is
(`RK_APPROVAL_OTHER_APPS="ab-cd"`), and wherever the app's name stands only
inside one of them, spelled any way that would name it ("ab cd", "Ab Cd",
"ab-cd", "abcd", "AB CD"), it names the other app, not this one: the words
name the app only where its name stands outside every one of them ("release
ab", "release ab, not ab cd"). The message and the quote are held to it
alike, and a name listed there that is also one of the app's is left out.
Unset, nothing is taken for another app's name.

**The rest of that name said right by the app's may mean it too:** "ab, cd",
"ab/cd", "ab sync cd" and "the cd for ab" may each mean `ab-cd`. So words approve
nothing when that rest ("cd", or "cds") stands right by the app's name every time
they name the app: after it with one word between them at most, right before it,
or said to be for, of or from it, whatever marks or line break stand between. A
version is one word ("release ab 1.2.3 cd"), and another app of the list named
between the two is none ("the cds for xy and ab"). Further off it is another
matter, and they approve: "the cd looks good, release ab", "release ab, not the
cd". A dictated pause is a comma or a full stop, so nothing tells "release ab, cd"
from "ship ab. Cd can wait.": in doubt the release is refused, which costs asking
again in words that name the app alone, where a wrong release can't be taken back.

**A plain no to the app itself approves nothing,** whatever else the words say: on
one line, "not", "don't", "do not" or "hold off on" right before its name, with
"release" or "ship" between them at most, or "can wait", "not yet" or "later" right
after it. So "don't release ab", "release the cd, not ab", "ab can wait" and "ab,
not yet" are asked for again. After a comma or a question mark, those last three
count only where the thought ends there, and so do "no" and "no to" right before the
name: "yes to the cd, no to ab" and "release ab? Not yet." are refused, where "no ab
issues left, release it", "release ab, later the cd" and "release ab, not the cd"
approve.

**The check knows no other way of saying no: it looks for the name.** So whoever
passes a person's words on still has to read what they mean.

Otherwise it refuses the release, in plain words naming no
person, `NAME` the first of those names (`RK_DISPLAY_NAME`, when it is
set and `RK_APPROVAL_NAMES` isn't) and `WHAT` the message as the
app names it (`the approving message` when it doesn't):

- **The message doesn't name the app,** whatever the quote says: exit 1, and
  the approval must be asked for again.
  `bin/release: WHAT doesn't name NAME as a word of its own, so it approves no release of NAME: ask again for approval in words that name NAME.`
- **The message names another app of `RK_APPROVAL_OTHER_APPS`,** the app's
  name only inside it: exit 1, and the approval must be asked for again.
  `bin/release: WHAT names OTHER, another app, not NAME, so it approves no release of NAME: ask again for approval in words that name NAME.`
- **The message names the app and may mean one of those,** the rest of its name
  said by it: exit 1, and the approval must be asked for again. The line gives
  words that pass, so the answer can be as short.
  `bin/release: WHAT may mean OTHER, another app, and not NAME, so it approves no release of NAME: ask again for approval in words that name NAME alone, such as "release NAME", from whoever approves it.`
- **The message says no to the app:** exit 1, and the approval must be asked for
  again.
  `bin/release: WHAT says no to NAME, so it approves no release of NAME: ask again for approval in words that name NAME alone, such as "release NAME", from whoever approves it.`
- **The message does, the quote doesn't** (an empty quote included): exit 1,
  saying how to quote better, with the message's own words around the first
  place it names the app, and that nothing need be asked again.
  `bin/release: the quoted words don't name NAME as a word of its own, though WHAT does: quote the words that name NAME, e.g. "good, release NAME", with no need to ask again.`
  When the quote names another app of `RK_APPROVAL_OTHER_APPS`, the app's
  name only inside it, the line says so, the same way:
  `bin/release: the quoted words name OTHER, another app, not NAME, though WHAT names NAME: quote the words that name NAME, e.g. "release NAME today", with no need to ask again.`
  A quote that says no to the app, cut from a message that doesn't, says so:
  `bin/release: the quoted words say no to NAME, though WHAT names NAME: quote the words that name NAME, e.g. "release NAME today", with no need to ask again.`
  A quote that may mean it says so, the same way:
  `bin/release: the quoted words may mean OTHER, another app, and not NAME, though WHAT names NAME: quote the words that name NAME, e.g. "release NAME today", with no need to ask again.`
- **It can't tell** (no names): exit 2, never saying the words don't name it.
  `bin/release: couldn't tell whether WHAT and the quoted words name NAME: REASON.`
- **One text, or none:** exit 2, saying the check takes the whole message and
  the words quoted from it, with a second line telling the app's developer
  what to call.

**An agent's release with no word, and the help about it, are the kit's words
too,** naming no person and no way of signing, so no app keeps a copy:

```bash
rk_approve() {
  rk_refuse_unrelayed "$1" "$(rk_app_name)" "$forms"     # none of its options given
  …                                                       # the relayed word, then rk_refuse_unless_named
}
rk_approval_help() { rk_relay_help "$(rk_app_name)" "$forms"; }   # then lines of its own
```

`rk_refuse_unrelayed DRY_RUN APP FORMS`, when `rk_approve` was given none of
its options, refuses a real release in an agent's shell (`CLAUDECODE` set, as
Claude Code sets it in each shell it runs), exit 1, and goes on for a dry run
or a person's own terminal. `APP` is the app's name, as `rk_app_name` prints
it, and `FORMS` how its check takes a relayed word, its own options:

```text
bin/release: a release of APP goes only on its approver's word, and no agent runs it without that word. Run bin/release --dry-run, which needs none, and show what it prints.
On that word, an agent runs it relayed: bin/release FORMS (bin/release --help).
```

`rk_relay_help APP FORMS` prints what `bin/release --help` says of who
releases, `bin/release FORMS` wrapped between words within 80 columns, each
further line lined up under the first form, which the app's
`rk_approval_help` follows with lines of its own on
what each form reads. Each ends with the key source's own help line, its
`rk_key_source_help`'s first line as it is ("An installed key source"), the
key source loaded for it when signing hasn't yet, and with none, nothing
there.

An approval with nothing quoted from it, a question answered, passes its whole
text as both. The one-text functions earlier releases gave,
`rk_words_name_app` and `rk_refuse_unnamed`, refuse whenever they are called,
exit 2, saying what to call instead ("What 0.6.0 breaks").

### The guard on an agent's developer install

An app's own install from a checkout (a Makefile's `install` target, which
copies a dev build into its bin folder and links it) never replaces the live
installed copy when an agent runs it: every running copy of the app uses
that one. The one guard for every app is `scripts/install-guard`, run first,
before anything builds:

```make
install:
	@vendor/ReleaseKit/scripts/install-guard --live '~/.example-tool' example-tool "$(BINDIR)" "$(LOCAL_BINDIR)"
	$(MAKE) build
	install -m 755 build/example-tool "$(BINDIR)/example-tool"
	ln -sf "$(BINDIR)/example-tool" "$(LOCAL_BINDIR)/example-tool"
```

The guard is the recipe's first line, and the build comes after it in the
same recipe, never as a prerequisite beside it: under `make -j`,
prerequisites run side by side, so a build listed next to the guard starts
before the guard refuses. A recipe's lines run in order, and a failing one
stops the rest, whatever `-j` says.

A step that registers something under a fixed name, a launch agent's label
with `launchctl`, say, stays out of the install target altogether: the name
is the live install's however the files are spelled, so no destination the
guard is given can show it, and there is no option for it. That step belongs
to the installer's `rk_before_record` or `rk_after_install`, reading
`RK_REGISTER`, which a checkout reaches through `update --local`.

`install-guard [--live PATH]... [--writes-home] NAME DEST...`:

| Word | What it is |
|---|---|
| `NAME` | what is installed, for the refusal's line |
| `DEST` | each folder the install writes into (its bin folder, the folder it links into, where a bundle goes); an empty one, as from an unset variable, is refused (exit 2) |
| `--live PATH` | a folder of the live install, once for each: the app's `RK_ROOT_DIR`, an installed bundle. `~/.local/bin` always is one. A path under `HOME`, written `~/…` or in full, is live under `HOME`, whatever `HOME` is, and under this account's own home too, read from the password database, so a sandboxed `HOME` hides no destination spelled out as the real one |
| `--writes-home` | the install also writes under `HOME` (a setup step of its own that rewrites its hooks, say): refused while `HOME` is this account's own home |
| `CLAUDECODE` | read from the environment, never set by the app: Claude Code sets it in every shell it runs. Unset or empty, the guard allows everything and says nothing |

Run by an agent, a destination that is a live folder, is inside one, or
holds one, links and `..` resolved as far as the path exists, is refused,
exit 1, with a line for each and what to do instead: install the checkout
through the app's `update --local`, or point every destination (and `HOME`,
for an install that writes under it) at scratch folders. Scratch
destinations, under a sandboxed `HOME` or not, go on, exit 0. It installs
nothing itself. `RK_REAL_HOME` stands in for this account's own home in
ReleaseKit's own tests alone; no app sets it.

### Splitting a Crystal app's specs

An app whose program is written in Crystal runs its specs as several
processes side by side through one runner, the same in every app, and keeps
none of its own: `vendor/ReleaseKit/bin/spec-split`, from the Makefile of the
folder that holds `spec/`, the app's own build of what its specs run beside
it:

```make
# tools/example-tool/Makefile
SPEC_PROCESSES ?= 8

test: deps
	../../vendor/ReleaseKit/bin/spec-split --processes $(SPEC_PROCESSES) --beside dev --tmpdir /tmp

test-serial: dev                 # one process, for a single file or a debugger
	crystal spec
```

`spec-split [--processes N] [--beside TARGET]... [--together FILE]...
[--build-dir DIR] [--tmpdir DIR] [--build-only | --run-only]`:

| Word | What it is |
|---|---|
| `--processes N` | how many processes, a whole number above 0; the machine's cores (`sysctl -n hw.ncpu`) when not given. `1` is a plain run of the spec binary, once a dry run has listed an example. An app sets its own count, as the example does, rather than take the cores: `make full-check` and a side-by-side `make check` run other checks beside its specs, which the cores' count would leave no room for. A run fails unless every listed example ran once, however many processes, so the Makefile variable that gives it needn't be in `RK_GATE_VARIABLES` |
| `--beside TARGET` | a make target of this folder's Makefile built beside the specs, once for each (`dev`, the build of the program the specs run, say): letters, digits, `.`, `_` and `-`, never `spec-binary`, the spec build's own name |
| `--together FILE` | a spec file, `spec/…_spec.cr` as it lies under the folder, once for each, whose examples all run in one process, dealt as one: a file whose examples share what one of them builds once a process (a store, a fixture) |
| `--build-dir DIR` | where the spec binary, the logs and the kept times go, `DIR/spec-all` and `DIR/spec-split/`; `build` when not given, the app's own build folder |
| `--tmpdir DIR` | the folder each process's `TMPDIR` is made under, its real path; `TMPDIR`, else `/tmp`, when not given. Crystal caps a Unix socket's path at 103 bytes, and a spec makes its socket under its process's `TMPDIR`, in a folder of its own, so the longest `TMPDIR` a process gets must leave a spec 64 of them: one that leaves fewer is refused before anything builds, saying so. macOS's own temp folder always leaves fewer, so an app gives `/tmp`, as the example does; a socket whose own name takes more than 64 bytes fails in the spec |
| `--build-only` | the builds alone, then stop: the first half, for a check that builds before it tests ("Builds, then tests on a clock") |
| `--run-only` | what this check's `--build-only` built, building nothing, so `--beside` with it is refused: the second half. `RK_CHECK_RUN` names the check, and both halves must be given the same one, as `two-stage` gives its jobs. With none, or after another check's build, a plain run or a build that failed, it runs nothing and exits 2, so no spec runs on another check's build |

In order:

1. **The builds, side by side:** `crystal build -o DIR/spec-all` over every
   `spec/**/*_spec.cr`, in order by name, then the kit's
   `scripts/spec-times.cr`, and `make --no-print-directory
   TARGET` for each `--beside`, through the kit's runner ("Running checks
   side by side"), each with a log of its own in `DIR/spec-split/`, the
   first failure stopping the rest and its log shown. No spec runs until
   every one has passed, so a spec that runs the app's own program never
   runs one older than the sources. The last run's `DIR/spec-all` is removed
   first, and a `crystal` that passes and writes none fails the run. Crystal
   is given `bin/clean-env`'s short list and the caller's `CRYSTAL_CACHE_DIR`,
   so a `CRYSTAL_OPTS` in the shell changes nothing it builds, and each `TARGET`
   is made without one. A second run in the same `DIR` says `Waiting for another
   spec run in this checkout` before any of this, waits until the first has
   ended, and then runs the spec files there are by then. One started inside
   the first, by a spec or a `TARGET`, would wait for the run that waits for it,
   so it exits 2, saying which process holds the folder; give it a `--build-dir`
   of its own.
2. **The listing:** a dry run, `DIR/spec-all --dry-run --junit_output
   DIR/spec-split/examples.xml`, through the kit's runner, its output in
   `DIR/spec-split/dry-run.log`, lists every example, its place `FILE:LINE`
   and its name, and runs none. One that fails, or lists none, fails the run.
3. **One process** (`--processes 1`) lists with the caller's environment, as
   its plain run will run, so a run of no examples fails as a split one
   does; then it runs the spec binary once, plainly, as `crystal spec` would,
   with the caller's environment, and exits with its status: nothing below
   happens, and no time is kept.
4. **The deal:** a place's figure is the lower median of its last 5 clean
   runs' seconds, kept in `DIR/spec-split/durations.tsv`, so one run on a
   loaded machine moves it little. The places with a figure go longest
   first, each to the process with least so far, then those with none, round
   the processes in turn. A loop's examples at one line are one place, timed
   as their sum, and a `--together` file's places one unit, timed as the sum
   of theirs.
5. **The run:** every process at once, through the kit's runner, each
   `DIR/spec-all --junit_output DIR/spec-split/shardI.xml --location
   FILE:LINE…` for its places, its input `/dev/null` and its output in
   `DIR/spec-split/shardI.log`, with:
   - `TMPDIR` a folder of its own, `ROOT/rks.XXXX/I/`, `ROOT` the real path of
     `--tmpdir`: short, since a Unix socket's path is capped at 103 bytes, and
     its own real path, with no link or doubled slash in it, since specs
     compare paths as written; the dry run's is `ROOT/rks.XXXX/list/`;
   - `RK_SPEC_SHARED_DIR` one folder the run's every process shares, the dry
     run's too ("Names");
   - `SPEC_SPLIT`, Crystal's own slicing, unset, so each runs all it was
     dealt. A plain run is the binary's own, `SPEC_SPLIT` and all, which a
     gate's record is held to for every app ("A gate's record").
6. **The report:** a line for each process, then each failed one's
   failures, then one for the run:

   ```text
   shard 0: 70 examples, 0 failures, 41 s
   shard 1: 68 examples, 2 failures, 44 s
   …

   == shard 1 failed (exit 1); build/spec-split/shard1.log has its whole output
   Failures:
   …
   crystal spec spec/example_spec.cr:12 # an example that failed
   1081 examples in 16 processes, 46 s
   ```

7. **Exactly once:** the run fails unless the processes ran every example
   the dry run listed, and no other, exactly once, by place and name as
   their reports say, never by the count alone: one example run twice and
   another never fail it though the count matches. The line says how many
   of each, then names them, ten of each at most:

   ```text
   spec-split: the processes didn't run every listed example exactly once: 1 of the 1081 listed didn't run, and 1 ran more than once or weren't listed
       didn't run: spec/example_spec.cr:30  an example
       ran again: spec/example_spec.cr:12  another
   ```

8. **The times:** only a clean run, every process passed and every listed
   example run once, adds its seconds to `durations.tsv`, a place's newest
   first, 5 at most, written by rename; a place no longer listed is dropped.
   Any other run says `spec-split: this run's times aren't kept; the next run
   deals by the last clean runs'`. The file stays in the app's build folder,
   so a checkout's next run deals by it, and a checkout with none deals
   round the processes until it has some.

**What each example took** goes to the file `RK_TESTS_FILE` names, as in a
`two-stage` job, so its lines name examples by `FILE:LINE` and not the job
alone. `scripts/spec-times.cr`, built into the spec program, writes a line as
each example starts and one as it ends, so a run stopped partway also names
the example each process was on. A pending example fails a full check, as a
skipped test does, and its line says which kind it is: one that `pending!`
ends partway ends `(it marked itself pending)`, and one declared `pending`,
whose body Crystal never runs, if it has one, ends `(pending, never run)`.
With no `RK_TESTS_FILE` nothing is written, and the specs' own children aren't
handed it.

It exits 0 when every process passed and every listed example ran once; 1
when a build or a process failed, or the processes ran other than every
listed example once, or the dry run failed or listed none, with one process
too; 2 for words it doesn't take, or when it can't run them (no `crystal` on
`PATH`, no `spec/` or spec file there, a `--together` file that isn't one, a
`--tmpdir` that isn't there or leaves a spec fewer than 64 bytes for a
socket under it), refused before anything is built; with one process, once
its dry run has listed an example, the spec binary's own status. An
interrupt, INT, TERM or HUP, whether it reaches the whole process group, as
Ctrl-C does, or this script alone, as `kill` does, stops every build, the
dry run and every process, each in a process group of its own, says what it
stopped, removes the run's folder, and ends it by that signal
(130 for Ctrl-C, 143 for TERM, 129 for HUP).

As another runner's job, `two-stage`'s say, its processes get no grace when it
is stopped: that runner KILLs it a grace after its TERM, which a process slow
to end would use up, leaving the folder behind. After such a stop a log doesn't
give the reasons for the failures so far, which Crystal prints on a `TERM`. The
folder is then removed in a process group of its own, which that KILL doesn't
reach, since removing can take longer than the grace; under `two-stage`,
`test-limit` ends what is still removing some six seconds after the stop. A
folder a KILL left all the same, the next run in the same build folder removes:
only the one the last run noted in `DIR/spec-split/run-folder`, and only while
its owner file holds that run's token and the device and inode of the lock file
this run holds. A copy of a checkout, one put at the old path too, takes the
note with it and has a lock of its own, so it leaves the other's folder alone,
though that run may still be going.

It needs Crystal only where it runs. The kit's own test of it drives it with
a stand-in `crystal` and a stand-in spec binary that takes Crystal's
`--dry-run`, `--junit_output` and `--location`; the times are tested with
Crystal itself (`test/spec-times-crystal-spec`).

## The installer test

```bash
test/installer --install-sh FILE --archive FILE [--pass ARG]... \
    [--expect PATH]... [--absent PATH]... [--keep PATH]... [--version-cmd PATH] \
    [--helper PATH]... [--retired PATH]... [--env NAME=VALUE]... \
    [--wrapped true|false] [--fetch gh|curl] [--certificate FILE] [--authority NAME]
```

`PATH`s are relative to the sandbox `HOME`. The archive is one the app's
package script wrote, named as the release asset. `--pass` carries the
installer's sandbox flag to every run. An `--expect` path must be there after
an install, and an `--absent` one must not, not even as a link. A `--helper`
path is held to `RULES.md`'s rule 12, what `releasekit-update` relies on: an
executable file, renamed into place, in the folder holding the binary
`--version-cmd` runs, with no `.local/bin/NAME` and no link under `HOME`
reaching it, and the install record in the folder above. A `--retired`
path is a file the app no longer installs, which an older install left (a
helper script it used to put under its root, say), and must be gone after
every install: check 1 puts a file there before the first install, and
check 4 a link to nothing there before `--force`'s, an update's install over
one already there; checks 2 and 4 each fail unless it is gone, not even a
link, the line naming it either way ("2 --from left the retired PATH, seeded
as a file, in place: an install must remove it"). A file of its name under
another root is held untouched with `--keep`. Since the test writes it, a
retired path must lie inside the sandbox `HOME`: one that is absolute or has
an empty, `.` or `..` part is refused, exit 2, before anything runs. An app
that retires a file names it here, and in `install.app.sh`'s
`RK_RETIRED_PATHS`, which removes it (`--retired .example-tool/lib/old.sh`
for `RK_RETIRED_PATHS="lib/old.sh"`), and keeps no spec or hook of its own
for the removal. Each run gets an environment of
nothing but the sandbox's `HOME` and `TMPDIR`, `PATH`, `LANG`, `RK_SANDBOX`
(the installer's test marker) and what `--env` sets, so no variable of the caller's can point the install elsewhere, and
fakes for `gh`, `curl`, `launchctl`, `lsregister`, `security` and `codesign`
(which only shows and verifies). `gh` and `curl` serve the archive as the
latest release, `curl` at the release's download URLs alone, so nothing
reaches the network either way; check 3 requires the release run to fetch
the way `--fetch` says, then puts an empty folder in place of the binary
`--version-cmd` runs and of each helper, deletes that binary's link and each
of the archive's bundles, all at once, and requires one release run to put
each back (`RULES.md`, rule 6, which says what ReleaseKit's own specs hold in
its place). `--certificate` makes every signature the fake
`codesign` shows have that certificate (DER, as
`codesign --extract-certificates` writes it), and `--authority` shows each as
signed by that name, `--verify` staying the real one's: an installer that
refuses anything not signed with its pinned certificate passes on an ad hoc
archive, given the app's certificate, without its identity. Vendored, it reads
the app's `wrapped` and `fetch` settings. It prints one line per check and
exits 1 at the first failure, keeping the sandbox for inspection.

The app runs it through `make install-test` on an ad hoc archive of its own
checkout, and every release runs it the same way on the archive it is about
to publish, signed with the real key, once that archive is verified and
before the tag ("Releasing"). There `--certificate` and `--authority` show
the real signature as it is, the app's own certificate and signer. A failure
stops the release with nothing tagged or published.

## The forwarder test

```bash
test/forwarder --app APP [--doctor] [--update-command COMMAND] [--doctor-command COMMAND] \
    [--after-removes PATH] PROGRAM
```

Holds an app's `update` to `RULES.md`'s rule 13, whatever its program is
written in. `PROGRAM` is the app's built program and `APP` the name its line
gives (`RK_DISPLAY_NAME`, else `RK_TOOL`). A copy of the program, alone in a
sandbox folder with a stand-in `releasekit-update` beside it, is run as
`PROGRAM update WORDS` in an environment of nothing but a sandbox `HOME` and
`TMPDIR`, `PATH` and `LANG`. An app whose update and doctor are flags of its
own (`example-tool --update`, `example-tool --doctor`) gives them as the
user types them, `--update-command "example-tool --update"`, the same words
as its `RK_UPDATE_COMMAND`, and `--doctor-command "example-tool --doctor"`
(which implies `--doctor`): the copy is run with the words after the
command's first word, `PROGRAM --update WORDS`. It must:

1. run the helper beside it as its child, never `exec`, and end only once
   the helper has; never a `releasekit-update` found on `PATH`, where the
   test puts a decoy first, which must not run in any check, with no helper
   beside the program (5 and 8) included;
2. pass the words after `update` through as given and unparsed, `--version
   1.2.3` first (a flag the app may take as its own, which after the update
   is the update's: an app stops reading its own options at its update),
   an empty one and one with spaces included, `--doctor` first too (so
   `update --doctor` runs ReleaseKit's doctor), and its stdin, starting the
   helper with `SIGPIPE` at its default (the test itself started so: run
   with it ignored, it fails this check, saying so);
3. exit with the helper's status;
4. exit 128 + N when a signal N ends the helper (143 for `TERM`, 137 for
   `KILL`), and, after each of `SIGINT` (Ctrl-C), `SIGQUIT`, `SIGHUP` and
   `SIGTERM` to its whole process group, as a terminal, a closed one or a
   stop sends it (which the stand-in takes a second to clean up after), end
   only once the helper has, exiting 128 + N (130, 131, 129, 143); and wait
   out a `SIGINT` and a `SIGTERM` sent to it alone, never passing either on:
   the helper runs on to its end, and the copy exits with its status; and,
   with `--doctor`, the same lone `SIGINT` and `SIGTERM` sent to it while its
   doctor runs the helper, run first, waited out the same way, the doctor
   exiting with the helper's status (4, which no check of its own changes)
   once its own checks have run;
5. with no helper beside it, exit 1, printing nothing on stdout and on
   stderr only ReleaseKit's line, naming `APP` and the copy's folder; and
   with one there that can't be run, first a file that isn't executable,
   then one that is but isn't a program (a line of shell with no `#!`),
   run neither, by a shell or any other way, and exit 1 the same way,
   saying only ReleaseKit's line for that; and the same, never running
   the update with them and saying nothing of the system's or bash's words
   for why, for two that pass for a program but that the system won't
   start: a real program built for another architecture (watchOS's
   `arm64_32`, which macOS kills as it starts, where an `x86_64` one runs
   under Rosetta), and a Mach-O magic number with no NUL byte after it,
   which bash would run as a script exiting 0. Only the start check tells
   them (above). Then `update --doctor`, the kit's doctor through the
   update, the same with each of the five, saying the doctor's line for
   each in their place, never the update's.

With `--doctor`, for an app with a `doctor` command, `PROGRAM doctor` must
also keep check 4's lone signals, above, and:

6. run the helper beside it as its child, `--doctor` its first word,
   `SIGPIPE` at its default;
7. exit non-zero when the helper finds something off (exit 1);
8. with no helper beside it, exit non-zero, saying ReleaseKit's doctor line
   on stderr, a line of its own, naming `APP` and the copy's folder (its own
   checks may say more); and with each of check 5's four that can't be run,
   never run its doctor, saying the doctor's line for that the same way.

With `--after-removes PATH`, for an app whose update holds something until
the helper has ended and lets go of it in its step after the update
(`rk_after_update`), `PATH` a file it removes, under the sandbox `HOME` and
given relative to it (`.example-tool/installing`):

9. `PATH`, put in place before each run, is still there while the helper
   runs and gone once the program has ended, whether the helper exits 0 or
   3, a signal ends it, or Ctrl-C reaches its process group; and gone too
   once the program has ended when no helper started, none beside it or
   each of check 5's four that can't be run, so nothing the app held
   outlives an update that never started.

With `--doctor` again:

10. `PROGRAM doctor --json` prints one JSON object and nothing else on
    stdout ("The doctor as JSON"), exiting as `PROGRAM doctor` does, with the
    helper's check and each of the program's own, all in the line form; and
    with no helper beside it, or one that isn't executable, says so in an
    `off` check. A list of the program's own checks that comes back empty,
    which `ReleaseForward` and `update-forward.cr` print as `off  APP's own
    checks printed no checks`, fails it; a program that gives them no list
    passes.

Without `--after-removes`, check 9 is reported not checked (`ok    9 not
checked: …`), as the installer test reports its check 6 under
`wrapped=false`, so a run's lines say what it left out.

The stand-in logs and exits, and answers `--start-check` as
`releasekit-update` does; nothing is installed and nothing of the real
helper runs. Vendored, it reads the lines from the vendored
`update-forward.sh`. It prints one line per check and exits 1 at the first
failure, keeping the sandbox for inspection; 2 for words it doesn't take.
It judges the program once the program has settled (ended, or asleep with
nothing of its own under way), never after a moment, so a busy machine only
makes it slower, and waits for that 120 seconds at most, a guard against a
hang. Should the wait run out, it says the check was not checked, the
machine too busy to tell, and exits 3, never passing:

```text
BUSY  4 not checked: this machine was too busy for the program to settle within 120 seconds, so the check proved nothing; run the test again once the machine is less busy
```
On every run it requires the release ReleaseKit's forwarder names to it, so
a copy of the forwarder, in any language and every check kept, or one
embedded from another release fails check 1 (check 6 for the doctor), saying
the program's update doesn't hand over through this release's forwarder.

```bash
test/forwarder --build
```

Builds what a run needs and ends: a small C program, which reads what the app's
program is doing, and the stand-ins. For a check that builds everything first
and then tests, as the run after it compiles nothing. They are kept in
`$TMPDIR/releasekit-forwarder.UID` (`/tmp` without a `TMPDIR`; `id -u` gives
`UID`), a folder of this user's alone, and `--build` prints where. A run
uses only what was made from its own text, every file as it was made, by its
checksum, and this user's own; one changed, cut short, gone or another user's is
never used. With none it makes its own, for itself, so an app that never calls
`--build` needs no change. To clear them, remove that folder: nothing else is in
it. Exits 2, saying why, with no C compiler.

## ReleaseUpdate

The library every app's `update` runs, inside `releasekit-update`. No app
depends on it or calls it itself, whatever its program is written in, Swift
included: each ships the helper, and its own `update` only forwards to it
("`releasekit-update`, every app's `update`", below). What follows is what
that command does, the same in every app. The helper reads its settings
from the install record, where `bin/package` wrote the app's, and makes one
call, as Swift would:

```swift
import Foundation
import ReleaseUpdate

let settings = UpdateSettings(
    command: "example-tool update",
    repository: "example/example-tool",
    assetName: "example-tool-darwin-arm64.tar.gz",
    checkoutMarkers: ["bin/package", "install.sh"],
    installs: "Updates ~/.example-tool and its command in ~/.local/bin.",
    fetch: .curl,                 // releasekit.conf's fetch; .gh when unset
    displayName: "Example Tool"   // RK_DISPLAY_NAME; the command's first word when unset
)
exit(await Updater(settings: settings).run(arguments: Array(CommandLine.arguments.dropFirst())))
```

`run(arguments:)` takes the words after the command and is the whole command,
the same in every app:

- **No words** install the latest release, **`--version X.Y.Z`** that release
  (a leading `v` dropped), **`--local [PATH]`** a checkout (PATH, else the git
  repository it runs in, holding every `checkoutMarkers` file), packaged with
  its own `bin/package --local --out DIR` and installed with its own
  `install.sh --from`, which keeps a signed package for the way back ("The
  way back"). A checkout counts only when its `installScript` also
  names `repository` and `assetName`, each as a word of its own, with no
  letter, digit, `.`, `_` or `-` beside it (`"example/example-tool"` and
  `repos/example/example-tool/contents` name `example/example-tool`;
  `example/example-tool-extras` doesn't), as an assembled `install.sh` always
  does: every app's checkout holds the default markers, so another app's is
  refused in one line before anything runs, "Error: PATH is not a checkout of
  APP: its install.sh doesn't name both OWNER/NAME and ASSET." **`preview`** changes nothing, **`force`** reinstalls
  when up to date (an install missing a file isn't: "The installer"), and **`help`** prints the help. Each takes the bare or the
  `--` spelling alike (`local`, `--force`), and `help` takes `-h` as well.
- **The exit status** is the installer's, or the package script's when that
  fails; 0 for help; 1 for a refusal of its own (no `gh` or `curl` on `PATH`,
  a fetch that failed, no checkout of the app, a package script that wrote no
  archive named `assetName`), said in one line on stderr as `Error: …`;
  and 2 for words it doesn't take, said on stderr as `TOOL: ERROR`, a blank
  line, then the help.
- **The two shapes are deliberate.** A usage error is named for the command,
  as any command-line parser's is, and shows the help because the words were
  wrong; a refusal starts `Error:`, as the installer's lines do, because the
  words were right and something else wasn't.

`run(_:)` takes options already parsed (`UpdateArguments.parse`) for an app
that must read them first. `UpdateRunner` and `UpdateConsole` stand in for the
programs it runs and the lines it prints, so an app's specs run nothing.

| Setting | Default | What |
|---|---|---|
| `command` | required | what the user types: in help, the usage error, the preview's last line and the doctor's |
| `repository` | required | `OWNER/NAME` on GitHub |
| `assetName` | required | the archive the package script writes and a release carries |
| `checkoutMarkers` | required | files whose presence makes a checkout the app's |
| `installs` | required | what an install replaces, for the help: a line, or several separated by `\n`, each within 80 columns as the help's own lines are |
| `installScript` | `install.sh` | relative to the repository's root, on its default branch and in a checkout |
| `packageScript` | `bin/package` | relative to a checkout's root |
| `fetch` | `.gh` | how a release's `install.sh` is fetched, as `releasekit.conf`'s `fetch` says: `.gh` through a signed-in `gh` (`gh api …/contents/install.sh`), `.curl` from a public repository's raw file on its default branch (`curl -fsSL --connect-timeout 15 https://raw.githubusercontent.com/OWNER/NAME/HEAD/install.sh`) with no sign-in, giving up after 15 seconds without a connection rather than hanging on a dead network. The installer then fetches the release its own way. The help's last line says which |
| `displayName` | the command's first word | the app's name in help and refusals, as `RK_DISPLAY_NAME` |

`install.sh` is fetched whole, then run on bash's stdin, never piped, so a
failed fetch runs nothing. Under `preview`, it runs the installer through `env`
with `RK_INSTALL_RERUN` set to the command that installs what the preview
shows: the update command with the options it was given but `preview`, as its
help spells them (`example-tool update --version 1.2.3 force`,
`example-tool update --local '/Users/example/my app'`), a path single-quoted
when it holds anything but letters, digits and `. _ / ~ + -`
(`rerunCommand(_:)`). Without `preview`, the installer's arguments are as
before.

### `releasekit-update`, every app's `update`

ReleaseKit ships the `update` command ready-built, as its executable product
`releasekit-update`, so no app writes, builds or keeps an `update` of its own,
whatever its program is written in, and every app's `update` is the same
program. Every app ships it: the app names it as a helper, once, in an
assembled installer's `install.app.sh`, which `bin/package` reads it from,
and says what an install replaces where `bin/package` sees it (its shared
settings file, say):

```bash
RK_HELPERS="releasekit-update"   # install.app.sh; the app's settings with its own install.sh
RK_UPDATE_INSTALLS=$'Updates ~/.example-tool and Example Tool.app. A running copy\nis restarted, or the install says to restart it now.'
```

and installs it unlinked: an assembled installer from that one
`RK_HELPERS`, and an app's own `install.sh` puts `bin/releasekit-update`
in its bin folder without linking it into `~/.local/bin` (`RULES.md`, rule 12;
the installer test's `--helper` holds it there).

- **Built by `bin/package`,** a job beside the app's build, from
  `vendor/ReleaseKit`
  (`bin/clean-env swift build -c release --product releasekit-update`),
  fetching nothing, never in `vendor/ReleaseKit`. Its build folder is kept
  under `TMPDIR` from one packaging to the next, named for all the build
  depends on (the package's path, its source and `VERSION`, the Swift
  toolchain and SDK, `RK_ARCHS` and `RK_MIN_MACOS`), so only the first build
  after a change starts cold. A folder there that isn't the user's alone is
  never used, and one whose build fails or yields anything but the helper
  for the app's platforms is removed and the build starts again cold. It is
  built for the app's own platforms: for each
  architecture `RK_ARCHS` lists (`arm64` when unset), joined into one
  universal binary when it lists both, and for `RK_MIN_MACOS`, which its
  every slice names as its minimum macOS. It is staged in `bin/`, signed in
  the same signing as the rest, as `RK_BINARY_ID_PREFIX.releasekit-update`,
  and verified like them. The app's `rk_build` is unchanged; `swift` joins the
  tools `bin/package` checks for. Its package supports macOS 14 or later, so
  `RK_MIN_MACOS` must be 14 or more.
- **Its settings are the app's,** typed once: `bin/package` writes them into
  the manifest's `update` field from `RK_UPDATE_COMMAND` (default
  `RK_TOOL update`), `RK_REPO`, `RK_ASSET`, `RK_UPDATE_MARKERS` (default
  `bin/package install.sh`), `RK_UPDATE_INSTALLS`, `releasekit.conf`'s
  `fetch` and `RK_DISPLAY_NAME`. Each but `RK_UPDATE_INSTALLS`, which may
  hold newlines, is refused with any control character in it.
- **It reads them from the install record,** `installed-manifest.json` in the
  folder above the one it is in, links resolved: `RK_ROOT_DIR/bin`'s
  neighbour, where every installer writes the record (`RULES.md`, rules 5
  and 12), an
  app's own included as long as it keeps that layout. With no record there, or
  one it can't read or without the field, it refuses in one line, exit 1,
  `--force` and `help` included: the app's `install.sh` mends that, never its
  `update`. Where the settings alone are damaged, or gone from the record of
  a release that ships the helper, a plain `install.sh` calls the record up
  to date, so the line ends as the doctor's does, "install the app again with
  its install.sh --force, as its update needs that record".
- **A test's update never replaces the installed app** (`RULES.md`, rule 8).
  With `HOME` this account's own home, read from the password database,
  never from `HOME`, an update (anything but `help`) is refused, exit 1,
  before anything is fetched, packaged or installed, in two cases that need
  nothing more of a test than it does already. One: `RK_SANDBOX` is set, the
  kit's test marker (or this account's home can't be found), as the
  installer refuses it. Two: the helper isn't the installed copy's, while
  the app is installed there: the command's first word, linked in
  `~/.local/bin`, reaches a bin folder with an install record above it, and
  that folder isn't the helper's own, links resolved. A person's or an
  agent's `APP update` runs the installed copy, so only a copy a test laid
  out, a build's helper with a record of its own, is refused, with this
  line, `ROOT` the copy's folder and `INSTALLED` the installed one's:

  ```text
  Error: this copy of APP, at ROOT, isn't the install at INSTALLED its update would replace, and HOME is this account's own, as when a test runs a build's update; nothing was updated. A test updates only in a sandboxed HOME; to update APP, run COMMAND.
  ```

  and under the marker with `Error: RK_SANDBOX is set, so this is a test's
  update, but HOME (HOME) is this account's own home, or it can't tell;
  nothing was updated. A test updates only in a sandboxed HOME.` A test
  with `HOME` a sandbox goes on, marker or not, and so does a copy whose app
  isn't installed in this home, having nothing there to replace. It costs
  a lookup of the account and a few paths, once an update.
- **`--doctor` checks the install,** the same in every app
  ("`releasekit-update --doctor`", below).
- **It is never on `PATH` and has no `--version`:** `--version` alone is a
  usage error (exit 2), so an app's own version checks skip every name in
  `RK_HELPERS`.
- **`--start-check` alone answers `releasekit-update starts`** on stdout,
  exit 0, reading nothing and running nothing: the forwarder's check that
  the system starts it (below). It is ReleaseKit's own, between its
  forwarder and its helper, so no app passes it or documents it; a stand-in
  helper in an app's own tests answers it the same way.

**The app's `update` forwards to it, and does nothing else.** Whatever the
app's program is written in, Swift included, its `update` command hands
over through ReleaseKit's forwarder alone, never a copy of it or of its
lines (below), which:

- finds `releasekit-update` beside its own executable, resolved through links,
  so in `RK_ROOT_DIR/bin`, never on `PATH`;
- runs it once with `--start-check` alone, its input `/dev/null`, its output
  captured and its errors dropped, and takes it for one that can't be run
  unless it answers `releasekit-update starts` and exits 0: a file that
  passes for a program can still be one the system won't start (built for
  another architecture, killed as it starts; a Mach-O magic number with no
  Mach-O behind it, which bash would run as a script of its own and could
  exit 0), and only this asks the system itself, saying nothing of its
  words for why;
- runs it as a child, never `exec`, with the words after `update` as they were
  given, unparsed (an app whose update is a flag, `example-tool --update`,
  stops reading its own options there, so `--version 1.2.3` after it is the
  update's), and its own stdin, stdout and stderr: anything the app holds around
  the run (a lock, a marker that an install is under way) stays its own, held
  until the helper ends;
- waits for it and exits with its status, 128 + N when a signal N ended it;
- at Ctrl-C, which the terminal sends the app and the helper both, and at
  a hang-up or a `TERM` to their process group, keeps waiting: it waits out
  `SIGINT`, `SIGQUIT`, `SIGHUP` and `SIGTERM` while the helper runs (a trap,
  or `SIG_IGN` around the wait with the helper given their defaults back, as
  `system(3)` does the first two), so the helper ends first, cleaning up as
  it must, and the app exits 128 + N (130 after Ctrl-C, 128 + `SIGINT`'s 2);
- starts it with `SIGPIPE` at its default, setting it back first where the
  app's runtime ignores it (Crystal's does, as it starts), so the helper and
  the installer it runs end when they write to a closed pipe, as a command
  does, rather than err;
- waits out a signal sent to it alone the same way, a lone `TERM` included,
  and never passes it on: the helper runs on to its end, and the app exits
  with the helper's status. To stop an update, signal its process group,
  `kill -s TERM -- -PGID` (`PGID` from `ps -o pgid= -p PID`, `PID` the
  app's), which reaches the helper and the installer it runs both; the app
  waits that out and exits 128 + N, as above. A `TERM` to the helper alone
  would stop it, as it handles no signals, and leave its installer still
  renaming files into place, with nothing waiting for it;
- has no help or words of its own: `update help` is the helper's;
- refuses when there is no helper beside it (a build run from a checkout,
  say), exiting 1 with nothing on stdout and ReleaseKit's line on stderr,
  the same in every app (`RULES.md`, rule 13);
- refuses the same way when there is one beside it that can't be run (not
  executable, not a program, or one the system won't start), with
  ReleaseKit's second line, never the system's words for why;
- runs a step of the app's own after the update, when it has one, once,
  just before it exits: once the helper has ended, however it ended, and
  when no helper started too, after its line, so nothing it held outlives an
  update that never started: `rk_after_update STATUS` ("Hooks"), `STATUS`
  the helper's, or `not-started`.

The lines, word for word, with `FOLDER` the folder the app's program is in,
links resolved, and `APP` the app's name, `RK_DISPLAY_NAME` or else
`RK_TOOL`. With nothing at `FOLDER/releasekit-update` (a link to nothing
included):

```text
Error: there's no releasekit-update in FOLDER, so this copy of APP can't update itself; run the installed copy's update, or install APP again.
```

With something there that can't be run:

```text
Error: FOLDER/releasekit-update is there but can't be run, so this copy of APP can't update itself; install APP again.
```

Each exits 1, as the helper's own refusals do: no update ran, and the
second offers only installing again, since the copy whose helper is broken
may be the installed one. Given `--doctor` as its first word,
`APP update --doctor`, the kit's doctor through the update, it says the
doctor's two lines in their place, word for word, exit 1 the same ("Two ways
reach ReleaseKit's doctor", below).

**A bash program** words none of this: it ships the vendored
`scripts/update-forward.sh` beside its own files (staged and installed with
`RK_STAGED_PATHS` and `RK_INSTALLED_PATHS`, say), sources it and calls
`rk_update_forward`, which does all of the above, both lines included, and
never returns. Bash runs any file it can't start as a script of its own, so
`rk_update_forward` asks `--start-check` only of an executable file starting
as a program does, its first four bytes, in the file's order, `23 21` (`#!`)
and any two more, or one of six Mach-O magic numbers: `cf fa ed fe`, `ce fa
ed fe`, `fe ed fa cf`, `fe ed fa ce` (a thin file, 64- or 32-bit, in its
architecture's byte order), `ca fe ba be` or `ca fe ba bf` (a universal
file, whose header is always big-endian). It runs the helper only when it
answers; bash's own lines about one that doesn't never reach the caller. Should the helper then end 126 or 127 and no longer answer
the check, it is one that can't be run after all, and says the second line:
the helper passes those two statuses on from its installer or a checkout's
package script, so neither alone means it didn't start. It names the app
from `RK_DISPLAY_NAME`, else `RK_TOOL`, else "this app", and runs the app's
`rk_after_update`, when it defines one, before it exits, given the helper's
status or, when none started, `not-started`:

```bash
. "$app_root/lib/update-forward.sh"   # wherever the program installed it
RK_DISPLAY_NAME="Example Tool"
case "${1:-}" in
  update)
    shift
    example_tool_mark="$HOME/.example-tool/installing"     # the app's own mark
    : >"$example_tool_mark"                                # held while the helper runs
    rk_after_update() { rm -f -- "$example_tool_mark"; }   # let go, started or not
    rk_update_forward "$0" "$@" ;;
esac
```

**A program in another language** (Swift, Crystal) runs ReleaseKit's
forwarder too, never one of its own, and copies neither line nor the start
check: the text of the vendored `scripts/update-forward.sh`, embedded in the
program when it is built, as bash's command, so it words, checks and waits
out nothing itself:

```text
/bin/bash -c TEXT releasekit-forward update APP PROGRAM [WORD]...
/bin/bash -c TEXT releasekit-forward doctor [--own-checks ENTRY] APP PROGRAM [WORD]...
```

`APP` is the app's name for its lines (`RK_DISPLAY_NAME`, else `RK_TOOL`),
`PROGRAM` the program's own executable, as the system names it (links are
resolved there), and the `WORD`s every word after its update or doctor.
For the update the program execs bash, never runs it as a child: bash keeps
the program's process and runs the helper as its own child,
`rk_update_forward` and all, so the helper's status and signals are bash's
to wait for. A forwarder in C linked into the program instead would lose the
helper's status wherever the language's runtime reaps children itself, as
Crystal's does. An exec gives up what the program holds that doesn't
survive it (a lock on a file opened close-on-exec), so an app that holds
something around its update holds what survives the exec (a mark on disk,
say) and lets go of it in its step after the update: the exec never returns
to the program, so that step is bash's, an `rk_after_update` the program puts in `TEXT` ahead of
the file's own text (a line of its own, then the file), which bash runs
whether a helper started or not (`not-started`), reading what it
needs from the environment the program gives bash, never from words spliced
into the text. For the doctor it execs bash too, never runs it as a child,
`--own-checks ENTRY` after `doctor`, `ENTRY` a word of the program's own
that runs its own checks (`doctor-own-checks`, say, left out of its help):
bash keeps the program's process and runs the helper with `--doctor` and the
words as its child, waiting out `SIGINT`, `SIGQUIT`, `SIGHUP` and `SIGTERM`
while it runs as for the update, says ReleaseKit's doctor line when there is
no helper and its second when the one there can't be run, and then execs
`PROGRAM ENTRY STATUS`, `STATUS` the helper's (128 + N when a signal N ended
it, 1 after either line). So the helper is the program's child, a signal
sent to the program alone is bash's to wait out, and the program traps
nothing: its own checks start afresh in the same process, each signal at its
default, and exit with `STATUS` when it isn't 0, else 1 when one of their
own is off, else 0, so a Ctrl-C or a `TERM` to the process group still ends
the helper and the doctor exits 128 + N once its own checks have run. They
get no word but `STATUS`: what they need of the doctor's words the program
puts in the environment it gives bash, which the exec keeps. A program with
no checks of its own leaves out `--own-checks ENTRY`, and bash exits with
the helper's status. With `--json` among the doctor's words, bash runs
`PROGRAM ENTRY STATUS` as its child instead, to print both parts as JSON
("The doctor as JSON"). Sourced, the file runs nothing; run any other way, it
exits 2 with its usage.

Should `/bin/bash` itself not start, the exec for the update or the doctor
failing, no line of bash's can be said, so the program says
the kit's line for that, word for word, on stderr, and exits 1, running
nothing and never saying the system's words for why, for its update and its
doctor alike:

```text
Error: /bin/bash can't be started, so this copy of APP can't update itself or check its install.
```

It offers no remedy: installing the app again doesn't mend the system's own
shell. `make forwarder-test` can't hold a program to it, as `/bin/bash`
always starts where the test runs. The words are data, so a program never
types them: the vendored `scripts/update-forward-no-bash.txt` is that line
as a printf format, one line ending in its newline, its one `%s` the app's
name, which the program embeds when it is built and says as it is, once for
the update's failed exec and once for the doctor's.

- **Crystal** does all of it with the vendored `scripts/update-forward.cr` ("A
  Crystal program", below).
- **Swift** does all of it with the library `ReleaseForward` ("A Swift
  program", below), which has no step after the update.
- **Any other language** embeds the two files when it is built, and takes
  `doctor-own-checks STATUS`, its own word, before it reads any other. Right
  before the exec it writes out what it has printed and still buffers, which an
  exec drops, gives the thread an empty signal mask, and sets back to its
  default each signal it or its runtime changed. A runtime may ignore `SIGPIPE`
  as it starts, as Crystal's does, and bash can't set that back for the helper:
  a signal ignored as a non-interactive shell starts stays ignored, `trap -
  PIPE` in `TEXT` changing nothing (OBSERVED, macOS's bash 3.2), so the
  forwarder test's checks 2 and 6 fail. An exec keeps the calling
  thread's signal mask and every ignored signal, so a program that execs from
  a thread with signals blocked, as a runtime's threads may be, hands bash,
  and through it the helper, a mask under which a `TERM` the helper sends
  itself, or its process group gets, never ends it: the forwarder test's
  check 4 fails. An exec that fails leaves the program running, which puts
  back what it changed.

The program finds nothing on `PATH` for it. Every app, bash included, holds
its built program to all of the above, each line word for word, with
`make forwarder-test` ("The forwarder test").

**The app's `doctor`, when it has one, forwards the same way.** It hands to
`releasekit-update --doctor` beside its own executable first, through
ReleaseKit's forwarder, as a child, with only the words ReleaseKit's check
takes (`--apps-dir DIR` when the app sets `RK_APPS_DIR`), and waits it out
as the update does: `SIGINT`, `SIGQUIT`, `SIGHUP` and `SIGTERM` are waited
out while the helper runs, the helper getting their defaults, and one sent
to the doctor alone, a lone `TERM` included, never reaches the helper, which
runs on to its end. Only then does it add its own checks, and it exits:

- with the helper's status when that isn't 0: 1 when a check of the kit's is
  off, 128 + N when a signal N ended it, and 1 when it says one of the two
  lines below, so a Ctrl-C to the doctor's process group still exits 130
  once its own checks have run;
- else 1 when one of its own checks is off;
- else 0.

With no helper beside it, it says ReleaseKit's doctor line on stderr, word
for word, and words none of its own for it:

```text
Error: there's no releasekit-update in FOLDER, so this copy of APP can't check its install; run the installed copy's doctor, or install APP again.
```

With one there that can't be run (not executable, not a program, or one that
doesn't answer `--start-check`, as the update asks it), its second, in the
same way:

```text
Error: FOLDER/releasekit-update is there but can't be run, so this copy of APP can't check its install; install APP again.
```

A bash program calls `rk_doctor_forward_all "$0" OWN_CHECKS [WORD]...` from
the same `update-forward.sh`, `OWN_CHECKS` its function that prints its own
checks in the line form (below) and returns other than 0 when one is off, or
`""` with none. It runs the helper with `--doctor` and the words, waiting out
the four signals as `rk_update_forward` does and giving them back as the
caller had them once the helper has ended, says the lines, runs `OWN_CHECKS`
and exits as above, never returning:

```bash
case "${1:-}" in
  update) shift; rk_update_forward "$0" "$@" ;;
  doctor) shift; rk_doctor_forward_all "$0" example_tool_own_checks "$@" ;;
esac
```

A program in another language execs ReleaseKit's forwarder for it,
`/bin/bash -c TEXT releasekit-forward doctor --own-checks ENTRY APP PROGRAM
[WORD]...`, and traps nothing ("A program in another language", above): bash
keeps the program's process, so a signal sent to the program alone is bash's
to wait out, and once the helper has ended it execs `PROGRAM ENTRY STATUS`,
the program's own checks, given the helper's status. One that ran bash as a
child instead would have to wait the signals out itself, as no shell it
starts can for it, and the helper would be bash's child, not the program's,
which check 6 fails. `make forwarder-test` holds the
doctor to all of this when the app adds `--doctor` to
`RK_FORWARDER_TEST_ARGS` (or `--doctor-command`, for a doctor that is a
flag): check 4's lone `SIGINT` and `SIGTERM`, and checks 6 to 8 and 10.

**The line form** is how every check is printed, the helper's and the app's
own: a level at the start of the line, `ok`, `info`, `warn` or `off`, then
spaces, then the text. Only `off` makes a doctor exit other than 0. A line
that starts with no level carries on the check before it, and a blank line,
or the helper's closing count ("All N checks are ok."), is no check. An app
prints nothing else on stdout ahead of its first check, and at least one
check.

**Two ways reach ReleaseKit's doctor, in every app.** The app's `doctor`
runs the helper with `--doctor` and then its own checks, as above. Its
`update` passes the words after it to the helper as they are, so
`APP update --doctor [--apps-dir DIR]` runs the same check alone, without the
app's own: `releasekit-update` takes `--doctor` as its first word as the
doctor, and anything else as the update's own words. An app with no `doctor`
of its own reaches the check that way; one with a `doctor` documents it, and
its doctor passes `--apps-dir` itself where `update --doctor` needs it given.
Every route to the doctor says the doctor's lines: with `--doctor` first,
the update says the doctor's line when there is no helper, and the doctor's
second when the one there can't be run, never the update's, exiting 1 as
it does for those. `rk_update_forward` and ReleaseKit's forwarder run as
`releasekit-forward update` do it themselves, so no app words any of the
four.
`make forwarder-test` holds the update to passing `--doctor` through (its
check 2) and to the doctor's lines for it (check 5), and with `--doctor`,
the doctor to waiting out a lone signal (check 4), to running it (checks
6 to 8) and to its JSON (check 10).

### A Swift program

Its `update` and `doctor` are the library `ReleaseForward`'s, which holds the
forwarder's text and depends on nothing. The program's package takes it from
the vendored copy, by the path from its `Package.swift`, so nothing is fetched
for it and no lock file names it. Its `platforms` name macOS 14 or later:

```swift
dependencies: [.package(path: "../vendor/ReleaseKit")],
targets: [
    .executableTarget(name: "example-tool",
                      dependencies: [.product(name: "ReleaseForward", package: "ReleaseKit")]),
]
```

The program makes one `Forwarder`, with the name ReleaseKit's lines give the
app and the doctor's own checks:

```swift
import Foundation
import ReleaseForward

let forwarder = Forwarder(app: "Example Tool") {
    [.ok("the config: 3 folders"), .warn("the cache is large")]
}
if let status = forwarder.ownChecks() { exit(status) }

let words = Array(CommandLine.arguments.dropFirst(2))
switch CommandLine.arguments.dropFirst().first {
case "update": exit(forwarder.update(words))
case "doctor": exit(forwarder.doctor(words))
default: print("usage: example-tool update|doctor [--json]")
}
```

- **`ownChecks()` comes first,** before the program reads its arguments: it is
  nil but for the word bash comes back with once ReleaseKit's checks are done.
  Then it prints the app's own and returns the status to exit with. Each check
  is `.ok`, `.info`, `.warn` or `.off`, and is printed on one line. Left out,
  the doctor ends as a command the program doesn't know, and `make
  forwarder-test` fails at check 4.
- **An app with no checks of its own** leaves out the closure and the
  `ownChecks()` line: `Forwarder(app: "Example Tool")`. A closure that returns
  an empty list is not the same: the doctor prints `off  Example Tool's own
  checks printed no checks` and exits 1, or with the helper's status when that
  isn't 0.
- **`update` and `doctor` return only when bash can't be started,** with 1,
  its line said. Each works from any thread. A program that ignores a signal
  other than `SIGPIPE` sets it back to `SIG_DFL` first: the library can't tell
  its doing from that of whatever started it.

`make forwarder-test` holds the built program to all of it but a bash that
can't be started, which ReleaseKit's own specs hold the library to, so the app
keeps no test of the forwarding.

### A Crystal program

Its `update` and `doctor` are the vendored `scripts/update-forward.cr`'s, which
takes in the forwarder's text as it is compiled, depends on Crystal's own
library alone, and runs nothing as it is required. It does what the library does
for a Swift program, in the same order, and ReleaseKit's specs hold the two to
the same cases. The program requires it by
the path from the source file, and makes one `ReleaseKit::Forwarder`, with the
name ReleaseKit's lines give the app and the doctor's own checks:

```crystal
require "../vendor/ReleaseKit/scripts/update-forward"

FORWARDER = ReleaseKit::Forwarder.new("Example Tool", -> {
  [ReleaseKit::DoctorCheck.new(:ok, "the config: 3 folders"),
   ReleaseKit::DoctorCheck.new(:warn, "the cache is large")]
})

if status = FORWARDER.own_checks(ARGV)
  exit status
end

case ARGV.first?
when "update" then exit FORWARDER.update(ARGV[1..])
when "doctor" then exit FORWARDER.doctor(ARGV[1..])
else               puts "usage: example-tool update|doctor [--json]"
end
```

- **`own_checks` comes first,** before the program reads its arguments: it is
  nil but for the word bash comes back with once ReleaseKit's checks are done,
  `doctor-own-checks`. Then it prints the app's own and returns the status to
  exit with. Each check is `:ok`, `:info`, `:warn` or `:off`, and is printed on
  one line. Left out, the doctor ends as a command the program doesn't know, and
  `make forwarder-test` fails at check 4. Given an `IO` after the arguments, it
  prints there, for the app's own specs.
- **An app with no checks of its own** leaves them out, and the `own_checks`
  lines: `ReleaseKit::Forwarder.new("Example Tool")`. Checks that return an
  empty list are not the same: the doctor prints `off  Example Tool's own
  checks printed no checks` and exits 1, or with the helper's status when that
  isn't 0.
- **`ReleaseKit.tilde(text)`** is the text with `~` for the home folder, as
  ReleaseKit's own checks print it, for a check that holds a path.
- **`update` and `doctor` return only when bash can't be started,** with 1,
  its line said, the signals as they were. A program that ignores a signal other
  than `SIGPIPE` sets it back with `reset` first.
- **A step of the app's own after the update** is bash, given as `after`: the
  body of an `rk_after_update` ("Hooks"), so `$1` is the helper's status, or
  `not-started`. The program on disk may be another version by then. It reads
  what it needs from the environment, which the program sets first, never from
  words spliced into it. bash reads it with the forwarder's text, so one it
  can't parse stops the update itself, and `make forwarder-test` fails at check
  1:

  ```crystal
  File.write(mark, "")
  ENV["EXAMPLE_TOOL_MARK"] = mark
  status = FORWARDER.update(ARGV[1..], after: %q(rm -f -- "$EXAMPLE_TOOL_MARK"))
  File.delete?(mark) # bash couldn't be started, so its step never ran
  exit status
  ```

`make forwarder-test` holds the built program to all of it but a bash that
can't be started, which ReleaseKit's own spec holds the file to, so the app
keeps no test of the forwarding.

### The doctor as JSON

`APP doctor --json` prints the same checks as one JSON object, and exits with
the same status, or 1 for a 0 when a part's checks never arrived (`"checked":
false`, below). ReleaseKit's forwarder makes it from what the plain doctor
prints, so the app only passes the word on, in any place among the others,
and names it in its help; the forwarder keeps `--json` for itself and gives
the helper the rest. `APP update --doctor --json` gives the install's part
alone.

```json
{"schema": 1, "app": "Example", "ok": false, "checks": [
  {"part": "install", "level": "ok", "detail": "the install record: ~/.example-tool/installed-manifest.json, 1.2.3 (0123456789ab)"},
  {"part": "app", "level": "off", "detail": "the config is invalid: it names no folder"}]}
```

- **`app`** is the app's name, and **`ok`** is true exactly when the exit
  status is 0.
- **Each check** has its `part`, `install` for ReleaseKit's or `app` for the
  app's own; its `level`; and its `detail`, the text as printed, a line that
  carries it on after a line break.
- **`"checked": false`**, left out of every other check, marks an `off` check
  the forwarder adds for what it couldn't learn: no helper beside the program
  or one that can't be run, in the words of the lines above; a part ended by a
  signal, one that couldn't be started, one that exited other than 0 with no
  `off` line, one that printed no checks, or a first line not in the line
  form. `ok` is never true beside one. For the last two that takes an exit
  status of 1 where the plain doctor, which doesn't read what a part prints,
  exits 0. An empty list from a Swift or Crystal app's own checks isn't one of
  these: its program prints an `off` check for it, in those words, so the plain
  doctor exits 1 too and the check has no `"checked"`.

stdout holds the object alone, whole after a Ctrl-C too: the four signals are
waited out until it is printed, while the app's own checks run as well. What
the checks say on stderr stays there. A word the helper doesn't take is
refused as it is without `--json`, exit 2, with no JSON.

### `releasekit-update --doctor`

ReleaseKit's install check, the same in every app. An app's own doctor runs
it first, as above, and adds only checks of its own, never its own of what
this one checks; `APP update --doctor` runs it alone, through the update's
forwarder ("Two ways reach ReleaseKit's doctor", above). It runs on demand
only: no app runs it after an install, whose own checks cover that moment
("The installer"):

```bash
~/.example-tool/bin/releasekit-update --doctor [--apps-dir DIR] [--certificate-sha1 SHA1]
```

| Word | What it is |
|---|---|
| `--apps-dir DIR` | where the app's bundles install, `RK_APPS_DIR`; `~/Applications` when not given |
| `--certificate-sha1 SHA1` | a certificate to hold each signer to in place of the install record's pin; no app passes it in its doctor |

It reads the install record beside its bin folder and prints one line a
finding, `ok   …` or `off  …` with what to do, then "All N checks are ok."
or "M of N checks are off.". A path in the home folder is printed with `~` in
its place, so the output can be pasted into an issue without the account's
name:

```text
ok   the install record: ~/.example-tool/installed-manifest.json, 1.2.3 (0123456789ab)
ok   Launch Services: Example.app is registered at ~/Applications/Example.app
```

Only what is printed is shortened. The app's own `RK_UPDATE_COMMAND` is
printed as the app gives it, since a shell expands no `~` in quotes, and the
update's own lines keep each path in full.

What the app's `update` puts back (a file gone, one that can't be run,
something else in its place, a record without its version or commit: "The
installer") ends "install the app again". A record that isn't there, can't be
read, or lacks its version or commit and gives the app's `update` no settings
ends "install the app again with its install.sh, as its update needs that
record". One sound but for its `update` settings, which a plain `install.sh`
calls up to date, is off in the words the update refuses with:

```text
off  the install record at ~/.example-tool/installed-manifest.json holds update settings releasekit-update can't read: its command is not text; install the app again with its install.sh --force, as its update needs that record
```

No update can start on it, so every other line that would say to install
again ends that way too.
What an `update` of the same release doesn't look at, and so calls up to date,
names the command that does mend it, with the app's own `RK_UPDATE_COMMAND`:
changed bytes, a signature that doesn't verify, a bundle with another stamp or
identifier or no `Info.plist` to read, a pin or a privacy grant in the record
the doctor can't read.

```text
off  bin/example-tool: changed since it was installed (its SHA-256 isn't the record's); run example-tool update --force to install the app again (example-tool update --local in the checkout, if it was installed from one)
```

`--force` installs the latest release, whichever one was there. Over a build
from a checkout that is a different build, so the line names `--local` too: the
record of a clean checkout's signed build is the same as a release's. One with
uncommitted changes or an ad hoc signature can only be a checkout's, and its
line names that command alone:

```text
off  bin/example-tool: changed since it was installed (its SHA-256 isn't the record's); run example-tool update --local in the checkout it was installed from to install the app again
```

The record of a release that ships no `releasekit-update` holds no `update`
settings, which is not off, and gives no command to name, so its lines end
"install the app again". One that lists the helper has lost them: that is off,
"holds no update settings, though its release ships releasekit-update". The
findings, in order:

1. **The record:** its path, version and commit. With none there, or one that
   can't be read or ReleaseKit didn't write, that is the only line. Its
   `update` settings get a line only when the update can't read them.
2. **Each binary:** a file itself, not a link, a folder or a pipe, that can
   be run, and its SHA-256 the record's.
3. **Each binary's `--version`** against the record's `binary_versions`.
4. **Each bundle's stamp** (`CFBundleShortVersionString`, `CFBundleVersion`,
   `RKBuildCommit`) and identifier against the record; a bundle not
   installed is off, and nothing more is asked of it.
5. **Each signature** (`codesign --verify --strict`, `--deep` for a
   bundle), and its signer against the record's `certificate_sha1`, the pin
   `bin/package` recorded when it signed with the release identity. An ad
   hoc install records none, so each signer is shown and held to no pin. A
   record of a build signed with the release identity that holds no pin, as
   a release built on ReleaseKit 0.4 left one, leaves the pin unknown: each
   signer is off, saying so plainly, never ok, until the app is updated to a
   release that records it (or `--certificate-sha1` gives one).
6. **Each privacy grant** the record's `privacy_grants` names, for each
   bundle, against the privacy log, read once for them all, as the installer
   reads it ("A privacy grant the app holds"), counting only a failure newer
   than this install (the record's time): stale is off, saying how to renew
   it, and a log that can't be read is off.
   Run from an install's own hook (`RK_INSTALL_OWNS_PRIVACY=true`), it
   leaves the grants to the install, which says a stale one itself, and
   reads no log.
7. **Launch Services,** for each bundle (`lsregister -dump`): off when no
   registered entry is its installed path, and then nothing more, since
   Launch Services is the user's, not `HOME`'s, and the copies it knows
   aren't this install's to judge (an install in a sandboxed `HOME` is never
   registered at its path). Otherwise each copy an Xcode build left with its
   identifier, under `DerivedData` or a `Build/Products` folder, is
   unregistered (`lsregister -u`), each said in an `ok` line of its own (one
   gone from disk that `lsregister -u` won't take off the list is `ok` too,
   saying so, since it can't open in its place, so it never reads as off run
   after run); and any other copy with its identifier, which can open in its
   place, is off. When the record says the installer registers no bundle
   (`"launch_services": false`, `RK_LAUNCH_SERVICES`), the bundle's own
   registration gets no line, there or not. The copies are still looked for
   where it is registered, as macOS registers an app itself once it is
   opened. A record without the field, from an older `bin/package`, holds each
   bundle to being registered. An app that must never be registered checks
   that in its own doctor.

It exits 0 when all are ok, 1 when one is off, and 2 for words it doesn't
take, with its usage. It changes nothing but those Xcode builds'
registrations, and never touches a privacy grant.

## The gate

`bin/kit-check` from the repository root runs everything: `swift test`, its
tests held to 300 s (`MAINTAINING.md`, "Running the checks"). That is the specs,
the optimizer sweep (`ast-grep` over every Swift file with the rules in
`Lint/rules/`), `shellcheck` over every script, the script specs under
`test/` (every one that could reach a keychain runs in a sandboxed `HOME`, and fails if
this machine's keychain search list changed; some hold an app on the
last minor's settings to that minor's output, byte for byte), the installer
self-test against both stand-ins (`fixtures/example-tool` and
`test/sample-app`), and the boundary (`bin/check-disclosure`, which refuses any app's or person's name,
read from a private list; without one, `bin/kit-check RK_NO_PRIVATE_LIST=1`).
It needs `ast-grep`, `crystal`, `shellcheck` and `xcodegen`
(`brew install ast-grep crystal shellcheck xcodegen`),
and fails without any one of them: nothing but `test/forwarder-crystal-spec` compiles
`scripts/update-forward.cr` before an app's own build does, and nothing but
`test/spec-times-crystal-spec` compiles `scripts/spec-times.cr`.

`MAINTAINING.md` covers changing and releasing ReleaseKit.
