import XCTest
@testable import ReleaseTools

/// bin/spec-split on stand-ins for Crystal (test/fixtures/spec-split): a crystal whose build makes a stand-in
/// spec program, which takes Crystal's flags and writes its JUnit report as Crystal does.
final class SpecSplitTests: KitTestCase {
    private var fixtures: String { "\(Self.root)/test/fixtures/spec-split" }
    private var app: String { "\(folder)/app" }
    private var tool: String { "\(folder)/app/tool" }
    /// TMPDIR for the runs: under /tmp, as an app's is, since under macOS's own temp folder no process's
    /// TMPDIR leaves a spec the 64 bytes of a socket's path the splitter keeps for it.
    private var short = ""
    private var real = ""
    private var fifos: [String: Int32] = [:]
    private static let waiting = "Waiting for another spec run in this checkout"

    override func setUpWithError() throws {
        try super.setUpWithError()
        var template = Array("/tmp/rk.XXXXXX".utf8CString)
        short = String(cString: try XCTUnwrap(mkdtemp(&template)))
        real = "/private\(short)"
        try write("\(tool)/spec/a_spec.cr", "describe \"a\" do", "  it \"one\"", "  it \"two\"", "  it \"looped\" # times=3", "end")
        try write("\(tool)/spec/b_spec.cr", "describe \"b\" do", "  it \"uno\"", "  it \"dos\"", "end")
        try write("\(tool)/spec/nested/c_spec.cr", "describe \"c\" do", "  it \"eins\"", "end")
        try write("\(tool)/Makefile", "dev:", "\t@$(RKT_BESIDE)", "broken:", "\t@echo \"broken's own words\"; exit 3", "nested:", "\t@\"$$RKT_BASH\" \"$$R/again\"")
        try FileManager.default.createDirectory(atPath: "\(tool)/build", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: "\(folder)/noted", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: "\(app)/linked", withDestinationPath: "tool")
        for name in ["held", "release", "left-hold", "pings.crystal", "pings.dev"] {
            XCTAssertEqual(mkfifo("\(folder)/\(name)", 0o600), 0)
            // Held open, so that what is written waits for whoever reads it.
            fifos[name] = open("\(folder)/\(name)", O_RDWR | O_NONBLOCK | O_CLOEXEC)
        }
    }
    override func tearDown() {
        // Lets go all that holds, or was left running.
        for name in ["release", "left-hold"] { if let fd = fifos[name] { put(String(repeating: "\n", count: 64), to: fd) } }
        usleep(300_000)
        fifos.values.forEach { close($0) }
        fifos = [:]
        try? FileManager.default.removeItem(atPath: short)
        super.tearDown()
    }

