import CryptoKit
import TestGuard
import XCTest

/// The bash half of ReleaseKit, run from `swift test` so one gate covers it:
/// shellcheck over every script, the script specs under test/ (an app on
/// the last minor's settings seeing its output among them), the installer
/// self-test against both stand-ins, and the boundary.
///
/// Everything runs side by side, one job per script, the slowest first, beside
/// them shellcheck's batches and each other XCTest class, ReleaseToolsTests'
/// too, as many at once as `RKT_SPEC_JOBS` (as many as the cores by default),
/// a spec's own parts at most `RKT_PART_JOBS` at once. A script is found by its name, so a new spec under
/// test/ runs without a line here. `RKT_ONLY_SPEC=ended-spec` runs that one
/// alone, and `RKT_ONLY_SPEC=ended-spec,clean-env-spec` those two side by side
/// (`bin/clean-env RKT_ONLY_SPEC=ended-spec swift test --filter
/// ScriptsTests/testEveryScriptSpecAndCheckRunsSideBySide`).
final class ScriptsTests: XCTestCase {

    func testShellcheckPassesEveryScript() throws {
        // What the pool's jobs found, when it ran them; run here when this test
        // runs alone.
        let run = try Self.shellchecked ?? Self.runShellcheck()
        if run.status == 127 {
            XCTFail("shellcheck is missing. Run: brew install shellcheck")
            return
        }
        XCTAssertEqual(run.status, 0, "shellcheck -x over \(run.count) scripts:\n\(run.output)")
    }

    func testEveryScriptSpecAndCheckRunsSideBySide() throws {
        if ProcessInfo.processInfo.environment["RKT_QUICK"] == "1", let refusal = QuickCheck.refusal() {
            XCTFail(refusal)
            return
        }
        var jobs = try Self.files(in: "test", endingWith: "-spec")
            + ["test/installer-selftest", "bin/check-disclosure"]
        let every = jobs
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
        // RKT_QUICK=1 only: leave out the specs that passed on these same inputs.
        // Unset, `quick` is nil and nothing below it differs from a whole run.
        let quick = try QuickCheck.begin(jobs, among: every)
        if let quick {
            jobs = quick.toRun
            print(quick.line)
        }
        // Jobs of the pool too, or each would run in turn with it or take every
        // core beside it: the other XCTest classes in a run of all tests, and
        // shellcheck where testShellcheckPassesEveryScript is to collect it.
        let classes = AskedFor.everything ? Self.otherClasses() : []
        XCTAssertFalse(AskedFor.everything && classes.isEmpty, "found no other XCTest class to run")
        let collected = AskedFor.includes("ReleaseUpdateTests.ScriptsTests/testShellcheckPassesEveryScript")
        let batches = collected ? try Self.shellcheckBatches() : []
        let results = jobs.isEmpty && classes.isEmpty && batches.isEmpty ? [] : try Self.runEachSideBySide(
            jobs, classes: classes, shellcheck: batches)
        quick?.record(results.map { ($0.job, $0.status) })
        let linted = results.filter { $0.job.hasPrefix("shellcheck/") }
        if !linted.isEmpty {
            Self.shellchecked = Self.shellcheckRun(of: linted.map { ($0.status, $0.output) }, count: batches.joined().count)
        }
        for result in results.sorted(by: { $0.seconds > $1.seconds }) {
            print("\(result.status == 0 ? "ok  " : "FAIL") \(String(format: "%4d", result.seconds)) s  \(result.job)")        }
        for result in results where result.status != 0 && !result.job.hasPrefix("shellcheck/") {
            XCTFail("\(result.job) exited \(result.status):\n\(result.output)")
        }
    }

    func testThePoolTakesAPlaceForEachCoreUnlessTold() {
        let names = ["RKT_SPEC_JOBS", "RKT_PART_JOBS"]
        let given = names.map { ProcessInfo.processInfo.environment[$0] }
        defer {
            for (name, value) in zip(names, given) {
                if let value { setenv(name, value, 1) } else { unsetenv(name) }
            }
        }
        names.forEach { unsetenv($0) }
        let cores = ProcessInfo.processInfo.activeProcessorCount
        XCTAssertEqual(Self.specJobs, cores)
        XCTAssertEqual(Self.partJobs, max(2, cores / 8))
        setenv("RKT_PART_JOBS", "5", 1)
        XCTAssertEqual(Self.partJobs, 5)
        XCTAssertEqual(Self.specJobs, cores)
        setenv("RKT_SPEC_JOBS", "3", 1)
        XCTAssertEqual(Self.specJobs, 3)
    }

