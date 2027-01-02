import XCTest
@testable import ReleaseTools

/// A gate's record: what it says, when it is trusted, its store, and what a make was told. Each in this
/// process; GateMakeTests has real makes say each kind of thing to it.
final class GateTests: ToolsTestCase {
    private let commit = String(repeating: "a", count: 40), tree = String(repeating: "b", count: 40), other = String(repeating: "c", count: 40)
    private let kit = "v0.0.0 1234567", toolchain = "macos 26.1 25A1\ntool make none"
    private var at: GateTree { GateTree(commit: commit, tree: tree) }
    private var now: GateNow { GateNow(at: at, kit: kit, toolchain: toolchain) }
    private func record(_ gate: String = "gate", by: GateRecord.By = .tree, held: [String] = [], covers: [String] = ["syntax"], passed: Int = 1000) -> GateRecord {
        GateRecord(gate: gate, at: at, by: by, kit: kit, held: held, covers: covers, passed: passed, toolchain: toolchain)
    }

    // MARK: - What it says

    func testARecord() throws {
        let plain = record()
        XCTAssertEqual(plain.text, "ReleaseKit gate record 3\ngate gate\ntree \(tree)\ncommit \(commit)\ntrusted by tree\nkit \(kit)\nwritten by the gate alone\ncovers syntax\npassed 1000\ntoolchain\n\(toolchain)\n")
        let full = record(by: .commit, held: ["gate", "whole"], covers: [])
        XCTAssertEqual([plain.file, full.file], ["gate", "gate+full"])
        for record in [plain, full] { XCTAssertEqual(GateRecord(file: record.file, text: record.text), record) }
        // Each in the other's place, or under another gate's name, isn't one.
        XCTAssertNil(GateRecord(file: "gate+full", text: plain.text))
        XCTAssertNil(GateRecord(file: "gate", text: full.text))
        XCTAssertNil(GateRecord(file: "other", text: plain.text))
        for (was, put) in [("record 3", "record 2"), ("by tree", "by anything"), ("the gate alone", "a hand"), ("passed 1000", "passed soon"), ("passed 1000", "passed -1"),
                           ("toolchain\n", ""), ("commit \(commit)", "commit \(commit.dropLast())"), ("covers syntax\n", ""), (tree, tree.uppercased())] {
            XCTAssertNil(GateRecord(file: "gate", text: plain.text.replacingOccurrences(of: was, with: put)), put)
        }
        XCTAssertNil(GateRecord(file: "gate", text: "not a record\n"))
        XCTAssertNil(GateRecord(file: "gate+full", text: full.text.replacingOccurrences(of: " of gate whole", with: " of ")))
        for name in ["a", "app-check", "9.a_b"] { XCTAssertTrue(GateRecord.isName(name)) }
        for name in ["", "-a", ".a", "a/b", "a b", "a+full", "é"] { XCTAssertFalse(GateRecord.isName(name), name) }
    }

    func testWhatItIsTrustedFor() {
        let plain = record()
        XCTAssertTrue(plain.holds("gate", now))
        XCTAssertTrue(plain.holds("syntax", now))
        XCTAssertFalse(plain.holds("spec-other", now))
        func changed(_ change: (inout GateNow) -> Void) -> GateNow { var now = now; change(&now); return now }
        let moved = changed { $0.at.commit = other }
        XCTAssertTrue(plain.holds("gate", moved))
        XCTAssertFalse(record(by: .commit).holds("gate", moved))
        XCTAssertTrue(record(by: .commit).holds("gate", now))
        for bad in [changed { $0.at.tree = other }, changed { $0.kit = "v9 9" }, changed { $0.toolchain = "swift 0" }] { XCTAssertFalse(plain.holds("gate", bad)) }
        XCTAssertTrue(plain.holds("gate", now, since: 1000))
        XCTAssertFalse(plain.holds("gate", now, since: 1001))
        XCTAssertFalse(plain.holds("gate", now, full: true))
        XCTAssertTrue(record(held: ["gate"]).holds("syntax", now, full: true))
        // What couldn't be read is never what a record holds.
        var empty = plain
        (empty.kit, empty.toolchain) = ("", "")
        XCTAssertFalse(empty.holds("gate", changed { $0.kit = ""; $0.toolchain = "" }))
    }

