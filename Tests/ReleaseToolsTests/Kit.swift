import XCTest
@testable import ReleaseTools

/// A case that starts the kit's own scripts on the program this run built, and waits on what they start.
class KitTestCase: ToolsTestCase {
    var folder = ""
    /// Each process a case noted as one it started, ended after it should any be left.
    private var noted: [Proc] = []

    /// The program the tests' own build made.
    static var built: String { Bundle(for: KitTestCase.self).bundleURL.deletingLastPathComponent().appendingPathComponent("releasekit").path }

    override func setUpWithError() throws {
        folder = try scratch()
        noted = []
    }
    override func tearDown() {
        recall()
        noted.forEach { Signals.send(SIGKILL, to: $0, .real) }
        super.tearDown()
    }

    /// A store where scripts/program.sh finds the built program for the kit at ROOT, building nothing.
    func store(_ program: String = KitTestCase.built, root: String = ToolsTestCase.root) throws -> String {
        let store = "\(folder)/programs", key = String(repeating: "0", count: 64), manager = FileManager.default
        try manager.createDirectory(atPath: "\(store)/\(key)", withIntermediateDirectories: true)
        try manager.createDirectory(atPath: "\(store)/at\(root)", withIntermediateDirectories: true)
        try? manager.removeItem(atPath: "\(store)/\(key)/releasekit")
        try manager.createSymbolicLink(atPath: "\(store)/\(key)/releasekit", withDestinationPath: program)
        try write("\(store)/at\(root)/key", key)
        unlink("\(store)/at\(root)/Package.swift")
        // A case's kit may hold no more than the scripts it starts.
        if !manager.fileExists(atPath: "\(root)/Package.swift") {
            try write("\(root)/Package.swift", "")
            utimes("\(root)/Package.swift", [timeval(tv_sec: 1, tv_usec: 0), timeval(tv_sec: 1, tv_usec: 0)])
        }
        XCTAssertEqual(link("\(root)/Package.swift", "\(store)/at\(root)/Package.swift"), 0, "the kit's Package.swift couldn't be linked to")
        // Each source has its own time, whatever that is.
        unlink("\(store)/at\(root)/times")
        try manager.createSymbolicLink(atPath: "\(store)/at\(root)/times", withDestinationPath: root)
        return store
    }

    func environment(_ more: [String: String] = [:]) throws -> [String: String] {
        var environment = ["PATH": Repo.path, "HOME": folder, "TMPDIR": folder, "USER": NSUserName(), "R": folder, "KIT": Self.root, "RK_SANDBOX": "1"]
        // A case that made a store of its own keeps it as it is.
        if more["RK_PROGRAM_STORE"] == nil { environment["RK_PROGRAM_STORE"] = try store() }
        return environment.merging(more) { $1 }
    }

    /// A script of the case's, started in a session of its own: its output in NAME.out, errors in NAME.err.
    func start(_ words: [String], name: String = "run", in at: String? = nil, _ more: [String: String] = [:]) throws -> pid_t {
        let out = open("\(folder)/\(name).out", O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o644)
        let err = open("\(folder)/\(name).err", O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o644)
        defer { close(out); close(err) }
        switch Spawn.start(words, environment: try environment(more), in: at ?? folder, place: .session, also: [(out, 1), (err, 2)]) {
        case .failure(let failure): throw Refusal(failure.words)
        case .success(let pid):
            if case .there(let process) = System.real.one(pid) { noted.append(process) }
            return pid
        }
    }

    /// How it ended: its status, 128 more than a signal that ended it. A run that hangs is a failure.
    @discardableResult
    func wait(_ pid: pid_t, seconds: Double = 90, file: StaticString = #filePath, line: UInt = #line) -> Int32 {
        let until = System.real.clock() + seconds
        while System.real.clock() < until {
            if let status = Spawn.ended(pid) { return status }
            usleep(20_000)
        }
        XCTFail("still running after \(seconds) s\n\(read("run.out"))\(read("run.err"))", file: file, line: line)
        noted.forEach { Signals.send(SIGKILL, to: $0, .real) }
        return Spawn.ended(pid, wait: true) ?? -1
    }

    func read(_ path: String) -> String { (try? String(contentsOfFile: "\(folder)/\(path)", encoding: .utf8)) ?? "" }
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: "\(folder)/\(path)") }
    func pids(_ file: String = "pids") -> [pid_t] { read(file).split(separator: "\n").compactMap { pid_t($0) } }

    /// Waits until the file holds COUNT lines, which the processes write.
    func waitFor(_ file: String, _ count: Int = 1, at: UInt = #line) {
        let until = System.real.clock() + 60
        while read(file).split(separator: "\n").count < count {
            if System.real.clock() > until { return XCTFail("\(file) never had \(count) lines: \(read(file))\n\(read("run.out"))\(read("run.err"))", line: at) }
            usleep(20_000)
        }
    }

    private func alive(_ pid: pid_t) -> Bool {
        if case .there(let found) = System.real.one(pid) { return !found.ended }
        return false
    }
    private func recall() {
        for pid in pids() { if case .there(let process) = System.real.one(pid), !process.ended { noted.append(process) } }
    }
    func noneAlive(_ count: Int? = nil, file: StaticString = #filePath, line: UInt = #line) {
        if let count { XCTAssertEqual(pids().count, count, read("pids"), file: file, line: line) }
        // One just sent KILL may take a moment to go.
        for _ in 0..<300 {
            if !pids().contains(where: alive) { return }
            usleep(10_000)
        }
        XCTFail("still running: \(pids().filter(alive))", file: file, line: line)
    }
}
