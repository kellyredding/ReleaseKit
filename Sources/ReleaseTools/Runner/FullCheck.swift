import Darwin
import Foundation

/// `bin/full-check`: an app's whole check, or one gate of it (README.md, "Every check at once"): the jobs of
/// each gate, and the install test, through two-stage.
///
///   full-check --install [--gate GATE --builds "TARGET..." --tests "TARGET..." --counted "NAME..."]...
///   full-check --only GATE [--gate ...]...
///
/// The first runs every gate given, and the install test: its archive made with the builds, then installed
/// with the tests, beside the package's own checks. Where a whole run passed on this clean tree before, it
/// leaves out each gate a full check recorded there. Where none has, it runs them all again, saying so, or an
/// app over its 300 s would pass in two halves, each on a clock of its own. The second runs GATE alone,
/// whatever its record says. A target two gates name runs once.
///
/// A gate whose every job passed is recorded. That a whole run ended well is make's to record, on the line
/// after this one's (releasekit.mk), and that record goes as the next run begins.
struct FullCheck {
    struct Gate: Equatable {
        var name: String
        var builds: [String] = [], tests: [String] = [], counted: [String] = []
    }
    struct Asked: Equatable {
        var install = false
        var only: String?
        var gates: [Gate] = []
    }

    static let usage = "usage: full-check --install | --only GATE, then for each gate: --gate GATE --builds \"TARGET...\" --tests \"TARGET...\" [--counted \"NAME...\"]"

    /// What was asked, or what to say of it.
    static func read(_ words: [String]) -> Swift.Result<Asked, Refusal> {
        var asked = Asked(), words = words[...]
        let usage = Swift.Result<Asked, Refusal>.failure(Refusal(Self.usage))
        switch words.first {
        case "--install": asked.install = true; words = words.dropFirst()
        case "--only":
            guard words.count > 1, !words[words.startIndex + 1].isEmpty else { return usage }
            asked.only = words[words.startIndex + 1]
            words = words.dropFirst(2)
        default: return usage
        }
        while !words.isEmpty {
            guard words.count > 1 else { return usage }
            let option = words[words.startIndex], value = words[words.startIndex + 1]
            if option != "--gate", asked.gates.isEmpty { return usage }
            let split = value.split { $0 == " " || $0 == "\t" || $0 == "\n" }.map(String.init)
            switch option {
            case "--gate": asked.gates.append(Gate(name: value))
            case "--builds": asked.gates[asked.gates.count - 1].builds = split
            case "--tests": asked.gates[asked.gates.count - 1].tests = split
            case "--counted": asked.gates[asked.gates.count - 1].counted = split
            default: return usage
            }
            for word in split {
                if !GateRecord.isName(word) { return .failure(Refusal("full-check: \"\(word)\" can't name a make target")) }
                if option != "--counted", word == "install-test" || word == "install-test-archive" {
                    return .failure(Refusal("full-check: \(word) is ReleaseKit's, which every full check runs: take it out of \(asked.gates.last!.name)'s lists"))
                }
            }
            words = words.dropFirst(2)
        }
        return .success(asked)
    }

    /// Since when a record may be trusted. Nil for a word that is no whole number of seconds, never read as 0,
    /// which trusts every record.
    static func since(_ set: String?) -> Int? {
        guard let set else { return 0 }
        return (1...12).contains(set.count) && set.allSatisfy({ $0.isASCII && $0.isNumber }) ? Int(set) : nil
    }

    struct Plan: Equatable {
        var builds: [String] = [], tests: [String] = [], counted: [String] = []
        /// The gates that run.
        var runs: [String] = []
        /// "GATE:TARGET,..." for each, as --record takes it.
        var record: [String] = []
        /// "NAME|WHY" for each left out.
        var left: [String] = []
        /// Some passed before, and run again.
        var again = false
    }

    /// What runs. PASSED is the commit a full check's record of a gate holds for, if any; WHOLE, that a whole
    /// run passed on this tree.
    static func plan(_ asked: Asked, whole: Bool, passed: (String) -> String?) throws -> Plan {
        var plan = Plan()
        func join(_ list: inout [String], _ words: [String]) {
            for word in words where !list.contains(word) { list.append(word) }
        }
        for gate in asked.gates {
            if let only = asked.only, gate.name != only {
                plan.left.append("\(gate.name)|not asked for")
                continue
            }
            if let commit = passed(gate.name) {
                if whole {
                    plan.left.append("\(gate.name)|passed before on this same code, commit \(commit.prefix(12))")
                    continue
                }
                plan.again = true
            }
            let jobs = gate.builds + gate.tests
            if jobs.isEmpty { throw Refusal("full-check: \(gate.name) names nothing to run") }
            plan.runs.append(gate.name)
            plan.record.append("\(gate.name):\(jobs.joined(separator: ","))")
            join(&plan.builds, gate.builds)
            join(&plan.tests, gate.tests)
            join(&plan.counted, gate.counted)
        }
        if let only = asked.only, plan.runs.isEmpty { throw Refusal("full-check: \(only) names nothing to run") }
        if asked.gates.isEmpty { throw Refusal("full-check: the app names nothing to run") }
        return plan
    }

