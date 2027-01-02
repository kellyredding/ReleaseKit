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
        try write("\(app)/bin/lib/app.sh", RawText.decode(try Files.read("\(app)/bin/lib/app.sh")) + "RK_UPDATE_INSTALLS=$'Updates ~/.sample-tool and Sample Viewer.app. A running \"viewer\"\\nis restarted.'\nrk_after_build() { rk_say \"Its helper, in an install test $RK_INSTALL_TEST: $(bash -c '\"$RK_UPDATE_BUILT\" --start-check')\"; }")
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

        // What else an app starts or sources from there, each finding what it needs beside it. The list of keychains they
        // read, and the installer test guards, is the sandbox's.
        try write("\(account)/Library/Keychains/login.keychain-db", "")
        try files.createDirectory(atPath: "\(account)/Library/Preferences", withIntermediateDirectories: true)
        try write("\(folder)/installed/key-source.sh", "RK_KEY_SOURCE_COMMAND=true RK_KEY_SOURCE_NAME='a source'", "rk_key_source() { :; }", "rk_key_source_way() { :; }", "rk_key_done() { :; }", "rk_key_source_possible() { return 0; }")
        let sourced = "set -euo pipefail; cd \"$APP\"; RK_TOOL=sample-tool RK_BINARY_ID_PREFIX=com.example.sample-tool; . vendor/ReleaseKit/scripts/"
        for (script, status, says) in [
            ("cd \"$APP\" && vendor/ReleaseKit/test/saved-env vendor -- vendor/ReleaseKit/bin/clean-env /usr/bin/touch vendor/ReleaseKit/VERSION", 0, "saved-env: none holds the environment it was built in\n"),
            ("\"$APP/vendor/ReleaseKit/bin/keychain-list-guard\" /bin/echo guarded", 0, "guarded\n"), (sourced + "key-source-api.sh; echo \"${RK_KEY_SOURCE_API_CALLS[0]}\"", 0, "rk_op_ask\n"),
            (sourced + "signing-env.sh; rk_key_source_load; echo \"$RK_KEY_SOURCE_STATE\"", 0, "ready\n"), (sourced + "sandbox-home.sh; rk_sandbox_real_list() { echo a list; }; rk_sandbox_home \"$HOME/sandbox\"; echo \"${HOME##*/}\"", 0, "sandbox\n"),
            (sourced + "keystore-new.sh", 2, ": the app sets no RK_KEYSTORE_ALIAS"), (sourced + "keystore-core.sh --throwaway", 2, ": the app sets no RK_KEYSTORE_ARTIFACTS"),
        ] as [(String, Int32, String)] {
            XCTAssertEqual(try runs(["/bin/bash", "-c", script], root: copy, ["APP": app, "RK_KEY_SOURCE_PATH": "\(folder)/installed/key-source.sh"]), status, said)
            XCTAssertTrue(said.contains(says), said)
        }
        // A build of the app's for another platform, by a script of its own, with a key made for the run.
        try write("\(app)/tools/build-release", "#!/usr/bin/env bash", "set -euo pipefail", "root=\"$(cd \"$(dirname \"$0\")/..\" && pwd)\"", "RK_KEYSTORE_ALIAS=sample RK_KEYSTORE_FILE_VAR=ITS_KEY RK_KEYSTORE_PASSWORD_VAR=ITS_PASSWORD",
                  "RK_KEYSTORE_ARTIFACTS=(\"tools/an app.apk\")", "rk_keystore_build() { echo \"with ${ITS_KEY#\"$TMPDIR\"/}, made for it: $RK_KEYSTORE_THROWAWAY\"; cmp \"$ITS_KEY\" <(echo \"$ITS_PASSWORD\") && echo built >\"$root/tools/an app.apk\"; }",
                  ". \"$root/vendor/ReleaseKit/scripts/keystore-core.sh\" \"$@\"")
        try write("\(folder)/java/bin/keytool", "#!/bin/bash", "[ \"$1\" = -genkeypair ] || exit 1", "while [ \"$1\" != -keystore ]; do shift; done", "echo \"$RKKS_STOREPASS\" >\"$2\"")
        for script in ["\(app)/tools/build-release", "\(folder)/java/bin/keytool"] { chmod(script, 0o755) }
        XCTAssertEqual(try runs(["\(app)/tools/build-release", "--throwaway"], root: copy, ["JAVA_HOME": "\(folder)/java"]), 0, said)
        XCTAssertNotNil(read("run.out").range(of: #"^with sample-tool-keystore\.\w+/\S+, made for it: true\n$"#, options: .regularExpression), said)
        XCTAssertEqual(read("sample app/tools/an app.apk"), "built\n")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: temporary).filter { $0.hasPrefix("sample-tool-keystore") }, [])
        try files.removeItem(atPath: "\(app)/tools")
        XCTAssertEqual(try repo.git("status", "--porcelain"), "")

        // Its installer test, as the app's Makefile runs it.
        XCTAssertEqual(try runs(["/usr/bin/make", "-C", app, "install-test"], root: copy), 0, said)
        XCTAssertTrue(read("run.out").contains("    releasekit-update passed in ") && read("run.out").contains("ok    1 "), said)
        // Its package knows by the process it was started from that it is that test's, as a hook of the app's is told.
        XCTAssertTrue(read("run.out").contains("==> Its helper, in an install test true: releasekit-update starts\n"), said)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: temporary).filter { $0.hasPrefix("releasekit-install-test") || $0.hasPrefix("sample-tool-package.") || $0.hasPrefix("sample-tool-stage.") }, [])

        // A package of its own, whose helper is the one built for that.
        let out = "\(folder)/dist", archive = "\(out)/sample-tool-darwin-arm64.tar.gz"
        XCTAssertEqual(try runs(["\(app)/bin/package", "--local", "--sign", "adhoc", "--out", out], root: copy), 0, said)
        // The app's own step after the build is handed the helper, and may start it.
        XCTAssertTrue(read("run.out").contains("==> Its helper, in an install test false: releasekit-update starts\n"), said)
        try files.createDirectory(atPath: "\(folder)/unpacked", withIntermediateDirectories: true)
        XCTAssertEqual(Programs.run("/usr/bin/tar", ["-xzf", archive, "-C", "\(folder)/unpacked"])?.status, 0)
        let package = "\(folder)/unpacked/sample-tool", helper = "\(package)/bin/releasekit-update"
        for program in try [helper, "\(package)/bin/sample-tool"] + Artifact("\(package)/Sample Viewer.app").programs() {
            XCTAssertEqual(try MachO(program).slices.map { "\($0.arch) \($0.minMacOS)" }.sorted(), ["arm64 [\"15.0\"]", "x86_64 [\"15.0\"]"], program)
            XCTAssertEqual(Programs.run("/usr/bin/codesign", ["--verify", "--strict", program])?.status, 0, program)
            let text = RawText.decode(try Files.read(program))
            XCTAssertFalse(text.contains("/sample app/") || text.contains("\(temporary)/"), program)
        }
        // As swift built it, the helper names those folders, so what ships is no proof of itself.
        let kept = try XCTUnwrap(try files.contentsOfDirectory(atPath: temporary).first { $0.hasPrefix("releasekit-update-build.") })
        let asBuilt = try Files.tree("\(temporary)/\(kept)").filter { $0.kind == .file && $0.path.hasSuffix("/releasekit-update") }.map { RawText.decode(try Files.read("\(temporary)/\(kept)/\($0.path)")) }
        XCTAssertTrue(asBuilt.contains { $0.contains("/sample app/") && $0.contains("\(temporary)/") }, "\(asBuilt.count) built")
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
        XCTAssertEqual(try files.contentsOfDirectory(atPath: "\(home)/.local/bin"), ["sample-tool"])
        XCTAssertEqual(try runs([installed, "help"], root: copy, ["HOME": home]), 0, said)
        // Built once for each architecture, and in one folder all along.
        XCTAssertEqual(try files.contentsOfDirectory(atPath: temporary).filter { $0.hasPrefix("releasekit-update-build.") }.count, 1)
        XCTAssertEqual(try repo.git("status", "--porcelain"), " M releasekit.conf")

        // The vendored installer test reads from there whether the app's own installer has to be whole in its { … }, and
        // is stopped where it makes its sandbox.
        for (conf, more, held) in [(["installer=own"], [], "true"), (["installer=own", "wrapped=false"], [], "false"), (["installer=own", "wrapped=false"], ["--wrapped", "true"], "true")] {
            try repo.put("releasekit.conf", conf.joined(separator: "\n"))
            let stopped = "mktemp() { echo \"it holds the installer to wrapped=$wrapped\" >&2; return 3; }; export -f mktemp; exec \"$@\""
            XCTAssertEqual(try runs(["/bin/bash", "-c", stopped, "_", "\(copy)/test/installer", "--install-sh", "\(app)/install.sh", "--archive", archive] + more, root: copy), 3, said)
            XCTAssertTrue(said.contains("it holds the installer to wrapped=\(held)\n"), said)
        }
    }
}
