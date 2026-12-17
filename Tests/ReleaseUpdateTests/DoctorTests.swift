import CryptoKit
import XCTest
@testable import ReleaseUpdate

/// `releasekit-update --doctor` on an install laid out in a scratch folder,
/// codesign and lsregister stand-ins answering: nothing of this machine's
/// own installs, signatures or Launch Services is read.
final class DoctorTests: XCTestCase {
    private var scratch: URL!
    private var bin: URL { scratch.appendingPathComponent("root/bin") }
    private var apps: URL { scratch.appendingPathComponent("Applications") }
    private var helper: URL { bin.appendingPathComponent("releasekit-update") }
    private let certificate = Data("a stand-in certificate".utf8)
    private var pin: String { Insecure.SHA1.hash(data: certificate).map { String(format: "%02X", $0) }.joined() }

    override func setUpWithError() throws {
        let made = FileManager.default.temporaryDirectory
            .appendingPathComponent("release-update-doctor-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        scratch = made.resolvingSymlinksInPath()
        try install()
    }

    override func tearDownWithError() throws {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    /// A local time, as the privacy log shows one.
    private static func at(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: text)!
    }

    private func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// An install of example-tool 0.0.2: its program and helper, the record
    /// as bin/package writes one, and Example.app stamped as it stamps one.
    /// PIN is the record's certificate_sha1, as a build signed with the
    /// release identity records it; nil, none, as an ad hoc build's. SIGNING
    /// is the record's signing, op with a pin and adhoc without one unless
    /// given; "none" leaves it out, as no bin/package record does.
    /// DISPLAYNAME is the update settings' display_name, RK_DISPLAY_NAME as
    /// bin/package writes it; nil leaves the settings out.
    private func install(stamp: [String: String]? = nil, pin recordedPin: String? = nil,
                         signing: String? = nil, grants: String? = nil, viewer: Bool = false,
                         displayName: String? = nil) throws {
        let signing = signing ?? (recordedPin == nil ? "adhoc" : "op")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let tool = Data("the program".utf8), update = Data("the helper".utf8)
        try tool.write(to: bin.appendingPathComponent("example-tool"))
        try update.write(to: helper)
        for name in ["example-tool", "releasekit-update"] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                  ofItemAtPath: bin.appendingPathComponent(name).path)
        }
        let record = """
        {
          "version": "0.0.2",
          "commit": "0123456789ab",
          "dirty": false,\(signing == "none" ? "" : "\n  \"signing\": \"\(signing)\",")\
        \(recordedPin.map { "\n  \"certificate_sha1\": \"\($0)\"," } ?? "")
          "binaries_sha256":"example-tool:\(sha256(tool)) releasekit-update:\(sha256(update))",
          "binary_versions": {"example-tool": "0.0.2"},\(grants.map { "\n  \"privacy_grants\": \"\($0)\"," } ?? "")\
        \(displayName.map { "\n  \"update\": {\"display_name\": \"\($0)\"}," } ?? "")
          "bundles": [
            {"name": "Example.app", "identifier": "com.example.example-tool", "version": "0.0.2", "sha256": "0"}\
        \(viewer ? ",\n    {\"name\": \"Viewer.app\", \"identifier\": \"com.example.viewer\", \"version\": \"0.0.2\", \"sha256\": \"0\"}" : "")
          ]
        }
        """
        let recordURL = scratch.appendingPathComponent("root/installed-manifest.json")
        try Data(record.utf8).write(to: recordURL)
        // Installed at 9:00 that day, local, before every stand-in log line.
        try FileManager.default.setAttributes([.modificationDate: Self.at("2026-12-15 09:00:00")],
                                              ofItemAtPath: recordURL.path)
        let plist = stamp ?? ["CFBundleIdentifier": "com.example.example-tool", "CFBundleShortVersionString": "0.0.2",
                              "CFBundleVersion": "0.0.2", "RKBuildCommit": "0123456789ab"]
        var bundles = [("Example.app", plist)]
        if viewer { bundles.append(("Viewer.app", plist.merging(["CFBundleIdentifier": "com.example.viewer"]) { $1 })) }
        for (name, info) in bundles {
            let contents = apps.appendingPathComponent("\(name)/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
        }
    }

