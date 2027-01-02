import TestGuard
import XCTest
@testable import ReleaseTools

/// A made-up Xcode: xcodebuild, xcodegen, lsregister, lsof and the kit's own scripts around them, each
/// answered here, in the order asked, over a real folder. XcodeAppTests holds it to the real ones.
final class MadeXcode {
    var calls: [String] = []
    /// What Launch Services knows, and what lsof would say.
    var known: Set<String> = [], lsof = ""
    enum Build { case passes, nothing, empty, plain, fails, metal }
    var build = Build.passes
    /// The names of what it makes, for a scheme that isn't its own name's.
    var makes: [String]?
    var failing: [String: Int32] = [:]
    /// What the one generated project is changed by.
    var generated = 0
    var status: Int32 = 0
    /// What the last program, and xcodebuild, was started behind.
    private var behind: [String] = []
    private(set) var guarded: [String] = []
    let here: String

    init(_ here: String) { self.here = here }

    func launch(_ start: World.Start) -> Answer? {
        var words = start.words
        var out = ""
        func say(_ status: Int32 = 0) -> Answer {
            switch start.out {
            case .to(let file): Command.write(out, to: file); return Answer(status: status)
            case .back: return Answer(status: status, out: Bytes(out.utf8))
            default: return Answer(status: status)
            }
        }
        behind = []
        while let first = words.first, ["saved-env", "clean-env"].contains((first as NSString).lastPathComponent) {
            behind += [(first as NSString).lastPathComponent] + words[1...].prefix { $0 != "--" && first.hasSuffix("saved-env") }
            words = Array(words.dropFirst((words.firstIndex(of: "--") ?? 0) + 1))
        }
        guard let first = words.first else { return nil }
        let tool = (first as NSString).lastPathComponent
        if tool == "xcodebuild" { guarded = behind }
        calls.append(([tool] + words.dropFirst()).joined(separator: " ").replacingOccurrences(of: "\(here)/", with: ""))
        if let status = failing[tool] { out = "\(tool)'s own words\n"; return say(status) }
        switch tool {
        case "lsof": out = lsof
        case "lsregister": known.remove(words[2])
        case "xcodegen":
            let at = words.firstIndex(of: "--project").map { "\(here)/\(words[$0 + 1])" } ?? here
            generate("\(at)/ExampleApp.xcodeproj")
        case "xcodebuild":
            func after(_ word: String) -> String { words[words.firstIndex(of: word)! + 1] }
            if start.environment["GIT_CONFIG_COUNT"] == "3" { calls[calls.count - 1] += " lent" }
            out = "xcodebuild's own words\n"
            if build == .fails { return say(65) }
            if build == .metal { out = "error: unable to spawn process '/x/MetalToolchain/metal'\n"; return say(65) }
            if build == .nothing { return say() }
            let scheme = after("-scheme"), place = "\(here)/\(after("-derivedDataPath"))/Build/Products/\(after("-configuration"))"
            for name in makes ?? [scheme == "ExampleApp" ? "Example Tool.app" : scheme] {
                var program = "\(place)/\(name)"
                if name.hasSuffix(".app") {
                    put("\(program)/Contents/Info.plist", "{ CFBundleExecutable = Example; }")
                    known.insert(program)
                    program += "/Contents/MacOS/Example"
                }
                put(program, build == .empty ? "" : "a program")
                chmod(program, build == .plain ? 0o644 : 0o755)
            }
        default: return say(status)
        }
        return say()
    }

    private func put(_ path: String, _ text: String) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? text.write(toFile: path, atomically: false, encoding: .utf8)
    }
    private func generate(_ project: String) {
        generated += 1
        let yml = (try? String(contentsOfFile: "\(here)/project.yml", encoding: .utf8)) ?? ""
        let sources = (try? FileManager.default.contentsOfDirectory(atPath: "\(here)/Sources").sorted()) ?? []
        var objects = "P = { isa = PBXProject; mainGroup = M; };\nM = { isa = PBXGroup; sourceTree = \"<group>\"; children = (\(sources.indices.map { "F\($0)" }.joined(separator: ", "))); };\n"
        for (index, name) in sources.enumerated() { objects += "F\(index) = { isa = PBXFileReference; path = \"Sources/\(name)\"; sourceTree = \"<group>\"; };\n" }
        for line in yml.components(separatedBy: "\n") where line.hasPrefix("    path: ") { objects += "L = { isa = XCLocalSwiftPackageReference; relativePath = \"\(line.dropFirst(10))\"; };\n" }
        put("\(project)/project.pbxproj", "// !$*UTF8*$!\n{ objects = {\n\(objects)}; rootObject = P; }\n")
        put("\(project)/project.xcworkspace/contents.xcworkspacedata", "<Workspace/>")
        put("\(project)/xcshareddata/xcschemes/ExampleApp.xcscheme", "<Scheme/>")
    }
}