    private func settings(_ more: [String: String]) -> [String: String] {
        ["PATH": "\(fixtures)/bin:\(Repo.path)", "TMPDIR": short, "RKT_STANDIN": "\(fixtures)/specs", "RKT_FIXTURES": fixtures, "RKT_BESIDE": "\(fixtures)/beside",
         "RKT_BASH": Programs.find("bash", path: Repo.path)!, "RKT_RUNS": "\(folder)/runs", "RKT_CALLS": "\(folder)/calls", "RKT_NOTED": "\(folder)/noted",
         "RKT_LEFT": "\(folder)/left", "RKT_NEST": "\(folder)/nest", "RKT_NESTED": "\(folder)/nested-said", "RKT_HELD": "\(folder)/held",
         "RKT_RELEASE": "\(folder)/release", "RKT_LEFT_HOLD": "\(folder)/left-hold", "RKT_PINGS": "\(folder)/pings", "RKT_HANG": "120",
         "RK_CLEAN_KEEP": "RKT_RUNS RKT_CALLS RKT_STANDIN RKT_RELEASE RKT_HELD RKT_PINGS RKT_HANG RKT_BOTH RKT_CACHE_SEEN RKT_BUILD_HOLD RKT_CRYSTAL_FAILS RKT_WRITES_NOTHING"]
            .merging(more) { $1 }
    }
    private func starts(_ words: [String], _ more: [String: String] = [:], name: String = "run", at: String? = nil) throws -> pid_t {
        for file in ["runs", "calls"] where name == "run" { try? FileManager.default.removeItem(atPath: "\(folder)/\(file)") }
        return try start([Programs.find("bash", path: Repo.path)!, "\(Self.root)/bin/spec-split"] + words, name: name, in: at ?? tool, settings(more))
    }
    @discardableResult
    private func split(_ words: String..., more: [String: String] = [:], at: String? = nil, file: StaticString = #filePath, line: UInt = #line) throws -> Int32 {
        let status = wait(try starts(words, more, at: at), file: file, line: line)
        return status
    }
    private var said: String { read("run.out") + read("run.err") }
    private var ran: [String] { read("runs").split(separator: "\n").filter { $0.hasPrefix("ran ") }.map { String($0.dropFirst(4)) }.sorted() }
    private func noted(_ name: String, _ key: String) -> String {
        read("noted/\(name)").split(separator: "\n").first { $0.hasPrefix("\(key)=") }.map { String($0.dropFirst(key.count + 1)) } ?? ""
    }
    private func ranBy(_ shard: Int) -> [String] { noted("shard\(shard)", "locations").split(separator: " ").map(String.init).sorted() }
    private var runFolders: [String] { (try? FileManager.default.contentsOfDirectory(atPath: short).filter { $0.hasPrefix("rks.") }.sorted()) ?? [] }
    private var durations: String { read("app/tool/build/spec-split/durations.tsv") }
    private func kept(_ place: String, _ times: String? = nil) -> String {
        (times ?? durations).split(separator: "\n").first { $0.hasPrefix("\(place)\t") }.map { $0.split(separator: "\t").dropFirst().joined(separator: " ") } ?? ""
    }
    private func keep(_ rows: [String], in build: String = "build") throws {
        try write("\(tool)/\(build)/spec-split/durations.tsv", rows.map { $0.split(separator: " ").joined(separator: "\t") + "\n" }.joined().trimmingCharacters(in: .newlines))
    }
    private func until(_ what: String, _ so: () -> Bool, line: UInt = #line) {
        let end = System.real.clock() + 60
        while !so() {
            if System.real.clock() > end { return XCTFail("never: \(what)\n\(said)\(read("runs"))", line: line) }
            usleep(20_000)
        }
    }
    /// Waits until COUNT stand-ins say they hold.
    private var heldSaid = 0
    private func held(_ count: Int, line: UInt = #line) {
        var piece = [UInt8](repeating: 0, count: 256)
        heldSaid = 0
        until("\(count) held", {
            let n = Darwin.read(fifos["held"]!, &piece, piece.count)
            if n > 0 { heldSaid += piece[0..<n].filter { $0 == 10 }.count }
            return heldSaid >= count
        }, line: line)
    }
    private func release(_ count: Int) { put(String(repeating: "\n", count: count), to: fifos["release"]!) }
    /// Whether a process of this case's spec program runs.
    private var specsRun: Bool {
        let program = "/\((folder as NSString).lastPathComponent)/app/tool/build/spec-all"
        return Processes.table()?.contains { !$0.ended && (Processes.arguments($0.pid)?.contains { $0.hasSuffix(program) } ?? false) } ?? true
    }
    private var record: String { "app/tool/build/spec-split/run-folder" }
    /// So many files in the run's folder that removing it takes a while, and the program that is removing it,
    /// held still partway.
    private func fill() throws {
        let shared = "\(short)/\(try XCTUnwrap(runFolders.first))/shared"
        for n in 0..<5_000 { close(open("\(shared)/\(n)", O_WRONLY | O_CREAT, 0o600)) }
    }
    private func heldRemoving(_ caller: pid_t, hold: Bool = true, line: UInt = #line) throws -> Proc {
        let end = System.real.clock() + 60
        while System.real.clock() < end {
            if let found = Processes.table()?.first(where: { $0.parent == caller && !$0.ended && Processes.arguments($0.pid)?.contains("spec-clean") == true }) {
                if hold { XCTAssertTrue(Signals.send(SIGSTOP, to: found, .real), line: line) }
                XCTAssertEqual(runFolders.count, 1, "held too late", line: line)
                return found
            }
            usleep(500)
        }
        throw Refusal("no folder was being removed: \(said)")
    }

    // MARK: - As an app runs it

    func testAFirstRunBesideABuild() throws {
        // An older program, and a spec file added since.
        try write("\(tool)/build/spec-all", "an older program")
        try write("\(tool)/spec/later_spec.cr", "describe \"later\" do", "  it \"added since\"", "end")
        let more = ["RKT_BOTH": "1", "RKT_LEAVES": "1", "SPEC_SPLIT": "0%2", "CRYSTAL_OPTS": "--no-codegen", "CRYSTAL_CACHE_DIR": "\(folder)/own-cache", "RKT_CACHE_SEEN": "\(folder)/cache-seen"]
        XCTAssertEqual(wait(try starts(["--processes", "2", "--beside", "dev"], more)), 0, said + read("runs"))
        XCTAssertEqual(read("calls"), "crystal build -o build/spec-all spec/a_spec.cr spec/b_spec.cr spec/later_spec.cr spec/nested/c_spec.cr \(Self.root)/scripts/spec-times.cr\n")
        XCTAssertTrue(said.contains("==> Building the specs (4 files) into build/spec-all, beside make dev\n"), said)
        let runs = read("runs").split(separator: "\n").map(String.init)
        XCTAssertFalse(runs.contains { $0.contains("timed out") || $0 == "dev was given CRYSTAL_OPTS" }, read("runs"))
        // No spec before both builds ended, though the spec build ended first.
        XCTAssertEqual(runs.filter { $0 == "crystal ended" || $0 == "dev ended" || $0.hasPrefix("ran ") }.prefix(2), ["crystal ended", "dev ended"])
        XCTAssertEqual(ran, ["dry", "shard0", "shard1"])
        XCTAssertEqual(noted("dry", "program"), "yes")
        XCTAssertTrue(said.contains("==> Running 9 examples as 2 processes side by side\n"), said)
        XCTAssertEqual(read("cache-seen"), "\(folder)/own-cache\n")
        XCTAssertEqual(ranBy(0), ["spec/a_spec.cr:2", "spec/a_spec.cr:4", "spec/b_spec.cr:3", "spec/nested/c_spec.cr:2"])
        XCTAssertEqual(ranBy(1), ["spec/a_spec.cr:3", "spec/b_spec.cr:2", "spec/later_spec.cr:2"])
        let own = ["shard0", "shard1"].map { noted($0, "tmpdir") }
        XCTAssertNotNil(own[0].range(of: "^\(real)/rks\\.[A-Za-z0-9]{4}/0/$", options: .regularExpression), own[0])
        XCTAssertTrue(own[1].hasSuffix("/1/"), own[1])
        let shared = Set(["dry", "shard0", "shard1"].map { noted($0, "shared") })
        XCTAssertEqual(shared.count, 1)
        XCTAssertTrue(shared.first!.hasSuffix("/shared") && !FileManager.default.fileExists(atPath: shared.first!), "\(shared)")
        for name in ["dry", "shard0", "shard1"] { XCTAssertEqual(noted(name, "split"), "") }
        XCTAssertEqual(runFolders, [])
        XCTAssertTrue(said.contains("shard 0: 6 examples, 0 failures, ") && said.contains("shard 1: 3 examples, 0 failures, "), said)
        XCTAssertTrue(said.contains("9 examples in 2 processes, "), said)
        XCTAssertEqual([kept("spec/a_spec.cr:2"), kept("spec/a_spec.cr:4")], ["0.25", "0.75"])
        XCTAssertEqual(durations.split(separator: "\n").count, 7)
        for log in ["shard0.log", "shard1.log"] { XCTAssertTrue(exists("app/tool/build/spec-split/\(log)")) }
        // What a spec, its dry run and the build beside it leave running doesn't hold the next run up.
        XCTAssertEqual(read("left").split(separator: "\n").count, 4)
        XCTAssertEqual(try split("--processes", "2"), 0, said)
        XCTAssertFalse(said.contains(Self.waiting), said)
    }