    func testSlowOrderNamesEachJobOnce() throws {
        let jobs = try Self.files(in: "test", endingWith: "-spec") + ["test/installer-selftest", "bin/check-disclosure"]
            + Self.otherClasses().map { "xctest/\($0)" }
        XCTAssertEqual(Self.slowOrder.filter { !jobs.contains($0) }, [], "no such job")
        XCTAssertEqual(Set(Self.slowOrder).count, Self.slowOrder.count, "a job listed twice")    }

    // MARK: - Helpers

    /// The opt-in quick check (`RKT_QUICK=1`, read here and nowhere else; a
    /// release never sets it). A spec that passed is recorded under
    /// `.build/rkt-quick/` against a hash of everything that could change its
    /// result: the spec's own file, every other file of the package but the
    /// other specs' (so `test/lib/`, `test/fixtures/`, `test/sample-app/`,
    /// `scripts/`, `bin/`, the forwarder, the installer, `releasekit.mk`, the
    /// sources and the docs) and the versions of bash, shellcheck, swift and crystal.
    /// A spec whose hash matches its record is skipped; a failing spec loses
    /// its record. Shellcheck and `bin/` jobs (the boundary) always run.
    /// Unset, none of this runs, and a run is the whole.
    private struct QuickCheck {
        let toRun: [String]
        let skipped: [String]
        let total: Int
        private let keys: [String: String]

        var line: String {
            "RKT_QUICK: skipped \(skipped.count) of \(total) specs that passed on unchanged inputs. "
                + "This is not a whole run; a release runs a plain `swift test`."
        }

        private static var folder: URL { packageRoot.appendingPathComponent(".build/rkt-quick") }

        private static func recordFile(_ job: String) -> URL {
            folder.appendingPathComponent(job.replacingOccurrences(of: "/", with: "_"))
        }

        /// Why a quick check must not stand in for this run, or nil. A release
        /// always runs every spec, so the quick check refuses when the release
        /// scripts' markers are in the environment (`RK_GATE_*`, which
        /// releasekit.mk exports to every gate; `RK_RELEASE_RUN`, which
        /// bin/release hands bin/package; `RK_INSTALL_TEST[_RUN]`, which
        /// bin/install-test and bin/package set) or when HEAD is tagged `vX.Y.Z`
        /// or is the README commit for a version not yet tagged. ReleaseKit's own
        /// `swift test` before that commit leaves no mark, so it stays a plain run.
        static func refusal() -> String? {
            func line(_ because: String) -> String {
                "RKT_QUICK: refused: this run is part of a release (\(because)), which always runs every spec; unset RKT_QUICK."
            }
            let environment = ProcessInfo.processInfo.environment
            let exact: Set<String> = ["RK_RELEASE_RUN", "RK_INSTALL_TEST", "RK_INSTALL_TEST_RUN"]
            for name in environment.keys.sorted() where exact.contains(name) || name.hasPrefix("RK_GATE_") {
                if environment[name]?.isEmpty == false { return line("\(name) is set") }
            }
            let root = packageRoot.path
            let semver = "^v[0-9]+\\.[0-9]+\\.[0-9]+$"
            let tags = version(of: ["git", "-C", root, "tag", "--points-at", "HEAD"])
            for tag in tags.split(separator: "\n") where tag.range(of: semver, options: .regularExpression) != nil {
                return line("HEAD is tagged \(tag)")
            }
            let subject = version(of: ["git", "-C", root, "log", "-1", "--format=%s"])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let bump = "docs(readme): point the installation example at "
            if subject.hasPrefix(bump) {
                let number = String(subject.dropFirst(bump.count))
                let tagged = version(of: ["git", "-C", root, "tag", "--list", "v\(number)"])
                if "v\(number)".range(of: semver, options: .regularExpression) != nil,
                   tagged.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return line("HEAD is the README commit for \(number), not yet tagged")
                }
            }
            return nil
        }