/// scripts/xcode-build: what xcodebuild is told and the order; that nothing is at a product's path after a build that
/// didn't pass; what a build folder from another checkout loses; that a link leads no build outside its checkout; that a
/// running app is never removed; whose build each product's record says it is; what is from outside the repository.
final class XcodeTests: ToolsTestCase {
    private var repo = "", app = "", xcode: MadeXcode!, said = ""
    private var environment: [String: String] = [:]
    private var products: String { "\(app)/build/Build/Products/Debug" }
    private var debug: String { "\(products)/Example Tool.app" }
    private var release: String { "\(app)/build/Build/Products/Release/Example Tool.app" }

    override func setUpWithError() throws {
        repo = "\(try scratch())/repo"
        app = "\(repo)/Example App"
        try write("\(repo)/VERSION", "  1.2.3")
        try write("\(repo)/install.app.sh", "RK_ARCHS=\"arm64 x86_64\"")
        try write("\(repo)/bin/package", "#!/bin/sh")
        chmod("\(repo)/bin/package", 0o755)
        try write("\(app)/Sources/App.swift", "one")
        try write("\(app)/project.yml", "name: ExampleApp")
        for tool in ["xcodegen", "lsregister"] { try write("\(repo)/tools/\(tool)", "#!/bin/sh"); chmod("\(repo)/tools/\(tool)", 0o755) }
        xcode = MadeXcode(app)
        environment = ["PATH": "\(repo)/tools:/usr/bin:/bin", "HOME": repo, "TMPDIR": NSTemporaryDirectory()]
    }

    private let ofApp = ["build", "--app", "Example Tool", "--scheme", "ExampleApp", "--configuration"]
    private let ofSmoke = ["build", "--scheme", "Smoke", "--configuration"]
    private var top: String?, terminal: Int32?

    @discardableResult
    private func builds(_ words: [String], _ more: [String: String] = [:]) throws -> Int32 {
        (xcode.calls, said) = ([], "")
        let made = xcode!, top = top
        var world = World.made(environment.merging(more) { $1 }, folder: app) { words, _ in
            words.last == "--show-toplevel" ? top.map { Answer(out: Bytes("\($0)\n".utf8)) } : nil
        }
        world.launch = { made.launch($0) }
        var status: Int32
        do { status = try XcodeBuild(kit: "\(repo)/vendor/ReleaseKit", request: try XCTUnwrap(XcodeRequest(words)), world: world, terminal: terminal, say: { self.said += $0 }).run() } catch let stop as Stop {
            if !stop.words.isEmpty { said += "xcode-build: \(stop.words)\n" }
            status = stop.status
        }
        _ = Ending.shared.settle()
        return status
    }
    /// The build folder as a build that passed left it.
    private func asBuilt() throws {
        try? FileManager.default.removeItem(atPath: "\(app)/build")
        try write("\(app)/build/.releasekit/checkout", app)
        try write("\(debug)/last", "last")
        try BuildRecord.write(debug, run: "an earlier run")
        xcode.known = [debug]
    }
    private func isThere(_ path: String) -> Bool { Files.kind(path.hasPrefix("/") ? path : "\(app)/\(path)") != nil }
    private func gone(_ what: String, _ place: String = "build/Build/Products/Debug") -> String {
        "xcode-build: the last build's \(what) was removed before this one began, and this one didn't pass, so there's none in Example App/\(place) until a build passes.\n"
    }
    private func noneLeft(line: UInt = #line) {
        XCTAssertFalse(isThere(debug), line: line)
        XCTAssertEqual(xcode.known, [], line: line)
        XCTAssertEqual(BuildRecord.run(debug), "", line: line)
    }
    private var xcodebuild: String? { xcode.calls.first { $0.hasPrefix("xcodebuild") } }

    // MARK: - Its words

    func testItsWords() {
        for words in [
            [], ["other"], ["generate", "more"], ["clean", "more"], ["build"], ["build", "--scheme", "S"], ["build", "--scheme", "S", "--configuration", "Fast", "P"],
            ["build", "--scheme", "S", "--configuration", "Debug"], ["build", "--app", "A", "--scheme", "S", "--configuration", "Debug", "P"],
            ["build", "--app", "", "--scheme", "", "--configuration", "Debug"], ["run"], ["run", "P", "--run", "x"], ["run", "--scheme", "S", "--run", "x"],
            ["run", "--configuration", "Fast", "--run", "x"],
        ] + ["../P", "/P", "", ".", "..", "Other/", "Other/P", "--run"].map({ ["build", "--scheme", "S", "--configuration", "Debug", $0] })
            + ["../x", "a/b", ".x", ""].map({ ["build", "--scheme", "S", "--configuration", "Debug", "--folder", $0, "P"] }) {
            XCTAssertNil(XcodeRequest(words), "\(words)")
        }
        let beside = XcodeRequest(["build", "--scheme", "S", "--configuration", "Release", "--folder", "beside", "One", "Two", "--run", "x", "--app", "two words"])
        XCTAssertEqual(beside?.made, ["build/beside/Build/Products/Release/One", "build/beside/Build/Products/Release/Two"])
        XCTAssertEqual(beside?.command, ["x", "--app", "two words"])
        XCTAssertEqual(XcodeRequest(["run", "--run", "x"])?.place, "build/Build/Products/Debug")
        XCTAssertEqual(XcodeBuild.command(["/kit", "other"], .made(), terminal: nil), 2)
    }

