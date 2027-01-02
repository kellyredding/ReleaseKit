import XCTest
@testable import ReleaseTools

/// releasekit-xcode.mk as an app includes it. One app is made of README.md's own first files and built by the real
/// xcodebuild, xcodegen and Launch Services, so a new Xcode or XcodeGen that behaves another way shows here; the rest runs
/// the program over stand-ins: two builds at once, and one that is stopped.
final class XcodeAppTests: KitTestCase {
    private var repo: String { "\(folder)/repo" }
    private var app: String { "\(repo)/ExampleApp" }
    private var built: String { "\(app)/build/Build/Products/Debug/Example Tool.app" }
    private var settings: [String: String] = [:]
    private static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    override func setUpWithError() throws {
        try super.setUpWithError()
        let kit = "\(repo)/vendor/ReleaseKit", files = FileManager.default
        try files.createDirectory(atPath: kit, withIntermediateDirectories: true)
        for name in ["scripts", "bin", "test", "Sources", "Package.swift", "releasekit-xcode.mk"] { try files.createSymbolicLink(atPath: "\(kit)/\(name)", withDestinationPath: "\(Self.root)/\(name)") }
        try write("\(repo)/VERSION", "0.1.0")
        try write("\(repo)/install.app.sh", "RK_TOOL=example-tool", "RK_ARCHS=arm64")
        // gh is a stand-in, in front of this account's own.
        try write("\(folder)/tools/gh", "#!/bin/bash", "echo \"$*\" >>\"$R/gh\"", "[ \"$*\" = 'auth status' ]")
        chmod("\(folder)/tools/gh", 0o755)
        for name in ["home", "real home"] { try files.createDirectory(atPath: "\(folder)/\(name)", withIntermediateDirectories: true) }
        settings = ["RK_PROGRAM_STORE": try store(root: kit), "PATH": "\(folder)/tools:\(Repo.path)", "HOME": "\(folder)/home", "RK_REAL_HOME": "\(folder)/real home",
                    "GIT_CONFIG_NOSYSTEM": "1", "RK_CLEAN_KEEP": "GIT_CONFIG_NOSYSTEM"]
    }
    override func tearDown() {
        if Files.isThere(built) { _ = Programs.run(Self.lsregister, ["-u", built]) }
        super.tearDown()
    }

    /// The first block of KIND in README.md's own section.
    private func block(_ kind: String) throws -> String {
        let text = try String(contentsOfFile: "\(Self.root)/README.md", encoding: .utf8)
        let section = try XCTUnwrap(text.components(separatedBy: "\n### An app built with Xcode\n").last).components(separatedBy: "\n### ")[0]
        return try XCTUnwrap(section.components(separatedBy: "\n```\(kind)\n").dropFirst().first?.components(separatedBy: "\n```")[0]) + "\n"
    }
    @discardableResult
    private func makes(_ words: String..., more: [String: String] = [:], line: UInt = #line) throws -> Int32 {
        wait(try start(["/usr/bin/make", "-C", app, "--no-print-directory"] + words, settings.merging(more) { $1 }), seconds: 600, line: line)
    }
    private func text(_ path: String, _ lines: String...) throws { try write("\(repo)/\(path)", bytes: Bytes(lines.map { "\($0)\n" }.joined().utf8)) }

    // MARK: - For real

