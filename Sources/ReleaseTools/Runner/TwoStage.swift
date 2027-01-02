import Darwin
import Foundation

/// A project's whole check in two stages (README.md, "Builds, then tests on a clock"): every build side by
/// side, then every test side by side under the limit, and the one printer of the "full check:" lines.
///
///   two-stage [--limit S] [--with "PROGRAM ARG"] [--counted "NAME..."] [--passed "PROGRAM ARG..."]
///             [--not-run "NAME|WHY"]... --builds "NAME..." --tests "NAME..."
struct TwoStage {
    struct Asked: Equatable {
        var limit = 300
        var with = ["make", "--no-print-directory"]
        var counted: [String] = []
        var passed: [String] = []
        var left: [String] = []
        var builds: [String] = []
        var tests: [String] = []
    }

    static let usage = "usage: two-stage [--limit S] [--with \"PROGRAM ARG\"] [--counted \"NAME...\"] [--passed \"PROGRAM ARG...\"] [--not-run \"NAME|WHY\"]... --builds \"NAME...\" --tests \"NAME...\""

    /// Why NAME can't name a job, or nil.
    static func refused(_ name: String) -> String? {
        name.isEmpty || name.contains("/") || name == "." || name == ".." || name.hasPrefix("-") || name.contains("=") || name.contains(where: \.isWhitespace)
            ? "\"\(name)\" can't name a job" : nil
    }

    /// What was asked, or what to say of it: a usage as it is, anything else after "two-stage: ".
    static func read(_ words: [String]) -> Swift.Result<Asked, Refusal> {
        var asked = Asked(), builds = false, tests = false, at = 0
        func no(_ why: String) -> Swift.Result<Asked, Refusal> { .failure(Refusal("two-stage: \(why)")) }
        while at < words.count {
            guard at + 1 < words.count else { return .failure(Refusal(usage)) }
            let value = words[at + 1]
            let split = value.split { $0 == " " || $0 == "\t" || $0 == "\n" }.map(String.init)
            switch words[at] {
            case "--limit":
                guard !value.isEmpty, value.allSatisfy({ $0.isASCII && $0.isNumber }), value.first != "0" else {
                    return no("a limit is a whole number of seconds above 0, not \"\(value)\"")
                }
                guard let seconds = Int(value), seconds <= 300 else { return no("--limit is 300 s at most, not \(value)") }
                asked.limit = seconds
            case "--with": asked.with = split
            case "--counted": asked.counted += split
            case "--passed": asked.passed = split
            case "--not-run":
                if value.contains("\n") { return .failure(Refusal(usage)) }
                guard value.range(of: ".\\|.", options: .regularExpression) != nil else { return no("--not-run takes a name and why, as \"NAME|WHY\", not \"\(value)\"") }
                asked.left.append(value)
            case "--builds": (asked.builds, builds) = (split, true)
            case "--tests": (asked.tests, tests) = (split, true)
            default: return .failure(Refusal(usage))
            }
            at += 2
        }
        guard builds, tests else { return .failure(Refusal(usage)) }
        var seen: Set<String> = []
        for name in asked.builds + asked.tests {
            if let why = refused(name) { return no(why) }
            if !seen.insert(name).inserted { return no("\(name) is named twice; each job runs once") }
        }
        // Whatever --not-run holds: a project that names neither has no check.
        if seen.isEmpty { return no("nothing to run: name a build or a test") }
        if asked.with.isEmpty { return .failure(Refusal(usage)) }
        return .success(asked)
    }

    /// Each job's command, and where it says what its tests came to.
    static func job(_ name: String, with: [String], logs: String) -> SideBySide.Job {
        .init(name: name, command: with + [name], environment: ["RK_TESTS_FILE": "\(logs)/\(name).tests", "RK_JUNIT_DIR": "\(logs)/\(name).junit"])
    }

    var asked: Asked
    var world: World
    var program = Limit.program
    var say: (String) -> Void = { put($0 + "\n", to: 1) }
    var warn: (String) -> Void = { put($0 + "\n", to: 2) }

    private var folder: String { world.folder }

    private static func load() -> String {
        var loads = [0.0]
        return getloadavg(&loads, 1) == 1 ? String(format: "%.0f", loads[0]) : "?"
    }
    private static func now() -> Int { Int(time(nil)) }

