# Maintaining ReleaseKit

## The boundary

ReleaseKit names no app, no person and no person's tool, and no device a key
might come from: it talks only to GitHub and the machine's own disk. Every
name an app has comes in as a name, a choice or a hook (below), which lets
any app take it and keeps the repository fit to open. `bin/check-disclosure`
refuses such names, and private details, in every file git doesn't ignore and
in each one's name, and `swift test` runs it. It is the check every app takes
(`README.md`, "Private details") with rules of ReleaseKit's own, and
`RunTests.testReleaseKitsOwnBoundary` holds those rules. No file is left out of it,
itself among them.

**The names are private too,** so they aren't here: they are in a list at
`~/.config/releasekit/private-names.txt`, or the file `RELEASEKIT_PRIVATE_LIST`
names. Each line is a pattern, its case as written (`(?i)` at its start for
any), and a missing or empty list is refused. A line `allowed: TEXT` lets that
very text stand by itself though it holds a name: this repository's URL,
`LICENSE`'s holder, the name and address its commits are made under, and the
file the workspace tool keeps at the root.

**Turn the hooks on once in each checkout:** `git config core.hooksPath
.githooks`. They are the ones every app takes (`README.md`, "Git hooks"), run
from `scripts/git-hook`, with this repository's `releasekit.conf` allowing
commits on `main` and `bin/check-disclosure` as its check for private details.
The commit hooks check what is staged and the message. The push hook checks
every commit going out (its message, people, file names and added lines) and
each branch's and tag's name, since a push can't be taken back.

It refuses private details too: an email address, a network address, a
1Password account host or a vault named in an `op://` reference, a tailnet or
machine under `ts.net`, a home folder under `/Users` or `/home`, a private key
or token.
An example uses a placeholder instead, and only these pass: the word `example`
(or `Example`, `EXAMPLE`) as the whole name, as in `example.1password.com`,
`example.ts.net`, `op://Example/Item` and `/Users/example`; an address at
`example.com`, `example.org` or `example.net`, or under `.test`, `.example`,
`.invalid` or `.localhost`; `127.0.0.1`, `0.0.0.0` and the three ranges kept
for examples, such as `192.0.2.5`; the vault `Vault` (`VAULT`, `vault`); the
folders `/Users/name` and `/Users/Shared`; a form that names nothing, such as
`<vault>`, `<host>.<tailnet>.ts.net` or `$USER`; and, for their shape alone,
`icon@2x.png`, `ui/home/Screen.swift` and what a sandbox's home holds,
`home/.local` and `home/Applications`.

## One way for every app

Every app's packaging, signing, release and install go through the same cores,
the same way. Each way an app differs is one of three things, and nothing
else: a name (an `RK_` variable the app sets: its names, paths and lists), a
choice (a `releasekit.conf` line, one of a few values ReleaseKit knows,
listed in `scripts/settings.sh`), or a hook (an `rk_` function the app
defines). A new difference gets a generic name in one of those, a line in
`README.md`'s "Settings and hooks", and a spec; never a branch of a core that
only one app takes, and never an app's name.

## What an app takes

- **The scripts**, vendored by tag: `bin/vendor APP vX.Y.Z` copies that tag's
  `scripts/`, `test/installer`, `test/forwarder`, `test/saved-env`, `bin/side-by-side`,
  `bin/keychain-list-guard`, `bin/install-test`, `bin/full-check`, `bin/two-stage`,
  `bin/test-limit`, `bin/spec-split`, `bin/clean-env`, `releasekit.mk`,
  `releasekit-xcode.mk`, `Lint/rules`, `Lint/rule-tests`, `Lint/Canary`, `Package.swift` and `Sources/` into
  `APP/vendor/ReleaseKit/`, and the app commits them. Its Makefile includes
  `releasekit.mk`, so its `make releasekit-check` runs
  `vendor/ReleaseKit/bin/check`, its `make install-test` runs
  `vendor/ReleaseKit/bin/install-test`, its `make forwarder-test` runs
  `vendor/ReleaseKit/test/forwarder`, and its `make full-check` runs
  `vendor/ReleaseKit/bin/full-check` (`README.md`, "In every app"). An app with an assembled installer edits `install.app.sh`
  and runs `vendor/ReleaseKit/bin/assemble`; one that keeps its own
  `install.sh` says `installer=own` in its `releasekit.conf`.
- **The git hooks,** which `bin/vendor` writes into `APP/.githooks/`, each
  calling the vendored `scripts/git-hook`, unless `releasekit.conf` says
  `git_hooks=none`.
- **`releasekit-update`**, every app's `update` command, which the app's
  `bin/package` builds from the vendored source (`Package.swift` and
  `Sources/`, `ReleaseUpdate` inside) and ships as a helper. No app keeps an
  `update` of its own or depends on `ReleaseUpdate` itself, whatever its
  program is written in: its `update` only forwards to the helper, through
  ReleaseKit's forwarder and never a copy of it or its lines, as a child,
  exiting with its status. `Package.swift` declares the specs' targets
  only where `Tests/` is, since a vendored copy has none and SwiftPM fails a
  package with a target missing its folder.
- **`releasekit`**, ReleaseKit's own program ("ReleaseKit's own program", below),
  which decides for the vendored scripts and ships in nothing: each machine builds
  it from the vendored source, through `scripts/program.sh`.
- **`ReleaseForward`**, the library a Swift app's program forwards with, by
  the path of its vendored copy (`README.md`, "A Swift program"). It is no part
  of `ReleaseUpdate` and depends on nothing, so no app links the update itself.
