import XCTest
@testable import ReleaseTools

/// make releasekit-sweep: what it refuses, what it leaves out, and each way it could pass without having
/// looked. The real ast-grep and git read one app made for the class; a made-up ast-grep says the rest.
final class SweepTests: KitTestCase {
    private static let variable = "let r = await Task { () async -> String in\n    var value = await fetch()\n    if value.isEmpty { value = \"x\" }\n    return value\n}.value"
    private static let tuple = "let r = await Task { () async -> (Int, Bool) in\n    do { return (42, try await probe()) } catch { return (42, false) }\n}.value"
    private var app: Repo!, kit = ""
    private var toolchain: Answer? = Answer(out: Bytes("swift x\ntool ast-grep /a 1 2\n".utf8))

    override func setUpWithError() throws {
        try super.setUpWithError()
        app = try startingRepo { app in
            try app.put("Sources/App/Main.swift", "let answer = 42")
            try app.put("Tests/AppTests/MainTests.swift", "let answer = 42")
            try app.put("vendor/ReleaseKit/VERSION", "v0.0.0")
            try FileManager.default.copyItem(atPath: "\(Self.root)/Lint", toPath: "\(app.root)/vendor/ReleaseKit/Lint")
        }
        (folder, kit) = ((app.root as NSString).deletingLastPathComponent, "\(app.root)/vendor/ReleaseKit")
    }

    /// Its ast-grep the real one, unless GREP answers for it, given its words.
    private func sweep(_ folders: String..., at kit: String? = nil, from place: String? = nil, grep: (([String]) -> Answer?)? = nil) -> Outcome {
        var world = app.world(folder: place ?? app.root)
        let real = World.starting(app.environment), toolchain = toolchain
        world.program = { words, folder in
            if words.last == "--toolchain" { return toolchain }
            if words[0] == "ast-grep", let grep { return grep(words) }
            return real(words, folder ?? world.folder)
        }
        return Sweep(kit: kit ?? self.kit, world: world).run(folders) { "\(try self.scratch())" }
    }
    private func passed(_ count: Int, _ outcome: Outcome, line: UInt = #line) {
        XCTAssertEqual(outcome, Outcome(status: 0, out: "sweep: \(count) Swift files hold neither shape Swift miscompiles at -O\n"), line: line)
    }
    private func refused(_ words: String, _ outcome: Outcome, line: UInt = #line) {
        XCTAssertEqual(outcome.status, 1, line: line)
        XCTAssertTrue(outcome.err.contains(words) && !outcome.out.contains("hold neither"), outcome.err, line: line)
    }

    func testWhatItPasses() throws {
        // A hook's GIT_DIR, and each of git's own settings of how a pathspec matches.
        app.environment.merge(["GIT_DIR": "/nowhere", "GIT_GLOB_PATHSPECS": "1", "GIT_LITERAL_PATHSPECS": "1", "GIT_NOGLOB_PATHSPECS": "1", "GIT_ICASE_PATHSPECS": "1"]) { $1 }
        try app.put("Other/One.swift", "let answer = 42")
        symlink("../../Other/One.swift", "\(app.root)/Sources/App/One.swift")
        symlink("../Nowhere", "\(app.root)/Sources/Gone")
        symlink("\(app.root)/Sources", "\(folder)/linked")
        try app.put("Sources/.gitignore", "build/")
        try app.put("Sources/build/Built.swift", Self.variable)
        try app.put("Sources/App/Notes.SWIFT", Self.variable)
        // Folders that overlap, one of them a link, and the whole app, its vendored canaries in it: each once.
        passed(6, sweep("./Sources/", "Sources/App", ".", "\(folder)/linked"))
    }

