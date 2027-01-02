import XCTest
@testable import ReleaseTools

/// `releasekit canary`: the two canaries built for real once, then a stand-in compiler behind xcrun for what
/// it says of each answer, and each way it could say a compiler is not affected without having asked it.
final class CanaryTests: KitTestCase {
    private static let bash = Programs.find("bash", path: Repo.path)!
    private static let fixed = "echo \"canary: fixed: a stand-in says so\""
    private static let affected = "echo \"canary: affected: a stand-in says so\"; exit 3"
    /// What a hung canary or compiler leaves: itself and a child in a process group of its own.
    private static let hang = "set -m; sleep 900 & set +m; echo $! >>\"$R/pids\"; echo $$ >>\"$R/pids\"; sleep 900"

    private var kit: String { "\(folder)/kit" }

    override func setUpWithError() throws {
        try super.setUpWithError()
        for name in ["task-tuple", "task-var"] { try write("\(kit)/Lint/Canary/\(name).swift", "// \(name)") }
        try write("\(folder)/bin/xcrun", """
        #!/bin/bash
        echo "$*" >>"$R/calls"
        [ "$1" = swiftc ] || exit 64
        if [ "$2" = --version ]; then
          [ ! -f "$R/version.hang" ] || . "$R/version.hang"
          echo "${SAYS-Apple Swift version 9.9 (stand-in)}"
          echo "Target: what is said under the version"
          exit 0
        fi
        out=""
        while [ $# -gt 1 ]; do [ "$1" != -o ] || out="$2"; shift; done
        name="${1##*/}"; name="${name%.swift}"
        if [ -f "$R/$name.run" ]; then
          printf '#!/bin/bash\\n. "$R/%s.run"\\n' "$name" >"$out"
          chmod +x "$out"
        fi
        [ ! -f "$R/$name.build" ] || . "$R/$name.build"
        """)
        try write("\(folder)/bin/swift", "#!/bin/bash\n[ \"${SWIFT-}\" != mute ] || exit 1\necho \"Apple Swift version ${SWIFT:-9.9 (stand-in)}\"")
        for name in ["xcrun", "swift"] { XCTAssertEqual(chmod("\(folder)/bin/\(name)", 0o755), 0) }
        try FileManager.default.createDirectory(atPath: "\(folder)/tmp", withIntermediateDirectories: true)
    }

    private func standIns(_ tuple: String = CanaryTests.fixed, _ variant: String = CanaryTests.fixed) throws {
        for file in (try FileManager.default.contentsOfDirectory(atPath: folder)) where file.hasPrefix("task-") || file.hasSuffix(".hang") || file == "calls" || file == "pids" {
            try FileManager.default.removeItem(atPath: "\(folder)/\(file)")
        }
        try write("\(folder)/task-tuple.run", tuple)
        try write("\(folder)/task-var.run", variant)
    }
    private func starts(_ more: [String: String] = [:], three: String = "exec 3>\"$R/three\"") throws -> pid_t {
        try write("\(folder)/start", "\(three)\nexec '\(Self.built)' canary '\(kit)'")
        return try start([Self.bash, "\(folder)/start"], ["PATH": "\(folder)/bin:\(Repo.path)", "TMPDIR": "\(folder)/tmp"].merging(more) { $1 })
    }
    private func run(_ more: [String: String] = [:], three: String = "exec 3>\"$R/three\"") throws -> Int32 { wait(try starts(more, three: three)) }
    private var out: String { read("run.out") }
    /// Of its own: xcrun keeps a cache of its own there.
    private var nothingLeft: Bool { (try? FileManager.default.contentsOfDirectory(atPath: "\(folder)/tmp"))?.contains { $0.hasPrefix("releasekit-canary.") } == false }
    private func unknown(_ shape: String, _ why: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(out.contains("canary: \(shape) shape: unknown: \(why)\n"), out, file: file, line: line)
        XCTAssertFalse(out.contains("canary: \(shape) shape: fixed"), out, file: file, line: line)
        XCTAssertTrue(read("run.err").contains("so this is no pass."), file: file, line: line)
    }