- **`scripts/update-forward.cr`**, what a Crystal app's program forwards with,
  brought in from the vendored scripts with `require` (`README.md`, "A Crystal
  program"). It depends on Crystal's own library alone.

Each app moves to a new release on its own schedule, scripts and helper
together, and only when it wants what the release brings.

## ReleaseKit's own program

What a script decides belongs in `Sources/ReleaseTools`, a library, and is asked of
`releasekit`, the one executable over it, a subcommand for each script that asks.
What an app writes stays bash: one bash reads it and hands the program what it says.

- **A function that decides** takes plain values and returns an answer: no file, no
  git, no setting of its own (`CommitRules`, `Search`, `Diff`, `Archive`). One thin
  type for a subcommand reads what those need (`GitHook`, `CheckDisclosure`), from a
  `World`, which holds the settings, the input, git and this machine's names, so a
  test gives it each. What can't be read is a `Refusal`, thrown, never an empty
  answer.
- **To add a subcommand:** a folder in `Sources/ReleaseTools` with its deciding
  functions and its type, a line for it in `Command.all` (`Commands.swift`), and in
  its script `rk_program "" KIT`, then `exec "$rk_program_at" NAME …`. What an app's
  half says goes in the environment through `rk_program_say`, each call a record,
  the last of them `end`, and is read by `ShellHalf`, which takes nothing without
  that last. Nothing private goes in an argument, which any program here can read.
- **The app's settings:** `Choices` is its `releasekit.conf`, `InstallerHalf` what its
  `install.app.sh` sets, read by one bash, and `AppHalf.values` and `list` its own
  script's `RK_` variables, as the script's shell has them at that moment. `Lock`,
  `BuildRecord` and `SourceFile` are the checkout's lock, whose build a product is, and
  who could change a file another app installs.
- **The app's hooks:** an app's own script (`bin/package`, `bin/release`) defines them in
  its one bash, which ends in `rk_app_half WHO KIT COMMAND WORD…`
  (`scripts/app-half.sh`): that shell starts the program and then runs each hook it is
  asked for over a descriptor, to the end. The command is an `AppHalf.command`, and says
  where each hook runs (`AppHalf.Place`): in the shell itself, where what it sets stays,
  or in one of its own, or beside the rest (`start`). The hook has the terminal unless it
  is given files, and its own status comes back. A shell or a hook that ends partway
  throws or is a failure, never an empty answer. Once a hook run in the shell itself has
  failed, only the hooks of a clean-up run.
- **However it ends:** what has to be put right goes in `Ending.shared.add`, which an
  `AppHalf.command` runs at its end, at a throw, and at a Ctrl-C, a `TERM` or a `HUP`,
  whichever of the two the signal reached. Each program started by `Programs.run` is sent
  the signal and waited for first. Nothing else of the command goes on, and the script
  ends by that signal. So a program is started by `Programs.run` alone, which passes on no
  descriptor but those named in `holding`: a lock's, or the 3 that `rk_say` writes to.
- **To add its tests:** a class in `Tests/ReleaseToolsTests` that calls those
  functions in one process, a row a case, with a made-up `World` (`World.made`) or a
  real git in a throwaway repository (`Repo`). Only what a real run alone shows, the
  shell around the program or a git that heeds it, goes in `RunTests`, which builds
  the program once for them all.
- **Run them** with `bin/clean-env swift test --filter ReleaseToolsTests`. A whole
  `swift test` runs them after the pool, as it does `ForwarderTests`.
- **The start** costs no program once it is built: `program.sh` holds each source's
  time to the moment before they were last summed, by bash's own `-nt`, and is
  strict, so a source of the same second is summed again. A change to any file in
  `rk_program_key`'s list makes another program, so a file that the program or its
  build comes to read goes in that list, and in the one beside it that is looked at
  for a newer one.

## Running the checks

Run the whole check as `bin/kit-check`: `swift build --build-tests`, then
`swift test --skip-build`, under `bin/two-stage`, so the tests have 300 s and
the run ends in its `full check:` lines, the slowest jobs among them. When the
tests fail, their log is shown, whole up to 200 lines and past that its FAIL
and error: lines and its end, the whole of it at the path the run says. The
command is the kit's alone: `bin/vendor` gives an app none of it.

Each swift runs behind `bin/clean-env`, since SwiftPM saves the environment it
is given in `.build` (`README.md`, "What a build is given"), so run any other
`swift build` or `swift test` here the same way. A setting for the specs goes
after the script, `bin/kit-check NAME=VALUE` or `bin/clean-env NAME=VALUE swift
test`, since clean-env leaves out one set before it.

`swift test` runs every script spec side by side, one job per script through
`xargs -P`, and shows a failing script's whole log. It finds the specs by the
name `test/*-spec`, so a new one needs no line in `Tests/`. A job is started by
`xargs`, never a bare `&`, which leaves it ignoring SIGINT, so a spec's signal
cases would fail every time.

- **How many at once:** the specs run `RKT_SPEC_JOBS` at once (a pool: `xargs
  -P`, the next job starting as one ends), by default as many as the cores
  (`sysctl -n hw.ncpu`). A spec's own parts, jobs and cases run at most
  `RKT_PART_JOBS` at once (a spec run alone uses the cores), by default an eighth
  of the cores, two at least, so a pool of specs in parts runs more than the
  cores. MEASURED (one 16-core host, 69 of the spec jobs, 2 parts each): 16 at
  once took 259 s and 429 s where 8 took 397 s and 693 s, in two back-to-back
  pairs, the 8-place run under the heavier load both times; 24, run once, took
  245 s, next to nothing under the 259. The jobs mostly wait rather than compute,
  0.95 to 2.7 cores busy on average, though their added-up time grew at 16, and
  the machine's load moved a run's time as much as the places did. The run prints
  the pool's size before it starts. Both are read from the environment of `swift
  test`, and `swift test` hands `RKT_PART_JOBS` to every spec it starts.
- **Beside the specs:** what would otherwise run in turn with the pool, or take
  every core beside it, is jobs of it too. In a run of every test, each other
  XCTest class of the bundle is a job, `xctest` loading the built bundle again,
  and the main run skips it. Such a class is a `BesideThePoolTestCase`, its
  `setUpWithError` calls `super`'s first, and one with no passing test fails the
  run by name. Under `--filter` or `--skip`, XCTest runs the classes itself.
  `ForwarderTests`, in a bundle of its own, runs after. Each batch of
  `shellcheck`'s scripts is a job whenever `testShellcheckPassesEveryScript`,
  which reads what they found, is asked for; asked for without the pool, it runs
  `shellcheck` itself. What every spec shares is made before the pool, its three
  parts side by side.
- **Slowest first:** the specs start in the order of `slowOrder` in
  `Tests/ReleaseUpdateTests/ScriptsTests.swift`: every job that took 25 s
  or more in a whole run, the longest first, the rest after them by name, so a
  long job never starts last. A new spec that is slow goes in the list at the
  place its time earns. A spec that is slow in a part of its own starts that
  part first (`rkt_halves`' slow job). To refresh the list, take the per-job
  lines a whole `bin/clean-env swift test` prints after "ScriptsTests: N jobs"
  (`ok  56 s test/installer-selftest`; `bin/kit-check` names only the slowest),
  keep the `test/` and `bin/` jobs of 25 s or more, in the order
  printed (the longest first), and replace `slowOrder` with them. Nothing is
  kept between runs, so the order is the same on every machine.

- **One spec alone:** `bash test/sign-key-spec`, or through the gate with
  `bin/clean-env RKT_ONLY_SPEC=sign-key-spec swift test --filter
  ScriptsTests/testEveryScriptSpecAndCheckRunsSideBySide`; several side by
  side, comma-separated (`RKT_ONLY_SPEC=sign-key-spec,vendor-own-spec`).
- **No setting from the shell:** each spec starts by unsetting every `RK_`
  variable it was handed (`rkt_clear_settings`, in `test/lib/helpers.sh`),
  but the harness's own markers, `RK_SANDBOX` and `RK_REAL_HOME`: the cores
  read each as an app's setting, and a profile or a gate may export one, such
  as `RK_KEY_SOURCE_PATH`, which would load an installed key source into a
  case's signing. A case sets what it needs itself. The two that point at
  another app's installed files, `RK_KEY_SOURCE_PATH` and
  `RK_APPROVAL_SOURCE_PATH`, are listed once, in `scripts/sandbox-home.sh`
  (`rk_sandbox_machine_settings`), whose `rk_sandbox_home` unsets them for an
  app's own tests and which `rkt_clear_settings` clears first, so the two
  can't part; the sandbox leaves every other `RK_` name, an app's own
  settings. `test/spec-environment-spec` holds the specs, and an app's test
  in the vendored sandbox, to it.
- **A spec's git** is Xcode's own, linked ahead of `/usr/bin`'s, which is a shim
  that starts it, so a call is one start (`rkt_git_link`). It reads no config
  that may name the keychain's helper: Xcode's own does, so `helpers.sh` sets
  `GIT_CONFIG_NOSYSTEM=1`, and an account's may, so `GIT_CONFIG_GLOBAL` is
  `/dev/null` until `HOME` is the spec's (`rkt_sandbox_home`). A run started by
  `env -i`, `clean-env` or `exec -c` loses both, so wherever one can start a git
  the first is named again, and the second too where `HOME` is still the
  account's. Only specs are set up so: no shipped script, make file or app
  setting is.
- **A quick check, never a release:** `bin/kit-check RKT_QUICK=1` skips the specs
  that passed on unchanged inputs (records under `.build/rkt-quick/`), says how
  many it skipped and that it is not a whole run; only the spec runner reads it,
  and a release (`bin/release`, `bin/package`, the app's gate) never sets or uses it.
  It refuses, failing with one line, when `RK_GATE_*`, `RK_RELEASE_RUN` or
  `RK_INSTALL_TEST[_RUN]` is set, or HEAD is tagged `vX.Y.Z` or is the README
  commit for a version not yet tagged; the `bin/kit-check` before that commit is
  yours to run plain. Beside `RKT_ANSWERS_AGAIN` (below) it refuses too: it would
  skip the specs that is for.
- **Inside a spec,** each `test/forwarder-*-spec` runs its cases side by side
  the same way, each in a sandbox of its own.
- **A spec in parts:** the package specs are twenty files, the release
  specs twenty-five, the signing spec three, the compat spec five, the forwarder
  spec three (and `test/forwarder-swift-spec` and `test/forwarder-crystal-spec`,
  which each build an app with `ReleaseForward` or `update-forward.cr` from a
  vendored copy, and run the same cases over it), the vendor spec three and the
  install-core spec nine,
  `test/package-*-spec`, `test/release-core-*-spec`,
  `test/sign-{key,keychain,settings}-spec`, `test/compat-*-spec`,
  `test/forwarder-{compiled,bash,fails}-spec`,
  `test/vendor-{assembled,update,own}-spec` and
  `test/install-core-{closing,paths,harness,helper,reads,record,repair,keeps,stopped}-spec`, so they run side by side. Each has
  a scratch folder and a sandboxed `HOME` of its own (a package, release or
  compat part a sample app too), and shares its setup through
  `test/lib/package-setup.sh` (the gates' parts also
  `test/lib/package-gates-setup.sh`, the jobs' parts
  `test/lib/package-jobs-setup.sh` instead; a package part whose cases aren't
  about gates sets `rkt_default_gates=""` before the setup, so its packagings
  run without the sample's syntax gate, and the gates' parts keep it),
  `test/lib/release-core-setup.sh`,
  `test/lib/sign-setup.sh`, `test/lib/compat-setup.sh`,
  `test/lib/forwarder-setup.sh`, `test/lib/vendor-setup.sh` or
  `test/lib/install-core-setup.sh`; a case goes in
  the part whose subject it is, with nothing of an earlier case's left for it
  to find.
- **One bash:** a spec's cases run once, under the bash that really runs what
  they test. That is the latest, the spec's own (the one `env` finds), but
  `/bin/bash` for the installer (`test/install-core-*`), `test/ended-spec`, the
  update text (`test/update-forward-spec`, and the other-language forms in
  `test/doctor-json-spec`), `bin/clean-env` (`test/clean-env-spec`) and
  `test/git-credentials-spec`. The vendor specs still run there too, as does
  the vendoring a forwarder spec starts with, since their forks need it. A
  spec with a slow part of its own runs it as a job beside the rest
  (`rkt_halves`, in `test/lib/halves.sh`).
- **What a spec's time goes on is starting programs,** not work: MEASURED (macOS
  26.6, busy, with endpoint security), a program that has run before takes
  about 45 ms to start and 2 ms of the processor, one never run before, a
  stand-in just written among them, 230 ms, and a fork or a function under 1 ms.
  The system starts each file one at a time for everyone, so more specs side
  by side buy back only part of it. So a case counts its starts, not its seconds.
- **A script run with its tools as functions:** `test/lib/in-shell.sh` runs a
  script under test, a bash of its own still, with `mv`, `cp`, `cmp`, `sed` and
  the like as functions that start nothing, so a whole install starts about five
  programs and not about fifty. `test/in-shell-spec` holds each form it answers to the real
  tool, and a form it doesn't know starts the real one. A case whose subject is a
  real tool (`codesign`'s own verdict, `tar` on a real archive's flags) runs it, and
  each script keeps one case at least that runs it with every real tool. For the
  installer that is `test/install-core-harness-spec`, which holds one real install to
  the same one with functions, word for word and file for file:
  `test/lib/install-in-shell.sh`, the other install specs' setup, rests on it. For
  `test/installer` it is the `sample` part of `test/installer-selftest`, run as an
  app runs it.
- **A package made so:** `test/lib/package-in-shell.sh` runs the sample app's
  whole `bin/package` that way, its jobs still processes side by side, with git,
  codesign, `lipo`, `otool` and the rest answering for a stand-in program: two
  starts, not about a hundred. A case about what `bin/package` reads and decides
  is one of those. What a real tool says is the real packages' to prove, those of
  `package-artifacts-system-spec`, `package-build-paths-spec`,
  `package-artifacts-bundle-spec` and `compat-package-spec`, so a stand-in's
  answer that changes is held to one of them.
- **What a package settles before it builds:** `test/lib/package-decides.sh` reads
  `package-core.sh` in a fork of the spec and stops it where the gates and the build
  would start, so it starts nothing. Which words it refuses, which gates a record
  spares and how it would sign are such cases, and whole packages are kept for what
  only they show.
- **What make tells a gate:** `test/lib/gate-app.sh` is a small app with the shared
  make file, its scripts links to the kit's, nothing vendored or compiled.
  `test/full-check-spec` shows each kind of thing make passes on with one real make
  there, and asks the scripts' own functions for every other spelling, as `GateMakeTests`
  and `GateTests` do for a gate's record. So a new option or setting needs a line, not a make.
- **A program a spec stopped partway would leave running** is started by
  `rkt_run_held`, and the spec's EXIT trap runs `rkt_stop_held` first, which ends
  all of it: a wait in it may be ten minutes long.
- **A release run on the answers of the one before:** `test/lib/answers.sh` runs a
  release or a package in a bash of its own, and gives it what each program it asks
  (`git`, `codesign`, `make`, `otool`, the check for private details) answered when it
  was asked the same about the same files, the files it wrote and its log lines with
  it. A form is answered only when everything it reads is known to be in the answer's
  key, and every other form starts its program. The forms are one list, at the top of
  `test/fixtures/in-shell/answers.pl`, each with what it reads, and `test/answers-spec`
  holds each to the real program, with a row for each thing it reads. A form in that list
  that reads anything more isn't slower, it is wrong: it is given an old answer, and a
  run of one spec never says so. So add one only with its rows, and only where it saves
  many starts. A signing is never answered: it writes into the very thing it reads.
  A key names two things by what they are and not by which one, or no answer would be
  given twice: the package that asks (`RK_PACKAGE_RUN`), unless what is run says that
  name, and an agent's check in front of `rm`, which is one with the system's. An answer
  that says which package asked is never kept.
- **A whole run takes only the quick rows of `test/answers-spec`:** comparing every form
  and row with the real programs takes longer than the check it is in may, so `swift test`
  runs a few quick rows and one part quick enough for it (only the filters' rows, so far),
  and says how many rows and which parts it left out. The other parts (the forms, four
  groups of rows, the asking again, the dry run) run only by hand. All of it is
  `bin/clean-env bash test/answers-spec`: run that after any change to the spec,
  `answers.pl` or `test/lib/answers.sh`, before a review of one, and before the kit is
  tagged or taken into an app. `bin/clean-env RKT_ANSWERS_AGAIN=1 swift test`, which
  has no clock, runs all of it too, and
  `bin/clean-env RKT_ANSWERS_PART=scripts bash test/answers-spec` one part.
- **Each kept answer asked again:** `RKT_ANSWERS_AGAIN=1` has the release specs start
  the real program behind every answer they are given, and fail on any difference, or on
  a file it wrote that its form doesn't name, by the program and its words. Nothing else
  finds a form that reads more than it says. A whole `bin/clean-env swift test` does it
  for one of the specs that set `rkt_ready=1`, picked by the tree's own name and said as
  the run starts, so each has its turn as the tree changes: run that after a change to a
  kept answer, before a tag and before an app takes the kit. Under `bin/kit-check` no
  spec asks again, and the run says so: one would double its longest job, and the tag
  step asks them all. A picked spec that fails has to be run by name after its fix (as
  below), since the changed tree may pick another. Run it for them all
  after any change to `answers.pl`, `test/lib/answers.sh`, a script a release runs
  (`scripts/`, `releasekit.mk`) or a case of a spec that sets `rkt_ready=1`, since what a
  case changes may be what no key holds, and before every tag (below):
  `bin/clean-env RKT_ANSWERS_AGAIN=1 RKT_ONLY_SPEC=release-core-refusals-spec,… swift
  test --filter ScriptsTests/testEveryScriptSpecAndCheckRunsSideBySide`, with
  `compat-release-spec` and each spec that sets `rkt_ready=1`, or the whole
  `bin/clean-env RKT_ANSWERS_AGAIN=1 swift test`, since the other specs pass over
  it. Never through `bin/kit-check`, which refuses it: some specs take longer asked
  again than its clock allows the whole run. All of `test/answers-spec` has to pass
  first.
- **The release specs' ready app:** a spec that sets `rkt_ready=1` before
  `test/lib/release-core-setup.sh` begins with a dry run already made, its archive, its
  gate's record and its answers, made once for the whole tree
  (`test/lib/release-ready-make.sh`, which `swift test` starts before the specs) and
  kept a day. It isn't kept when a file was edited as it was made, or under a name set by
  hand in `RKT_SNAPSHOT_KEY`, which would go on testing the old tree. Its one gate is `check`, trusted by that record: a case that says no check
  ran sets `RKT_RELEASE_GATES="check spec-check"`, or it would pass whatever happened.
  `test/release-core-release-spec` makes a whole release with every program real, every
  run, and has to stay so, since the rest lean on what real programs said. Only there
  would a program show that took the script's own input: one that is answered has none.
- **A signing run in a fork of the spec:** `test/lib/in-fork.sh` sources `sign.sh` in
  a fork made like a new shell, with the stand-in `op`, `security` and `codesign` as
  functions made from the same text as the programs (`rkt_fakes`), so it starts at
  most one program. It never runs this machine's own `op` or `security`, by name
  whatever PATH holds or by its usual full path, and its `codesign` only ad hoc:
  one it would have run is refused, and fails the spec unless the case is a
  `rkt_fork_refusing`. `test/in-fork-spec` holds its tools, and the stand-ins' words where no
  key is needed, to the real ones. A signal to a process group, and what a bash hands
  on in its environment, need a bash started anew, so those cases keep one, held
  to the same refusals by `test/lib/own-process.sh`.- **The spec splitter run so:** `test/lib/spec-split-setup.sh` runs `bin/spec-split` in
  a fork too, with crystal, make and the spec program as functions, and in a bash of its
  own for a signal, the lock and one process. `test/spec-split-spec` holds that to one
  run with every tool real, word for word. A new half or option of the splitter's is
  tried in the fork first (`split`), and in the whole run where a real program decides.
- **A vendoring in a fork of the spec:** `test/lib/vendor-in-fork.sh` runs
  `bin/vendor`, and the `bin/check` and `bin/assemble` it writes, the same way, each
  script they start in a fork as new again, so a vendoring starts nothing where it
  started about 130 programs. What git says of the kit is asked once. It needs
  `/bin/bash`; the newer bash runs these scripts where they are programs.
  `test/vendor-assembled-spec` holds a copy made so, file for file, to the sample app
  the specs keep (`rkt_sample_app`), which `bin/vendor` makes of this very tree as a
  program with every real tool.
- **`test/forwarder --only-check N`** runs checks N to 10 and skips those before
  N. It is an aid to the kit's own spec, whose planted failures are each aimed
  at one check and needn't pay for the ones before it; an app's own test never
  passes it, and without it every check runs.

## Testing a change in an app before releasing

- **Scripts:** commit the change on a branch here, tag it locally with a
  throwaway tag (`v0.0.0`, deleted afterwards, never pushed), and run
  `bin/vendor APP v0.0.0` into the app's working tree. Run the app's checks
  and its installer test there, then restore its `vendor/ReleaseKit/` and
  `install.sh` from its own history. Never commit a working copy vendored
  from a throwaway tag: `VERSION` would name a tag no one can fetch.
- **`releasekit-update` and `ReleaseUpdate`:** vendored with the scripts, the
  same way: the app's `bin/package` builds the helper from the throwaway
  tag's source, and its installer test runs it.

## Releasing

Releases are tags only; there are no GitHub releases.

1. `bin/kit-check` passes: the whole check, on its clock. Then, by hand and with
   no clock, each kept answer of the release specs is asked again (above), and
   passes: `bin/clean-env RKT_ANSWERS_AGAIN=1
   RKT_ONLY_SPEC=release-core-refusals-spec,… swift test --filter
   ScriptsTests/testEveryScriptSpecAndCheckRunsSideBySide`, naming
   `compat-release-spec` and each spec that sets `rkt_ready=1`.
2. Commit to `main` and push.
3. Point the README at the new version in a commit of its own,
   `docs(readme): point the installation example at X.Y.Z`: the status line,
   since an app pins a release by vendoring its tag (`bin/vendor APP
   vX.Y.Z`), not by a package's `exact:` requirement, and the release
   `update-forward.sh` names, then `bin/write-forwarder-text`. Then
   `bin/clean-env swift test --filter ForwarderTests` and
   `test/update-forward-spec` pass, before the commit: step 1's runs came
   before this change, and nothing else sees a forgotten rewrite, or a
   forgotten release in `update-forward.sh`, before the tag, whose forwarder
   every Swift app then ships. The commit's body says why the bump is major, minor or patch, and a
   minor's says how it breaks an app,
   as the README's "What X.Y.Z breaks" lists. It lands before the tag, because a tag is immutable once anything
   has vendored or resolved it.
4. Before tagging, `git status --porcelain` prints nothing: a rewritten
   `Sources/ReleaseForward/ForwarderText.swift` left out of the release's commit
   would pass every check. Tag that commit with a lightweight tag `vX.Y.Z`, push
   the tag, and confirm with `git ls-remote --tags origin vX.Y.Z`.

The five `test/compat-*-spec` files (`package`, `signing`, `key-source`,
`release` and `install`) hold an app on the last minor's names, choices and
hooks to that minor's output, byte for byte, each golden compared by one of
them: its fixtures, `test/fixtures/compat`, were written by the specs run
against that tag's scripts. A change that sets nothing new must leave them as
they are, but for a line meant for every app, added to its fixture by hand and
named in `test/lib/compat-setup.sh`'s header. To move them to a new minor, run
each of the five from a clone at its tag with `RKT_WRITE_GOLDEN=DIR` and copy
`DIR` in, in a commit of its own.

A minor release brings new surface or behaviour an app notices: a new hook, a
new setting, a change in what a core refuses. A patch is a fix with neither.
While the major version is zero, a minor release may also break an app, and
says how in its README commit.

## Rules the code can't show

- A core never calls a hook in an `if`, a `||` or a `&&`: bash ignores `set -e`
  inside a function called that way, so a hook's failing command would pass
  silently. Every core calls hooks bare, or in a subshell under `set -e` with
  `set +e` around it to read the status. The two exceptions are those whose
  non-zero status is their answer, not a failure: `rk_app_option`, in
  `release-core.sh`'s `if` ("not mine"), and `rk_key_source_possible`, run by
  `rk_key_source_can_take`, which its callers test in an `if` ("it couldn't";
  below). A bash app's own doctor checks (`rk_doctor_forward_all`) are the
  same: called in a `||`, their status is their answer.
- What a key source and ReleaseKit hold each other to never changes meaning,
  in either direction: a key source built against one release runs inside
  apps on others, older and newer. What it may use is the README's "The
  1Password wait, for a key source": its functions and their arguments,
  `RK_OP_ENDED`'s values and the lines `rk_op_say_ended` prints for them.
  What ReleaseKit asks of it is the other half: each slot's name and
  arguments and what its status and output mean, `RK_KEY_VIA`'s two words and
  `RK_KEY_PASSWORD`, what `RK_KEY_SOURCE_COMMAND` and `RK_KEY_SOURCE_NAME`
  say, and how the file is loaded (inside a function, `set -u` off, its
  output on stderr). A new behaviour gets a new name, which a key source that
  needs it guards on; a changed slot is a slot of a new name, which the loader
  then requires, so an older file reads as too old rather than being called
  the old way (the loader's `declare -F` catches a missing slot, never a
  changed one). A name is taken away only as a break, allowed in a minor
  while the major version is zero and recorded in the README's "What X
  breaks", never given another meaning. A key source that still guards on
  it then defines nothing and loads as `old`, as one too old does: the kit
  says its one line and the key comes from 1Password at this machine, never
  a refusal. 0.7.0 took away the one app hook a key source ran,
  `rk_fetch_failed`, since the kit gives no app's advice, leaving the list
  of such hooks empty, and 0.10.0 took away `rk_op_hook`, which ran it.
  The list is `scripts/key-source-api.sh`, vendored so a key source's own
  check can read it, and `test/key-source-spec` fails when a listed name is
  gone or the README's section lists other names.
- An installed approval source is held the same way, in both directions:
  what it may call, what `bin/release` asks of its `rk_app_option`,
  `rk_approve` and `rk_approval_help` (their arguments, what their status and
  `RK_OPTION_TAKES` mean, what `RK_RECORD_LINE` becomes), and how it is
  loaded. The list is `scripts/approval-source-api.sh`, and
  `test/approval-source-spec` fails when a listed name is gone or the README's
  section lists other names. `release-core.sh` loads it only once `rk_say`,
  `rk_die`, `rk_usage_die`, `approval.sh` and `RK_DISPLAY_NAME`'s default are
  in place, since the file's guard reads as too old before them, and before
  the options, which its `rk_app_option` takes. Both loaders find, refuse and
  show a file through `scripts/source-file.sh`.
- 1Password at this machine is waited for by time (`RK_SIGNING_WAIT`), never
  by a count of tries: an unanswered prompt takes `op` about a minute to give
  up (OBSERVED by an adopting app), so twenty tries once kept a signing
  waiting about twenty minutes, while fast failures used them up in one. The
  bound is checked only between asks, so one whose prompt is being approved
  always runs to its end. Every wait is built on `scripts/op-ask.sh`:
  signing's, a key source's and an app's own scripts' on its `rk_op_ask`, and
  `rk_wait_for_op` on its pieces (`rk_op_bound`, `rk_op_now`, `rk_op_left`,
  `rk_op_pause`, `rk_op_say_waiting`, and `rk_op_ended_by` and
  `rk_op_say_ended`, so a sign-out, or no such account or item, ends it at
  once as it ends `rk_op_ask`). `rk_wait_for_op` is
  `bin/signing-identity`'s, and an app's own script's that needs `op` for
  something other than a signing (README, "The 1Password wait, for a script of
  the app's own"); it keeps a loop and lines of its own only because
  `rk_op_ask`'s lines would change what those scripts say. A new caller builds
  on `rk_op_ask` or `rk_wait_for_op`, never on a loop of its own.
- The time is read with `date +%s` and the pause is `sleep`, each found on
  `PATH` at every call, never `SECONDS`: a test's fake `sleep` returns at once
  and never moves `SECONDS`, so a test on a made-up clock would sit out the
  whole real wait.
- A script that cleans up calls `rk_on_exit` (`ended.sh`), never `trap … EXIT`,
  and ends with `rk_done`: MEASURED (`/bin/bash` 3.2), under `set -e` a shell
  with an `EXIT` trap that dies of an unset variable, a syntax error, a write to
  a readonly or a missing sourced file ends with 0, and `$?` in the trap is 0
  too, where bash 5.3 ends 1 or 2. So a status is never read back in a clean-up:
  `rk_end_status` is 0 only when `rk_done` was reached. The message that it
  ended partway comes after the clean-up, as a write to a closed terminal could
  end the shell before it. `scripts/git-hook` and `disclosure-core.sh` keep a
  guard of their own, one holding an app's half to setting no trap, the other
  being taken as one lone file. `test/ended-spec` holds every other script an
  app takes to this, and counts them.
- A list a check or a signing acts on is taken whole, with its status, into a
  variable of its own line, and split by `rk_list_whole`, never read from
  `< <(…)`, whose status is lost, nor from a `<<<`: MEASURED (`/bin/bash` 3.2),
  a here-string with no file to open for it says so and skips its loop, and
  `set -e` goes on.
- `op-ask.sh` holds only `rk_op_` and `RK_OP_` names, its locals' too, none
  after a letter, digit or `_`; reads none of the app's settings; calls
  nothing outside itself but `date`, `sleep`, `mktemp`, `tail` and `rm`; sets
  no shell option and no trap; and prints only to stderr. An app's script
  sources it, and its `FETCH` runs in the wait's own shell, where a plain
  local would hide the script's variable of that name. `test/op-ask-spec`
  holds each rule.
- One answer whose being empty would let something be signed, shipped or removed
  is asked for by `rk_ask` (`settings.sh`), which fails where nothing came back: a
  `$( )` bash has no pipe to open for is empty with status 0 (MEASURED, bash 3.2
  and 5.3). For the same reason a list ends by a line of its own, ".", and two
  answers are never found alike unless the first is there. `rk_ask` is for a
  command, never a hook: `set -e` is off in what it runs.
- A caller maps a setting onto the wait's `RK_OP_` inputs in a local with the
  default written out, `local RK_OP_WAIT="${RK_SIGNING_WAIT-120}"`, never a
  bare `local RK_OP_WAIT`: MEASURED (`/bin/bash` 3.2), a bare local with no
  global of its name reads as set and empty, from the function and those it
  calls, so an unset setting would be warned of as a bad one. Bash 5.3 reads
  it as unset.
- A refusal says what went wrong in plain words, for whoever runs the app's
  scripts, with no hook name, internal name or exit status in its line. A
  hook's name goes on a second, indented line only where it tells the app's
  developer what to fix. Names an app sets (`RK_…`, `releasekit.conf`
  choices) stay in the lines about them, since they are what to change. No
  hook or setting adds an app's advice after a refusal: a hint right for
  every app is ReleaseKit's own line, and an app's own goes in its docs.
- An installed key source is loaded by `key-source-load.sh` alone, and its
  own words reach the output only from its file: ReleaseKit's lines about it
  (too old, its command missing) name its path, its command and the app,
  never an app or a device of its own, and no app setting carries its words.
  The file is sourced inside a function, with `set -u` off: MEASURED
  (`/bin/bash` 3.2 and bash 5.3), an unset variable in a file sourced under
  `set -u` ends the whole shell, even inside an `if`, and a `declare` at its
  top level makes a local of the loader's. `~/.local/bin` is added to `PATH`
  only for the file's own command, and last, never first: in front, an `op`,
  `codesign` or build tool there would shadow the one already on `PATH` for
  the rest of the build. `package-core.sh` loads it before the app's checks
  and build whenever it signs with `op`, so its lines keep their place ahead
  of a build of minutes; signing's own load is then a no-op.
- A key source's "which way" line is its own `rk_key_source_way`'s, shown as
  it printed it: ReleaseKit adds no words to it, so it holds none of an app's
  or a device's.
- `rk_key_source_possible` and `rk_key_source_way` each run in a subshell
  under `set -e`, the caller's errexit given back exactly as found, never
  `set +e … set -e`, which would turn it on for a caller that never had it.
  `rk_key_source_possible`'s answer is its status, so `rk_key_source_can_take`
  is called in an `if`: MEASURED (bash 5.3), bash then ignores `set -e`
  inside that subshell, where `/bin/bash` 3.2 keeps it, so that slot answers
  with its status alone.
- `rk_key_source_help` is optional, and only `bin/release --help`
  (`rk_relay_help`) and its refusal of an agent's unrelayed release
  (`rk_refuse_unrelayed`) call it, through `rka_key_source_line` in
  `approval.sh`; a signing never does. It runs like `rk_key_source_way`, in a
  subshell under `set -e` with the caller's errexit given back as found, and
  its stderr is dropped. When signing hasn't loaded the key source, the call
  loads it first, in a subshell of its own and saying nothing, so no line of
  the load reaches the caller. Its first line is shown as it is: on stdout at
  the end of the help, after a blank line, and on stderr in the refusal, after
  ReleaseKit's own lines. Without the slot, or when it fails or prints
  nothing, nothing is shown there. A line about the key source in that help
  or refusal is the key source's own, never ReleaseKit's: the kit adds no
  words to it, so it holds none of an app's or a device's.
- A script calls `rk_no_trace` before it first makes or reads a password, and
  never turns tracing back on in that shell, so no hook, trap or later line can
  print it under `bash -x`; `rk_signing_obtain` and `rk_signing_at_machine`
  leave it off in their caller, which then holds the password.
- A key source's status is never remapped on its way out of `sign.sh`,
  `bin/package` or `bin/release`: `rk_signing_obtain` calls the hook bare
  inside `rk_sign`'s subshell, so its status ends the signing as it is.
- No password is an argument of a program the kit runs: the process list
  shows arguments to every program on the machine. `keytool` and `jq` read
  one from their environment, `openssl` and `op` from their standard input,
  and `security`, which offers nothing else, a whole command there
  (`rks_security_stdin`). MEASURED (macOS 26.6), `security -i`: it exits with
  its last line's status, the same as by argument, but 0 after an empty line,
  so each run is given one line; it adds "COMMAND: returned N" to a failure,
  which is left out; it takes a word in `"…"` with only `\` and `"` to escape;
  and it reads 4,095 bytes at once, the line break among them, taking the rest
  for another command, which it prints as unknown or runs, a command's name
  being free to be cut short, and at one length reports 0 for a failure. So
  `rks_quote` refuses a line break or a longer line before `security` starts.
  `test/sign-safety-spec` holds the stand-in `security` to the real one's
  reading, with unknown names alone, and `test/bundle-spec` signs with it.
- Every temporary file or folder is made under `TMPDIR` by name,
  `mktemp -d "${TMPDIR:-/tmp}/NAME.XXXXXX"`: macOS's `mktemp -d` alone ignores
  `TMPDIR`, and a sandboxed run's files would land outside the sandbox. The
  one folder kept from run to run, `releasekit-update`'s build folder, is
  named by a checksum of all its build depends on, used only when it is the
  user's alone, and removed and built again cold whenever anything built
  there fails its checks: a wrong helper costs a release, a cold build only
  seconds.
- `releasekit-update` reads its settings from the install record in the
  folder above its own, the manifest's copy, so the manifest's `update` field
  is read by helpers built from other releases than the `bin/package` that
  wrote it: a key may be added, optional to the reader, but is never renamed
  or given a new meaning. Every installer keeps the record beside its bin
  folder (an own installer's too), and that layout is the helper's to rely on:
  `RULES.md`'s rule 12, which `test/installer --helper` holds an installer to.
- `releasekit-update`'s guard on a test's update (`TestUpdateGuard`) knows a
  test without the test's help, since the update that once replaced an
  installed app ran from a spec with the real `HOME` and no marker: it takes
  a helper that isn't the installed copy's for a test's, as only a test lays
  one out with a record of its own, while `APP update` always runs the
  installed copy. It never reads a test runner's environment or the
  process's parents: neither covers every language's runner, and a list of
  runners would let the next one through. It goes on wherever it can't find
  the installed copy (the command's first word not linked in
  `~/.local/bin`, no record above the folder the link reaches), or can't
  find this account's home without the marker, so a person's update is
  never refused for a layout it doesn't know. It lives in the helper rather
  than the forwarder or the installer: an update fetches the `install.sh`
  published on the default branch, which may be older than the app's tree,
  while the helper a test runs is built from the vendored source it tests.
- Whether the system starts the helper is asked of the helper itself, never
  read from the file: the forwarder runs it once with `--start-check` alone
  and takes nothing but `releasekit-update starts`, exit 0. MEASURED
  (`/bin/bash` 3.2 and bash 5.3, macOS 26.6): a program built for another
  architecture can start and be killed at once (watchOS's `arm64_32`,
  SIGKILL, while an `x86_64` one runs under Rosetta), a Mach-O magic number
  with no Mach-O behind it fails with bash's own error, and one with no NUL
  byte bash runs as a script of its own, which may exit 0. The check runs in
  a `$(…)` whose own stderr is `/dev/null`, so bash's lines about the file,
  "Killed: 9" among them, never reach the user; the helper's real run keeps
  its stderr, so bash's line can't be kept from it there. That is why a 126
  or 127 from the real run counts as never started only when the check then
  fails too: the helper passes on its installer's status and a checkout's
  package script's, either of which may be 126 or 127. The word and its
  answer never change meaning: an app's tests' stand-in helpers answer it as
  the README gives it, and ReleaseKit's forwarder, which every app hands
  over through (`RULES.md`, rule 13), asks it.
- An app's doctor waits out a signal sent to it alone as its update does,
  and only the program's own process can: a signal sent to a process is
  that process's, and no shell it starts as a child can catch one for it. So
  `rk_doctor_forward` runs the helper through `rk_update_forward_run`, the
  same traps as `rk_update_forward`'s, and returns; and a program in
  another language execs bash for `releasekit-forward doctor --own-checks
  ENTRY`, as for the update, so the program's process is bash's, which
  waits the four out through `rk_doctor_forward` and runs the helper as its
  child (check 6), then execs `PROGRAM ENTRY STATUS` to give the program back
  for its own checks. The program traps nothing: one that ran bash as a child
  had to trap the four itself, and made the helper bash's child, not its own,
  which check 6 fails. Its status is the helper's when that isn't 0, so check
  4's lone run, whose helper exits 4, holds a doctor to it whatever its own
  checks find in the sandbox. Check 4 runs the doctor's lone signals first,
  so a doctor that fails them pays for none of the update's runs.
- `doctor --json` is made from the lines the plain doctor prints
  (`rk_doctor_forward_json`), never by the helper or an app, so the two can't
  disagree, but in one thing: it is never ok when a part printed no check it
  can read, which the plain doctor, capturing nothing, can't tell from a part
  with nothing wrong. `ReleaseForward` and `update-forward.cr` can tell for an
  app's own, holding the list, so they print an `off` check for an empty one
  and the two agree. The helper is exec'd inside the `$(…)` that captures it,
  so it is still the program's own child: MEASURED (`/bin/bash` 3.2 and bash
  5.3), its parent is the shell itself, which waits out a lone signal, or one
  to the group, as it reads. The JSON's shape, and the line form it reads, only
  ever gain: an app's checks and what reads the JSON are built apart from the
  kit.
- `test/forwarder`'s stand-in sends check 4's lone signals to the program,
  the process the test started, found up the helper's parents. A program
  that exec'd the helper leaves it no parent but the test itself, which it
  must never signal, so it signals itself then, the program it has become,
  and the signal is noted as having reached the helper.
- The stand-in judges the program once it has settled, never after a moment:
  ended, or asleep with no child but the one the helper runs under, read by a
  small C program of the test's own from one table of processes, so its state
  and its children are of one moment. It
  sends the lone signals only once the program has settled, so a forwarder
  is always waiting on the helper when they come, and judges once it has
  settled again, so one starved of CPU, or with work of its own in a trap,
  is judged on what it did, not on how fast. MEASURED (macOS 26.6): `ps`'s
  `sig` and `sigmask` columns read 0 even with a signal pending and blocked,
  so a signal not yet acted on is read from the state alone; that a signal
  posted to a sleeping process wakes it is the kernel's (inferred, not
  measured). The wait is a guard against a hang alone, 120 seconds: run out,
  the check is reported not checked, the machine too busy to tell, and the
  run exits 3, never passing, so a busy machine neither passes a broken
  forwarder nor fails a correct one. `RKT_FORWARDER_SETTLE_WAIT` sets it for
  the kit's own specs (to none, to see the check reported so), honoured
  only under `RK_SANDBOX=1`, as `RKT_SKIP_INSTALL_TEST` is; no app sets it.
  That program sends the signals too, the count of the program's calls read just
  before, so a signal not yet acted on is never taken for one that was. The test
  waits for a helper the program left running until it says it ended or
  nothing run from the copy's folder is left, a minute at most against a
  hang, never for a fixed time.