    func testAnAppOfTheReadmesFirstFiles() throws {
        XCTAssertNotNil(Programs.find("xcodegen", path: Repo.path), "xcodegen is missing. Run: brew install xcodegen")
        func says() -> String { Files.trimmed(RawText.decode(Programs.run("\(built)/Contents/MacOS/Example Tool", [])?.out ?? [])) }
        func isKnown() throws -> Bool { RawText.decode(try XCTUnwrap(Programs.run(Self.lsregister, ["-dump"])).out).contains(folder) }
        try text("ExampleApp/Makefile", try block("make") + "RK_XCODE_SCHEME = ExampleApp")
        // Signed ad hoc whatever Xcode would choose: MEASURED (Xcode 27.3), its macOS SDK's own default is "Apple
        // Development", a real certificate.
        let yaml = try block("yaml")
        try text("ExampleApp/project.yml", "settings:\n  base:\n    CODE_SIGN_IDENTITY: \"-\"\n" + yaml)
        try text("ExampleApp/ExampleApp/Example.swift", "@main struct Example { static func main() { print(\"first\") } }")
        XCTAssertEqual(try makes(), 0, String(read("run.out").suffix(4000)) + read("run.err"))
        XCTAssertEqual(says(), "first")
        XCTAssertEqual(Artifact(built).plist("CFBundleShortVersionString"), "0.1.0")
        XCTAssertFalse(try isKnown())

        // Sources and a package beside the app's folder, and a smoke test's tool.
        XCTAssertTrue(yaml.contains("sources: [ExampleApp]"), yaml)
        try text("ExampleApp/project.yml", "settings:\n  base:\n    CODE_SIGN_IDENTITY: \"-\"\n" + yaml.replacingOccurrences(of: "sources: [ExampleApp]", with: "sources: [ExampleApp, ../Shared]") + """
                dependencies:
                  - package: SharedKit
              ExampleSmoke:
                type: tool
                platform: macOS
                sources: [ExampleSmoke, ../Shared]
            packages:
              SharedKit:
                path: ../SharedKit
            """)
        try text("SharedKit/Package.swift", "// swift-tools-version: 6.0", "import PackageDescription",
                 "let package = Package(name: \"SharedKit\", products: [.library(name: \"SharedKit\", targets: [\"SharedKit\"])], targets: [.target(name: \"SharedKit\")])")
        try text("SharedKit/Sources/SharedKit/SharedKit.swift", "public let kit = \"kit\"")
        try text("Shared/Shared.swift", "let shared = \"shared\"")
        try text("Shared/Gone.swift", "let gone = \"gone\"")
        try text("ExampleApp/ExampleApp/Example.swift", "import SharedKit", "@main struct Example { static func main() { print(shared, kit) } }")
        try text("ExampleApp/ExampleSmoke/main.swift", "print(\"smoke\", shared)")
        var was = stat(), now = stat()
        stat(built, &was)
        XCTAssertEqual(try makes(), 0, String(read("run.out").suffix(4000)) + read("run.err"))
        stat(built, &now)
        XCTAssertEqual(says(), "shared kit")
        XCTAssertTrue(was.st_ino != now.st_ino)
        XCTAssertEqual(read("gh"), "auth status\n")
        let project = "\(app)/ExampleApp.xcodeproj/project.pbxproj"
        stat(project, &was)
        XCTAssertEqual(try makes("generate"), 0, read("run.err"))
        stat(project, &now)
        XCTAssertTrue(was.st_ino == now.st_ino && was.st_mtimespec.tv_sec == now.st_mtimespec.tv_sec)

        // One edited there, one added, one in the package, and one removed that the project named.
        XCTAssertTrue(Files.words(project)?.contains("Gone.swift") == true)
        try text("Shared/Shared.swift", "let shared = \"edited \" + added")
        try text("Shared/Added.swift", "let added = \"added\"")
        try text("SharedKit/Sources/SharedKit/SharedKit.swift", "public let kit = \"kit edited\"")
        unlink("\(repo)/Shared/Gone.swift")
        try text("ExampleApp/Makefile", try block("make") + "RK_XCODE_SCHEME = ExampleApp\n.PHONY: smoke\nsmoke:\n\t$(call rk_xcode_build,ExampleSmoke,Debug) --run $(RK_XCODE_PRODUCTS)/Debug/ExampleSmoke")
        // All it writes is where README.md has git ignore it, or no check that builds could ever be on record.
        let git = try Repo(repo, home: "\(folder)/home")
        try text(".gitignore", "/vendor", "ExampleApp/build/", "ExampleApp/*.xcodeproj/")
        try git.git("add", "-A")
        try git.git("commit", "-qm", "an app")
        XCTAssertEqual(try makes("build", "smoke"), 0, String(read("run.out").suffix(4000)) + read("run.err"))
        XCTAssertEqual(try git.git("status", "--porcelain"), "")
        XCTAssertEqual(says(), "edited added kit edited")
        XCTAssertTrue(read("run.out").contains("\nsmoke edited added\n") && !read("run.err").contains("outside this repository"), read("run.err"))
        XCTAssertFalse(Files.words(project)?.contains("Gone.swift") == true)

        // In a release, a package outside that one of the repository's own takes is found once Xcode has resolved it, and
        // a source that is a link out of it before that.
        try text("../OutsideKit/Package.swift", "// swift-tools-version: 6.0", "import PackageDescription",
                 "let package = Package(name: \"OutsideKit\", products: [.library(name: \"OutsideKit\", targets: [\"OutsideKit\"])], targets: [.target(name: \"OutsideKit\")])")
        try text("../OutsideKit/Sources/OutsideKit/OutsideKit.swift", "public let other = \"other\"")
        try text("SharedKit/Package.swift", "// swift-tools-version: 6.0", "import PackageDescription",
                 "let package = Package(name: \"SharedKit\", products: [.library(name: \"SharedKit\", targets: [\"SharedKit\"])], dependencies: [.package(path: \"../../OutsideKit\")], targets: [.target(name: \"SharedKit\", dependencies: [\"OutsideKit\"])])")
        try text("SharedKit/Sources/SharedKit/SharedKit.swift", "import OutsideKit", "public let kit = other")
        for (path, prepare) in [("../../OutsideKit", {}), ("ExampleApp/Linked.swift", { _ = symlink("../../../OutsideKit/Sources/OutsideKit/OutsideKit.swift", "\(self.app)/ExampleApp/Linked.swift") })] as [(String, () -> Void)] {
            prepare()
            try write("\(built)/last", "an earlier build's")
            XCTAssertNotEqual(try makes(more: ["RK_PACKAGE_OUTSIDE": "refused"]), 0)
            XCTAssertTrue(read("run.err").contains("xcode-build: this builds from \(path), outside this repository, and a release, or a build signed ahead for one, takes nothing from there"), read("run.err"))
            XCTAssertFalse(Files.isThere(built))
            XCTAssertFalse(try isKnown())
        }
        XCTAssertEqual(read("gh"), String(repeating: "auth status\n", count: 4))
        // Nothing any of them left running holds a lock the next build would wait for.
        for lock in [".releasekit.lock", ".releasekit/project.lock"] {
            let file = open("\(app)/build/\(lock)", O_RDONLY)
            XCTAssertEqual(flock(file, LOCK_EX | LOCK_NB), 0, lock)
            close(file)
        }
    }