    func testThisCompilersOwnAnswersAndACrashInTheVarShape() throws {
        let caller = try start([Self.bash, "\(Self.root)/scripts/canary"], ["TMPDIR": "\(folder)/tmp"])
        XCTAssertEqual(wait(caller, seconds: 300), 0, out + read("run.err"))
        XCTAssertTrue(out.hasPrefix("canary: Swift version "), out)
        for shape in ["tuple", "var"] { XCTAssertNotNil(out.range(of: "\ncanary: \(shape) shape: (fixed|affected): ", options: .regularExpression), out) }
        XCTAssertTrue(nothingLeft)

        // The var canary as shipped, but its shape's child raising first, as a miscompiled program would crash.
        var source = try String(contentsOfFile: "\(Self.root)/Lint/Canary/task-var.swift", encoding: .utf8).components(separatedBy: "\n")
        let line = try XCTUnwrap(source.firstIndex { $0.hasPrefix("    let done = ") })
        source.insert("    if reassigning, let raised = getenv(\"RKT_RAISE\") { raise(atoi(raised)) }", at: line)
        try write("\(folder)/crashes.swift", source.joined(separator: "\n"))
        XCTAssertEqual(wait(try start(["xcrun", "swiftc", "-swift-version", "5", "-O", "-wmo", "-o", "\(folder)/crashes", "\(folder)/crashes.swift"]), seconds: 200), 0, read("run.err"))
        for crash in [SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT] {
            XCTAssertEqual(wait(try start(["\(folder)/crashes"], ["RKT_RAISE": "\(crash)"])), 3)
            XCTAssertTrue(out.contains("canary: affected: ") && out.contains("(it crashed)"), "\(crash) \(out)")
        }
    }

    func testFixedAndAffected() throws {
        try standIns()
        XCTAssertEqual(try run(), 0, out)
        XCTAssertEqual(out, "canary: Swift version 9.9 (stand-in)\ncanary: tuple shape: fixed: a stand-in says so\ncanary: var shape: fixed: a stand-in says so\n")
        XCTAssertEqual(read("three"), "")
        XCTAssertNotNil(read("calls").range(of: "\nswiftc -swift-version 5 -O -wmo -o [^ ]*/task-tuple [^ ]*/Lint/Canary/task-tuple.swift\n", options: .regularExpression), read("calls"))
        try standIns(Self.affected)
        XCTAssertEqual(try run(), 0)
        XCTAssertTrue(out.contains("canary: tuple shape: affected: a stand-in says so\ncanary: var shape: fixed: "), out)
        XCTAssertEqual(read("three"), "    canary: tuple shape: affected: a stand-in says so\n")
        XCTAssertEqual(try run(three: "exec 3>&-"), 0)
        XCTAssertTrue(out.contains("canary: tuple shape: affected: a stand-in says so\n"), out)
    }