- The release the forwarder names to the helper, `RK_FORWARD_RELEASE`, lives
  once, as `rkuf_release` in `scripts/update-forward.sh`: `test/forwarder`
  reads it from the `update-forward.sh` beside it, which `bin/check` holds to
  the same tag, and `test/update-forward-spec` holds it to the README's status
  line, so pointing the README at a new version changes it too.
- `ReleaseForward` holds the script's text as Swift source, since SwiftPM gives
  a package no way to read a file outside its target short of a plugin, which
  every app would then build and trust. So any change to `update-forward.sh` or
  `update-forward-no-bash.txt`, its release included, is followed by
  `bin/write-forwarder-text`; the package's specs hold the two to each other,
  byte for byte.
- `ReleaseForward` sets back an ignored `SIGPIPE` and no other signal: an exec
  keeps each one ignored, and it can't tell the app's from one the app was
  started with, as `nohup` starts it with `SIGHUP` ignored.
  `update-forward.cr` does the same.
- `ReleaseForward` and `update-forward.cr` are two fronts on one forwarder, and
  do the same things in the same order, so a change to one is made to both,
  with its case in `test/lib/forwarder-front-cases.sh`, which both their specs
  run. What `update-forward.cr` alone has is what only Crystal apps need: a step
  after the update, `~` for the home folder in an app's own check, and its
  checks printed where the program says, for its own specs.
