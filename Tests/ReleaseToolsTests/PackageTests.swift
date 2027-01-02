import XCTest
@testable import ReleaseTools

/// What bin/package decides before it builds and after it has signed: what its words and an app's settings may be, whose
/// run it is, what the manifest holds and what of a checkout has changed. What only a whole packaging shows is
/// PackageRunTests'.
final class PackageTests: ToolsTestCase {
    private func says(_ status: Int32, _ words: String, file: StaticString = #filePath, line: UInt = #line, _ make: () throws -> Any) {
        XCTAssertThrowsError(try make(), file: file, line: line) { error in
            XCTAssertEqual((error as? Stop)?.words, words, file: file, line: line)
            XCTAssertEqual((error as? Stop)?.status, status, file: file, line: line)
        }
    }

    // MARK: - Its words, and who started it

    func testItsWords() throws {
        XCTAssertEqual(try PackageWords(["--local", "--sign", "adhoc", "--out", "a b"]), { var words = try! PackageWords([]); (words.isLocal, words.sign, words.out) = (true, "adhoc", "a b"); return words }())
        XCTAssertTrue(try PackageWords(["--preflight"]).preflight)
        XCTAssertEqual(try PackageWords(["--xcode-components"]).question, .xcodeComponents)
        for words in [["--toolchain", "--xcode-components"], ["--xcode-components", "--toolchain"]] { XCTAssertEqual(try PackageWords(words).question, .toolchain) }
        XCTAssertEqual(try PackageWords(["--local", "--help", "--nope"]).question, .help)
        says(2, "unknown option '--nope'") { try PackageWords(["--nope"]) }
        says(2, "--sign takes op or adhoc, not 'maybe'") { try PackageWords(["--sign", "maybe"]) }
        says(1, "--sign needs op or adhoc") { try PackageWords(["--sign"]) }
        says(1, "--out needs a directory") { try PackageWords(["--out", ""]) }
        // As the last minor said it, byte for byte.
        let help = try String(contentsOfFile: "\(Self.root)/test/fixtures/compat/package-help", encoding: .utf8)
        XCTAssertEqual(PackageWords.usage(name: "sample-tool", asset: "sample-tool-darwin-arm64.tar.gz", localSign: "op"), help)
        XCTAssertTrue(PackageWords.usage(name: "x", asset: "y", localSign: "auto").contains("""
                           Signs with the release identity when op is installed or a
                           key source could take the signing, ad-hoc otherwise. Pass --sign adhoc to skip 1Password on purpose.
            """))
    }

    func testWhoStartedIt() {
        func caller(_ release: String?, _ test: String?, local: Bool = true) -> PackageCaller { PackageCaller(releaseRun: release, installTestRun: test, parent: "12", local: local) }
        XCTAssertEqual(caller("12 1700000000 abc", nil).release, .init(since: 1_700_000_000, commit: "abc"))
        XCTAssertEqual(caller("12 0", nil).release, .init(since: 0, commit: ""))
        // Another process's, a nested run's, one cut short or none.
        for run in ["13 0 abc", "12", "12 x abc", "", nil] { XCTAssertNil(caller(run, nil).release) }
        XCTAssertTrue(caller(nil, "12").installTest)
        XCTAssertFalse(caller(nil, "13").installTest || caller(nil, "12", local: false).installTest || caller("12 0 abc", "12").installTest || caller(nil, nil).installTest)
    }

    // MARK: - An app's settings

    private let needed = ["RK_TOOL": "sample-tool", "RK_ASSET": "sample.tar.gz", "RK_BINARY_ID_PREFIX": "com.example.sample-tool", "RK_MIN_MACOS": "15"]
    private func settings(_ more: [String: String] = [:], conf: String = "", root: String = "/nowhere", defines: [String] = ["rk_build"]) throws -> PackageSettings {
        try PackageSettings(needed.merging(more) { $1 }, choices: Choices(text: Bytes(conf.utf8)), root: root, sees: defines.contains)
    }