    func testNeverNotAffectedWithoutAnAnswer() throws {
        try standIns("echo 'canary: broken: a stand-in'; exit 1", Self.affected)
        XCTAssertEqual(try run(three: "exec 3>&-"), 1)
        unknown("tuple", "it exited 1")
        XCTAssertTrue(out.contains("    canary: broken: a stand-in\n"), out)
        XCTAssertTrue(out.contains("canary: var shape: affected: a stand-in says so\n"), out)

        try standIns("exit 0", "\(Self.fixed); kill -SEGV $$")
        XCTAssertEqual(try run(), 1)
        unknown("tuple", "it exited 0 without saying it is fixed")
        unknown("var", "it exited 139")
        try standIns("echo 'canary: affected: a stand-in'", "echo 'canary: fixed: a stand-in'; exit 3")
        XCTAssertEqual(try run(), 1)
        unknown("tuple", "it exited 0 without saying it is fixed")
        unknown("var", "it exited 3 without saying it is affected")
        // A compile that fails, a program saying fixed left behind: never run; the compiler's words alone shown.
        try standIns()
        try write("\(folder)/task-var.build", "echo 'error: a stand-in failure'; exit 1")
        XCTAssertEqual(try run(), 1)
        unknown("var", "it did not compile")
        XCTAssertEqual(out.split(separator: "\n").filter { $0.hasPrefix("    ") }, ["    error: a stand-in failure"])
        // A compile that passes and leaves no program, and a canary's program gone: never one answer fewer.
        try standIns()
        try FileManager.default.removeItem(atPath: "\(folder)/task-tuple.run")
        try FileManager.default.removeItem(atPath: "\(kit)/Lint/Canary/task-var.swift")
        XCTAssertEqual(try run(), 1)
        unknown("tuple", "it did not compile")
        unknown("var", "\(kit)/Lint/Canary/task-var.swift is missing")
        // No compiler to ask, and no temporary folder to be had.
        XCTAssertEqual(try run(["PATH": "/nowhere"]), 1)
        unknown("tuple", "it did not compile")
        XCTAssertEqual(try run(["TMPDIR": "\(folder)/none-there"]), 1)
        XCTAssertFalse(out.contains("fixed"))
    }

    func testTheSwiftOnPathWhichBuildsTooMustBeTheOneAsked() throws {
        try standIns()
        XCTAssertEqual(try run(["SAYS": "", "SWIFT": "mute"]), 1)
        for shape in ["tuple", "var"] { unknown(shape, "the `swift` on PATH is one that says no version, not the compiler asked") }
        try standIns()
        XCTAssertEqual(try run(["SAYS": "Apple Swift version 9.9-dev (LLVM aaaa, Swift bbbb)", "SWIFT": "9.9-dev (LLVM cccc, Swift dddd)"]), 1)
        unknown("var", "the `swift` on PATH is Swift version 9.9-dev (LLVM cccc, Swift dddd), not the compiler asked")
        XCTAssertFalse(read("calls").contains(" -o "), "nothing built, its answer being for another")
    }

    func testWhatHangsIsStoppedAtItsLimitAskedFirst() throws {
        XCTAssertTrue(Canary.limits(["RKT_CANARY_BUILD_LIMIT": "1", "RKT_CANARY_RUN_LIMIT": "1", "RKT_CANARY_KILL_GRACE": "1"]) == (120, 120, 5), "no variable shortens them outside the kit's tests")
        XCTAssertTrue(Canary.limits(["RK_SANDBOX": "1", "RKT_CANARY_BUILD_LIMIT": "1"]) == (1, 120, 5))
        let short = ["RKT_CANARY_BUILD_LIMIT": "2", "RKT_CANARY_RUN_LIMIT": "2", "RKT_CANARY_KILL_GRACE": "1"]
        // The compiler hangs, and can act on SIGINT; the program hangs and ignores it.
        try standIns(Self.fixed, "trap '' INT TERM; \(Self.hang)")
        try write("\(folder)/task-tuple.build", "trap ': >\"$R/asked\"; exit 1' INT\nsleep 900 & echo $! >>\"$R/pids\"; echo $$ >>\"$R/pids\"; wait")
        XCTAssertEqual(try run(short), 1, out)
        unknown("tuple", "it did not compile within 2 s")
        unknown("var", "it did not finish within 2 s")
        XCTAssertTrue(exists("asked"))
        noneAlive(4)
        // A child whose parent had gone is found by its group.
        try standIns()
        try write("\(folder)/task-tuple.build", "echo $$ >>\"$R/pids\"; (sleep 900 & echo $! >>\"$R/pids\"); sleep 900")
        XCTAssertEqual(try run(short), 1)
        unknown("tuple", "it did not compile within 2 s")
        noneAlive(2)
    }