    // MARK: - What xcodebuild is told, and the order

    func testABuildOfTheApp() throws {
        try asBuilt()
        var was = stat(), now = stat()
        stat(debug, &was)
        XCTAssertEqual(try builds(ofApp + ["Debug"]), 0, said)
        let machine = Self.machine
        XCTAssertEqual(xcode.calls, [
            "lsof -w -a -d txt -F pDi", "lsregister -u build/Build/Products/Debug/Example Tool.app", "package --xcode-components",
            "xcodegen generate --quiet --spec project.yml --project build/.releasekit/project", "xcodegen generate", "js-check .",
            "xcodebuild -project ExampleApp.xcodeproj -scheme ExampleApp -configuration Debug -derivedDataPath build -destination platform=macOS,arch=\(machine) SDK_STAT_CACHE_ENABLE=NO ONLY_ACTIVE_ARCH=YES MARKETING_VERSION=1.2.3 build",
            "lsregister -u build/Build/Products/Debug/Example Tool.app",
        ])
        // Given the short environment, and what it saves of it looked through once it is built.
        XCTAssertEqual(xcode.guarded, ["saved-env", "build/Build", "build/Logs", "clean-env"])
        stat(debug, &now)
        XCTAssertTrue(now.st_ino != was.st_ino && !isThere("\(debug)/last"))
        XCTAssertEqual(xcode.known, [])
        XCTAssertEqual(Files.words("\(app)/build/.releasekit.log"), "xcodebuild's own words")

        // A release, for what install.app.sh lists, whatever the environment says.
        XCTAssertEqual(try builds(ofApp + ["Release"], ["RK_ARCHS": "arm64", "RK_ROOT": "/nowhere"]), 0)
        XCTAssertTrue(xcodebuild?.contains(" SDK_STAT_CACHE_ENABLE=NO ARCHS=arm64 x86_64 ONLY_ACTIVE_ARCH=NO MARKETING_VERSION=1.2.3 build") == true && isThere(release))
        try write("\(repo)/install.app.sh", "RK_TOOL=example")
        try builds(ofApp + ["Release"])
        XCTAssertTrue(xcodebuild?.contains(" ARCHS=arm64 ONLY") == true)
        try write("\(repo)/install.app.sh", "RK_ARCHS=\"arm64 ppc\"")
        XCTAssertEqual(try builds(ofApp + ["Release"]), 2)
        XCTAssertTrue(said.contains("xcode-build: RK_ARCHS takes arm64 and x86_64, not ppc\n") && xcodebuild == nil && !isThere(release))

        // Another scheme's programs, in a folder beside, and what runs one.
        unlink("\(repo)/VERSION")
        XCTAssertEqual(try builds(ofSmoke + ["Debug", "Smoke", "--run", "ran", "it ran"]), 0)
        XCTAssertEqual(xcodebuild?.hasSuffix("SDK_STAT_CACHE_ENABLE=NO ONLY_ACTIVE_ARCH=YES build"), true)
        XCTAssertEqual(xcode.calls.last, "ran it ran")
        XCTAssertFalse(xcode.calls.contains { $0.hasPrefix("js-check") || $0.hasPrefix("package") || $0.hasSuffix(" lent") })
        xcode.status = 7
        XCTAssertEqual(try builds(ofSmoke + ["Debug", "Smoke", "--run", "ran"]), 7)
        XCTAssertTrue(isThere("\(products)/Smoke") && BuildRecord.run("\(products)/Smoke") == "")
        xcode.makes = ["One", "Two"]
        XCTAssertEqual(try builds(ofSmoke + ["Release", "--folder", "beside", "One", "Two"]), 0)
        XCTAssertEqual(xcodebuild?.contains(" -derivedDataPath build/beside "), true)
        xcode.makes = ["One"]
        XCTAssertEqual(try builds(ofSmoke + ["Release", "--folder", "beside", "One", "Two"]), 1)
        XCTAssertTrue(said.contains("xcode-build: xcodebuild passed but made no Two. Is that the name of what Smoke makes?\n") && said.contains(gone("One, Two", "build/beside/Build/Products/Release")))
        XCTAssertFalse(isThere("build/beside/Build/Products/Release/One"))
    }
    private static let machine: String = { var about = utsname(); uname(&about); return withUnsafeBytes(of: &about.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }()

    func testABuildThatDoesntPass() throws {
        func goesWrong(_ status: Int32, _ says: String, builds isReached: Bool = true, line: UInt = #line, _ change: () throws -> Void) throws {
            try asBuilt()
            (xcode.build, xcode.makes, xcode.failing) = (.passes, nil, [:])
            try change()
            XCTAssertEqual(try builds(ofApp + ["Debug"]), status, line: line)
            XCTAssertTrue((says.isEmpty || said.contains(says)) && said.contains(gone("Example Tool.app")), said, line: line)
            XCTAssertEqual(xcodebuild != nil, isReached, line: line)
            noneLeft(line: line)
        }
        let none = "xcodebuild passed but made no Example Tool.app. Is that the name of what ExampleApp makes?"
        try goesWrong(65, "") { xcode.build = .fails }
        try builds(ofApp + ["Debug"])
        XCTAssertFalse(said.contains("the last build"))
        try goesWrong(1, none) { xcode.build = .nothing }
        try goesWrong(1, none) { xcode.makes = ["Other"] }
        try goesWrong(1, none) { xcode.build = .empty }
        try goesWrong(1, none) { xcode.build = .plain }
        try goesWrong(65, "Xcode's Metal tools have moved since the last build. Delete this folder") { xcode.build = .metal }
        for tool in ["xcodegen", "package", "js-check"] { try goesWrong(9, "", builds: false) { xcode.failing = [tool: 9] } }
        try goesWrong(1, "xcodegen is missing. Run: brew install xcodegen", builds: false) { unlink("\(repo)/tools/xcodegen") }
        unlink("\(app)/project.yml")
        XCTAssertEqual(try builds(["clean"]), 1)
        XCTAssertEqual(said, "xcode-build: there's no project.yml in \(app)\n")
    }

    // MARK: - From outside the repository

    func testWhatIsFromOutside() throws {
        top = repo
        for name in ["Outside", "Taken"] { try write("\(repo)/../\(name)/\(name).swift", "one") }
        symlink("../../../Outside/Outside.swift", "\(app)/Sources/Linked.swift")
        try write("\(app)/project.yml", "name: ExampleApp", "packages:", "  Kit:", "    path: ../Kit")
        try write("\(repo)/Kit/Package.swift", "one")
        let state = "\(app)/build/SourcePackages/workspace-state.json"
        func resolves() throws { try write(state, "{\"object\": {\"dependencies\": [{\"state\": {\"name\": \"fileSystem\", \"path\": \"\(repo)/../Taken\"}}]}, \"version\": 7}") }
        func line(_ path: String) -> String { "xcode-build: this builds from \(path), outside this repository: no check's record and no package's commit says what was in it\n" }
        try asBuilt()
        try resolves()
        // In a package, whose log of it isn't shown, its terminal is told too.
        let shown = "\(repo)/../shown"
        terminal = open(shown, O_WRONLY | O_CREAT, 0o600)
        XCTAssertEqual(try builds(ofApp + ["Debug"]), 0, said)
        close(try XCTUnwrap(terminal))
        terminal = nil
        XCTAssertEqual(said, line("Sources/Linked.swift") + line("../../Taken"))
        XCTAssertEqual(RawText.decode(try Files.read(shown)), said)
        // A project with packages is lent gh's sign-in, and what it runs isn't.
        XCTAssertTrue(xcodebuild?.hasSuffix(" lent") == true && xcode.calls.contains("js-check . ../Kit"), "\(xcode.calls)")
        // One named by its whole path is read too.
        try write("\(app)/project.yml", "name: ExampleApp", "packages:", "  Kit:", "    path: \(repo)/Kit")
        XCTAssertEqual(try builds(ofApp + ["Debug"]), 0, said)
        XCTAssertTrue(xcode.calls.contains("js-check . \(repo)/Kit"), "\(xcode.calls)")
        try asBuilt()
        try resolves()
        func refused(_ path: String) -> String { "xcode-build: this builds from \(path), outside this repository, and a release, or a build signed ahead for one, takes nothing from there: no commit says what was in it." }
        XCTAssertEqual(try builds(ofApp + ["Debug"], ["RK_PACKAGE_OUTSIDE": "refused"]), 1)
        XCTAssertTrue(said.contains(refused("Sources/Linked.swift")) && said.contains(gone("Example Tool.app")) && xcodebuild == nil)
        noneLeft()
        // One that only a package takes is known once Xcode has resolved it.
        unlink("\(app)/Sources/Linked.swift")
        try resolves()
        XCTAssertEqual(try builds(ofApp + ["Debug"], ["RK_PACKAGE_OUTSIDE": "refused"]), 1)
        XCTAssertTrue(said.contains(refused("../../Taken")) && xcodebuild != nil)
        noneLeft()
        // With no repository of git's, the app's own folder is the whole of it.
        top = nil
        unlink(state)
        XCTAssertEqual(try builds(ofApp + ["Debug"], ["RK_PACKAGE_OUTSIDE": "refused"]), 0, said)
        XCTAssertEqual(try builds(ofApp + ["Debug"], ["GIT_CONFIG_COUNT": "two"]), 1)
        XCTAssertTrue(xcodebuild == nil && said.contains("GIT_CONFIG_COUNT is 'two'"), said)
    }

    func testEachThingAProjectTakesFromOutside() throws {
        let files = FileManager.default, out = "\(repo)/../Outside"
        for path in ["\(out)/Outside.swift", "\(repo)/../OtherKit/a", "\(repo)/../Taken/a", "\(repo)/Shared/Shared.swift", "\(repo)/beside.swift", "\(repo)/Kit/Sources/a", "\(repo)/Kit/.build/a", "\(repo)/Kit/.git/a"] { try write(path, "one") }
        symlink("../../../Outside/Outside.swift", "\(app)/Sources/Lié.swift")
        symlink("../../Shared/Shared.swift", "\(app)/Sources/Within.swift")
        for place in ["Sources", ".build", ".git"] { try files.createSymbolicLink(atPath: "\(repo)/Kit/\(place)/Linked", withDestinationPath: out) }
        let whole = try XCTUnwrap(Outside.real("\(repo)/../OtherKit"))
        func group(_ id: String, _ path: String, _ children: String) -> String { "\(id) = { isa = PBXGroup; \(path) sourceTree = \"<group>\"; children = (\(children)); };\n" }
        func file(_ id: String, _ path: String, _ tree: String = "<group>") -> String { "\(id) = { isa = PBXFileReference; path = \"\(path)\"; sourceTree = \"\(tree)\"; };\n" }
        func package(_ id: String, _ path: String) -> String { "\(id) = { isa = XCLocalSwiftPackageReference; relativePath = \"\(path)\"; };\n" }
        let project = "// !$*UTF8*$!\n{ objects = {\nP = { isa = PBXProject; mainGroup = M; };\n" + group("M", "", "G1, G2, G3, G4, G5, F5, F7, F8")
            + group("G1", "path = Sources;", "F1, F2, F3, F4, F6") + file("F1", "App.swift") + file("F2", "Lié.swift") + file("F3", "Within.swift") + file("F4", "Gone.swift")
            + group("G2", "path = ../Shared;", "F9") + file("F9", "Shared.swift") + group("G3", "path = ../../Outside;", "F10, G6") + file("F10", "Outside.swift")
            + group("G6", "path = .;", "F10") + group("G4", "path = ../..;", "G7, F13") + file("F13", "Outside/Outside.swift") + group("G7", "path = repo;", "F11")
            + file("F11", "beside.swift") + group("G5", "name = \"no folder\";", "F12") + file("F12", "../../Outside/Outside.swift") + file("F5", whole, "<absolute>")
            + file("F6", "../../OtherKit", "SOURCE_ROOT") + file("F7", "../../Outside/Outside.swift", "BUILT_PRODUCTS_DIR") + file("F8", "../shared/SHARED.swift")
            + package("L1", "../Kit") + package("L2", "../../OtherKit/.") + "L3 = { isa = XCRemoteSwiftPackageReference; repositoryURL = \"https://example.com/kit\"; };\n}; rootObject = P; }\n"
        let pbxproj = "\(app)/ExampleApp.xcodeproj/project.pbxproj"
        try write(pbxproj, project)
        try write("\(app)/state.json", "{\"object\": {\"dependencies\": [", "{\"state\": {\"name\": \"fileSystem\", \"path\": \"\(repo)/../Taken\"}},",
                  "{\"state\": {\"name\": \"fileSystem\", \"path\": \"\(repo)/Shared\"}},", "{\"state\": {\"name\": \"sourceControlCheckout\", \"path\": \"\(whole)\"}}]}, \"version\": 7}")
        func takes(_ top: String, _ state: String? = nil) throws -> [String] { try Outside.takes(top: top, here: app, project: "ExampleApp.xcodeproj", state: state) }
        // As the project names each, once, and none of the repository's own, nor what is Xcode's.
        let named = ["Sources/Lié.swift", "../../OtherKit", "../../Outside", "../../Outside/Outside.swift", whole, "../../OtherKit/.", "../Kit/Sources/Linked"]
        XCTAssertEqual(try takes(repo), named)
        XCTAssertEqual(try takes(repo, "state.json"), named + ["../../Taken"])
        XCTAssertEqual(try takes(repo, "nothing.json"), named)
        XCTAssertEqual(try takes("\(repo)/..", "state.json"), [])
        for (path, text) in [("\(app)/state.json", "no state"), (pbxproj, "no project")] {
            try write(path, text)
            XCTAssertThrowsError(try takes(repo, "state.json"), text)
        }
        XCTAssertEqual(Outside.path(to: "/a/b/c", from: "/a/d/e"), "../../b/c")
    }

    // MARK: - Whose build it is, and for which check

    func testWhoseBuildItIs() throws {
        for (words, product) in [(ofApp + ["Debug"], debug), (ofApp + ["Release"], release), (ofSmoke + ["Debug", "Smoke"], "\(products)/Smoke")] {
            try builds(words, ["RK_PACKAGE_RUN": "one-run"])
            XCTAssertEqual(BuildRecord.run(product), "one-run")
        }
        try builds(ofApp + ["Debug"], ["RK_PACKAGE_RUN": "two-run"])
        XCTAssertEqual([BuildRecord.run(debug), BuildRecord.run(release)], ["two-run", "one-run"])
        try builds(ofApp + ["Debug"])
        XCTAssertEqual(BuildRecord.run(debug), "")
        xcode.build = .fails
        try builds(ofApp + ["Release"], ["RK_PACKAGE_RUN": "one-run"])
        XCTAssertEqual(BuildRecord.run(release), "")
    }

    func testWhatACheckThatBuildsFirstRuns() throws {
        let run = ["run", "--run", "ran", "it"], release = ["run", "--configuration", "Release", "--run", "ran", "it"]
        func runs(_ words: [String], _ check: String?, _ passes: Bool, line: UInt = #line) throws {
            XCTAssertEqual(try builds(words, check.map { ["RK_CHECK_RUN": $0] } ?? [:]) == 0, passes, said, line: line)
            XCTAssertEqual(xcode.calls, passes ? ["ran it"] : [], line: line)
            if !passes { XCTAssertTrue(said.hasPrefix("xcode-build: what is in Example App/build, \(words.contains("Release") ? "Release" : "Debug"), isn't this check's: "), said, line: line) }
        }
        try builds(ofSmoke + ["Debug", "Smoke"], ["RK_CHECK_RUN": "one"])
        try runs(run, "one", true)
        try runs(run, "two", false)
        try runs(release, "one", false)
        try builds(ofSmoke + ["Debug", "Smoke"])
        try runs(run, "one", false)
        try runs(run, nil, true)
        try builds(ofSmoke + ["Release", "Smoke"], ["RK_CHECK_RUN": "one"])
        try runs(release, "one", true)
        try builds(ofSmoke + ["Debug", "Smoke"], ["RK_CHECK_RUN": "one"])
        xcode.build = .fails
        try builds(ofSmoke + ["Debug", "Smoke"], ["RK_CHECK_RUN": "one"])
        try runs(run, "one", false)
    }

    // MARK: - The project

    func testTheProjectIsWrittenOnlyWhenItWouldDiffer() throws {
        let project = "\(app)/ExampleApp.xcodeproj"
        /// Whether what is made next writes the project, as a build's call alone has no words after generate.
        func writes(line: UInt = #line, _ expected: Bool, _ change: () throws -> Void) throws {
            try change()
            XCTAssertEqual(try builds(["generate"]), 0, said, line: line)
            XCTAssertEqual(xcode.calls.contains("xcodegen generate"), expected, line: line)
        }
        try writes(true) {}
        try writes(false) {}
        try writes(true) { try write("\(app)/Sources/Two.swift", "two") }
        try writes(true) { try write("\(app)/project.yml", "name: ExampleApp", "packages:", "  Kit:", "    path: ../Kit") }
        try writes(true) { unlink("\(app)/Sources/Two.swift") }
        try writes(true) { try FileManager.default.removeItem(atPath: project) }
        try writes(true) { try write("\(project)/project.pbxproj", "// by hand") }
        try writes(true) { try write("\(project)/project.xcworkspace/contents.xcworkspacedata", "<Mine/>") }
        try writes(true) { try write("\(project)/xcshareddata/xcschemes/Mine.xcscheme", "<Mine/>") }
        // What Xcode keeps there is a person's, and the packages' versions.
        try writes(false) {
            try write("\(project)/project.xcworkspace/xcshareddata/swiftpm/Package.resolved", "{\"moved\": 1}")
            try write("\(project)/xcuserdata/me.xcuserdatad/state", "mine")
        }
        XCTAssertFalse(isThere("build/.releasekit/project"))
    }

    // MARK: - What is in the build folder

    func testABuildFolderFromAnotherCheckout() throws {
        func asIfFrom(_ checkout: String?) throws {
            try asBuilt()
            for file in ["Build/old", "info.plist", "ModuleCache.noindex/a", "SourcePackages/a", "Logs/a", "beside/Build/old", "beside/Build/Products/a", "canary/report", "own/build/a", "own/logs/a"] { try write("\(app)/build/\(file)", file) }
            if let checkout { try write("\(app)/build/.releasekit/checkout", checkout) } else { unlink("\(app)/build/.releasekit/checkout") }
        }
        let went = "xcode-build: Example App/build held no record of this checkout, so Xcode's files there start over, and these went: build/Build/Products/Debug/Example Tool.app\n"
        for from in [nil, "/Users/example/other"] {
            try asIfFrom(from)
            XCTAssertEqual(try builds(ofSmoke + ["Debug", "Smoke"]), 0)
            XCTAssertEqual(said, went)
            for gone in ["build/Build/old", "build/info.plist", "build/ModuleCache.noindex", "build/SourcePackages", "build/beside/Build", debug] { XCTAssertFalse(isThere(gone), gone) }
            XCTAssertEqual(xcode.known, [])
            // The app's own stay, one of them with a build folder that this disk may take for Xcode's Build.
            for stays in ["build/canary/report", "build/own/build/a", "build/own/logs/a"] { XCTAssertTrue(isThere(stays), stays) }
            try write("\(app)/build/Build/new", "new")
            try builds(ofSmoke + ["Debug", "Smoke"])
            XCTAssertTrue(isThere("build/Build/new") && said.isEmpty)
        }
        xcode.build = .fails
        try asIfFrom(nil)
        XCTAssertEqual(try builds(ofApp + ["Debug"]), 65)
        XCTAssertEqual(said, went + gone("Example Tool.app"))
        try asIfFrom(nil)
        try builds(ofApp + ["Release"])
        XCTAssertEqual(said, went)
    }

    func testARunningApp() throws {
        try asBuilt()
        let program = try write("\(debug)/Contents/MacOS/Example", "program")
        var about = stat()
        stat(program, &about)
        func runs(_ pids: [Int], mapped: [Int] = []) -> String {
            let file = "D0x\(String(about.st_dev, radix: 16))\ni\(about.st_ino)\n", other = "D0x1\ni1\n"
            return pids.map { "p\($0)\nftxt\n\(file)ftxt\n\(other)" }.joined() + mapped.map { "p\($0)\nftxt\n\(other)ftxt\n\(file)" }.joined()
        }
        xcode.lsof = runs([4242, 77], mapped: [9])
        let refused = "xcode-build: Example Tool.app is running from \(debug) (process 77, 4242), which this would remove. Quit it, then run this again. Nothing was changed.\n"
        for words in [ofApp + ["Debug"], ["clean"]] {
            XCTAssertEqual(try builds(words), 1)
            XCTAssertEqual(said, refused)
            XCTAssertEqual(xcode.calls, ["lsof -w -a -d txt -F pDi"])
            XCTAssertTrue(isThere("\(debug)/last") && BuildRecord.run(debug) == "an earlier run")
        }
        XCTAssertEqual(try builds(ofApp + ["Release"]), 0)
        XCTAssertTrue(isThere("\(debug)/last"))
        unlink("\(app)/build/.releasekit/checkout")
        XCTAssertEqual(try builds(ofApp + ["Release"]), 1)
        XCTAssertTrue(isThere("\(debug)/last"))
        // One that only has its file mapped isn't running it.
        xcode.lsof = runs([], mapped: [9])
        XCTAssertEqual(try builds(["clean"]), 0)
        XCTAssertFalse(isThere("build"))
        XCTAssertEqual(xcode.known, [])

        // lsof's own answer, of a program of the app really running.
        try asBuilt()
        let sleeping = "\(debug)/Contents/MacOS/sleep"
        try write(sleeping, bytes: try Files.read("/bin/sleep"))
        chmod(sleeping, 0o755)
        let process = TestGuard.process()
        (process.executableURL, process.arguments) = (URL(fileURLWithPath: sleeping), ["600"])
        try process.run()
        defer { process.terminate(); process.waitUntilExit() }
        // It may not have become that program yet.
        var found: [Int] = []
        for _ in 0..<20 where found.isEmpty {
            let listed = try XCTUnwrap(Programs.run("/usr/sbin/lsof", ["-w", "-a", "-d", "txt", "-F", "pDi"]))
            found = try RunningFiles(lsof: RawText.decode(listed.out)).processes(of: debug)
        }
        XCTAssertEqual(found, [Int(process.processIdentifier)])
    }

    func testALinkInTheBuildFolder() throws {
        let there = "\(repo)/../elsewhere", files = FileManager.default
        func fill() throws -> [Files.Entry] {
            for folder in [there, "\(app)/build"] { try? files.removeItem(atPath: folder) }
            for path in ["Example Tool.app/a", "Debug/Example Tool.app/a", "Products/Debug/Example Tool.app/a", "Build/Products/Debug/Example Tool.app/a", "Logs/a", "Smoke"] { try write("\(there)/\(path)", "one") }
            return try Files.tree(there)
        }
        func link(_ path: String, _ to: String) throws {
            try files.createDirectory(atPath: ("\(app)/\(path)" as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try files.createSymbolicLink(atPath: "\(app)/\(path)", withDestinationPath: "\(there)\(to)")
        }
        let smoke = ofSmoke + ["Debug", "Smoke"], beside = ofSmoke + ["Debug", "--folder", "beside", "Smoke"]
        for (path, to, words) in [
            ("build", "", smoke), ("build", "", ["clean"]), ("build", "", ["generate"]), ("build/.releasekit", "/Logs", smoke), ("build/.releasekit", "/Logs", ["generate"]),
            ("build/.releasekit.lock", "/Smoke", smoke), ("build/.releasekit.log", "/Smoke", smoke), ("build/Build", "/Build", smoke), ("build/Build/Intermediates.noindex", "/Logs", smoke),
            ("build/Build/Products", "/Products", smoke), ("build/Build/Products/Debug", "/Debug", smoke), ("build/Logs", "/Logs", smoke), ("build/SourcePackages", "/Logs", smoke),
            ("build/beside", "", beside), ("build/beside", "", ["run", "--folder", "beside", "--run", "true"]), ("build/beside/.releasekit.lock", "/Smoke", ["run", "--folder", "beside", "--run", "true"]),
            ("build/beside/Build", "/Build", beside),
        ] {
            let filled = try fill()
            try link(path, to)
            XCTAssertEqual(try builds(words), 1, path)
            XCTAssertEqual(said, "xcode-build: \(path) is a link, and a build writes only in its own checkout\n")
            XCTAssertEqual(xcode.calls, [])
            XCTAssertEqual(try Files.tree(there), filled, path)
        }
        // In folders that another build or the app made, each is passed by.
        for words in [ofApp + ["Debug"], ["clean"]] {
            let filled = try fill()
            for (path, to) in [("1", ""), ("2/Build", "/Build"), ("3/Build/Products", "/Products"), ("4/Build/Products/Debug", "/Debug"), ("5/Build/Products/Debug/Example Tool.app", "/Example Tool.app")] { try link("build/\(path)", to) }
            XCTAssertEqual(try builds(words), 0, said)
            XCTAssertEqual(try Files.tree(there), filled)
            XCTAssertFalse(xcode.calls.contains { $0.contains("lsregister") && $0.contains("build/5") })
        }
        // An app there that is a link to an installed one: the link alone goes.
        for words in [ofApp + ["Debug"], ["clean"]] {
            let filled = try fill()
            try write("\(app)/build/.releasekit/checkout", app)
            try link("build/Build/Products/Debug/Example Tool.app", "/Example Tool.app")
            XCTAssertEqual(try builds(words), 0, said)
            XCTAssertNotEqual(Files.kind(debug), .link)
            XCTAssertEqual(try Files.tree(there), filled)
        }
    }

    // MARK: - Xcode's components

    func testXcodesComponents() throws {
        let home = "\(repo)/../home", real = "\(repo)/../real home", contents = "\(repo)/../Xcode.app/Contents", other = "\(repo)/../Other Xcode.app/Contents"
        for folder in [home, real, "\(contents)/Developer", "\(other)/Developer"] { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        for folder in [contents, other] { try write("\(folder)/version.plist", "version 1") }
        var asked: [String] = []
        func checks(_ components: String, has: String = "", trusting: Bool = true, _ more: [String: String] = [:]) throws -> String {
            asked = []
            var world = World.made(["HOME": home, "RK_SANDBOX": "1", "RK_REAL_HOME": real].merging(more) { $1 })
            world.launch = { start in
                if start.words == ["xcode-select", "-p"] { return Answer(out: Bytes("\(contents)/Developer\n".utf8)) }
                XCTAssertEqual(Array(start.words.prefix(2)), ["xcodebuild", "-showComponent"])
                asked.append(start.words[2])
                return Answer(out: Bytes("Asset Path: /nowhere\nStatus: \(has.words.contains(start.words[2]) ? "installed" : "uninstalled")\n".utf8))
            }
            do { try XcodeComponents(world: world, name: "sample-tool").check(try XcodeComponents.named(components), trusting: trusting) } catch let refusal as Refusal { return refusal.words }
            return ""
        }
        func missing(_ name: String) -> String { "this machine can't build sample-tool: Xcode's \(name) component isn't installed. Run: xcodebuild -downloadComponent \(name)." }
        func stamps(_ home: String, _ name: String) throws -> [String] { try Files.tree(home).filter { $0.path.hasSuffix("/\(name)") }.map { "\(home)/\($0.path)" } }
        XCTAssertEqual(try checks(""), "")
        XCTAssertEqual(try checks("Metal;Toolchain"), "RK_XCODE_COMPONENTS takes the names of Xcode's components, not 'Metal;Toolchain'")
        for _ in 1...2 {
            XCTAssertEqual(try checks("Metal"), missing("Metal"))
            XCTAssertEqual(asked, ["Metal"])
        }
        XCTAssertEqual(try stamps(home, "Metal"), [])
        XCTAssertEqual(try checks("Metal", has: "Metal"), "")
        let stamp = try XCTUnwrap(try stamps(home, "Metal").first)
        XCTAssertEqual(Files.words(stamp), "xcode \(contents)/Developer\nversion.plist \(Checksum.sha256(Bytes("version 1\n".utf8)))")
        XCTAssertTrue(Files.isPrivate(stamp) && Files.isPrivate((stamp as NSString).deletingLastPathComponent))
        // Stamped for this Xcode, it isn't asked again, but by the preflight, which trusts none.
        XCTAssertEqual(try checks("Metal"), "")
        XCTAssertEqual(asked, [])
        XCTAssertEqual(try checks("Metal", trusting: false), missing("Metal"))
        XCTAssertEqual(try checks("Metal Other"), missing("Other"))
        XCTAssertEqual(asked, ["Other"])
        // One that others can write is none.
        chmod(stamp, 0o666)
        XCTAssertEqual(try checks("Metal"), missing("Metal"))
        chmod(stamp, 0o600)
        // Another Xcode, this one updated, and one with no version.plist, are each asked.
        XCTAssertEqual(try checks("Metal", ["DEVELOPER_DIR": "\(other)/Developer"]), missing("Metal"))
        for _ in 1...2 {
            XCTAssertEqual(try checks("Metal", has: "Metal", ["DEVELOPER_DIR": "\(repo)/no Xcode"]), "")
            XCTAssertEqual(asked, ["Metal"])
        }
        try write("\(contents)/version.plist", "version 2")
        XCTAssertEqual(try checks("Metal"), missing("Metal"))
        XCTAssertEqual(try checks("Metal", has: "Metal"), "")
        XCTAssertEqual(try stamps(home, "Metal").count, 2)
        // A test never reads or writes this account's own.
        for _ in 1...2 {
            XCTAssertEqual(try checks("Other", has: "Other", ["HOME": real]), "")
            XCTAssertEqual(asked, ["Other"])
        }
        XCTAssertEqual(try Files.tree(real), [])
        XCTAssertEqual(try checks("Other", has: "Other", ["HOME": real, "RK_SANDBOX": ""]), "")
        XCTAssertEqual(try stamps(real, "Other").count, 1)
        XCTAssertFalse(XcodeComponents.isInstalled("The Status: installed"))
    }
}
