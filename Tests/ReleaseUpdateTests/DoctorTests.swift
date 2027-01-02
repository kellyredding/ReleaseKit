import CryptoKit
import TestGuard
import XCTest
@testable import ReleaseUpdate

/// `releasekit-update --doctor` on an install laid out in a scratch folder,
/// codesign and lsregister stand-ins answering: nothing of this machine's
/// own installs, signatures or Launch Services is read.
final class DoctorTests: BesideThePoolTestCase {
    private var scratch: URL!
    private var bin: URL { scratch.appendingPathComponent("root/bin") }
    private var apps: URL { scratch.appendingPathComponent("Applications") }
    private var helper: URL { bin.appendingPathComponent("releasekit-update") }
    private let certificate = Data("a stand-in certificate".utf8)
    private var pin: String { Insecure.SHA1.hash(data: certificate).map { String(format: "%02X", $0) }.joined() }

    override func setUpWithError() throws {
        try super.setUpWithError()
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
    /// bin/package writes it, and COMMAND their command, RK_UPDATE_COMMAND;
    /// UPDATE is the whole field in their place, "" leaving it out. SHIPS false
    /// is a release's that ships no helper: neither it nor settings recorded.
    /// DIRTY is a checkout's with changes. REGISTERS is the record's
    /// launch_services, RK_LAUNCH_SERVICES as bin/package writes it; nil, none,
    /// as in a record from before it did.
    private func install(stamp: [String: String]? = nil, pin recordedPin: String? = nil,
                         signing: String? = nil, grants: String? = nil, viewer: Bool = false,
                         displayName: String? = nil, command: String = "example-tool update", update field: String? = nil,
                         ships: Bool = true, dirty: Bool = false, registers: Bool? = nil) throws {
        let settings = ships ? field ?? """
        {"command": "\(command)", "repository": "example/example-tool", "asset": "a.tar.gz", \
        "checkout_markers": ["x"], "installs": "i"\(displayName.map { ", \"display_name\": \"\($0)\"" } ?? "")}
        """ : ""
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
          "dirty": \(dirty),\(signing == "none" ? "" : "\n  \"signing\": \"\(signing)\",")\
        \(recordedPin.map { "\n  \"certificate_sha1\": \"\($0)\"," } ?? "")
          "binaries_sha256":"example-tool:\(sha256(tool))\(ships ? " releasekit-update:\(sha256(update))" : "")",
          "binary_versions": {"example-tool": "0.0.2"},\(grants.map { "\n  \"privacy_grants\": \"\($0)\"," } ?? "")\
        \(registers.map { "\n  \"launch_services\": \($0)," } ?? "")\
        \(settings.isEmpty ? "" : "\n  \"update\": \(settings),")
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
            + " so no signer can be held to it; \(mended())"), lines.out)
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
            "--predicate", "process == \"tccd\" AND (eventMessage CONTAINS \"\(staleLine)\")",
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
            "process == \"tccd\" AND (eventMessage CONTAINS \"\(staleLine)\" OR eventMessage CONTAINS \"\(viewerLine)\")",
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

