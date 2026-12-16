import XCTest

/// The bash half of ReleaseKit, run from `swift test` so one gate covers it:
/// shellcheck over every script, the script specs under test/ (an app on
/// the last minor's settings seeing its output among them), the installer self-test
/// against both stand-ins, and the boundary with its own test.
final class ScriptsTests: XCTestCase {

    func testShellcheckPassesEveryScript() throws {
        let scripts = try Self.files(in: "scripts") + Self.files(in: "bin") + [
            "test/installer", "test/installer-selftest",
            "test/release-core-spec", "test/package-spec", "test/sign-spec", "test/bundle-spec",
            "test/git-credentials-spec", "test/vendor-spec", "test/compat-spec", "test/approval-spec",
            "test/op-ask-spec", "test/install-core-spec", "test/side-by-side-spec", "test/key-source-spec",
            "test/check-tooling-spec", "test/keystore-spec", "test/approval-source-spec",
            "test/privacy-grant-spec",
            "test/update-forward-spec", "test/forwarder", "test/forwarder-spec",
            "test/install-guard-spec",
            "test/gate-record-spec",
            "test/lib/helpers.sh",
            "test/device-push-spec",
            "test/sample-app/install.app.sh", "test/sample-app/bin/package",
            "test/sample-app/bin/release", "test/sample-app/bin/lib/app.sh",
        ]
        try assertPasses(["shellcheck", "-x"] + scripts, missing: "shellcheck is missing. Run: brew install shellcheck")
    }

    func testTheInstallerTestPassesItsSelfTest() throws {
        try assertPasses(["test/installer-selftest"])
    }

    func testReleaseCoreAndPackageCore() throws {
        try assertPasses(["test/release-core-spec"])
    }

    func testPackagingArtifactsAndTheAppsSettings() throws {
        try assertPasses(["test/package-spec"])
    }

    func testAGatesRecordIsWrittenOnlyByAPassAndTrustedOnlyForItsCommit() throws {
        try assertPasses(["test/gate-record-spec"])
    }

    func testSigningAndTheKeySourceHook() throws {
        try assertPasses(["test/sign-spec"])
    }

    func testAPreviewNamesTheCommandThatInstallsIt() throws {
        try assertPasses(["test/install-core-spec"])
    }

    func testAStalePrivacyGrantIsNamedAfterAnInstall() throws {
        try assertPasses(["test/privacy-grant-spec"])
    }

    func testThe1PasswordWaitAlone() throws {
        try assertPasses(["test/op-ask-spec"])
    }

    func testAnInstalledKeySourceLoads() throws {
        try assertPasses(["test/key-source-spec"])
    }

    func testChecksRunSideBySide() throws {
        try assertPasses(["test/side-by-side-spec"])
    }

    func testTheChecksAnAppSharesGuardThisMachinesKeychains() throws {
        try assertPasses(["test/check-tooling-spec"])
    }

    func testABuildForAnotherPlatformSignedWithItsReleaseKey() throws {
        try assertPasses(["test/keystore-spec"])
    }

    func testABundleSignedAndVerifiedWithAThrowawayIdentity() throws {
        try assertPasses(["test/bundle-spec"])
    }

    func testAnInstalledApprovalSourceLoads() throws {
        try assertPasses(["test/approval-source-spec"])
    }

    func testApprovalWordsNameTheAppAsAWordOfItsOwn() throws {
        try assertPasses(["test/approval-spec"])
    }

    func testAnAgentsDeveloperInstallNeverReplacesTheLiveInstall() throws {
        try assertPasses(["test/install-guard-spec"])
    }

    func testGitBorrowsGhsSignInForTheBuildAlone() throws {
        try assertPasses(["test/git-credentials-spec"])
    }

    func testABashAppsUpdateForwardsToTheHelper() throws {
        try assertPasses(["test/update-forward-spec"])
    }

    func testTheForwarderTestHoldsAnAppsUpdateToRule13() throws {
        try assertPasses(["test/forwarder-spec"])
    }

    func testABuildPutOnAClientDeviceOverUSB() throws {
        try assertPasses(["test/device-push-spec"])
    }

    func testVendoring() throws {
        try assertPasses(["test/vendor-spec"])
    }

    func testAnAppOnTheLastMinorsSettingsSeesNoChange() throws {
        try assertPasses(["test/compat-spec"])
    }

    func testTheBoundaryCheckPassesItsOwnTest() throws {
        try assertPasses(["bin/test-check-boundary"])
    }

    func testNothingHereNamesAnAppOrAPerson() throws {
        try assertPasses(["bin/check-boundary"])
    }

    // MARK: - Helpers

    private static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    /// The files directly in a folder of the package, relative to its root.
    private static func files(in folder: String) throws -> [String] {
        let url = packageRoot.appendingPathComponent(folder)
        return try FileManager.default.contentsOfDirectory(atPath: url.path)
            .filter { name in
                var isDirectory: ObjCBool = false
                FileManager.default.fileExists(atPath: url.appendingPathComponent(name).path, isDirectory: &isDirectory)
                return !isDirectory.boolValue
            }
            .sorted()
            .map { "\(folder)/\($0)" }
    }

    /// Runs argv from the package root through env, failing with its output
    /// unless it exits 0; with `missing`, when env can't find the command.
    private func assertPasses(_ argv: [String], missing: String? = nil,
                              file: StaticString = #filePath, line: UInt = #line) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = argv
        process.currentDirectoryURL = Self.packageRoot
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("release-kit-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: output.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: output) }
        let handle = try FileHandle(forWritingTo: output)
        process.standardOutput = handle
        process.standardError = handle
        process.standardInput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try handle.close()
        let text = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        // env exits 127 when it can't find the command.
        if process.terminationStatus == 127, let missing {
            XCTFail(missing, file: file, line: line)
            return
        }
        XCTAssertEqual(process.terminationStatus, 0, "\(argv.joined(separator: " ")):\n\(text)", file: file, line: line)
    }
}