    func testTheTwoShapes() throws {
        for path in ["Top.swift", "App/.Hidden.swift", "App Views/Odd ünï.swift", "CanaryViews/Break.swift", "App/Canary.swift"] { try app.put("Sources/\(path)", Self.variable) }
        try app.put("Tests/AppTests/Tuple.swift", Self.tuple)
        let three = [("Task {", "}"), ("Task(operation: {", "})"), ("Task<String, Never> {", "}")].map { "let r = await \($0)\n    var label = nameSync()\n    if label.isEmpty { label = \"none\" }\n    return label\n\($1).value" }
        try app.put("Sources/App/Three.swift", three.joined(separator: "\n"))
        let found = sweep("Sources", "Tests")
        refused("sweep: the lines above hold a shape Swift miscompiles at -O.\n", found)
        for place in ["Top.swift:4:5", "App/.Hidden.swift:4:5", "App Views/Odd ünï.swift:4:5", "CanaryViews/Break.swift:4:5", "App/Canary.swift:4:5", "App/Three.swift:4:5", "App/Three.swift:9:5", "App/Three.swift:14:5"] {
            XCTAssertTrue(found.out.contains("Sources/\(place)"), place)
        }
        XCTAssertTrue(found.out.contains("Tests/AppTests/Tuple.swift:2:10") && found.out.contains("error[task-closure-tuple-await]") && found.out.contains("error[task-closure-reassigned-var]"), found.out)
    }

    func testWhatAstGrepPassesOverInSilence() throws {
        try app.put("Sources/Deep/Canary/More/Break.swift", Self.tuple)
        try app.put("Sources/App/Locked.swift", Self.variable)
        try app.put("Sources/App/Big.swift", String(repeating: "let a = 1\n", count: 400_000))
        chmod("\(app.root)/Sources/App/Locked.swift", 0)
        let found = sweep("Sources")
        refused("sweep: ast-grep didn't read these with both rules (a file it can't open, one too big for it, or one in a folder named Canary, which the rules leave alone):\n    Sources/App/Big.swift\n    Sources/App/Locked.swift\n    Sources/Deep/Canary/More/Break.swift\n", found)
        // A Canary folder that is itself named.
        try app.put("Other/Canary/Only.swift", "let answer = 42")
        refused("leave alone):\n    Other/Canary/Only.swift\n", sweep("Other/Canary"))
    }

    func testWhatGitListsNoFileOf() throws {
        let inside = try Repo("\(app.root)/One/Deep/Nested", home: "\(folder)/home")
        try inside.put("Inside.swift", Self.variable)
        try inside.git("add", "-A")
        try inside.git("commit", "-qm", "chore: inside")
        try app.put("One/a.swift", "let a = 1")
        let nested = "sweep: One/Deep/Nested is a repository of its own (a submodule, or one nested), whose files the sweep of One can't list. Nothing was swept.\n"
        XCTAssertEqual(sweep("One").err, nested)
        try app.git("add", "One")
        XCTAssertTrue(try app.git("ls-files", "-s", "One/Deep").hasPrefix("160000 "))
        XCTAssertEqual(sweep("One").err, nested)
        try app.put("Three/a.swift", "let a = 1")
        symlink("../Tests", "\(app.root)/Three/Shared")
        for named in ["Three", "./Three/"] {
            XCTAssertEqual(sweep(named).err, "sweep: Three/Shared is a link to a folder, whose files the sweep of \(named) can't list. Nothing was swept.\n")
            try app.git("add", "Three")
        }
    }

    func testNeverAPassWithoutHavingLooked() throws {
        refused("sweep: no folder to look in: name the app's Swift folders in RK_SWEEP_FOLDERS, in its Makefile. Nothing was swept.", sweep())
        for gone in ["Nowhere", "Sources/App/Main.swift"] { refused("sweep: no such folder: \(gone) (RK_SWEEP_FOLDERS). Nothing was swept.", sweep("Sources", gone)) }
        try app.put("Empty/a.swift")
        try app.put(".gitignore", "ignored/")
        try app.put("ignored/a.swift", "let a = 1")
        try app.put("Words/a.txt", "x")
        for none in ["Empty", "ignored", "Words"] { refused("sweep: no Swift file to look at in \(none) ", sweep("Sources", none)) }
        try write("\(folder)/loose/a.swift", "let a = 1")
        refused("sweep: git can't list \(folder)/loose: ", sweep("\(folder)/loose"))
        app.environment["PATH"] = "/usr/bin:/bin"
        refused("sweep: ast-grep is missing. Run: brew install ast-grep", sweep("Sources"))
    }

