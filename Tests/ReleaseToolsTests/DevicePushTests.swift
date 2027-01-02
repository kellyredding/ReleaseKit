import XCTest
@testable import ReleaseTools

/// A push to a client device, against a made-up adb and apksigner in this process, so no device is reached and
/// nothing is built; then an app's own push script over the kit's, with stand-ins on PATH.
final class DevicePushTests: KitTestCase {
    private let release = String(repeating: "a", count: 64), other = String(repeating: "b", count: 64)

    /// A device bridge, a signer and the app's hooks, and all that was asked of them.
    private final class Stand {
        var devices = "S1\tdevice", theirs: String?, signer: String?, takes: Int32 = 0, opens = "Starting: Intent"
        var builds: () -> Int32 = { 0 }, connects: ((status: Int32, out: String))?
        var asked: [String] = [], said: [String] = []
    }
    private var stand = Stand(), settings = DevicePush.Settings()
    private var artifact: String { "\(folder)/out/app.apk" }

    override func setUpWithError() throws {
        try super.setUpWithError()
        stand = Stand()
        for tool in ["adb", "apksigner"] { chmod(try write("\(folder)/tools/\(tool)", "x"), 0o755) }
        try write("\(folder)/src/Main.kt", "x")
        settings = DevicePush.Settings(["RK_DEVICE_PACKAGE": "com.example.app", "RK_DEVICE_ARTIFACT": "out/app.apk", "RK_KEYSTORE_CERT_SHA256": release, "RK_TOOL": "example-tool"], sources: ["src"])
        stand.builds = { [stand, release, self] in
            stand.signer = stand.signer ?? release
            _ = try? write(artifact, "new")
            return 0
        }
    }
    private func built(at seconds: Int = 3600, signer: String? = nil) throws {
        try write(artifact, "old")
        utimes(artifact, [timeval(tv_sec: time(nil) + seconds, tv_usec: 0), timeval(tv_sec: time(nil) + seconds, tv_usec: 0)])
        stand.signer = signer ?? release
    }

    /// How a push ended: 0, or a status and why.
    private func push(_ more: [String: String] = [:]) -> (status: Int32, why: String?) {
        let stand = stand, connect = stand.connects
        let tool = { (words: [String], shown: Bool) -> Answer? in
            let name = (words[0] as NSString).lastPathComponent, rest = words.dropFirst().joined(separator: " ")
            stand.asked.append("\(name) \(rest)")
            func out(_ text: String, _ status: Int32 = 0) -> Answer { Answer(status: status, out: Bytes(text.utf8)) }
            if name == "apksigner" { return stand.signer.map { out("Signer #1 certificate SHA-256 digest: \($0)\n") } ?? out("", 1) }
            if rest == "devices" { return out("List of devices attached\r\n\(stand.devices.replacingOccurrences(of: ",", with: "\r\n"))\r\n\r\n") }
            if rest.hasSuffix("ro.product.model") { return out("Model X\r\n") }
            if rest.contains(" pm path ") { return stand.theirs == nil ? out("", 1) : out("package:/data/one.apk\r\npackage:/data/two.apk\r\n") }
            if rest.contains(" sha256sum ") { return out("\(stand.theirs ?? "")  /data/one.apk\r\n") }
            if rest.contains(" install ") { XCTAssertTrue(shown); return out("", stand.takes) }
            return out(stand.opens)
        }
        let world = World.made(["PATH": "\(folder)/tools"].merging(more) { $1 }, folder: folder)
        do {
            try DevicePush(settings: settings, hooks: .init(connect: connect.map { found in { found } }, build: { stand.asked.append("build"); return stand.builds() }), world: world, tool: tool, say: { stand.said.append($0) }).run()
            return (0, nil)
        } catch let failed as DevicePush.Failed { return (failed.status, failed.words) } catch { return (1, (error as? Refusal)?.words) }
    }
    private var installs: Bool { stand.asked.contains { $0.contains(" install ") } }
    private let installed = "adb -s S1 install -r out/app.apk", opened = "adb -s S1 shell am start -n com.example.app/.MainActivity"

