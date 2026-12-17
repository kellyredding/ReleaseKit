import XCTest

/// The bash half of ReleaseKit, run from `swift test` so one gate covers it:
/// shellcheck over every script, the script specs under test/ (an app on
/// the last minor's settings seeing its output among them), the installer
/// self-test against both stand-ins, and the boundary with its own test.
///
/// Everything runs side by side, one job per script, the slowest first, as
/// many at once as `RKT_SPEC_JOBS` (the cores over `RKT_PART_JOBS` by default),
/// a spec's own parts at most `RKT_PART_JOBS` at once. A script is found by its name, so a new spec under
/// test/ runs without a line here. `RKT_ONLY_SPEC=sign-key-spec` runs that one
/// alone, and `RKT_ONLY_SPEC=sign-key-spec,vendor-own-spec` those two side by side
/// (`swift test --filter ScriptsTests/testEveryScriptSpecAndCheckRunsSideBySide`).
final class ScriptsTests: XCTestCase {

    func testShellcheckPassesEveryScript() throws {
        // Already running when the pool test started it; started here when
        // this test runs alone.
        let run = try Self.shellcheck.start().wait()
        if run.status == 127 {
            XCTFail("shellcheck is missing. Run: brew install shellcheck")
            return
        }
        XCTAssertEqual(run.status, 0, "shellcheck -x over \(run.count) scripts:\n\(run.output)")
    }

    func testEveryScriptSpecAndCheckRunsSideBySide() throws {
        // Shellcheck is pure CPU, so it runs niced beside the pool and
        // testShellcheckPassesEveryScript collects its result.
        Self.shellcheck.start()
        var jobs = try Self.files(in: "test", endingWith: "-spec")
            + ["test/installer-selftest", "bin/test-check-boundary", "bin/check-boundary"]
        if let only = ProcessInfo.processInfo.environment["RKT_ONLY_SPEC"], !only.isEmpty {
            let names = only.split(separator: ",").map { name in
                name.hasPrefix("test/") || name.hasPrefix("bin/") ? String(name) : "test/\(name)"
            }
            if let unknown = names.first(where: { !jobs.contains($0) }) {
                XCTFail("RKT_ONLY_SPEC names no spec: '\(unknown)'. One of:\n\(jobs.joined(separator: "\n"))")
                return
            }
            jobs = names
        }
        let results = try Self.runEachSideBySide(jobs)
        for result in results.sorted(by: { $0.seconds > $1.seconds }) {
            print("\(result.status == 0 ? "ok  " : "FAIL") \(String(format: "%4d", result.seconds)) s  \(result.job)")        }
        for result in results where result.status != 0 {
            XCTFail("\(result.job) exited \(result.status):\n\(result.output)")
        }
    }

    override class func tearDown() {
        shellcheck.stop()
        super.tearDown()
    }

    // MARK: - Helpers

    /// The one `shellcheck -x` pass over every script, started in the
    /// background (at nice 10) by whichever test needs it first.
    private static let shellcheck = BackgroundShellcheck()

    private struct ShellcheckRun {
        var status: Int32
        var output: String
        var count: Int
    }

    private final class BackgroundShellcheck: @unchecked Sendable {
        private let lock = NSLock()
        private let finished = DispatchGroup()
        private var started = false
        private var result: Result<ShellcheckRun, Error>?
        private var pid: pid_t = 0

        @discardableResult
        func start() -> BackgroundShellcheck {
            lock.lock()
            defer { lock.unlock() }
            guard !started else { return self }
            started = true
            finished.enter()
            Thread.detachNewThread { [self] in
                let outcome = Result { try ScriptsTests.runShellcheck(onStart: { self.setPid($0) }) }
                lock.lock()
                result = outcome
                lock.unlock()
                finished.leave()
            }
            return self
        }

        func wait() throws -> ShellcheckRun {
            finished.wait()
            lock.lock()
            defer { lock.unlock() }
            return try result!.get()
        }