    /// An ast-grep that finds both samples and passes the tests, then ends its scan of the files as SCAN has it.
    private func standIn(samples: Bool = true, tests: String = "test result: ok. 2 passed; 0 failed;", scan: Answer) -> ([String]) -> Answer? {
        { words in
            if words[1] == "test" { return Answer(out: Bytes("\(tests)\n".utf8)) }
            if words.contains("short") { return Answer(status: 1, out: Bytes(samples ? "task-closure-reassigned-var.swift:4:5: error[task-closure-reassigned-var]: x\ntask-closure-tuple-await.swift:2:10: error[task-closure-tuple-await]: x\n".utf8 : "nothing\n".utf8)) }
            return scan
        }
    }

    func testAnAstGrepThatDoesntLook() throws {
        func read(_ path: String, rules: Int = 2) -> String { "sg: entity|file|\(path): language=Swift,appliedRuleCount=\(rules)\n" }
        let main = "Sources/App/Main.swift"
        passed(1, sweep("Sources", grep: standIn(scan: Answer(said: Bytes(read(main).utf8)))))
        for said in ["", read(main, rules: 1), read("Sources/App/Other.swift")] { refused("    \(main)\n", sweep("Sources", grep: standIn(scan: Answer(said: Bytes(said.utf8))))) }
        refused("sweep: ast-grep ended with 134, so the sweep didn't finish.", sweep("Sources", grep: standIn(scan: Answer(status: 134, said: Bytes(read(main).utf8)))))
        refused("doesn't find the shape task-closure-reassigned-var refuses, so a pass would mean nothing. Nothing was swept.", sweep("Sources", grep: standIn(samples: false, scan: Answer())))
        for tests in ["", "test result: ok. 1 passed; 0 failed;"] { refused("the rules don't pass their own tests under this ast-grep", sweep("Sources", grep: standIn(tests: tests, scan: Answer()))) }
        refused("doesn't find the shape", sweep("Sources", grep: { _ in nil }))
    }

    func testTheRulesAndTheirTests() throws {
        for rule in ["task-closure-reassigned-var", "task-closure-tuple-await"] {
            let path = "\(kit)/Lint/rules/\(rule).yml", tests = "\(kit)/Lint/rule-tests/\(rule)-test.yml", was = try String(contentsOfFile: path, encoding: .utf8)
            // One that no longer matches its shape.
            XCTAssertTrue(was.contains("kind: control_transfer_statement"), rule)
            try Data(was.replacingOccurrences(of: "kind: control_transfer_statement", with: "kind: comment").utf8).write(to: URL(fileURLWithPath: path))
            refused("sweep: this ast-grep doesn't find the shape \(rule) refuses", sweep("Sources"))
            unlink(path)
            refused("Lint/rules/\(rule).yml is missing. Nothing was swept.", sweep("Sources"))
            try write(path, was)
            try FileManager.default.moveItem(atPath: tests, toPath: "\(folder)/held")
            refused("Lint/rule-tests/\(rule)-test.yml is missing. Nothing was swept.", sweep("Sources"))
            try FileManager.default.moveItem(atPath: "\(folder)/held", toPath: tests)
        }
        passed(1, sweep("Sources"))
        // A rule leaving a folder out by an ignore of its own.
        for rule in ["task-closure-reassigned-var", "task-closure-tuple-await"] {
            let path = "\(kit)/Lint/rules/\(rule).yml", was = try String(contentsOfFile: path, encoding: .utf8), ignore = "\"**/Canary/**\""
            XCTAssertTrue(was.contains(ignore), was)
            try write(path, was.replacingOccurrences(of: ignore, with: "\(ignore)\n  - \"**/App/**\""))
            refused("    Sources/App/Main.swift\n", sweep("Sources"))
            try write(path, was)
        }
        // The kinds a task's other forms match by, renamed: its sample is still found, and its tests refuse it.
        let reassigned = "\(kit)/Lint/rules/task-closure-reassigned-var.yml", whole = try String(contentsOfFile: reassigned, encoding: .utf8)
        let renamed = whole.components(separatedBy: "\n").map { line in
            ["call_suffix", "value_argument", "constructor_suffix"].first { line.hasSuffix("kind: \($0)") }.map { "\(line.dropLast($0.count))comment" } ?? line
        }.joined(separator: "\n")
        XCTAssertNotEqual(renamed, whole)
        try Data(renamed.utf8).write(to: URL(fileURLWithPath: reassigned))
        refused("sweep: the rules don't pass their own tests", sweep("Sources"))
    }

