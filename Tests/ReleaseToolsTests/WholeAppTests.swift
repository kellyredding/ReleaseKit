import XCTest
@testable import ReleaseTools

/// The sample app from bin/vendor to an update of itself, every script a program and every tool the system's own, offline:
/// vendored from a copy of this very tree, its installer test run by make, and its releasekit-update built from the
/// vendored source by the real swift, for both architectures, installed, and run from there.
final class WholeAppTests: KitTestCase {
    func testTheSampleApp() throws {
        let files = FileManager.default, account = "\(folder)/account", kit = try Repo("\(folder)/kit", home: account), app = "\(folder)/sample app", copy = "\(app)/vendor/ReleaseKit", temporary = "\(folder)/tmp"
        for path in VendoredPaths.all + ["bin/vendor"] {
            try files.createDirectory(atPath: ("\(kit.root)/\(path)" as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try files.copyItem(atPath: "\(Self.root)/\(path)", toPath: "\(kit.root)/\(path)")
        }
        try kit.git("add", "-A")
        try kit.git("commit", "-qm", "a kit")
        try kit.git("tag", "v0.0.0")
        for name in ["tmp", "real home", "tools"] { try files.createDirectory(atPath: "\(folder)/\(name)", withIntermediateDirectories: true) }
        try write("\(folder)/tools/gh", "#!/bin/bash", "[ \"$1 $2\" = 'auth status' ]")
        chmod("\(folder)/tools/gh", 0o755)
        // No op is on it, and no git of these has a helper to ask or a place to reach.
        let path = "\(folder)/tools:\(try XCTUnwrap(Repo.path.split(separator: ":").first)):/usr/bin:/bin:/usr/sbin:/sbin"
        XCTAssertNil(Programs.find("op", path: path))
        let more = kit.environment.merging(["PATH": path, "TMPDIR": temporary, "RK_REAL_HOME": "\(folder)/real home", "GIT_ALLOW_PROTOCOL": "file", "RK_CLEAN_KEEP": "GIT_ALLOW_PROTOCOL GIT_CONFIG_NOSYSTEM GIT_CONFIG_GLOBAL"]) { $1 }
        func runs(_ words: [String], root: String, _ own: [String: String] = [:], line: UInt = #line) throws -> Int32 {
            wait(try start(words, more.merging(["RK_PROGRAM_STORE": try store(root: root)]) { $1 }.merging(own) { $1 }), seconds: 900, line: line)
        }
        var said: String { "\(read("run.out").suffix(6000))\n\(read("run.err").suffix(4000))" }

        try files.copyItem(atPath: "\(Self.root)/test/sample-app", toPath: app)
        // For both architectures and macOS 15, each set once, in install.app.sh.
        let half = RawText.decode(try Files.read("\(app)/install.app.sh")).replacingOccurrences(of: "RK_MIN_MACOS=14", with: "RK_MIN_MACOS=15")
        try write("\(app)/install.app.sh", half + "RK_ARCHS=\"arm64 x86_64\"\nRK_HELPERS=\"releasekit-update\"")
        try write("\(app)/bin/lib/app.sh", RawText.decode(try Files.read("\(app)/bin/lib/app.sh")) + "RK_UPDATE_INSTALLS=$'Updates ~/.sample-tool and Sample Viewer.app. A running \"viewer\"\\nis restarted.'\nrk_after_build() { rk_say \"Its helper: $(bash -c '\"$RK_UPDATE_BUILT\" --start-check')\"; }")
        XCTAssertEqual(try runs(["\(kit.root)/bin/vendor", app, "v0.0.0"], root: kit.root), 0, said)
        XCTAssertEqual(read("run.out").split(separator: "\n").map(String.init), [
            "vendor-check: wrote scripts/check-disclosure.sh", "vendor-check: wrote install.sh", "vendor-check: vendor/ReleaseKit is ReleaseKit v0.0.0's, and install.sh is its assembly",
            "bin/vendor: vendored ReleaseKit v0.0.0 into \(copy) (installer=assembled)",
        ])
        XCTAssertEqual(read("run.err"), "")
        let repo = try Repo(app, home: account)
        try repo.git("add", "-A")
        try repo.git("commit", "-qm", "sample-tool")
        XCTAssertEqual(try runs(["\(copy)/bin/check"], root: copy), 0, said)
        XCTAssertEqual(read("run.out"), "vendor-check: vendor/ReleaseKit is ReleaseKit v0.0.0's, and install.sh is its assembly\n")

        // Its installer test, as the app's Makefile runs it. The list of keychains it guards is the sandbox's.
        try write("\(account)/Library/Keychains/login.keychain-db", "")
        try files.createDirectory(atPath: "\(account)/Library/Preferences", withIntermediateDirectories: true)
        XCTAssertEqual(try runs(["/usr/bin/make", "-C", app, "install-test"], root: copy), 0, said)
        XCTAssertTrue(read("run.out").contains("    releasekit-update passed in ") && read("run.out").contains("ok    1 "), said)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: temporary).filter { $0.hasPrefix("releasekit-install-test") || $0.hasPrefix("sample-tool-package.") || $0.hasPrefix("sample-tool-stage.") }, [])

        // A package of its own, whose helper is the one built for that.
        let out = "\(folder)/dist", archive = "\(out)/sample-tool-darwin-arm64.tar.gz"
        XCTAssertEqual(try runs(["\(app)/bin/package", "--local", "--sign", "adhoc", "--out", out], root: copy), 0, said)
        // The app's own step after the build is handed the helper, and may start it.
        XCTAssertTrue(read("run.out").contains("==> Its helper: releasekit-update starts\n"), said)
        try files.createDirectory(atPath: "\(folder)/unpacked", withIntermediateDirectories: true)
        XCTAssertEqual(Programs.run("/usr/bin/tar", ["-xzf", archive, "-C", "\(folder)/unpacked"])?.status, 0)
        let package = "\(folder)/unpacked/sample-tool", helper = "\(package)/bin/releasekit-update"
        for program in try [helper, "\(package)/bin/sample-tool"] + Artifact("\(package)/Sample Viewer.app").programs() {
            XCTAssertEqual(try MachO(program).slices.map { "\($0.arch) \($0.minMacOS)" }.sorted(), ["arm64 [\"15.0\"]", "x86_64 [\"15.0\"]"], program)
            XCTAssertEqual(Programs.run("/usr/bin/codesign", ["--verify", "--strict", program])?.status, 0, program)
            let text = RawText.decode(try Files.read(program))
            XCTAssertFalse(text.contains("/sample app/") || text.contains("\(temporary)/"), program)
        }
        XCTAssertTrue(read("unpacked/sample-tool/manifest.json").contains(#"""
              "update": {"command": "sample-tool update", "repository": "example/sample-tool", "asset": "sample-tool-darwin-arm64.tar.gz", "checkout_markers": ["bin/package", "install.sh"], "installs": "Updates ~/.sample-tool and Sample Viewer.app. A running \"viewer\"\nis restarted.", "fetch": "gh", "display_name": "sample-tool"}
            """#), read("unpacked/sample-tool/manifest.json"))

        // Installed, it is the app's update, and packages and installs the checkout.
        let home = "\(folder)/installed home", installed = "\(home)/.sample-tool/bin/releasekit-update", record = "installed home/.sample-tool/installed-manifest.json"
        try files.createDirectory(atPath: home, withIntermediateDirectories: true)
        XCTAssertEqual(try runs(["/bin/bash", "\(app)/install.sh", "--from", archive, "--no-register"], root: copy, ["HOME": home]), 0, said)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: "\(home)/.local/bin"), ["sample-tool"])
        XCTAssertEqual(try runs([installed, "help"], root: copy, ["HOME": home]), 0, said)
        XCTAssertTrue(read("run.out").contains("sample-tool update - Install the latest sample-tool, or your local changes") && read("run.out").contains("A running \"viewer\"\n"), said)
        XCTAssertEqual(try runs([installed, "--version"], root: copy, ["HOME": home]), 2)
        let before = read(record)
        XCTAssertNotEqual(try runs([installed, "--local", app], root: copy, ["HOME": home]), 0)
        XCTAssertTrue(said.contains("the 1Password CLI (op) is not installed") && !said.contains("==> Building") && read(record) == before, said)
        try repo.put("releasekit.conf", Files.words("\(app)/releasekit.conf") ?? "", "local_sign=auto")
        XCTAssertEqual(try runs([installed, "--local", app], root: copy, ["HOME": home]), 0, said)
        XCTAssertTrue(said.contains("signing: adhoc") && said.contains("is installed."), said)
        XCTAssertNotEqual(read(record), before)
        // Built once for each architecture, and in one folder all along.
        XCTAssertEqual(try files.contentsOfDirectory(atPath: temporary).filter { $0.hasPrefix("releasekit-update-build.") }.count, 1)
        XCTAssertEqual(try repo.git("status", "--porcelain"), " M releasekit.conf")
    }
}