    func testTheTreeAsItIs() throws {
        XCTAssertEqual(GateTree("\(commit) \(tree)"), at)
        for words in ["", "-", commit, "\(commit)  \(tree)", "\(commit) \(tree) ", "\(commit) HEAD^{tree}", "\(commit.uppercased()) \(tree)"] { XCTAssertNil(GateTree(words), words) }
        let some = Answer(out: Bytes("H a\nH b c\n".utf8))
        func clean(_ status: Answer?, _ ids: Answer?, files: Answer? = some) -> GateTree? { .clean(Git { words, _ in words[0] == "status" ? status : words == Git.everyFile ? files : ids }) }
        let ids = Answer(out: Bytes("\(commit)\n\(tree)\n".utf8))
        XCTAssertEqual(clean(Answer(), ids), at)
        // Never clean where git didn't say so.
        for status in [nil, Answer(status: 1), Answer(out: Bytes("?? new\n".utf8))] as [Answer?] { XCTAssertNil(clean(status, ids)) }
        for files in [nil, Answer(status: 128, out: some.out), Answer(out: Bytes("H a\nh b c\n".utf8)), Answer(out: Bytes("S a\nH b c\n".utf8))] as [Answer?] { XCTAssertNil(clean(Answer(), ids, files: files)) }
        for answer in [nil, Answer(status: 128, out: ids.out), Answer(), Answer(out: Bytes("\(commit)\n".utf8))] as [Answer?] { XCTAssertNil(clean(Answer(), answer)) }

        let folder = try scratch(), repo = try Repo("\(folder)/app", home: "\(folder)/home")
        try repo.put("a", "a")
        try repo.git("add", "-A")
        try repo.git("commit", "-qm", "chore: start")
        let git = repo.world().git(repo.root, [:])
        XCTAssertEqual(GateTree.clean(git)?.words, try repo.git("rev-parse", "HEAD", "HEAD^{tree}").replacingOccurrences(of: "\n", with: " "))
        // An edit git was told to overlook, which its status never shows, from a folder below the top too.
        try repo.put("a", "edited")
        for (told, back) in [("--assume-unchanged", "--no-assume-unchanged"), ("--skip-worktree", "--no-skip-worktree")] {
            try repo.git("update-index", told, "a")
            XCTAssertEqual(try repo.git("status", "--porcelain"), "", told)
            XCTAssertNil(GateTree.clean(git), told)
            try repo.put("below/x", "x")
            XCTAssertNil(GateTree.clean(repo.world().git("\(repo.root)/below", [:])), told)
            try FileManager.default.removeItem(atPath: "\(repo.root)/below")
            try repo.git("update-index", back, "a")
        }
        try repo.git("checkout", "-q", "--", "a")
        XCTAssertNotNil(GateTree.clean(git))
        try repo.put("new", "b")
        try repo.git("config", "status.showUntrackedFiles", "no")
        XCTAssertNil(GateTree.clean(git))
    }

