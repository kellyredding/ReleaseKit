import Darwin
import Foundation

/// `releasekit gate-record SCRIPTS …`, started by scripts/gate-record in the app the folder SCRIPTS is
/// vendored into: what make asks as it starts, and what a gate's last line records.
struct GateCommand {
    /// The kit's scripts, and the app they are in.
    let scripts: String, root: String
    let world: World
    var system = System.real
    /// Who started this: a make, or a shell under one.
    var parent = getppid()
    var now = Int(time(nil))

    static let usage = "usage: gate-record --start, gate-record --why, gate-record --has TARGET, or gate-record --passed GATE [COVERED]..., as a make target's last line (RK_GATE_PASSED), or --record from bin/full-check\n"

    init(scripts: String, world: World) {
        (self.scripts, self.world) = (scripts, world)
        root = ((scripts as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent.asParent
    }

    private var store: GateStore {
        var store = GateStore(home: world.environment["HOME"])
        store.above = { above }
        return store
    }
    private var clean: GateTree? { GateTree.clean(world.git(root, [:])) }
    /// As the app's own bin/package --toolchain prints it, which reads the app's settings.
    private var toolchain: String? {
        guard let answer = world.program(["\(root)/bin/package", "--toolchain"], nil), answer.status == 0 else { return nil }
        return RawText.decode(answer.out).trimmingCharacters(in: .newlines).nonEmpty
    }
    /// Each process above this one, and when it began.
    private var above: [pid_t: time_t] {
        var found: [pid_t: time_t] = [:], at = parent
        while at > 1, found[at] == nil, case .there(let process) = system.one(at) {
            found[at] = time_t(process.started / 1_000_000)
            at = process.parent
        }
        return found
    }

    func run(_ words: [String]) -> Outcome {
        switch (words.first, words.count) {
        case ("--start", _): return start(Array(words.dropFirst()))
        case ("--begin", 2...): return begin(Array(words.dropFirst()))
        case ("--why", 1):
            guard world.setting("MAKELEVEL") != nil else {
                return Outcome(status: 2, err: "gate-record: says why only as releasekit.mk's releasekit-gate-why target\n")
            }
            return Outcome(status: 0, out: MakeTold.core(world.environment, process: parent, system).map { "\($0.why)\n\($0.change)\n" } ?? "")
        case ("--has", 2):
            guard GateRecord.isName(words[1]) else { break }
            return Outcome(status: has(words[1]) ? 0 : 1)
        case ("--passed", 2...): return passed(words[1], Array(words.dropFirst(2)), held: [], recorded: false)
        case ("--record", 3...):
            return passed(words[2], Array(words.dropFirst(3)), held: words[1] == "-" ? [] : words[1].split(separator: ",").map(String.init), recorded: true)
        default: break
        }
        return Outcome(status: 2, err: Self.usage)
    }

    /// "COMMIT TREE" when the app's tree is clean, else "-", as the first make here reads its Makefile. The
    /// GOALS it was given are about to run, so their records are put by.
    private func start(_ goals: [String]) -> Outcome {
        guard let tree = clean else { return Outcome(status: 0, out: "-\n") }
        // Not by a make that runs nothing. Its own options aren't in MAKEFLAGS yet.
        let told = MakeTold.why(Names.words(world.environment["MAKEFLAGS"]), flags: true) ?? system.arguments(parent).flatMap { MakeTold.why(Array($0.dropFirst()), flags: false) }
        if !goals.isEmpty, told != MakeTold.notRunning {
            do { try store.begin(goals, tree, process: parent) } catch { return Outcome(status: 0, out: "-\n") }
        }
        return Outcome(status: 0, out: tree.words + "\n")
    }

    /// The gates a full check is about to run, in the process that asks.
    private func begin(_ gates: [String]) -> Outcome {
        guard gates.allSatisfy(GateRecord.isName) else { return Outcome(status: 2, err: Self.usage) }
        guard let tree = clean else { return Outcome(status: 0) }
        do { try store.begin(gates, tree, process: parent) } catch {
            return Outcome(status: 1, err: "gate-record: \((error as? Refusal)?.words ?? "the records couldn't be read")\n")
        }
        return Outcome(status: 0)
    }

    private func has(_ target: String) -> Bool {
        guard let tree = clean, let toolchain else { return false }
        return store.trusted(target, GateNow(at: tree, kit: GateNow.kit(scripts), toolchain: toolchain)) != nil
    }

    /// Records GATE, vouching for each it COVERED, when the tree is the clean tree make started on. It ran,
    /// whatever is said here: only a full check's, which has to be there, fails where it couldn't be written.
    private func passed(_ gate: String, _ covered: [String], held: [String], recorded: Bool) -> Outcome {
        guard world.setting("MAKELEVEL") != nil else {
            return Outcome(status: 2, err: "gate-record: records a gate only as its make target's last line, $(RK_GATE_PASSED), after everything before it passed\n")
        }
        if let word = ([gate] + covered).first(where: { !GateRecord.isName($0) }) { return Outcome(status: 2, err: "gate-record: '\(word)' can't name a make target\n") }
        let missed: Int32 = recorded ? 1 : 0
        // The tree as make found it, in this app: a clean tree, or nothing to record.
        guard world.environment["RK_GATE_ROOT"] == root, let start = GateTree(world.environment["RK_GATE_START"] ?? "") else { return Outcome(status: 0) }
        if let why = MakeTold.unrecorded(world.environment, process: parent, system) {
            return Outcome(status: 0, err: "\(gate) ran, but \(why), so it wasn't recorded\n")
        }
        // The commit may have moved over the same tree, by an amend that changed no file, and the record keeps
        // the one make started on.
        guard clean?.tree == start.tree else {
            return Outcome(status: missed, err: "\(gate) passed, but the tree changed while it ran, so it wasn't recorded for the tree it started on (commit \(start.commit.prefix(12)))\n")
        }
        guard let toolchain else {
            return Outcome(status: missed, err: "\(gate) passed, but bin/package couldn't say this machine's toolchain, so it wasn't recorded\n")
        }
        // By commit when the gate, or a target it vouches for, reads more than the tree, as the Makefile says.
        let more = Names.words(world.environment["RK_GATE_BY_COMMIT"])
        do {
            try store.write(GateRecord(gate: gate, at: start, by: ([gate] + covered).contains(where: more.contains) ? .commit : .tree, kit: GateNow.kit(scripts),
                                       held: held, covers: covered, passed: now, toolchain: toolchain))
        } catch {
            return Outcome(status: missed, err: "\(gate) passed, but it wasn't recorded: \((error as? Refusal)?.words ?? "it couldn't be written")\n")
        }
        // Passed again alone, so what a full check said of it still stands.
        store.keep(start) { name, _ in name == gate + GateRecord.full }
        return Outcome(status: 0, out: "\(gate) passed on \(start.commit.prefix(12)): recorded, so a package of it won't run it again\n")
    }
}

private extension String {
    /// The folder three above an app's vendored scripts.
    var asParent: String { (self as NSString).deletingLastPathComponent }
}

/// What the cores say of the gates a record spared.
enum GateWords {
    /// One line for each commit, in the order given, its targets in theirs.
    static func trusted(_ spared: [(commit: String, target: String)]) -> [String] {
        var commits: [(String, [String])] = []
        for (commit, target) in spared {
            let short = String(commit.prefix(12))
            if let at = commits.firstIndex(where: { $0.0 == short }) { commits[at].1.append(target) } else { commits.append((short, [target])) }
        }
        return commits.map { "Passed before, on this same tree (commit \($0.0)), so not run again: \($0.1.joined(separator: ", "))" }
    }
}

/// `releasekit gates`, for the scripts that are still shell (scripts/gates.sh).
enum GatesCommand {
    static func run(_ words: [String], _ world: World) -> Outcome {
        let rest = Array(words.dropFirst()), store = GateStore(home: world.environment["HOME"])
        do {
            switch (words.first, rest.count) {
            case ("head", 1): return Outcome(status: 0, out: (GateTree.clean(world.git(rest[0], [:]))?.words ?? "-") + "\n")
            case ("toolchain", 1): return Outcome(status: 0, out: Toolchain.lines(tools: Names.words(rest[0]), world) + "\n")
            case ("why", 0): return Outcome(status: 0, out: try GateQuestions(root: world.folder, world: world).why().map { $0 + "\n" } ?? "")
            case ("lists", 0):
                return Outcome(status: 0, out: try GateQuestions(root: world.folder, world: world).lists().map { $0 + "\n" }.joined())
            case ("trusted", 6):
                // TARGET HEAD KIT TOOLCHAIN SINCE full|""
                guard let tree = GateTree(rest[1]), let since = Int(rest[4]), let commit = store.trusted(rest[0], GateNow(at: tree, kit: rest[2], toolchain: rest[3]), since: since, full: !rest[5].isEmpty) else {
                    return Outcome(status: 1)
                }
                return Outcome(status: 0, out: commit + "\n")
            case ("said", 1...):
                return Outcome(status: 0, out: GateWords.trusted(rest.map { pair in
                    let end = pair.firstIndex(of: " ") ?? pair.endIndex
                    return (String(pair[..<end]), String(pair[end...].dropFirst()))
                }).map { $0 + "\n" }.joined())
            case ("lend", 2):
                // The real HOME's, and the tree, for bin/install-test.
                try GateStore(home: rest[0]).lend(rest[1], to: store)
                return Outcome(status: 0)
            case ("begin", 2...):
                if let tree = GateTree(rest[0]) { try store.begin(Array(rest.dropFirst()), tree, process: getppid()) }
                return Outcome(status: 0)
            case ("write", 6...):
                // GATE HEAD BY KIT TOOLCHAIN HELD COVERED…
                guard let tree = GateTree(rest[1]), let by = GateRecord.By(rawValue: rest[2]) else {
                    throw Refusal("rk_gate_write takes a clean HEAD and tree or commit, not '\(rest[1])' '\(rest[2])'")
                }
                try store.write(GateRecord(gate: rest[0], at: tree, by: by, kit: rest[3], held: Names.words(rest[5]), covers: Array(rest.dropFirst(6)),
                                           passed: Int(time(nil)), toolchain: rest[4]))
                return Outcome(status: 0)
            default: return Outcome(status: 2, err: "releasekit gates: it is asked by scripts/gates.sh alone\n")
            }
        } catch {
            return Outcome(status: 1, err: ((error as? Refusal)?.words ?? "the gates couldn't be read") + "\n")
        }
    }
}