    func testTheSettingsItTakes() throws {
        let plain = try settings()
        XCTAssertEqual([plain.name, plain.label, plain.progressLabel, plain.buildMinMacOS, plain.launchServices], ["sample-tool", "sample-tool", "sample-tool", "15", "false"])
        XCTAssertTrue(plain.archsSet.isEmpty && plain.archs == ["arm64"] && plain.update == nil)
        let whole = try settings(["RK_DISPLAY_NAME": "Sample", "RK_SIGNING_PROGRESS_LABEL": "it", "RK_ARCHS": " x86_64\tarm64 arm64", "RK_BUILD_MIN_MACOS": "16", "RK_PACKAGE_GATES": "lint spec-check",
                                  "RK_PACKAGE_JOBS": "tool-build", "RK_BINARY_COPIES": "a=b c=d", "RK_STAGED_PATHS": "src=share/src VERSION=extra/VERSION", "RK_HELPERS": "other releasekit-update",
                                  "RK_REPO": "example/sample", "RK_UPDATE_INSTALLS": "One.\nTwo.", "RK_PRIVACY_GRANTS": "full-disk-access", "RK_LAUNCH_SERVICES": "true", "RK_XCODE_COMPONENTS": "Metal",
                                  "RK_TOOLS": "jq"])
        XCTAssertEqual([whole.label, whole.progressLabel, whole.buildMinMacOS, whole.launchServices], ["Sample", "it", "16", "true"])
        XCTAssertEqual(whole.archs, ["x86_64", "arm64", "arm64"])
        XCTAssertEqual(whole.copies, [.init(name: "a", source: "b"), .init(name: "c", source: "d")])
        XCTAssertEqual(whole.staged, [.init(source: "src", destination: "share/src"), .init(source: "VERSION", destination: "extra/VERSION")])
        XCTAssertEqual(whole.update, .init(command: "sample-tool update", repository: "example/sample", installs: "One.\nTwo.", fetch: "gh", markers: ["bin/package", "install.sh"], archs: ["x86_64", "arm64"]))
        XCTAssertEqual(whole.commands(local: false, kitTools: ["make"]), ["git", "xcrun", "tar", "shasum", "otool", "lipo", "codesign", "ditto", "gh", "swift", "xcodebuild", "vtool", "make", "jq"])
        XCTAssertEqual(plain.commands(local: true, kitTools: ["make"]), ["git", "xcrun", "tar", "shasum", "otool", "lipo", "codesign", "ditto"])
        XCTAssertEqual(PackageSettings.missing("shellcheck"), "'shellcheck' is not installed. Run: brew install shellcheck")
        XCTAssertEqual(PackageSettings.missing("gh"), "'gh' is not installed.")
        // A folder of a command's name is none, though it may be entered.
        let places = try scratch(), tool = try write("\(places)/two/jq", "#!/bin/sh")
        try FileManager.default.createDirectory(atPath: "\(places)/one/jq", withIntermediateDirectories: true)
        XCTAssertNil(Programs.find("jq", path: "\(places)/one:\(places)/two"))
        chmod(tool, 0o755)
        XCTAssertEqual(Programs.find("jq", path: "\(places)/one:\(places)/two"), tool)
        // What an installer of the app's own does with its bundles isn't known unless the app says.
        XCTAssertNil(try settings(conf: "installer=own\n").launchServices)
        XCTAssertEqual(try settings(["RK_LAUNCH_SERVICES": "false"], conf: "installer=own\n").launchServices, "false")
    }