    func testWhenItBuilds() throws {
        XCTAssertEqual(push().status, 0)
        XCTAssertEqual(stand.asked, ["adb devices", "adb -s S1 shell getprop ro.product.model", "build", "apksigner verify --print-certs out/app.apk", "adb -s S1 shell pm path com.example.app", installed, opened])
        XCTAssertEqual(stand.said, ["== Model X (S1)", "== building example-tool: there is none yet", "== opened example-tool on Model X"])
        func again(_ change: () throws -> Void) throws -> [String] { (stand.asked, stand.said) = ([], []); try change(); XCTAssertEqual(push().status, 0); return stand.said }
        XCTAssertEqual(try again { try built() }[1], "== the build is current")
        XCTAssertTrue(!stand.asked.contains("build") && stand.asked.suffix(2) == [installed, opened])
        XCTAssertEqual(try again { try built(at: -3600) }[1], "== building example-tool: it is older than its sources")
        stand.signer = nil
        XCTAssertEqual(try again { try built(signer: other); stand.builds = { [stand, release, self] in stand.signer = release; _ = try? write(artifact, "new"); return 0 } }[1], "== building example-tool: it isn't signed with the release key")
        // Sources that can't all be looked at: never taken for current.
        try write("\(folder)/src/locked/a", "x")
        chmod("\(folder)/src/locked", 0)
        XCTAssertEqual(try again { try built() }[1], "== building example-tool: its sources couldn't all be looked at, so it may be older than them")
        // A build no release key signs.
        chmod("\(folder)/src/locked", 0o755)
        settings.certificate = "none"
        XCTAssertEqual(try again { try built(signer: other) }[1], "== the build is current")
        XCTAssertFalse(stand.asked.contains { $0.hasPrefix("apksigner") })
    }

    func testABuildThatIsntRight() throws {
        func refused(_ status: Int32, _ why: String, _ builds: @escaping () -> Int32, line: UInt = #line) throws {
            try built(at: -3600)
            (stand.asked, stand.builds) = ([], builds)
            let ended = push()
            XCTAssertTrue(ended.status == status && ended.why == why, "\(ended)", line: line)
            XCTAssertFalse(installs || stand.asked.contains(opened), line: line)
        }
        let unsigned = "the new build isn't signed with the release key, whose certificate is \(release); nothing was installed."
        for signer in [other, nil] { try refused(1, unsigned) { [stand, self] in stand.signer = signer; _ = try? write(artifact, "new"); return 0 } }
        try refused(3, "the build failed (above); nothing was installed.") { 3 }
        XCTAssertFalse(FileManager.default.fileExists(atPath: artifact), "the old one, gone too")
        try refused(1, "the build wrote nothing at out/app.apk; nothing was installed.") { 0 }
    }

    func testTheInstall() throws {
        try built()
        stand.theirs = "2d14f2e7d1ab8d3a1c8a2b25b2d9c9c2"
        XCTAssertEqual(push().status, 0)
        XCTAssertTrue(installs)
        // The device has this very build, by its package's first file alone.
        let ours = RawText.decode(try XCTUnwrap(Programs.run("/usr/bin/shasum", ["-a", "256", artifact])).out).prefix(64)
        (stand.theirs, stand.asked) = (String(ours), [])
        XCTAssertEqual(push().status, 0)
        XCTAssertTrue(!installs && stand.said.contains("== Model X already has this build") && stand.asked.last == opened && stand.asked.contains("adb -s S1 shell sha256sum /data/one.apk"), "\(stand.asked)")
        (stand.theirs, stand.takes, stand.asked) = ("", 7, [])
        XCTAssertTrue(push() == (7, "the device didn't take the build (adb said why, above)."))
        XCTAssertFalse(stand.asked.contains(opened))
        (stand.takes, stand.opens) = (0, "Starting\r\nError type 3\r\nError: Activity class does not exist.\r\n")
        XCTAssertTrue(push() == (1, "the device couldn't open com.example.app/.MainActivity: Error type 3"))
    }