        /// Ends a pass nobody collected, so none outlives the test class.
        func stop() {
            lock.lock()
            let running = started && result == nil ? pid : 0
            lock.unlock()
            if running > 0 { kill(running, SIGTERM) }
            if started { finished.wait() }
        }

        private func setPid(_ value: pid_t) {
            lock.lock()
            pid = value
            lock.unlock()
        }
    }

    private static func runShellcheck(onStart: @escaping (pid_t) -> Void) throws -> ShellcheckRun {
        let scripts = try files(in: "scripts") + files(in: "bin")
            + files(in: "test", endingWith: "-spec") + files(in: "test/lib") + [
            "test/installer", "test/installer-selftest", "test/forwarder",
            "test/sample-app/install.app.sh", "test/sample-app/bin/package",
            "test/sample-app/bin/release", "test/sample-app/bin/lib/app.sh",
        ]
        let run = try runSideBySide(["nice", "-n", "10", "shellcheck", "-x"], on: scripts, batch: 6, onStart: onStart)
        return ShellcheckRun(status: run.status, output: run.output, count: scripts.count)
    }

    private static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private static var jobCount: String { String(ProcessInfo.processInfo.activeProcessorCount) }

    /// How many parts, halves or cases one spec runs at once (`RKT_PART_JOBS`,
    /// which the specs read), and how many specs run at once (`RKT_SPEC_JOBS`).
    /// By default a spec runs an eighth of the cores, two at least, and the
    /// specs the cores over that, so the whole stays near the core count and
    /// not a multiple of it.
    private static var partJobs: Int {
        positive("RKT_PART_JOBS") ?? max(2, ProcessInfo.processInfo.activeProcessorCount / 8)
    }
    private static var specJobs: Int {
        positive("RKT_SPEC_JOBS") ?? max(2, ProcessInfo.processInfo.activeProcessorCount / partJobs)
    }

    private static func positive(_ name: String) -> Int? {
        ProcessInfo.processInfo.environment[name].flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
    }

    /// The jobs that took 25 s or more in a whole run, in the order they start,
    /// the longest first; the rest follow by name. A job started last is one
    /// the whole waits on alone.
    private static let slowOrder = [
        "test/package-helper-spec", "test/release-core-refusals-spec", "test/key-source-spec",
        "test/forwarder-fails-spec", "test/sign-key-spec", "test/sign-settings-spec",
        "test/package-jobs-spec", "test/op-ask-spec", "test/package-programs-spec",
        "test/gate-record-spec", "test/package-gates-preflight-spec", "test/release-core-archive-reuse-spec",
        "test/forwarder-bash-spec", "test/compat-install-spec", "test/approval-spec",
        "test/install-core-spec", "test/package-artifacts-bundle-spec", "test/package-artifacts-system-spec",
        "test/release-core-archs-spec", "test/device-push-spec", "test/package-slices-spec",
        "test/release-core-gate-records-spec", "test/forwarder-compiled-spec",
        "test/release-core-archive-names-spec", "test/installer-selftest", "test/package-gates-run-spec",
        "test/release-core-fetch-spec", "bin/test-check-boundary", "test/check-tooling-spec",
        "test/compat-signing-spec", "test/keystore-spec", "test/package-hooks-spec",
        "test/vendor-update-spec", "test/compat-key-source-spec", "test/package-gates-store-spec",
        "test/release-core-gate-narrowing-spec", "test/package-gates-records-spec", "test/vendor-assembled-spec",
        "test/compat-release-spec", "test/side-by-side-spec", "test/release-core-local-sign-spec",
        "test/vendor-own-spec", "test/sign-keychain-spec", "test/package-versions-spec",
        "test/release-core-installer-spec", "test/wiring-check-spec", "test/release-core-install-test-spec",
        "test/package-failures-spec", "test/release-core-release-spec", "test/package-fields-spec",
        "test/privacy-grant-spec", "test/release-core-archive-verify-spec", "test/update-forward-spec",
        "test/bundle-spec", "test/compat-package-spec", "test/release-core-key-status-spec",
    ]