    // MARK: - What make runs

    func testWhatTheMakeFileRuns() throws {
        /// The words the tool gets for each line make would run.
        func lines(_ makefile: [String], _ targets: [String], _ more: [String: String] = [:]) throws -> [[String]] {
            try write("\(app)/Makefile", makefile.joined(separator: "\n"))
            let pid = try start(["/usr/bin/make", "-C", app, "--no-print-directory", "-n"] + targets, settings.merging(more) { $1 })
            guard wait(pid) == 0 else { return [[read("run.err")]] }
            return try read("run.out").split(separator: "\n").map { line in
                let said = try XCTUnwrap(Programs.run("/bin/bash", ["-c", "eval \"set -- $1\"; printf '%s\\0' \"$@\"", "_", String(line)]))
                return said.out.split(separator: 0, omittingEmptySubsequences: false).dropLast().map { RawText.decode($0) }
            }
        }
        let tool = "../vendor/ReleaseKit/scripts/xcode-build", include = "include ../vendor/ReleaseKit/releasekit-xcode.mk", named = "RK_XCODE_APP = Example Tool"
        func ofApp(_ configuration: String, _ scheme: String = "ExampleApp") -> [String] { [tool, "build", "--app", "Example Tool", "--scheme", scheme, "--configuration", configuration] }
        let others = ["RK_XCODE_APP": "Other", "RK_XCODE_SCHEME": "Other"]
        XCTAssertEqual(try lines([named, include, "RK_XCODE_SCHEME = ExampleApp", "version:;$(MAKE_VERSION)", "smoke:;$(call rk_xcode_build,Smoke,Debug) --run $(RK_XCODE_PRODUCTS)/Debug/Smoke \"it ran\"",
                                  "both:;$(call rk_xcode_build,Smoke,Release,One Two,beside)", "again:;$(call rk_xcode_run) one", "beside:;$(call rk_xcode_run,beside) one \"two words\"", "last:;$(call rk_xcode_run,beside,Release) one"],
                                 ["version", "build", "release", "generate", "clean", "smoke", "both", "again", "beside", "last"], others),
                       [["3.81"], ofApp("Debug"), ofApp("Release"), [tool, "generate"], [tool, "clean"], [tool, "build", "--scheme", "Smoke", "--configuration", "Debug", "Smoke", "--run", "build/Build/Products/Debug/Smoke", "it ran"],
                        [tool, "build", "--scheme", "Smoke", "--configuration", "Release", "--folder", "beside", "One", "Two"], [tool, "run", "--run", "one"], [tool, "run", "--folder", "beside", "--run", "one", "two words"],
                        [tool, "run", "--folder", "beside", "--configuration", "Release", "--run", "one"]])
        // The two lines alone, the setting after the include: make builds, and the scheme is the app's name.
        XCTAssertEqual(try lines([include, "\(named)  "], [], others), [ofApp("Debug", "Example Tool")])
        XCTAssertEqual(try lines([include], ["build"], others), [[tool, "build", "--app", "", "--scheme", "", "--configuration", "Debug"]])
        XCTAssertEqual(try lines([include, "marked:;$(RK_SANDBOX)"], ["marked"], ["RK_SANDBOX": "0"]), [["1"]])
        for taken in ["build", "release", "generate", "clean"] {
            for makefile in [["\(taken):;@echo own", include], [named, include, "\(taken):;@echo own"]] { XCTAssertTrue(try lines(makefile, [taken])[0][0].contains("has both : and :: entries"), taken) }
        }
        // README.md's own root lines, over a folder that lost its Makefile and kept a build, fail rather than take it
        // for made, and every one there names its Makefile.
        let readme = try String(contentsOfFile: "\(Self.root)/README.md", encoding: .utf8)
        XCTAssertEqual(readme.components(separatedBy: "\n").filter { $0.contains("$(MAKE) -C") && !$0.contains(" -f Makefile ") }, [])
        let root = readme.components(separatedBy: "```make\n").dropFirst().map { $0.components(separatedBy: "\n```")[0] }.filter { $0.contains("app-build app-release app-clean: app-%") }
        XCTAssertFalse(root.isEmpty)
        try write("\(folder)/root/Makefile", root.joined(separator: "\n"))
        try FileManager.default.createDirectory(atPath: "\(folder)/root/ExampleApp/build", withIntermediateDirectories: true)
        for target in ["app-build", "app-release"] {
            XCTAssertNotEqual(wait(try start(["/usr/bin/make", "-C", "\(folder)/root", target], settings)), 0)
            XCTAssertTrue(read("run.err").contains("Makefile: No such file or directory"), read("run.err"))
        }
    }