    func testTheDevice() throws {
        func refused(_ devices: String, _ why: String, serial: String = "", line: UInt = #line) {
            (stand.devices, settings.serial, stand.asked) = (devices, serial, [])
            let ended = push()
            XCTAssertTrue(ended.status == 1 && ended.why == why, "\(ended)", line: line)
            XCTAssertEqual(stand.asked, ["adb devices"], line: line)
        }
        refused("", "no device is attached; connect one over USB with USB debugging on, and run this again.")
        refused("S1\toffline", "no device is attached; connect one over USB with USB debugging on, and run this again.")
        refused("S1\tdevice,S2\tdevice", "2 devices are attached (S1 S2); set RK_DEVICE_SERIAL to the one to install on.")
        refused("S1\tdevice", "the device RK_DEVICE_SERIAL names, S2, isn't attached.", serial: "S2")
        let unallowed = "the device S2 hasn't allowed USB debugging from this computer; unlock it, allow it, and run this again."
        refused("S2\tunauthorized", unallowed)
        refused("S1\tdevice,S2\tunauthorized", unallowed, serial: "S2")
        for (devices, serial) in [("S1\toffline,S2\tdevice", ""), ("S1\tdevice,S2\tdevice", "S2")] {
            (stand.devices, settings.serial, stand.asked) = (devices, serial, [])
            XCTAssertEqual(push().status, 0)
            XCTAssertTrue(stand.asked.contains("adb -s S2 install -r out/app.apk"))
        }
        // The app's own hook finds it, and adb's list is never read.
        for (out, name, wireless) in [("192.0.2.5:4123\tExample Client\nmore\n", "Example Client", true), ("x._adb-tls-connect._tcp\n", "x._adb-tls-connect._tcp", true), ("S9\tB\n", "B", false)] {
            (stand.connects, stand.asked, stand.said) = ((0, out), [], [])
            XCTAssertEqual(push().status, 0)
            XCTAssertTrue(stand.said[0].hasPrefix("== \(name) (") && !stand.asked.contains("adb devices"), stand.said[0])
            XCTAssertEqual(stand.said.last == "Turn wireless debugging off on the device when you're done with it.", wireless)
        }
        (stand.connects, stand.asked) = ((5, "x"), [])
        XCTAssertTrue(push() == (5, nil) && stand.asked.isEmpty)
        stand.connects = (0, "\n")
        XCTAssertTrue(push() == (1, "no device was found to install on."))
    }

    func testTheSettings() {
        func faults(_ values: [String: String] = [:], _ without: [String] = [], sources: [String] = ["src"], builds: Bool = true, connects: Bool = false, _ arguments: [String] = []) -> [String] {
            var all = ["RK_DEVICE_PACKAGE": "com.example.app", "RK_DEVICE_ARTIFACT": "a", "RK_DEVICE_CERT_SHA256": "none"].merging(values) { $1 }
            without.forEach { all[$0] = nil }
            return DevicePush.Settings(all, sources: sources).faults(builds: builds, connects: connects, arguments: arguments) { $0 == "src" }
        }
        XCTAssertEqual(faults(), [])
        XCTAssertEqual(faults([:], ["RK_DEVICE_PACKAGE", "RK_DEVICE_ARTIFACT", "RK_DEVICE_CERT_SHA256"], sources: [], builds: false, ["a", "b"]), [
            "RK_DEVICE_PACKAGE is unset: the app's package name on the device", "RK_DEVICE_ARTIFACT is unset: the build's file", "RK_DEVICE_SOURCES is unset: what the build is made from",
            "no release key is pinned: set RK_DEVICE_CERT_SHA256 (or RK_KEYSTORE_CERT_SHA256), or none for a build no release key signs",
            "the app defines no rk_device_build, which builds RK_DEVICE_ARTIFACT", "takes no arguments without rk_device_connect, not: a b"])
        XCTAssertEqual(faults(connects: true, ["a"]), [])
        XCTAssertEqual(faults(["RK_DEVICE_PACKAGE": "a b"]), ["RK_DEVICE_PACKAGE is not a package name: a b", "RK_DEVICE_LAUNCH is not PACKAGE/ACTIVITY: a b/.MainActivity"])
        XCTAssertEqual(faults(["RK_DEVICE_LAUNCH": "x; rm"]), ["RK_DEVICE_LAUNCH is not PACKAGE/ACTIVITY: x; rm"])
        XCTAssertEqual(faults(sources: ["src", "gone"]), ["RK_DEVICE_SOURCES names gone, which isn't there"])
        for bad in ["abc", release.uppercased(), release + "a"] { XCTAssertEqual(faults(["RK_DEVICE_CERT_SHA256": bad]), ["RK_DEVICE_CERT_SHA256 is not a SHA-256 in lower case without colons, nor none"]) }
        let named = ["RK_DEVICE_DISPLAY_NAME": "Client", "RK_DISPLAY_NAME": "App", "RK_TOOL": "tool", "RK_DEVICE_PACKAGE": "p"]
        for (without, name) in [([], "Client"), (["RK_DEVICE_DISPLAY_NAME"], "App"), (["RK_DEVICE_DISPLAY_NAME", "RK_DISPLAY_NAME"], "tool"), (["RK_DEVICE_DISPLAY_NAME", "RK_DISPLAY_NAME", "RK_TOOL"], "p")] {
            XCTAssertEqual(DevicePush.Settings(named.filter { !without.contains($0.key) }, sources: []).name, name)
        }
        XCTAssertEqual(DevicePush.Settings(["RK_DEVICE_CERT_SHA256": "x", "RK_KEYSTORE_CERT_SHA256": "y"], sources: []).certificate, "x")
    }