        /// Nil unless `RKT_QUICK=1`.
        static func begin(_ jobs: [String], among every: [String]) throws -> QuickCheck? {
            guard ProcessInfo.processInfo.environment["RKT_QUICK"] == "1" else { return nil }
            let shared = try sharedHash(excluding: Set(every.filter { $0.hasPrefix("test/") }))
            var keys: [String: String] = [:]
            var toRun: [String] = []
            var skipped: [String] = []
            for job in jobs {
                guard job.hasPrefix("test/") else { toRun.append(job); continue }
                var hasher = SHA256()
                hasher.update(data: Data("\(shared)\0\(job)\0".utf8))
                hasher.update(data: try Data(contentsOf: packageRoot.appendingPathComponent(job)))
                let key = hex(hasher.finalize())
                keys[job] = key
                let record = try? String(contentsOf: recordFile(job), encoding: .utf8)
                if record?.trimmingCharacters(in: .whitespacesAndNewlines) == key {
                    skipped.append(job)
                } else {
                    toRun.append(job)
                }
            }
            return QuickCheck(toRun: toRun, skipped: skipped, total: jobs.count, keys: keys)
        }

        /// A record only after a pass; a spec that ran and failed has none.
        func record(_ results: [(job: String, status: Int32)]) {
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            for (job, status) in results {
                guard let key = keys[job] else { continue }
                if status == 0 {
                    try? Data(key.utf8).write(to: Self.recordFile(job))
                } else {
                    try? FileManager.default.removeItem(at: Self.recordFile(job))
                }
            }
        }

        private static func hex(_ digest: SHA256.Digest) -> String {
            digest.map { String(format: "%02x", $0) }.joined()
        }

        /// The versions and every file of the package but the build folders and
        /// the script specs themselves, by path and content.
        private static func sharedHash(excluding specs: Set<String>) throws -> String {
            let fileManager = FileManager.default
            let root = packageRoot.path
            var hasher = SHA256()
            for tool in [["/bin/bash", "--version"], ["bash", "--version"],
                         ["shellcheck", "--version"], ["swift", "--version"], ["crystal", "--version"]] {
                hasher.update(data: Data("\(tool[0]): \(version(of: tool))\0".utf8))
            }
            let found = fileManager.enumerator(atPath: root)
            var paths: [String] = []
            while let path = found?.nextObject() as? String {
                if [".build", ".git", ".swiftpm"].contains(path) { found?.skipDescendants(); continue }
                if specs.contains(path) { continue }
                let type = try? fileManager.attributesOfItem(atPath: "\(root)/\(path)")[.type] as? FileAttributeType
                if type != .typeDirectory { paths.append(path) }
            }
            for path in paths.sorted() {
                let full = "\(root)/\(path)"
                let content = (try? Data(contentsOf: URL(fileURLWithPath: full)))
                    ?? Data(((try? fileManager.destinationOfSymbolicLink(atPath: full)) ?? "?").utf8)
                hasher.update(data: Data("\(path)\0\(content.count)\0".utf8))
                hasher.update(data: content)
            }
            return hex(hasher.finalize())
        }