    private func runner(_ logs: String, _ environment: [String: String]) -> SideBySide {
        var run = SideBySide(logs: logs)
        (run.environment, run.folder) = (environment, folder)
        let grace = SideBySide.grace(environment["RK_SIDE_BY_SIDE_GRACE"])
        run.grace = grace.seconds
        if let said = grace.said { say(said) }
        return run
    }

    /// The tests' side of the run, as the limit runs it: the jobs side by side. `LOGS COUNT RUNNER... NAME...`
    func jobs(_ words: [String]) -> Int32 {
        guard words.count > 1, let count = Int(words[1]), count > 0, words.count > 2 + count else { return 2 }
        let logs = words[0], with = Array(words[2..<2 + count]), names = Array(words[(2 + count)...])
        var environment = world.environment
        // MEASURED (Swift 6.4.4): without it `swift test` writes nothing to a file until it ends, so a stop
        // can't name the test that was running.
        if environment["NSUnbufferedIO"] == nil { environment["NSUnbufferedIO"] = "YES" }
        let result = runner(logs, environment).run(names.map { Self.job($0, with: with, logs: logs) })
        if let signal = result.interrupted { return end(by: signal) }
        // Written only once the runner has answered for every job, never in a stop: a job that ends with 0 as
        // it is told to stop has a status of 0 beside its log too.
        if result.status <= 1 {
            let answered = names.filter { !result.failed.contains($0) && !result.stopped.contains($0) }
            try? answered.map { $0 + "\n" }.joined().write(toFile: "\(logs)/answered", atomically: false, encoding: .utf8)
        }
        return result.status
    }