    func testWhereItsToolsAre() throws {
        for path in ["platform-tools/adb", "build-tools/9.0.0/apksigner", "build-tools/35.0.1/apksigner", "build-tools/35.0.0/apksigner"] { chmod(try write("\(folder)/sdk/\(path)", "x"), 0o755) }
        try write("\(folder)/sdk/build-tools/36.0.0/x", "x")
        func find(_ name: String, _ given: String = "", sdk: String? = "sdk") -> String? {
            DevicePush(settings: settings, hooks: .init(build: { 0 }), world: .made(["PATH": "\(folder)/tools", "ANDROID_HOME": sdk.map { "\(folder)/\($0)" } ?? ""], folder: folder), tool: { _, _ in nil }, say: { _ in }).find(name, given)
        }
        XCTAssertEqual(find("adb"), "\(folder)/sdk/platform-tools/adb")
        XCTAssertEqual(find("apksigner"), "\(folder)/sdk/build-tools/35.0.1/apksigner")
        XCTAssertEqual(find("adb", "\(folder)/tools/adb"), "\(folder)/tools/adb")
        for sdk in [nil, "src"] { XCTAssertEqual(find("adb", sdk: sdk), "\(folder)/tools/adb") }
        XCTAssertNil(find("adb", "/nowhere/adb"))
        settings.adb = "/nowhere/adb"
        XCTAssertTrue(push().why?.hasPrefix("can't find adb, the device bridge, at /nowhere/adb; install the platform tools") == true)
        (settings.adb, settings.apksigner) = ("", "nothing")
        XCTAssertTrue(push().why?.hasPrefix("can't find apksigner, which reads the build's signature, at nothing;") == true)
    }