    // MARK: - More than one process

    /// Stand-ins for Xcode's own tools. xcodebuild makes its scheme's program, which fails with FAILS, or the app, and with
    /// HOLDS waits in it until the folder has a file "go". The project takes the package SharedKit where there is one.
    private func standIns() throws {
        let project = "{ objects = { P = { isa = PBXProject; mainGroup = M; }; M = { isa = PBXGroup; children = (); }; '\"$kit\"' }; rootObject = P; }"
        for (tool, lines) in [
            ("xcodegen", ["at=.", "while [ $# -gt 0 ]; do case \"$1\" in --project) at=\"$2\" ;; esac; shift; done", "mkdir -p \"$at/ExampleApp.xcodeproj\"",
                          "kit=; [ ! -d ../SharedKit ] || kit='L = { isa = XCLocalSwiftPackageReference; relativePath = \"../SharedKit\"; };'", "echo '\(project)' >\"$at/ExampleApp.xcodeproj/project.pbxproj\""]),
            ("lsregister", ["echo \"lsregister $*\" >>\"$R/calls\"", "[ -z \"${LEAVES:-}\" ] || { sleep 600 & echo $! >>\"$R/pids\"; }"]),
            ("xcodebuild", ["while [ $# -gt 0 ]; do case \"$1\" in -scheme) scheme=\"$2\" ;; -configuration) conf=\"$2\" ;; -derivedDataPath) at=\"$2\" ;; esac; shift; done",
                            "[ -z \"${ARCHS:-}${XCODE_XCCONFIG_FILE:-}${RK_ROOT:-}${RK_ARCHS:-}\" ] || echo \"was given another's settings\" >>\"$R/calls\"",
                            "echo \"begins $scheme\" >>\"$R/calls\"", "mkdir -p \"$at/Logs\"; echo a >\"$at/Logs/a\"; place=\"$at/Build/Products/$conf\"",
                            "if [ \"$scheme\" = ExampleApp ]; then place=\"$place/Example Tool.app/Contents/MacOS\"; mkdir -p \"$place\"; echo '{ CFBundleExecutable = ExampleApp; }' >\"$place/../Info.plist\"; fi",
                            "mkdir -p \"$place\"; printf '#!/bin/bash\\necho \"$@\"; [ -z \"$FAILS\" ]\\n' >\"$place/$scheme\"; chmod +x \"$place/$scheme\"",
                            "[ -z \"${SAVES:-}\" ] || env >\"$at/Build/saved\"",
                            "[ -z \"${HOLDS:-}\" ] || { echo $$ >>\"$R/pids\"; while [ ! -e \"$R/go\" ] && [ -d \"$R\" ]; do sleep 0.05; done; }", "echo \"ends $scheme\" >>\"$R/calls\""]),
        ] {
            try write("\(folder)/tools/\(tool)", (["#!/bin/bash"] + lines).joined(separator: "\n"))
            chmod("\(folder)/tools/\(tool)", 0o755)
        }
        try text("ExampleApp/project.yml", "name: ExampleApp")
        settings["RK_CLEAN_KEEP"] = "R HOLDS"
    }
    private func builds(_ words: [String], name: String = "run", _ more: [String: String] = [:]) throws -> pid_t {
        let script = "[ -z \"${TERMINAL:-}\" ] || exec 3>\"$R/terminal\"; cd \"$1\" && shift && exec ../vendor/ReleaseKit/scripts/xcode-build \"$@\""
        return try start(["/bin/bash", "-c", script, "_", app] + words, name: name, settings.merging(more) { $1 })
    }
    private let smoke = ["build", "--scheme", "Smoke", "--configuration", "Debug", "Smoke"], ofApp = ["build", "--app", "Example Tool", "--scheme", "ExampleApp", "--configuration", "Debug"]
    private let waits = "Waiting for another build into ExampleApp/build in this checkout\n"

