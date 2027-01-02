import XCTest
@testable import ReleaseUpdate

final class UpdateHelperTests: BesideThePoolTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let made = FileManager.default.temporaryDirectory
            .appendingPathComponent("release-update-helper-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        scratch = made.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    /// A record as bin/package writes one: one field a line, the update
    /// settings one line of JSON.
    private func record(_ update: String?) -> Data {
        var lines = ["  \"version\": \"0.0.1\"", "  \"commit\": \"0123456789ab\"", "  \"dirty\": false"]
        if let update { lines.append("  \"update\": \(update)") }
        return Data("{\n\(lines.joined(separator: ",\n"))\n}\n".utf8)
    }

    private let full = #"{"command": "example-tool update", "repository": "example/example-tool", "asset": "example-tool-darwin-arm64.tar.gz", "checkout_markers": ["bin/package", "install.sh"], "installs": "Updates ~/.example-tool.\nA running copy keeps \"running\".", "fetch": "curl", "display_name": "Example Tool"}"#

    func testTheSettingsAreTheRecordsUpdateField() throws {
        let settings = try UpdateHelper.settings(fromRecord: record(full), at: "/r")
        XCTAssertEqual(settings, UpdateSettings(
            command: "example-tool update", repository: "example/example-tool",
            assetName: "example-tool-darwin-arm64.tar.gz", checkoutMarkers: ["bin/package", "install.sh"],
            installs: "Updates ~/.example-tool.\nA running copy keeps \"running\".", fetch: .curl,
            displayName: "Example Tool"))
    }

    func testFetchAndDisplayNameHaveTheLibrarysDefaults() throws {
        let settings = try UpdateHelper.settings(fromRecord: record(
            #"{"command": "example-tool update", "repository": "example/example-tool", "asset": "a.tar.gz", "checkout_markers": ["bin/package"], "installs": "Updates it."}"#),
            at: "/r")
        XCTAssertEqual(settings.fetch, .gh)
        XCTAssertNil(settings.displayName)
    }

    private let again = "install the app again with its install.sh, as its update needs that record"
    private let forced = "install the app again with its install.sh --force, as its update needs that record"

    /// Settings gone from a record that names the helper are damage; from one
    /// that doesn't, the release never shipped it.
    func testARecordWithoutSettingsOrWithSettingsItCantReadIsRefusedInOneLine() {
        let unread = "Error: the install record at /r holds update settings releasekit-update can't read:"
        let cases: [(Data, String)] = [
            (Data("not json".utf8), "Error: the install record at /r isn't JSON; \(again)."),
            (record(nil), "Error: the install record at /r holds no update settings; install a release that ships releasekit-update."),
            (Data(#"{"version": "0.0.1", "binaries_sha256": "example-tool:0 releasekit-update:0"}"#.utf8),
             "Error: the install record at /r holds no update settings, though its release ships releasekit-update; \(forced)."),
            (record("[]"), "\(unread) its update is not an object; \(forced)."),
            (record(#"{"repository": "example/example-tool", "asset": "a", "checkout_markers": ["x"], "installs": "i"}"#),
             "\(unread) its command is not text; \(forced)."),
            (record(#"{"command": "c", "repository": "r", "asset": "", "checkout_markers": ["x"], "installs": "i"}"#),
             "\(unread) its asset is not text; \(forced)."),
            (record(#"{"command": "c", "repository": "r", "asset": "a", "checkout_markers": [], "installs": "i"}"#),
             "\(unread) its checkout_markers is not a list of text; \(forced)."),
            (record(#"{"command": "c", "repository": "r", "asset": "a", "checkout_markers": ["x"], "installs": "i", "fetch": "ftp"}"#),
             "\(unread) its fetch is not gh or curl; \(forced)."),
        ]
        for (data, said) in cases {
            XCTAssertThrowsError(try UpdateHelper.settings(fromRecord: data, at: "/r")) { error in
                XCTAssertEqual("\(error)", said)
                XCTAssertFalse("\(error)".contains("\n"))
            }
        }
    }

    func testTheRecordIsBesideTheBinFolderTheHelperIsInLinksResolved() throws {
        let bin = scratch.appendingPathComponent(".example-tool/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let helper = bin.appendingPathComponent("releasekit-update")
        try Data().write(to: helper)
        let elsewhere = scratch.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let link = elsewhere.appendingPathComponent("releasekit-update")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: helper)

        let expected = scratch.appendingPathComponent(".example-tool/installed-manifest.json").path
        XCTAssertEqual(UpdateHelper.record(besideExecutable: helper).path, expected)
        XCTAssertEqual(UpdateHelper.record(besideExecutable: link).path, expected)
    }

    func testItRunsTheUpdateCommandWithTheRecordsSettings() async throws {
        let bin = scratch.appendingPathComponent(".example-tool/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try record(full).write(to: scratch.appendingPathComponent(".example-tool/installed-manifest.json"))
        let helper = bin.appendingPathComponent("releasekit-update")

        let lines = ConsoleLines()
        let help = await UpdateHelper.run(executable: helper, arguments: ["help"], runner: FakeRunner(), console: lines.console)
        XCTAssertEqual(help, 0)
        XCTAssertTrue(lines.out.hasPrefix("example-tool update - Install the latest Example Tool, or your local changes"), lines.out)
        XCTAssertTrue(lines.out.contains("\nUpdates ~/.example-tool.\nA running copy keeps \"running\".\n"), lines.out)

        let asked = ConsoleLines()
        let version = await UpdateHelper.run(executable: helper, arguments: ["--version"], runner: FakeRunner(), console: asked.console)
        XCTAssertEqual(version, 2, "it has no --version of its own")
        XCTAssertTrue(asked.err.hasPrefix("example-tool: --version needs a version"), asked.err)
    }

    func testTheStartCheckAloneAnswersTheTokenAndDoesNothingElse() async {
        let helper = scratch.appendingPathComponent("build/releasekit-update")
        let runner = FakeRunner()
        let lines = ConsoleLines()
        let status = await UpdateHelper.run(executable: helper, arguments: ["--start-check"], runner: runner,
                                            console: lines.console)

        XCTAssertEqual(status, 0, "answered with no install record beside it")
        XCTAssertEqual(lines.out, "releasekit-update starts")
        XCTAssertEqual(lines.err, "")
        XCTAssertEqual(runner.calls, [])

        let after = ConsoleLines()
        let more = await UpdateHelper.run(executable: helper, arguments: ["--start-check", "--force"], runner: runner,
                                          console: after.console)
        XCTAssertEqual(more, 1, "with another word it is the update's, which finds no record")
        XCTAssertEqual(after.out, "")
    }

    // MARK: - A test's update never replaces the installed app

    /// A stand-in for this account's own home, never the real one, with the
    /// app installed in it as an installer leaves it: its root's bin folder,
    /// the record beside it, and the command linked into .local/bin.
    private func installedHome() throws -> (home: String, root: URL) {
        let home = scratch.appendingPathComponent("stand-in-real-home")
        let root = home.appendingPathComponent(".example-tool")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".local/bin"), withIntermediateDirectories: true)
        try record(full).write(to: root.appendingPathComponent("installed-manifest.json"))
        try Data("the installed build".utf8).write(to: root.appendingPathComponent("bin/example-tool"))
        try Data().write(to: root.appendingPathComponent("bin/releasekit-update"))
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".local/bin/example-tool"),
                                                   withDestinationURL: root.appendingPathComponent("bin/example-tool"))
        return (home.path, root)
    }

    /// A test's copy of a build: a helper with a record of its own beside it,
    /// as a spec lays one out to run the app's update.
    private func testsCopy() throws -> URL {
        let bin = scratch.appendingPathComponent("spec-copy/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try record(full).write(to: scratch.appendingPathComponent("spec-copy/installed-manifest.json"))
        let helper = bin.appendingPathComponent("releasekit-update")
        try Data().write(to: helper)
        return helper
    }

    /// A runner that would fetch and install, recording each call.
    private func installingRunner() -> FakeRunner {
        FakeRunner(onPath: ["curl", "bash"], replies: [
            (["curl"], FakeReply(stdout: Data("echo installing\n".utf8))),
            (["bash"], FakeReply()),
        ])
    }

    private func copyRefusal(_ installed: URL) -> String {
        "Error: this copy of Example Tool, at \(scratch.path)/spec-copy, isn't the install at \(installed.path)"
            + " its update would replace, and HOME is this account's own, as when a test runs a build's update;"
            + " nothing was updated. A test updates only in a sandboxed HOME; to update Example Tool, run"
            + " example-tool update."
    }

    func testATestsCopyUpdatingWithThisAccountsHomeAndNoMarkerIsRefusedBeforeAnything() async throws {
        let (home, root) = try installedHome()
        let helper = try testsCopy()
        let before = try Data(contentsOf: root.appendingPathComponent("installed-manifest.json"))
        for words in [[], ["--force"], ["--version", "0.0.1"], ["preview"], ["--local", scratch.path]] {
            let runner = installingRunner()
            let lines = ConsoleLines()
            let status = await UpdateHelper.run(executable: helper, arguments: words, runner: runner,
                                                console: lines.console, home: home, accountHome: home,
                                                testMarker: false)
            XCTAssertEqual(status, 1, "\(words)")
            XCTAssertEqual(lines.err, copyRefusal(root), "\(words)")
            XCTAssertEqual(lines.out, "", "\(words)")
            XCTAssertEqual(runner.calls, [], "nothing fetched, packaged or installed for \(words)")
        }
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("installed-manifest.json")), before)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("bin/example-tool")),
                       Data("the installed build".utf8))
    }

    func testTheInstalledCopysOwnUpdateGoesOnAsAPersonsOrAnAgentsDoes() async throws {
        let (home, root) = try installedHome()
        let link = scratch.appendingPathComponent("linked-helper")
        try FileManager.default.createSymbolicLink(at: link,
                                                   withDestinationURL: root.appendingPathComponent("bin/releasekit-update"))
        for helper in [root.appendingPathComponent("bin/releasekit-update"), link] {
            let runner = installingRunner()
            let lines = ConsoleLines()
            let status = await UpdateHelper.run(executable: helper, arguments: [], runner: runner,
                                                console: lines.console, home: home, accountHome: home,
                                                testMarker: false)
            XCTAssertEqual(status, 0, lines.err)
            XCTAssertEqual(lines.err, "")
            XCTAssertEqual(runner.calls.map { $0.argv.first }, ["curl", "bash"], "fetched and installed")
        }
    }

    func testATestsCopyPointedAtASandboxedHomeGoesOnMarkerOrNot() async throws {
        let (realHome, _) = try installedHome()
        let helper = try testsCopy()
        let sandbox = scratch.appendingPathComponent("sandbox-home").path
        for marker in [false, true] {
            let runner = installingRunner()
            let lines = ConsoleLines()
            let status = await UpdateHelper.run(executable: helper, arguments: [], runner: runner,
                                                console: lines.console, home: sandbox, accountHome: realHome,
                                                testMarker: marker)
            XCTAssertEqual(status, 0, lines.err)
            XCTAssertEqual(runner.calls.map { $0.argv.first }, ["curl", "bash"])
        }
    }

    func testTheMarkerWithThisAccountsHomeIsRefusedEvenForTheInstalledCopy() async throws {
        let (home, root) = try installedHome()
        let helper = root.appendingPathComponent("bin/releasekit-update")
        for (accountHome, said) in [(Optional(home), home), (nil, home)] {
            let runner = installingRunner()
            let lines = ConsoleLines()
            let status = await UpdateHelper.run(executable: helper, arguments: [], runner: runner,
                                                console: lines.console, home: home, accountHome: accountHome,
                                                testMarker: true)
            XCTAssertEqual(status, 1)
            XCTAssertEqual(lines.err, "Error: RK_SANDBOX is set, so this is a test's update, but HOME (\(said)) is"
                + " this account's own home, or it can't tell; nothing was updated. A test updates only in a"
                + " sandboxed HOME.")
            XCTAssertEqual(runner.calls, [])
        }
    }

    func testWhatChangesNothingOrHasNothingToReplaceGoesOn() async throws {
        let (home, _) = try installedHome()
        let helper = try testsCopy()

        let help = ConsoleLines()
        let helped = await UpdateHelper.run(executable: helper, arguments: ["help"], runner: installingRunner(),
                                            console: help.console, home: home, accountHome: home, testMarker: false)
        XCTAssertEqual(helped, 0, "help changes nothing")
        XCTAssertTrue(help.out.hasPrefix("example-tool update - "), help.out)

        let usage = ConsoleLines()
        let misused = await UpdateHelper.run(executable: helper, arguments: ["now"], runner: installingRunner(),
                                             console: usage.console, home: home, accountHome: home, testMarker: false)
        XCTAssertEqual(misused, 2, "words it doesn't take are the updater's usage error")

        let bare = scratch.appendingPathComponent("bare-home").path
        let runner = installingRunner()
        let uninstalled = await UpdateHelper.run(executable: helper, arguments: [], runner: runner,
                                                 console: ConsoleLines().console, home: bare, accountHome: bare,
                                                 testMarker: false)
        XCTAssertEqual(uninstalled, 0, "the app isn't installed in this home, so there is nothing to replace")
        XCTAssertEqual(runner.calls.map { $0.argv.first }, ["curl", "bash"])

        let unknown = installingRunner()
        let cantTell = await UpdateHelper.run(executable: helper, arguments: [], runner: unknown,
                                              console: ConsoleLines().console, home: home, accountHome: nil,
                                              testMarker: false)
        XCTAssertEqual(cantTell, 0, "with no account home to tell by and no marker, it goes on")
    }

    func testThisAccountsHomeComesFromThePasswordDatabase() {
        let home = TestUpdateGuard.accountHome()
        XCTAssertNotNil(home)
        XCTAssertEqual(home.map { $0.hasPrefix("/") }, true)
    }

    func testWithNoRecordItRefusesInOneLineAndRunsNothing() async {
        let helper = scratch.appendingPathComponent("build/releasekit-update")
        let runner = FakeRunner()
        let lines = ConsoleLines()
        let status = await UpdateHelper.run(executable: helper, arguments: [], runner: runner, console: lines.console)

        XCTAssertEqual(status, 1)
        XCTAssertEqual(lines.err, "Error: there is no install record at \(scratch.path)/installed-manifest.json,"
            + " where releasekit-update reads its settings: it runs from an app's installed bin folder; \(again).")
        XCTAssertEqual(runner.calls, [])
    }

    /// Something there that can't be read is never said to be no record, and
    /// no word given to the update, a forced one's included, gets past it.
    func testARecordThatCantBeReadRefusesSayingSoAndRunsNothing() async throws {
        let helper = scratch.appendingPathComponent("bin/releasekit-update")
        let record = scratch.appendingPathComponent("installed-manifest.json")
        let shapes: [(String, () throws -> Void)] = [
            ("a folder", { try FileManager.default.createDirectory(at: record, withIntermediateDirectories: false) }),
            ("a link to nothing", { try FileManager.default.createSymbolicLink(
                at: record, withDestinationURL: self.scratch.appendingPathComponent("nowhere")) }),
            ("no permission", { FileManager.default.createFile(atPath: record.path, contents: Data("{}".utf8),
                                                               attributes: [.posixPermissions: 0]) }),
        ]
        for (what, make) in shapes {
            try make()
            for words in [[], ["--force"], ["preview"]] {
                let runner = FakeRunner()
                let lines = ConsoleLines()
                let status = await UpdateHelper.run(executable: helper, arguments: words, runner: runner,
                                                    console: lines.console)
                XCTAssertEqual(status, 1, what)
                XCTAssertEqual(lines.err, "Error: the install record at \(record.path) can't be read; \(again).", what)
                XCTAssertEqual(runner.calls, [], what)
            }
            try FileManager.default.removeItem(at: record)
        }
    }
}
