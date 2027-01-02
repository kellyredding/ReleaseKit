import Darwin
import Foundation

/// The runner's and the limit's subcommands, which Command.all holds.
extension Command {
    static let runners: [Command] = [
        Command(name: "test-limit") { arguments, world in
            Descriptors.standard()
            switch Limit.read(arguments) {
            case .failure(let refusal):
                put(refusal.words + "\n", to: 2)
                return 2
            case .success(var limit):
                limit.environment = world.environment
                let ran = limit.run()
                return ran.signal.map { end(by: $0) } ?? ran.status
            }
        },
        Command(name: "test-limit-guard") { arguments, _ in Limit.watch(arguments) },
        Command(name: "test-keep") { arguments, _ in Keeper.keep(arguments) },
        Command(name: "two-stage") { arguments, world in
            Descriptors.standard()
            switch TwoStage.read(arguments) {
            case .failure(let refusal):
                put(refusal.words + "\n", to: 2)
                return 2
            case .success(let asked):
                return TwoStage(asked: asked, world: world).run()
            }
        },
        Command(name: "two-stage-jobs") { arguments, world in TwoStage(asked: .init(), world: world).jobs(arguments) },
        Command(name: "full-check") { arguments, world in
            Descriptors.standard()
            guard let vendored = arguments.first else { return 2 }
            return FullCheck(vendored: vendored, world: world).run(Array(arguments.dropFirst()))
        },
        Command(name: "spec-split") { arguments, world in
            Descriptors.standard()
            guard let kit = arguments.first else { return 2 }
            guard let asked = SpecSplit.read(Array(arguments.dropFirst())) else {
                put(SpecSplit.usage + "\n", to: 2)
                return 2
            }
            return SpecSplit(asked: asked, kit: kit, world: world).run()
        },
        Command(name: "spec-build") { arguments, world in SpecSplit.build(arguments, world) },
        Command(name: "spec-shard") { arguments, world in SpecSplit.shard(arguments, world) },
        Command(name: "spec-held") { arguments, world in SpecSplit.held(arguments, world) },
        Command(name: "spec-clean") { arguments, _ in
            guard arguments.count == 2 else { return 2 }
            SpecSplit.remove(folder: arguments[0])
            unlink(arguments[1])
            return 0
        },
        Command(name: "lock-holder") { arguments, _ in SpecSplit.hold(arguments) },
        Command(name: "kit-check") { arguments, world in
            Descriptors.standard()
            return KitCheck.command(arguments, world)
        },
        Command(name: "canary") { arguments, world in
            Descriptors.standard()
            guard arguments.count == 1 else {
                put("usage: canary\n", to: 2)
                return 2
            }
            signal(SIGPIPE, SIG_IGN)
            return Canary(kit: arguments[0], environment: world.environment).run()
        },
        Command(name: "side-by-side") { arguments, world in
            Descriptors.standard()
            return RunnerCommands.sideBySide(arguments, world)
        },
        Command(name: "side-by-side-guard") { arguments, world in SideBySide.stand(arguments, world) },
        Command(name: "side-by-side-check") { arguments, world in RunnerCommands.check(arguments, world) },
        Command(name: "side-by-side-watch") { arguments, world in
            for number in [SIGINT, SIGTERM, SIGHUP, SIGPIPE] { signal(number, SIG_IGN) }
            // It lets go of all the caller holds open, such as a lock.
            for fd in Int32(3)..<256 { close(fd) }
            return RunnerCommands.watch(arguments, world)
        },
        Command(name: "metal-moved") { arguments, world in
            guard let log = arguments.first, let bytes = try? Data(contentsOf: URL(fileURLWithPath: world.path(log))) else { return 0 }
            if let said = MetalMoved.said(Bytes(bytes), folder: world.folder, environment: world.environment) { put(said, to: 1) }
            return 0
        },
    ]
}

enum RunnerCommands {
    static func sideBySide(_ words: [String], _ world: World) -> Int32 {
        var words = words, stopOnFailure = false
        if words.first == "--stop-on-failure" {
            stopOnFailure = true
            words.removeFirst()
        }
        if words.isEmpty {
            put("usage: side-by-side [--stop-on-failure] TARGET...\n", to: 2)
            return 2
        }
        var environment = world.environment
        // Run by a script rather than by make, a shell's own MAKEFLAGS could have every target pass unrun.
        if world.setting("MAKELEVEL") == nil { (environment["MAKEFLAGS"], environment["MFLAGS"]) = (nil, nil) }
        var template = Array("\(world.setting("TMPDIR") ?? "/tmp")/releasekit-side-by-side.XXXXXX".utf8CString)
        guard let made = mkdtemp(&template) else {
            put("side-by-side: a folder for the logs couldn't be made: \(String(cString: strerror(errno)))\n", to: 2)
            return 2
        }
        let logs = String(cString: made)
        var run = SideBySide(logs: logs)
        (run.stopOnFailure, run.environment, run.folder, run.program) = (stopOnFailure, environment, world.folder, Limit.program)
        let grace = SideBySide.grace(environment["RK_SIDE_BY_SIDE_GRACE"])
        run.grace = grace.seconds
        put("==> make \(words.joined(separator: " ")) side by side\n", to: 1)
        if let said = grace.said { put(said + "\n", to: 1) }
        let result = run.run(words.map { SideBySide.Job(name: $0, command: ["make", "--no-print-directory", $0]) })
        if let signal = result.interrupted { return end(by: signal) }
        if result.status != 1 { try? FileManager.default.removeItem(atPath: logs) }
        return result.status
    }