    /// A smoke test that builds what it runs, as a gate of the repository's own Makefile: its pass is on record for the very
    /// tree it was of, whose files it leaves as they were, and no failure is.
    func testASmokeTestIsAGate() throws {
        try standIns()
        // A folder of links, as a gate's record finds the app by the real folder of the kit's scripts.
        let kit = "\(repo)/vendor/ReleaseKit"
        unlink("\(kit)/scripts")
        try FileManager.default.createDirectory(atPath: "\(kit)/scripts", withIntermediateDirectories: false)
        for name in try FileManager.default.contentsOfDirectory(atPath: "\(Self.root)/scripts").map({ "scripts/\($0)" }) + ["releasekit.mk"] {
            try FileManager.default.createSymbolicLink(atPath: "\(kit)/\(name)", withDestinationPath: "\(Self.root)/\(name)")
        }
        try text("bin/package", "#!/bin/bash", "[ \"$1\" != --toolchain ] || echo 'a stand-in toolchain'")
        chmod("\(repo)/bin/package", 0o755)
        try text("Makefile", "include vendor/ReleaseKit/releasekit.mk", "RK_CLEAN_KEEP := $(RK_CLEAN_KEEP)", ".PHONY: app-smoke", "app-smoke:", "\t$(MAKE) -C ExampleApp -f Makefile smoke", "\t@$(RK_GATE_PASSED)")
        try text("ExampleApp/Makefile", "RK_XCODE_APP = Example Tool", "include ../vendor/ReleaseKit/releasekit-xcode.mk", "smoke:;$(call rk_xcode_build,Smoke,Debug) --run $(RK_XCODE_PRODUCTS)/Debug/Smoke \"it ran\"")
        try text(".gitignore", "/vendor", "/ExampleApp/build/", "/ExampleApp/*.xcodeproj/")
        try text("Shared/Shared.swift", "one")
        let git = try Repo(repo, home: "\(folder)/home")
        try git.git("add", "-A")
        try git.git("commit", "-qm", "an app")
        func smoke(_ more: [String: String] = [:]) throws -> Int32 { wait(try start(["/usr/bin/make", "-C", repo, "--no-print-directory", "app-smoke"], settings.merging(more) { $1 })) }
        func isRecorded() throws -> Bool { wait(try start(["\(kit)/scripts/gate-record", "--has", "app-smoke"], in: repo, settings)) == 0 }
        XCTAssertFalse(try isRecorded())
        XCTAssertEqual(try smoke(), 0, read("run.err"))
        XCTAssertTrue(read("run.out").contains("\nit ran\napp-smoke passed on \(try git.git("rev-parse", "--short=12", "HEAD")): recorded"), read("run.out") + read("run.err"))
        XCTAssertEqual(read("calls"), "begins Smoke\nends Smoke\n")
        XCTAssertTrue(try isRecorded())
        // One that fails as it runs takes the pass before it away.
        XCTAssertNotEqual(try smoke(["FAILS": "1"]), 0)
        XCTAssertTrue(read("run.out").contains("\nit ran\n") && !(read("run.out") + read("run.err")).contains("recorded"), read("run.out") + read("run.err"))
        XCTAssertFalse(try isRecorded())
        XCTAssertEqual(try smoke(), 0, read("run.err"))
        XCTAssertTrue(try isRecorded())
        // Nor is it one for a file changed beside the app's folder.
        try text("Shared/Shared.swift", "two")
        try git.git("commit", "-qam", "a change beside the app")
        XCTAssertFalse(try isRecorded())
    }