    func testStoppedByASignalItEndsByItAndLeavesNothing() throws {
        for (signal, group, version) in [(SIGTERM, false, false), (SIGINT, false, false), (SIGHUP, false, false), (SIGINT, true, false), (SIGTERM, false, true)] {
            try standIns()
            try write("\(folder)/\(version ? "version.hang" : "task-tuple.build")", Self.hang)
            let caller = try starts()
            waitFor("pids", 2)
            // Over and over, as it stops its job and as it removes its folder too.
            for _ in 0..<100 { kill(group ? -caller : caller, signal); usleep(1_000) }
            XCTAssertEqual(wait(caller), 128 + signal, out)
            XCTAssertFalse(out.contains("fixed"))
            noneAlive(2)
            XCTAssertTrue(nothingLeft)
        }
    }

    /// Told to stop at each moment of its start, the one its folder is made in among them.
    func testStoppedAsItBeginsItLeavesNoFolder() throws {
        try standIns()
        for moment in 0..<12 {
            let caller = try starts()
            usleep(useconds_t(moment * 4_000))
            kill(caller, SIGTERM)
            XCTAssertEqual(wait(caller), 143, out)
            XCTAssertTrue(nothingLeft, "\(moment)")
        }
    }

    private func within(_ seconds: Int, _ body: String, _ change: (inout System) -> Void) throws -> Canary.Ran {
        var canary = Canary(kit: kit, environment: ["RK_SANDBOX": "1", "RKT_CANARY_KILL_GRACE": "1", "PATH": Repo.path, "R": folder])
        change(&canary.system)
        return canary.within(seconds, [Self.bash, "-c", body], out: "\(folder)/within", events: Events())
    }

    func testWithNoTableToBeHadItsGroupIsKilledAllTheSame() throws {
        XCTAssertEqual(try within(1, "trap '' INT; sleep 900 & echo $! >>\"$R/pids\"; echo $$ >>\"$R/pids\"; wait") { $0.table = { nil } }, .outOfTime)
        noneAlive(2)
    }

    /// Once its job has been waited for, a process that began since may have its number.
    func testAGroupWhoseNumberIsAnothersByTheEndGetsNoKILL() throws {
        var sent: [String] = []
        let ran = try within(1, "echo $$ >>\"$R/pids\"; exec sleep 900") { system in
            system.table = { nil }
            system.one = { .there(Proc(pid: $0, parent: 1, group: $0, started: System.real.now())) }
            system.send = { to, signal in
                sent.append(Machine.names[signal] ?? "\(signal)")
                if signal == SIGINT { kill(to, signal) }
            }
        }
        XCTAssertEqual(ran, .outOfTime)
        XCTAssertEqual(sent, ["INT"])
        noneAlive(1)
    }

    /// A number seen before, with another start by now, is another process's; none but a plain number above
    /// 1 is ever one of the family.
    func testTheFamilyIsTheCommandsAlone() {
        func process(_ pid: pid_t, _ parent: pid_t, _ started: UInt64 = 5) -> Proc { Proc(pid: pid, parent: parent, group: pid, started: started) }
        let table = [process(7_000_042, 1), process(7_000_043, 7_000_042), process(7_000_044, 7_000_043), process(1, 7_000_042), process(0, 7_000_042),
                     process(-1, 7_000_042), process(1_000_000_000, 7_000_042), process(7_000_050, 1)]
        XCTAssertEqual(Set(Canary.family(of: 7_000_042, in: table, seen: [:]).keys), [7_000_042, 7_000_043, 7_000_044])
        XCTAssertEqual(Set(Canary.family(of: 7_000_042, in: table, seen: [7_000_050: 4]).keys), [7_000_042, 7_000_043, 7_000_044], "used again")
        XCTAssertTrue(Canary.family(of: 7_000_042, in: table, seen: [7_000_050: 5]).keys.contains(7_000_050), "seen, its parent gone")
    }
}