    func testTheSettingsItRefuses() throws {
        for name in needed.keys { says(2, "the app sets no \(name)") { try self.settings([name: ""]) } }
        let staged = "RK_STAGED_PATHS takes SRC=DEST words, DEST a new path in the archive folder (not bin/, VERSION, manifest.json, files.sha256, its signature or a bundle), not "
        let update = ["RK_HELPERS": "releasekit-update", "RK_REPO": "example/sample", "RK_UPDATE_INSTALLS": "Updates it."]
        for (more, words) in [
            (["RK_MIN_MACOS": "15.1"], "RK_MIN_MACOS takes a whole major version, such as 15, not '15.1'"),
            (["RK_ARCHS": "arm64 ppc"], "RK_ARCHS takes arm64 and x86_64, not ppc"), (["RK_ARCHS": " "], "RK_ARCHS names no architecture"),
            (["RK_PACKAGE_GATES": "a;b"], "RK_PACKAGE_GATES takes make targets other than build and releasekit-update, not 'a;b'"),
            (["RK_PACKAGE_GATES": "build"], "RK_PACKAGE_GATES takes make targets other than build and releasekit-update, not 'build'"),
            (["RK_PACKAGE_GATES": "syntax syntax"], "RK_PACKAGE_GATES names syntax twice"),
            (["RK_PACKAGE_JOBS": "releasekit-update"], "RK_PACKAGE_JOBS takes make targets other than build and releasekit-update, not 'releasekit-update'"),
            (["RK_PACKAGE_JOBS": "-j"], "RK_PACKAGE_JOBS takes make targets other than build and releasekit-update, not '-j'"),
            (["RK_PACKAGE_JOBS": "one one"], "RK_PACKAGE_JOBS names one twice, or as one of RK_PACKAGE_GATES too"),
            (["RK_PACKAGE_JOBS": "one", "RK_PACKAGE_GATES": "one"], "RK_PACKAGE_JOBS names one twice, or as one of RK_PACKAGE_GATES too"),
            (["RK_BINARY_COPIES": "a=b=c"], "RK_BINARY_COPIES takes COPY=SOURCE words, not 'a=b=c'"), (["RK_BINARY_COPIES": "a=b/c"], "RK_BINARY_COPIES takes COPY=SOURCE words, not 'a=b/c'"),
            (["RK_XCODE_COMPONENTS": "a;b"], "RK_XCODE_COMPONENTS takes the names of Xcode's components, not 'a;b'"),
            (["RK_PRIVACY_GRANTS": "camera"], "RK_PRIVACY_GRANTS takes full-disk-access, not 'camera'"), (["RK_LAUNCH_SERVICES": "yes"], "RK_LAUNCH_SERVICES takes true or false, not 'yes'"),
            (["RK_HELPERS": "sample-tool"], "RK_HELPERS takes the names of binaries in bin/ other than sample-tool, not 'sample-tool'"),
            (["RK_HELPERS": "a/b"], "RK_HELPERS takes the names of binaries in bin/ other than sample-tool, not 'a/b'"),
            (["RK_ENTITLEMENTS": "com.example"], "RK_ENTITLEMENTS takes IDENTIFIER=PLIST words, not 'com.example'"),
            (["RK_ENTITLEMENTS": "com.example=src/nothing"], "RK_ENTITLEMENTS gives com.example /nowhere/src/nothing, which is no property list"),
            (update.merging(["RK_REPO": ""]) { $1 }, "releasekit-update installs from RK_REPO's releases: set it where bin/package sees it"),
            (update.merging(["RK_UPDATE_INSTALLS": ""]) { $1 }, "releasekit-update's help says what an install replaces: set RK_UPDATE_INSTALLS"),
            (update.merging(["RK_UPDATE_COMMAND": "a\tb"]) { $1 }, "RK_UPDATE_COMMAND holds a control character: releasekit-update's settings are one line each"),
            (update.merging(["RK_UPDATE_MARKERS": "a\nb"]) { $1 }, "RK_UPDATE_MARKERS holds a control character: releasekit-update's settings are one line each"),
            (update.merging(["RK_UPDATE_INSTALLS": "a\u{7F}"]) { $1 }, "RK_UPDATE_INSTALLS holds a control character other than a newline"),
            (update.merging(["RK_MIN_MACOS": "13"]) { $1 }, "releasekit-update runs on macOS 14 or later, but RK_MIN_MACOS is 13"),
        ] { says(2, words) { try self.settings(more) } }
        for word in ["a", "=b", "a=", "a=/b", "a=b/../c", "a=bin", "a=bin/x", "a=VERSION", "a=manifest.json", "a=files.sha256", "a=files.sha256.signature", "a=X.app", "a=X.app/y"] { says(2, staged + "'\(word)'") { try self.settings(["RK_STAGED_PATHS": word]) } }
        says(2, "the app defines no rk_build") { try self.settings(defines: []) }
        says(2, "the app's checks before signing are make targets now, which bin/package runs beside the build.\n    name them in RK_PACKAGE_GATES and remove rk_checks (README.md, \"A gate's record\")") { try self.settings(defines: ["rk_build", "rk_checks"]) }
        let machine = try settings(["RK_BUILD_MIN_MACOS": "26", "RK_DISPLAY_NAME": "Sample"])
        XCTAssertNoThrow(try Package.holdMachine("arm64", macOS: "26.0.1", machine))
        says(1, "Sample releases are built on Apple Silicon (arm64) only.") { try Package.holdMachine("x86_64", macOS: "26.0", machine) }
        says(1, "macOS 26 or later is required (this machine runs 25.6).") { try Package.holdMachine("arm64", macOS: "25.6", machine) }
        says(1, "macOS 26 or later is required (this machine runs ).") { try Package.holdMachine("arm64", macOS: "", machine) }
    }

    // MARK: - The manifest