    /// The JavaScript of the app, and of a package beside its folder, by what make runs: a mistake in either stops the
    /// build before Xcode's own begins, and leaves no app.
    func testAMistakeInTheAppsJavaScript() throws {
        try standIns()
        try text("ExampleApp/Makefile", "RK_XCODE_APP = Example Tool", "include ../vendor/ReleaseKit/releasekit-xcode.mk", "RK_XCODE_SCHEME = ExampleApp")
        let marked = ["// js-validate", "let page = \"\"\"", "const a = 1;", "\"\"\""]
        try text("ExampleApp/ExampleApp/Page.swift", marked.joined(separator: "\n"))
        try text("SharedKit/page.js", "const b = 2;")
        XCTAssertEqual(try makes(), 0, read("run.err"))
        XCTAssertTrue(read("run.out").contains("js-check: 2 scripts checked\n") && Files.isThere(built), read("run.out"))
        for (path, lines, says) in [("ExampleApp/ExampleApp/Page.swift", [marked[0], marked[1], "const a = (;", marked[3]], "ExampleApp/Page.swift:3: page: SyntaxError: "), ("SharedKit/page.js", ["const b = 2;", "const c = (;"], "../SharedKit/page.js:2: SyntaxError: ")] {
            let was = Files.words("\(repo)/\(path)") ?? ""
            unlink("\(folder)/calls")
            try write("\(built)/last", "an earlier build's")
            try text(path, lines.joined(separator: "\n"))
            XCTAssertNotEqual(try makes(), 0)
            XCTAssertTrue(read("run.err").contains(says) && (read("run.out") + read("run.err")).contains("js-check: 2 scripts checked, mistakes found: 1\n"), read("run.out") + read("run.err"))
            XCTAssertFalse(read("calls").contains("begins") || Files.isThere(built), read("calls"))
            try text(path, was)
        }
        XCTAssertEqual(try makes(), 0, read("run.err"))
        XCTAssertTrue(Files.isThere(built))
    }

