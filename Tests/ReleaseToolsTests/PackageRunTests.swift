import XCTest
@testable import ReleaseTools

/// bin/package as an app runs it: its own shell with its settings and hooks, the program, make and the system's tools. The
/// app's build hands over programs compiled once for them all, and each case adds its own lines to the app's half.
final class PackageRunTests: KitTestCase {
    private static var made: String?
    /// The app, its commit made, and what its build hands over: a tool, and a bundle with a helper and a library in it.
    private static func make() throws -> String {
        if let made { return made }
        var template = Array("\(NSTemporaryDirectory())/releasekit-package-runs.XXXXXX".utf8CString)
        let folder = String(cString: realpath(mkdtemp(&template), nil)), files = FileManager.default, sample = "\(root)/test/sample-app/src"
        made = folder
        func write(_ path: String, _ text: String, _ mode: Int = 0o644) throws {
            try files.createDirectory(atPath: ("\(folder)/\(path)" as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: "\(folder)/\(path)", atomically: false, encoding: .utf8)
            chmod("\(folder)/\(path)", mode_t(mode))
        }
        let contents = "built/Sample Viewer.app/Contents"
        for folderOf in ["MacOS", "Helpers", "Frameworks"] { try files.createDirectory(atPath: "\(folder)/\(contents)/\(folderOf)", withIntermediateDirectories: true) }
        try files.copyItem(atPath: "\(sample)/viewer/Info.plist", toPath: "\(folder)/\(contents)/Info.plist")
        for (source, to, more) in [("sample-tool.c", "built/sample-tool", []), ("viewer/viewer.c", "\(contents)/MacOS/Sample Viewer", []), ("viewer/helper.c", "\(contents)/Helpers/sample-helper", []),
                                   ("viewer/greeting.c", "\(contents)/Frameworks/libsample.dylib", ["-dynamiclib", "-install_name", "@rpath/libsample.dylib"])] {
            let answer = Programs.run("/usr/bin/xcrun", ["clang", "-O2", "-arch", "arm64", "-mmacosx-version-min=14.0", "-g"] + more + ["-o", "\(folder)/\(to)", "\(sample)/\(source)"])
            guard answer?.status == 0 else { throw Refusal(RawText.decode(answer?.said ?? [])) }
            try? files.removeItem(atPath: "\(folder)/\(to).dSYM")
        }
        try write("tools/gh", "#!/bin/bash\necho \"$*\" >>\"$R/gh\"\n[ -z \"${GH_OUT:-}\" ] || { echo 'You are not logged into any GitHub hosts.' >&2; exit 1; }\n", 0o755)
        // No signing here reaches the system's own: it names a keychain that is there, and does nothing else.
        try write("tools/security", "#!/bin/bash\n[ \"$*\" = 'list-keychains -d user' ] || { echo \"$*\" >>\"$R/security\"; exit 1; }\necho \"    \\\"$R/case\\\"\"\n", 0o755)
        let app = try Repo("\(folder)/app", home: "\(folder)/home")
        try files.copyItem(atPath: sample, toPath: "\(app.root)/src")
        try write("app/VERSION", "0.0.1\n")
        try write("app/.gitignore", "/vendor\n/dist\n")
        try write("app/notes.txt", "notes\n")
        try write("app/releasekit.conf", "installer=own\nhardened_runtime=bundles\n")
        try write("app/Makefile", """
            include vendor/ReleaseKit/releasekit.mk
            RK_GATE_VARIABLES = NARROWED
            .PHONY: syntax smoke-build slow-gate slow-tool
            slow-gate:
            \t@until grep -q '^build ended' "$$R/hooks"; do sleep 0.05; done; sleep 0.3; echo "slow-gate ended" >>"$$R/hooks"; echo "past the gate's log" >&3
            slow-tool:
            \t@until grep -q '^printed' "$$R/hooks"; do sleep 0.05; done; sleep 0.3; mkdir -p dist; cp "$$MADE/sample-tool" dist/slow-tool
            syntax:
            \t@echo "the gate's own words"; echo syntax >>"$$R/hooks"; [ "$$FAILS" != syntax ]
            \t@$(RK_GATE_PASSED)
            smoke-build:
            \t@[ -z "$$MEETS" ] || until [ -e "$$R/building" ]; do sleep 0.05; done
            \t@echo "the job's own words"; echo "smoke-build $$RK_INSTALL_TEST $$MACOSX_DEPLOYMENT_TARGET $$RK_PACKAGE_OUTSIDE" >>"$$R/hooks"; [ "$$FAILS" != smoke-build ]

            """)
        try write("app/bin/package", """
            #!/usr/bin/env bash
            set -euo pipefail
            root="$(cd "$(dirname "$0")/.." && pwd)"
            RK_TOOL=sample-tool RK_ASSET=sample-tool.tar.gz RK_BINARY_ID_PREFIX=com.example.sample-tool RK_MIN_MACOS=14
            RK_SIGNING_OP_ACCOUNT_VAR=SAMPLE_ACCOUNT RK_SIGNING_OP_ITEM_VAR=SAMPLE_ITEM RK_IDENTITY="Sample Signing"
            did() { echo "$*" >>"$R/hooks"; }
            rk_build() {
              did "build $RK_INSTALL_TEST $MACOSX_DEPLOYMENT_TARGET ${GIT_CONFIG_COUNT:-none} ${GIT_CONFIG_VALUE_1:-}"
              rk_say "Building it"
              mkdir -p "$RK_LOG_DIR/build"
              cp -R "$MADE/." "$RK_LOG_DIR/build"
              [ "$FAILS" != build ]
              during
              echo "$RK_LOG_DIR/build/sample-tool"
              [ -n "${ALONE:-}" ] || echo "$RK_LOG_DIR/build/Sample Viewer.app"
            }
            during() { :; }
            . "$R/case"
            . "$root/vendor/ReleaseKit/scripts/package-core.sh" "$@"
            echo "it went on"

            """, 0o755)
        try app.git("add", "-A")
        try app.git("commit", "-qm", "sample-tool")
        // Folders of links, as a gate's record and make find the app by the real folder of the kit's scripts.
        let kit = "\(app.root)/vendor/ReleaseKit"
        try files.createDirectory(atPath: "\(kit)/scripts", withIntermediateDirectories: true)
        for name in try files.contentsOfDirectory(atPath: "\(root)/scripts").map({ "scripts/\($0)" }) + ["bin", "test", "Sources", "Package.swift", "releasekit.mk"] {
            try files.createSymbolicLink(atPath: "\(kit)/\(name)", withDestinationPath: "\(root)/\(name)")
        }
        return folder
    }
    override class func tearDown() {
        if let made { try? FileManager.default.removeItem(atPath: made) }
        made = nil
        super.tearDown()
    }

    private var app: Repo!, settings: [String: String] = [:], runs = 0
    private var out: String { "\(folder)/dist" }
    private var archive: String { "\(out)/sample-tool.tar.gz" }

    override func setUpWithError() throws {
        try super.setUpWithError()
        let made = try Self.make()
        try FileManager.default.copyItem(atPath: "\(made)/app", toPath: "\(folder)/app")
        app = try Repo("\(folder)/app", home: "\(folder)/home")
        for name in ["tmp", "real home", "tools"] { try FileManager.default.createDirectory(atPath: "\(folder)/\(name)", withIntermediateDirectories: true) }
        settings = app.environment.merging([
            "R": folder, "MADE": "\(made)/built", "FAILS": "", "TMPDIR": "\(folder)/tmp", "RK_REAL_HOME": "\(folder)/real home", "RK_SANDBOX": "1",
            "RK_PROGRAM_STORE": try store(root: "\(folder)/app/vendor/ReleaseKit"), "PATH": "\(folder)/tools:\(made)/tools:\((Repo.path.split(separator: ":").first).map(String.init) ?? ""):/usr/bin:/bin:/usr/sbin:/sbin",
            "MACOSX_DEPLOYMENT_TARGET": "99", "RK_PACKAGE_RUN": "mine", "RK_INSTALL_TEST": "true", "RK_PACKAGE_OUTSIDE": "neither", "RK_RELEASE_RUN": "1 0 abc",
        ]) { $1 }
    }

    private struct Ran { var status: Int32, out: String, err: String, hooks: [String]; var all: String { out + err } }
    /// bin/package with these lines in the app's half, a local ad hoc one unless WORDS says otherwise.
    @discardableResult
    private func packages(_ lines: String = "", _ words: [String] = ["--local", "--sign", "adhoc"], _ more: [String: String] = [:], line: UInt = #line) throws -> Ran {
        try write("\(folder)/case", lines)
        for name in ["hooks", "gh"] { unlink("\(folder)/\(name)") }
        let pid = try start(["\(app.root)/bin/package"] + words + (words.contains("--out") || words.contains("--preflight") ? [] : ["--out", out]), settings.merging(more) { $1 })
        return Ran(status: wait(pid, line: line), out: read("run.out"), err: read("run.err"), hooks: read("hooks").split(separator: "\n").map(String.init))
    }
    private func manifest(line: UInt = #line) throws -> String {
        let unpacked = "\(folder)/unpacked"
        try? FileManager.default.removeItem(atPath: unpacked)
        try FileManager.default.createDirectory(atPath: unpacked, withIntermediateDirectories: true)
        XCTAssertEqual(Programs.run("/usr/bin/tar", ["-xzf", archive, "-C", unpacked])?.status, 0, line: line)
        return read("unpacked/sample-tool/manifest.json")
    }
    private func leavesNothing(_ ran: Ran, _ status: Int32, _ says: String, line: UInt = #line) {
        XCTAssertEqual(ran.status, status, ran.all, line: line)
        XCTAssertTrue(ran.err.contains(says), ran.all, line: line)
        XCTAssertFalse(ran.out.contains("==> Signing") || ran.out.contains("it went on"), ran.out, line: line)
        XCTAssertFalse(exists("dist/sample-tool.tar.gz") || exists("dist/sample-tool.tar.gz.sha256"), line: line)
    }

    // MARK: - A whole package

    func testAWholePackage() throws {
        let head = try app.git("rev-parse", "--short=12", "HEAD"), before = try app.git("config", "--local", "--list")
        XCTAssertEqual(Programs.run("/usr/bin/xattr", ["-w", "com.example.note", "a", "\(app.root)/src/version.h"])?.status, 0)
        let ran = try packages("""
            RK_PACKAGE_GATES=syntax RK_PACKAGE_JOBS=smoke-build RK_BINARY_COPIES="sample-copy=sample-tool" RK_PRIVACY_GRANTS=full-disk-access RK_LAUNCH_SERVICES=false
            RK_STAGED_PATHS="src=share/src src/version.h=share/one/version.h" RK_ENTITLEMENTS="com.example.sample-tool.viewer=src/viewer/viewer.entitlements" RK_ARCHS=arm64
            rk_job() { did "the app's own job"; }
            rk_preflight() { did preflight; echo "looked for a graphics card"; RK_SET_ASIDE=1; }
            lint() { rk_say "lint passed"; echo "lint noise"; echo "lint noise" >&2; echo "straight to the terminal" >&3; }
            during() { rk_run_logged lint lint; }
            rk_manifest_fields() { rk_say "Adding the app's fields"; echo "\\"tools\\": {\\"a\\": \\"$1\\"}"; }
            rk_binary_version() { did "version $1"; echo 1.2.3-rc.1; }
            rk_after_build() {
              did "after $RK_INSTALL_TEST $# ${1##*/} ${2##*/} [${RK_UPDATE_BUILT-unset}] ${RK_SET_ASIDE-alone}"
              rk_say "the app's step says"; echo "the step's noise"
            }
            """, ["--local", "--sign", "adhoc", "--out", "dist"])
        XCTAssertEqual(ran.status, 0, ran.all)
        XCTAssertEqual(ran.hooks.first, "preflight")
        XCTAssertEqual(ran.hooks.sorted(), ["preflight", "syntax", "smoke-build false 14.0 allowed", "build false 14.0 3 !HOME='\(folder)/real home' gh auth git-credential",
                                            "after false 2 sample-tool Sample Viewer.app [] alone", "version sample-copy"].sorted())
        // The app's own step once every job has ended, and a binary's version once all is staged.
        XCTAssertEqual(ran.hooks.suffix(2).map { String($0.prefix { $0 != " " }) }, ["after", "version"])
        XCTAssertEqual(read("gh"), "auth status\n")
        XCTAssertEqual(ran.err, "looked for a graphics card\n")
        // Its lines, in order, the jobs' by the order they end.
        let lines = ran.out.split(separator: "\n").map(String.init), jobs = lines.filter { $0.hasPrefix("    ") }
        XCTAssertEqual(jobs.map { $0.replacingOccurrences(of: #" in \d+ s$"#, with: "", options: .regularExpression) }.sorted(), ["    build passed", "    smoke-build passed", "    syntax passed"])
        let steps = lines.filter { !$0.hasPrefix("    ") }.map { $0.replacingOccurrences(of: #" in \d+ s$| \([\d.]+[KMB]\)$"#, with: "", options: .regularExpression) }
        XCTAssertEqual(steps, ["==> Packaging sample-tool 0.0.1 (\(head)), signing: adhoc", "==> Checking beside the build: make syntax", "==> Building: make smoke-build", "==> Building it", "==> lint passed",
                               "straight to the terminal", "3 jobs passed side by side", "==> Running the app's own step after the build", "==> the app's step says", "==> Adding the app's fields",
                               "==> Signing sample-tool (adhoc)", "==> Wrote \(archive)", archive])

        // What it wrote: each program and its copy, the bundle stamped, and the staged paths as they are.
        let manifest = try manifest(), package = "\(folder)/unpacked/sample-tool", viewer = "\(package)/Sample Viewer.app"
        let tool = try Checksum.sha256(file: "\(package)/bin/sample-tool"), built = try XCTUnwrap(Manifest(manifest)?["built_at"])
        XCTAssertEqual(manifest, """
            {
              "version": "0.0.1",
              "commit": "\(head)",
              "dirty": false,
              "built_at": "\(built)",
              "signing": "adhoc",
              "binaries_sha256": "sample-copy:\(tool) sample-tool:\(tool)",
              "archs": "arm64",
              "min_macos": "14",
              "binary_versions": {"sample-copy": "1.2.3-rc.1", "sample-tool": "0.0.1"},
              "privacy_grants": "full-disk-access",
              "launch_services": false,
              "tools": {"a": "0.0.1"},
              "bundles": [
                {"name": "Sample Viewer.app", "identifier": "com.example.sample-tool.viewer", "version": "0.0.1", "sha256": "\(try Artifact(viewer).checksum())"}
              ]
            }

            """)
        XCTAssertNotNil(built.range(of: #"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$"#, options: .regularExpression), built)
        XCTAssertEqual(read("unpacked/sample-tool/VERSION"), "0.0.1\n")
        XCTAssertNoThrow(try Artifact(viewer).checkStamp(version: "0.0.1", commit: head))
        XCTAssertEqual(try Files.read("\(package)/share/src/viewer/helper.c"), try Files.read("\(app.root)/src/viewer/helper.c"))
        XCTAssertEqual(try Files.read("\(package)/share/one/version.h"), try Files.read("\(app.root)/src/version.h"))
        XCTAssertEqual(read("dist/sample-tool.tar.gz.sha256"), "\(try Checksum.sha256(file: archive))  sample-tool.tar.gz\n")
        // All but its programs are in its list, the manifest too, signed as they are.
        let list = read("unpacked/sample-tool/files.sha256")
        XCTAssertEqual(list, try FileList.text(package, tool: "sample-tool", version: "0.0.1", commit: head))
        XCTAssertTrue(list.hasPrefix("files of sample-tool 0.0.1 (\(head))\n") && ["VERSION", "manifest.json", "share/one/version.h", "share/src/viewer/helper.c"].allSatisfy { list.contains("  ./\($0)\n") }, list)
        let by = ["--detached", "\(package)/files.sha256.signature", "\(package)/files.sha256"]
        XCTAssertEqual(Programs.run("/usr/bin/codesign", ["--verify", "--strict"] + by)?.status, 0)
        XCTAssertTrue(RawText.decode(try XCTUnwrap(Programs.run("/usr/bin/codesign", ["-dv"] + by)).said).contains("\nIdentifier=com.example.sample-tool.files.sha256\n"))
        // Signed as the system reads it: the runtime on the bundle alone, as the app's setting has it, and its entitlements.
        func signed(_ path: String) throws -> String { RawText.decode(try XCTUnwrap(Programs.run("/usr/bin/codesign", ["-dv", "--entitlements", "-", path])).said) }
        XCTAssertEqual(Programs.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", viewer])?.status, 0)
        for (path, identifier, flags) in [("bin/sample-tool", "com.example.sample-tool.sample-tool", "(adhoc)"), ("bin/sample-copy", "com.example.sample-tool.sample-tool", "(adhoc)"),
                                          ("Sample Viewer.app", "com.example.sample-tool.viewer", "(adhoc,runtime)"), ("Sample Viewer.app/Contents/Helpers/sample-helper", "com.example.sample-tool.sample-helper", "(adhoc,runtime)"),
                                          ("Sample Viewer.app/Contents/Frameworks/libsample.dylib", "com.example.sample-tool.libsample.dylib", "(adhoc,runtime)")] {
            let said = try signed("\(package)/\(path)")
            XCTAssertTrue(said.contains("\nIdentifier=\(identifier)\n") && said.contains(flags), said)
        }
        func entitled(_ path: String) -> String { RawText.decode(Programs.run("/usr/bin/codesign", ["-d", "--entitlements", "-", "--xml", path])?.out ?? []) }
        XCTAssertTrue(entitled(viewer).contains("com.apple.security") && !entitled("\(viewer)/Contents/Helpers/sample-helper").contains("com.apple.security"))
        // No folder it was built in is in a program, nor this account, or a file's attributes, in the archive.
        for program in try Artifact(viewer).programs() + ["\(package)/bin/sample-tool"] {
            let text = RawText.decode(try Files.read(program))
            XCTAssertFalse(text.contains("\(Self.made!)/") || text.contains("\(NSHomeDirectoryForUser(NSUserName())!)/"), program)
        }
        let listed = RawText.decode(try XCTUnwrap(Programs.run("/usr/bin/tar", ["-tvzf", archive])).out).split(separator: "\n")
        XCTAssertTrue(!listed.isEmpty && listed.allSatisfy { $0.split(separator: " ")[2...3] == ["root", "wheel"] && !$0.contains("/._") }, "\(listed)")
        // And nothing else anywhere.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "\(folder)/tmp").filter { $0.hasPrefix("sample-tool") || $0.hasPrefix("releasekit") }, [])
        XCTAssertEqual(try app.git("status", "--porcelain"), "")
        XCTAssertEqual(try app.git("config", "--local", "--list"), before)
    }

    // MARK: - What stops one

    func testWhatStopsIt() throws {
        try write("\(out)/other", "another file")
        func stops(_ status: Int32, _ says: String, _ lines: String, _ words: [String] = ["--local", "--sign", "adhoc"], _ more: [String: String] = [:], builds: Bool = false, line: UInt = #line) throws -> Ran {
            for name in ["sample-tool.tar.gz", "sample-tool.tar.gz.sha256"] { try write("\(out)/\(name)", "old") }
            let ran = try packages(lines, words, more, line: line)
            leavesNothing(ran, status, says, line: line)
            XCTAssertEqual(ran.hooks.contains { $0.hasPrefix("build ") }, builds, line: line)
            return ran
        }
        // Before anything is built.
        _ = try stops(1, "bin/package: this machine can't build sample-tool: no graphics card here.\n", "rk_preflight() { echo looked; echo 'no graphics card here.' >&2; return 3; }")
        XCTAssertTrue(read("run.err").hasPrefix("looked\n"))
        _ = try stops(1, "bin/package: this machine can't build sample-tool.\n", "rk_preflight() { false; echo 'never reached'; }")
        _ = try stops(1, "bin/package: 'no-such-tool' is not installed.\n", "RK_TOOLS=no-such-tool RK_TIP_MISSING_TOOL='a tip'")
        // No tip of an app's is read any more, that one's or another's.
        for folder in ["scripts", "Sources"] {
            for entry in try Files.tree("\(Self.root)/\(folder)") where entry.kind == .file {
                let text = RawText.decode(try Files.read("\(Self.root)/\(folder)/\(entry.path)"))
                XCTAssertFalse(["RK_TIP_", "rk_tip", "rk_die_tip"].contains(where: text.contains), entry.path)
            }
        }
        // One of Xcode's components is asked for every time, though it passed for this Xcode before.
        try write("\(folder)/tools/xcodebuild", "#!/bin/bash", "echo \"$*\" >>\"$R/asked\"", "echo \"Status: ${STATUS:-uninstalled}\"")
        chmod("\(folder)/tools/xcodebuild", 0o755)
        XCTAssertEqual(try packages("RK_XCODE_COMPONENTS=NewKit", ["--preflight"], ["STATUS": "installed"]).status, 0, read("run.err"))
        _ = try stops(1, "bin/package: this machine can't build sample-tool: Xcode's NewKit component isn't installed. Run: xcodebuild -downloadComponent NewKit.\n", "RK_XCODE_COMPONENTS=NewKit")
        XCTAssertEqual(read("asked"), "-showComponent NewKit\n-showComponent NewKit\n")
        _ = try packages("", ["--preflight"])
        XCTAssertEqual(read("asked").split(separator: "\n").count, 2, "an app that needs none never asks")
        unlink("\(folder)/tools/xcodebuild")
        _ = try stops(1, "bin/package: the checks wouldn't run as their Makefile says: ", "", ["--local", "--sign", "adhoc"], ["NARROWED": "1"])
        _ = try stops(1, "make was told not to run its commands. Unset MAKEFLAGS, then package again.\n", "", ["--local", "--sign", "adhoc"], ["MAKEFLAGS": "n"])
        // What make said of them lost: here its answer's file, taken away.
        try write("\(folder)/tools/make", "#!/bin/bash", "[ -z \"${RK_GATE_WHY:-}\" ] || /bin/unlink \"$RK_GATE_WHY\"")
        chmod("\(folder)/tools/make", 0o755)
        _ = try stops(1, "bin/package: make couldn't be asked whether the checks would run as their Makefile says; nothing was packaged or signed.\n", "")
        unlink("\(folder)/tools/make")
        for (lines, says) in [("RK_TOOL=", "the app sets no RK_TOOL"), ("unset -f rk_build", "the app defines no rk_build"), ("RK_STAGED_PATHS=a=bin", "RK_STAGED_PATHS takes SRC=DEST words"),
                              ("RK_ENTITLEMENTS=com.example.sample-tool.viewer=src/nothing", "RK_ENTITLEMENTS gives com.example.sample-tool.viewer ")] {
            XCTAssertTrue(try stops(2, "bin/package: \(says)", lines).err.hasPrefix("bin/package: \(says)"))
        }
        try write("\(out)/sample-tool.tar.gz", "old")
        XCTAssertEqual(try packages("RK_STAGED_PATHS=a=bin", ["--preflight", "--out", out]).status, 2)
        XCTAssertEqual(read("dist/sample-tool.tar.gz"), "old\n", "the preflight writes nothing")
        // A job that fails: each is named, its log shown, and the rest stopped.
        let gate = try stops(1, "bin/package: syntax failed; nothing was packaged or signed.\n", "RK_PACKAGE_GATES=syntax; rk_after_build() { did after; }", ["--local", "--sign", "adhoc"], ["FAILS": "syntax"], builds: true)
        XCTAssertTrue(gate.out.contains("    syntax FAILED in ") && gate.out.contains("the gate's own words\n") && !gate.hooks.contains("after"), gate.all)
        let job = try stops(1, "bin/package: smoke-build failed; nothing was packaged or signed.\n", "RK_PACKAGE_JOBS=smoke-build; during() { sleep 60; did 'never reached'; }", ["--local", "--sign", "adhoc"], ["FAILS": "smoke-build"], builds: true)
        XCTAssertTrue(job.out.contains("the job's own words\n") && job.out.contains("    build stopped after ") && !job.hooks.contains("never reached"), job.all)
        let build = try stops(1, "bin/package: build failed; nothing was packaged or signed.\n", "lint() { rk_say 'lint passed'; echo 'lint noise'; echo 'on its stderr' >&2; return 1; }; during() { rk_run_logged lint lint; did 'never reached'; }", builds: true)
        XCTAssertTrue(build.out.contains("bin/package: lint failed; nothing was packaged or signed. Full log: \(folder)/tmp/sample-tool-package.") && build.out.contains("lint noise\non its stderr\n") && !build.hooks.contains("never reached"), build.all)
        XCTAssertEqual(build.out.components(separatedBy: "==> lint passed").count, 2)
        // The update helper's own, its log shown, and the app's step never run.
        try write("\(folder)/tools/swift", "#!/bin/bash", "[ \"$1\" != --version ] || { echo 'Swift version 6.4.4 (stand-in)'; exit; }", "echo 'error: a stand-in build failure' >&2; exit 1")
        chmod("\(folder)/tools/swift", 0o755)
        let helper = try stops(1, "bin/package: releasekit-update failed; nothing was packaged or signed.\n",
                               "RK_HELPERS=releasekit-update RK_REPO=example/sample RK_UPDATE_INSTALLS='Updates it.'; rk_after_build() { did after; }", builds: true)
        XCTAssertTrue(helper.out.contains("    releasekit-update FAILED in ") && helper.out.contains("error: a stand-in build failure\n") && helper.out.contains("bin/package: swift couldn't build releasekit-update; its log: ")
            && !helper.hooks.contains("after"), helper.all)
        unlink("\(folder)/tools/swift")
        // The app's own step, by its own status; what names the plan to delete is above the lines of its log that are shown.
        let after = try stops(7, "bin/package: the app's own step after the build failed; nothing was packaged or signed. Its log: \(folder)/tmp/sample-tool-package.",
                              "rk_after_build() { echo \"error: unable to spawn process '/x/MetalToolchain/metal'\"; printf '%s\\n' {1..50}; echo \"the step's noise\"; return 7; }", builds: true)
        XCTAssertTrue(after.err.contains("the step's noise\n") && !after.err.contains("unable to spawn") && after.err.contains("Xcode's Metal tools have moved since the last build. Delete this folder") && !after.err.contains("rk_after_build"), after.err)
        let partway = try stops(1, "the app's own step after the build failed", "rk_after_build() { false; did 'never reached'; }", builds: true)
        XCTAssertFalse(partway.hooks.contains("never reached"))
        // What the build names, and what it makes of it.
        let prints = "\n  (rk_build prints each artifact's path, one a line, and nothing else on stdout.)\n"
        for (lines, says) in [
            ("during() { echo words; }", "the app's build named words, which is no built binary or .app bundle.\(prints)"), ("rk_build() { did 'build it'; }", "the app's build named no binary or .app bundle.\(prints)"),
            ("RK_BINARY_COPIES=a=b", "RK_BINARY_COPIES copies b, which the app's build made no binary of"), ("RK_BINARY_COPIES=sample-tool=sample-tool", "RK_BINARY_COPIES makes sample-tool, which the app's build already made"),
            ("RK_HELPERS=other", "RK_HELPERS names other, which the app's build made no binary of"), ("RK_STAGED_PATHS=nothing=a", "RK_STAGED_PATHS stages nothing, which isn't there"),
            ("RK_STAGED_PATHS='src=a VERSION=a'", "RK_STAGED_PATHS stages two things as a"), ("RK_BINARY_ID_PREFIX=com.example.other", "Sample Viewer.app's CFBundleIdentifier, 'com.example.sample-tool.viewer', is not com.example.other or under it"),
            ("during() { echo \"$RK_LOG_DIR/build/sample-tool\"; }", "the app's build made two binaries named sample-tool"), ("RK_MIN_MACOS=13 RK_ARCHS=arm64", "sample-tool (arm64) is built for macOS 14.0, newer than RK_MIN_MACOS 13"),
            ("RK_ARCHS='arm64 x86_64'", "sample-tool has no x86_64 slice, though RK_ARCHS says it runs on x86_64 (it holds: arm64)"),
            ("rk_manifest_fields() { echo '\"a\": 1'; false; echo '\"b\": 2'; }", "the app's own manifest fields failed; nothing was packaged."),
            ("rk_manifest_fields() { echo '\"version\": 1'; }", "the app's manifest fields hold \"version\", which is the manifest's own field"),
        ] { _ = try stops(1, "bin/package: \(says)", lines, builds: true) }
        XCTAssertEqual(read("dist/other"), "another file\n")
        // Questions, which write nothing, leave an earlier archive.
        try write(archive, "old")
        for words in [["--help"], ["--preflight"], ["--toolchain"], ["--xcode-components"]] {
            let asked = try packages("RK_PACKAGE_GATES=syntax RK_PACKAGE_JOBS=smoke-build; rk_preflight() { did preflight; }", words + ["--out", out])
            XCTAssertEqual(asked.status, 0, words[0])
            XCTAssertEqual(asked.hooks, words == ["--preflight"] ? ["preflight"] : [], "\(words[0]) builds and checks nothing")
        }
        XCTAssertEqual(read("dist/sample-tool.tar.gz"), "old\n")
    }

    /// What an assembled installer's half says too: read there, and held to what the build made before anything is signed.
    func testWhatTheInstallerNames() throws {
        try app.put("releasekit.conf", "hardened_runtime=bundles")
        func half(_ binaries: String) throws { try app.put("install.app.sh", "RK_TOOL=sample-tool RK_DISPLAY_NAME='Sample Tool' RK_ARCHS=arm64 RK_PRIVACY_GRANTS=full-disk-access RK_BINARIES='\(binaries)'") }
        try half("sample-tool sample-copy")
        let ran = try packages("RK_BINARY_COPIES=sample-copy=sample-tool")
        XCTAssertEqual(ran.status, 0, ran.all)
        XCTAssertTrue(ran.out.contains("==> Packaging Sample Tool 0.0.1 ("), ran.out)
        let manifest = try manifest()
        XCTAssertTrue(manifest.contains("\n  \"privacy_grants\": \"full-disk-access\",\n  \"launch_services\": false,\n"), manifest)
        // A mismatch is named a line each, all in one run.
        try half("sample-tool viewer")
        let parted = try packages("RK_BINARY_COPIES=extra=sample-tool")
        leavesNothing(parted, 1, "bin/package: ")
        XCTAssertEqual(parted.err, "bin/package: the build made bin/extra, which install.app.sh names in neither RK_BINARIES nor RK_HELPERS, so no install would put it in place.\n"
            + "bin/package: install.app.sh names viewer in RK_BINARIES, but the build made no bin/viewer, so every install would refuse the archive.\n")
        for (lines, name) in [("RK_DISPLAY_NAME=Other", "RK_DISPLAY_NAME"), ("RK_ARCHS='arm64 x86_64'", "RK_ARCHS"), ("RK_HELPERS=other", "RK_HELPERS")] {
            try app.put("install.app.sh", "RK_TOOL=sample-tool RK_DISPLAY_NAME='Sample Tool' RK_ARCHS=arm64 RK_HELPERS=helper")
            let two = try packages(lines)
            leavesNothing(two, 2, name)
            XCTAssertTrue(two.hooks.isEmpty && two.err.hasPrefix("bin/package: "), two.all)
        }
        // Nor is a setting it doesn't know taken for none.
        try app.put("releasekit.conf", "installer=own", "hardened_runtime=some")
        let unknown = try packages()
        XCTAssertTrue(unknown.status == 2 && unknown.hooks.isEmpty && unknown.err.contains("releasekit.conf") && unknown.err.contains("hardened_runtime=some"), unknown.all)
    }

    /// What the app says of its binaries and a file no list can hold, before anything is signed; the manifest as it is;
    /// and then only the archive's own files.
    func testWhatStopsItLast() throws {
        for (signs, lines, says) in [
            (false, "RK_BINARY_COPIES=other=sample-tool; rk_binary_version() { echo soon; }", "the app's version for bin/other is 'soon', not a version like 1.2.3."),
            (false, "RK_BINARY_COPIES=other=sample-tool; rk_binary_version() { false; echo 1.2.3; }", "the app's version for bin/other couldn't be read; nothing was packaged."),
            (true, "mkdir -p \"$R/odd\"; ln -sfn /etc/hosts \"$R/odd/link\"; RK_STAGED_PATHS=../odd=odd", "odd/link is a link to /etc/hosts, which isn't a file or folder of the archive\n"),
            (true, "rk_manifest_fields() { echo '\"a\": nope'; }", "manifest.json is not JSON a property list can hold; check the app's manifest fields:\n{\n"),
            // The archive written, and its checksum not.
            (true, "during() { mkdir -p \"$R/dist/sample-tool.tar.gz.sha256/a\"; }", "it ended partway, so this is a failure\n"),
        ] {
            let ran = try packages(lines)
            XCTAssertEqual(ran.status, 1)
            XCTAssertTrue(ran.err.contains("bin/package: \(says)"), ran.err)
            XCTAssertEqual(ran.out.contains("==> Signing"), signs, ran.out)
            XCTAssertFalse(ran.err.contains("signing failed"), ran.err)
            XCTAssertFalse(exists("dist/sample-tool.tar.gz") || exists("dist/sample-tool.tar.gz.sha256"))
        }
        // One that says nothing of a binary leaves it out, and a helper is never asked about.
        let ran = try packages("RK_BINARY_COPIES='other=sample-tool helper=sample-tool' RK_HELPERS=helper; rk_binary_version() { did \"asked $1\"; }", ["--local", "--sign", "adhoc"], ["ALONE": "1"])
        XCTAssertEqual(ran.hooks.filter { $0.hasPrefix("asked") }, ["asked other"])
        XCTAssertTrue(try manifest().contains("\n  \"binary_versions\": {\"sample-tool\": \"0.0.1\"}\n}\n"))
    }

    // MARK: - The checkout, and what a shared build made

    private let release = ["SAMPLE_ACCOUNT": "example.1password.com", "SAMPLE_ITEM": "op://Vault/Item"]
    /// A key source of the app's own, which refuses by its own status, so nothing is ever signed with it.
    private let source = "RK_RELEASE_SHA1=\(String(repeating: "A", count: 40)); rk_key_source() { did \"told $3\"; return 3; }\n"

    func testACheckoutThatChangesAsItIsBuilt() throws {
        let edit = "during() { did \"outside $RK_PACKAGE_OUTSIDE\"; echo '/* an edit */' >>\"$RK_ROOT/src/sample-tool.c\"; }\n"
        let head = try app.git("rev-parse", "--short=12", "HEAD"), refused = "bin/package: the checkout changed while it was being built, so what was built isn't commit \(head); nothing was packaged or signed. Since it began:\n"
        func back() throws { try app.git("reset", "-q", "--hard", head); try app.git("clean", "-qfd", "-e", "vendor") }
        func marked(_ dirty: Bool, line: UInt = #line) throws { XCTAssertTrue(try manifest().contains("\"commit\": \"\(head)\",\n  \"dirty\": \(dirty),"), line: line) }

        // A release, or a build signed ahead for one: refused before the key source is asked.
        let changed = try packages(source + edit, [], release)
        leavesNothing(changed, 1, "\(refused)     M src/sample-tool.c\n  Package again with nothing else writing in the checkout. If nothing else was, the app's own build or checks did: have git ignore a new file they write, and commit a tracked one as they write it.\n")
        XCTAssertTrue(changed.hooks.contains("outside refused") && !changed.hooks.contains { $0.hasPrefix("told") }, "\(changed.hooks)")
        leavesNothing(try packages(source, [], release), 1, "bin/package: the working tree has changes. Commit them, or use --local.\n")
        try back()
        leavesNothing(try packages(source + "during() { cd \"$RK_ROOT\"; git commit -q --allow-empty -m other; }", [], release), 1, "\(refused)    now on commit ")
        try back()
        // A new file, where the person's settings hide such ones, made by the app's last step.
        try app.git("config", "status.showUntrackedFiles", "no")
        leavesNothing(try packages(source + "rk_after_build() { : >\"$RK_ROOT/a stray file\"; }", [], release), 1, "\(refused)    ?? \"a stray file\"\n")
        leavesNothing(try packages(source, [], release), 1, "bin/package: the working tree has changes.")
        try app.git("config", "--unset", "status.showUntrackedFiles")
        try back()
        // An edit to a file git was told to overlook, which no status shows.
        try app.git("update-index", "--assume-unchanged", "src/version.h")
        try app.put("src/version.h", "/* an edit */")
        XCTAssertEqual(try app.git("status", "--porcelain"), "")
        leavesNothing(try packages(source, [], release), 1, "bin/package: git was told to overlook changes in src/version.h, so nothing would say what was changed there, and nothing was packaged or signed.")
        XCTAssertEqual(try packages().status, 0, read("run.err"))
        try marked(true)
        try app.git("update-index", "--no-assume-unchanged", "src/version.h")
        try back()
        leavesNothing(try packages(source + edit, ["--local", "--sign", "op"], release), 1, refused)
        // One that began with changes is signed as it is asked to be, since its builder knew.
        let knew = try packages(source + edit, ["--local", "--sign", "op"], release)
        XCTAssertEqual(knew.status, 3, knew.all)
        XCTAssertTrue(knew.hooks.contains("told sample-tool 0.0.1 (\(head), uncommitted changes)") && knew.err.hasSuffix("bin/package: signing failed\n") && !exists("dist/sample-tool.tar.gz"), knew.all)
        try back()
        XCTAssertTrue(try packages(source, ["--local", "--sign", "op"], release).hooks.contains("told sample-tool 0.0.1 (\(head))"))

        // Any other local package is marked.
        let local = try packages(edit)
        XCTAssertEqual(local.status, 0, local.all)
        XCTAssertTrue(local.out.contains("==> The checkout changed while it was being built, so this is marked as \(head) with uncommitted changes. Since it began:\n     M src/sample-tool.c\n") && local.hooks.contains("outside allowed"), local.out)
        try marked(true)
        let committed = try packages("during() { cd \"$RK_ROOT\"; git commit -qam other; }")
        XCTAssertTrue(committed.status == 0 && !committed.out.contains("The checkout changed"), committed.all)
        try marked(true)
        try back()
        // One that began clean, and is clean again on another commit, isn't the one it began on.
        let moved = try packages("during() { cd \"$RK_ROOT\"; echo '/* an edit */' >>src/sample-tool.c; git commit -qam other; }")
        XCTAssertEqual(moved.status, 0, moved.all)
        XCTAssertTrue(moved.out.contains("so this is marked as \(head) with uncommitted changes. Since it began:\n    now on commit \(try app.git("rev-parse", "--short=12", "HEAD"))\n"), moved.out)
        XCTAssertEqual(try app.git("status", "--porcelain"), "")
        try marked(true)
        try back()
        // What git ignores, and a tracked file's own bytes again, change nothing.
        let same = try packages("during() { cd \"$RK_ROOT\"; mkdir -p dist; cp src/version.h dist/a; cat dist/a >src/version.h; echo >\"$RK_LOG_DIR/build/.another-build.made\"; }")
        XCTAssertTrue(same.status == 0 && !same.out.contains("The checkout changed"), same.all)
        try marked(false)
        // git that says nothing is never taken for a clean checkout.
        try write("\(folder)/tools/git", "#!/bin/bash", "case \"$*\" in *status*) [ -e \"$R/mute\" ] && exit 1 ;; esac", "exec \(try XCTUnwrap(Programs.find("git", path: Repo.path))) \"$@\"")
        chmod("\(folder)/tools/git", 0o755)
        leavesNothing(try packages("during() { : >\"$R/mute\"; }"), 1, "bin/package: git couldn't read the checkout again after the build; nothing was packaged or signed.\n")
        leavesNothing(try packages(), 1, "bin/package: git couldn't say whether the working tree has changes; nothing was packaged or signed.\n")
    }

    func testWhatASharedBuildMade() throws {
        func taken(_ name: String) -> String {
            "bin/package: \(name) isn't the one this package built: another build in this checkout took it, so package again.\n  If nothing else was building here, none of RK_PACKAGE_JOBS built it: name its target there, and in .PHONY.\n"
        }
        // A copy that another build of the checkout does something to as it is made.
        let tools = "\(folder)/tools"
        for tool in ["cp", "ditto"] { try write("\(tools)/\(tool)", "#!/bin/bash", "/\(tool == "cp" ? "bin" : "usr/bin")/\(tool) \"$@\"", "status=$?", "case \"$2\" in *-stage.*/\(tool == "cp" ? "bin/sample-tool" : "Sample\\ Viewer.app")) . \"$R/as-copied\" ;; esac", "exit $status"); chmod("\(tools)/\(tool)", 0o755) }
        let records = "record() { printf '%s\\n' \"$2\" >\"${1%/*}/.${1##*/}.made\"; }\nduring() { record \"$RK_LOG_DIR/build/Sample Viewer.app\" \"$RK_PACKAGE_RUN\"; record \"$RK_LOG_DIR/build/sample-tool\" \"$RK_PACKAGE_RUN\"; }\n"
        func copied(_ lines: String) throws -> Ran {
            try write("\(folder)/as-copied", "made=\"${1%/*}/.${1##*/}.made\"", lines)
            return try packages(records)
        }
        XCTAssertEqual(try copied("").status, 0, read("run.err"))
        let bundle = "case \"$1\" in *.app)"
        for lines in ["\(bundle) echo >\"$made\" ;; esac", "\(bundle) echo another >\"$made\" ;; esac", "\(bundle) : >\"$made\"; rm -rf \"${1:?}\" ;; esac", "\(bundle) rm -f \"${made:?}\" ;; esac"] {
            leavesNothing(try copied(lines), 1, taken("Sample Viewer.app"))
        }
        leavesNothing(try copied("case \"$1\" in */sample-tool) rm -f \"${made:?}\" ;; esac"), 1, taken("sample-tool"))
        // What no job built: the last package's, one made by hand, and one of a run the shell still names.
        try write("\(folder)/as-copied", "")
        let last = "\(folder)/last/sample-tool"
        try write(last, bytes: try Files.read("\(Self.made!)/built/sample-tool"))
        chmod(last, 0o755)
        for run in ["earlier", "", "mine"] {
            try BuildRecord.write(last, run: run)
            leavesNothing(try packages("rk_build() { echo '\(last)'; }"), 1, taken("sample-tool"))
        }
        unlink(BuildRecord.record(last))
        XCTAssertEqual(try packages("rk_build() { echo '\(last)'; }").status, 0)
        // A file of the checkout's edited as a program is copied is seen too, every copy being made before the look.
        try write("\(folder)/as-copied", "case \"$1\" in */sample-tool) echo '/* an edit */' >>\"$R/app/src/version.h\" ;; esac")
        let edited = try packages("RK_STAGED_PATHS=src/version.h=share/version.h")
        XCTAssertTrue(edited.status == 0 && edited.out.contains("with uncommitted changes. Since it began:\n     M src/version.h\n"), edited.all)
    }

    // MARK: - Which identity signs

    func testWhichIdentitySigns() throws {
        func opts(_ words: String, op: Bool = false, conf: String = "installer=own\n", _ lines: String = "", _ more: [String: String] = [:], line: UInt = #line) throws -> Ran {
            try app.put("releasekit.conf", conf)
            if op { try write("\(folder)/tools/op", "#!/bin/bash", "echo \"$*\" >>\"$R/op\"", "exit 1"); chmod("\(folder)/tools/op", 0o755) } else { unlink("\(folder)/tools/op") }
            return try packages(lines, words.words, release.merging(more) { $1 }, line: line)
        }
        let missing = "bin/package: local_sign=op signs a local build with the release identity, and the 1Password CLI (op) is not installed.\nTo build without it: bin/package --local --sign adhoc\n"
        for words in ["--local", "--local --sign op"] {
            leavesNothing(try opts(words), 1, missing)
            XCTAssertFalse(read("run.out").contains("==> Packaging"))
        }
        try app.put("install.app.sh", "RK_RELEASE_SHA1=\(String(repeating: "B", count: 40))")
        XCTAssertTrue(try opts("--local", conf: "").err.contains("--sign adhoc (a pinned install.sh refuses it; make install-test passes it)\n"))
        unlink("\(app.root)/install.app.sh")
        try app.git("checkout", "-q", ".")
        leavesNothing(try packages("", ["--sign", "adhoc"]), 1, "bin/package: a release must be signed with the release identity (--sign op).\n")
        // With a key source the app's own, its status is the package's; with auto, only one that could sign now is asked.
        XCTAssertEqual(try opts("--local", source).status, 3)
        XCTAssertEqual(try opts("--local", source + "rk_key_source_possible() { return 1; }").status, 3, "never ad hoc but by the app's own setting")
        XCTAssertEqual(try opts("--local", conf: "installer=own\nlocal_sign=auto\n", source + "rk_key_source_possible() { did \"asked $1\"; return 0; }").status, 3)
        XCTAssertTrue(read("hooks").contains("asked sample-tool\n"))
        for lines in ["", source + "rk_key_source_possible() { return 1; }"] {
            let adhoc = try opts("--local", conf: "installer=own\nlocal_sign=auto\n", lines)
            XCTAssertTrue(adhoc.status == 0 && adhoc.out.contains(", uncommitted changes), signing: adhoc\n"), adhoc.all)
        }
        // What it lacks is named before the build, both at once, and a local build is told how to go without.
        let lacks = try opts("--local", op: true, "", ["SAMPLE_ACCOUNT": ""])
        leavesNothing(lacks, 2, "bin/package: SAMPLE_ACCOUNT is not set.")
        XCTAssertTrue(lacks.err.contains("no signing identity is pinned") && lacks.err.hasSuffix("To build without them: bin/package --local --sign adhoc\n") && !lacks.hooks.contains { $0.hasPrefix("build") }, lacks.err)
        XCTAssertFalse(exists("op"))

        // An installed key source is loaded once, before the build, for the release identity alone.
        try app.git("checkout", "-q", ".")
        let installed = try write("\(folder)/installed/key-source.sh", "echo sourced >>\"$R/hooks\""), named = ["RK_KEY_SOURCE_PATH": installed]
        for words in [["--local", "--sign", "adhoc"], ["--local", "--preflight"], ["--help"]] {
            let ran = try opts(words.joined(separator: " "), op: true, "", named)
            XCTAssertTrue(ran.status == 0 && !ran.hooks.contains("sourced") && !exists("op"), ran.all)
        }
        let op = try opts("--local --sign op", op: true, "RK_RELEASE_SHA1=\(String(repeating: "A", count: 40)) FAILS=build", named)
        XCTAssertEqual(op.hooks.map { String($0.prefix { $0 != " " }) }, ["sourced", "build"], op.all)
        // Without gh's sign-in a local package goes on, its build given the same helper, which then says what to do.
        let without = try packages("", ["--local", "--sign", "adhoc"], ["GH_OUT": "1"])
        XCTAssertTrue(without.status == 0 && without.hooks.first?.hasPrefix("build false 14.0 3 ") == true, without.all)
        XCTAssertEqual(without.err, "bin/package: gh isn't signed in, so this goes on with no GitHub sign-in: a private package can't be fetched\n")
    }

    /// What signing says through a package, and its status, as the last minor said them (test/fixtures/compat), with the
    /// release identity stood in for: op and security are made up, and codesign signs ad hoc and says an identity did.
    func testSigningSaysWhatItSaid() throws {
        let pin = "3064171442FE48CA98C043401B3449F73CA463B8", home = "\(folder)/home", source = "\(home)/.stand-in-signer/key-source.sh"
        for (tool, lines) in [
            ("op", ["echo \"${OP_SAYS:-[ERROR] not yet}\" >&2", "[ -n \"${OP_GIVES:-}\" ] || exit 1", "while [ $# -gt 0 ]; do [ \"$1\" != --out-file ] || { echo p12 >\"$2\"; exit; }; shift; done", "echo password"]),
            ("security", ["case \"$1\" in -i) read -r line; echo \"${line%% *}\" >>\"$R/security\" ;; list-keychains) [ $# -gt 3 ] || echo \"    \\\"$R/case\\\"\" ;;", "find-identity) echo \"  1) ${FOUND:-\(pin)} \\\"Sample Signing\\\"\" ;; esac"]),
            ("codesign", ["[ -n \"${SIGNED_BY:-}\" ] || SIGNED_BY=\"sample-tool's stand-in certificate\"", "case \"$*\" in *--extract-certificates=cert*) printf %s \"$SIGNED_BY\" >cert0; exit ;; esac", "words=()", "while [ $# -gt 0 ]; do case \"$1\" in --keychain) shift ;; --sign) words+=(--sign -); shift ;; *) words+=(\"$1\") ;; esac; shift; done",
                          "/usr/bin/codesign \"${words[@]}\" || exit", "case \"${words[0]}\" in -dv) echo 'Authority=Sample Signing' >&2 ;; esac"]),
        ] {
            try write("\(folder)/tools/\(tool)", (["#!/bin/bash"] + lines).joined(separator: "\n"))
            chmod("\(folder)/tools/\(tool)", 0o755)
        }
        try write("\(home)/.local/bin/stand-in-signer", "#!/bin/sh")
        chmod("\(home)/.local/bin/stand-in-signer", 0o755)
        try app.put("releasekit.conf", "hardened_runtime=bundles")
        try app.put("install.app.sh", "RK_TOOL=sample-tool RK_IDENTITY='Sample Signing' RK_RELEASE_SHA1=\(pin)")
        func installs(_ possible: String) throws {
            try write(source, "declare -F rk_op_ask rk_op_say_ended >/dev/null || return 0", "RK_KEY_SOURCE_COMMAND=stand-in-signer RK_KEY_SOURCE_NAME='the stand-in signer'",
                      "rk_key_source_way() { echo \"$2's key comes from the stand-in signer\"; }", "rk_key_source() { printf 'stand-in p12' >\"$5\"; RK_KEY_VIA=remote RK_KEY_PASSWORD=stand-in; }",
                      "rk_key_done() { echo \"The stand-in signer heard: $*\" >&2; }", possible)
        }
        let half = "RK_RELEASE_SHA1=\(pin) RK_PIN_WHERE='RK_RELEASE_SHA1 in bin/lib/app.sh' RK_SIGNING_PAUSE=0 RK_SIGNING_TRIES=2 RK_SIGNING_WAIT=${WAIT-90}\n"
        let vault = "RK_KEY_SOURCE_NAME='the stand-in vault'\nrk_key_source() { printf 'stand-in p12' >\"$5\"; RK_KEY_VIA=remote RK_KEY_PASSWORD=stand-in; }\n"
            + "rk_key_source_way() { echo \"$2's key comes from the stand-in vault\"; }\nrk_key_done() { echo \"The stand-in vault heard: $*\" >&2; }\n"
        func says(_ golden: String, _ lines: String = "", _ words: String = "--local --sign op", _ more: [String: String] = [:], line: UInt = #line) throws {
            unlink("\(folder)/security")
            let ran = try packages(half + lines, words.words, release.merging(more) { $1 }, line: line)
            let whole = try String(contentsOfFile: "\(Self.root)/test/fixtures/compat/\(golden)", encoding: .utf8).split(separator: "\n").map(String.init)
            let steps = #"^(==> |    \S+ passed in |\d+ jobs passed |TMP/|exit )"#
            XCTAssertEqual(ran.err.split(separator: "\n").map(String.init), whole.filter { $0.range(of: steps, options: .regularExpression) == nil }, "\(golden)\n\(ran.out)", line: line)
            XCTAssertEqual("exit \(ran.status)", whole.last, golden, line: line)
            for step in ["==> Packaging", "==> Signing", "==> Wrote"] { XCTAssertEqual(ran.out.contains(step), whole.contains { $0.hasPrefix(step) }, "\(golden): \(step)", line: line) }
        }
        try says("package-op-never-provided")
        try says("package-op-signed-out", "", "--local --sign op", ["OP_SAYS": "[ERROR] You are not currently signed in."])
        try says("package-op-bad-wait", "", "--local --sign op", ["WAIT": "soon"])
        XCTAssertFalse(exists("security"))
        try says("package-key-source-not-pinned", vault, "--local --sign op", ["FOUND": String(repeating: "F", count: 40)])
        try says("package-cant-build", "rk_preflight() { echo 'looked for the stand-in toolchain'; echo 'the stand-in toolchain is not installed'; return 1; }", "--preflight")
        // One another app installed, signing; too old, so that 1Password signs; and in place of an op that isn't there.
        let installed = ["RK_KEY_SOURCE_PATH": source]
        try installs("rk_key_source_possible() { return 0; }")
        try says("package-installed-key-source", "", "--local --sign op", installed)
        XCTAssertEqual(read("security"), "\"create-keychain\"\n\"unlock-keychain\"\n\"import\"\n\"set-key-partition-list\"\n")
        XCTAssertTrue(try manifest().contains("\n  \"signing\": \"op\",\n  \"certificate_sha1\": \"\(pin)\",\n"))
        // In that one signing, the manifest holds what the program came to, and the list what the manifest did.
        let package = "\(folder)/unpacked/sample-tool"
        XCTAssertEqual(Manifest(try manifest())?["binary_sha256"], try Checksum.sha256(file: "\(package)/bin/sample-tool"))
        XCTAssertTrue(read("unpacked/sample-tool/files.sha256").contains("\n\(try Checksum.sha256(file: "\(package)/manifest.json"))  ./manifest.json\n"))
        XCTAssertEqual(Programs.run("/usr/bin/codesign", ["--verify", "--strict", "--detached", "\(package)/files.sha256.signature", "\(package)/files.sha256"])?.status, 0)
        // A signature by another certificate never ships, and one the app pins anew as it is built is never signed with.
        for (lines, more, says) in [("", ["SIGNED_BY": "another"], "sign.sh: sample-tool is signed by certificate \(Checksum.sha1(Bytes("another".utf8))), not the pinned \(pin)\n"),
                                    ("RK_RELEASE_SHA1= RK_CERTIFICATE=release.der\nduring() { cp \"$R/other.der\" \"$RK_ROOT/release.der\"; }\n", [:], "nothing was signed.\n")] {
            try write("\(app.root)/release.der", bytes: try Self.certificate("one"))
            try write("\(folder)/other.der", bytes: try Self.certificate("other"))
            let refused = try packages(half + lines, ["--local", "--sign", "op"], release.merging(installed) { $1 }.merging(more) { $1 })
            XCTAssertTrue(refused.status != 0 && refused.err.contains(says) && refused.err.hasSuffix("bin/package: signing failed\n") && !exists("dist/sample-tool.tar.gz"), refused.all)
        }
        try installs("")
        try says("package-installed-key-source-old", "", "--local --sign op", installed.merging(["OP_GIVES": "1", "OP_SAYS": " "]) { $1 })
        unlink("\(folder)/tools/op")
        try says("package-local-op-missing", "", "--local")
        // One too old to sign, and one that isn't there, stand for no op: it says which, and then that.
        for (path, first) in [(source, "doesn't define what sample-tool's signing needs; install it again"), ("\(home)/nothing.sh", "")] {
            let refused = try packages(half, ["--local"], release.merging(["RK_KEY_SOURCE_PATH": path]) { $1 })
            leavesNothing(refused, 1, "bin/package: local_sign=op signs a local build with the release identity, and the 1Password CLI (op) is not installed.\n")
            XCTAssertTrue(refused.err.split(separator: "\n")[0].hasSuffix(first) && !refused.hooks.contains { $0.hasPrefix("build") }, refused.err)
        }
        try installs("rk_key_source_possible() { return 0; }")
        try says("package-installed-key-source-no-op", "", "--local", installed)
    }

    // MARK: - A release's own run, and an install test's

    func testWhoStartsIt() throws {
        let head = try app.git("rev-parse", "HEAD"), lines = source + "rk_preflight() { did \"preflight ${RK_RELEASE_RUN-none}\"; }"
        /// bin/package started by a shell that names a process, its own unless it is told another.
        func started(_ commit: String, pid: String = "$$", nested: Bool = false, words: String = "") throws -> [String] {
            try write("\(folder)/case", lines)
            unlink("\(folder)/hooks")
            let run = "RK_RELEASE_RUN=\"\(pid) 0 \(commit)\" \(nested ? "bash -c '\"$0\" \"$@\"; exit' " : "")'\(app.root)/bin/package' \(words) --out '\(out)'; exit"
            wait(try start(["/bin/bash", "-c", run], settings.merging(release) { $1 }))
            return read("hooks").split(separator: "\n").map { String($0.prefix { $0 != " " }) }
        }
        XCTAssertEqual(try started(head), ["build", "told"])
        XCTAssertEqual(try started(head, words: "--preflight"), ["preflight"])
        for (pid, nested) in [("1", false), ("$$", true)] { XCTAssertEqual(try started(head, pid: pid, nested: nested), ["preflight", "build", "told"]) }
        XCTAssertEqual(try started(String(repeating: "1", count: 40)), [])
        XCTAssertTrue(read("run.err").contains("bin/package: the checkout is on commit \(head.prefix(12)) now, not 111111111111, the one this release checked and was approved for, so nothing was packaged or signed."), read("run.err"))

        // One that names no commit is refused as well.
        XCTAssertEqual(try started(""), [])
        XCTAssertTrue(read("run.err").contains("bin/package: the checkout is on commit \(head.prefix(12)) now, not , the one this release checked"), read("run.err"))

        // An install test's own, whose hooks and jobs are told so, and its package gates left for its tests.
        try write("\(folder)/case", "RK_PACKAGE_GATES=syntax RK_PACKAGE_JOBS=smoke-build; rk_after_build() { did \"after $RK_INSTALL_TEST\"; }")
        unlink("\(folder)/hooks")
        let test = "RK_INSTALL_TEST_RUN=$$ RK_INSTALL_TEST_GATES_LATER='\(folder)/later' '\(app.root)/bin/package' --local --sign adhoc --out '\(out)'; exit"
        XCTAssertEqual(wait(try start(["/bin/bash", "-c", test], settings)), 0, read("run.err"))
        XCTAssertTrue(read("run.out").contains("==> Left for the tests to check: make syntax\n") && !read("run.out").contains("Checking beside the build"))
        XCTAssertEqual(read("later"), "syntax\n")
        XCTAssertEqual(read("hooks").split(separator: "\n").map { $0.split(separator: " ").prefix(2).joined(separator: " ") }.sorted(), ["after true", "build true", "smoke-build true"])
        leavesNothing(try packages("", ["--local", "--sign", "adhoc"], ["RK_INSTALL_TEST_GATES_LATER": "\(folder)/later"]), 1, "bin/package: RK_INSTALL_TEST_GATES_LATER is for the install test's own ad hoc package, and this is another: unset it, and package again.\n")
    }

    /// An app's build and its job, each waiting for the other to begin, pass only side by side. And an old checkout, as
    /// CheckoutCurrent says of it, is refused before either, and asked about by no release's run or question.
    func testSideBySideAndFromAnOldCheckout() throws {
        // The app's own step waits for a gate that ends after both.
        let met = try packages("RK_PACKAGE_GATES='syntax slow-gate' RK_PACKAGE_JOBS=smoke-build; rk_after_build() { did after; }\nduring() { : >\"$R/building\"; until grep -q smoke-build \"$R/hooks\"; do sleep 0.05; done; did 'build ended'; }",
                               ["--local", "--sign", "adhoc"], ["MEETS": "1"])
        XCTAssertEqual(met.status, 0, met.all)
        XCTAssertEqual(met.hooks.filter { $0 != "syntax" }.suffix(3), ["build ended", "slow-gate ended", "after"])
        // Each gate is named, and what one says to the terminal is there, as an affected canary does.
        XCTAssertTrue(met.out.contains("==> Checking beside the build: make syntax, make slow-gate\n") && met.out.contains("\npast the gate's log\n") && met.out.contains("4 jobs passed side by side in "), met.out)
        // A build that is all jobs: what rk_build names may still be being made as it ends.
        let whole = try packages("RK_PACKAGE_JOBS='slow-tool smoke-build'; rk_build() { echo \"$RK_ROOT/dist/slow-tool\"; did printed; }; rk_after_build() { did \"after $(\"$1\" --version)\"; }")
        XCTAssertEqual(whole.status, 0, whole.all)
        XCTAssertTrue(whole.out.contains("==> Building: make slow-tool, make smoke-build\n") && !whole.out.contains("Checking beside") && whole.hooks.last?.hasPrefix("after ") == true, whole.all)
        XCTAssertTrue(try manifest().contains("\"binary_sha256\"") && exists("unpacked/sample-tool/bin/slow-tool"))
        // One that runs its builds through a runner of its own inside its build.
        let nested = try packages("rk_job() { did \"nested $1\"; }; during() { mkdir \"$RK_LOG_DIR/nested\"; rk_side_by_side \"$RK_LOG_DIR/nested\" one two >&3; }")
        XCTAssertEqual(nested.status, 0, nested.all)
        XCTAssertEqual(nested.hooks.filter { $0.hasPrefix("nested") }.sorted(), ["nested one", "nested two"])
        XCTAssertTrue(nested.out.contains("2 jobs passed side by side in ") && nested.out.contains("1 job passed side by side in "), nested.out)

        try app.git("init", "-q", "--bare", "\(folder)/origin")
        try app.git("remote", "add", "origin", "\(folder)/origin")
        try app.git("commit", "-q", "--allow-empty", "-m", "newer")
        try app.git("push", "-q", "origin", "HEAD:main")
        try app.git("reset", "-q", "--hard", "HEAD~1")
        // Nothing is asked of a test, so the program, started by one, is told it is none.
        let program = try write("\(folder)/no-test", "#!/bin/bash", "unset RK_SANDBOX", "exec '\(Self.built)' \"$@\"")
        chmod(program, 0o755)
        // But what make starts is, or it would look for its program in the account's own store, and build it there.
        try write("\(folder)/tools/make", "#!/bin/bash", "export RK_SANDBOX=1", "exec '\(try XCTUnwrap(Programs.find("make", path: settings["PATH"]!)))' \"$@\"")
        chmod("\(folder)/tools/make", 0o755)
        settings["RK_PROGRAM_STORE"] = try store(program, root: "\(app.root)/vendor/ReleaseKit")
        let adhoc = ["--local", "--sign", "adhoc"], words = "bin/package: this checkout is 1 commit behind origin's main, so this would build old code; nothing was built."
        let old = try packages()
        leavesNothing(old, 1, words)
        XCTAssertTrue(old.hooks.isEmpty)
        XCTAssertEqual(try packages("RK_RELEASE_BRANCH=releases", adhoc).status, 0, read("run.err"))
        for question in [["--preflight"], ["--toolchain"], ["--help"], ["--xcode-components"]] { XCTAssertEqual(try packages("", question + ["--out", out]).status, 0, question[0]) }
        try write("\(folder)/case", source)
        wait(try start(["/bin/bash", "-c", "RK_RELEASE_RUN=\"$$ 0 \(try app.git("rev-parse", "HEAD"))\" '\(app.root)/bin/package' --out '\(out)'; exit"], settings.merging(release) { $1 }))
        XCTAssertTrue(read("hooks").contains("told ") && !read("run.err").contains(words), read("run.err"))
    }

    // MARK: - A gate's record

    /// What a record is good for is GateTests'; here, what a package asks of it and does with the answer.
    func testAGatesRecord() throws {
        let twelve = try app.git("rev-parse", "--short=12", "HEAD"), gates = "RK_PACKAGE_GATES=syntax\n"
        func makes(_ target: String, _ more: [String: String] = [:]) throws -> Outcome {
            let answer = try XCTUnwrap(Programs.run(try XCTUnwrap(Programs.find("make", path: settings["PATH"]!)), ["--no-print-directory", target], environment: settings.merging(more) { $1 }, in: app.root))
            return Outcome(status: answer.status, out: RawText.decode(answer.out), err: RawText.decode(answer.said))
        }
        func spared(_ ran: Ran, _ line: UInt = #line) -> Bool {
            XCTAssertEqual(ran.status, 0, ran.all, line: line)
            let isSpared = !ran.hooks.contains("syntax")
            XCTAssertEqual(ran.out.contains("==> Passed before, on this same tree (commit \(twelve)), so not run again: make syntax\n"), isSpared, ran.out, line: line)
            XCTAssertEqual(ran.out.contains("==> Checking beside the build: make syntax\n"), !isSpared, ran.out, line: line)
            return isSpared
        }
        XCTAssertFalse(spared(try packages(gates)))
        // The package's own run of it wrote one.
        XCTAssertTrue(spared(try packages(gates)))
        XCTAssertTrue(spared(try packages(gates + "RK_TOOLS=make")))
        // Another tool named is another toolchain, and the record is then of that one.
        XCTAssertFalse(spared(try packages(gates + "RK_TOOLS=tar")))
        XCTAssertFalse(spared(try packages(gates + "RK_TOOLS=make")))
        let made = try makes("syntax")
        XCTAssertTrue((made.out + made.err).contains("syntax passed on \(twelve): recorded"), made.out + made.err)
        // One written before the time a release gives counts for nothing.
        let head = try app.git("rev-parse", "HEAD"), later = Int(Date().timeIntervalSince1970) + 1000
        for (since, counts) in [(later, false), (0, true)] {
            try write("\(folder)/case", source + gates)
            wait(try start(["/bin/bash", "-c", "RK_RELEASE_RUN=\"$$ \(since) \(head)\" '\(app.root)/bin/package' --out '\(out)'; exit"], settings.merging(release) { $1 }))
            XCTAssertEqual(read("run.out").contains("==> Passed before"), counts, read("run.out"))
        }
        // A job is no check, so no record spares one.
        XCTAssertTrue(try packages(gates + "RK_PACKAGE_JOBS=smoke-build").hooks.contains("smoke-build false 14.0 allowed"))
        // With every gate recorded, one the environment would narrow is refused all the same: a build reads it too.
        leavesNothing(try packages(gates, ["--local", "--sign", "adhoc"], ["NARROWED": "1"]), 1, "bin/package: the checks wouldn't run as their Makefile says: NARROWED is set in the environment. Unset NARROWED, then package again.\n")
        XCTAssertEqual(read("hooks"), "")

        // A check inside the build, held to a record of its own name.
        let check = "specs() { did specs; [ \"$FAILS\" != specs ]; did 'specs passed'; }; during() { rk_gate_check build-specs specs; }\n"
        let recorded = "==> build-specs passed on \(twelve): recorded\n", trusted = "==> Passed before, on this same tree (commit \(twelve)), so not run again: build-specs\n"
        leavesNothing(try packages(check, ["--local", "--sign", "adhoc"], ["FAILS": "specs"]), 1, "bin/package: build failed; nothing was packaged or signed.\n")
        XCTAssertFalse(read("hooks").contains("specs passed"))
        let first = try packages(check), second = try packages(check)
        XCTAssertTrue(first.out.contains(recorded) && first.hooks.contains("specs passed"), first.all)
        XCTAssertTrue(second.out.contains(trusted) && !second.hooks.contains("specs"), second.all)
        for (lines, says) in [("during() { rk_gate_check 'a b' specs; }", "rk_gate_check takes a name a make target could have, not 'a b'"), ("during() { rk_gate_check specs; }", "rk_gate_check specs names no command to run")] {
            XCTAssertTrue(try packages(lines).out.contains("bin/package: \(says)\n"))
        }
        // A tree with changes trusts none and writes none, and so does a later commit for one trusted by commit.
        try app.put("notes.txt", "changed")
        XCTAssertFalse(spared(try packages(gates)))
        let changed = try packages(check)
        XCTAssertTrue(changed.hooks.contains("specs passed") && !changed.out.contains("recorded") && !changed.out.contains("Passed before"), changed.all)
        try app.git("commit", "-q", "--allow-empty", "-m", "the same tree", "--only")
        try app.git("checkout", "-q", "notes.txt")
        XCTAssertTrue(spared(try packages(gates)))
        XCTAssertTrue(try packages(check).hooks.contains("specs passed"))

        // Xcode's components, which a build target asks of bin/package.
        try write("\(folder)/case", "RK_XCODE_COMPONENTS=NewKit")
        try write("\(folder)/tools/xcodebuild", "#!/bin/bash", "echo \"$*\" >>\"$R/asked\"", "echo \"Status: ${STATUS:-uninstalled}\"")
        chmod("\(folder)/tools/xcodebuild", 0o755)
        let missing = try makes("releasekit-xcode-components")
        XCTAssertTrue(missing.status != 0 && missing.err.hasPrefix("bin/package: this machine can't build sample-tool: Xcode's NewKit component isn't installed. Run: xcodebuild -downloadComponent NewKit.\n"), missing.err)
        XCTAssertEqual(try makes("releasekit-xcode-components", ["STATUS": "installed"]).status, 0)
        XCTAssertEqual(read("asked"), "-showComponent NewKit\n-showComponent NewKit\n")
        // Stamped for this Xcode, a build isn't made to ask again.
        XCTAssertEqual(try makes("releasekit-xcode-components").status, 0)
        XCTAssertEqual(read("asked"), "-showComponent NewKit\n-showComponent NewKit\n")
    }

    /// A check that the app's own step after the build runs, held to a record of its own too, which a gate's line finds.
    func testARecordOfTheStepAfterTheBuild() throws {
        let check = "specs() { did specs; [ \"$FAILS\" != specs ]; did 'specs passed'; }; rk_after_build() { rk_gate_check after-specs specs; }\n"
        func isRecorded(line: UInt = #line) throws -> Int32 {
            try write("\(folder)/case", check)
            return wait(try start(["\(app.root)/vendor/ReleaseKit/scripts/gate-record", "--has", "after-specs"], in: app.root, settings), line: line)
        }
        let failed = try packages(check, ["--local", "--sign", "adhoc"], ["FAILS": "specs"])
        leavesNothing(failed, 1, "bin/package: the app's own step after the build failed; nothing was packaged or signed. Its log: ")
        XCTAssertTrue(failed.hooks.contains("specs") && !failed.hooks.contains("specs passed"))
        XCTAssertEqual(try isRecorded(), 1, read("run.err"))
        let first = try packages(check)
        XCTAssertTrue(first.status == 0 && first.hooks.contains("specs passed") && first.out.contains("==> after-specs passed on "), first.all)
        XCTAssertEqual(try isRecorded(), 0, read("run.err"))
        let second = try packages(check)
        XCTAssertTrue(second.status == 0 && !second.hooks.contains("specs") && second.out.contains("), so not run again: after-specs\n"), second.all)
        XCTAssertEqual(try isRecorded(), 0, read("run.err"))
    }

    // MARK: - What it is made of, and where

    /// Programs that say the folders they were built in, for two architectures, as an app's own build leaves them: what
    /// ships names neither folder, runs, and is signed; and what the build made is left as it was.
    func testTheFoldersItWasBuiltIn() throws {
        let home = "\(folder)/real home", own = "\(folder)/own", viewer = "\(own)/Sample Viewer.app", inside = "\(viewer)/Contents/MacOS"
        try write("\(own)/paths.c", "#include <stdio.h>", "int main(void) { puts(ROOT \"/src/a.c\"); puts(HOME \"/kit/b.c\"); puts(HOME \"uel/c.c\"); puts(HOME); return 0; }")
        func runs(_ words: [String], line: UInt = #line) throws -> String {
            let answer = try XCTUnwrap(Programs.run("/usr/bin/xcrun", words), line: line)
            XCTAssertEqual(answer.status, 0, RawText.decode(answer.said), line: line)
            return RawText.decode(answer.out)
        }
        let both = ["-arch", "arm64", "-arch", "x86_64", "-mmacosx-version-min=14.0"]
        _ = try runs(["clang", "-g"] + both + ["-DROOT=\"\(app.root)\"", "-DHOME=\"\(home)\"", "-c", "-o", "\(own)/paths.o", "\(own)/paths.c"])
        _ = try runs(["clang"] + both + ["-o", "\(own)/sample-tool", "\(own)/paths.o"])
        try FileManager.default.createDirectory(atPath: inside, withIntermediateDirectories: true)
        for name in ["Sample Viewer", "sample-second"] { try FileManager.default.copyItem(atPath: "\(own)/sample-tool", toPath: "\(inside)/\(name)") }
        // Left at another version, and with one of the two.
        try write("\(viewer)/Contents/Info.plist", "{ CFBundleExecutable = \"Sample Viewer\"; CFBundleIdentifier = \"com.example.sample-tool.viewer\"; CFBundleShortVersionString = \"9.9.9\"; }")
        let asBuilt = RawText.decode(try Files.read("\(own)/sample-tool"))
        XCTAssertTrue(asBuilt.contains("\(app.root)/") && asBuilt.contains("\(home)/"))
        XCTAssertEqual(try MachO("\(own)/sample-tool").slices.map(\.namesFolders), [true, true])
        let was = try Files.tree(own).filter { $0.kind == .file }.map { try Checksum.sha256(file: "\(own)/\($0.path)") }
        // A file with what macOS keeps beside its bytes, and another tar earlier on PATH, which takes none of its options.
        XCTAssertEqual(Programs.run("/usr/bin/xattr", ["-w", "com.example.note", "a", "\(app.root)/src/version.h"])?.status, 0)
        XCTAssertEqual(Programs.run("/usr/bin/chflags", ["hidden", "\(app.root)/src/version.h"])?.status, 0)
        try write("\(folder)/tools/tar", "#!/bin/bash", "case \"$*\" in *--uid*) exit 64 ;; esac", "exec /usr/bin/tar \"$@\"")
        chmod("\(folder)/tools/tar", 0o755)

        let ran = try packages("RK_ARCHS='arm64 x86_64' RK_BINARY_COPIES=sample-copy=sample-tool RK_STAGED_PATHS=src/version.h=lib/version.h\nrk_build() { echo \"$R/own/sample-tool\"; echo \"$R/own/Sample Viewer.app\"; }")
        XCTAssertEqual(ran.status, 0, ran.all)
        _ = try manifest()
        let package = "\(folder)/unpacked/sample-tool", shipped = "\(package)/bin/sample-tool"
        for program in [shipped, "\(package)/bin/sample-copy"] + ["Sample Viewer", "sample-second"].map({ "\(package)/Sample Viewer.app/Contents/MacOS/\($0)" }) {
            let text = RawText.decode(try Files.read(program))
            XCTAssertFalse(text.contains(app.root) || text.contains("\(home)/"), program)
            XCTAssertEqual(try MachO(program).slices.map(\.namesFolders), [false, false], program)
        }
        for arch in ["arm64", "x86_64"] { XCTAssertEqual(Programs.run("/usr/bin/codesign", ["--verify", "--strict", "--arch", arch, shipped])?.status, 0, arch) }
        // It runs, each path as long as it was, and one that only starts like the home is another's.
        func over(_ path: String) -> String { "/" + String(repeating: "_", count: path.utf8.count - 1) }
        XCTAssertEqual(RawText.decode(try XCTUnwrap(Programs.run(shipped, [])).out), "\(over(app.root))/src/a.c\n\(over(home))/kit/b.c\n\(home)uel/c.c\n\(over(home))\n")
        XCTAssertTrue(try runs(["nm", "-arch", "arm64", shipped]).contains(" T _main\n"), "its functions keep their names, for a crash report")
        XCTAssertNoThrow(try Artifact("\(package)/Sample Viewer.app").checkStamp(version: "0.0.1", commit: try app.git("rev-parse", "--short=12", "HEAD")))
        XCTAssertEqual(try Files.tree(own).filter { $0.kind == .file }.map { try Checksum.sha256(file: "\(own)/\($0.path)") }, was)
        // Nothing of the account, nor of a file's attributes or flags, in any header of the archive.
        let listed = RawText.decode(try XCTUnwrap(Programs.run("/usr/bin/tar", ["-tvzf", archive, "--numeric-owner"])).out).split(separator: "\n")
        XCTAssertTrue(listed.allSatisfy { $0.split(separator: " ")[2...3] == ["0", "0"] } && listed.contains { $0.hasSuffix("/lib/version.h") }, "\(listed)")
        let whole = try XCTUnwrap(Programs.run("/usr/bin/gzip", ["-dc", archive])).out
        var types: Set<UInt8> = [], at = 0
        while at + 512 <= whole.count, whole[at] != 0 {
            types.insert(whole[at + 156])
            let size = try XCTUnwrap(Int(RawText.decode(whole[(at + 124)..<(at + 136)]).trimmingCharacters(in: CharacterSet(charactersIn: " \0")), radix: 8))
            at += 512 + (size + 511) / 512 * 512
        }
        XCTAssertEqual(types, [UInt8(ascii: "0"), UInt8(ascii: "5")], "files and folders, and no extra record")
    }

    /// A library from Homebrew's folder, by a real program: refused before anything is signed, unless the app allows its root.
    func testWhatAProgramLoads() throws {
        let greeting = "/opt/homebrew/lib/libgreet.dylib", sample = "\(Self.root)/test/sample-app/src"
        for words in [["-dynamiclib", "-install_name", greeting, "-o", "\(folder)/libgreet.dylib", "\(sample)/viewer/greeting.c"], ["-o", "\(folder)/foreign/sample-tool", "\(sample)/sample-tool.c", "\(folder)/libgreet.dylib"]] {
            try FileManager.default.createDirectory(atPath: "\(folder)/foreign", withIntermediateDirectories: true)
            XCTAssertEqual(Programs.run("/usr/bin/xcrun", ["clang", "-arch", "arm64", "-mmacosx-version-min=14.0"] + words)?.status, 0)
        }
        let build = "rk_build() { echo \"$R/foreign/sample-tool\"; }; "
        leavesNothing(try packages(build), 1, "bin/package: sample-tool links a library outside the system (RK_ALLOWED_LIBRARY_ROOTS allows none of these):\n\(greeting)\n")
        XCTAssertEqual(try packages(build + "RK_ALLOWED_LIBRARY_ROOTS=/opt/homebrew/lib/").status, 0, read("run.err"))
    }

    // MARK: - One that is stopped

    func testOneThatIsStopped() throws {
        for (signal, toAll) in [(SIGTERM, false), (SIGINT, true), (SIGHUP, false)] {
            for name in ["hooks", "pids"] { unlink("\(folder)/\(name)") }
            try write(archive, "old")
            try write("\(folder)/case", "RK_PACKAGE_JOBS=smoke-build; during() { echo $$ >>\"$R/pids\"; sleep 300 & echo $! >>\"$R/pids\"; did building; wait; }")
            let pid = try start(["\(app.root)/bin/package", "--local", "--sign", "adhoc", "--out", out], settings)
            waitFor("pids", 2)
            XCTAssertEqual(kill(toAll ? -pid : pid, signal), 0)
            XCTAssertEqual(wait(pid), 128 + signal, read("run.err"))
            noneAlive()
            XCTAssertFalse(exists("dist/sample-tool.tar.gz"))
            XCTAssertFalse(read("run.out").contains("==> Signing"))
        }
    }
}