    func testTheManifestsFields() throws {
        XCTAssertEqual(try AppFields.read("\"tools\": {\"a\": \"1\"},\n\n\"n\": 1\n"), [.init(name: "tools", value: "{\"a\": \"1\"}"), .init(name: "n", value: "1")])
        XCTAssertEqual(try AppFields.read(""), [])
        for line in ["tools = 1", "\"tools\":1", "\"tools\": ", "\"a b\": 1", "\"\": 1"] { says(1, "the app's manifest fields hold '\(line)', not \"key\": <one line of JSON>") { try AppFields.read(line) } }
        for name in ["version", "commit", "dirty", "built_at", "signing", "certificate_sha1", "binary_sha256", "binaries_sha256", "archs", "min_macos", "binary_versions", "privacy_grants", "launch_services", "bundles", "update"] {
            says(1, "the app's manifest fields hold \"\(name)\", which is the manifest's own field") { try AppFields.read("\"\(name)\": 1") }
        }
        for version in ["1.2.3", "1.2.3-rc.1", "0.0.1+a"] { XCTAssertTrue(AppFields.isVersion(version), version) }
        for version in ["1.2", "1.2.3" + ".4","v1.2.3", "1.2.3-", "1.2.3 a", "1.2.3-a_b", ""] { XCTAssertFalse(AppFields.isVersion(version), version) }

        // As the last minor wrote it, line for line.
        let compat = try String(contentsOfFile: "\(Self.root)/test/fixtures/compat/manifest", encoding: .utf8)
        let app = try settings(["RK_ASSET": "sample-tool-darwin-arm64.tar.gz", "RK_MIN_MACOS": "14", "RK_ARCHS": "arm64 x86_64", "RK_HELPERS": "releasekit-update", "RK_REPO": "example/sample-tool",
                                "RK_UPDATE_INSTALLS": "Updates ~/.sample-tool and Sample Viewer.app. A running viewer\nkeeps running; restart it when you are ready.",
                                "RK_UPDATE_COMMAND": "sample-tool self-update", "RK_UPDATE_MARKERS": "bin/package src/version.h", "RK_PRIVACY_GRANTS": "full-disk-access", "RK_LAUNCH_SERVICES": "true"])
        func fields(_ settings: PackageSettings, _ sign: PackageSigning.Settled = .init(mode: "adhoc"), sums: [Manifest.Named], versions: [Manifest.Named]?) -> [Manifest.Named] {
            Package.fields(settings, version: "0.0.1", commit: "COMMIT", dirty: false, builtAt: "DATE", sign: sign, sums: sums, versions: versions)
        }
        let all = fields(app, sums: [.init(name: "releasekit-update", value: "SHA256"), .init(name: "sample-tool", value: "SHA256")], versions: [.init(name: "sample-tool", value: "0.0.1")])
        XCTAssertEqual(Manifest(fields: all, bundles: [.init(name: "Sample Viewer.app", identifier: "com.example.sample-tool.viewer", version: "0.0.1", sha256: "SHA256")]).text, compat)
        // One binary's sum by itself, the pin only of one signed with the release identity, and nothing that isn't there.
        let few = fields(try settings(conf: "installer=own\n"), .init(mode: "op", pin: "PIN"), sums: [.init(name: "sample-tool", value: "SHA256")], versions: nil)
        XCTAssertEqual(few.map(\.name), ["version", "commit", "dirty", "built_at", "signing", "certificate_sha1", "binary_sha256", "archs", "min_macos"])
    }

    // MARK: - The checkout

    func testACheckoutThatChanged() throws {
        let one = String(repeating: "1", count: 40), two = String(repeating: "2", count: 40)
        func read(_ commit: String?, _ status: String?, files: String? = "H src/a\n") throws -> Checkout {
            try Checkout.read(Git { words, _ in
                if words == ["rev-parse", "HEAD"] { return commit.map { Answer(out: Bytes("\($0)\n".utf8)) } ?? Answer(status: 128) }
                if words == Git.everyFile { return files.map { Answer(out: Bytes($0.utf8)) } ?? Answer(status: 1) }
                XCTAssertEqual(words, ["status", "--porcelain", "--untracked-files=normal"])
                return status.map { Answer(out: Bytes($0.utf8)) } ?? Answer(status: 1)
            }, or: "unread")
        }
        let began = try read(one, "")
        XCTAssertTrue(began.isClean)
        XCTAssertEqual(try read(one, "").changes(since: began), "")
        XCTAssertEqual(try read(two, " M src/a\n?? \"a stray file\"\n").changes(since: began), "    now on commit 222222222222\n     M src/a\n    ?? \"a stray file\"")
        XCTAssertEqual(try read(two, "").changes(since: began), "    now on commit 222222222222")
        for (commit, status) in [(nil, ""), (one, nil), ("", "")] as [(String?, String?)] { says(1, "unread") { try read(commit, status) } }
        says(1, "unread") { try read(one, "", files: nil) }
        // A file git was told to overlook may be changed, whatever its status says.
        let overlooked = try read(one, "", files: "H src/a\nh src/b\nS src/c\n")
        XCTAssertFalse(overlooked.isClean)
        XCTAssertEqual(overlooked.changes(since: began), "    git was told to overlook src/b\n    git was told to overlook src/c")
    }