        private static func version(of command: [String]) -> String {
            let process = TestGuard.process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = command
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.standardInput = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return "absent" }
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return process.terminationStatus == 0 ? text : "absent"
        }
    }

    /// What the pool's `shellcheck` jobs found, when it ran them.
    private static var shellchecked: ShellcheckRun?

    struct ShellcheckRun {
        var status: Int32
        var output: String
        var count: Int
    }

    /// The scripts one `shellcheck` is given.
    private static let shellcheckBatch = 6

    private static func runShellcheck() throws -> ShellcheckRun {
        let scripts = try shellScripts()
        let run = try runSideBySide(["shellcheck", "-x"], on: scripts, batch: shellcheckBatch)
        return ShellcheckRun(status: run.status, output: run.output, count: scripts.count)
    }

    static func shellcheckBatches() throws -> [[String]] {
        let scripts = try shellScripts()
        return stride(from: 0, to: scripts.count, by: shellcheckBatch).map {
            Array(scripts[$0..<min($0 + shellcheckBatch, scripts.count)])
        }
    }

    /// The pool's batches as one run: 127, shellcheck missing, before any other
    /// failure.
    static func shellcheckRun(of jobs: [(status: Int32, output: String)], count: Int) -> ShellcheckRun {
        let failed = jobs.filter { $0.status != 0 }
        let status = failed.contains { $0.status == 127 } ? 127 : failed.first?.status ?? 0
        return ShellcheckRun(status: status, output: failed.map(\.output).joined(), count: count)
    }

    static func shellScripts() throws -> [String] {
        // scripts/ holds a data file (.txt) and a Crystal one (.cr) beside the scripts: no shell.
        let noShell = { (path: String) in path.hasSuffix(".txt") || path.hasSuffix(".cr") }
        var scripts = try files(in: "scripts").filter { !noShell($0) } + files(in: "bin")
            + files(in: "test", endingWith: "-spec") + files(in: "test/lib") + [
            "test/installer", "test/installer-selftest", "test/forwarder",
            "test/sample-app/install.app.sh", "test/sample-app/bin/package",
            "test/sample-app/bin/release", "test/sample-app/bin/lib/app.sh",
            "test/sample-app/scripts/check-disclosure.app.sh",
        ]
        scripts += try files(in: ".githooks")
        return scripts
    }

    /// Every other XCTest class with a test, of this bundle and of ReleaseToolsTests' beside it, by the name
    /// `-XCTest` takes.
    static func otherClasses() -> [String] {
        // The other is loaded for its classes' names alone: each runs in an xctest of its own.
        _ = Bundle(url: Bundle(for: ScriptsTests.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("ReleaseToolsTests.xctest"))?.load()
        let one: [AnyClass?] = [ScriptsTests.self, NSClassFromString("ReleaseToolsTests.ToolsTestCase")]
        // One image between them, where SwiftPM builds a single bundle.
        let images = Set(one.compactMap { $0.flatMap(class_getImageName).map { String(cString: $0) } })
        return images.flatMap { image -> [String] in
            var count: UInt32 = 0
            guard let names = objc_copyClassNamesForImage(image, &count) else { return [] }
            defer { free(names) }
            return (0..<Int(count))
                .compactMap { NSClassFromString(String(cString: names[$0])) as? XCTestCase.Type }
                .filter { $0 != ScriptsTests.self && XCTestSuite(forTestCaseClass: $0).testCaseCount > 0 }
                .map { NSStringFromClass($0) }
        }.sorted()
    }

    private static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private static var jobCount: String { String(ProcessInfo.processInfo.activeProcessorCount) }

    /// What one spec runs at once (`RKT_PART_JOBS`, which the specs read) and how
    /// many specs do (`RKT_SPEC_JOBS`). MEASURED (one 16-core host, 69 spec jobs,
    /// two pairs of runs): 16 specs at once took 35% and 38% less than 8.
    private static var partJobs: Int {
        positive("RKT_PART_JOBS") ?? max(2, ProcessInfo.processInfo.activeProcessorCount / 8)
    }
    private static var specJobs: Int {
        positive("RKT_SPEC_JOBS") ?? ProcessInfo.processInfo.activeProcessorCount
    }

    private static func positive(_ name: String) -> Int? {
        ProcessInfo.processInfo.environment[name].flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
    }

    /// The jobs that took 25 s or more in a whole run, in the order they start,
    /// the longest first; the rest follow by name. A job started last is one
    /// the whole waits on alone.
    private static let slowOrder = [
        "xctest/ReleaseToolsTests.PackageRunTests", "xctest/ReleaseToolsTests.RunTests",
        "xctest/ReleaseToolsTests.WholeAppTests", "xctest/ReleaseToolsTests.XcodeAppTests",
        "xctest/ReleaseToolsTests.LimitTests", "xctest/ReleaseToolsTests.ReleaseRunTests",
        "xctest/ReleaseToolsTests.KeyAskingTests", "xctest/ReleaseToolsTests.FullCheckTests",
        "xctest/ReleaseToolsTests.VendorTests", "xctest/ReleaseToolsTests.SigningRunTests",
        "xctest/ReleaseToolsTests.SpecSplitTests", "xctest/ReleaseToolsTests.GateMakeTests",
        "xctest/ReleaseToolsTests.CanaryTests", "xctest/ReleaseToolsTests.KeeperTests",
        "test/forwarder-swift-spec", "test/spec-times-crystal-spec",
        "test/saved-env-spec", "test/installer-selftest",
        "test/compat-release-spec",
        "test/forwarder-crystal-spec",
        "test/make-file-spec",
        "test/install-core-stopped-spec",
        "test/install-core-repair-spec",
        "test/compat-install-spec",
        "test/in-shell-spec",
        "test/forwarder-fails-spec",
        "test/install-core-keeps-spec",
        "test/install-core-harness-spec",
        "test/install-core-paths-spec", "test/install-core-record-spec",
        "test/update-forward-spec", "test/install-core-reads-spec",
        "test/forwarder-compiled-spec", "test/install-core-closing-spec",
        "test/forwarder-bash-spec", "test/in-fork-spec",
        "test/check-tooling-spec", "test/spec-environment-spec",
        "test/doctor-json-spec",
        "test/clean-env-spec",
    ]

    /// The longest first.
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
    private static func runSideBySide(_ command: [String], on arguments: [String],
                                      batch: Int) throws -> (status: Int32, output: String) {
        let log = FileManager.default.temporaryDirectory
            .appendingPathComponent("release-kit-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: log) }
        let handle = try FileHandle(forWritingTo: log)
        let status = try xargs(["-P", jobCount, "-n", String(batch), "/usr/bin/env"] + command,
                               input: arguments, output: handle)
        try handle.close()
        return (status, (try? String(contentsOf: log, encoding: .utf8)) ?? "")
    }

    /// Runs each script alone, side by side, from the package root, each with
    /// a log of its own; how it ended and for how long. Started through xargs
    /// and never a bare `&`, which leaves a job ignoring SIGINT, so a spec's
    /// signal cases would fail every time. Beside the
    /// scripts, each of `classes` is a job `xctest/NAME` and each batch of
    /// `shellcheck` a job `shellcheck/N`.
    static func runEachSideBySide(_ scripts: [String], classes: [String] = [], shellcheck batches: [[String]] = []) throws -> [(job: String, status: Int32, seconds: Int, output: String)] {
        let jobs = scripts + classes.map { "xctest/\($0)" } + batches.indices.map { "shellcheck/\($0 + 1)" }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("release-kit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (index, batch) in batches.enumerated() {
            try Data((batch.joined(separator: "\n") + "\n").utf8)
                .write(to: folder.appendingPathComponent("shellcheck_\(index + 1).list"))
        }
        let script = #"""
        log="$1/$(printf %s "$2" | tr / _)"
        # bin/two-stage's file of what each test took (bin/kit-check), so its
        # "full check:" lines name the slowest jobs, a stopped run's too.
        events="${RK_TESTS_FILE-}"
        unset RK_TESTS_FILE
        [ -z "$events" ] || printf 'started\t%s\t%s\n' "$(date +%s)" "$2" >>"$events"
        case "$2" in
        xctest/*)
          # The class's module names its bundle, beside this one where it has one of its own.
          name="${2#xctest/}"
          bundle="${4%/*}/${name%%.*}.xctest"
          [ -d "$bundle" ] || bundle="$4"
          "$3" -XCTest "$name" "$bundle" ;;
        shellcheck/*)
          files=()
          while IFS= read -r file; do files+=("$file"); done <"$log.list"
          shellcheck -x "${files[@]}" ;;
        # No test but a check of this tree itself: its list is the account's, whose home no job has,
        # and it sources no helpers.sh, which names the rest their store of programs.
        bin/check-disclosure)
          RK_SANDBOX=1 RK_PROGRAM_STORE="${RKT_PROGRAM_STORE:-$PWD/.build/programs}" \
            RELEASEKIT_PRIVATE_LIST="${RELEASEKIT_PRIVATE_LIST:-$5}" "$2" ;;
        *) "$2" ;;
        esac >"$log.log" 2>&1 </dev/null
        status=$?
        result=passed
        [ "$status" = 0 ] || result=failed
        [ -z "$events" ] || printf '%s\t%s\t%s\n' "$result" "$SECONDS" "$2" >>"$events"
        echo "$status $SECONDS" >"$log.status"
        """#
        // No job's git reads a system config, which names the keychain's helper: the
        // specs set this themselves too (helpers.sh), and a check that isn't one doesn't.
        var environment = ["RKT_PART_JOBS": String(partJobs), "GIT_CONFIG_NOSYSTEM": "1"]
        // Xcode's own git, linked once (rkt_git_link, which says why), in a folder
        // just ahead of /usr/bin, so every spec and script it starts finds it there.
        let git = folder.appendingPathComponent("xcode-git").path
        if let found = bash(#". test/lib/helpers.sh && mkdir "$1" && rkt_git_link "$1" && printf %s "$RKT_XCODE_GIT""#, git), !found.isEmpty {
            environment["RKT_XCODE_GIT"] = found
            var path = TestGuard.path.split(separator: ":").map(String.init)
            path.insert(git, at: path.firstIndex(of: "/usr/bin") ?? path.endIndex)
            environment["PATH"] = path.joined(separator: ":")
        }
        if !scripts.isEmpty {
            environment.merge(sharedByEverySpec(in: folder)) { _, made in made }
        }
        print("ScriptsTests: \(jobs.count) jobs, at most \(specJobs) at once (RKT_SPEC_JOBS), each spec at most \(partJobs) parts at once (RKT_PART_JOBS)")
        // The runner that loaded this bundle loads a class's bundle again for each.
        _ = try xargs(["-P", String(specJobs), "-I{}", "/bin/bash", "-c", script, "_", folder.path, "{}",
                       CommandLine.arguments[0], Bundle(for: ScriptsTests.self).bundlePath,
                       "\(NSHomeDirectoryForUser(NSUserName()) ?? "")/.config/releasekit/private-names.txt"],
                      input: slowestFirst(jobs), output: FileHandle.nullDevice,
                      environment: environment)
        return jobs.map { job in
            let base = folder.appendingPathComponent(job.replacingOccurrences(of: "/", with: "_")).path
            let ended = ((try? String(contentsOfFile: base + ".status", encoding: .utf8)) ?? "")
                .split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
            let output = String(decoding: (try? Data(contentsOf: URL(fileURLWithPath: base + ".log"))) ?? Data(), as: UTF8.self)
            guard ended.count == 2 else { return (job, -1, 0, output + "\n(it never ended)") }
            // MEASURED (bash 3.2): with an EXIT trap, a script that dies on an unset
            // variable or a syntax error ends 0, so a spec's 0 counts only beside its count.
            if ended[0] == 0, job.hasSuffix("-spec"), let name = job.split(separator: "/").last,
               output.range(of: "(?m)^\(name): [0-9]+ passed, 0 failed", options: .regularExpression) == nil {
                return (job, -1, ended[1], output + "\n(it ended 0 without its count of passed and failed)")
            }
            // MEASURED (Xcode 27.3): asked for a class with no test, xctest ends 0.
            if ended[0] == 0, job.hasPrefix("xctest/") {
                let name = NSRegularExpression.escapedPattern(for: String(job.dropFirst("xctest/".count)))
                if output.range(of: "(?m)^Test Case '-\\[\(name) [^\\]]*\\]' passed", options: .regularExpression) == nil {
                    return (job, -1, ended[1], output + "\n(the class ran no test)")
                }
            }
            return (job, Int32(ended[0]), ended[1], output)
        }
    }

    /// What every spec would otherwise make again: the stand-in tools once, in
    /// a folder of the run's (removed with it) that each spec's rkt_fakes
    /// hard-links from, the snapshot key, worked out by the specs' own
    /// function, the store of sample builds the specs clone, and a store of
    /// ReleaseKit's own program, the one this very build made, under the name
    /// its sources come to: no script of the run builds it again, in the tests'
    /// time. Left out, each spec makes its own, the program in .build (helpers.sh).
    static func sharedByEverySpec(in folder: URL) -> [String: String] {
        var shared: [String: String] = [:]
        let fakes = folder.appendingPathComponent("shared-fakes").path
        let programs = folder.appendingPathComponent("programs").path
        let built = Bundle(for: ScriptsTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("releasekit").path
        // None needs another's answer, so the four are asked side by side.
        let asks: [() -> String?] = [
            { bash(#". test/lib/helpers.sh && rkt_write_fakes "$1""#, fakes) },
            { bash(#". test/lib/helpers.sh && rkt_snapshot_key && printf %s "$RKT_SNAPSHOT_KEY""#) },
            { bash(#". test/lib/prebuilt-setup.sh && printf %s "$RKT_SDK_ID""#) },
            { bash(#"set -e; . scripts/program.sh; key="$(rk_program_key "$PWD")"; [ -x "$2" ]; mkdir -p -m 700 "$1/$key"; ln -s "$2" "$1/$key/releasekit""#, programs, built) },
        ]
        var answers = [String?](repeating: nil, count: asks.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: asks.count) { index in
            let answer = asks[index]()
            lock.lock()
            answers[index] = answer
            lock.unlock()
        }
        if answers[0] != nil { shared["RKT_SHARED_FAKES"] = fakes }
        if let key = answers[1], !key.isEmpty { shared["RKT_SNAPSHOT_KEY"] = key }
        // One store of cloned sample builds for the run, in the same folder
        // (mode 700), and the SDK and compiler id its keys hold, worked out
        // once by prebuilt-setup.sh's own function.
        let prebuilt = folder.appendingPathComponent("shared-prebuilt").path
        if (try? FileManager.default.createDirectory(
            atPath: prebuilt, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])) != nil {
            shared["RKT_PREBUILT_SHARED"] = prebuilt
        }
        if let id = answers[2], !id.isEmpty { shared["RKT_SDK_ID"] = id }
        if answers[3] != nil { shared["RKT_PROGRAM_STORE"] = programs }
        return shared
    }

    /// What bash prints running `script` from the package root with `arguments`
    /// as $1…, or nil when it fails.
    private static func bash(_ script: String, _ arguments: String...) -> String? {
        let process = TestGuard.process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", script, "_"] + arguments
        process.currentDirectoryURL = packageRoot
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return process.terminationStatus == 0 ? text : nil
    }

    /// xargs from the package root, one argument a line on its input.
    private static func xargs(_ arguments: [String], input: [String], output: FileHandle,
                              environment: [String: String] = [:]) throws -> Int32 {
        let process = TestGuard.process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xargs")
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        process.currentDirectoryURL = packageRoot
        let pipe = Pipe()
        process.standardInput = pipe
        process.standardOutput = output
        process.standardError = output
        try process.run()
        pipe.fileHandleForWriting.write(Data((input.joined(separator: "\n") + "\n").utf8))
        try pipe.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus
    }
}

/// The pool's own parts that start programs or read the bundle, run beside the
/// specs like any other class, so they add nothing outside the pool.
final class ScriptsPoolTests: BesideThePoolTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("release-kit-pool-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    func testEveryClassThePoolRunsIsSkippedBesideIt() {
        let classes = ScriptsTests.otherClasses()
        XCTAssertTrue(classes.contains("ReleaseUpdateTests.UpdaterTests"), "\(classes)")
        XCTAssertTrue(classes.contains("ReleaseToolsTests.LockTests"), "\(classes)")
        XCTAssertFalse(classes.contains("ReleaseToolsTests.KitTestCase"), "it has no test of its own")
        // The other bundle's classes leave themselves to the pool by their base.
        let base: AnyClass? = NSClassFromString("ReleaseToolsTests.ToolsTestCase")
        XCTAssertEqual(classes.filter { name in
            guard let found = NSClassFromString(name) else { return true }
            if found is BesideThePoolTestCase.Type { return false }
            return !sequence(first: found, next: { class_getSuperclass($0) }).contains { $0 == base }
        }, [], "would run twice: not a BesideThePoolTestCase or a ToolsTestCase")
    }

    func testOnlyARunAskedForEveryTestIsTakenForOne() {
        let test = "ReleaseUpdateTests.ScriptsTests/testShellcheckPassesEveryScript"
        XCTAssertTrue(AskedFor.includes(test, in: nil))
        XCTAssertTrue(AskedFor.includes(test, in: ["ReleaseUpdateTests.ScriptsTests"]))
        XCTAssertTrue(AskedFor.includes(test, in: ["ReleaseUpdateTests.UpdaterTests", test]))
        XCTAssertFalse(AskedFor.includes(test, in: ["ReleaseUpdateTests.ScriptsTests/testEveryScriptSpecAndCheckRunsSideBySide"]))
        XCTAssertFalse(AskedFor.everything, "this class is skipped in a run of all tests, so it was named")
    }

    func testAClassThatRunsNoTestFailsByItsName() throws {
        let results = try ScriptsTests.runEachSideBySide(
            [], classes: ["ReleaseUpdateTests.NoSuchTests", "ReleaseUpdateTests.UpdateArgumentsTests"])
        XCTAssertEqual(results.map(\.job),
                       ["xctest/ReleaseUpdateTests.NoSuchTests", "xctest/ReleaseUpdateTests.UpdateArgumentsTests"])
        XCTAssertEqual(results.map { $0.status == 0 }, [false, true], results.map(\.output).joined())
        XCTAssertTrue(results.first?.output.hasSuffix("(the class ran no test)") == true, results.first?.output ?? "")
    }

    func testTheSetUpHandsEachSpecWhatItWouldMakeItself() {
        let shared = ScriptsTests.sharedByEverySpec(in: folder)
        XCTAssertEqual(shared.keys.sorted(),
                       ["RKT_PREBUILT_SHARED", "RKT_PROGRAM_STORE", "RKT_SDK_ID", "RKT_SHARED_FAKES", "RKT_SNAPSHOT_KEY"])
        // The program a script finds there is this build's, with nothing built.
        let found = TestGuard.process(), said = Pipe()
        found.executableURL = URL(fileURLWithPath: "/bin/bash")
        found.arguments = ["-c", #". test/lib/helpers.sh && . scripts/program.sh && rk_program "" "$PWD" && printf %s "$rk_program_at" && "$rk_program_at" vendor-check paths"#]
        found.currentDirectoryURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        found.environment = ProcessInfo.processInfo.environment.merging(shared) { $1 }
        (found.standardOutput, found.standardError) = (said, said)
        XCTAssertNoThrow(try found.run())
        let words = String(decoding: said.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        found.waitUntilExit()
        XCTAssertTrue(words.hasPrefix(shared["RKT_PROGRAM_STORE"] ?? "-") && words.contains("/releasekitscripts\n"), words)
        XCTAssertNotNil(shared["RKT_SNAPSHOT_KEY"]?.range(of: "^[0-9a-f]{24}$", options: .regularExpression))
        for tool in ["gh", "op", "security", "codesign"] {
            let stand = "\(shared["RKT_SHARED_FAKES"] ?? "")/\(tool)"
            XCTAssertTrue(FileManager.default.fileExists(atPath: stand), "no stand-in \(tool)")
        }
    }

    func testTheShellcheckBatchesHoldEveryScriptOnce() throws {
        let batches = try ScriptsTests.shellcheckBatches()
        XCTAssertEqual(batches.flatMap { $0 }, try ScriptsTests.shellScripts())
        XCTAssertEqual(batches.filter { $0.isEmpty || $0.count > 6 }, [])
    }

    func testABatchShellcheckRefusesComesBackWithItsWords() throws {
        let bad = folder.appendingPathComponent("unquoted.sh")
        try Data("#!/bin/bash\necho $1\n".utf8).write(to: bad)
        let results = try ScriptsTests.runEachSideBySide([], shellcheck: [[bad.path]])
        XCTAssertEqual(results.map(\.job), ["shellcheck/1"])
        let run = ScriptsTests.shellcheckRun(of: [(0, "")] + results.map { ($0.status, $0.output) }, count: 2)
        XCTAssertNotEqual(run.status, 0)
        XCTAssertTrue(run.output.contains("SC2086"), run.output)
        XCTAssertEqual(ScriptsTests.shellcheckRun(of: [(1, "a"), (127, "b")], count: 2).status, 127)
    }
}