    // MARK: - The examples, dealt

    func testDealtByTheKeptTimesThroughALinkWithATmpdirThatJustFits() throws {
        // Figures 5, 8 (the lower of 8 and 9), 9 and 3: the 9 goes first, to process 0, the 8 and the 5 to
        // process 1 and the 3 back to 0, then the untimed round them in turn.
        try keep(["spec/a_spec.cr:2 1 8 3 6 5", "spec/a_spec.cr:3 8 9", "spec/b_spec.cr:2 9", "spec/b_spec.cr:3 3 7 3 6", "spec/gone_spec.cr:1 5"])
        // ROOT/rks.XXXX/1/ is 12 bytes past ROOT: 39 leaves a spec 64 of the 103, 40 leaves it 63.
        let pad = 39 - 12 - real.utf8.count - 1
        XCTAssertGreaterThan(pad, 0)
        let fits = "\(short)/" + String(repeating: "x", count: pad), over = fits + "x"
        for path in [fits, over] { XCTAssertEqual(mkdir(path, 0o700), 0) }
        XCTAssertEqual(try split("--processes", "2", "--tmpdir", over), 2)
        XCTAssertTrue(said.contains("spec-split: each process's TMPDIR under /private\(over) would be 40 bytes long"), said)
        XCTAssertEqual(try split("--processes", "2", "--tmpdir", fits, at: "\(app)/linked"), 0, said)
        XCTAssertEqual(ranBy(0), ["spec/a_spec.cr:4", "spec/b_spec.cr:2", "spec/b_spec.cr:3"])
        XCTAssertEqual(ranBy(1), ["spec/a_spec.cr:2", "spec/a_spec.cr:3", "spec/nested/c_spec.cr:2"])
        XCTAssertTrue(said.contains("8 examples in 2 processes, "), said)
        XCTAssertEqual([kept("spec/a_spec.cr:3"), kept("spec/b_spec.cr:3")], ["0.25 8 9", "0.25 3 7 3 6"])
        XCTAssertEqual(kept("spec/a_spec.cr:2"), "0.25 1 8 3 6", "five at most")
        XCTAssertEqual(kept("spec/gone_spec.cr:1"), "")
        XCTAssertTrue(noted("shard1", "tmpdir").hasPrefix("/private\(fits)/rks."))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fits), [])
    }

    func testFilesKeptWholeInABuildFolderOfItsOwn() throws {
        // Whole, a takes the 6 of its timed places and goes first, c's 5 next and b, never timed, after.
        try keep(["spec/a_spec.cr:2 3", "spec/a_spec.cr:3 3", "spec/nested/c_spec.cr:2 5"], in: "out")
        XCTAssertEqual(try split("--processes", "3", "--together", "./spec/a_spec.cr", "--together", "spec/b_spec.cr", "--build-dir", "out"), 0, said)
        XCTAssertEqual(ranBy(0), ["spec/a_spec.cr:2", "spec/a_spec.cr:3", "spec/a_spec.cr:4", "spec/b_spec.cr:2", "spec/b_spec.cr:3"])
        XCTAssertEqual(ranBy(1), ["spec/nested/c_spec.cr:2"])
        XCTAssertTrue(said.contains("shard 2: 0 examples, 0 failures, "), said)
        XCTAssertEqual(kept("spec/a_spec.cr:3", read("app/tool/out/spec-split/durations.tsv")), "0.25 3")
        XCTAssertTrue(read("calls").hasPrefix("crystal build -o out/spec-all "), read("calls"))
        for path in ["app/tool/out/spec-all", "app/tool/out/spec-split/shard1.log"] { XCTAssertTrue(exists(path)) }
        // With no --processes, one for each core: on a machine with more, a test starts too many to run.
        let cores = ProcessInfo.processInfo.processorCount
        guard cores <= 24 else { return }
        XCTAssertEqual(try split(), 0, said)
        XCTAssertTrue(said.contains("==> Running 8 examples as \(cores) processes side by side"), said)
    }

    // MARK: - A run that fails

    func testAFailingExampleOneRunTwiceAndAProcessThatDies() throws {
        // Every place 1 s, so the deal is the round's: b:2 and c:2 go to process 1.
        let even = ["spec/a_spec.cr:2 1", "spec/a_spec.cr:3 1", "spec/a_spec.cr:4 1", "spec/b_spec.cr:2 1", "spec/b_spec.cr:3 1", "spec/nested/c_spec.cr:2 1"]
        try keep(even)
        let times = durations
        XCTAssertEqual(try split("--processes", "2", more: ["RKT_FAILS": "spec/b_spec.cr:2"]), 1, said)
        for line in ["== shard 1 failed (exit 1); build/spec-split/shard1.log has its whole output", "Failures:", "crystal spec spec/b_spec.cr:2 # uno",
                     "spec-split: this run's times aren't kept; the next run deals by the last clean runs'"] {
            XCTAssertTrue(said.contains(line), said)
        }
        XCTAssertTrue(said.contains("shard 0: 5 examples, 0 failures, "), said)
        XCTAssertEqual(durations, times)
        XCTAssertEqual(runFolders, [])

        XCTAssertEqual(try split("--processes", "2", more: ["RKT_TWICE": "spec/b_spec.cr:2", "RKT_SKIP": "spec/b_spec.cr:3"]), 1, said)
        XCTAssertFalse(said.contains("failed (exit"), said)
        for line in ["8 examples in 2 processes, ", "spec-split: the processes didn't run every listed example exactly once: 1 of the 8 listed didn't run, and 1 ran more than once or weren't listed",
                     "    didn't run: spec/b_spec.cr:3  dos", "    ran again: spec/b_spec.cr:2  uno"] {
            XCTAssertTrue(said.contains(line), said)
        }
        XCTAssertEqual(durations, times)

        XCTAssertEqual(try split("--processes", "2", more: ["RKT_CRASH": "spec/nested/c_spec.cr:2"]), 1, said)
        for line in ["shard 1: no summary (exit 3), ", "the stand-in died at spec/nested/c_spec.cr:2", "    didn't run: spec/nested/c_spec.cr:2  eins"] {
            XCTAssertTrue(said.contains(line), said)
        }
        XCTAssertEqual(durations, times)
    }

    func testWhatStopsItBeforeAnyExampleRuns() throws {
        try write("\(app)/empty/spec/empty_spec.cr", "describe \"nothing\" do", "end")
        for n in ["2", "1"] {
            XCTAssertEqual(try split("--processes", n, more: ["RKT_DRY_FAILS": "1"]), 1, said)
            XCTAssertTrue(said.contains("spec-split: the dry run listing the examples exited 1") && said.contains("the stand-in's dry run failed"), said)
            XCTAssertEqual(ran, ["dry"])
            XCTAssertEqual(try split("--processes", n, at: "\(app)/empty"), 1, said)
            XCTAssertTrue(said.contains("spec-split: the dry run listed no examples (build/spec-split/examples.xml)"), said)
            XCTAssertFalse(said.contains("==> Running"), said)
            XCTAssertEqual(try split("--processes", n, more: ["RKT_WRITES_NOTHING": "1"]), 1, said)
            XCTAssertTrue(said.contains("crystal passed but wrote no spec program"), said)
            XCTAssertEqual(ran, [])
        }
        XCTAssertEqual(try split("--processes", "2", "--beside", "dev", more: ["RKT_CRYSTAL_FAILS": "1"]), 1, said)
        XCTAssertTrue(said.contains("spec-binary FAILED") && said.contains("Error: the stand-in's own compile error"), said)
        XCTAssertFalse(exists("app/tool/build/spec-all"), "a build that fails leaves no spec program")
        XCTAssertEqual(try split("--processes", "2", "--beside", "broken"), 1, said)
        XCTAssertTrue(said.contains("broken FAILED") && said.contains("broken's own words"), said)
        XCTAssertNotNil(said.range(of: "\n1 of 2 jobs failed side by side in [0-9]+ s: broken(; stopped: spec-binary)?\\. Logs: ", options: .regularExpression), said)
        XCTAssertEqual(ran, [])
    }

    // MARK: - One run at a time, and an interrupt

    /// A script that starts the splitter again in the tool's folder, with nothing of the run's environment,
    /// as test/fixtures/spec-split/nested asks it to.
    private func again(_ words: String) throws {
        let set = try environment(settings([:])).filter { ["PATH", "TMPDIR", "HOME", "USER", "RK_SANDBOX", "RK_PROGRAM_STORE"].contains($0.key) }
            .map { "export \($0.key)='\($0.value)'" }.joined(separator: "\n")
        try write("\(folder)/nest", "echo \"the nested run is $$\"\n\(set)\ncd '\(tool)'\nexec '\(Self.built)' spec-split '\(Self.root)' \(words)")
        try write("\(folder)/again", "\(set)\ncd '\(tool)'\nexec '\(Self.built)' spec-split '\(Self.root)' \(words)")
    }
    private let refusedInside = "couldn't lock build/.spec-split.lock for a spec run: one that started it holds that until it ends (process "

    func testASecondRunWaitsAndOneStartedInsideARunStops() throws {
        try again("--processes 2")
        let first = try starts(["--processes", "2"], ["RKT_HOLD": "1"])
        held(2)
        let second = try starts(["--processes", "2"], ["RKT_NESTS": "1"], name: "second")
        until("it waits", { read("second.out").contains(Self.waiting) || read("second.err").contains(Self.waiting) })
        XCTAssertEqual(read("calls").split(separator: "\n").count, 1, "builds nothing meanwhile")
        try write("\(tool)/spec/later_spec.cr", "describe \"later\" do", "  it \"added since\"", "end")
        kill(first, SIGTERM)
        XCTAssertEqual(wait(first), 143, said)
        XCTAssertTrue(said.contains("Interrupted: stopped shard0, shard1. Logs: build/spec-split\n"), said)
        XCTAssertEqual(wait(second), 0, read("second.out") + read("second.err"))
        XCTAssertTrue(read("second.out").contains("==> Running 9 examples as 2 processes side by side"), read("second.out"))
        XCTAssertTrue(read("nested-said").contains(refusedInside), read("nested-said"))
        XCTAssertTrue(read("runs").contains("nested 2\n"), read("runs"))
        XCTAssertEqual(runFolders, [])
        // Or by a build beside the specs: that build fails, saying why, and the run with it.
        XCTAssertEqual(try split("--processes", "2", "--beside", "nested"), 1, said)
        XCTAssertTrue(said.contains(refusedInside), said)
        XCTAssertEqual(ran, [])
    }

    func testARunKilledOutrightHoldsTheNextUpWhileItsBuildGoesOn() throws {
        let first = try starts(["--processes", "2"], ["RKT_BUILD_HOLD": "1"])
        held(1)
        kill(first, SIGKILL)
        XCTAssertEqual(wait(first), 137)
        let second = try starts(["--processes", "2"], name: "second")
        until("it waits", { read("second.err").contains(Self.waiting) })
        XCTAssertEqual(read("runs").components(separatedBy: "crystal started").count, 2)
        kill(second, SIGTERM)
        XCTAssertEqual(wait(second), 143, "nothing built")
        XCTAssertEqual(read("calls").split(separator: "\n").count, 1)
        release(1)
        XCTAssertEqual(try split("--processes", "2"), 0, said)
        // A lock that can't be taken.
        try FileManager.default.removeItem(atPath: "\(tool)/build/.spec-split.lock")
        XCTAssertEqual(mkdir("\(tool)/build/.spec-split.lock", 0o700), 0)
        XCTAssertEqual(try split("--processes", "2"), 2)
        XCTAssertTrue(said.contains("couldn't lock build/.spec-split.lock"), said)
        XCTAssertEqual(read("calls"), "")
        // Nor where the caller holds the number the jobs are handed it under.
        let caller = try start([Programs.find("bash", path: Repo.path)!, "-c", "exec 8>\"$R/another-lock\"; exec '\(Self.root)/bin/spec-split' --processes 2"], in: tool, settings([:]))
        XCTAssertEqual(wait(caller), 2)
        XCTAssertTrue(said.contains("couldn't lock build/.spec-split.lock"), said)
        XCTAssertEqual(read("calls"), "")
    }

    func testOneProcessIsAPlainRunThatASecondWaitsFor() throws {
        try again("--processes 1")
        let first = try starts(["--processes", "1", "--beside", "dev"], ["RKT_HOLD": "1", "RKT_LEAVES": "1", "RKT_NESTS": "1", "SPEC_SPLIT": "1%3"])
        held(1)
        let second = try starts(["--processes", "1"], ["RKT_CRASH": "spec/a_spec.cr:2"], name: "second")
        until("it waits", { read("second.err").contains(Self.waiting) })
        XCTAssertEqual(read("calls").split(separator: "\n").count, 1, "never building under them")
        XCTAssertEqual(ran, ["dry", "plain"])
        XCTAssertEqual([noted("plain", "locations"), noted("plain", "program"), noted("plain", "tmpdir"), noted("plain", "split"), noted("plain", "shared")],
                       [" ", "yes", short, "1%3", ""], "no place, the caller's TMPDIR and SPEC_SPLIT")
        release(1)
        XCTAssertEqual(wait(first), 0, said)
        XCTAssertTrue(said.contains("==> Running the specs as one process: build/spec-all\n"), said)
        XCTAssertTrue(said.contains("8 examples, 0 failures, 0 errors, 0 pending"), said)
        XCTAssertFalse(exists("app/tool/build/spec-split/durations.tsv"))
        XCTAssertTrue(read("nested-said").contains(refusedInside), read("nested-said"))
        // The second has its turn with what the first left still running, and ends as its specs did.
        XCTAssertEqual(wait(second), 3, read("second.out") + read("second.err"))
        XCTAssertTrue((read("second.out") + read("second.err")).contains("the stand-in died at spec/a_spec.cr:2"))
    }

    func testAnInterruptStopsEveryProcessRemovesTheFolderAndEndsByIt() throws {
        for (signal, group) in [(SIGHUP, false), (SIGINT, true), (SIGTERM, false)] {
            let caller = try starts(["--processes", "2"], ["RKT_HOLD": "1"])
            held(2)
            kill(group ? -caller : caller, signal)
            XCTAssertEqual(wait(caller), 128 + signal, said)
            XCTAssertTrue(said.contains("Interrupted: stopped shard0, shard1. Logs: build/spec-split"), said)
            XCTAssertEqual(runFolders, [])
            XCTAssertFalse(exists("app/tool/build/spec-split/run-folder"))
            until("no process left running", { !specsRun })
            XCTAssertFalse(read("runs").contains("let go"), read("runs"))
        }
        for (processes, signal) in [("2", SIGTERM), ("2", SIGHUP), ("1", SIGTERM)] {
            let caller = try starts(["--processes", processes], ["RKT_DRY_HOLD": "1"])
            held(1)
            XCTAssertTrue(specsRun)
            kill(caller, signal)
            XCTAssertEqual(wait(caller), 128 + signal, said)
            until("no dry run left running", { !specsRun })
            XCTAssertEqual(ran, ["dry"], "no process run")
            XCTAssertTrue(said.contains("Interrupted: stopped dry-run. Logs: build/spec-split"), said)
            XCTAssertEqual(runFolders, [])
        }
    }

    func testByHandItsProcessesGetTheirGraceAndAsAnotherRunnersJobNone() throws {
        // Two stand-ins hold, and a process each leaves in its group, which a TERM doesn't end.
        let caller = try starts(["--processes", "2"], ["RKT_HOLD": "1", "RKT_STUBBORN": "1"])
        held(4)
        kill(caller, SIGTERM)
        XCTAssertEqual(wait(caller), 143, said)
        XCTAssertEqual(read("runs").components(separatedBy: "tidied\n").count, 3, read("runs"))
        XCTAssertEqual(runFolders, [])

        // Set more grace than the runner above gives it, it would be KILLed before it had removed its folder.
        try FileManager.default.createDirectory(atPath: "\(folder)/outer", withIntermediateDirectories: true)
        var outer = SideBySide(logs: "outer")
        (outer.folder, outer.signals, outer.output, outer.caller) = (folder, [], nil, nil)
        outer.environment = try environment(settings(["RKT_HOLD": "1", "RKT_STUBBORN": "1", "RK_SIDE_BY_SIDE_GRACE": "20"]))
        var piece = [UInt8](repeating: 0, count: 256), count = 0
        let held = fifos["held"]!, began = System.real.clock()
        outer.asked = {
            let n = Darwin.read(held, &piece, piece.count)
            if n > 0 { count += piece[0..<n].filter { $0 == 10 }.count }
            return count >= 4 || System.real.clock() - began > 60 ? SIGTERM : nil
        }
        outer.say = { _ in true }
        // Asked only when an event wakes it, or every quarter second.
        let result = outer.run([.init(name: "split", command: [Programs.find("bash", path: Repo.path)!, "-c", "cd '\(tool)' && exec '\(Self.root)/bin/spec-split' --processes 2"])])
        XCTAssertEqual(result.stopped, ["split"])
        XCTAssertEqual(count, 4)
        XCTAssertTrue(read("outer/split.log").contains("Interrupted: stopped shard0, shard1. Logs: build/spec-split"), read("outer/split.log"))
        until("the folder gone", { runFolders.isEmpty && !exists("app/tool/build/spec-split/run-folder") })
    }

    func testAFolderLeftByAKilledRunIsRemovedOnceItsProcessesHaveEnded() throws {
        let first = try starts(["--processes", "2"], ["RKT_HOLD": "1"])
        held(2)
        kill(first, SIGKILL)
        XCTAssertEqual(wait(first), 137)
        let killed = runFolders
        XCTAssertEqual(killed.count, 1)
        let second = try starts(["--processes", "2"], name: "second")
        until("it waits", { read("second.err").contains(Self.waiting) })
        XCTAssertTrue(FileManager.default.fileExists(atPath: "\(short)/\(killed[0])/owner"))
        release(2)
        XCTAssertEqual(wait(second), 0, read("second.out") + read("second.err"))
        XCTAssertEqual(runFolders, [])
        XCTAssertFalse(exists("app/tool/build/spec-split/run-folder"))
    }

    /// A runner above KILLs the splitter's group soon after its TERM, and removing the folder can take longer.
    func testTheFolderGoesThoughItsRunIsKilledAsItIsRemoved() throws {
        let caller = try starts(["--processes", "2"], ["RKT_HOLD": "1"])
        held(2)
        try fill()
        kill(caller, SIGTERM)
        // Not held: macOS sends a HUP to a stopped process's group as its parent goes.
        _ = try heldRemoving(caller, hold: false)
        kill(-caller, SIGKILL)
        XCTAssertEqual(wait(caller), 137)
        XCTAssertTrue(exists(record) && runFolders.count == 1, "removed before the KILL, which shows nothing")
        until("the folder gone", { runFolders.isEmpty && !exists(record) })
    }

    func testAFolderPartlyRemovedIsFinishedByTheNextRun() throws {
        let caller = try starts(["--processes", "2"], ["RKT_HOLD": "1"])
        held(2)
        try fill()
        kill(caller, SIGTERM)
        let removing = try heldRemoving(caller)
        kill(-caller, SIGKILL)
        Signals.send(SIGKILL, to: removing, .real)
        XCTAssertEqual(wait(caller), 137)
        XCTAssertTrue(FileManager.default.fileExists(atPath: "\(short)/\(runFolders[0])/owner") && exists(record), "what proves it goes last")
        XCTAssertEqual(try split("--processes", "2"), 0, said)
        XCTAssertEqual(runFolders, [])
        XCTAssertFalse(exists(record))
    }

    func testACtrlCAsTheFolderIsRemovedAtTheEndStillRemovesIt() throws {
        let caller = try starts(["--processes", "2"], ["RKT_HOLD": "1"])
        held(2)
        try fill()
        release(2)
        let removing = try heldRemoving(caller)
        kill(-caller, SIGINT)
        Signals.send(SIGCONT, to: removing, .real)
        XCTAssertEqual(wait(caller), 130, said)
        XCTAssertTrue(said.contains("8 examples in 2 processes, "), said)
        XCTAssertEqual(runFolders, [])
        XCTAssertFalse(exists(record))
    }

    func testWhatAFoldersOwnerFileProves() throws {
        func proved(_ owner: String, _ token: String, _ lock: String) -> [Bool] { let found = SpecSplit.proved(owner, token: token, lock: lock); return [found.lock, found.its] }
        XCTAssertEqual(proved("mine\n1:2\n", "mine", "1:2"), [true, true])
        XCTAssertEqual(proved("another\n1:2\n", "mine", "1:2"), [true, false])
        XCTAssertEqual(proved("\n1:2\n", "", "1:2"), [true, false])
        for owner in ["", "mine", "mine\n", "mine\n1:3\n"] { XCTAssertEqual(proved(owner, "mine", "1:2"), [false, false], owner) }
        // No number to be had, beside a file that names none.
        for owner in ["mine\n\n", "mine\n"] { XCTAssertEqual(proved(owner, "mine", ""), [false, false]) }
        // A lock made anew at the path since this run's was taken: the one held counts.
        let path = "\(folder)/a-lock", lock = try Lock(path, for: "spec run") { _ in }
        defer { lock.letGo() }
        let number = SpecSplit.number(of: lock)
        XCTAssertFalse(number.isEmpty)
        try write("\(folder)/new-lock", "")
        XCTAssertEqual(rename("\(folder)/new-lock", path), 0)
        XCTAssertEqual(SpecSplit.number(of: lock), number)
        var since = stat()
        XCTAssertEqual(stat(path, &since), 0)
        XCTAssertNotEqual(number, "\(since.st_dev):\(since.st_ino)")
    }

    func testOnlyAFolderItsRecordProvesIsRemoved() throws {
        XCTAssertEqual(try split("--processes", "2"), 0, said)
        var stats = stat()
        XCTAssertEqual(stat("\(tool)/build/.spec-split.lock", &stats), 0)
        let held = "\(stats.st_dev):\(stats.st_ino)", record = "\(tool)/build/spec-split/run-folder"
        // Another's token, its own token with no lock's number, no owner file, and another lock's number.
        for (name, owner) in [("else", "another\n\(held)\n"), ("bare", nil), ("short", "mine\n"), ("other", "mine\n1:2\n")] as [(String, String?)] {
            let left = "\(real)/rks.\(name)"
            try write("\(left)/kept", "")
            if let owner { try write("\(left)/owner", bytes: Bytes(owner.utf8)) }
            try write(record, "mine \(left)")
            XCTAssertEqual(try split("--processes", "2"), 0, said)
            XCTAssertTrue(FileManager.default.fileExists(atPath: "\(left)/kept"), name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: record), name)
        }
        // One its record proves, with a folder in it closed to writes: the run goes on, and asks no more of it.
        let shut = "\(real)/rks.shut"
        try write("\(shut)/in/kept", "")
        try write("\(shut)/gone", "")
        try write("\(shut)/owner", "mine\n\(held)")
        XCTAssertEqual(chmod("\(shut)/in", 0o500), 0)
        defer { chmod("\(shut)/in", 0o700) }
        try write(record, "mine \(shut)")
        XCTAssertEqual(try split("--processes", "2"), 0, said)
        XCTAssertTrue(FileManager.default.fileExists(atPath: "\(shut)/in/kept"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: "\(shut)/gone"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: "\(shut)/owner"))
    }

    /// A checkout copied as its specs run takes the note with it, and has a lock of its own.
    func testACopyOfTheCheckoutLeavesARunningRunsFolder() throws {
        let first = try starts(["--processes", "2"], ["RKT_HOLD": "1"])
        held(2)
        let live = runFolders
        let whole = try FileManager.default.subpathsOfDirectory(atPath: "\(short)/\(live[0])").sorted()
        try FileManager.default.copyItem(atPath: tool, toPath: "\(app)/copy")
        XCTAssertEqual(wait(try starts(["--processes", "2"], name: "copy", at: "\(app)/copy")), 0, read("copy.out") + read("copy.err"))
        XCTAssertEqual(runFolders, live)
        XCTAssertTrue(Set(try FileManager.default.subpathsOfDirectory(atPath: "\(short)/\(live[0])")).isSuperset(of: whole))
        XCTAssertFalse(exists("app/copy/build/spec-split/run-folder"))
        release(2)
        XCTAssertEqual(wait(first), 0, said)
        XCTAssertEqual(runFolders, [])
    }

    // MARK: - The two halves

    func testBuiltInOneHalfOfACheckRunInTheOther() throws {
        let notBuilt = "build/spec-all isn't what this check's --build-only built, so no spec runs"
        func half(_ check: String?, _ words: String..., more: [String: String] = [:], status: Int32, line: UInt = #line) throws {
            var more = more
            if let check { more["RK_CHECK_RUN"] = check }
            XCTAssertEqual(wait(try starts(["--processes", "2"] + words, more)), status, said, line: line)
        }
        try half("one", "--beside", "dev", "--build-only", status: 0)
        XCTAssertTrue(read("runs").contains("crystal ended") && read("runs").contains("dev ended"), read("runs"))
        XCTAssertEqual(ran, [], "not even a dry run")
        try half("one", "--beside", "dev", "--run-only", status: 2)
        XCTAssertTrue(said.contains("spec-split: --beside builds, and --run-only builds nothing: give it to --build-only"), said)
        try half("one", "--run-only", status: 0)
        XCTAssertEqual(read("calls"), "")
        XCTAssertFalse(read("runs").contains("dev ended"))
        XCTAssertTrue(said.contains("8 examples in 2 processes, "), said)
        try half("two", "--run-only", status: 2)
        XCTAssertTrue(said.contains(notBuilt), said)
        try half(nil, "--run-only", status: 2)
        XCTAssertTrue(said.contains("and RK_CHECK_RUN, which names the check, isn't set"), said)
        try half(nil, status: 0)
        try half("one", "--run-only", status: 2)
        XCTAssertTrue(said.contains(notBuilt), "after a plain run since, which built its own: \(said)")
        try half("one", "--build-only", status: 0)
        try half("one", "--build-only", more: ["RKT_CRYSTAL_FAILS": "1"], status: 1)
        try half("one", "--run-only", status: 2)
        XCTAssertTrue(said.contains(notBuilt), said)
        try half("three", "--build-only", status: 0)
        try half("three", "--run-only", more: ["PATH": "/usr/bin:/bin"], status: 0)
        XCTAssertTrue(said.contains("8 examples in 2 processes, "), "--run-only needs no crystal: \(said)")
        try half("one", "--build-only", "--run-only", status: 2)
        XCTAssertTrue(said.contains("usage: spec-split "), said)
    }

    // MARK: - Refusals

    func testRefusalsEachBeforeAnythingIsBuilt() throws {
        for path in ["\(app)/nospecs/spec", "\(app)/nospecfolder", "\(folder)/a-folder-whose-path-alone-takes-a-process-TMPDIR-past-the-cap-on-a-socket-path"] {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        }
        func refused(_ words: [String], _ why: String, at: String? = nil, _ more: [String: String] = [:], line: UInt = #line) throws {
            XCTAssertEqual(wait(try starts(words, more, at: at)), 2, said, line: line)
            XCTAssertTrue(said.contains(why), said, line: line)
            XCTAssertEqual(read("calls"), "", line: line)
        }
        for bad in ["0", "two", ""] { try refused(["--processes", bad], "spec-split: the number of processes must be a whole number above 0, not '\(bad)'") }
        for words in [["--procs", "2"], ["--processes"]] { try refused(words, SpecSplit.usage) }
        try refused(["--beside", "a b"], "spec-split: \"a b\" can't name a make target to build beside the specs")
        try refused(["--beside", "spec-binary"], "spec-split: spec-binary names the build of the specs itself")
        try refused(["--together", "spec/missing_spec.cr"], "spec-split: --together names spec/missing_spec.cr, which isn't one of the spec files under spec/")
        try refused(["--processes", "2", "--tmpdir", "\(folder)/nowhere"], "spec-split: the folder for each process's TMPDIR, \(folder)/nowhere, isn't there")
        try refused(["--processes", "2", "--tmpdir", "\(folder)/a-folder-whose-path-alone-takes-a-process-TMPDIR-past-the-cap-on-a-socket-path"],
                    "and a Unix socket's path is capped at 103, which leaves less than the 64 a spec is given for the folder and socket it makes there; give a shorter --tmpdir, such as /tmp")
        try refused(["--processes", "2"], "spec-split: crystal isn't on PATH, so the specs can't be built", ["PATH": "/usr/bin:/bin"])
        try refused([], "spec-split: there's no spec folder in \(app)/nospecfolder: run it from the folder that holds spec/", at: "\(app)/nospecfolder")
        try refused([], "spec-split: spec/ in \(app)/nospecs holds no *_spec.cr file", at: "\(app)/nospecs")
    }
}