- `update-forward.cr` is in `scripts/`, beside the two files it reads as it is
  compiled, so it holds no copy of their text, and a change to either needs
  nothing written again.
- The fronts' cases show a bash that won't start with the real one, by a word so
  long that the system starts the program with it and refuses bash that word and
  the forwarder's text together. So nothing an app ships lets a caller name
  another bash.
- What the installer checks before it says "up to date" (`rki_needs_repair`)
  is exactly what its install step writes from the archive it has just read,
  which is the recorded commit's: anything it can name that an install
  wouldn't put right would install again on every update. So neither list
  alone will do. `install.sh` comes from the default branch, so its own names
  may be newer than the release, and the record's may hold a binary the app
  has since retired; a record from an older kit lists less. A new kind of
  file the core installs is added to both, and to `test/install-core-repair-spec`.
  Each is judged by its kind as well as its execute bit, since `-x` is true of
  a folder, and `mv` and `ln` put the new file inside one, or inside what a
  link to one reaches, and report success (MEASURED, macOS 26.6). In the bin
  folder a link is never good enough, even one to a program that runs: the
  app's `update` looks for its helper, and the helper for the install record,
  beside what the link reaches. In `~/.local/bin`, which is the person's, a
  link of theirs to something that runs is. `packages/` is never looked at: a
  copy deleted there, which no release run puts back, would install again on
  every update.
- The packages kept (`RK_ROOT_DIR/packages`) are read by installers of other
  releases than the one that wrote them, since going back runs the kept one: the
  folders' names, the files' and what `.next/` means never change meaning. The
  install record is what decides: `.next/` is ready before the record is
  written, and only once it is do the folders move, each by a rename, so an
  install stopped at any step leaves whole every package but one being pushed
  out, and the next, which finds `.next/` naming what the record does, goes on
  from there. What no longer belongs is dropped after the record too, so an
  install that fails at it leaves a way back; the price is that one killed
  right after its record loses the note to drop it, so the way back can then
  name a package, whole and correctly named, that isn't the one replaced. A new
  step keeps to that, and `test/install-core-stopped-spec` stops an install at
  each.
  Going back never writes, or removes, the package and the `install.sh` it runs
  from: they are only renamed, after the record. But a line from before an
  install that was killed just after its record can run from the package that
  one was pushing out, which finishing it removes: by then the going back has its
  own copy of both, and keeps that. Keeping never fails an install:
  its steps run in a subshell with `set +e` around it, never in a `||`.
- Of two installs at once, only the one holding `rki_lock` reads or changes
  `packages/`: both once shared `.next/`, and one build's manifest could end
  beside another's archive. The other never waits, keeps nothing, and may write
  the record at any moment, so the holder looks at the record again once it has
  moved them, and the other asks for the lock once more after its own. That can
  still miss: MEASURED (macOS 26.6), 4 of 520 pairs left `installed/` unlike the
  record, which the next install drops, and letting go of the lock before the
  closing lines, not after, left as many. It is
  `flock` on `RK_ROOT_DIR`, not a file with a pid: it needs no room, the system
  lets it go however its owner ends, and it holds while a killed install's last
  command still runs. It is taken through perl, since `lockf` takes an open
  file only from macOS 15, and let go before the hooks, or something one leaves
  running would hold it. The one refused writes its record by way of a `.new`
  file of its own name, but those of the binaries, bundles and paths are shared
  still, so one of the two can fail there, as before packages were kept.
- The installer test keeps nothing under a sandbox's `HOME`: it pipes
  `install.sh` in, so there is no file to keep. The compat goldens' installs are
  signed ad hoc, by their manifest, whatever their stand-in `codesign` shows, so
  no line about a package is in them.
- A folder where a program or a command's link belongs is never removed with
  what it holds. In the bin folder it goes, by `rmdir`, only when empty or
  holding nothing but the file an older `--force` moved into it (`.NAME.new`,
  or `NAME`), once the new file is ready beside it; any other, and any at all
  in `~/.local/bin`, refuses the install before anything changes.
- An install record is judged twice, by the doctor (`Doctor.check`) and by the
  installer in bash (`rki_is_record`), and the two must agree, or a person is
  told to mend what the installer calls up to date: `test/fixtures/install-record`
  holds both, so a case goes there. `plutil` alone won't do: MEASURED (macOS
  26.6), it reads property lists and JSON with comments or single quotes, which
  the doctor and the helper refuse, so what is left outside the strings is
  checked too. The archive's own manifest is judged first, and one that fails,
  as where `plutil` can't answer, leaves the record unjudged: a repair writes
  that manifest, so nothing else keeps one from repeating at every update.