    /// The half hour is cut at the install: a failure before it is about
    /// another signature.
    func testOnlyAFailureSinceTheInstallIsStale() async throws {
        try install(grants: "full-disk-access")
        let stale = "off  Full Disk Access for Example is stale"
        var (status, lines) = await doctor(runner: runner(logLines: [("2026-12-15 08:00:00.000", staleLine)]))
        XCTAssertEqual(status, 0, lines.out)
        XCTAssertTrue(lines.out.contains("ok   Full Disk Access for Example: no failed match since it was installed,"
            + " in the privacy log's last half hour"), "a failure before the install:\n\(lines.out)")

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
            "off  bin/example-tool: changed since it was installed (its SHA-256 isn't the record's); \(fromCheckout)"),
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
            "off  Example.app is stamped 0.0.1, none (none), not the record's 0.0.2 (0123456789ab); \(fromCheckout)"),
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
        XCTAssertTrue(lines.out.contains("off  Example.app: its signature doesn't verify; \(fromCheckout)"), lines.out)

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

    /// The ending of a line whose damage a plain update calls up to date, for a
    /// record that may be a release's or a clean, signed checkout's.
    private func mended(_ command: String = "example-tool update") -> String {
        "run \(command) --force to install the app again (\(command) --local in the checkout, if it was installed from one)"
    }

    /// The same for a record that can only be a checkout's, as an ad hoc one is.
    private let fromCheckout = "run example-tool update --local in the checkout it was installed from to install the app again"

    /// One off line naming the command that mends it, in the app's own words
    /// for its update, a flag included.
    func testChangedBytesNameTheCommandThatMendsThem() async throws {
        let changed = "changed since it was installed (its SHA-256 isn't the record's)"
        for command in ["example-tool update", "example-tool --update"] {
            for name in ["example-tool", "releasekit-update"] {
                try install(pin: pin, command: command)
                try Data("another build".utf8).write(to: bin.appendingPathComponent(name))
                let (status, lines) = await doctor()
                XCTAssertEqual(status, 1, lines.out)
                XCTAssertTrue(lines.out.contains("off  bin/\(name): \(changed); \(mended(command))\n"), lines.out)
                XCTAssertTrue(lines.out.hasSuffix("1 of 10 checks are off."), lines.out)
            }
        }
    }

    /// No release has uncommitted changes or an ad hoc signature, so such an
    /// install is a checkout's, which --force would replace with a release.
    func testACheckoutsInstallNamesTheCheckoutsCommandAlone() async throws {
        for (signing, dirty) in [("op", true), ("adhoc", false), ("adhoc", true)] {
            try install(pin: signing == "op" ? pin : nil, signing: signing, command: "example-tool update", dirty: dirty)
            try Data("another build".utf8).write(to: bin.appendingPathComponent("example-tool"))
            let (_, lines) = await doctor()
            XCTAssertTrue(lines.out.contains("off  bin/example-tool: changed since it was installed (its SHA-256 isn't the"
                + " record's); \(fromCheckout)\n"), "\(signing), dirty \(dirty):\n\(lines.out)")
            XCTAssertFalse(lines.out.contains("--force"), lines.out)
        }
    }

    /// Everything else an update never looks at ends the same way, and what it
    /// does put back keeps the plain words.
    func testOnlyWhatAnUpdateCallsUpToDateNamesTheForcedOne() async throws {
        let app = apps.appendingPathComponent("Example.app"), plist = app.appendingPathComponent("Contents/Info.plist")
        let tool = bin.appendingPathComponent("example-tool")
        func said(_ line: String, runner: FakeRunner? = nil) async {
            let (_, lines) = await doctor(runner: runner)
            XCTAssertTrue(lines.out.contains("off  \(line)\n"), "\(line)\nin:\n\(lines.out)")
        }
        let command = "example-tool update"
        try install(pin: pin, command: command)
        await said("bin/example-tool: its signature doesn't verify; \(mended())", runner: runner(verifies: 1))
        await said("Example.app: its signature doesn't verify; \(mended())", runner: runner(verifies: 1))
        try FileManager.default.removeItem(at: plist)
        await said("Example.app: not installed at \(app.path); \(mended())")
        try FileManager.default.removeItem(at: app)
        await said("Example.app: not installed at \(app.path); install the app again")
        try install(stamp: ["CFBundleIdentifier": "com.example.other"], pin: pin, command: command)
        await said("Example.app at \(app.path) isn't the record's com.example.example-tool; \(mended())")
        try install(stamp: ["CFBundleIdentifier": "com.example.example-tool"], pin: pin, command: command)
        await said("Example.app is stamped none, none (none), not the record's 0.0.2 (0123456789ab); \(mended())")
        try install(pin: pin, grants: "a-new-grant", command: command)
        await said("the install record names a privacy grant ReleaseKit doesn't know, a-new-grant; \(mended())")
        try install(pin: "not a certificate", command: command)
        await said("the install record's certificate_sha1 isn't a certificate's SHA-1, so no signer can be held to it; \(mended())")

        try install(pin: pin, command: command)
        try FileManager.default.setAttributes([.posixPermissions: 0o111], ofItemAtPath: tool.path)
        await said("bin/example-tool: not installed at \(tool.path); \(mended())")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tool.path)
        await said("bin/example-tool: can't be run, as it has lost its execute permission; install the app again")
        try FileManager.default.removeItem(at: tool)
        await said("bin/example-tool: not installed at \(tool.path); install the app again")
    }

    /// What an update installs again, the doctor never calls ok: a link, even
    /// to the very build the record names, a folder and a pipe. None is handed
    /// to codesign, which never returns from a pipe.
    func testSomethingElseWhereAProgramBelongsIsOffAndItsSignatureUnasked() async throws {
        let tool = bin.appendingPathComponent("example-tool"), kept = scratch.appendingPathComponent("kept")
        try FileManager.default.moveItem(at: tool, to: kept)
        let shapes: [(String, () throws -> Void)] = [
            ("a link", { try FileManager.default.createSymbolicLink(at: tool, withDestinationURL: kept) }),
            ("a folder", { try FileManager.default.createDirectory(at: tool, withIntermediateDirectories: false) }),
            ("a pipe", { XCTAssertEqual(mkfifo(tool.path, 0o755), 0) }),
        ]
        for (what, make) in shapes {
            try make()
            let fake = runner()
            let (status, lines) = await doctor(runner: fake)
            XCTAssertEqual(status, 1, "\(what):\n\(lines.out)")
            XCTAssertTrue(lines.out.contains("off  bin/example-tool: something else is at \(tool.path), not the file"
                + " installed there; install the app again\n"), "\(what):\n\(lines.out)")
            XCTAssertFalse(fake.calls.contains { $0.argv.first == "codesign" && $0.argv.last == tool.path }, what)
            try FileManager.default.removeItem(at: tool)
        }
    }

    func testAHelperWithoutItsExecutePermissionIsOff() async throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: helper.path)
        let (status, lines) = await doctor()
        XCTAssertEqual(status, 1, lines.out)
        XCTAssertTrue(lines.out.contains("off  bin/releasekit-update: can't be run, as it has lost its execute permission;"
            + " install the app again\n"), lines.out)
        XCTAssertTrue(lines.out.hasSuffix("1 of 10 checks are off."), lines.out)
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

    /// An app whose installer registers no bundle (RK_LAUNCH_SERVICES false)
    /// hears nothing of its own registration; one that does, or whose record
    /// is from before bin/package wrote which, is held to it.
    func testOnlyAnAppWhoseInstallerRegistersBundlesIsHeldToItsRegistration() async throws {
        try install(registers: false)
        let fake = runner(extra: xcodeCopies, registered: false)
        var (status, lines) = await doctor(runner: fake)
        XCTAssertEqual(status, 0, lines.out)
        XCTAssertFalse(lines.out.contains("Launch Services"), lines.out)
        XCTAssertTrue(lines.out.hasSuffix("All 8 checks are ok."), lines.out)
        XCTAssertFalse(fake.calls.contains { $0.argv.count > 1 && $0.argv[1] == "-u" }, "nothing is unregistered")

        for registers in [true, nil] {
            try install(registers: registers)
            (status, lines) = await doctor(runner: runner(registered: false))
            XCTAssertEqual(status, 1, lines.out)
            XCTAssertTrue(lines.out.contains("off  Launch Services: Example.app isn't registered at"), lines.out)
            (status, lines) = await doctor()
            XCTAssertEqual(status, 0, lines.out)
            XCTAssertTrue(lines.out.contains("ok   Launch Services: Example.app is registered at"), lines.out)
        }
    }

    /// macOS registers an app itself once it is opened, whatever its installer
    /// does, and an Xcode build's copy can then open in its place all the same.
    func testAnUnregisteringAppMacOSRegisteredStillLosesItsXcodeCopies() async throws {
        try install(registers: false)
        let fake = runner(extra: xcodeCopies)
        let (status, lines) = await doctor(runner: fake)
        XCTAssertEqual(status, 0, lines.out)
        XCTAssertEqual(fake.calls.filter { $0.argv.count > 1 && $0.argv[1] == "-u" }.count, 2, lines.out)
        XCTAssertTrue(lines.out.contains("ok   Launch Services: no other copy of com.example.example-tool"), lines.out)
        XCTAssertFalse(lines.out.contains("Example.app is registered at"), lines.out)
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

    /// What mends a record the app's own update can't read its settings from.
    private let withInstallScript = "install the app again with its install.sh, as its update needs that record"

    /// The installer judges a record as the doctor does: each of
    /// fixtures/install-record is what install-core-record-spec holds the
    /// installer to finding it.
    func testEachRecordIsJudgedAsTheInstallerJudgesIt() async throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("test/fixtures/install-record")
        let recordURL = scratch.appendingPathComponent("root/installed-manifest.json")
        for (kind, sound) in [("sound", true), ("damaged", false)] {
            let names = try FileManager.default.contentsOfDirectory(atPath: fixtures.appendingPathComponent(kind).path)
            XCTAssertFalse(names.isEmpty, kind)
            for name in names {
                try Data(contentsOf: fixtures.appendingPathComponent("\(kind)/\(name)")).write(to: recordURL)
                let findings = await Doctor.check(executable: helper, options: DoctorOptions(), home: "/nowhere",
                                                  runner: runner(), installOwnsPrivacy: false)
                XCTAssertEqual(findings.first?.ok, sound, "\(kind)/\(name)")
                guard !sound else { continue }
                XCTAssertEqual(findings, [.off("the install record at \(recordURL.path) isn't one ReleaseKit wrote;"
                    + " \(withInstallScript)")], name)
            }
        }
    }

    /// A record whose update settings can still be read is the update's to mend.
    func testADamagedRecordTheUpdateCanStillReadSaysToInstallAgain() async throws {
        let recordURL = scratch.appendingPathComponent("root/installed-manifest.json")
        try Data(#"{"commit": "0123456789ab", "update": {"command": "example-tool update", "repository": "example/example-tool", "asset": "a.tar.gz", "checkout_markers": ["x"], "installs": "i"}}"#.utf8)
            .write(to: recordURL)
        let (status, lines) = await doctor()
        XCTAssertEqual(status, 1)
        XCTAssertEqual(lines.out, """
        off  the install record at \(recordURL.path) isn't one ReleaseKit wrote; install the app again
        1 of 1 checks are off.
        """)
    }

    /// What mends a record damaged in its update settings alone.
    private let withForce = "install the app again with its install.sh --force, as its update needs that record"

    /// The update's own reading of its settings is the doctor's, so its refusal
    /// is the doctor's line, whatever is wrong; every other check still runs.
    func testDamagedUpdateSettingsAreOffInTheUpdatesOwnWords() async throws {
        let recordURL = scratch.appendingPathComponent("root/installed-manifest.json")
        func with(_ changes: [String: Any?]) throws -> String {
            var settings: [String: Any] = ["command": "example-tool update", "repository": "example/example-tool",
                                           "asset": "a.tar.gz", "checkout_markers": ["x"], "installs": "i"]
            for (key, value) in changes { settings[key] = value }
            return String(decoding: try JSONSerialization.data(withJSONObject: settings), as: UTF8.self)
        }
        let cases: [(field: String, what: String)] = [
            ("", "no update settings, though its release ships releasekit-update"),
            (#""text""#, "its update is not an object"),
            ("null", "its update is not an object"),
            (try with(["command": nil]), "its command is not text"),
            (try with(["repository": ""]), "its repository is not text"),
            (try with(["asset": 7]), "its asset is not text"),
            (try with(["installs": ["i"]]), "its installs is not text"),
            (try with(["checkout_markers": [String]()]), "its checkout_markers is not a list of text"),
            (try with(["checkout_markers": "x"]), "its checkout_markers is not a list of text"),
            (try with(["fetch": "ftp"]), "its fetch is not gh or curl"),
            (try with(["display_name": ""]), "its display_name is not text"),
        ]
        for (field, what) in cases {
            try install(pin: pin, update: field)
            let (status, lines) = await doctor()
            XCTAssertEqual(status, 1, field)
            let said = lines.out.components(separatedBy: "\n")
            XCTAssertEqual(said.first, "ok   the install record: \(recordURL.path), 0.0.2 (0123456789ab)", field)
            let holds = field.isEmpty ? "holds \(what)" : "holds update settings releasekit-update can't read: \(what)"
            let line = "the install record at \(recordURL.path) \(holds); \(withForce)"
            XCTAssertEqual(said.dropFirst().first, "off  \(line)", field)
            XCTAssertEqual(said.last, "1 of 11 checks are off.", field)

            let refused = ConsoleLines()
            let update = await UpdateHelper.run(executable: helper, arguments: ["--force"], runner: FakeRunner(),
                                                console: refused.console, home: "/nowhere")
            XCTAssertEqual(update, 1, field)
            XCTAssertEqual(refused.err, "Error: \(line).", field)
        }
    }

    /// With settings no update can start on, no line sends a person to one,
    /// though the command itself can still be read.
    func testNoLineNamesAnUpdateThatCantStart() async throws {
        let app = apps.appendingPathComponent("Example.app"), tool = bin.appendingPathComponent("example-tool")
        let broken = #"{"command": "example-tool update"}"#
        func said(_ line: String, runner: FakeRunner? = nil) async {
            let (_, lines) = await doctor(runner: runner)
            XCTAssertTrue(lines.out.contains("off  \(line); \(withForce)\n"), "\(line)\nin:\n\(lines.out)")
            for text in lines.out.components(separatedBy: "\n") where text.contains("example-tool update")
                || text.hasSuffix("install the app again") { XCTFail(text) }
        }
        for signing in ["op", "adhoc"] {
            let pin = signing == "op" ? self.pin : nil
            try install(pin: pin, signing: signing, grants: "a-new-grant", update: broken)
            await said("the install record names a privacy grant ReleaseKit doesn't know, a-new-grant")
            await said("bin/example-tool: its signature doesn't verify", runner: runner(verifies: 1))
            await said("Example.app: its signature doesn't verify", runner: runner(verifies: 1))
            try Data("another build".utf8).write(to: tool)
            await said("bin/example-tool: changed since it was installed (its SHA-256 isn't the record's)")
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tool.path)
            await said("bin/example-tool: can't be run, as it has lost its execute permission")
            try FileManager.default.removeItem(at: tool)
            await said("bin/example-tool: not installed at \(tool.path)")
            try FileManager.default.createDirectory(at: tool, withIntermediateDirectories: false)
            await said("bin/example-tool: something else is at \(tool.path), not the file installed there")
            try FileManager.default.removeItem(at: tool)
            try install(stamp: ["CFBundleIdentifier": "com.example.other"], pin: pin, signing: signing, update: broken)
            await said("Example.app at \(app.path) isn't the record's com.example.example-tool")
            try install(stamp: ["CFBundleIdentifier": "com.example.example-tool"], pin: pin, signing: signing, update: broken)
            await said("Example.app is stamped none, none (none), not the record's 0.0.2 (0123456789ab)")
            try FileManager.default.removeItem(at: app.appendingPathComponent("Contents/Info.plist"))
            await said("Example.app: not installed at \(app.path)")
            try FileManager.default.removeItem(at: app)
            await said("Example.app: not installed at \(app.path)")
        }
        try install(pin: "not a certificate", update: broken)
        await said("the install record's certificate_sha1 isn't a certificate's SHA-1, so no signer can be held to it")
    }

    /// A release that ships no helper records no settings, which is no damage.
    func testARecordOfAReleaseThatShipsNoHelperIsOkWithoutSettings() async throws {
        try install(pin: pin, ships: false)
        var (status, lines) = await doctor()
        XCTAssertEqual(status, 0, lines.out)
        XCTAssertTrue(lines.out.hasSuffix("All 8 checks are ok."), lines.out)
        try Data("another build".utf8).write(to: bin.appendingPathComponent("example-tool"))
        (status, lines) = await doctor()
        XCTAssertEqual(status, 1, lines.out)
        XCTAssertTrue(lines.out.contains("off  bin/example-tool: changed since it was installed (its SHA-256 isn't the"
            + " record's); install the app again\n"), lines.out)
        XCTAssertTrue(lines.out.hasSuffix("1 of 8 checks are off."), lines.out)
    }

    func testARecordThatCantBeReadIsNotSaidToBeNone() async throws {
        let recordURL = scratch.appendingPathComponent("root/installed-manifest.json")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: recordURL.path)
        let (status, lines) = await doctor()
        XCTAssertEqual(status, 1)
        XCTAssertEqual(lines.out, """
        off  the install record at \(recordURL.path) can't be read; \(withInstallScript)
        1 of 1 checks are off.
        """)
    }

    func testNoRecordIsTheOnlyLine() async throws {
        try FileManager.default.removeItem(at: scratch.appendingPathComponent("root/installed-manifest.json"))
        let (status, lines) = await doctor()
        XCTAssertEqual(status, 1)
        XCTAssertEqual(lines.out, """
        off  the install record: there is none at \(scratch.path)/root/installed-manifest.json; \(withInstallScript)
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

    /// The doctor on this install with HOME as given, the scratch folder's own
    /// path unless said, its bundles in HOME's Applications.
    private func doctorAtHome(_ home: String? = nil, _ words: [String] = [],
                              runner: FakeRunner? = nil) async -> (Int32, ConsoleLines) {
        let lines = ConsoleLines()
        let status = await UpdateHelper.run(executable: helper, arguments: ["--doctor"] + words,
                                            runner: runner ?? self.runner(), console: lines.console,
                                            home: home ?? scratch.path)
        return (status, lines)
    }

    /// People paste a doctor's output where anyone reads it: no line shows
    /// HOME's path, and what the doctor reads and passes on keeps it.
    func testTheHomeFolderIsPrintedAsTildeAndPassedOnInFull() async throws {
        let fake = runner()
        var (status, lines) = await doctorAtHome(runner: fake)
        XCTAssertEqual(status, 0, lines.out)
        XCTAssertTrue(lines.out.hasPrefix("ok   the install record: ~/root/installed-manifest.json, 0.0.2 (0123456789ab)\n"),
                      lines.out)
        XCTAssertTrue(lines.out.contains("ok   Launch Services: Example.app is registered at ~/Applications/Example.app\n"),
                      lines.out)
        XCTAssertFalse(lines.out.contains(scratch.path), lines.out)
        for path in ["\(bin.path)/example-tool", "\(bin.path)/releasekit-update", "\(apps.path)/Example.app"] {
            XCTAssertTrue(fake.calls.contains { $0.argv.starts(with: ["codesign", "--verify"]) && $0.argv.last == path }, path)
        }

        let kept = scratch.appendingPathComponent("src/example/Build/Products/Release/Example.app")
        try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
        let copies = runner(version: "\(scratch.path)/src/example-tool 0.0.1", extra: """
        --------------------------------------------------------------------------------
        bundle id:                  Example (0x3d1)
        path:                       \(kept.path) (0x3d2)
        identifier:                 com.example.example-tool
        --------------------------------------------------------------------------------
        bundle id:                  Example (0x3e1)
        path:                       \(scratch.path)/Old/Example.app (0x3e2)
        identifier:                 com.example.example-tool
        --------------------------------------------------------------------------------
        bundle id:                  Example (0x3f1)
        path:                       \(scratch.path)2/Example.app (0x3f2)
        identifier:                 com.example.example-tool
        """, unregisters: 1)
        try FileManager.default.removeItem(at: bin.appendingPathComponent("releasekit-update"))
        (status, lines) = await doctorAtHome(runner: copies)
        XCTAssertEqual(status, 1, lines.out)
        for line in ["bin/releasekit-update: not installed at ~/root/bin/releasekit-update; install the app again",
                     "bin/example-tool --version says '~/src/example-tool 0.0.1', not the record's 0.0.2",
                     "Launch Services: ~/src/example/Build/Products/Release/Example.app, an Xcode build's copy of"
                        + " com.example.example-tool, couldn't be unregistered; remove it, or run lsregister -u on it",
                     "Launch Services knows other copies of com.example.example-tool, which open in its place:"
                        + " ~/Old/Example.app, \(scratch.path)2/Example.app; remove each, or unregister it with lsregister -u"] {
            XCTAssertTrue(lines.out.contains("off  \(line)\n"), "\(line)\nin:\n\(lines.out)")
        }
        XCTAssertTrue(copies.calls.contains { $0.argv == ["/fake/bin/lsregister", "-u", kept.path] })

        (status, lines) = await doctorAtHome(nil, ["\(scratch.path)/Applications"])
        XCTAssertEqual(status, 2)
        XCTAssertTrue(lines.err.hasPrefix("releasekit-update: Unknown doctor option '~/Applications'\n"), lines.err)
    }

    /// The doctor's line for damaged settings is shortened; the update's
    /// refusal, in the same words, keeps the path in full.
    func testTheUpdatesOwnRefusalKeepsThePathInFull() async throws {
        try install(pin: pin, update: "null")
        let damaged = "installed-manifest.json holds update settings releasekit-update can't read: its update is not an"
            + " object; \(withForce)"
        let (_, lines) = await doctorAtHome()
        XCTAssertTrue(lines.out.contains("off  the install record at ~/root/\(damaged)\n"), lines.out)
        let refused = ConsoleLines()
        _ = await UpdateHelper.run(executable: helper, arguments: ["--force"], runner: FakeRunner(),
                                   console: refused.console, home: scratch.path)
        XCTAssertEqual(refused.err, "Error: the install record at \(scratch.path)/root/\(damaged).")
    }

    /// HOME reached through a link, whose real path the record's is, and a
    /// path Launch Services gives with links the doctor's own leaves out.
    func testAHomeReachedThroughALinkIsPrintedAsTildeEitherWay() async throws {
        let link = scratch.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: scratch)
        let real = try XCTUnwrap(realpath(scratch.path, nil).map { path in
            defer { free(path) }
            return String(cString: path)
        })
        let (status, lines) = await doctorAtHome(link.path, runner: runner(extra: """
        --------------------------------------------------------------------------------
        bundle id:                  Example (0x3e1)
        path:                       \(real)/Old/Example.app (0x3e2)
        identifier:                 com.example.example-tool
        """))
        XCTAssertEqual(status, 1, lines.out)
        for said in ["the install record: ~/root/", "is registered at ~/Applications/", "in its place: ~/Old/Example.app;"] {
            XCTAssertTrue(lines.out.contains(said), "\(said) in:\n\(lines.out)")
        }
        XCTAssertFalse(lines.out.contains(scratch.path), lines.out)
    }

    func testOnlyHomeAndWhatIsInsideItIsShortened() {
        for (text, said) in [
            ("/homes/example", "~"),
            ("/homes/example/a b/c", "~/a b/c"),
            ("at /homes/example, /homes/example/x; done", "at ~, ~/x; done"),
            ("'/homes/example/x'", "'~/x'"),
            ("/homes/example2/x", "/homes/example2/x"),
            ("/homes/example.old/x", "/homes/example.old/x"),
            ("/homes/example-old", "/homes/example-old"),
            ("/homes/example two/x", "/homes/example two/x"),
            ("/Volumes/Backup/homes/example/x", "/Volumes/Backup/homes/example/x"),
            ("/Volumes/Backup (1)/homes/example/x", "/Volumes/Backup (1)/homes/example/x"),
        ] {
            for home in ["/homes/example", "/homes/example/"] { XCTAssertEqual(Doctor.said(text, home: home), said) }
        }
        XCTAssertEqual(Doctor.said("/homes/exampleXold/x", home: "/homes/example.old"), "/homes/exampleXold/x")
        for home in ["", "/", "homes/example"] {
            XCTAssertEqual(Doctor.said("/homes/example/x", home: home), "/homes/example/x", home)
        }
    }

    /// A command to paste runs as it is printed, whatever way it holds HOME's
    /// path: a shell expands no ~ in quotes or within a word.
    func testACommandToPasteStillRunsAsPrinted() async throws {
        let tool = scratch.appendingPathComponent("My Tools/example-tool")
        try FileManager.default.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/bash\nprintf '%s\\n' \"$@\" >\"$HOME/ran\"\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let escaped = tool.path.replacingOccurrences(of: " ", with: "\\ ")
        for command in ["\"\(tool.path)\" update", "'\(tool.path)' update", "\(escaped) update",
                        "\"\(tool.path)\" --root=\(scratch.path)/root"] {
            let quoted = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            try install(pin: pin, command: quoted)
            try Data("another build".utf8).write(to: bin.appendingPathComponent("example-tool"))
            let (_, lines) = await doctorAtHome()
            XCTAssertTrue(lines.out.hasPrefix("ok   the install record: ~/root/"), lines.out)
            let line = try XCTUnwrap(lines.out.components(separatedBy: "\n").first { $0.hasPrefix("off  bin/example-tool:") })
            let start = try XCTUnwrap(line.range(of: "; run ")), end = try XCTUnwrap(line.range(of: " to install the app again"))
            let ran = scratch.appendingPathComponent("ran")
            try? FileManager.default.removeItem(at: ran)
            let shell = TestGuard.process(environment: ["HOME": scratch.path, "PATH": "/usr/bin:/bin"])
            shell.executableURL = URL(fileURLWithPath: "/bin/bash")
            shell.arguments = ["-c", String(line[start.upperBound..<end.lowerBound])]
            try shell.run()
            shell.waitUntilExit()
            XCTAssertEqual(shell.terminationStatus, 0, line)
            let word = command.hasSuffix("update") ? "update" : "--root=\(scratch.path)/root"
            XCTAssertEqual(try? String(contentsOf: ran, encoding: .utf8), "\(word)\n--force\n", line)
        }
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