    func testTheKitAndTheToolchain() throws {
        let scripts = "\(try scratch())/kit/scripts"
        try FileManager.default.createDirectory(atPath: scripts, withIntermediateDirectories: true)
        XCTAssertEqual(GateNow.kit(scripts), "unvendored -")
        try write("\(scripts)/../VERSION", "v1.2.3", "abcdef")
        XCTAssertEqual(GateNow.kit(scripts), "v1.2.3 abcdef")
        try write("\(scripts)/../VERSION", "v1.2.3")
        XCTAssertEqual(GateNow.kit(scripts), "v1.2.3 -")

        let tools = try scratch(), real = try write("\(tools)/real-one", "12345")
        chmod(real, 0o755)
        symlink(real, "\(tools)/one")
        utimes(real, [timeval(tv_sec: 1234, tv_usec: 0), timeval(tv_sec: 1234, tv_usec: 0)])
        var world = World.made(["PATH": tools])
        world.program = { words, _ in
            switch words.joined(separator: " ") {
            case "sw_vers": Answer(out: Bytes("ProductName:\t\tmacOS\nProductVersion:\t\t26.1\nProductVersionExtra:\t\t(a)\nBuildVersion:\t\t25A1\n".utf8))
            case "swift --version": Answer(out: Bytes("Swift 6\nTarget: x\n".utf8))
            case "xcrun --show-sdk-path": nil
            default: Answer(out: Bytes("\(words[0])\n".utf8))
            }
        }
        let start = "macos 26.1 25A1\ndeveloper-dir xcode-select\ntoolchains -\nsdk  xcrun\nswift Swift 6\n"
        XCTAssertEqual(Toolchain.lines(tools: ["one", "gone", "one"], world), start + "tool one \(real) 6 1234\ntool gone none\ntool make none\ntool shellcheck none")
        // One the app names keeps its place, and one it leaves out is held all the same.
        symlink(real, "\(tools)/shellcheck")
        XCTAssertEqual(Toolchain.lines(tools: ["make"], world), start + "tool make none\ntool shellcheck \(real) 6 1234")
        world.environment.merge(["DEVELOPER_DIR": "/d", "TOOLCHAINS": "t"]) { $1 }
        XCTAssertTrue(Toolchain.lines(tools: [], world).contains("developer-dir /d\ntoolchains t\n"))
    }

    // MARK: - The store

    private func mode(_ path: String) -> mode_t { var about = stat(); return lstat(path, &about) == 0 ? about.st_mode & 0o777 : 0 }

    func testTheStore() throws {
        let home = try scratch(), store = GateStore(home: home), folder = "\(store.folder)/trees/\(tree)"
        XCTAssertNil(store.trusted("gate", now))
        try store.write(record())
        XCTAssertEqual(store.trusted("syntax", now), commit)
        XCTAssertEqual([store.folder, "\(store.folder)/trees", folder, "\(folder)/gate"].map(mode), [0o700, 0o700, 0o700, 0o600])
        // Each in turn, as others might write it, is no one's to trust.
        for path in ["\(store.folder)/..", store.folder, "\(store.folder)/trees", folder, "\(folder)/gate"] {
            let was = mode(path)
            for others in [0o020, 0o002] as [mode_t] {
                chmod(path, was | others)
                XCTAssertNil(store.trusted("gate", now), path)
            }
            chmod(path, was)
        }
        XCTAssertEqual(store.trusted("gate", now), commit)

        // A full check's takes the gate's own away, and is trusted by both; one written after is beside it.
        try store.write(record(held: ["gate", "whole"]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: "\(folder)/gate"))
        XCTAssertEqual([store.trusted("gate", now), store.trusted("syntax", now, full: true)], [commit, commit])
        try store.write(record(passed: 2000))
        XCTAssertEqual(store.records(at).map(\.file), ["gate", "gate+full"])
        XCTAssertEqual(store.trusted("gate", now, full: true), commit)
        XCTAssertNil(store.trusted("gate", now, since: 1500, full: true))
        // Where records once went, by commit.
        try FileManager.default.moveItem(atPath: folder, toPath: "\(store.folder)/\(commit)")
        XCTAssertNil(store.trusted("gate", now))
    }