- The installer starts a program only for what bash can't do as well, since an
  install on a busy machine is mostly starts. Bash answers for a manifest only
  when it has all of it, it is plain and it is at most 4 KB (`rki_read_json`):
  `read` ends alike at a file's end and where it can't read on, bash 3.2, bash 5
  and `sed` differ over bytes that aren't ASCII, and bash 3.2 takes seconds over
  8 KB (MEASURED), so the tool still answers for any other, and says what it
  can't read. Nothing is removed without a look first
  (`rki_nothing_at`), which a link to nothing passes as there, and a folder it
  can't look into as not known. `test/install-core-reads-spec` holds both.
- What the installer checks leaves out whether an installed program's bytes
  are the release's: the archive has them to compare, cheaply and running
  nothing, but an app's developer install copies its own build over the
  installed one and leaves the record the release's (README, "The guard on an
  agent's developer install"). So a file cut short and a build put there on
  purpose look alike, and an update would replace both. The doctor reports
  either as changed, and `--force` replaces it. So the doctor's lines end four
  ways: what `rki_needs_repair` finds says "install the app again", which a
  plain update does; what it doesn't names the command that will
  (`Doctor.installAgain`); a damaged record that gives the update no settings
  says to use the app's `install.sh` (`UpdateHelper.installAgain`), as no
  update can start; and one damaged in its settings alone, which the installer
  doesn't judge, says `install.sh --force` (`UpdateHelper.installAgainForced`)
  on every line that would end one of the first two ways. A check added to or
  taken from one changes the other.
- `test/installer`, every vendored `bin/` file and everything under
  `scripts/` reach apps by vendoring, so each must run from
  `APP/vendor/ReleaseKit/` as well as from here. `bin/vendor` asks for each
  `bin/` file (and anything else added after the first tags) only from a tag
  that has it, since `git archive` refuses a path a tag lacks, and an app may
  vendor a tag older than it.
- `side-by-side.sh` runs each job's `rk_job` bare in a subshell under `set -e`,
  like every hook, but its caller can still undo that: called in an `if`, `||`
  or `&&`, bash ignores `set -e` in all the call runs, a job's subshell and
  its own `set -e` included. So `rk_side_by_side` probes for it first and
  refuses. The probe is a background subshell, as a job is: MEASURED
  (`/bin/bash` 3.2), the ignoring carries into a background subshell but not
  into a `$(…)`, where the probe would always pass; bash 5.3 carries it into
  both. Its own locals and helpers' all start with `rk_sbs_`, so `rk_job`
  sees the caller's variables.
- Each job is forked with job control on (`set -m`) for that fork alone, which
  makes it a process group holding everything it starts (MEASURED, `/bin/bash`
  3.2 and bash 5.3, a background subshell and a sleep it started alike), so a
  stop's `TERM` and `KILL` to the group reach them all. Left on, all else the
  runner starts would be a group of its own too. The forked job's shell keeps
  the flag on (MEASURED, `/bin/bash` 3.2 and bash 5.3), so `rk_sbs_run` turns
  it off first: otherwise a run nested in the job takes it for the caller's
  own, leaves job control on, and each command the job runs after it lands in
  a group of its own that the outer stop never signals.
  `test/side-by-side-waits-spec` holds a job that runs a nested run, then a long
  command, to that stop. A job in its own group never hears the terminal's
  Ctrl-C; the runner's trap stops it. Under heavy load
  the forked child sometimes can't set its process group and bash says so on
  stderr, though the job still lands in a group of its own (MEASURED, 3 in
  2000 forks beside 48 CPU burners): so the fork's stderr is `/dev/null`, the
  job's own handed back through fd 9, and only while the caller holds no fd 9,
  whose jobs would otherwise lose it.
- While two or more jobs run, one perl looks at them, not the runner's shell, which
  reads its pipe and looks only at a line. A `sleep` for each look was 2 to 3
  programs a second in every loop that waits, and the shell looking ten times a
  second instead cost it twice the processor time the sleeps had (MEASURED, 30 s
  on 8 jobs and on 30). The perl has the jobs' numbers alone, which can be
  another's as soon as a job ends, so the shell looks once a second all the same,
  by each job's status file. It ends by itself and is never signalled: its number
  could be another's too. The shell's `read` has no `-t`: MEASURED (`/bin/bash` 3.2
  and bash 5.3), its alarm goes off inside a trap that runs during it, so a Ctrl-C's
  stop was cut short and its jobs ran on; and bash 5.3 collected no finished job
  during one, so that `kill 0` still found it. A perl that ends gives the end of the
  file, at once, and sleeps take its place. The runner's trap
  leaves its pipe open, as it can run during the `read`: MEASURED (`/bin/bash` 3.2,
  a trap that closed it, then read a file in a loop), bash said on stderr that the
  descriptor was bad. One gap is left: a perl held still, by a `STOP` to it alone,
  hides each job's end for as long as it is held. A stop or a time limit still ends
  the run, though bash 5.3 can then miss a first signal that lands just as the
  `read` begins, never a second (MEASURED).
- On an interrupt the runner stops every job with no second signal cutting
  the stop short, puts the caller's traps back, and then, with no trap of the
  caller's for that signal, sends it to its own shell, so the caller ends by
  the signal itself, as it would have without the runner, not by a status. With
  a trap of the caller's, it runs that trap itself: MEASURED (`/bin/bash`
  3.2), the signal sent with the caller's trap back never ran that trap.
  `test/side-by-side-waits-spec` holds each, and checks that no
  process a job started outlives a run by the pids the jobs record. The stops that
  take a `KILL` are `test/side-by-side-stops-spec`'s. Those two and
  `test/side-by-side-spec` look at files by the shell itself and wait by one program
  each (`test/lib/side-by-side-setup.sh`): with a `grep` and a `sleep` for each look,
  one spec took longer than the whole check may.
- The caller's traps the runner puts back are read with `trap -p` alone, then
  stripped of the runner's own (`rk_sbs_interrupt`): MEASURED (bash 5.3), a
  subshell's `trap -p` shows its parent's traps until it sets one, so a run
  nested in a job took the outer run's for its caller's and ran its own
  interrupt again until the outer stop killed it; and bash 3.2 shows no traps
  in a pipeline's subshell, so piping `trap -p` itself would lose the
  caller's. A stop's grace is bounded by `SECONDS` as well as by its count of
  polls, whichever comes first: a poll on a busy machine takes far longer
  than its sleep, and the count alone once stretched 10 s past 20, while a
  stand-in `sleep` that returns at once still ends the wait by the count.
- A stop's grace is 2 s, short of the 5 a landing tool gives its checks. A stop
  sends `TERM` to each job's group, then, once those are gone or the grace is up,
  `KILL` to any still there, and last to the groups of a nested run's jobs. Such
  a tool kills what is left of the runner's own group, and no job is in it, so a
  runner killed first leaves running a job right under it that ignores `TERM`.
  Nothing measured needed a longer grace. MEASURED (macOS 26.6, with 48 CPU
  burners on 16 cores and without), a group sent `TERM` was gone within 0.4 s for
  a cold `swift build` and a cold `xcodebuild`, 0.5 for `gradle --no-daemon`, 0.1
  for `crystal build`; a signing's cleanup took 0.3, and no signing with a real
  key is a job. How long the whole stop takes depends on how busy the machine is:
  a runner ended before its `KILL`s can still leave such a job running, and a
  nested run's, and a longer grace leaves less room.
- `KILL` goes to the groups of a run nested in a job too: with the outer run's
  grace up first, the nested runner died before it had stopped its own jobs,
  and they ran on. The nested run says which they are, in a file each run around
  it keeps for its job (`RK_SIDE_BY_SIDE_GROUPS`), read by one perl only once the
  outer run's own jobs are killed: read before, it missed the jobs of a run that
  one ignoring `TERM` started in between. They are never worked out from `ps`: a
  group under a job may be a process that left the job's on purpose, such as the
  one a test tool keeps to put right what a `KILL` of it leaves (MEASURED: read
  from `ps`, it was killed every time, 12 in 12, and its folder left), and a
  `TERM` ends the shells that lead from one run to the next, so a second stop
  can't find them. A job's group is noted again as it ends, since its number may
  be another process's by then, and that one line clears it however often it was
  noted as started: a stop just after a fork notes it twice.
- No stop signals a number that may be another program's: bash frees a job's as it
  ends, waited for or not. So a signal to a group is one perl's
  (`rk_sbs_perl`), which first asks macOS, in the same step, when the process of
  that number started: one that started after the job was forked, or after a nested
  run's note, isn't the job. A stop starts one perl for the `TERM` and one for the
  `KILL`, if any is left for it, however many jobs there are, and one more for a nested
  run's groups, where one left notes. A job that is never stopped costs none: the second
  it was forked in is the shell's own `SECONDS`, which the perl counts back from its own
  clock. The shell's `kill` is used for signal 0, for its own shell, and where that perl
  fails: then for the group of a job `jobs -rp` still lists, which bash hasn't reaped, so
  its number is no one else's, and for the `KILL` of a group whose job's shell has ended,
  only where that same stop sent it `TERM`, every look since found it there, no process has
  its number and it answers `kill -0` still. A number is given out again only once no
  process and no group has it, so a process with it means the group is a stranger's, and
  XNU's `forkproc` hands them out in turn, so all of them would have to go by between two
  looks. A job that holds a nested run, by its `NAME.groups`, gets no such `KILL`, which
  can end that run before it has sent its own jobs theirs: MEASURED by review, 10 stops
  in 20 left a nested job running, and none without it. Any other group still there is
  left running and said to be, never stopped, as when an interrupt starts a second stop:
  it sends that group no `TERM` of its own. That `kill` counts toward what a guard on an
  agent's shell lets a script end, 20 groups unless `kill_limit` says more, so a run that
  comes to use it adds, once, the jobs it started and recorded as it did: nothing looked
  up at the stop, which, wrong, would raise the guard to fit itself.
  Nothing but a plain whole number above 1, of nine digits at most, gets any signal
  (`rk_sbs_number`, and `rkl_number` in `bin/test-limit`): `kill` takes 0 for the
  caller's own group, and the group 1, `01` too, for every process there is, and a number
  too large for 32 bits, 4294967297 say, can be cut down to either. A group that a look
  finds gone is never signalled again in that run, by a second stop either. A nested run
  that was killed never notes its jobs' ends, so each start is noted with its time. That
  the run itself began earlier would prove nothing, since a number used again is used
  again during the run. A group whose first process has ended has no start to ask for,
  and gets the `KILL`, as a job's leftovers must: a number used again by a group whose
  own first process has ended too is the one gap left. Only "no such process" says it has
  ended. macOS refuses to answer for one that runs as root, a set-user-ID program such as
  `top`, and a group it refuses to answer for is left. A note with no time, `date` having
  failed, gets none: a leftover costs less than somebody else's work.
- An interrupt that comes before the first fork finds the finished probe's number in
  `$!`, so a stop adds the last fork's only once `$!` has changed. Should its caller go
  on, the fork that follows runs no job: the child looks for the interrupt itself, as
  one can come between any look of the runner's and the fork.
- A nested run's grace is never made shorter to have it done first, which would
  need no file: MEASURED (graces of 3, 2 and 1 s, three runs deep, beside 48 CPU
  burners on 16 cores), the innermost's second took more than 2.4 by the time it
  was up, and the run above killed it first, its job left running, in 6 stops of
  80. By the file, none was in 653. `bin/spec-split` is the exception, giving its
  dry run and processes none as another runner's job, since it has a folder to
  remove before that runner's `KILL`; the file still names its jobs, should that
  `KILL` beat its own.
- `bin/clean-env` doesn't keep `RK_SIDE_BY_SIDE_GROUPS`: its value differs in every
  run, and a build saves the environment it is given.