    // MARK: - ReleaseKit's update helper

    /// A kit whose clean-env is a stand-in swift: it copies what MADE holds for the triple's architecture, unless the
    /// scratch folder is broken, and notes each build.
    func testTheUpdateHelpersBuild() throws {
        let folder = try scratch(), kit = "\(folder)/kit", made = "\(folder)/made", files = FileManager.default
        try write("\(folder)/a.c", "int main(void) { return 0; }")
        for (arch, macOS) in [("arm64", "15"), ("x86_64", "15"), ("arm64", "14")] {
            try files.createDirectory(atPath: "\(made)/\(macOS)", withIntermediateDirectories: true)
            XCTAssertEqual(Programs.run("/usr/bin/xcrun", ["clang", "-target", "\(arch)-apple-macosx\(macOS).0", "-o", "\(made)/\(macOS)/\(arch)", "\(folder)/a.c"])?.status, 0)
        }
        try write("\(kit)/Package.swift", "one")
        try write("\(kit)/Sources/A/a.swift", "one")
        try write("\(kit)/bin/clean-env", """
            #!/bin/bash
            while [ $# -gt 0 ]; do
              case "$1" in --scratch-path) scratch="$2" ;; --triple) triple="$2" ;; --show-bin-path) show=1 ;; esac
              shift
            done
            bin="$scratch/out" arch="${triple%%-*}"
            if [ -n "${show:-}" ]; then [ "$FAILS" != path ] && echo "$bin"; exit; fi
            echo "$triple $scratch" >>"$LOG"
            [ -z "${MEETS:-}" ] || for ((i = 0; i < 600; i++)); do [ "$(grep -c '^x86_64-\\|^arm64-' "$LOG")" -lt 2 ] || break; sleep 0.1; done
            [ "$i" != 600 ] || { echo "error: the other slice's build never started beside it"; exit 1; }
            [ "$FAILS" != "$arch" ] && [ ! -e "$scratch/broken" ] || { echo "error: a stand-in failure building for $arch"; exit 1; }
            mkdir -p "$bin"
            [ -e "$bin/releasekit-update" ] || { cp "$MADE/${MACOS:-15}/$arch" "$bin/releasekit-update"; echo "compiled $scratch" >>"$LOG"; }
            """)
        chmod("\(kit)/bin/clean-env", 0o755)
        let temporary = "\(folder)/tmp", log = "\(folder)/log"
        try files.createDirectory(atPath: temporary, withIntermediateDirectories: true)
        var runs = 0
        /// Its own words, and what it noted: each build by its triple, and each compiled.
        func builds(_ archs: [String], _ more: [String: String] = [:], version: String = "6.4.4") throws -> (said: String, noted: [String], out: String, logs: String) {
            runs += 1
            unlink(log)
            let logs = "\(folder)/logs\(runs)", out = "\(logs)/helper/releasekit-update"
            try files.createDirectory(atPath: logs, withIntermediateDirectories: true)
            var world = World.made(["PATH": "/usr/bin:/bin", "TMPDIR": temporary, "LOG": log, "MADE": made, "FAILS": "", "HOME": folder].merging(more) { $1 }, folder: folder)
            world.launch = { start in
                switch start.words.first {
                case "swift": Answer(out: Bytes("Swift version \(version)\n".utf8))
                case "xcrun": Answer(out: Bytes("an SDK\n".utf8))
                default: start.run()
                }
            }
            var said = ""
            do { try HelperBuild(kit: kit, out: out, logs: logs, minMacOS: "15", archs: archs, world: world).run() } catch let stop as Stop { said = stop.words }
            return (said, (Files.words(log) ?? "").components(separatedBy: "\n"), out, logs)
        }
        func kept() throws -> [String] { try files.contentsOfDirectory(atPath: temporary).filter { $0.hasPrefix("releasekit-update-build.") }.map { "\(temporary)/\($0)" }.sorted() }

        // Two architectures: each slice by its triple in a folder of its own, side by side, joined in one.
        let both = try builds(["arm64", "x86_64"], ["MEETS": "1"])
        XCTAssertEqual(both.said, "")
        XCTAssertEqual(try MachO(both.out).slices.map { "\($0.arch) \($0.minMacOS)" }.sorted(), ["arm64 [\"15.0\"]", "x86_64 [\"15.0\"]"])
        XCTAssertEqual(try kept().count, 1)
        let first = try kept()[0]
        XCTAssertEqual(Set(both.noted), ["arm64-apple-macosx15.0 \(first)/arm64", "x86_64-apple-macosx15.0 \(first)/x86_64", "compiled \(first)/arm64", "compiled \(first)/x86_64"])
        XCTAssertTrue(Files.isPrivate(first) && !files.fileExists(atPath: "\(first)/arm64/broken"))

        // One alone, as it is, in no universal header; and again, where nothing is compiled anew.
        let one = try builds(["arm64"]), folderOfOne = try XCTUnwrap(try kept().first { $0 != first })
        XCTAssertEqual(one.noted, ["arm64-apple-macosx15.0 \(folderOfOne)/arm64", "compiled \(folderOfOne)/arm64"])
        XCTAssertEqual(try Files.read(one.out), try Files.read("\(made)/15/arm64"))
        XCTAssertEqual(try builds(["arm64"]).noted, ["arm64-apple-macosx15.0 \(folderOfOne)/arm64"])
        // All its build depends on names another folder: another swift, and another of the kit's sources or versions.
        _ = try builds(["arm64"], version: "6.5")
        XCTAssertEqual(try kept().count, 3)
        try write("\(kit)/VERSION", "v1.2.3")
        _ = try builds(["arm64"])
        try write("\(kit)/Sources/A/a.swift", "two")
        _ = try builds(["arm64"])
        XCTAssertEqual(try kept().count, 5)

        // A kept folder whose program is no longer one, or where swift fails, is made again from nothing.
        let latest = try XCTUnwrap(try builds(["arm64"]).noted.first).components(separatedBy: " ")[1], folderOfLatest = (latest as NSString).deletingLastPathComponent
        for spoil in [{ try self.write("\(latest)/out/releasekit-update", "no program") }, { try self.write("\(latest)/broken", "") }] {
            _ = try spoil()
            let again = try builds(["arm64"])
            XCTAssertEqual(again.said, "")
            XCTAssertEqual(again.noted.last, "compiled \(latest)")
            XCTAssertEqual(try Files.read(again.out), try Files.read("\(made)/15/arm64"))
        }
        // One that others may read, or a link in its place, is never used: the run's own is.
        chmod(folderOfLatest, 0o755)
        let shared = try builds(["arm64"])
        XCTAssertEqual(shared.noted.last, "compiled \(shared.logs)/releasekit-update/arm64")
        try files.moveItem(atPath: folderOfLatest, toPath: "\(folder)/moved")
        chmod("\(folder)/moved", 0o700)
        symlink("\(folder)/moved", folderOfLatest)
        let linked = try builds(["arm64"])
        XCTAssertEqual(linked.noted.last, "compiled \(linked.logs)/releasekit-update/arm64")
        unlink(folderOfLatest)

        // What fails says so, with swift's own log.
        for arch in ["arm64", "x86_64"] {
            let failed = try builds(["arm64", "x86_64"], ["FAILS": arch])
            XCTAssertEqual(failed.said, "swift couldn't build releasekit-update for \(arch); its log: \(failed.logs)/releasekit-update.log")
            XCTAssertTrue(Files.words("\(failed.logs)/releasekit-update.log")?.contains("error: a stand-in failure building for \(arch)") == true)
            XCTAssertFalse(files.fileExists(atPath: failed.out))
        }
        let alone = try builds(["arm64"], ["FAILS": "arm64"])
        XCTAssertEqual(alone.said, "swift couldn't build releasekit-update; its log: \(alone.logs)/releasekit-update.log")
        try kept().forEach { try files.removeItem(atPath: $0) }
        XCTAssertTrue(try builds(["arm64"], ["MACOS": "14"]).said.hasPrefix("swift built no releasekit-update for arm64 and macOS 15 at \(temporary)/releasekit-update-build."))
        XCTAssertEqual(try builds(["arm64"], ["FAILS": "path"]).said, "swift couldn't say where it built releasekit-update for arm64")
        unlink("\(kit)/Package.swift")
        XCTAssertEqual(try builds(["arm64"]).said, "couldn't read what releasekit-update's build depends on in \(kit)")
        // As bin/package's job, which fails with it.
        XCTAssertEqual(HelperBuild.command([kit, "\(folder)/out", folder, "15", "arm64"], .made(["TMPDIR": temporary])), 1)
    }