    /// What an install test's sandbox is given of the real home's: what is trusted there, and nothing back.
    func testTheRecordsLentToASandbox() throws {
        let real = GateStore(home: try scratch()), sandbox = GateStore(home: try scratch())
        try real.lend(tree, to: sandbox)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.folder))
        try real.write(record("whole", held: ["whole"]))
        for gate in ["gate", "loose"] { try real.write(record(gate)) }
        chmod("\(real.folder)/trees/\(tree)/loose", 0o664)
        symlink("gate", "\(real.folder)/trees/\(tree)/linked")
        try real.lend(tree, to: sandbox)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "\(sandbox.folder)/trees/\(tree)").sorted(), ["gate", "whole+full"])
        XCTAssertEqual(["gate", "syntax", "whole"].map { sandbox.trusted($0, now) }, [commit, commit, commit])
        XCTAssertEqual(mode(sandbox.folder), 0o700)
    }

    func testWhatIsntWritten() throws {
        let home = try scratch(), store = GateStore(home: home), folder = "\(store.folder)/trees/\(tree)"
        for change in [{ $0.kit = "" }, { $0.toolchain = "" }] as [(inout GateRecord) -> Void] {
            var bad = record()
            change(&bad)
            refuses("the kit's version or this machine's toolchain couldn't be read") { try store.write(bad) }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.folder))
        // Never through a link.
        try FileManager.default.createDirectory(atPath: "\(home)/elsewhere", withIntermediateDirectories: true)
        try store.write(GateRecord(gate: "gate", at: GateTree(commit: commit, tree: other), kit: kit, passed: 1, toolchain: toolchain))
        symlink("\(home)/elsewhere", folder)
        refuses("\(folder) isn't this user's alone") { try store.write(record()) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "\(home)/elsewhere"), [])
        unlink(folder)
        // What no one has touched for 30 days goes, and the folder of trees never.
        let old = [timeval(tv_sec: time(nil) - 31 * 86400, tv_usec: 0), timeval(tv_sec: time(nil) - 31 * 86400, tv_usec: 0)]
        mkdir("\(store.folder)/\(commit)", 0o700)
        for path in ["\(store.folder)/trees/\(other)", "\(store.folder)/\(commit)", "\(store.folder)/trees"] { utimes(path, old) }
        try store.write(record())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.folder), ["trees"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "\(store.folder)/trees"), [tree])
        refuses("isn't this user's alone") { try GateStore(home: "/nowhere").write(record()) }
    }

    /// A check that runs takes its record away as it begins, so none stays after a failure.
    func testACheckThatRuns() throws {
        var store = GateStore(home: try scratch())
        let whole = ["gate", "whole"]
        func again() throws {
            try store.write(record(held: whole))
            try store.write(record())
            try store.write(record("other", covers: []))
        }
        var files: [String] { store.records(at).map(\.file) }
        try again()
        store.above = { [41: 0] }
        try store.begin(["gate"], at, process: 41)
        XCTAssertEqual(files, ["other"], "a full check's of it too, and no other gate's")
        // It failed: no later run, in whatever process, has them back.
        store.above = { [42: 0] }
        XCTAssertNil(store.trusted("gate", now, own: true))
        store.above = { [41: time(nil) + 60] }
        XCTAssertNil(store.trusted("gate", now, own: true), "another process of that number, begun since")
        // A part of it that asks of it, or of what it covers, is no answer: it may yet fail.
        store.above = { [41: 0] }
        XCTAssertNil(store.trusted("gate", now))
        XCTAssertNil(store.trusted("syntax", now, own: true))
        XCTAssertEqual(files, ["other"])
        // It asked of itself, and its record held, so it wasn't run.
        XCTAssertNil(store.trusted("gate", GateNow(at: at, kit: "v9 9", toolchain: toolchain), own: true))
        XCTAssertEqual(store.trusted("gate", now, own: true), commit)
        XCTAssertEqual(files, ["gate", "gate+full", "other"])
        // It passed by itself: what the full check said still stands beside the new one.
        try store.begin(["gate"], at, process: 41)
        try store.write(record(passed: 3000))
        store.keep(at) { name, _ in name == "gate+full" }
        XCTAssertEqual(store.records(at).map(\.record.passed), [3000, 1000, 1000])
        try store.begin([], at, process: 41)
        XCTAssertEqual(files.count, 3)
        // One that can't be taken away stops it.
        chmod("\(store.folder)/trees/\(tree)", 0o500)
        refuses("the record that gate passed on this tree before couldn't be taken away") { try store.begin(["gate"], at, process: 41) }
        chmod("\(store.folder)/trees/\(tree)", 0o700)
    }

    /// What a release asks of a gate that may leave no record: whether it has begun since its tree was watched.
    func testWhenAGateLastBegan() throws {
        let store = GateStore(home: try scratch()), folder = "\(store.folder)/trees/\(tree)"
        XCTAssertEqual(store.began("gate", at), .infinity, "no one watched")
        try store.begin(["gate"], at, process: 41)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.folder), "nor is anything kept for no one")
        try store.watch(at)
        XCTAssertNil(store.began("gate", at))
        let before = Date().timeIntervalSince1970
        try store.begin(["gate", "a/b"], at, process: 41)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(store.began("gate", at)), before - 1)
        XCTAssertLessThan(try XCTUnwrap(store.began("gate", at)), before + 60)
        XCTAssertNil(store.began("other", at))
        XCTAssertTrue(store.records(at).isEmpty, "a note is no record")
        // Noted by a make whose records couldn't be put by, as it runs them all the same.
        try store.write(record("other"))
        chflags("\(folder)/other", UInt32(UF_IMMUTABLE))
        XCTAssertThrowsError(try store.begin(["other"], at, process: 41))
        chflags("\(folder)/other", 0)
        XCTAssertNotNil(store.began("other", at))
        // Where it can't be noted no one knows, nor where another may write.
        XCTAssertEqual(mkdir("\(folder)/.ran.third", 0o700), 0)
        try store.begin(["third"], at, process: 41)
        XCTAssertEqual(store.began("fourth", at), .infinity)
        try store.watch(at)
        XCTAssertNil(store.began("fourth", at))
        chmod(folder, 0o777)
        XCTAssertEqual(store.began("fourth", at), .infinity)
        chmod(folder, 0o700)
    }

    // MARK: - What make was told

    private let ignoring = "make was told to ignore failing commands", overriding = "make was told to let the environment override the Makefile"
    private let assuming = "make was told to take some targets as up to date or as changed", makefile = "make was told which makefile to read"
    private let variable = "make was given a variable on its command line"

    func testEverySpelling() {
        for (why, flags, lines) in [
            (ignoring, false, ["-i failing", "--ignore-errors failing", "--ignore failing", "-ki check"]), (ignoring, true, ["i", "ki"]),
            (overriding, false, ["-e check", "--environment-overrides check"]), (overriding, true, ["e"]),
            (assuming, false, ["-o syntax check", "-osyntax check", "--old-file=syntax check", "--assume-old syntax check", "-W syntax check", "--what-if=syntax check", "--new-file=syntax check", "--assume-new=syntax check"]),
            (makefile, false, ["-f Makefile check", "--file=Makefile check", "--makefile Makefile check"]),
            (MakeTold.notRunning, false, ["-n plus", "--just-print plus", "--dry-run plus", "--recon plus", "-t plus", "--touch plus", "-q plus", "--question plus"]), (MakeTold.notRunning, true, ["n", "t", "q"]),
            (variable, false, ["TOOLS=one check", "check RKT_ANY="]), (variable, true, ["TOOLS=one", "k TOOLS=one", "k -- TOOLS=one"]),
            (nil, true, ["", "k", "-j8", "ks --jobserver-fds=3,4 -j"]), (nil, false, ["-s --no-print-directory check", "-k check", "-j2 check", "-C folder check", "-C i=e check", "--directory i=e check", "-j -- check"]),
        ] as [(String?, Bool, [String])] {
            for line in lines { XCTAssertEqual(MakeTold.why(Names.words(line), flags: flags), why, "\(flags ? "MAKEFLAGS " : "")\(line)") }
        }
    }

    /// A shell's make, which starts a make that runs the gate's last line.
    private func makes(top: [String] = ["make", "-k", "outer"]) -> Machine {
        let machine = Machine()
        machine.add(1, parent: 1, name: "bash")
        machine.add(2, parent: 1, name: "make", words: top)
        machine.add(3, parent: 2, name: "sh")
        machine.add(4, parent: 3, name: "gnumake", words: ["make", "gate"])
        // Long since begun.
        for pid in machine.processes.keys { machine.processes[pid]?.started = 1_000_000 }
        return machine
    }

    func testTheMakeThatRanIt() {
        let from = Machine.number(4)
        func why(_ machine: Machine, _ more: [String: String] = [:], level: String = "2") -> String? {
            MakeTold.why(["MAKELEVEL": level].merging(more) { $1 }, process: from, machine.system)
        }
        XCTAssertNil(why(makes()))
        XCTAssertEqual(why(makes(), ["MAKEFLAGS": "ki"]), ignoring)
        XCTAssertEqual(why(makes(), ["RK_GATE_GIVEN": "TOOLS"]), variable)
        // Only the first make's own line holds these, whose words may hold a space.
        XCTAssertEqual(why(makes(top: ["/a b/make", "-W", "inner", "outer"])), assuming)
        XCTAssertNil(why(makes(top: ["/a b/make", "-C", "a -i b", "outer"])))
        XCTAssertNil(why(makes(top: ["make", "-i", "outer"]), level: "1"), "it is another's make")
        for level in ["", "0", "3", "x", "-1"] { XCTAssertEqual(why(makes(), level: level), MakeTold.unfound, level) }
        let lost = makes()
        lost.arguments[Machine.number(2)] = nil
        XCTAssertEqual(why(lost), MakeTold.unfound)
        let refused = makes()
        refused.refused = [Machine.number(3)]
        XCTAssertEqual(why(refused), MakeTold.unfound)
        // Parents that go round end it.
        let round = makes()
        round.add(2, parent: 3, name: "x")
        XCTAssertEqual(why(round), MakeTold.unfound)
    }

    func testWhatIsSaidOfIt() {
        let from = Machine.number(4)
        func unrecorded(_ more: [String: String]) -> String? { MakeTold.unrecorded(["MAKELEVEL": "2"].merging(more) { $1 }, process: from, makes().system) }
        XCTAssertNil(unrecorded([:]))
        for (names, said) in [("A", "A was set in its environment"), ("A B", "A and B were set in its environment"), ("A B C", "A, B and C were set in its environment")] {
            XCTAssertEqual(unrecorded(["RK_GATE_ENVIRONMENT": names]), said)
        }
        XCTAssertEqual(unrecorded(["RK_GATE_ENVIRONMENT": "A", "MAKEFLAGS": "i"]), ignoring)
        func core(_ more: [String: String], _ machine: Machine? = nil) -> [String]? {
            MakeTold.core(["MAKELEVEL": "2"].merging(more) { $1 }, process: from, (machine ?? makes()).system).map { [$0.why, $0.change] }
        }
        XCTAssertNil(core(["MAKEFLAGS": "k"]))
        XCTAssertEqual(core(["MAKEFLAGS": "i", "RK_GATE_ENVIRONMENT": "A"]), [ignoring, "Unset MAKEFLAGS"])
        XCTAssertEqual(core([:], makes(top: ["make", "-f", "x"])), [makefile, "Run it from a shell rather than from inside a make"])
        XCTAssertEqual(core(["RK_GATE_ENVIRONMENT": "A"]), ["A is set in the environment", "Unset A"])
        XCTAssertEqual(core(["RK_GATE_ENVIRONMENT": "A B"]), ["A and B are set in the environment", "Unset A and B"])
    }

    // MARK: - The command

    func testARecordIsWrittenOnlyForAGateThatRanAsWritten() throws {
        let home = try scratch(), root = "/app", scripts = "/app/vendor/ReleaseKit/scripts"
        var status: Answer? = Answer(), files = Answer(out: Bytes("H a\n".utf8)), says: Answer? = Answer(out: Bytes("a stand-in toolchain\n".utf8))
        let base = ["HOME": home, "MAKELEVEL": "2", "RK_GATE_ROOT": root, "RK_GATE_START": at.words]
        func run(_ words: [String], _ more: [String: String?] = [:]) -> Outcome {
            var world = World.made(base.merging(more.compactMapValues { $0 }) { $1 }, git: { words, _ in
                words[0] == "status" ? status : words == Git.everyFile ? files : Answer(out: Bytes("\(self.commit)\n\(self.tree)\n".utf8))
            })
            for (name, value) in more where value == nil { world.environment[name] = nil }
            world.program = { words, _ in words == ["/app/bin/package", "--toolchain"] ? says : nil }
            var command = GateCommand(scripts: scripts, world: world)
            (command.system, command.parent) = (makes().system, Machine.number(4))
            return command.run(words)
        }
        let store = GateStore(home: home), dirty = Answer(out: Bytes(" M a\n".utf8))
        XCTAssertEqual(run(["--start"]).out, at.words + "\n")
        XCTAssertEqual(run(["--has", "gate"]), Outcome(status: 1))
        XCTAssertEqual(run(["--passed", "gate", "syntax"]), Outcome(status: 0, out: "gate passed on \(commit.prefix(12)): recorded, so a package of it won't run it again\n"))
        XCTAssertEqual(store.records(at).map { [$0.record.kit, $0.record.by.rawValue, $0.record.covers[0]] }, [["unvendored -", "tree", "syntax"]])
        XCTAssertEqual(run(["--has", "syntax"]), Outcome(status: 0))
        XCTAssertEqual(run(["--record", "gate,whole", "gate", "syntax"], ["RK_GATE_BY_COMMIT": "x syntax"]).status, 0)
        XCTAssertEqual(store.records(at).map { [$0.file, $0.record.by.rawValue] + $0.record.held }, [["gate+full", "commit", "gate", "whole"]])
        XCTAssertEqual(run(["--has", "gate"]), Outcome(status: 0), "for a full check's alone too")

        // As it begins, by its goal, unless that make runs nothing.
        XCTAssertEqual(run(["--start", "gate"], ["MAKEFLAGS": "n"]).status, 0)
        XCTAssertEqual(store.records(at).count, 1)
        XCTAssertEqual(run(["--start", "gate"]).out, at.words + "\n")
        XCTAssertEqual(store.records(at).count, 0)
        XCTAssertEqual(run(["--has", "gate"], ["RK_GATE_FOR": "syntax"]), Outcome(status: 1), "a part of it asks")
        XCTAssertEqual(run(["--has", "gate"], ["RK_GATE_FOR": "gate"]), Outcome(status: 0), "its recipe asks, so it isn't run")
        XCTAssertEqual(run(["--begin", "gate", "other"]), Outcome(status: 0))
        XCTAssertEqual(store.records(at).count, 0)
        XCTAssertEqual(run(["--record", "-", "gate"]).status, 0)
        XCTAssertEqual(store.records(at).map(\.file), ["gate", "gate+full"], "it passed alone, and both stand")

        // Nothing, silently, for a tree that had changes from the start or another app's make.
        try FileManager.default.removeItem(atPath: store.folder)
        XCTAssertEqual(run(["--passed", "gate"], ["RK_GATE_START": "-"]), Outcome(status: 0))
        XCTAssertEqual(run(["--passed", "gate"], ["RK_GATE_ROOT": "/other"]), Outcome(status: 0))
        // And saying why: only what had to be recorded, and ran as written, fails.
        func unrecorded(_ why: String, _ more: [String: String?] = [:], full: Int32, line: UInt = #line) {
            XCTAssertEqual(run(["--passed", "gate"], more), Outcome(status: 0, err: why), line: line)
            XCTAssertEqual(run(["--record", "-", "gate"], more), Outcome(status: full, err: why), line: line)
        }
        unrecorded("gate ran, but \(ignoring), so it wasn't recorded\n", ["MAKEFLAGS": "i"], full: 0)
        unrecorded("gate ran, but \(MakeTold.unfound), so it wasn't recorded\n", ["MAKELEVEL": "99"], full: 0)
        says = Answer(status: 1, out: Bytes("x".utf8))
        unrecorded("gate passed, but bin/package couldn't say this machine's toolchain, so it wasn't recorded\n", full: 1)
        says = Answer()
        unrecorded("gate passed, but bin/package couldn't say this machine's toolchain, so it wasn't recorded\n", full: 1)
        XCTAssertEqual(run(["--has", "gate"]), Outcome(status: 1))
        says = Answer(out: Bytes("t\n".utf8))
        try write("\(home)/Library/Caches/ReleaseKit/gate-records", "in its place")
        unrecorded("gate passed, but it wasn't recorded: \(store.folder)/trees isn't this user's alone\n", full: 1)
        unlink(store.folder)
        // A file git was told to overlook, by the gate's last line or, from the start, by its first.
        files = Answer(out: Bytes("h a\n".utf8))
        unrecorded("gate passed, but the tree changed while it ran, so it wasn't recorded for the tree it started on (commit \(commit.prefix(12)))\n", full: 1)
        XCTAssertEqual(run(["--start", "gate"]).out, "-\n")
        files = Answer(out: Bytes("H a\n".utf8))
        status = dirty
        unrecorded("gate passed, but the tree changed while it ran, so it wasn't recorded for the tree it started on (commit \(commit.prefix(12)))\n", full: 1)
        XCTAssertEqual(run(["--start", "gate"]).out, "-\n")
        XCTAssertEqual(run(["--has", "gate"]), Outcome(status: 1))
        XCTAssertEqual(store.records(at).count, 0)

        for words in [[], ["--start!"], ["--has"], ["--has", "a/b"], ["--why", "x"], ["--passed"], ["--record", "-"], ["--begin"], ["--begin", "a/b"]] { XCTAssertEqual(run(words), Outcome(status: 2, err: GateCommand.usage), "\(words)") }
        XCTAssertEqual(run(["--passed", "gate", "a/b"]), Outcome(status: 2, err: "gate-record: 'a/b' can't name a make target\n"))
        XCTAssertEqual(run(["--passed", "gate"], ["MAKELEVEL": nil]), Outcome(status: 2, err: "gate-record: records a gate only as its make target's last line, $(RK_GATE_PASSED), after everything before it passed\n"))
        XCTAssertEqual(run(["--why"], ["MAKELEVEL": nil]), Outcome(status: 2, err: "gate-record: says why only as releasekit.mk's releasekit-gate-why target\n"))
        XCTAssertEqual(run(["--why"]), Outcome(status: 0))
        XCTAssertEqual(run(["--why"], ["RK_GATE_ENVIRONMENT": "A"]), Outcome(status: 0, out: "A is set in the environment\nUnset A\n"))
    }

    /// What a core asks of make: an answer that is lost is never "nothing wrong".
    func testWhatACoreAsksOfMake() throws {
        let folder = try scratch()
        func asked(_ status: Int32, _ text: String?) -> GateQuestions {
            var world = World.made(["TMPDIR": folder], folder: folder)
            world.program = { words, root in
                XCTAssertEqual(root, folder)
                let path = String(words.first { $0.hasPrefix("RK_GATE_") }!.drop { $0 != "=" }.dropFirst())
                if let text { _ = try? text.write(toFile: path, atomically: false, encoding: .utf8) } else { unlink(path) }
                return Answer(status: status, said: Bytes("make said".utf8))
            }
            return GateQuestions(root: folder, world: world)
        }
        let unrun = "make ran nothing when asked how it would run them\nUnset MAKEFLAGS\n"
        XCTAssertNil(try asked(0, "").why())
        XCTAssertEqual(try asked(0, "A is set\nUnset A\n").why(), "A is set. Unset A")
        XCTAssertEqual(try asked(1, "A is set\nUnset A\n").why(), "A is set. Unset A", "under -q")
        XCTAssertEqual(try asked(0, unrun).why(), "make ran nothing when asked how it would run them. Unset MAKEFLAGS")
        XCTAssertNil(try asked(2, unrun).why(), "a Makefile with no such target")
        XCTAssertEqual(try asked(2, "").why(), "make couldn't say how it would run them. Run make releasekit-gate-why to see why")
        refuses("make couldn't be asked") { try asked(0, nil).why() }
        XCTAssertEqual(try asked(0, "check app-check\nthat is all\n").lists(), ["check", "app-check"])
        XCTAssertEqual(try asked(0, "\nthat is all\n").lists(), [])
        for (status, text) in [(1, "check\nthat is all\n"), (0, "check\n"), (0, ""), (0, "a/b\nthat is all\n")] as [(Int32, String)] { refuses("make said") { try asked(status, text).lists() } }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder), [])
        XCTAssertEqual(GateWords.trusted([(commit, "make a"), (other, "make b"), (commit, "c")]),
                       ["Passed before, on this same tree (commit \(commit.prefix(12))), so not run again: make a, c", "Passed before, on this same tree (commit \(other.prefix(12))), so not run again: make b"])
    }
}