    private let dump = """
    --------------------------------------------------------------------------------
    bundle id:                  Example (0x1a2)
    path:                       /Users/example/Applications/Example.app (0x1a3)
    identifier:                 com.example.other
    --------------------------------------------------------------------------------
    claim id:                   Example (0x1a4)
    bundle:                     Example (0x1a2)
    """

    /// The stand-ins: example-tool says VERSION, codesign verifies as
    /// VERIFIES says and shows the certificate unless ad hoc, and
    /// lsregister's dump lists EXTRA besides an unrelated bundle.
    /// The privacy log as the installer's spec stands it in (privacy-grant-spec):
    /// a header, then LOGLINE as tccd's message; LOGSTATUS non-zero, unreadable.
    private func runner(version: String = "example-tool 0.0.2", verifies: Int32 = 0, adhoc: Bool = false,
                        extra: String = "", logLine: String? = nil, logLines: [(at: String, message: String)] = [],
                        logStatus: Int32 = 0, registered: Bool = true, unregisters: Int32 = 0) -> FakeRunner {
        let certificate = self.certificate
        let installed = registered ? apps.appendingPathComponent("Example.app").path : "/Volumes/Elsewhere/Example.app"
        var log = "Timestamp               Ty Process[PID:TID]\n"
        if let logLine { log += "2026-12-15 10:00:00.000 E  tccd[123:456] \(logLine)\n" }
        for line in logLines { log += "\(line.at) E  tccd[123:456] \(line.message)\n" }
        return FakeRunner(onPath: ["lsregister"], replies: [
            (["/usr/bin/log", "show"], FakeReply(status: logStatus, stdout: logStatus == 0 ? Data(log.utf8) : Data())),
            ([bin.appendingPathComponent("example-tool").path, "--version"], FakeReply(stdout: Data("\(version)\n".utf8))),
            (["codesign", "--verify"], FakeReply(status: verifies)),
            (["codesign", "-d"], FakeReply(effect: { argv in
                guard !adhoc, let prefix = argv.first(where: { $0.hasPrefix("--extract-certificates=") }) else { return }
                try? certificate.write(to: URL(fileURLWithPath: String(prefix.dropFirst("--extract-certificates=".count)) + "0"))
            })),
            (["/fake/bin/lsregister", "-u"], FakeReply(status: unregisters)),
            (["/fake/bin/lsregister", "-dump"], FakeReply(stdout: Data((dump + """

            --------------------------------------------------------------------------------
            bundle id:                  Example (0x2b1)
            path:                       \(installed) (0x2b2)
            identifier:                 com.example.example-tool
            \(extra)
            """).utf8))),
        ])
    }

    private func doctor(_ words: [String] = [], runner: FakeRunner? = nil) async -> (Int32, ConsoleLines) {
        let lines = ConsoleLines()
        let status = await UpdateHelper.run(executable: helper, arguments: ["--doctor", "--apps-dir", apps.path] + words,
                                            runner: runner ?? self.runner(), console: lines.console, home: "/nowhere")
        return (status, lines)
    }

    func testAWholeInstallIsOkEveryLineSaysWhat() async {
        let (status, lines) = await doctor(["--certificate-sha1", pin.lowercased()])
        XCTAssertEqual(status, 0, lines.out)
        XCTAssertEqual(lines.out, """
        ok   the install record: \(scratch.path)/root/installed-manifest.json, 0.0.2 (0123456789ab)
        ok   bin/example-tool: the build the record names
        ok   bin/releasekit-update: the build the record names
        ok   bin/example-tool --version: 0.0.2, as the record says
        ok   Example.app: stamped 0.0.2 (0123456789ab), as the record says
        ok   bin/example-tool: signed by certificate \(pin), the pinned certificate
        ok   bin/releasekit-update: signed by certificate \(pin), the pinned certificate
        ok   Example.app: signed by certificate \(pin), the pinned certificate
        ok   Launch Services: Example.app is registered at \(apps.path)/Example.app
        ok   Launch Services: no other copy of com.example.example-tool
        All 10 checks are ok.
        """)
        XCTAssertEqual(lines.err, "")
    }