    /// The app's vendor/ReleaseKit.
    var vendored: String
    var world: World

    private var app: String {
        let up = ((vendored as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        guard let real = realpath(up, nil) else { return up }
        defer { free(real) }
        return String(cString: real)
    }
    private func say(_ line: String) { put(line + "\n", to: 1) }
    private func warn(_ line: String) { put(line + "\n", to: 2) }

    func run(_ words: [String]) -> Int32 {
        if words.first == "--job" { return job(Array(words.dropFirst())) }
        if words.first == "--record" { return record(Array(words.dropFirst())) }
        do { return try check(words) }
        catch {
            warn((error as? Refusal)?.words ?? "full-check: it couldn't run")
            return 2
        }
    }

    private func check(_ words: [String]) throws -> Int32 {
        let asked = try Self.read(words).get()
        guard let since = Self.since(world.environment["RK_FULL_CHECK_SINCE"]) else {
            throw Refusal("full-check: RK_FULL_CHECK_SINCE takes whole seconds since 1970, not '\(world.environment["RK_FULL_CHECK_SINCE"] ?? "")'")
        }
        var world = world
        world.environment["RK_FULL_CHECK_SINCE"] = nil
        // What a record must hold to be trusted here, beside being a full check's: this kit, the toolchain the
        // app's bin/package says (nothing is trusted when it can't say it), and the app's clean tree.
        let app = app, store = GateStore(home: world.environment["HOME"])
        let tree = GateTree.clean(world.git(app, [:]))
        var now: GateNow?
        if asked.install, let tree, let answer = world.program(["\(app)/bin/package", "--toolchain"], nil), answer.status == 0,
           let toolchain = RawText.decode(answer.out).trimmingCharacters(in: .newlines).nonEmpty {
            now = GateNow(at: tree, kit: GateNow.kit("\(vendored)/scripts"), toolchain: toolchain)
        }
        let whole = now.flatMap { store.trusted("full-check", $0, since: since, own: true) } != nil
        var plan = try Self.plan(asked, whole: whole) { gate in now.flatMap { store.trusted(gate, $0, since: since, full: true, own: true) } }
        // Only once each has been asked about, and of each that runs. Left there, an earlier pass would clear a
        // release after this run had failed.
        if let tree {
            do { try store.begin(plan.runs + (asked.install ? ["full-check"] : []), tree, process: getpid()) }
            catch { throw Refusal("full-check: the record of an earlier pass on this tree couldn't be taken away, so nothing was run") }
        }
        if plan.again { say("==> Running every check again: some passed before on this same code, but no whole run has") }

        // By its path from the app's root: two-stage takes its words apart at a space, and the app's own path
        // may hold one.
        guard chdir(app) == 0 else { throw Refusal("full-check: \(app) couldn't be entered") }
        world.folder = app
        let own = "vendor/ReleaseKit/bin/full-check"
        var words: [String] = []
        if asked.install {
            words += ["--with", "\(own) --job"]
            world.environment["RK_FULL_CHECK_RUNS"] = (plan.runs + plan.builds).joined(separator: " ")
            plan.builds.append("install-test-archive")
            plan.tests.append("install-test")
        } else {
            plan.left.append("install-test|not asked for")
        }
        // What make was told reaches no job, as two-stage takes MAKEFLAGS off, but it may have changed the
        // lists this was given, so a run told anything that changes a gate is recorded for none. Asked here,
        // while MAKEFLAGS still says.
        var tell: [String] = []
        if !plan.record.isEmpty, world.setting("MAKELEVEL") != nil {
            if world.setting("MAKEFLAGS") != nil, let told = MakeTold.core(world.environment, process: getppid(), .real) {
                say("==> \(told.why), so nothing that passes will be recorded")
            } else {
                // Every gate the app has lists for is in --install's words, each run here or trusted from a full
                // check's record.
                let held = asked.install ? asked.gates.map(\.name).joined(separator: ",") : "-"
                tell = ["--passed", "\(own) --record \(held) \(plan.record.joined(separator: " "))"]
            }
        }
        words += ["--counted", plan.counted.joined(separator: " ")] + tell + plan.left.flatMap { ["--not-run", $0] }
        words += ["--builds", plan.builds.joined(separator: " "), "--tests", plan.tests.joined(separator: " ")]
        switch TwoStage.read(words) {
        case .failure(let refusal): throw refusal
        case .success(let asked): return TwoStage(asked: asked, world: world).run()
        }
    }

    /// One job of a run with an install test.
    private func job(_ words: [String]) -> Int32 {
        guard words.count == 1, let events = world.setting("RK_TESTS_FILE") else {
            warn(Self.usage)
            return 2
        }
        // Where the run keeps the archive, beside its logs, which the run removes.
        let folder = "\((events as NSString).deletingLastPathComponent)/install-test"
        var environment = world.environment
        func exec(_ words: [String]) -> Int32 {
            for (name, value) in environment { setenv(name, value, 1) }
            for name in world.environment.keys where environment[name] == nil { unsetenv(name) }
            let arguments = words.map { strdup($0) } + [nil]
            execvp(words[0], arguments)
            warn("full-check: \(words[0]) couldn't be started: \(String(cString: strerror(errno)))")
            return 2
        }
        switch words[0] {
        case "install-test-archive":
            // Each of the package's own checks still to run joins the tests, but a gate this run runs whole,
            // and a target it names itself.
            let checks = "\(folder).checks"
            environment["RK_INSTALL_TEST_GATES_LATER"] = checks
            guard case .success(let pid) = Spawn.start(["\(vendored)/bin/install-test", "--archive-only", folder], environment: environment, place: .here) else { return 1 }
            let status = Spawn.ended(pid, wait: true) ?? 1
            if status != 0 { return status }
            guard let said = try? String(contentsOfFile: checks, encoding: .utf8) else {
                warn("full-check: the package said nothing of its own checks, so they can't be run")
                return 1
            }
            let runs = Set((world.environment["RK_FULL_CHECK_RUNS"] ?? "").split(separator: " ").map(String.init))
            let more = said.split(separator: "\n").map(String.init).filter { !runs.contains($0) }
            if more.isEmpty { return 0 }
            guard let file = world.setting("RK_MORE_TESTS") else { return 1 }
            let to = open(file, O_WRONLY | O_APPEND | O_CREAT, 0o644)
            guard to >= 0, put(more.map { $0 + "\n" }.joined(), to: to) else { return 1 }
            close(to)
            return 0
        case "install-test":
            let archives = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".tar.gz") && !$0.hasPrefix(".") }
            guard archives.count == 1 else {
                warn("full-check: the build made no archive to install")
                return 1
            }
            environment["RK_FULL_CHECK_RUNS"] = nil
            environment["RK_INSTALL_TEST_ARCHIVE"] = "\(folder)/\(archives[0])"
            return exec(["make", "--no-print-directory", "install-test"])
        default:
            environment["RK_FULL_CHECK_RUNS"] = nil
            return exec(["make", "--no-print-directory", words[0]])
        }
    }