    func testOneBuildAtATimeInAFolder() throws {
        try standIns()
        // Settings of a shell's that would change what is built reach no xcodebuild.
        let first = try builds(ofApp, name: "first", ["HOLDS": "1", "ARCHS": "x86_64", "XCODE_XCCONFIG_FILE": "/nowhere", "RK_ROOT": "/nowhere", "RK_ARCHS": "ppc"])
        waitFor("pids")
        // One into a folder of its own goes by it, and one into the same waits, saying so, and touches nothing.
        XCTAssertEqual(wait(try builds(["build", "--scheme", "Smoke", "--configuration", "Release", "--folder", "beside", "Smoke"])), 0, read("run.err"))
        let second = try builds(smoke + ["--run", "build/Build/Products/Debug/Smoke", "it ran"], name: "second", ["RK_PACKAGE_RUN": "one", "TERMINAL": "1"])
        waitFor("second.err")
        XCTAssertEqual(read("second.err"), waits)
        XCTAssertEqual(read("terminal"), waits, "a package's log isn't shown, so its terminal is told too")
        XCTAssertEqual(read("calls"), "lsregister -u \(built)\nbegins ExampleApp\nbegins Smoke\nends Smoke\n")
        try write("\(folder)/go", "")
        XCTAssertEqual([wait(first), wait(second)], [0, 0], read("first.err") + read("second.err"))
        XCTAssertTrue(read("calls").hasSuffix("ends ExampleApp\nlsregister -u \(built)\nbegins Smoke\nends Smoke\n"), read("calls"))
        XCTAssertTrue(read("second.out").hasSuffix("\nit ran\n"), read("second.out"))

        // What a build runs from its folder holds it too, but not what that leaves running.
        unlink("\(folder)/go")
        unlink("\(folder)/pids")
        let held = try builds(["run", "--run", "bash", "-c", "echo $$ >>\"$R/pids\"; while [ ! -e \"$R/go\" ] && [ -d \"$R\" ]; do sleep 0.05; done; sleep 600 & echo $! >>\"$R/pids\"; exit 7"], name: "first")
        waitFor("pids")
        let after = try builds(smoke, name: "second", ["TERMINAL": "1"])
        waitFor("second.err")
        XCTAssertEqual(read("second.err"), waits)
        XCTAssertEqual(read("terminal"), "", "a 3 that is no package's is a file of its own")
        XCTAssertTrue(Files.isThere("\(app)/build/Build/Products/Debug/Smoke"))
        try write("\(folder)/go", "")
        XCTAssertEqual([wait(held), wait(after)], [7, 0], read("second.err"))

        // One that would wait for itself stops, saying why.
        let nested = try builds(smoke + ["--run", "../vendor/ReleaseKit/scripts/xcode-build"] + smoke)
        XCTAssertEqual(wait(nested), 1)
        XCTAssertEqual(read("run.err"), "couldn't lock build/.releasekit.lock for a build into ExampleApp/build: one that started it holds that until it ends (process \(nested)), so this would wait for ever\n")

        // One whose project another build is writing looks at nothing until that is done.
        unlink("\(folder)/calls")
        let project = open("\(app)/build/.releasekit/project.lock", O_RDWR | O_CLOEXEC)
        XCTAssertEqual(ftruncate(project, 0), 0)
        XCTAssertEqual(flock(project, LOCK_EX), 0)
        let writing = try builds(smoke)
        waitFor("run.err")
        XCTAssertEqual(read("run.err"), "Waiting for another build's project in this checkout\n")
        XCTAssertFalse(exists("calls"))
        close(project)
        XCTAssertEqual(wait(writing), 0, read("run.err"))
        XCTAssertEqual(read("calls"), "begins Smoke\nends Smoke\n")
    }