    func testWithoutAPinEachSignerIsShownAndNotHeldToOne() async {
        let (status, lines) = await doctor()
        XCTAssertEqual(status, 0, lines.out)
        XCTAssertTrue(lines.out.contains("ok   Example.app: signed by certificate \(pin); no pinned certificate to hold it to"),
                      lines.out)
    }

    func testASignedInstallsRecordedPinHoldsEachSigner() async throws {
        try install(pin: pin)
        var (status, lines) = await doctor()
        XCTAssertEqual(status, 0, lines.out)
        XCTAssertTrue(lines.out.contains("ok   bin/example-tool: signed by certificate \(pin), the pinned certificate"),
                      lines.out)
        XCTAssertTrue(lines.out.contains("ok   Example.app: signed by certificate \(pin), the pinned certificate"),
                      lines.out)

        let other = String(repeating: "B", count: 40)
        try install(pin: other)
        (status, lines) = await doctor()
        XCTAssertEqual(status, 1, lines.out)
        XCTAssertTrue(lines.out.contains(
            "off  bin/example-tool: signed by certificate \(pin), not the pinned certificate \(other)"), lines.out)
        (status, lines) = await doctor(runner: runner(adhoc: true))
        XCTAssertTrue(lines.out.contains("off  Example.app: signed ad hoc, not with the pinned certificate \(other)"),
                      lines.out)
    }

    func testAFlagStillOverridesTheRecordsPin() async throws {
        try install(pin: String(repeating: "B", count: 40))
        let (status, lines) = await doctor(["--certificate-sha1", pin.lowercased()])
        XCTAssertEqual(status, 0, lines.out)
        XCTAssertTrue(lines.out.contains("ok   bin/releasekit-update: signed by certificate \(pin), the pinned certificate"),
                      lines.out)
        XCTAssertFalse(lines.out.contains("BBBB"), lines.out)
    }

    func testAnAdHocInstallReportsNoPin() async throws {
        let (status, lines) = await doctor(runner: runner(adhoc: true))
        XCTAssertEqual(status, 0, lines.out)
        for name in ["bin/example-tool", "bin/releasekit-update", "Example.app"] {
            XCTAssertTrue(lines.out.contains("ok   \(name): signed ad hoc; no pinned certificate to hold it to"), lines.out)
        }
    }

    /// A record ReleaseKit 0.4 wrote for a build signed with the release
    /// identity says so, but holds no pin: whether each signer is the pinned
    /// certificate is unknown, and never ok.
    func testARecordFromBeforeThePinSaysThePinIsUnknownNeverOk() async throws {
        let unknown = "the pin is unknown: the install record, from a release built before ReleaseKit recorded"
            + " pins, holds none, so this signer can't be held to it; update to a release that records one"
        for signing in ["op", "none"] {
            try install(signing: signing)
            var (status, lines) = await doctor()
            XCTAssertEqual(status, 1, lines.out)
            for name in ["bin/example-tool", "bin/releasekit-update", "Example.app"] {
                XCTAssertTrue(lines.out.contains("off  \(name): signed by certificate \(pin), but \(unknown)"),
                              "\(signing):\n\(lines.out)")
            }
            XCTAssertFalse(lines.out.contains("no pinned certificate to hold it to"), lines.out)
            XCTAssertTrue(lines.out.hasSuffix("3 of 10 checks are off."), lines.out)
            (status, lines) = await doctor(runner: runner(adhoc: true))
            XCTAssertTrue(lines.out.contains("off  Example.app: signed ad hoc, and \(unknown)"), lines.out)
        }
        // A pin given in its place holds each signer as ever.
        let (status, lines) = await doctor(["--certificate-sha1", pin])
        XCTAssertEqual(status, 0, lines.out)
        XCTAssertFalse(lines.out.contains("unknown"), lines.out)
    }

    func testARecordedPinThatIsntASHA1IsOff() async throws {
        try install(pin: "not a certificate")
        let (status, lines) = await doctor()
        XCTAssertEqual(status, 1, lines.out)
        XCTAssertTrue(lines.out.contains("off  the install record's certificate_sha1 isn't a certificate's SHA-1,"
            + " so no signer can be held to it; install the app again"), lines.out)
        XCTAssertTrue(lines.out.contains("ok   Example.app: signed by certificate \(pin); no pinned certificate to hold it to"),
                      lines.out)
    }