- A gate's record is written by the gate's own last line and nothing else
  (`scripts/gate-record --passed`, which refuses outside make): make stops a
  recipe at its first failing line, so that line is reached only by a pass.
  That holds only for a make running the Makefile as written, so the line
  records nothing under a make told otherwise: `-i`, `-e`, `-o`, `-W`, `-f`,
  `-n`, `-t`, `-q` or a variable on its command line. `MAKEFLAGS` carries all
  but `-f`, `-o` and `-W` down to every make below; those three are read from
  the top-level make's own command line (`MakeTold`), found as the `MAKELEVEL`-th
  make up the chain of parents, and a chain that doesn't reach it records
  nothing. A variable a shell's own `MAKEFLAGS` holds is on no command line, and
  `full-check`'s jobs run without `MAKEFLAGS` while make still exports the
  variable to them, so each make hands on the names it was given
  (`RK_GATE_GIVEN`). They stay out of `RK_GATE_ENVIRONMENT`, since the sweep takes
  its folders from a command line but never from the environment. Both lists are
  set with `override`: MEASURED (GNU Make 3.81), `MAKEFLAGS` naming one, or `-e`
  with one in the shell, blanks it otherwise. This is macOS's make 3.81 alone: under 4.4.1, a `-o` given in
  `MAKEFLAGS` skips its target and is in neither place, so the gate is recorded.
  `-k` is let through: MEASURED (GNU Make 3.81), a failing line still ends its
  recipe, and a target whose prerequisite failed is never started.
  A variable set in the environment narrows a gate as one on the command
  line does, but make can't tell it from `PATH`, so the app names what its
  gates read in `RK_GATE_VARIABLES`, and `releasekit.mk` asks make's own
  `$(origin)` of each: only `environment` (or `environment override`) counts,
  since `=`, `:=` and `override` win over the environment and `?=` loses to
  it. It is read in a recursive variable, at recipe time, because the app
  may set the list, or the variables, after the `include`; and only in the
  first make here (the `MAKELEVEL` 0 one, or the first in this folder),
  exported as `RK_GATE_ENVIRONMENT` for the makes below it, MEASURED (GNU
  Make 3.81): a default the Makefile exports with `export VAR ?=` reaches a
  make below as `environment`, so a sub-make asking for itself would refuse
  every gate it records. The kit adds its own (`RK_MK_GATE_VARIABLES`) as that
  variable is read, never with `+=`, which an app's `=` after the `include`
  would drop. One goes in only when it changes the gates or builds of every app
  that has such a thing and no shell sets it as a matter of course: each refuses
  every release while it is set, so never `BASH_ENV`. `CRYSTAL_PATH` is in only
  where its first folder isn't `lib`: a tool manager sets it in every shell, to
  `lib` and then the Crystal it picks (OBSERVED), while a folder before `lib`
  ships another version of a library than `shard.lock` names. An app that names
  none is still asked about `RK_SWEEP_FOLDERS`, which is in the kit's: set in the
  environment, it stops the record and refuses a package or release, whether or
  not the app sweeps. What else a Makefile reads, the kit can't know. A gate `bin/release` or `bin/package` runs
  itself is trusted as a record is, so before running anything, each calls
  `GateQuestions.why`, which runs `releasekit-gate-why` under a make
  of its own, in the same environment the gates get, and refuses on any
  answer: that target's `gate-record --why` gives the reasons the last line
  would, from the same functions, so the two never disagree. Its recipe starts
  with `+`, or a make told to run nothing (`n`, `t` or `q` in `MAKEFLAGS`) only
  prints it, which says nothing, and every gate then passes unrun. A make that
  ends well having run nothing at all, as `v` has it, is refused for its silence,
  as is one whose target ran and failed; one that fails without running it is
  taken for a Makefile without the target. What the kit
  runs with make without asking first takes the shell's `MAKEFLAGS` off: a
  release's install test, and `bin/side-by-side` and `bin/full-check` run by a
  script. It asks make rather than require each run gate's record afterwards,
  since a gate without the record line, or a package of a tree with changes,
  writes none and must still pass; and it asks every time, a gate left to run or
  none, since a build's make, a job of `RK_PACKAGE_JOBS` or one `rk_build` runs
  itself, may read a variable the app names, and a record trusted for its
  gate never vouches for the build: asked only when a
  gate ran, a variable that moved the build's output folder passed whenever
  every gate was recorded, and packaging signed an older build under this
  commit's manifest. Only a release reusing the archive its dry run checked
  and built, which builds nothing, isn't asked again. No option, setting or
  variable of the kit's may skip a check without a record; `--fresh` only
  ever trusts less. It
  guards against accident, not forgery: `gate-record` run by hand from a
  make of one's own, with `RK_GATE_START` and `RK_GATE_ENVIRONMENT` of one's
  choosing, still writes a record. The tree is read twice: once as the first
  make in the app's folder reads `releasekit.mk` (`$(shell …)` at parse time, before
  any recipe runs, exported so the makes a gate starts inherit it, and read
  again when `RK_GATE_ROOT` is another folder's), and again by the last line.
  A record holds only for the clean tree read at both ends, keyed by the
  tree's id (`HEAD^{tree}`), never the commit, so an amend or a rebase that
  changed no file keeps it; `git status --porcelain` alone says the tree is
  clean, since the id is the commit's and never sees a change on disk. A
  record keeps the commit it ran on, and is trusted by commit as well when
  the Makefile's `RK_GATE_BY_COMMIT`, which `releasekit.mk` exports to the
  last line, names its gate or a target it covers: the writer decides, and
  the record says so, so every reader, `--has` outside make included, holds
  it the same way without reading the Makefile. `rk_gate_check` can't read
  the Makefile, so its records are always trusted by commit. Its toolchain
  is the app's `bin/package --toolchain`, so the writer, which runs from make
  and can't read the app's bash settings, and the readers, `bin/package` in
  process and `bin/release` through it, read `RK_TOOLS` the same way. Beside
  them it holds each tool the kit itself runs a gate with,
  `Toolchain.kits` (`make`), which the preflight requires
  from the same list, so a tool the kit adds never goes unfingerprinted for
  an app that leaves it out of `RK_TOOLS`; a tool named twice is held once,
  in `RK_TOOLS`'s order then the kit's, so an app that lists `make` keeps its
  records. It holds `shellcheck` too, which isn't in that list, since a machine
  that only builds needs none. A record, its folder and the store are trusted and written only when they are
  this user's alone and no link, as `releasekit-update`'s build folder is.
  `bin/install-test` packages under a sandboxed `HOME`, so it copies the
  real home's records for `HEAD`'s tree into the sandbox's store, checking the real
  store as `GateStore.trusted` would before it copies, since a copy is this
  user's whatever its source was; the package's own trust check then decides,
  unchanged, and no variable points the core at another store. The real home
  comes from the password database, as `git-credentials.sh` finds it, with
  `RK_REAL_HOME` for the specs alone. `GateTests` and `GateMakeTests` hold each.
- A check that runs puts its own records for the tree by as it begins
  (`GateStore.begin`), so an earlier pass never stays on record after a failure: each
  goal of the first make here, as that make reads `releasekit.mk` (`gate-record
  --start`), and each gate `bin/full-check` runs (`--begin`). They are kept beside it,
  under the number of the process the check runs in, and only what runs under that very
  process has them again: a recipe that asks of its own target, whose record holds, so
  that it isn't run, and a full check's, once its gate has passed alone.
- A target `releasekit.mk` takes over from the apps is a `::` rule. MEASURED
  (GNU Make 3.81): of two `:` rules with recipes the later wins with a warning,
  so which one runs hangs on where the `include` sits, while a `:` and a `::`
  rule of one name stop make, in either order. Its words for that name only the
  rule it read last, which is the kit's own when the `include` is below, so a
  look at the Makefiles' text says the app's line first; add a new target's name
  there as well. An app can't give such a target a prerequisite, which
  `forwarder-test` needs, so the older targets stay `:` rules.
- What every make runs as it reads `releasekit.mk` is a plain command, with no
  redirect, pipe or shell builtin. MEASURED (GNU Make 3.81): make runs such a
  command itself, and starts `/bin/sh` for any other, which has taken a second and
  more on a busy machine. That holds only while `SHELL` is make's own, so the kit
  leaves it alone. It is the apps' shell too: under `/bin/dash`, `if [[ … ]]` is no error but
  false, so a check behind one would pass unrun, and `GH_GIT` needs bash; under
  `/bin/bash`, each step first loads `BASH_ENV`'s file.
- `make scripts-lint` runs `shellcheck` with `--norc` and no `SHELLCHECK_OPTS`,
  since a `.shellcheckrc` in any folder above the checkout counts otherwise,
  the person's home among them, and a gate would pass by it. That `shellcheck` is
  there is asked as `releasekit.mk` is read, for an app's checks alone. The specs'
  stand-in app runs `make check` too, so a spec that does has one on its `PATH`
  (`rkt_fake_shellcheck`).
- `bin/package` runs its gates, the app's builds (`RK_PACKAGE_JOBS`),
  `rk_build` and `releasekit-update` through `rk_side_by_side`, so it defines
  `rk_job`; an app's own `rk_job`, which an app may define at the top of
  `bin/package` for a run inside `rk_after_build`, or `rk_build` in one that
  still builds there, is saved first and put back inside the `build` job and
  after the run. `bin/release` does the same around its gates' run.
- `bin/full-check` becomes `bin/two-stage` by `exec`, having made no file, so it has
  nothing to clean up and no signal of the run's to hand on. `two-stage` calls it back
  (`--passed`, `full-check --record`) before it prints its lines, so that how the run
  ended stays the last thing said. What passed is the runner's own answer, written by
  the side that ran the tests once it has one for every job, never the status beside a
  job's log, which a job that answers a stop with 0 writes too.
- A run stopped at its limit records nothing, not even a gate whose every job had
  passed: run twice, each run would vouch for a half, and the whole be over its 300 s.
  For the same reason `bin/full-check` trusts only a record a full check wrote, and
  `bin/release` clears a release by nothing else. It looks for the records again once
  the check has run, and never goes by its status: `PASSED IN PART` is 0 too, and the
  tree may have changed.
- Neither trusts a gate's record without the whole run's, the last line of
  `releasekit.mk`'s `full-check`. Each gate is recorded as its own jobs pass, in a run that
  fails elsewhere too, and a job that dies at once leaves the others the machine: OBSERVED
  in a trial, what was stopped at its limit as a whole passed in two runs, one of them
  failed. Nor is the install test, a check of the package's or the keychain guard any
  gate's. `bin/full-check` takes that record away as it begins, or an older pass would
  clear a release after a failure, and only once it has asked whether it was there, or no
  gate would ever be left out.
- An answer read through a `$(…)` is never taken for a pass when it is empty: MEASURED
  (`/bin/bash` 3.2), a bash with no pipe to open for one gives nothing and goes on. So
  what a job's tests came to always holds a line, what the counted ones showed ends with
  one, and the two calls that write a record say how they went to a file.
- The lists are read by the make that runs the gate, so what that make was told may have
  changed them (`-e`, a variable), though no job of the run sees it: `two-stage` takes
  `MAKEFLAGS` off. So `bin/full-check` asks `gate-record --why` while `MAKEFLAGS` still
  says, and then records nothing. `releasekit.mk` refuses a list whose `$(origin)` isn't
  the Makefile.