    // MARK: - The installer test

    func testTheInstallTest() throws {
        func refused(_ words: [String], archive: String? = nil, later: String? = nil, _ says: String, line: UInt = #line) {
            self.says(2, says, line: line) { try InstallTest.Request(words, archive: archive, gatesLater: later, folder: "/here") }
        }
        XCTAssertEqual(try InstallTest.Request(["--expect", "a"], archive: "/a.tar.gz", gatesLater: nil, folder: "/here").more, ["--expect", "a"])
        XCTAssertEqual(try InstallTest.Request(["--archive-only", "out"], archive: "", gatesLater: "/later", folder: "/here").ahead, "/here/out")
        for words in [["--archive-only"], ["--archive-only", ""], ["--archive-only", "a", "b"]] {
            refused(words, "--archive-only takes the folder for the archive, and nothing else: the installer test's words go with the run that tests it")
        }
        refused(["--archive-only", "a"], archive: "/a.tar.gz", "--archive-only makes an archive, and RK_INSTALL_TEST_ARCHIVE hands it one: not both")
        refused([], later: "/later", "RK_INSTALL_TEST_GATES_LATER goes with --archive-only: the checks it sets aside would never run here")

        // The run, over a made-up machine: bin/package and the installer test are answered here.
        let folder = try scratch(), real = "\(folder)/real home", tree = String(repeating: "a", count: 40), store = "Library/Caches/ReleaseKit/gate-records/trees/\(tree)"
        let app = "\(folder)/app", kit = "\(app)/vendor/ReleaseKit", list = "    \"\(real)/Library/Keychains/login.keychain-db\"\n"
        try write("\(app)/bin/package", "#!/bin/sh")
        chmod("\(app)/bin/package", 0o755)
        try write("\(app)/install.sh", "one")
        for name in ["check", "check+full", "not a gate"] { try write("\(real)/\(store)/\(name)", "a record") }
        try write("\(real)/\(store)/others", "a record")
        chmod("\(real)/\(store)/others", 0o666)
        var ran: [[String]] = [], keychains = [list, list], wrote = 1, statuses: [Int32] = [0, 0], held: [String] = [], homes: Set<String> = []
        func tests(_ words: [String], _ more: [String: String] = [:]) throws -> (status: Int32, said: String) {
            (ran, held) = ([], [])
            var said = "", lists = keychains, ends = statuses
            let environment = ["HOME": real, "RK_REAL_HOME": real, "TMPDIR": folder, "PATH": "/usr/bin:/bin", "RK_KEY_SOURCE_PATH": "/installed"].merging(more) { $1 }
            var world = World.made(environment, folder: folder) { words, _ in words.last == "HEAD^{tree}" ? Answer(out: Bytes("\(tree)\n".utf8)) : nil }
            world.launch = { start in
                if start.words.first == "/usr/bin/security" {
                    XCTAssertEqual(start.environment["HOME"], real)
                    return Answer(out: Bytes(lists.removeFirst().utf8))
                }
                ran.append(start.words)
                let home = start.environment["HOME"]!
                homes.insert(home)
                XCTAssertTrue(home.hasPrefix("\(folder)/releasekit-install-test.") && start.environment["RK_SANDBOX"] == "1" && start.environment["RK_KEY_SOURCE_PATH"] == nil)
                XCTAssertTrue(Files.isFile("\(home)/Library/Keychains/login.keychain-db"))
                if start.words[0].hasSuffix("/bin/package") {
                    XCTAssertEqual(start.environment["RK_INSTALL_TEST_RUN"], "\(getpid())")
                    held = ((try? FileManager.default.contentsOfDirectory(atPath: "\(home)/\(store)")) ?? []).sorted()
                    for index in 0..<wrote { _ = try? self.write("\(start.words[5])/\(index).tar.gz", "an archive") }
                }
                return Answer(status: ends.removeFirst())
            }
            var status: Int32
            do {
                let request = try InstallTest.Request(words, archive: world.environment["RK_INSTALL_TEST_ARCHIVE"], gatesLater: nil, folder: folder)
                var test = InstallTest(kit: kit, app: app, request: request, world: world, say: { said += "\($0)\n" }, complain: { said += "\($0)\n" })
                status = try test.run()
            } catch let stop as Stop {
                said += stop.words
                status = stop.status
            }
            _ = Ending.shared.settle()
            return (status, said)
        }
        var ended = try tests(["--expect", "a"])
        let home = try XCTUnwrap(homes.first), sandbox = (home as NSString).deletingLastPathComponent
        XCTAssertEqual(ended.status, 0, ended.said)
        XCTAssertEqual(ran, [["\(app)/bin/package", "--local", "--sign", "adhoc", "--out", "\(sandbox)/dist"],
                             ["\(kit)/test/installer", "--install-sh", "\(app)/install.sh", "--archive", "\(sandbox)/dist/0.tar.gz", "--pass", "--no-register", "--expect", "a"]])
        XCTAssertEqual(held, ["check", "check+full"])
        XCTAssertFalse(Files.isThere(sandbox))
        // A store others may write is no store, and its records stay.
        chmod("\(real)/\(store)", 0o777)
        _ = try tests([])
        XCTAssertEqual(held, [])
        chmod("\(real)/\(store)", 0o755)
        // A ready archive is tested as it is, and a pinned installer is shown its own certificate.
        let ready = try write("\(folder)/ready.tar.gz", "an archive")
        try write("\(app)/install.app.sh", "RK_CERTIFICATE=certificates/a.der", "RK_IDENTITY='Sample Signing'")
        ended = try tests([], ["RK_INSTALL_TEST_ARCHIVE": ready])
        XCTAssertEqual(ran, [["\(kit)/test/installer", "--install-sh", "\(app)/install.sh", "--archive", ready, "--pass", "--no-register", "--certificate", "\(app)/certificates/a.der", "--authority", "Sample Signing"]])
        ended = try tests([], ["RK_INSTALL_TEST_ARCHIVE": "/nowhere.tar.gz"])
        XCTAssertTrue(ended == (2, "there is no archive at /nowhere.tar.gz (RK_INSTALL_TEST_ARCHIVE)"))
        // Only made, in a folder of this run's own.
        ended = try tests(["--archive-only", "ahead"])
        XCTAssertTrue(ended == (0, "install-test: \(folder)/ahead/0.tar.gz, not tested yet: RK_INSTALL_TEST_ARCHIVE hands it to the run that does\n"), ended.said)
        XCTAssertEqual(ran.count, 1)
        ended = try tests(["--archive-only", "ahead"])
        XCTAssertTrue(ended == (2, "\(folder)/ahead holds an archive already; give --archive-only a folder of this run's own"), ended.said)
        // Each status is its own, and a list that changed is a failure whatever it was.
        statuses = [3, 0]
        XCTAssertTrue(try tests([]) == (3, "") && ran.count == 1)
        statuses = [0, 4]
        XCTAssertTrue(try tests([]) == (4, ""))
        (statuses, wrote) = ([0, 0], 2)
        XCTAssertTrue(try tests([]) == (1, "bin/package wrote 2 archives, not one"))
        wrote = 1
        let changed = "  FAIL  this machine's keychain search list changed while the test ran, or lost its login keychain\n"
        for after in ["", "    \"/other\"\n"] {
            keychains = [list, after]
            XCTAssertEqual(try tests([]).said, changed)
        }
        keychains = ["    \"/other\"\n", "    \"/other\"\n"]
        XCTAssertEqual(try tests([]).said, changed)
        unlink("\(app)/install.sh")
        XCTAssertEqual(try tests([]).said, "\(app) has no install.sh")
        unlink("\(app)/bin/package")
        XCTAssertEqual(try tests([]).said, "\(app) has no bin/package")
        // The two places that name this machine's own settings agree.
        let shell = try XCTUnwrap(Programs.run("/bin/bash", ["-c", ". \"$1\"; rk_sandbox_machine_settings", "_", "\(Self.root)/scripts/sandbox-home.sh"]))
        XCTAssertEqual(RawText.decode(shell.out).split(separator: "\n").map(String.init), Sandbox.machineSettings)
    }
}
