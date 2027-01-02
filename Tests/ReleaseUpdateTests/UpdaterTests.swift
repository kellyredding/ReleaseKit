import TestGuard
import XCTest
@testable import ReleaseUpdate

final class UpdaterTests: BesideThePoolTestCase {
    private let settings = UpdateSettings(
        command: "example-tool update",
        repository: "example/example-tool",
        assetName: "example-tool-darwin-arm64.tar.gz",
        checkoutMarkers: ["bin/package", "install.sh"],
        installs: "Updates ~/.example-tool and its command in ~/.local/bin."
    )
    private let fetch = ["gh", "api", "-H", "Accept: application/vnd.github.raw",
                         "repos/example/example-tool/contents/install.sh"]
    private let rawFetch = ["curl", "-fsSL", "--connect-timeout", "15", "https://raw.githubusercontent.com/example/example-tool/HEAD/install.sh"]
    private var scratch: URL!
    private static var madeRepository: URL?

    override class func tearDown() {
        if let madeRepository { try? FileManager.default.removeItem(at: madeRepository) }
        madeRepository = nil
        super.tearDown()
    }

    func testItsGitNamesNoCredentialHelper() async throws {
        let named = try await FakeRunner(realGit: true).ask(
            ["git", "-C", scratch.path, "config", "--get-all", "credential.helper"])
        XCTAssertEqual(named.status, 1)
        XCTAssertEqual(named.stdout, Data())
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        let made = FileManager.default.temporaryDirectory
            .appendingPathComponent("release-update-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        scratch = URL(fileURLWithPath: try Self.realPath(made.path), isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    // MARK: - A release

    func testWithoutGhItRefusesAndRunsNothing() async {
        let runner = FakeRunner(onPath: ["bash", "git"])
        let lines = ConsoleLines()
        let status = await updater(runner, lines).run(UpdateOptions())

        XCTAssertEqual(status, 1)
        XCTAssertTrue(lines.err.contains("the GitHub CLI (gh) is required"), lines.err)
        XCTAssertEqual(runner.calls, [])
    }

    func testAFailedFetchNeverRunsBash() async {
        let runner = FakeRunner(replies: [
            (["gh", "api"], FakeReply(status: 1, stdout: Data(#"{"message":"Not Found"}"#.utf8))),
            (["bash"], FakeReply()),
        ])
        let lines = ConsoleLines()
        let status = await updater(runner, lines).run(UpdateOptions())

        XCTAssertEqual(status, 1)
        XCTAssertTrue(lines.err.contains("could not fetch install.sh from example/example-tool"), lines.err)
        XCTAssertEqual(runner.calls.map(\.argv), [fetch])
    }

    func testTheFetchedScriptRunsOnBashsStdinAndItsStatusPassesThrough() async {
        let script = Data("{\necho installing\nexit 7\n}\n".utf8)
        let runner = FakeRunner(replies: [
            (["gh", "api"], FakeReply(stdout: script)),
            (["bash"], FakeReply(status: 7)),
        ])
        let status = await updater(runner).run(UpdateOptions(version: "1.2.3", force: true))

        XCTAssertEqual(status, 7)
        XCTAssertEqual(runner.calls, [
            FakeCall(argv: fetch, stdin: nil),
            FakeCall(argv: ["bash", "-s", "--", "--version", "1.2.3", "--force"], stdin: script),
        ])
    }

    func testAReleasePreviewTellsTheInstallerTheCommandThatInstallsIt() async {
        let script = Data("{\necho previewing\n}\n".utf8)
        let runner = FakeRunner(replies: [
            (["gh", "api"], FakeReply(stdout: script)),
            (["env"], FakeReply()),
        ])
        let status = await updater(runner).run(UpdateOptions(preview: true))

        XCTAssertEqual(status, 0)
        XCTAssertEqual(runner.calls, [
            FakeCall(argv: fetch, stdin: nil),
            FakeCall(argv: ["env", "RK_INSTALL_RERUN=example-tool update", "bash", "-s", "--", "--preview"], stdin: script),
        ])
    }

    func testAReleasePreviewRepeatsItsOptionsButPreview() async {
        let runner = FakeRunner(replies: [
            (["gh", "api"], FakeReply(stdout: Data("{\n}\n".utf8))),
            (["env"], FakeReply()),
        ])
        _ = await updater(runner).run(UpdateOptions(version: "1.2.3", preview: true, force: true))

        XCTAssertEqual(runner.calls.last?.argv, [
            "env", "RK_INSTALL_RERUN=example-tool update --version 1.2.3 force",
            "bash", "-s", "--", "--version", "1.2.3", "--preview", "--force",
        ])
    }

    func testTheRerunCommandSpellsEachOptionAsTheHelpDoes() {
        let update = updater(FakeRunner())
        XCTAssertEqual(update.rerunCommand(UpdateOptions()), "example-tool update")
        XCTAssertEqual(update.rerunCommand(UpdateOptions(preview: true)), "example-tool update")
        XCTAssertEqual(update.rerunCommand(UpdateOptions(version: "1.2.3")), "example-tool update --version 1.2.3")
        XCTAssertEqual(update.rerunCommand(UpdateOptions(force: true)), "example-tool update force")
        XCTAssertEqual(update.rerunCommand(UpdateOptions(local: true)), "example-tool update --local")
        XCTAssertEqual(update.rerunCommand(UpdateOptions(local: true, localPath: "~/src/example-tool")),
                       "example-tool update --local ~/src/example-tool")
        XCTAssertEqual(update.rerunCommand(UpdateOptions(local: true, localPath: "/Users/example/my app", force: true)),
                       "example-tool update --local '/Users/example/my app' force")
        XCTAssertEqual(update.rerunCommand(UpdateOptions(local: true, localPath: "../it's here")),
                       #"example-tool update --local '../it'\''s here'"#)
    }

    func testTheRerunCommandIsWhatParsingItGivesBack() throws {
        let given = ["--local", "/Users/example/my app", "force", "preview"]
        let options = try UpdateArguments.parse(given)
        var again = options
        again.preview = false
        let rerun = updater(FakeRunner()).rerunCommand(options)
        XCTAssertEqual(rerun, "example-tool update --local '/Users/example/my app' force")
        XCTAssertEqual(try UpdateArguments.parse(["--local", "/Users/example/my app", "force"]), again)
    }

    // MARK: - The words, in one call

    func testWordsItDoesntTakeExit2WithTheErrorAndTheHelpOnStderr() async {
        let refusals = [
            (["sideways"], "Unknown update option 'sideways'"),
            (["--version"], "--version needs a version, like 0.1.0"),
            (["--version", "-1"], "--version needs a version, like 0.1.0"),
            (["--local", "--version", "1.0.0"], "--local builds your checkout; it cannot be combined with --version"),
        ]
        for (words, error) in refusals {
            let runner = FakeRunner()
            let lines = ConsoleLines()
            let status = await updater(runner, lines).run(arguments: words)

            XCTAssertEqual(status, 2, "\(words)")
            XCTAssertEqual(lines.err, "example-tool: \(error)\n\n\(updater(runner).helpText())", "\(words)")
            XCTAssertEqual(lines.out, "", "\(words)")
            XCTAssertEqual(runner.calls, [], "\(words)")
        }
    }

    func testHelpInAnySpellingPrintsTheHelpAndExits0() async {
        for word in ["help", "--help", "-h"] {
            let runner = FakeRunner()
            let lines = ConsoleLines()
            let status = await updater(runner, lines).run(arguments: [word])

            XCTAssertEqual(status, 0, word)
            XCTAssertEqual(lines.out, updater(runner).helpText(), word)
            XCTAssertEqual(lines.err, "", word)
            XCTAssertEqual(runner.calls, [], word)
        }
    }

    func testPreviewFetchesTheInstallerAndPassesPreviewWithTheCommandThatInstallsIt() async {
        let runner = FakeRunner(replies: [
            (["gh", "api"], FakeReply(stdout: Data("{\n}\n".utf8))),
            (["env"], FakeReply()),
        ])
        let status = await updater(runner).run(arguments: ["preview"])

        XCTAssertEqual(status, 0)
        XCTAssertEqual(runner.calls.map(\.argv), [
            fetch,
            ["env", "RK_INSTALL_RERUN=example-tool update", "bash", "-s", "--", "--preview"],
        ])
    }

    func testTheInstallersStatusIsTheCommands() async {
        let runner = FakeRunner(onPath: ["curl", "bash"], replies: [
            (["curl"], FakeReply(stdout: Data("{\n}\n".utf8))),
            (["bash"], FakeReply(status: 7)),
        ])
        let status = await updater(runner, curl: true).run(arguments: ["--version", "v1.2.3", "force"])

        XCTAssertEqual(status, 7)
        XCTAssertEqual(runner.calls.map(\.argv), [rawFetch, ["bash", "-s", "--", "--version", "1.2.3", "--force"]])
    }

    func testLocalWordsPackageAndInstallTheCheckout() async throws {
        let repo = try makeCheckout(markers: ["bin/package", "install.sh"])
        let runner = FakeRunner(replies: [
            ([repo.appendingPathComponent("bin/package").path], FakeReply(effect: Self.writeArchive)),
            (["bash"], FakeReply()),
        ], realGit: true)

        let status = await updater(runner, cwd: scratch.path, temporary: try makeTemporary())
            .run(arguments: ["local", repo.path, "force"])

        XCTAssertEqual(status, 0)
        XCTAssertEqual(runner.programCalls.last?.argv.prefix(2), ["bash", repo.appendingPathComponent("install.sh").path])
        XCTAssertEqual(runner.programCalls.last?.argv.last, "--force")
    }

    // MARK: - A release through curl

    func testFetchIsGhUnlessTheAppSaysCurl() {
        XCTAssertEqual(settings.fetch, .gh)
        XCTAssertEqual(updater(FakeRunner()).fetchCommand, fetch)
    }

    func testWithCurlItFetchesTheRawInstallerAndNeverAsksGh() async {
        let script = Data("{\necho installing\nexit 7\n}\n".utf8)
        let runner = FakeRunner(onPath: ["curl", "bash", "git"], replies: [
            (["curl"], FakeReply(stdout: script)),
            (["bash"], FakeReply(status: 7)),
        ])
        let status = await updater(runner, curl: true).run(UpdateOptions(version: "1.2.3", force: true))

        XCTAssertEqual(status, 7)
        XCTAssertEqual(runner.calls, [
            FakeCall(argv: rawFetch, stdin: nil),
            FakeCall(argv: ["bash", "-s", "--", "--version", "1.2.3", "--force"], stdin: script),
        ])
    }

    func testWithCurlAPreviewTellsTheInstallerTheCommandThatInstallsIt() async {
        let script = Data("{\necho previewing\n}\n".utf8)
        let runner = FakeRunner(onPath: ["curl", "bash"], replies: [
            (["curl"], FakeReply(stdout: script)),
            (["env"], FakeReply()),
        ])
        let status = await updater(runner, curl: true).run(UpdateOptions(preview: true))

        XCTAssertEqual(status, 0)
        XCTAssertEqual(runner.calls.last,
                       FakeCall(argv: ["env", "RK_INSTALL_RERUN=example-tool update", "bash", "-s", "--", "--preview"],
                                stdin: script))
    }

    func testWithCurlAFailedFetchNeverRunsBash() async {
        let runner = FakeRunner(onPath: ["curl", "bash"], replies: [
            (["curl"], FakeReply(status: 22)),
            (["bash"], FakeReply()),
        ])
        let lines = ConsoleLines()
        let status = await updater(runner, lines, curl: true).run(UpdateOptions())

        XCTAssertEqual(status, 1)
        XCTAssertEqual(lines.err, "Error: could not fetch install.sh from"
            + " https://raw.githubusercontent.com/example/example-tool/HEAD/install.sh."
            + " Is example/example-tool public, and this machine online?")
        XCTAssertEqual(runner.calls.map(\.argv), [rawFetch])
    }

    func testWithCurlWithoutCurlItRefusesAndRunsNothing() async {
        let runner = FakeRunner(onPath: ["gh", "bash", "git"])
        let lines = ConsoleLines()
        let status = await updater(runner, lines, curl: true).run(UpdateOptions())

        XCTAssertEqual(status, 1)
        XCTAssertEqual(lines.err, "Error: curl is required: example/example-tool's releases install through it.")
        XCTAssertEqual(runner.calls, [])
    }

    func testWithCurlALocalInstallIsAsWithGh() async throws {
        let repo = try makeCheckout(markers: ["bin/package", "install.sh"])
        let runner = FakeRunner(onPath: ["curl", "bash", "git"], replies: [
            ([repo.appendingPathComponent("bin/package").path], FakeReply(effect: Self.writeArchive)),
            (["bash"], FakeReply()),
        ], realGit: true)

        let status = await updater(runner, cwd: scratch.path, temporary: try makeTemporary(), curl: true)
            .run(UpdateOptions(local: true, localPath: repo.path))

        XCTAssertEqual(status, 0)
        XCTAssertEqual(runner.programCalls.map { $0.argv.first }, [repo.appendingPathComponent("bin/package").path, "bash"])
    }

    func testHelpSaysHowAReleaseIsFetched() {
        let gh = updater(FakeRunner()).helpText()
        XCTAssertTrue(gh.hasSuffix("fetched with gh, which must be signed in with access to the repository."), gh)

        let curl = updater(FakeRunner(), curl: true).helpText()
        XCTAssertTrue(curl.hasSuffix("fetched with curl, with no sign-in:"
            + " https://raw.githubusercontent.com/example/example-tool/HEAD/install.sh"), curl)
        XCTAssertFalse(curl.contains("signed in"), curl)
    }

    // MARK: - Either way

    func testHelpPrintsAndRunsNothing() async {
        let runner = FakeRunner()
        let lines = ConsoleLines()
        let status = await updater(runner, lines).run(UpdateOptions(help: true))

        XCTAssertEqual(status, 0)
        XCTAssertEqual(lines.out, updater(runner).helpText())
        XCTAssertEqual(runner.calls, [])
    }

    // MARK: - A local checkout

    func testLocalOutsideAGitRepositoryNamesWhereItLooked() async {
        let plain = scratch.appendingPathComponent("plain")
        try? FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        let runner = FakeRunner(replies: [([], FakeReply())], realGit: true)
        let lines = ConsoleLines()
        let status = await updater(runner, lines).run(UpdateOptions(local: true, localPath: plain.path))

        XCTAssertEqual(status, 1)
        XCTAssertTrue(lines.err.contains("\(plain.path) is not inside a checkout of example-tool"), lines.err)
        XCTAssertTrue(lines.err.contains("bin/package and install.sh"), lines.err)
        XCTAssertEqual(runner.programCalls, [])
    }

    func testLocalOutsideAGitRepositorySaysOnlyItsOwnRefusal() async throws {
        let plain = scratch.appendingPathComponent("plain")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        // The control: git asked loudly, as run asks, says it here.
        let loud = try await stderrDuring {
            _ = try? await ProcessUpdateRunner().run(
                FakeRunner.noConfig + ["git", "-C", plain.path, "rev-parse", "--show-toplevel"],
                stdin: nil, captureStdout: true)
        }
        XCTAssertTrue(loud.contains("not a git repository"), loud)

        let runner = FakeRunner(replies: [([], FakeReply())], realGit: true)
        let lines = ConsoleLines()
        var status: Int32 = 0
        let said = try await stderrDuring {
            status = await self.updater(runner, lines).run(UpdateOptions(local: true, localPath: plain.path))
        }

        XCTAssertEqual(status, 1)
        XCTAssertEqual(lines.err,
                       "Error: \(plain.path) is not inside a checkout of example-tool (no bin/package and install.sh).")
        XCTAssertFalse(said.contains("git"), said)
        XCTAssertFalse(said.contains("fatal"), said)
        XCTAssertEqual(runner.calls.map { [$0.argv.first, $0.argv.last] }, [["git", "--show-toplevel"]])
    }

    /// What reaches this process's stderr, as a child it starts inherits it,
    /// while BODY runs.
    private func stderrDuring(_ body: () async throws -> Void) async throws -> String {
        let file = scratch.appendingPathComponent("stderr-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        let saved = dup(STDERR_FILENO)
        dup2(handle.fileDescriptor, STDERR_FILENO)
        defer {
            dup2(saved, STDERR_FILENO)
            close(saved)
            try? handle.close()
        }
        try await body()
        return try String(contentsOf: file, encoding: .utf8)
    }

    func testLocalInACheckoutWithoutTheMarkersNamesWhereItLooked() async throws {
        let repo = try makeCheckout(markers: ["install.sh"])
        let runner = FakeRunner(replies: [([], FakeReply())], realGit: true)
        let lines = ConsoleLines()
        let status = await updater(runner, lines, cwd: repo.path).run(UpdateOptions(local: true))

        XCTAssertEqual(status, 1)
        XCTAssertTrue(lines.err.contains("\(repo.path) is not inside a checkout of example-tool"), lines.err)
        XCTAssertEqual(runner.programCalls, [])
    }

    func testLocalPackagesTheCheckoutAndInstallsItsArchive() async throws {
        let repo = try makeCheckout(markers: ["bin/package", "install.sh"])
        let nested = repo.appendingPathComponent("src/deep")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let temporary = try makeTemporary()
        let runner = FakeRunner(replies: [
            ([repo.appendingPathComponent("bin/package").path], FakeReply(effect: Self.writeArchive)),
            (["env"], FakeReply(status: 0)),
        ], realGit: true)

        let status = await updater(runner, cwd: nested.path, temporary: temporary)
            .run(UpdateOptions(local: true, preview: true))

        XCTAssertEqual(status, 0)
        let calls = runner.programCalls.map(\.argv)
        XCTAssertEqual(calls.count, 2, "\(calls)")
        guard calls.count == 2 else { return }
        let out = calls[0][3]
        XCTAssertEqual(calls[0], [repo.appendingPathComponent("bin/package").path, "--local", "--out", out])
        XCTAssertEqual(URL(fileURLWithPath: out).deletingLastPathComponent().path, temporary.path)
        XCTAssertEqual(calls[1], ["env", "RK_INSTALL_RERUN=example-tool update --local",
                                  "bash", repo.appendingPathComponent("install.sh").path,
                                  "--from", "\(out)/example-tool-darwin-arm64.tar.gz", "--preview"])
        XCTAssertNil(runner.programCalls[1].stdin)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: temporary.path), [])
    }

    func testLocalTakesAPathAndRemovesItsTemporaryFolderWhenPackagingFails() async throws {
        let repo = try makeCheckout(markers: ["bin/package", "install.sh"])
        let temporary = try makeTemporary()
        let runner = FakeRunner(replies: [
            ([repo.appendingPathComponent("bin/package").path], FakeReply(status: 3, effect: Self.writeArchive)),
            (["bash"], FakeReply()),
        ], realGit: true)

        let status = await updater(runner, cwd: scratch.path, temporary: temporary)
            .run(UpdateOptions(local: true, localPath: repo.path))

        XCTAssertEqual(status, 3)
        XCTAssertEqual(runner.programCalls.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: temporary.path), [])
    }

    func testALocalPreviewOfAPathWithASpaceQuotesItForTheInstaller() async throws {
        let parent = scratch.appendingPathComponent("my apps")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let made = try makeCheckout(markers: ["bin/package", "install.sh"])
        let repo = parent.appendingPathComponent(made.lastPathComponent)
        try FileManager.default.moveItem(at: made, to: repo)
        let runner = FakeRunner(replies: [
            ([repo.appendingPathComponent("bin/package").path], FakeReply(effect: Self.writeArchive)),
            (["env"], FakeReply()),
        ], realGit: true)

        let status = await updater(runner, cwd: scratch.path, temporary: try makeTemporary())
            .run(UpdateOptions(local: true, localPath: repo.path, preview: true))

        XCTAssertEqual(status, 0)
        XCTAssertEqual(runner.programCalls.last.map { Array($0.argv.prefix(2)) },
                       ["env", "RK_INSTALL_RERUN=example-tool update --local '\(repo.path)'"])
    }

    func testALocalInstallWithoutPreviewRunsTheInstallerAsBefore() async throws {
        let repo = try makeCheckout(markers: ["bin/package", "install.sh"])
        let runner = FakeRunner(replies: [
            ([repo.appendingPathComponent("bin/package").path], FakeReply(effect: Self.writeArchive)),
            (["bash"], FakeReply()),
        ], realGit: true)

        let status = await updater(runner, cwd: scratch.path, temporary: try makeTemporary())
            .run(UpdateOptions(local: true, localPath: repo.path, force: true))

        XCTAssertEqual(status, 0)
        XCTAssertEqual(runner.programCalls.last?.argv.first, "bash")
        XCTAssertEqual(runner.programCalls.last?.argv.last, "--force")
    }

    func testLocalWithNoArchiveByItsNameRefusesInOneLineAndInstallsNothing() async throws {
        let repo = try makeCheckout(markers: ["bin/package", "install.sh"])
        let temporary = try makeTemporary()
        let runner = FakeRunner(replies: [
            ([repo.appendingPathComponent("bin/package").path], FakeReply(effect: Self.writeArchives(["something-else.tar.gz"]))),
            (["bash"], FakeReply()),
        ], realGit: true)
        let lines = ConsoleLines()
        let status = await Updater(settings: settings, runner: runner, console: lines.console,
                                   cwd: scratch.path, temporary: temporary)
            .run(UpdateOptions(local: true, localPath: repo.path))

        XCTAssertEqual(status, 1)
        XCTAssertEqual(lines.err, "Error: bin/package wrote no archive named example-tool-darwin-arm64.tar.gz; nothing was installed.")
        XCTAssertEqual(runner.programCalls.count, 1, "\(runner.programCalls)")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: temporary.path), [])
    }

    func testLocalRefusesAnotherAppsCheckoutThoughItHoldsTheMarkers() async throws {
        let cases: [(String, String)] = [
            ("another app's", "RK_REPO=\"example/other-tool\"\nRK_ASSET=\"other-tool-darwin-arm64.tar.gz\"\n"),
            ("the archive alone", "RK_ASSET=\"example-tool-darwin-arm64.tar.gz\"\n"),
            ("the repository alone", "RK_REPO=\"example/example-tool\"\n"),
            ("each inside a longer name", "RK_REPO=\"example/example-tool-extras\"\n"
                + "RK_ASSET=\"example-tool-darwin-arm64.tar.gz.old\"\n"),
            ("nothing", ""),
        ]
        for (what, installSh) in cases {
            let repo = try makeCheckout(markers: ["bin/package", "install.sh"], installSh: installSh)
            let runner = FakeRunner(replies: [
                ([repo.appendingPathComponent("bin/package").path], FakeReply(effect: Self.writeArchive)),
                (["bash"], FakeReply()),
            ], realGit: true)
            let lines = ConsoleLines()
            let status = await updater(runner, lines, cwd: scratch.path)
                .run(UpdateOptions(local: true, localPath: repo.path))

            XCTAssertEqual(status, 1, what)
            XCTAssertEqual(lines.err, "Error: \(repo.path) is not a checkout of example-tool: its install.sh doesn't"
                + " name both example/example-tool and example-tool-darwin-arm64.tar.gz.", what)
            XCTAssertEqual(runner.programCalls, [], what)
        }
    }

    func testLocalTakesAnInstallerThatNamesTheAppInItsOwnWordsOrByAFormerName() async throws {
        for installSh in ["""
            #   gh api -H 'Accept: application/vnd.github.raw' repos/example/example-tool/contents/install.sh | bash
            asset=example-tool-darwin-arm64.tar.gz

            """, """
            RK_REPO="example/its-new-name"
            RK_FORMER_REPOS="example/first-name example/example-tool"
            RK_ASSET="example-tool-darwin-arm64.tar.gz"

            """] {
            let repo = try makeCheckout(markers: ["bin/package", "install.sh", "src/app.swift"], installSh: installSh)
            var marked = settings
            marked.checkoutMarkers = ["bin/package", "install.sh", "src/app.swift"]
            let runner = FakeRunner(replies: [
                ([repo.appendingPathComponent("bin/package").path], FakeReply(effect: Self.writeArchive)),
                (["bash"], FakeReply()),
            ], realGit: true)
            let status = await Updater(settings: marked, runner: runner, console: ConsoleLines().console,
                                       cwd: scratch.path, temporary: try makeTemporary())
                .run(UpdateOptions(local: true, localPath: repo.path))

            XCTAssertEqual(status, 0, installSh)
            XCTAssertEqual(runner.programCalls.count, 2, "\(runner.programCalls)")
        }
    }

    func testANameCountsOnlyAsAWordOfItsOwn() {
        let word = "example/example-tool"
        for text in ["\"example/example-tool\"", "repos/example/example-tool/contents", "example/example-tool",
                     "x=example/example-tool\n", "(example/example-tool)"] {
            XCTAssertTrue(Updater.names(word, in: text), text)
        }
        for text in ["example/example-tool-extras", "myexample/example-tool", "example/example-tool.old",
                     "example/example-tool_2", "", "example/example"] {
            XCTAssertFalse(Updater.names(word, in: text), text)
        }
        XCTAssertTrue(Updater.names(word, in: "example/example-tool-extras example/example-tool"))
        XCTAssertFalse(Updater.names("", in: "anything"))
    }

    func testCheckoutResolvesARelativePathAgainstTheWorkingDirectory() async throws {
        let repo = try makeCheckout(markers: ["bin/package", "install.sh"])
        let runner = FakeRunner(realGit: true)
        let found = await updater(runner, cwd: scratch.path).checkout(repo.lastPathComponent)

        XCTAssertEqual(found?.path, repo.path)
    }

    // MARK: - Help

    func testHelpNamesItsCommandAndRepositoryAndNoOtherTool() {
        let help = updater(FakeRunner()).helpText()
        XCTAssertTrue(help.contains("example-tool update --local [PATH]"), help)
        XCTAssertTrue(help.contains("example/example-tool"), help)
        XCTAssertTrue(help.contains(settings.installs), help)

        var other = settings
        other.command = "other-app update"
        other.repository = "someone/other-app"
        other.installs = "Updates ~/.other-app."
        let otherHelp = Updater(settings: other, runner: FakeRunner()).helpText()
        XCTAssertTrue(otherHelp.contains("other-app update preview"), otherHelp)
        XCTAssertFalse(otherHelp.contains("example"), otherHelp)
    }

    func testHelpNamesTheAppByTheCommandsFirstWordUnlessItHasADisplayName() {
        XCTAssertEqual(updater(FakeRunner()).helpText().split(separator: "\n").first,
                       "example-tool update - Install the latest example-tool, or your local changes")

        var named = settings
        named.displayName = "Example Tool"
        let help = Updater(settings: named, runner: FakeRunner()).helpText()
        XCTAssertEqual(help.split(separator: "\n").first,
                       "example-tool update - Install the latest Example Tool, or your local changes")
        XCTAssertTrue(help.contains("  example-tool update --local [PATH]"), help)
    }

    func testALocalRefusalNamesTheAppByItsDisplayName() async {
        var named = settings
        named.displayName = "Example Tool"
        let plain = scratch.appendingPathComponent("plain")
        try? FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        let lines = ConsoleLines()
        let status = await Updater(settings: named, runner: FakeRunner(realGit: true), console: lines.console,
                                   cwd: scratch.path, temporary: scratch)
            .run(UpdateOptions(local: true, localPath: plain.path))

        XCTAssertEqual(status, 1)
        XCTAssertEqual(lines.err,
                       "Error: \(plain.path) is not inside a checkout of Example Tool (no bin/package and install.sh).")
    }

    func testHelpShowsWhatAnInstallReplacesOnAsManyLinesAsItHolds() {
        var twoLines = settings
        twoLines.installs = "Updates ~/.example-tool and Example Tool.app. A running copy\nis restarted, or the install says to restart it now."
        let help = Updater(settings: twoLines, runner: FakeRunner()).helpText().split(separator: "\n", omittingEmptySubsequences: false)

        let first = help.firstIndex(of: "Updates ~/.example-tool and Example Tool.app. A running copy")
        XCTAssertNotNil(first, "\(help)")
        guard let first else { return }
        XCTAssertEqual(help[first + 1], "is restarted, or the install says to restart it now.")
        XCTAssertEqual(help[first - 1], "")
        XCTAssertEqual(help[first + 2], "")
    }

    func testHelpLinesUpItsColumns() {
        let usage = updater(FakeRunner()).helpText().split(separator: "\n").filter { $0.hasPrefix("  example-tool update") }
        let columns = Set(usage.map { line in
            line.range(of: "   [A-Z]", options: .regularExpression).map { line.distance(from: line.startIndex, to: $0.upperBound) }
        })
        XCTAssertEqual(usage.count, 6)
        XCTAssertEqual(columns.count, 1, "\(usage)")
    }

    // MARK: - Helpers

    private func updater(_ runner: FakeRunner, _ lines: ConsoleLines = ConsoleLines(),
                         cwd: String? = nil, temporary: URL? = nil, curl: Bool = false) -> Updater {
        var settings = settings
        if curl { settings.fetch = .curl }
        return Updater(settings: settings, runner: runner, console: lines.console,
                       cwd: cwd ?? scratch.path, temporary: temporary ?? scratch)
    }

    /// The lines of an assembled install.sh that name the app.
    private static let installShNamingTheApp = """
        RK_TOOL="example-tool"
        RK_REPO="example/example-tool"
        RK_ASSET="example-tool-darwin-arm64.tar.gz"

        """

    /// A git checkout holding each marker, empty but for install.sh, which
    /// holds `installSh`.
    private func makeCheckout(markers: [String], installSh: String = installShNamingTheApp) throws -> URL {
        let repo = scratch.appendingPathComponent("checkout-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        for marker in markers {
            let file = repo.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(marker == "install.sh" ? installSh.utf8 : "".utf8).write(to: file)
        }
        try FileManager.default.copyItem(at: Self.emptyRepository().appendingPathComponent(".git"),
                                         to: repo.appendingPathComponent(".git"))
        return repo
    }

    /// One `git init` for the class; each checkout takes a copy of its `.git`.
    private static func emptyRepository() throws -> URL {
        if let madeRepository { return madeRepository }
        let made = FileManager.default.temporaryDirectory
            .appendingPathComponent("release-update-tests-git-\(UUID().uuidString)")
        let initialised = TestGuard.process()
        initialised.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        initialised.arguments = FakeRunner.noConfig + ["git", "init", "-q", made.path]
        try initialised.run()
        initialised.waitUntilExit()
        XCTAssertEqual(initialised.terminationStatus, 0)
        madeRepository = made
        return made
    }

    private func makeTemporary() throws -> URL {
        let temporary = scratch.appendingPathComponent("tmp")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        return temporary
    }

    /// What a package script leaves in its --out folder.
    private static let writeArchive = writeArchives(["example-tool-darwin-arm64.tar.gz"])

    private static func writeArchives(_ names: [String]) -> @Sendable ([String]) -> Void {
        { argv in
            let out = URL(fileURLWithPath: argv[3])
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            for name in names {
                try? Data("archive".utf8).write(to: out.appendingPathComponent(name))
            }
        }
    }

    private static func realPath(_ path: String) throws -> String {
        guard let resolved = realpath(path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