- `bin/spec-split` runs Crystal's tools, and only an app that runs it needs
  them: an app with none never does. Of the kit's own specs,
  `test/forwarder-crystal-spec` and `test/spec-times-crystal-spec` alone need
  Crystal, and fail without it, since a skip would leave an app's build the
  first to compile `update-forward.cr` or `spec-times.cr`. The second leans on
  parts of Crystal's spec library it doesn't publish (a formatter, and a
  group's parent and description), so run it on a new Crystal before an app
  takes one. `test/spec-split-spec`
  drives it with a stand-in `crystal` on `PATH` and a stand-in spec binary
  that takes Crystal's `--dry-run`, `--junit_output` and `--location` and
  writes its report as Crystal does, so a change to what the splitter reads
  of Crystal (its flags, its JUnit report's attributes, its summary line)
  changes the stand-in in the same commit. It reads each attribute of a
  report's `testcase` on its own, never in an order, and takes a file's
  path as Crystal writes it, from the folder's real path. Its builds, its dry
  run and its processes run through `rk_side_by_side`, so an interrupt stops
  every one of them: a dry run in the foreground outlived a TERM or a HUP sent
  to the splitter alone (MEASURED, `/bin/bash` 3.2 and bash 5.3, with the
  stand-in and with Crystal). The runner's own lines for the dry run and the
  processes go to a file rather than the terminal, its report saying each
  one's, so its trap for INT, TERM and HUP shows the runner's line for an
  interrupt from there, on stderr. That trap is the splitter's own, which the
  runner runs once every job has stopped: it removes the run's folder, then
  sends the signal again with no trap for it. MEASURED (both bashes, both
  again): without it, the runner sent a TERM or a HUP again with the default
  back, and the shell ended without its EXIT trap, leaving the folder. As a job
  of another runner, that one KILLs the splitter its grace after its TERM, so
  the splitter's own processes get none then (MEASURED: with as long a grace,
  one that outlived its TERM left the folder every time), and the folder is
  removed in a process group of its own (MEASURED: behind a guard in front of
  `rm`, on a busy host, what was left of the grace was too short). A stop's
  clean-up that takes a program can't count on that grace. A KILL can still beat
  the removal, so the next run removes the folder the build folder's record
  names, where the folder's owner file holds the record's token and the device
  and inode of the lock file this run holds, read from its descriptor. That
  number is what says the run that made it held this very lock and so has ended.
  The path can't say it: a checkout copied as its specs run takes the record with
  it, even to the old path, and a run after a `make clean` makes another lock
  there. The owner file is removed last, so a removal cut short can be finished.
  A process's `TMPDIR` must leave a spec 64 of the 103 bytes Crystal takes for a
  socket's path (MEASURED, Crystal 1.18: 104 refused), since a spec makes its
  socket in a folder of its own under it, the longest seen 54 bytes past it;
  under macOS's own temp folder none does, so the spec's processes' folders are
  under `/tmp`, as an app's are. It holds a run to every listed
  example exactly once by place and name, never by the count alone: a
  process that ran one example twice and missed another matches the count.
  The kept times are an app's, in its build folder, never under `TMPDIR` or
  the kit's caches, and are rewritten by rename, from a clean run alone.
- `bin/two-stage` is the one printer of the `full check:` lines, which
  projects outside this repository are told to the letter: a change to a
  word is a change to them all. It needs only `bin/test-limit` and
  `scripts/side-by-side.sh`, and `test/two-stage-spec` runs it from a folder
  holding no more. It reads what ran from files, since a stopped run leaves
  nothing else, and its 300 seconds have no setting: a limit a project could
  raise would not be one.
- `bin/test-limit` ends a process only on a proof, asked for again just before
  it is ended, since a wrong kill costs someone else their work and a missed one
  only a leftover. A new way to find a run's processes is one more such proof,
  never a name or a command line. Its spec holds a case for each, and cases for
  numbers that are used again.
- A parent is the weakest of those proofs, since a table can name a wrong one, and is
  there for daemons: OBSERVED, Gradle's closes every file and begins a session of its
  own, which its workers and Kotlin's daemon are in, so nothing else tells whose they
  are. So a process is taken by its parent only when it started no earlier than that
  parent and than the run, and nothing that was there before the run ever is. A stranger
  started during the run, and given a parent of the run's by a wrong table, isn't told
  apart. One that is older, as a daemon is too when the clock was set back during the
  run, or whose start can't be read, is left running and named.
- A known limit of the choice by session: one of the run's sessions ends whole between two
  looks, a stranger is given its number and begins one of its own, then ends and leaves a
  process there. That process is taken for the run's, and its start can't tell, as it is
  younger than the run. Keeping a session whose first process has gone only for one in it
  that was seen before, or holds the mark, would close it, but MEASURED, a command that ended
  at once and left a helper with every file closed then left it running each time, 10 runs in
  10, where none is left now. Nothing a look has tells that helper from the stranger's
  process.
- Nor does `bin/test-limit` end one whose command line `ps` didn't give, or what that one
  started: it may be a daemon to spare. It asks again at each look, then leaves it, says
  so, and the stop is no clean one. One it had held still goes on.
- A walk from parent to parent ends at one met before: a table whose parents go round
  once kept one going until it had taken 10 GB (OBSERVED, in another project), and no limit
  ends it, as it runs in the look that would.
- Each signal `bin/test-limit` sends asks, in the same step, when the process at
  that number started, and passes over one that isn't the one a look saw:
  a number can come round again as soon as its process has gone, since macOS's
  count may already be just below it. No process of a run's is signalled any
  other way.
- Whom a script would signal when a lookup fails, or tells it of strangers with odd
  parents and numbers, is `test/test-limit-own-spec`'s and
  `test/side-by-side-own-spec`'s to hold. Nothing in them can send a signal, a broken
  guard or not: `test/lib/only-records.sh` writes each down instead, and refuses a
  perl that could send one some other way. A new case of that kind goes there, with
  made-up numbers macOS never hands out.
- `rk_lock` (`lock.sh`) takes its lock on fd 8, since `rk_side_by_side` uses
  9, and every child inherits it, on purpose: a build outlives a run that was
  killed, and goes on writing where the next one would. So what runs an app's
  own code from under it, a spec or another make target, is started with
  `8>&-`: a service that code leaves running would hold every later run up. One
  process's specs run in the splitter's own process, by `exec`, for its status,
  its signals and its terminal, so a small loop beside it holds the lock until
  that process ends; started from a subshell, it is no child of the specs' to
  find.
- Nor may `rk_lock` wait for the process that started it, which waits for it in
  turn. The holder is found by its id, which it leaves in the lock file, among the
  waiter's own parents, and never by a variable handed down: `bin/clean-env` and
  `env -i` drop one, and the build then waited for ever. So the file is opened
  without emptying it, or a waiter would wipe the id; the id is the very shell's
  that took the lock, never `$$`, which a subshell shares with a job beside it; it
  counts only for a process that was running when it was written, since ids are
  used again; and the lock on the file's folder, held from before the lock is taken
  until the id is written and while one is read, lets no waiter read the id of the
  holder before. What is started so that it has no parent here (launchd's, or one
  whose starter has ended) isn't told from an unrelated one, and waits.
  `LockTests` holds each. A spec of what could wait for ever starts it through
  `rkt_unless`, which ends it, and all it started, by the line that says it waits:
  how long a thing takes is the machine's load's to say, so no case turns on it.
- `scripts/xcode-build` removes a product before it builds it, and again unless
  the build passes: `xcodebuild` can pass and write nothing, and a package can't
  tell an app built just now from an earlier one. It takes the folder's lock
  first, and holds it while `--run`'s command runs, or a second build would
  remove the programs under the first one's check. That command is started with
  `8>&-`, so what it leaves running holds nothing up. So is `lsregister`, asked while
  the project's lock is held, which the same build takes again: MEASURED (a stand-in
  that left a process running), `rk_lock` then refused the build as one that would
  wait for itself.
- The Xcode project is made in a folder of its own and looked at first, since
  XcodeGen removes the old one before it writes, under a build that may be reading
  it. Never through its `--use-cache`, which MEASURED (2.45.4) keeps a project
  edited by hand. Nor is the one made there held to the one in place: a path
  outside the app's folder is written from where the project is, so the two
  differ. Each is held to its own last time. A folder of links in place of the
  second would look for `../Shared` beside itself, and not find it.
- Whose build a product is, its record says (`rk_made`, in `lock.sh`), which every
  build of the kit's writes: emptied before the product is touched, and naming the
  `bin/package` run, or none, once it has passed. `bin/package` holds each artifact
  to it twice: once the jobs have ended, and again after the copy, where a record
  that still names this run says no build touched the product before the copy was
  whole. So the copy takes no lock and waits for nothing: an app another build is
  writing would be that build's, not this one's. There is a record for each
  product, not each folder, since a Debug build shares the folder and changes
  nothing that ships. An empty one is never the same as none, which means no build
  of the kit's made it; and one that was there before the copy and isn't after it
  is a `make clean` under way, which takes the record away with the app. So a
  build that removes a product empties its record first, a clean too.
- A build folder from another checkout loses Xcode's files by name, never
  everything but the kit's: an app's own build may be writing beside them, a
  compiler's or its smoke test's, started before the first build that looks.
- Xcode registers each app it builds with Launch Services, and has no setting
  not to (read, in Apple's `swift-build`), so the app is taken out after, and
  before it is removed: MEASURED, `lsregister -u` won't take one whose files are
  gone.
- A running app is found by the file its process runs, never by its name, which an
  installed copy and another checkout's share: the first `txt` entry `lsof` gives
  the process, by its disk and inode. MEASURED (macOS 26.6): the entries after it
  are files it only has mapped; and asking it of one file takes as long as of
  every process, so it is asked once, which finds a helper elsewhere in the app
  too.
- `scripts/xcode-build` refuses a link at each folder it writes in or removes from,
  and passes by one it only looks through, since `rm -rf` of a path beyond a link
  removes what another checkout, or an install, holds there. `lsregister -u` is
  never given a link: MEASURED (macOS 26.6), it takes the app it leads to off the
  list.
- What comes from outside the repository is read from the generated project, whose
  groups give every source its path, whatever file `project.yml` names it in, and
  from `SourcePackages/workspace-state.json`: MEASURED (Xcode 27.3, XcodeGen
  2.45.4), the project names its own packages alone, and that file alone those
  they take in turn, once Xcode has resolved them. So the second look comes after
  the build. Whether it is refused is `bin/package`'s to say, in
  `RK_PACKAGE_OUTSIDE`, by whether it was given `--local` and by nothing else: a
  build signed ahead and `APP update --local` of a clean checkout run alike but for
  that word. It is refused in the build, since only the build knows its sources.
- `RK_XCODE_COMPONENTS` is asked at every build make starts, no stamp trusted:
  both make files mark all they run a test, and the script can't tell that mark
  from a harness's, whose stand-in `xcodebuild` would stamp a pass in the real
  store.
- `scripts/js-check` takes no setting, which an app could use to leave it out,
  and asks for no least number of scripts, which goes out of date: it prints the
  number instead. It must never pass by reading nothing, so `find` writes to a
  file, where its failure is seen, the reading takes its list from there, since a
  long one is more than a command takes, and a pass is read from the reading's
  last line, not from `osascript`'s status. Whatever stops the check is said as
  that, never as a mistake in the app's script. `scripts/xcode-build` names it
  what the project takes from beside the app's folder, by `scripts/xcode-outside`,
  so it runs once the project is made.
- `test/xcode-app-spec` alone runs the real `xcodebuild`, `xcodegen` and
  `lsregister`, and `test/xcode-build-spec`'s stand-ins are held to nothing else:
  a case about what one of them does goes there.
- `rk_after_build` runs once `rk_side_by_side` has returned with every job
  passed, never as a job of the run waiting on another's status: the build
  and `releasekit-update` stay side by side, never one behind the other, and
  the step, a smoke run that measures the machine say, gets it unloaded. It
  is called in a subshell under `set -e`, its status read with `set +e`
  around it and handed on as the packaging's own, and it learns of the
  helper only through `RK_UPDATE_BUILT`, exported, never the core's own
  names. `test/package-helper-after-spec` proves the two builds still overlap without a
  clock: each waits to see the other start.
- `bin/package` reads the commit and the files once before it builds and once
  just before the signing, never between or later: the second read comes after
  all that builds and after everything staged is copied, `RK_STAGED_PATHS`'
  files straight from the checkout among it, so no change made until then is
  missed; and before the signing, so that no approval is asked for a build that
  can't ship. The app's manifest fields are asked for before it, since nothing
  after the signing holds them to anything. What is read from the checkout after
  it does ship: `RK_ENTITLEMENTS`' files and `releasekit.conf`, which the signing
  reads, and whatever files `rk_binary_version` reads. Only a release covers
  those, which looks once more (below). It is held to `git status --porcelain`,
  as a gate's record is, so a build that rewrites a tracked file with its own
  bytes passes, and one that leaves a new file git doesn't ignore doesn't. Both name `--untracked-files=normal`, or a person's
  `status.showUntrackedFiles=no` would hide that file. `bin/release` names it too, or
  it would run a full check whose record no such tree ever gets. A `--local`
  package to be signed with the release identity is held to it as a release is,
  or an approval is spent on a build marked otherwise. One that began with changes
  isn't: `APP update --local` installs work in progress that way, and a pinned
  installer takes no ad hoc build. `test/package-tree-spec` holds each way it ends.
- Whether a checkout is behind `origin` is asked in `checkout-current.sh` alone,
  for a package and a push. Its fetch runs in a session of its own, under perl:
  with no terminal there, neither git nor ssh can stop to ask for anything, and
  one signal ends all it started. What git says goes to a file, never a pipe,
  since an ssh that stays for the next connection would hold the pipe open and the
  package with it. It is never shown, as `origin`'s address may hold a token.
  Nothing it ended is signalled once it has been waited for, since the number may
  be another process's by then. The mark that spares a test is `RK_SANDBOX`, which
  every make sets: for a package that is enough, since the installer refuses a real
  install under it, but a push may be a make target, so there `HOME` must be a
  sandbox as well. `test/checkout-current-spec` keeps the real git to three short
  jobs: MEASURED (macOS 26.6, load 65), a fetch from a repository on disk took 4 to
  8 s to start its other end.
- `RK_PACKAGE_JOBS` are the app's builds, make targets run as `rk_job` runs a
  gate, but never looked up in a gate's record: they are no checks, so nothing
  vouches for one, and `releasekit-gate-why`, asked of every package, asks
  nothing of its own about them. A job may not be a gate too, so no target
  runs twice in one run. An app names every build of its own there, so one
  runner stops them all at the first failure and says it once; one nested in
  `rk_build` works still, but its failure is said by both runners. `rk_build`
  runs beside the jobs, not after them, so an app that builds there loses no
  time, and what it printed is read only once `rk_side_by_side` has returned
  with every job passed: read sooner, a path would name a file still being
  made, or an earlier build's. It passes at once in an app whose builds are
  all jobs, since the core can't tell printing from building. Nor, where no
  build of the kit's left a record (above), can it tell
  a path no job builds, or one whose target make took for up to date, from one
  built just now, since a build may rightly leave a file it didn't change: so
  the README holds the app to a job for every path, phony targets and its
  builds' variables in `RK_GATE_VARIABLES`, each of which shipped an earlier
  build as this commit's when missing.
  `test/package-jobs-run-spec` holds each, a job and `rk_build` overlapping as
  the app's build and the helper's do.
- The preflight runs once a release: `bin/release` runs `bin/package
  --preflight`, then starts `bin/package` itself with `RK_RELEASE_RUN` naming
  its own process id, and that run skips the preflight only when the id is its
  parent's (`PPID`), then unsets it. A value left in a shell, or inherited by
  a nested `bin/package` (`make install-test` inside a gate), names another
  process and changes nothing.
- A release signs and tags the commit it checked and was approved for, never the one the
  checkout is on by then: a tree can be clean, with a full check's record, and be another
  commit's. So `bin/release` looks at `HEAD` right before it packages, when minutes of
  checks have gone by, and names its commit in `RK_RELEASE_RUN`, which holds
  `bin/package` to it from its own first look to its last, right before it signs. What is
  signed is the staged copy, so a move after that changes no program in the archive. What
  the package reads later is still the checkout's (above), as are the scripts that look at
  the archive and the app's part of the description: so it looks once more before it tags,
  at the commit and at every file, and names the commit to git. That refuses a release for
  an edit of any file, even one that ships nothing, as no one can say which do. Only after
  that look is the archive marked as checked, or the next release would reuse one that holds
  words no commit has. The notes are read once, as the release begins. Left open: an edit
  made and undone between two looks is never seen, though one that changed how the code was
  signed fails where the release verifies the archive, if it was undone by then.
- Every release installs its own signed archive, once it is verified and
  before the stamp and the tag, through the app's `make install-test` handed
  it in `RK_INSTALL_TEST_ARCHIVE`, so `bin/install-test` packages nothing and
  nothing races the gates. The `test/release-core-install-test*-spec` parts
  alone hold that step, one of them with the kit's real installer test and the
  others with a stand-in: every other spec that releases skips it with
  `RKT_SKIP_INSTALL_TEST=1`, a setting for ReleaseKit's own specs and nothing
  else, never an app's, which `release-core.sh` honours only under the spec
  harness's marker, `RK_SANDBOX=1` (`rk_sandbox_home` sets it), and ignores
  otherwise, so a real release always runs the step; a part holds a real
  release with the setting and without the marker to running it. It is set
  by `test/lib/release-core-setup.sh` and `test/lib/compat-setup.sh`, and by
  `test/bundle-spec` in its own environment, so the suite pays for a real
  install (about 7 s on the sample app) in one part alone. It never goes
  in the README's settings: no app sets it. Its specs show the fake
  `codesign`'s ad hoc signatures as the stand-in certificate's with
  `--certificate` and `--authority` in the app's `RK_INSTALL_TEST_ARGS`, as
  a real release's signatures are the app's own, and resolve their scratch
  folder (`pwd -P`): the install test's keychain guard reads `HOME`'s list,
  which `security` names by the resolved path.
- A script that changes the keychain search list finds `security` once, as an
  absolute path, and makes every call through it: a call by name can reach
  another `security` than the one that read the list, and write a fake's list
  into the machine's (OBSERVED: a test's fake `security`, deleted while its
  signings still ran, let their restores reach the real one). It checks the
  list before the key is asked for, so no one approves a signing it would then
  refuse, and checks every path before it writes the list back: it adds and removes only its own
  keychain, on the list as it is at that moment, never a copy read earlier, so
  signings side by side keep each other's; it never sets an empty list or a
  keychain that doesn't exist; and it ignores Ctrl-C through its cleanup
  until the keychain is deleted, then sends the key source's report last, with
  Ctrl-C back: MEASURED (bash 5.3), a second SIGINT ends an EXIT trap a first
  began, so a Ctrl-C during a report sent before the restore left the unlocked
  keychain on disk and on the list. Bash 3.2 ignores that second SIGINT, so
  the spec runs under both. The cleanup also runs with `set +e` and SIGPIPE
  ignored, and writes its lines from a subshell (`rks_tell`): a failing
  command ends an EXIT trap under `set -e` on both bashes, and MEASURED (bash
  3.2 and 5.3), a write that failed in the cleanup's own shell left bytes that
  a later subshell flushed, and SIGPIPE ended that subshell, the report among
  them.