    func testAstGrepAmongTheAppsTools() {
        for said in ["swift x\n", "tool ast-grep none\n"] {
            toolchain = Answer(out: Bytes(said.utf8))
            refused("sweep: add ast-grep to RK_TOOLS in bin/package: without it a gate's record outlives a change of ast-grep. Nothing was swept.", sweep("Sources"))
        }
        toolchain = Answer(status: 2, said: Bytes("bin/package: no\nmore\n".utf8))
        refused("whether a gate's record would hold ast-grep isn't known: bin/package: no. Nothing was swept.", sweep("Sources"))
    }

    /// An app's own sgconfig.yml that names the vendored rules: the app's code refused, the canaries passed over.
    func testTheRulesInAnAppsOwnScan() throws {
        try app.put("sgconfig.yml", "ruleDirs:", "  - vendor/ReleaseKit/Lint/rules")
        try app.put("Sources/App/Var.swift", Self.variable)
        let scan = try XCTUnwrap(World.starting(app.environment)(["ast-grep", "scan"], app.root)), said = RawText.decode(scan.out + scan.said)
        XCTAssertTrue(scan.status != 0 && said.contains("Sources/App/Var.swift") && !said.contains("Lint/Canary"), said)
    }

    /// By its script, of the kit's own tree, its canaries in it; and stopped partway, leaving nothing.
    func testItsScript() throws {
        let environment = ["PATH": Repo.path, "TMPDIR": "\(folder)/tmp"]
        try FileManager.default.createDirectory(atPath: "\(folder)/tmp", withIntermediateDirectories: true)
        let pid = try start(["\(Self.root)/scripts/sweep", Self.root], environment)
        XCTAssertEqual(wait(pid), 0, read("run.err"))
        XCTAssertTrue(read("run.out").hasSuffix("hold neither shape Swift miscompiles at -O\n"))
        // No folder to be had for its samples: no pass.
        XCTAssertNotEqual(wait(try start(["\(Self.root)/scripts/sweep", "\(app.root)/Sources"], environment.merging(["TMPDIR": "\(folder)/none-there"]) { $1 })), 0)
        XCTAssertFalse(read("run.out").contains("hold neither"), read("run.out"))
        try write("\(folder)/slow/ast-grep", "#!/bin/bash", "echo $$ >>\"$R/pids\"", "exec sleep 30")
        chmod("\(folder)/slow/ast-grep", 0o755)
        let stopped = try start(["\(Self.root)/scripts/sweep", "\(app.root)/Sources"], environment.merging(["PATH": "\(folder)/slow:\(Repo.path)"]) { $1 })
        waitFor("pids")
        // Over and over, as it removes its folder too.
        for _ in 0..<100 { kill(stopped, SIGTERM); usleep(1_000) }
        XCTAssertEqual(wait(stopped), 128 + SIGTERM)
        noneAlive(1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "\(folder)/tmp"), [])
    }
}