    private static func slowestFirst(_ jobs: [String]) -> [String] {
        let first = slowOrder.filter { jobs.contains($0) }
        return first + jobs.filter { !first.contains($0) }
    }

    /// The files directly in a folder of the package, relative to its root,
    /// those whose name ends as given when it is.
    private static func files(in folder: String, endingWith suffix: String = "") throws -> [String] {
        let url = packageRoot.appendingPathComponent(folder)
        return try FileManager.default.contentsOfDirectory(atPath: url.path)
            .filter { name in
                var isDirectory: ObjCBool = false
                FileManager.default.fileExists(atPath: url.appendingPathComponent(name).path, isDirectory: &isDirectory)
                return !isDirectory.boolValue && name.hasSuffix(suffix)
            }
            .sorted()
            .map { "\(folder)/\($0)" }
    }

    /// Runs `command` over `arguments`, `batch` at a time, side by side, from
    /// the package root: its status (xargs's: 0, 123 when any run failed, 127
    /// when the command isn't found) and everything it said.
    private static func runSideBySide(_ command: [String], on arguments: [String], batch: Int,
                                      onStart: ((pid_t) -> Void)? = nil) throws -> (status: Int32, output: String) {
        let log = FileManager.default.temporaryDirectory
            .appendingPathComponent("release-kit-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: log) }
        let handle = try FileHandle(forWritingTo: log)
        let status = try xargs(["-P", jobCount, "-n", String(batch), "/usr/bin/env"] + command,
                               input: arguments, output: handle, onStart: onStart)
        try handle.close()
        return (status, (try? String(contentsOf: log, encoding: .utf8)) ?? "")
    }

    /// Runs each script alone, side by side, from the package root, each with
    /// a log of its own; how it ended and for how long. Started through xargs
    /// and never a bare `&`, which leaves a job ignoring SIGINT, so a spec's
    /// signal cases would fail every time.
    private static func runEachSideBySide(_ scripts: [String]) throws -> [(job: String, status: Int32, seconds: Int, output: String)] {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("release-kit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = #"""
        log="$1/$(printf %s "$2" | tr / _)"
        "$2" >"$log.log" 2>&1 </dev/null
        status=$?
        echo "$status $SECONDS" >"$log.status"
        """#
        _ = try xargs(["-P", String(specJobs), "-I{}", "/bin/bash", "-c", script, "_", folder.path, "{}"],
                      input: slowestFirst(scripts), output: FileHandle.nullDevice,
                      environment: ["RKT_PART_JOBS": String(partJobs)])
        return scripts.map { job in
            let base = folder.appendingPathComponent(job.replacingOccurrences(of: "/", with: "_")).path
            let ended = ((try? String(contentsOfFile: base + ".status", encoding: .utf8)) ?? "")
                .split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
            let output = (try? String(contentsOfFile: base + ".log", encoding: .utf8)) ?? ""
            guard ended.count == 2 else { return (job, -1, 0, output + "\n(it never ended)") }
            return (job, Int32(ended[0]), ended[1], output)
        }
    }

    /// xargs from the package root, one argument a line on its input.
    private static func xargs(_ arguments: [String], input: [String], output: FileHandle,
                              environment: [String: String] = [:],
                              onStart: ((pid_t) -> Void)? = nil) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xargs")
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        process.currentDirectoryURL = packageRoot
        let pipe = Pipe()
        process.standardInput = pipe
        process.standardOutput = output
        process.standardError = output
        try process.run()
        onStart?(process.processIdentifier)
        pipe.fileHandleForWriting.write(Data((input.joined(separator: "\n") + "\n").utf8))
        try pipe.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