- Every spec that runs `sign.sh` sets `HOME` to a sandbox before it signs
  (`rkt_sandbox_home`), and fails if this machine's keychain search list
  changed: `rkt_done` checks at the end, and `rkt_exit_guard`, last in every
  spec's EXIT trap, checks again however the spec ends, a spec that dies early
  included, failing the run whatever the spec's own status. Both are
  `scripts/sandbox-home.sh`, the sandbox an app's own tests take, so the
  specs prove it. `security` keeps the user search list under `HOME`
  (MEASURED, macOS 26.6: `security list-keychains -d user` lists nothing under
  an empty sandboxed `HOME`, and the sandbox's own login keychain once one is
  there), so even a real `security` reached by mistake changes only the
  sandbox's. The specs that use a real identity make it for the run, and a
  login keychain for the sandbox.
- A long spec runs its parts side by side through `rkt_parts`
  (`test/lib/helpers.sh`): the spec again for each part, `RKT_PART` naming
  it, through `xargs -P`, never a bare `&`, under which a non-interactive
  shell ignores SIGINT and a spec's signal cases fail (MEASURED). Each part
  makes its own app, `HOME` and `TMPDIR`, so no part reads another's state,
  and the run shows each part's log and adds up their counts once all have
  ended. A part that ends without `rkt_done` is a failure, as a spec is to
  `swift test`: bash 3.2 ends a script that died in some ways with 0. A check
  across parts, two builds' folders say, runs in the spec itself after
  `rkt_parts`, from what each part left in `RKT_PARTS_DIR`.
- `rkt_snapshot` and `rkt_sample_app` keep what they make in a cache under
  `TMPDIR`, one tar file an entry, named for all it is made from (the tree's
  files, bytes and modes; the snapshot's tag and checkout, and the
  `releasekit.conf` lines), written by rename so specs side by side never
  read half of one, dropped a day after it was last read, and used only while
  the folder is this user's alone. A snapshot entry has a `.commits` file
  beside it holding its two commits; a spec whose snapshot feeds only
  `rkt_sample_app` uses `rkt_snapshot_for_app`, which leaves the snapshot
  unmade when the app is cached, and a spec that reads, commits into or
  shares its snapshot keeps `rkt_snapshot`. A spec that commits to its snapshot before
  vendoring from it commits at a fixed time, as `test/lib/vendor-setup.sh` does, or its
  sample app is made again every run.
- A real build a spec would make the same way every run is kept in that cache too
  (`test/lib/kept-build.sh`), with what it was seen to do, under a name made of all
  that goes into it: the sources, the spec, the compilers, the SDK, macOS and the
  settings that choose among them. Only a run whose every check passed keeps one,
  and one that fails on a kept build drops it. A spec that keeps one shows that a
  changed source and a changed setting each name another build.
- `vendor-update-spec` builds `releasekit-update` with the real swift, cold, once
  for each architecture, every run: a change to any file here would build it cold
  anyway, so nothing is kept between runs. A call of `swift build` starts some
  thirty programs even with nothing to do, MEASURED (Xcode 27.3, Swift 6.4.4), so the
  packaging that `update --local` runs takes the slices the first one built.
  `forwarder-swift-spec` builds the same source offline too, after `ReleaseForward`'s
  and in the same folder, which had nothing of it until then, and keeps both builds
  between runs (above).
- `bin/clean-env` starts with `#!/bin/bash -p`, and refuses to run without
  it: MEASURED (`/bin/bash` 3.2), a bash script loads `BASH_ENV`'s file before
  its first line, so one that changes `PATH` would change what the build is
  given, and `-p` skips it, and functions handed down in the environment too.
  It keeps by name, never leaves out by name: a list of what to leave out
  misses the next credential, silently.
- `test/saved-env-spec` builds for real, with clean-env and without, every
  run: about 25 s of CPU, MEASURED (Xcode 27.3, Swift 6.4.4), as much as
  many another spec, and no record of a pass spares it, so none can go stale. The half without
  clean-env is the check of the check: a new Xcode or Swift that saves the
  environment in a form `test/saved-env` can't read, or no longer saves it,
  fails there, and someone looks at how. That half is still built under
  clean-env, told to keep the made-up values, so a spec never saves this
  machine's credentials.
- The check for private details never says clean of what it didn't read. What git
  lists of the files and the commits comes in the same answer as their lines, and the
  two are held to each other (`Diff.read`, `Reader.commits`), as is each object to its
  size. It reads one text (`SearchText`) by one path for a commit, a landing, a push,
  the tree and the history: a mode of its own for one would miss what the others
  learn. A release's archive is that text too, made of tar's own blocks, since
  unpacking drops the owner and the records it keeps of each file; and it is held to
  the count of entries, a checksum each, and nothing after its end.
- Of that text, each kind and each listed word looks through the lines by itself, so
  no match hides another's, and a file's own name is never searched on a find's way
  out. What a list allows is held to each find by its place, never blanked out of the
  text first: blanking a word would lose a longer listed one that holds it.
- A pattern is an app's, written for ripgrep, and Foundation reads some of that
  otherwise without a word: `\w` and a word's edge, letters in any case, `++`. So
  `PatternSyntax` reads each part itself, writes it out with nothing left to
  Foundation's own reading, and refuses what it doesn't know: a form let through as
  it stands could match nothing and say clean. What differs from ripgrep is in
  README.md, and a new difference goes there with a row in `SearchTests`.
- Foundation's matching tries every place a match may start, so a pattern that starts
  with a run of some characters takes the square of a line's length. `PatternSyntax`
  has it start only where such a run does, or where the last match ended, and a line
  is looked through only where it holds a text every match needs (`needs`). A new
  kind of the kit's keeps to both (`SearchTests`' line of a megabyte). Any other
  pattern has a minute for a line, then refuses.
- The half of an assembled check is read by a fork of the hook's shell before the
  app's half of the hooks, never after, or what that half defines could change what
  it looks for. That fork ends at 3, never at 0, so the name that asks for the half
  alone can't make a check say clean.
- Nothing the check or a hook says holds a find, a listed word, a pattern of a list or
  a message's own text, but for the words a rule on messages or lines quotes, and git's
  own errors are never shown, since they can. What an assembled copy takes and gives
  back (`--file PATH…`, `PATH:LINE` under a kind two spaces in, 0, 1 or 2) other
  tools read, so it never changes meaning.
- `pre-commit` takes the rules on lines from the diff the check has read, which shows
  a renamed file's old lines and a binary's too: it can say that no line breaks a
  rule, never that one does. So where one seems to, git is asked for the diff proper,
  as it always is for an app with an `rk_commit_line`. Both are asked with the same
  plain words, never as `git diff`, which reads a person's settings.
- An app's own ids in the hooks are bash's patterns, and go to the system's
  `regcomp`, as bash's own `=~` does (`Ere`), never to Foundation.
- `bin/release` refuses an app with no `scripts/check-disclosure.app.sh` rather
  than search its files by the kit's own kinds: which names are private, and
  which shapes are fine, only the app can say, so a pass by the kit's alone
  would read as clean of what no one looked for. It looks for that half first, never
  for `scripts/check-disclosure.sh`, which in an app with no half is its own and
  may know neither `--release` nor `--archive`; then it holds that file to the
  half's assembly, by `vendor-check.sh`'s own comparison, before it runs it: a
  stand-in that printed "fine" once passed. It asks for that comparison alone, since
  the rest of `bin/check` is the app's gate's. `bin/package` searches nothing: what
  it writes is published by a release alone, which searches it.
- The tag is made from the very file that was searched, and a tag an earlier run
  left unpushed is searched from git's own copy: a message worded again at the
  tag could say what the search never read. It is searched with the early
  refusals, so a bad line from the approval costs no build or signing; the
  description can't be, since how to update comes from the archive's manifest. An
  unpushed tag's refusal says to delete it, since its text is no longer
  `RK_RECORD_LINE`'s to change, and only once origin has answered that it has no
  such tag (`git ls-remote --exit-code`'s 2): one already pushed stays published
  whatever is deleted here.
- `scripts/build-lines` reads text and never runs a thing: an app's `make
  check` pays for it every time. A build it can't settle is named, not passed
  over, since a mark with a reason answers a false alarm and nothing answers a
  silent miss; a word it can't tell from a message (a quoted string) is passed
  over, since a check that cries wolf gets marked without reading. It knows no
  app's name or folder: another repository's files are what a folder named
  `vendor` holds. What it exempts was MEASURED (Xcode 27.3, Swift 6.4.4), with
  `test/saved-env` around each on a project using a package with a plugin: a
  build saves the environment, while `xcodebuild clean`, `-showBuildSettings`,
  `-resolvePackageDependencies`, `-list`, `-showdestinations` and `swift build
  --show-bin-path` save none. A form that reads a project is added to those
  only once measured so; the others it exempts (`-version`, `-license`) open
  none. `test/build-lines-spec` has a case for each rule, and holds this
  repository to it.
- What a run makes to be installed is removed before anything in it can refuse,
  and again unless it finishes: `bin/package`'s archive and its checksum, but
  never for `--preflight` or `--toolchain`, which a release asks before it
  reuses its dry run's, and a build's `RK_KEYSTORE_ARTIFACTS`
  (`keystore-core.sh`), which an app's own `adb install` may take with nothing
  of the kit's looking. That last one removes only a file under the app's root
  by a path with no link, `.` or `..` in it, looked at again each time: the
  setting is an app's, and a slip in it must never remove anything else.
- `device-push.sh` never stops adb's server (`adb kill-server`) or a build
  tool's daemon (`gradlew --stop`): a client device attached over the network
  drops when adb's server stops, and a daemon is the developer's. No device is
  attached for its spec, which runs it against stand-in `adb`, `apksigner` and
  `gradle` on `PATH` in a sandboxed `HOME`, and fails if either is asked for.