    private let staleLine = "Failed to match existing code requirement for subject com.example.example-tool"
        + " and service kTCCServiceSystemPolicyAllFiles"

    func testAStaleFullDiskAccessGrantIsOffSayingWhereToRenewIt() async throws {
        try install(grants: "full-disk-access")
        let fake = runner(logLine: staleLine)
        let (status, lines) = await doctor(runner: fake)
        XCTAssertEqual(status, 1, lines.out)
        XCTAssertTrue(lines.out.contains("off  Full Disk Access for Example is stale: macOS no longer matches it to"
            + " Example's signature. Renew it in System Settings › Privacy & Security › Full Disk Access: remove"
            + " Example, add \(apps.path)/Example.app back, and switch it on.\n"), lines.out)
        XCTAssertEqual(fake.calls.filter { $0.argv.first == "/usr/bin/log" }.map(\.argv), [[
            "/usr/bin/log", "show", "--last", "30m", "--style", "compact",
            "--predicate", "process == \"tccd\" AND (eventMessage CONTAINS \"\(staleLine)\" OR eventMessage CONTAINS"
                + " \"Update Access Record: kTCCServiceSystemPolicyAllFiles for com.example.example-tool to \")",
        ]])
        XCTAssertFalse(fake.calls.contains { $0.argv.first == "tccutil" })
    }

