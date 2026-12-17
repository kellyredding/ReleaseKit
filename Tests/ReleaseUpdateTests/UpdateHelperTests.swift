import XCTest
@testable import ReleaseUpdate

final class UpdateHelperTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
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

    func testARecordWithoutSettingsOrWithSettingsItCantReadIsRefusedInOneLine() {
        let cases: [(Data, String)] = [
            (Data("not json".utf8), "Error: the install record at /r isn't JSON."),
            (record(nil), "Error: the install record at /r holds no update settings; install a release that ships releasekit-update."),
            (record(#"{"repository": "example/example-tool", "asset": "a", "checkout_markers": ["x"], "installs": "i"}"#),
             "Error: the install record at /r holds update settings releasekit-update can't read: its command is not text."),
            (record(#"{"command": "c", "repository": "r", "asset": "a", "checkout_markers": [], "installs": "i"}"#),
             "Error: the install record at /r holds update settings releasekit-update can't read: its checkout_markers is not a list of text."),
            (record(#"{"command": "c", "repository": "r", "asset": "a", "checkout_markers": ["x"], "installs": "i", "fetch": "ftp"}"#),
             "Error: the install record at /r holds update settings releasekit-update can't read: its fetch is not gh or curl."),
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

    func testWithNoRecordItRefusesInOneLineAndRunsNothing() async {
        let helper = scratch.appendingPathComponent("build/releasekit-update")
        let runner = FakeRunner()
        let lines = ConsoleLines()
        let status = await UpdateHelper.run(executable: helper, arguments: [], runner: runner, console: lines.console)

        XCTAssertEqual(status, 1)
        XCTAssertEqual(lines.err, "Error: there is no install record at \(scratch.path)/installed-manifest.json,"
            + " where releasekit-update reads its settings: it runs from an app's installed bin folder.")
        XCTAssertEqual(runner.calls, [])
    }
}