    /// `[--stop-on-failure] LOGDIR NAME...`, before a shell forks its jobs: whether they can be a run's, and
    /// what an earlier run left beside their logs taken away.
    static func check(_ words: [String], _ world: World) -> Int32 {
        let words = words.first == "--stop-on-failure" ? Array(words.dropFirst()) : words
        guard let logs = words.first else { return 2 }
        let names = Array(words.dropFirst())
        if let refusal = SideBySide.refusal(logs: logs, names: names, folder: world.folder) {
            put(refusal + "\n", to: 2)
            return 2
        }
        var run = SideBySide(logs: logs)
        run.folder = world.folder
        run.clear(names)
        return 0
    }

    /// `DIR [--stop-on-failure] --grace SECONDS LOGDIR`: the jobs a shell runs. DIR/jobs gets a line
    /// "job PID NAME" as each is forked, then "end"; DIR/stop, once the shell is to stop them, a signal's
    /// name. What each came to goes in DIR/result, "failed NAME", "stopped NAME" and "left NAME", then "end".
    static func watch(_ words: [String], _ world: World) -> Int32 {
        var words = words[...]
        guard let dir = words.popFirst() else { return 2 }
        let stopOnFailure = words.first == "--stop-on-failure"
        if stopOnFailure { words = words.dropFirst() }
        guard words.count == 3, words.first == "--grace" else { return 2 }
        let grace = SideBySide.grace(words[words.startIndex + 1]), logs = words[words.startIndex + 2]
        // 1, where it had gone before this began.
        let shell = getppid()
        func gone() -> Bool { shell <= 1 || getppid() != shell }
        // No one else takes it away then, and a job whose number was never written down waits while it is there.
        defer { if gone() { try? FileManager.default.removeItem(atPath: dir) } }
        func asked() -> Int32? {
            guard let name = try? String(contentsOfFile: "\(dir)/stop", encoding: .utf8) else { return nil }
            return ["INT": SIGINT, "TERM": SIGTERM, "HUP": SIGHUP][name.trimmingCharacters(in: .whitespacesAndNewlines)] ?? SIGTERM
        }
        if let said = grace.said { put(said + "\n", to: 1) }
        var jobs: [(name: String, pid: pid_t)] = []
        while true {
            let lines = (try? String(contentsOfFile: "\(dir)/jobs", encoding: .utf8))?.split(separator: "\n", omittingEmptySubsequences: false).dropLast() ?? []
            jobs = lines.compactMap { line in
                let said = line.split(separator: " ", maxSplits: 2)
                guard said.count == 3, said[0] == "job", let pid = pid_t(said[1]), Signals.number(Int(pid)) else { return nil }
                return (String(said[2]), pid)
            }
            // A shell that has gone forks no more.
            if lines.last == "end" || gone() { break }
            usleep(20_000)
        }
        var run = SideBySide(logs: logs)
        (run.stopOnFailure, run.grace, run.environment, run.folder) = (stopOnFailure, grace.seconds, world.environment, world.folder)
        run.asked = { asked() ?? (gone() ? SIGHUP : nil) }
        run.caller = shell
        // Each job waits for a byte of this pipe's before it begins.
        let go = open("\(dir)/go", O_RDWR | O_CLOEXEC)
        defer { if go >= 0 { close(go) } }
        // Never once they are to be stopped.
        run.watching = { if go >= 0, asked() == nil, !gone() { put(String(repeating: "\n", count: jobs.count), to: go) } }
        var result = run.watch(jobs)
        // A stop asked for as the last job ended is still the shell's to hear of.
        if result.interrupted == nil, asked() != nil { result.status = 130 }
        let status: Int32 = result.interrupted == SIGPIPE ? 141 : result.status
        let said = ["status \(status)"] + result.failed.map { "failed \($0)" } + result.stopped.map { "stopped \($0)" } + result.left.map { "left \($0)" } + ["end"]
        try? (said.joined(separator: "\n") + "\n").write(toFile: "\(dir)/result", atomically: false, encoding: .utf8)
        return status
    }
}