    private func lines(_ path: String) -> [String] {
        ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func run() -> Int32 {
        let with = asked.with[0]
        let there = with.contains("/") ? access(world.path(with), X_OK) == 0 : Programs.find(with, path: world.environment["PATH"] ?? "/usr/bin:/bin") != nil
        guard there else {
            warn("two-stage: \"\(asked.with.joined(separator: " "))\" can't run a job: \(with) isn't a command here")
            return 2
        }
        var environment = world.environment
        // -i or -k on the make that ran this would reach each job's make, and pass a failing test.
        (environment["MAKEFLAGS"], environment["MFLAGS"]) = (nil, nil)
        // New for each run, so no earlier run's results are ever read.
        var template = Array("\(world.setting("TMPDIR") ?? "/tmp")/releasekit-two-stage.XXXXXX".utf8CString)
        guard let made = mkdtemp(&template) else {
            warn("two-stage: a folder for the logs couldn't be made: \(String(cString: strerror(errno)))")
            return 2
        }
        let logs = String(cString: made)
        environment["RK_CHECK_RUN"] = URL(fileURLWithPath: logs).lastPathComponent
        var results: [String] = [], tests = asked.tests, passed: [String] = [], failedBuilds: [String] = []
        var bad = false, over = false, killed = false, sent: Int32?
        var compiled = 0, took = 0
        let loadBegan = Self.load()
        var loadTested: String?

        if !asked.builds.isEmpty {
            say("==> Building, side by side: \(asked.builds.joined(separator: " "))")
            let began = Self.now()
            var building = environment
            building["RK_MORE_TESTS"] = "\(logs)/more-tests"
            var builds = runner(logs, building)
            // The tests have the limit for that.
            builds.program = program
            let result = builds.run(asked.builds.map { Self.job($0, with: asked.with, logs: logs) })
            if let signal = result.interrupted { return end(by: signal) }
            if result.status > 1 { return result.status }
            compiled = Self.now() - began
            if result.status != 0 { (failedBuilds, bad) = (result.failed, true) }
            else {
                // A build may name more tests, a line each in the file RK_MORE_TESTS names.
                for name in lines("\(logs)/more-tests") {
                    if let why = Self.refused(name) {
                        warn("two-stage: \(why)")
                        return 2
                    }
                    if !asked.builds.contains(name), !tests.contains(name) { tests.append(name) }
                }
            }
        }

        if failedBuilds.isEmpty, !tests.isEmpty {
            say("==> Testing, side by side: \(tests.joined(separator: " "))")
            // For the tests alone: a file bash loads at every start can put real programs ahead of a test's
            // stand-ins.
            var testing = environment
            testing["BASH_ENV"] = nil
            let running = "\(logs)/tests.running"
            var began = Self.now(), stop: Int?, status: Int32 = 2
            let events = Events()
            events.listen([SIGINT, SIGTERM, SIGHUP])
            signal(SIGPIPE, SIG_IGN)
            let words = [program, "test-limit", "--limit", "\(asked.limit)", "--running", running, "--", program, "two-stage-jobs", logs, "\(asked.with.count)"]
                + asked.with + tests
            // In a group of its own, so that a Ctrl-C reaches this one, which hands it on.
            switch Spawn.start(words, environment: testing, in: folder, place: .group) {
            case .failure(let failure):
                warn("two-stage: the tests couldn't be started: \(failure.words)")
            case .success(let pid):
                events.watch(process: pid)
                while true {
                    if let ended = Spawn.ended(pid) { status = ended; break }
                    for signal in events.wait(0.2).signals {
                        sent = signal
                        // A child not yet waited for, so the number is its own.
                        if Signals.number(Int(pid)) { kill(pid, signal) }
                    }
                }
            }
            took = Self.now() - began
            loadTested = Self.load()
            var info = stat()
            let written = stat(running, &info) == 0 ? Int(info.st_mtimespec.tv_sec) : nil
            // --running is written as the run is stopped, before the limit cleans up.
            if sent != nil {
                stop = written ?? began + took
            } else if status == 124, let written {
                // A command can exit 124 of its own: with that file, it is the limit. Whose clock starts
                // after this one, by as long as it takes to.
                (over, took, stop, began) = (true, asked.limit, written, written - asked.limit)
            }
            if status != 0 { bad = true }
            if status > 128 { killed = true }
            let answered = lines("\(logs)/answered")
            var here = folder + "/"
            if let real = realpath(folder, nil) {
                here = String(cString: real) + "/"
                free(real)
            }
            for name in tests {
                var read = TestResults.read(logs, name, began: began, stop: stop, folders: [here, folder + "/"]) ?? []
                if read.isEmpty {
                    warn("two-stage: what \(name)'s tests came to couldn't be read, so it counts as failed")
                    read = ["F\t\(name)"]
                }
                results += read
                if !read.contains(where: { $0.hasPrefix("F\t") || $0.hasPrefix("S\t") }), answered.contains(name) { passed.append(name) }
            }
        }

        // A run cut short never got to show them, and fails as it is.
        if failedBuilds.isEmpty, !asked.counted.isEmpty, !over, !killed, sent == nil {
            if !TestResults.mustShow(logs, asked.counted, jobs: tests, results: &results, warn: warn) { passed = [] }
        }
        if results.contains(where: { $0.hasPrefix("F\t") || $0.hasPrefix("S\t") }) { bad = true }
        var ending = asked.left.isEmpty ? "PASSED" : "PASSED IN PART"
        if bad { ending = "FAILED" }
        if over { ending = "STOPPED at the limit: make the slowest tests faster, don't just run it again" }
        // Nothing is told after a stop at the limit, not even of a job that had finished: run twice, each run
        // would vouch for a half, and the whole be over its 300 s.
        var told: [String] = []
        if !asked.passed.isEmpty, failedBuilds.isEmpty, !over, !killed, sent == nil {
            let file = "\(logs)/passed"
            try? (asked.builds + passed).map { $0 + "\n" }.joined().write(toFile: file, atomically: false, encoding: .utf8)
            let word = asked.passed[0]
            let program = word.contains("/") ? word : Programs.find(word, path: environment["PATH"] ?? "/usr/bin:/bin")
            let answer = program.flatMap { Programs.run($0, asked.passed.dropFirst() + [file], environment: environment, in: folder, said: .own) }
            told = answer.map { RawText.decode($0.out).split(separator: "\n").map(String.init) } ?? []
            if answer?.status != 0 {
                ending = "FAILED"
                if told.isEmpty { told = ["nothing was done with the jobs that passed: \(word) failed"] }
            }
        }
        let good = ending.hasPrefix("PASSED")
        if !(good && sent == nil) { say("==> Logs kept: \(logs)") }
        say("full check: compile time \(compiled) s, \(asked.builds.count) builds")
        say("full check: running time \(took) s, limit \(asked.limit) s, load \(loadBegan) to \(loadTested ?? Self.load())")
        TestResults.summary(results).forEach(say)
        failedBuilds.forEach { say("full check: failed build \($0)") }
        for left in asked.left {
            let bar = left.firstIndex(of: "|")!
            say("full check: not run \(left[..<bar]), \(left[left.index(after: bar)...])")
        }
        told.forEach { say("full check: \($0)") }
        if let sent { return end(by: sent) }
        say("full check: \(ending)")
        guard good else { return 1 }
        try? FileManager.default.removeItem(atPath: logs)
        return 0
    }
}