    /// Launch Services' own tool may leave a process running, which would hold what it was given open.
    func testWhatLaunchServicesToolLeavesRunning() throws {
        try standIns()
        for _ in 1...2 { XCTAssertEqual(wait(try builds(ofApp, ["LEAVES": "1"])), 0, read("run.err")) }
        XCTAssertGreaterThan(pids().filter { kill($0, 0) == 0 }.count, 1)
    }

    /// One that saves the environment it is given, should bin/clean-env be told to let a secret through.
    func testABuildThatSavesASecret() throws {
        try standIns()
        XCTAssertEqual(wait(try builds(ofApp, ["SAVES": "1", "RK_CLEAN_KEEP": "R SAVES RELEASEKIT_PLANTED_VALUE"])), 1)
        XCTAssertTrue(read("run.err").contains("holds the environment it was built in: build/Build/saved") || read("run.out").contains("saved-env: holds the environment it was built in: build/Build/saved"), read("run.out") + read("run.err"))
        XCTAssertFalse((read("run.out") + read("run.err")).contains("planted-"))
        XCTAssertFalse(Files.isThere(built))
    }

    func testABuildThatIsStopped() throws {
        try standIns()
        let gone = "xcode-build: the last build's Example Tool.app was removed before this one began, and this one didn't pass, so there's none in ExampleApp/build/Build/Products/Debug until a build passes.\n"
        for (signal, toAll) in [(SIGINT, true), (SIGTERM, true), (SIGHUP, true), (SIGTERM, false), (SIGKILL, true)] {
            for name in ["go", "pids", "calls"] { unlink("\(folder)/\(name)") }
            try write("\(built)/last", "last")
            try write("\(app)/build/.releasekit/checkout", app)
            let pid = try builds(ofApp, ["HOLDS": "1"])
            waitFor("pids")
            XCTAssertTrue(Files.isThere(built) && !Files.isThere("\(built)/last"))
            XCTAssertEqual(kill(toAll ? -pid : pid, signal), 0)
            // One sent to it alone: xcodebuild may still write, so it is waited for.
            if !toAll { try write("\(folder)/go", "") }
            XCTAssertEqual(wait(pid), 128 + signal)
            noneAlive()
            XCTAssertEqual(Files.isThere(built), signal == SIGKILL, "\(signal)")
            if signal != SIGKILL {
                XCTAssertTrue(read("run.err").hasSuffix(gone), read("run.err"))
                XCTAssertTrue(read("calls").hasSuffix("lsregister -u \(built)\n"), read("calls"))
                XCTAssertEqual(BuildRecord.run(built), "")
            }
        }
        // What one killed outright left goes with the next build, whatever becomes of it.
        try write("\(folder)/tools/xcodebuild", "#!/bin/bash", "exit 65")
        XCTAssertEqual(wait(try builds(ofApp)), 65)
        XCTAssertFalse(Files.isThere(built))
    }
}