    /// An app's own push script, vendoring the kit, run from elsewhere.
    func testAnAppsScript() throws {
        let app = "\(folder)/app"
        try FileManager.default.createDirectory(atPath: "\(app)/vendor/ReleaseKit", withIntermediateDirectories: true)
        for name in ["scripts", "bin", "Sources", "Package.swift"] { symlink("\(Self.root)/\(name)", "\(app)/vendor/ReleaseKit/\(name)") }
        try write("\(app)/install.app.sh", "RK_TOOL=example-tool", "RK_DISPLAY_NAME='Example Shared Name'")
        try write("\(app)/a src/Main.kt", "x")
        try write("\(app)/push", "#!/usr/bin/env bash", "set -euo pipefail", "cd \"$(dirname \"$0\")\"", "RK_DEVICE_PACKAGE=com.example.app RK_DEVICE_ARTIFACT=out.apk RK_DEVICE_SOURCES=('a src' push) RK_DEVICE_CERT_SHA256=\"${CERT-none}\"", "[ -z \"${NAMED:-}\" ] || RK_TOOL=$NAMED",
                  "rk_device_build() { echo \"building $RK_DISPLAY_NAME\"; (exit \"${FAILS:-0}\"); echo new >out.apk; }", "[ -z \"${CONNECTS:-}\" ] || rk_device_connect() { echo \"looking for $# $1\" >&2; printf 'S7\\tHook Client\\n'; }",
                  "trap 'echo \"after the push, RK_DISPLAY_NAME is <$RK_DISPLAY_NAME>\"' EXIT", ". vendor/ReleaseKit/scripts/device-push.sh \"$@\"")
        for (name, line) in [("adb", "echo \"$*\" >>\"$R/calls\"; case \"$*\" in devices) printf 'List\\nS1\\tdevice\\n' ;; *getprop*) echo Model ;; *install*) echo Success; exit \"${TAKES:-0}\" ;; esac")] {
            chmod(try write("\(folder)/stand/\(name)", "#!/bin/bash", line), 0o755)
        }
        chmod("\(app)/push", 0o755)
        func push(_ words: String..., with more: [String: String] = [:]) throws -> Outcome {
            unlink("\(app)/out.apk")
            let answer = try XCTUnwrap(Programs.run("\(app)/push", words, environment: try environment(["PATH": "\(folder)/stand:\(Repo.path)", "RK_PROGRAM_STORE": try store(root: "\(app)/vendor/ReleaseKit")].merging(more) { $1 }), in: folder))
            return Outcome(status: answer.status, out: RawText.decode(answer.out), err: RawText.decode(answer.said))
        }
        let after = "after the push, RK_DISPLAY_NAME is <Example Shared Name>\n"
        XCTAssertEqual(try push(), Outcome(status: 0, out: "== Model (S1)\n== building Example Shared Name: there is none yet\nbuilding Example Shared Name\nSuccess\n== opened Example Shared Name on Model\n" + after))
        XCTAssertFalse(read("calls").contains("kill-server"))
        XCTAssertEqual(try push("41234", "two words", with: ["CONNECTS": "1"]).err, "looking for 2 41234\n")
        XCTAssertTrue(try push("x", with: ["CONNECTS": "1"]).out.hasPrefix("== Hook Client (S7)\n"))
        // Under set -e, so a failing command ends the hook there, its status the push's.
        XCTAssertEqual(try push(with: ["FAILS": "6"]), Outcome(status: 6, out: "== Model (S1)\n== building Example Shared Name: there is none yet\nbuilding Example Shared Name\n" + after, err: "push: the build failed (above); nothing was installed.\n"))
        XCTAssertEqual(try push(with: ["TAKES": "9"]).status, 9)
        unlink("\(folder)/calls")
        let twice = try push(with: ["NAMED": "other"])
        XCTAssertTrue(twice.status == 2 && twice.err.hasPrefix("push: RK_TOOL is 'other' in the app's settings but 'example-tool' in install.app.sh"), twice.err)
        XCTAssertEqual(try push("x", with: ["CERT": ""]).err, "push: no release key is pinned: set RK_DEVICE_CERT_SHA256 (or RK_KEYSTORE_CERT_SHA256), or none for a build no release key signs\npush: takes no arguments without rk_device_connect, not: x\n")
        XCTAssertFalse(exists("calls"), "nothing was asked of the device")
        // A name of the build's own, and the app's is never set from it.
        let own = try push(with: ["RK_DEVICE_DISPLAY_NAME": "Example Client"])
        XCTAssertTrue(own.status == 0 && own.out.contains("== building Example Client: there is none yet\n") && own.out.contains("== opened Example Client on Model\n") && own.out.hasSuffix(after), own.out + own.err)
        try write("\(folder)/other/install.app.sh", "RK_DISPLAY_NAME='Example Other Name'")
        XCTAssertTrue(try push(with: ["RK_ROOT": "\(folder)/other"]).out.contains("== opened Example Other Name on Model\n"), "RK_ROOT's install.app.sh wins")

        // A checkout behind origin's: refused before the device is looked for, or anything built.
        let origin = try Repo("\(folder)/origin", home: "\(folder)/git home")
        try origin.put("a", "one")
        try origin.git("add", "-A")
        try origin.git("commit", "-qm", "chore: one")
        let checkout = try Repo(app, home: "\(folder)/git home")
        try checkout.git("remote", "add", "origin", origin.root)
        try checkout.git("fetch", "-q", "origin")
        try checkout.git("reset", "-q", "origin/main")
        try origin.put("a", "two")
        try origin.git("commit", "-qam", "chore: two")
        unlink("\(folder)/calls")
        // make marks all it runs a test; with HOME the account's own, which the case's stands in for, a push is no
        // test's.
        let own_home = ["RK_REAL_HOME": folder, "GIT_CONFIG_NOSYSTEM": "1"]
        let old = try push(with: own_home)
        XCTAssertTrue(old.status == 1 && old.out == after && old.err.hasPrefix("push: this checkout is 1 commit behind origin's main, so this would build old code; nothing was built."), old.out + old.err)
        XCTAssertFalse(exists("calls") || FileManager.default.fileExists(atPath: "\(app)/out.apk"))

        // A Ctrl-C while origin is asked ends git, in a session of its own, and all it started.
        let git = try write("\(folder)/hung/git", "#!/bin/bash", "case \"$*\" in *symbolic-ref*) echo refs/heads/main ;; *\" fetch \"*) sleep 60 & echo $! >>\"$R/pids\"; echo $$ >>\"$R/pids\"; wait ;; esac")
        chmod(git, 0o755)
        let pid = try start(["\(app)/push"], own_home.merging(["PATH": "\(folder)/hung:\(folder)/stand:\(Repo.path)", "RK_PROGRAM_STORE": try store(root: "\(app)/vendor/ReleaseKit")]) { $1 })
        waitFor("pids", 2)
        kill(-pid, SIGINT)
        XCTAssertNotEqual(wait(pid, seconds: 20), 0)
        noneAlive(2)
        XCTAssertFalse(exists("calls"), "and the device is never looked for")
    }
}