    /// The stale line is the installer's, word for word, read from the file
    /// the installer's spec holds it to (test/fixtures/privacy-grant/stale-line,
    /// privacy-grant-spec): the app's name from the record, the bundle's path
    /// with ~ for HOME, and the closing full stop.
    func testAStaleGrantsLineIsTheInstallersWordForWord() async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("test/fixtures/privacy-grant/stale-line")
        let line = try String(contentsOf: fixture, encoding: .utf8).trimmingCharacters(in: .newlines)
        try install(grants: "full-disk-access", displayName: "Example Tool")
        let findings = await Doctor.check(executable: helper, options: DoctorOptions(), home: scratch.path,
                                          runner: runner(logLine: staleLine), installOwnsPrivacy: false)
        XCTAssertTrue(findings.contains(.off(line)), "\(findings)")
    }

    /// A read of the privacy log takes seconds, so it is read once for every
    /// bundle and grant, each judged from that one answer. With more than one
    /// bundle, each goes by its own name, as the installer names it.
    func testThePrivacyLogIsReadOnceForEveryBundle() async throws {
        try install(grants: "full-disk-access", viewer: true, displayName: "Example Tool")
        let viewerLine = staleLine.replacingOccurrences(of: "com.example.example-tool", with: "com.example.viewer")
        let fake = runner(logLine: viewerLine)
        let (status, lines) = await doctor(runner: fake)
        XCTAssertEqual(status, 1, lines.out)
        XCTAssertEqual(fake.calls.filter { $0.argv.first == "/usr/bin/log" }.map(\.argv), [[
            "/usr/bin/log", "show", "--last", "30m", "--style", "compact", "--predicate",
            "process == \"tccd\" AND (eventMessage CONTAINS \"\(staleLine)\" OR eventMessage CONTAINS"
                + " \"Update Access Record: kTCCServiceSystemPolicyAllFiles for com.example.example-tool to \""
                + " OR eventMessage CONTAINS \"\(viewerLine)\" OR eventMessage CONTAINS"
                + " \"Update Access Record: kTCCServiceSystemPolicyAllFiles for com.example.viewer to \")",
        ]])
        XCTAssertTrue(lines.out.contains("ok   Full Disk Access for Example: no failed match"), lines.out)
        XCTAssertTrue(lines.out.contains("off  Full Disk Access for Viewer is stale"), lines.out)
        let (_, unread) = await doctor(runner: runner(logStatus: 1))
        XCTAssertTrue(unread.out.contains("off  Full Disk Access for Example: the privacy log couldn't be read"), unread.out)
        XCTAssertTrue(unread.out.contains("off  Full Disk Access for Viewer: the privacy log couldn't be read"), unread.out)
    }

    func testAGrantTheLogShowsNoFailureForIsOk() async throws {
        try install(grants: "full-disk-access")
        var (status, lines) = await doctor()
        XCTAssertEqual(status, 0, lines.out)
        XCTAssertTrue(lines.out.contains("ok   Full Disk Access for Example: no failed match since it was installed,"
            + " in the privacy log's last half hour"), lines.out)
        (status, lines) = await doctor(runner: runner(logLine: staleLine.replacingOccurrences(
            of: "com.example.example-tool", with: "com.example.other")))
        XCTAssertEqual(status, 0, lines.out)
        (status, lines) = await doctor(runner: runner(logLine: staleLine, logStatus: 1))
        XCTAssertEqual(status, 1, lines.out)
        XCTAssertTrue(lines.out.contains("off  Full Disk Access for Example: the privacy log couldn't be read,"
            + " so a stale grant can't be looked for"), lines.out)
    }

    /// The half hour is cut at the install and at the grant's last renewal,
    /// tccd's update of its record: a failure before either is about another
    /// signature, or a grant renewed since.
    func testOnlyAFailureSinceTheInstallAndTheLastRenewalIsStale() async throws {
        try install(grants: "full-disk-access")
        let renewed = "Update Access Record: kTCCServiceSystemPolicyAllFiles for com.example.example-tool to Allowed"
            + " (System Set) (v1)"
        let stale = "off  Full Disk Access for Example is stale"
        var (status, lines) = await doctor(runner: runner(logLines: [
            ("2026-12-15 10:00:00.000", staleLine), ("2026-12-15 10:05:00.000", renewed)]))
        XCTAssertEqual(status, 0, lines.out)
        XCTAssertTrue(lines.out.contains("ok   Full Disk Access for Example: no failed match since it was renewed,"
            + " in the privacy log's last half hour"), lines.out)

        // Renewed is said only on a renewal the log showed, after the install.
        (status, lines) = await doctor(runner: runner(logLines: [("2026-12-15 08:00:00.000", renewed)]))
        XCTAssertTrue(lines.out.contains("ok   Full Disk Access for Example: no failed match since it was installed,"),
                      "a renewal before the install:\n\(lines.out)")
        (status, lines) = await doctor(runner: runner(logLines: [("2026-12-15 08:00:00.000", staleLine)]))
        XCTAssertTrue(lines.out.contains("ok   Full Disk Access for Example: no failed match since it was installed,"),
                      "no renewal shown:\n\(lines.out)")
        XCTAssertFalse(lines.out.contains("renewed"), lines.out)

        (status, lines) = await doctor(runner: runner(logLines: [
            ("2026-12-15 10:05:00.000", renewed), ("2026-12-15 10:10:00.000", staleLine)]))
        XCTAssertEqual(status, 1, lines.out)
        XCTAssertTrue(lines.out.contains(stale), lines.out)

        (status, lines) = await doctor(runner: runner(logLines: [
            ("2026-12-15 10:00:00.000", staleLine),
            ("2026-12-15 10:05:00.000", renewed.replacingOccurrences(of: "com.example.example-tool", with: "com.example.other")),
        ]))
        XCTAssertTrue(lines.out.contains(stale), "another app's renewal renews nothing here:\n\(lines.out)")

        try FileManager.default.setAttributes([.modificationDate: Self.at("2026-12-15 10:30:00")],
                                              ofItemAtPath: scratch.appendingPathComponent("root/installed-manifest.json").path)
        (status, lines) = await doctor(runner: runner(logLines: [("2026-12-15 10:00:00.000", staleLine)]))
        XCTAssertEqual(status, 0, "a failure before the install:\n\(lines.out)")
        (status, lines) = await doctor(runner: runner(logLines: [("2026-12-15 10:45:00.000", staleLine)]))
        XCTAssertTrue(lines.out.contains(stale), "a failure after the install:\n\(lines.out)")
    }

    /// Run from an install's hook (RK_INSTALL_OWNS_PRIVACY), the doctor leaves
    /// the grants to the install, which says a stale one itself once its hooks
    /// are done: one line on an update, and one read of the log.
    func testADoctorAnInstallRunsLeavesThePrivacyGrantsToIt() async throws {
        try install(grants: "full-disk-access")
        let fake = runner(logLine: staleLine)
        let findings = await Doctor.check(executable: helper, options: DoctorOptions(appsDirectory: apps.path),
                                          home: "/nowhere", runner: fake, installOwnsPrivacy: true)
        XCTAssertFalse(findings.contains { $0.text.contains("Full Disk Access") }, "\(findings)")
        XCTAssertFalse(fake.calls.contains { $0.argv.first == "/usr/bin/log" })
        let alone = await Doctor.check(executable: helper, options: DoctorOptions(appsDirectory: apps.path),
                                       home: "/nowhere", runner: runner(logLine: staleLine), installOwnsPrivacy: false)
        XCTAssertTrue(alone.contains { !$0.ok && $0.text.hasPrefix("Full Disk Access for Example is stale") }, "\(alone)")
    }

    func testNoGrantInTheRecordLeavesTheLogUnasked() async throws {
        let fake = runner(logLine: staleLine)
        let (status, lines) = await doctor(runner: fake)
        XCTAssertEqual(status, 0, lines.out)
        XCTAssertFalse(lines.out.contains("Full Disk Access"), lines.out)
        XCTAssertFalse(fake.calls.contains { $0.argv.first == "/usr/bin/log" })
    }

    func testEachThingOffIsOneOffLineAndExits1() async throws {
        try Data("another build".utf8).write(to: bin.appendingPathComponent("example-tool"))
        var (status, lines) = await doctor()
        XCTAssertEqual(status, 1)
        XCTAssertTrue(lines.out.contains(
            "off  bin/example-tool: changed since it was installed (its SHA-256 isn't the record's); install the app again"),
            lines.out)
        XCTAssertTrue(lines.out.hasSuffix("1 of 10 checks are off."), lines.out)
        try install()

        (status, lines) = await doctor(runner: runner(version: "example-tool 0.0.1"))
        XCTAssertTrue(lines.out.contains("off  bin/example-tool --version says 'example-tool 0.0.1', not the record's 0.0.2"),
                      lines.out)

        try install(stamp: ["CFBundleIdentifier": "com.example.example-tool", "CFBundleShortVersionString": "0.0.1"])
        (status, lines) = await doctor()
        XCTAssertEqual(status, 1)
        XCTAssertTrue(lines.out.contains(
            "off  Example.app is stamped 0.0.1, none (none), not the record's 0.0.2 (0123456789ab); install the app again"),
            lines.out)
        try install()

        (status, lines) = await doctor(["--certificate-sha1", String(repeating: "A", count: 40)])
        XCTAssertTrue(lines.out.contains(
            "off  Example.app: signed by certificate \(pin), not the pinned certificate \(String(repeating: "A", count: 40))"),
            lines.out)
        (status, lines) = await doctor(["--certificate-sha1", pin], runner: runner(adhoc: true))
        XCTAssertTrue(lines.out.contains("off  bin/example-tool: signed ad hoc, not with the pinned certificate \(pin)"),
                      lines.out)
        (status, lines) = await doctor(runner: runner(verifies: 1))
        XCTAssertTrue(lines.out.contains("off  Example.app: its signature doesn't verify; install the app again"), lines.out)

        (status, lines) = await doctor(runner: runner(extra: """
        --------------------------------------------------------------------------------
        bundle id:                  Example (0x3c1)
        path:                       /Applications/Example.app (0x3c2)
        identifier:                 com.example.example-tool
        """))
        XCTAssertEqual(status, 1)
        XCTAssertTrue(lines.out.contains("off  Launch Services knows other copies of com.example.example-tool, which open in"
            + " its place: /Applications/Example.app; remove each, or unregister it with lsregister -u"), lines.out)
    }

    private let xcodeCopies = """
    --------------------------------------------------------------------------------
    bundle id:                  Example (0x3c1)
    path:                       /Users/example/Library/Developer/Xcode/DerivedData/Example-abc/Build/Products/Debug/Example.app (0x3c2)
    identifier:                 com.example.example-tool
    --------------------------------------------------------------------------------
    bundle id:                  Example (0x3d1)
    path:                       /Users/example/src/example/Build/Products/Release/Example.app (0x3d2)
    identifier:                 com.example.example-tool
    """

    func testAnXcodeBuildsCopiesAreUnregisteredAndSaid() async throws {
        let fake = runner(extra: xcodeCopies)
        let (status, lines) = await doctor(runner: fake)
        XCTAssertEqual(status, 0, lines.out)
        let derived = "/Users/example/Library/Developer/Xcode/DerivedData/Example-abc/Build/Products/Debug/Example.app"
        let products = "/Users/example/src/example/Build/Products/Release/Example.app"
        XCTAssertEqual(fake.calls.filter { $0.argv.count > 1 && $0.argv[1] == "-u" }.map(\.argv),
                       [["/fake/bin/lsregister", "-u", derived], ["/fake/bin/lsregister", "-u", products]])
        XCTAssertTrue(lines.out.contains(
            "ok   Launch Services: unregistered \(derived), an Xcode build's copy of com.example.example-tool"), lines.out)
        XCTAssertTrue(lines.out.contains(
            "ok   Launch Services: unregistered \(products), an Xcode build's copy of com.example.example-tool"), lines.out)
        XCTAssertTrue(lines.out.contains("ok   Launch Services: no other copy of com.example.example-tool"), lines.out)
    }

    func testAnXcodeCopyThatWontUnregisterIsOff() async throws {
        let kept = scratch.appendingPathComponent("src/example/Build/Products/Release/Example.app")
        try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
        let (status, lines) = await doctor(runner: runner(extra: """
        --------------------------------------------------------------------------------
        bundle id:                  Example (0x3d1)
        path:                       \(kept.path) (0x3d2)
        identifier:                 com.example.example-tool
        """, unregisters: 1))
        XCTAssertEqual(status, 1, lines.out)
        XCTAssertTrue(lines.out.contains("off  Launch Services: \(kept.path), an Xcode build's copy of"
            + " com.example.example-tool, couldn't be unregistered; remove it, or run lsregister -u on it"), lines.out)
    }

    /// lsregister -u may refuse a path that is no longer there, while Launch
    /// Services keeps listing it: a copy gone from disk can't open in the
    /// app's place, so it is never off, run after run.
    func testAnXcodeCopyGoneFromDiskThatWontUnregisterIsNeverOff() async throws {
        for _ in 1...2 {
            let fake = runner(extra: xcodeCopies, unregisters: 1)
            let (status, lines) = await doctor(runner: fake)
            XCTAssertEqual(status, 0, lines.out)
            for path in ["/Users/example/Library/Developer/Xcode/DerivedData/Example-abc/Build/Products/Debug/Example.app",
                         "/Users/example/src/example/Build/Products/Release/Example.app"] {
                XCTAssertTrue(lines.out.contains("ok   Launch Services: \(path), an Xcode build's copy of"
                    + " com.example.example-tool, is gone from disk, so it can't open in its place"), lines.out)
            }
            XCTAssertEqual(fake.calls.filter { $0.argv.count > 1 && $0.argv[1] == "-u" }.count, 2,
                           "each is still asked to go")
            XCTAssertTrue(lines.out.contains("ok   Launch Services: no other copy of com.example.example-tool"), lines.out)
            XCTAssertFalse(lines.out.contains("off  "), lines.out)
        }
    }

    func testABundleLaunchServicesHasntRegisteredAtItsPathIsOff() async throws {
        let fake = runner(registered: false)
        let (status, lines) = await doctor(runner: fake)
        XCTAssertEqual(status, 1, lines.out)
        XCTAssertTrue(lines.out.contains("off  Launch Services: Example.app isn't registered at \(apps.path)/Example.app,"
            + " so Spotlight and open -a may not find it, and no other copy is unregistered or named; open it once,"
            + " or run lsregister -f on it"), lines.out)
        XCTAssertFalse(fake.calls.contains { $0.argv.count > 1 && $0.argv[1] == "-u" }, "only an Xcode build's copy goes")
    }

    /// Launch Services is the user's, not HOME's: a doctor run on an install
    /// in a sandboxed HOME, which it never registers at its own path, sees the
    /// user's real copies, and neither unregisters nor names one.
    func testASandboxedInstallNotRegisteredAtItsPathLeavesEveryOtherCopyAlone() async throws {
        let sandboxed = runner(extra: xcodeCopies, registered: false)
        var (status, lines) = await doctor(runner: sandboxed)
        XCTAssertEqual(status, 1, lines.out)
        XCTAssertTrue(lines.out.contains("off  Launch Services: Example.app isn't registered at \(apps.path)/Example.app,"
            + " so Spotlight and open -a may not find it, and no other copy is unregistered or named"), lines.out)
        XCTAssertFalse(sandboxed.calls.contains { $0.argv.count > 1 && $0.argv[1] == "-u" }, "nothing is unregistered")
        for named in ["/Volumes/Elsewhere/Example.app", "/DerivedData/", "/Build/Products/", "other copies",
                      "no other copy of", "unregistered /", "lsregister -u"] {
            XCTAssertFalse(lines.out.contains(named), "\(named) in:\n\(lines.out)")
        }
        XCTAssertTrue(lines.out.hasSuffix("1 of 9 checks are off."), lines.out)

        let installed = runner(extra: xcodeCopies)
        (status, lines) = await doctor(runner: installed)
        XCTAssertEqual(status, 0, lines.out)
        XCTAssertEqual(installed.calls.filter { $0.argv.count > 1 && $0.argv[1] == "-u" }.count, 2, lines.out)
        XCTAssertTrue(lines.out.contains("ok   Launch Services: Example.app is registered at \(apps.path)/Example.app"),
                      lines.out)
    }

    func testABundleNotInstalledIsOffAndItsSignerAndCopiesUnasked() async throws {
        try FileManager.default.removeItem(at: apps.appendingPathComponent("Example.app"))
        let (status, lines) = await doctor()
        XCTAssertEqual(status, 1)
        XCTAssertTrue(lines.out.contains("off  Example.app: not installed at \(apps.path)/Example.app; install the app again"),
                      lines.out)
        XCTAssertFalse(lines.out.contains("Launch Services"), lines.out)
    }

    func testNoRecordIsTheOnlyLine() async throws {
        try FileManager.default.removeItem(at: scratch.appendingPathComponent("root/installed-manifest.json"))
        let (status, lines) = await doctor()
        XCTAssertEqual(status, 1)
        XCTAssertEqual(lines.out, """
        off  the install record: there is none at \(scratch.path)/root/installed-manifest.json; install the app again
        1 of 1 checks are off.
        """)
    }

    func testWordsItDoesntTakeExit2WithItsUsage() async {
        for words in [["--sideways"], ["--certificate-sha1", "abc"], ["--apps-dir"]] {
            let lines = ConsoleLines()
            let status = await UpdateHelper.run(executable: helper, arguments: ["--doctor"] + words,
                                                runner: runner(), console: lines.console, home: "/nowhere")
            XCTAssertEqual(status, 2, "\(words)")
            XCTAssertTrue(lines.err.hasSuffix("usage: releasekit-update --doctor [--apps-dir DIR] [--certificate-sha1 SHA1]"),
                          lines.err)
            XCTAssertEqual(lines.out, "")
        }
    }

    func testTheAppsFolderIsHomesApplicationsUnlessGiven() async throws {
        let lines = ConsoleLines()
        _ = await UpdateHelper.run(executable: helper, arguments: ["--doctor"], runner: runner(),
                                   console: lines.console, home: scratch.path)
        XCTAssertTrue(lines.out.contains("ok   Example.app: stamped 0.0.2"), lines.out)
    }

    func testLaunchServicesDumpIsReadBundleByBundle() {
        let found = Doctor.registeredBundles(dump + "\n" + """
        --------------------------------------------------------------------------------
        bundle id:                  Spaced (0x9)
        path:                       /Applications/A Spaced (Name).app (0x10)
        identifier:                 com.example.spaced (0x11)
        """)
        XCTAssertEqual(found.map(\.path), ["/Users/example/Applications/Example.app", "/Applications/A Spaced (Name).app"])
        XCTAssertEqual(found.map(\.identifier), ["com.example.other", "com.example.spaced"])
    }
}