    /// `HELD "GATE:TARGET,..."... FILE`, two-stage's alone to call: HELD the gates of a full check, or "-".
    private func record(_ words: [String]) -> Int32 {
        let held = words.first ?? "", rest = Array(words.dropFirst())
        let file = rest.last ?? "", gates = rest.dropLast()
        // A run's own list alone: by hand there is no such run.
        guard let run = world.setting("RK_CHECK_RUN"), file.hasSuffix("/\(run)/passed"), !gates.isEmpty,
              let text = try? String(contentsOfFile: file, encoding: .utf8) else {
            warn("full-check: --record is for bin/two-stage to call, as it ends a run")
            return 2
        }
        let passed = Set(text.split(separator: "\n").map(String.init))
        var status: Int32 = 0
        for record in gates {
            let parts = record.split(separator: ":", maxSplits: 1).map(String.init)
            let gate = parts.first ?? "", jobs = parts.count > 1 ? parts[1].split(separator: ",").map(String.init) : []
            guard !jobs.isEmpty, jobs.allSatisfy(passed.contains) else { continue }
            let outcome = GateCommand(scripts: "\(vendored)/scripts", world: world).run(["--record", held, gate] + jobs)
            let said = (outcome.out + outcome.err).split(separator: "\n").joined(separator: " ")
            if outcome.status == 0 {
                // Above the run's lines, which are what goes to stdout.
                if !said.isEmpty { warn(said) }
            } else {
                status = 1
                let prefix = "\(gate) passed, but "
                say("no record \(gate), \(said.hasPrefix(prefix) ? String(said.dropFirst(prefix.count)) : said)")
            }
        }
        return status
    }
}
