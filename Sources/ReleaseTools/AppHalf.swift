import Foundation

/// The app's own script, which is bash: its settings and its rk_ functions, in the one shell that read
/// them, which started this program and runs each hook it is asked for (scripts/app-half.sh). A shell that
/// has ended, or an answer that isn't whole, is a Gone, thrown, never an empty answer.
final class AppHalf: @unchecked Sendable {
    /// Where a hook runs.
    enum Place: String {
        /// In the shell itself, so what it sets stays. One that fails, or exits with any status, ends the
        /// shell: after it only a clean-up's hooks run.
        case shell
        /// In the shell itself, its status being its answer: `set -e` is off in it.
        case answer
        /// In a shell of its own under `set -e`, so that a failure is this hook's alone.
        case aside
    }
    /// Where a hook's input comes from, and its output goes.
    enum Stream: Equatable {
        case own, file(String)
        /// For stderr: wherever the output goes.
        case output
        static let nothing = Stream.file("/dev/null")
        fileprivate var word: String {
            switch self { case .own: ""; case .file(let path): path; case .output: "out" }
        }
    }
    struct Gone: Error { let words = "the app's own script ended partway" }
    /// A hook that runs on beside what follows, in a process group of its own. Its status is in the file
    /// once it has ended, and never there for one that was ended.
    struct Job { let process: pid_t, statusFile: String }

    private let asks: Int32, told: Int32, shell: pid_t, folder: String
    private let lock = NSRecursiveLock()
    private var held = Bytes(), files = 0
    /// Whether a hook has ended the shell, by an exit or a failure in it: only a clean-up's run there then.
    private(set) var ended = false
    private let watch = kqueue()

    /// The shell at the other end: what is asked is written to ASKS, and what it says comes by a pipe made
    /// in FOLDER, which it is asked to open.
    init(asks: Int32, shell: pid_t, folder: String) throws {
        (self.asks, self.shell, self.folder) = (asks, shell, folder)
        _ = fcntl(asks, F_SETFD, FD_CLOEXEC)
        _ = fcntl(asks, F_SETNOSIGPIPE, 1)
        _ = fcntl(watch, F_SETFD, FD_CLOEXEC)
        let pipe = "\(folder)/told"
        // Open at both ends here, so the shell never waits to open its own.
        guard mkfifo(pipe, 0o600) == 0 else { throw Gone() }
        let both = Darwin.open(pipe, O_RDWR | O_CLOEXEC)
        guard both >= 0 else { throw Gone() }
        var change = kevent(ident: UInt(shell), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD), fflags: NOTE_EXIT, data: 0, udata: nil)
        told = both
        guard kevent(watch, &change, 1, nil, 0, nil) == 0, kill(shell, 0) == 0 else { throw Gone() }
        guard try ask(["open", pipe, "\(getpid())"]) == ["ready"] else { throw Gone() }
        unlink(pipe)
    }

    /// The shell that started this program, which must be one.
    static func open(_ environment: [String: String]) throws -> AppHalf {
        guard fcntl(185, F_GETFD) >= 0 else { throw Gone() }
        return try AppHalf(asks: 185, shell: getppid(), folder: try Scratch.folder("releasekit-app-half", environment))
    }

    /// A shell this program starts itself, which reads WORDS and then joins it (rk_app_half_joined) on the
    /// descriptor the variable NAMED holds.
    final class Started: @unchecked Sendable {
        /// Nil where the shell ended before it joined.
        private(set) var half: AppHalf?
        private let asks: Int32, given: Int32, ended = DispatchSemaphore(value: 0)
        private var answer: Answer?, shell: pid_t = 0

        init(_ words: [String], environment: [String: String], in folder: String, named name: String, holding scratch: String) {
            var ends: [Int32] = [-1, -1]
            pipe(&ends)
            // By a number no script uses for itself.
            given = fcntl(ends[0], F_DUPFD_CLOEXEC, 150)
            asks = ends[1]
            close(ends[0])
            _ = fcntl(asks, F_SETFD, FD_CLOEXEC)
            let began = DispatchSemaphore(value: 0), environment = environment.merging([name: "\(given)"]) { $1 }
            Thread.detachNewThread { [self] in
                answer = Programs.run(words[0], Array(words.dropFirst()), environment: environment, in: folder, said: .output, holding: [given]) { shell = $0; began.signal() }
                began.signal()
                ended.signal()
            }
            began.wait()
            if shell > 0 { half = try? AppHalf(asks: asks, shell: shell, folder: scratch) }
        }

        /// Ends it, and how it ended and all it said; nil where it couldn't be started.
        func end() -> Answer? {
            half?.end(0)
            close(asks)
            ended.wait()
            close(given)
            return answer
        }
    }

    /// A command that asks a shell: RUN, its clean-up, then the end of them both, by whatever ended it.
    static func command(_ name: String, _ world: World, _ run: (AppHalf) throws -> Int32) -> Int32 {
        let ending = Ending.shared
        do {
            let half = try AppHalf.open(world.environment)
            ending.told = [{ [shell = half.shell] number in if getppid() == shell { kill(shell, number) } }]
            ending.heed(startedInBackground: true) { number in
                half.end(128 + number, signal: number)
                signal(number, SIG_DFL)
                raise(number)
            }
            var status: Int32
            do { status = try run(half) } catch {
                Command.write("\(name): \((error as? Refusal)?.words ?? (error as? Gone)?.words ?? "it ended partway, so this is a failure")\n", to: 2)
                status = 1
            }
            let signalled = ending.settle()
            half.end(status, signal: signalled)
            return signalled.map { 128 + $0 } ?? status
        } catch {
            Command.write("\(name): \((error as? Refusal)?.words ?? "the app's own script isn't there to ask")\n", to: 2)
            _ = ending.settle()
            return 1
        }
    }

    // MARK: - Its settings

    /// Each as the shell has it now, none for one that isn't set.
    func values(_ names: [String]) throws -> [String: String] {
        guard !names.isEmpty else { return [:] }
        let words = try ask(["values"] + names)
        guard words.count == names.count * 2 else { throw Gone() }
        var found: [String: String] = [:]
        for (at, name) in names.enumerated() where words[at * 2] == "set" { found[name] = words[at * 2 + 1] }
        return found
    }
    func value(_ name: String) throws -> String? { try values([name])[name] }
    /// Every element of one that is an array, so a path may hold a space, or the words of one that isn't;
    /// none where it isn't set.
    func list(_ name: String) throws -> [String] {
        let words = try ask(["list", name])
        guard words.count > 1, words.last == "." else { throw Gone() }
        let held = Array(words.dropFirst().dropLast())
        return words[0] == "array" ? held : held.flatMap { Names.words($0) }
    }

    /// Sets, in the shell, each name its install.app.sh shares with it, of the app whose settings count (the
    /// root this returns): first thing in whatever reads the app's names. SCRIPTS are the kit's.
    func share(_ names: [String] = InstallerHalf.shared, who: String, scripts: String, home: String?) throws -> String? {
        let here = try values(names + ["RK_ROOT"])
        guard let root = AppRoot(scripts: scripts).root(told: here["RK_ROOT"]) else { return nil }
        for (name, value) in try InstallerHalf.taken(root, names, here: here, who: who, home: home) { try set(name, value) }
        return root
    }
    /// For the hooks that follow, and for what they start where it is EXPORTED.
    func set(_ name: String, _ value: String, exported: Bool = false) throws {
        guard try ask(["set", name, value, exported ? "yes" : ""]) == ["set"] else { throw Gone() }
    }
    func unset(_ name: String) throws { guard try ask(["unset", name]) == ["unset"] else { throw Gone() } }

    // MARK: - Its hooks

    func defines(_ hook: String) throws -> Bool {
        switch try ask(["defines", hook]) { case ["yes"]: true; case ["no"]: false; default: throw Gone() }
    }

    /// The hook's own status. One that ended its shell, by an exit or a failure there, is never 0.
    func run(_ hook: String, _ arguments: [String] = [], _ place: Place, input: Stream = .own, output: Stream = .own, errors: Stream = .own) throws -> Int32 {
        let said = try ask(["run", place.rawValue, input.word, output.word, errors.word, "", hook] + arguments)
        guard [2, 3].contains(said.count), ["returned", "ended"].contains(said[0]), let status = Int32(said[1]) else { throw Gone() }
        ended = ended || said[0] == "ended"
        return said[0] == "ended" && status == 0 ? 1 : status
    }

    /// The same, with what it printed.
    func said(by hook: String, _ arguments: [String] = [], _ place: Place = .aside, input: Stream = .own, errors: Stream = .own) throws -> (status: Int32, out: Bytes) {
        let file = lock.withLock { files += 1; return "\(folder)/said.\(files)" }
        defer { unlink(file) }
        let status = try run(hook, arguments, place, input: input, output: .file(file), errors: errors)
        guard let out = try? Files.read(file) else { throw Gone() }
        return (status, out)
    }

    func start(_ hook: String, _ arguments: [String] = [], output: Stream, errors: Stream = .output, statusFile: String) throws -> Job {
        unlink(statusFile)
        let said = try ask(["run", "job", Stream.nothing.word, output.word, errors.word, statusFile, hook] + arguments)
        guard said.count == 2, said[0] == "started", let process = pid_t(said[1]), process > 1 else { throw Gone() }
        return Job(process: process, statusFile: statusFile)
    }

    /// Has the shell end with STATUS, or by SIGNAL. Nothing is asked of it after.
    func end(_ status: Int32, signal: Int32? = nil) {
        let name = signal.map { Self.signals[$0] ?? "TERM" } ?? ""
        try? lock.withLock { try tell(["end", "\(signal.map { 128 + $0 } ?? status)", name]) }
    }

    // MARK: - The words

    private func ask(_ words: [String]) throws -> [String] {
        let answer = try lock.withLock { () -> [String] in
            try tell(words)
            return try hear()
        }
        // A signal the shell had may not have reached this program yet.
        if answer.count == 3, answer[0] == "ended", let signal = Self.signals.first(where: { $0.value == answer[2] }) { Ending.shared.heard(signal.key) }
        // A signal has ended what was asked, and only the clean-up goes on.
        Ending.shared.park()
        return answer
    }
    private static let signals = [SIGINT: "INT", SIGTERM: "TERM", SIGHUP: "HUP"]

    private func tell(_ words: [String]) throws {
        // Empty words first, which a signal to the shell may cost it (rkah_take).
        var bytes = Bytes("\0\0\0\(words.count)\0".utf8)
        for word in words {
            let whole = RawText.encode(word)
            // It would be taken for the end of the word.
            guard !whole.contains(0) else { throw Refusal("a word for the app's own script holds a byte no shell takes") }
            bytes += whole + [0]
        }
        var at = 0
        while at < bytes.count {
            let count = bytes[at...].withUnsafeBytes { write(asks, $0.baseAddress!, $0.count) }
            if count < 0 { if errno == EINTR { continue }; throw Gone() }
            at += count
        }
    }

    private func hear() throws -> [String] {
        guard let count = Int(RawText.decode(try word())), count >= 0 else { throw Gone() }
        return try (0..<count).map { _ in RawText.decode(try word()) }
    }

    private func word() throws -> Bytes {
        var piece = Bytes(repeating: 0, count: 1 << 14)
        while true {
            if let end = held.firstIndex(of: 0) {
                defer { held.removeSubrange(...end) }
                return Bytes(held[..<end])
            }
            // What it left running may hold the pipe open, and MEASURED (macOS 26.6, a few times in tens of
            // thousands), a named pipe's reader can miss its writer's close, so the shell's own end is watched for.
            var waits = [pollfd(fd: told, events: Int16(POLLIN), revents: 0), pollfd(fd: watch, events: Int16(POLLIN), revents: 0)]
            guard poll(&waits, 2, -1) >= 0 || errno == EINTR else { throw Gone() }
            if waits[0].revents & Int16(POLLIN) != 0 {
                let count = read(told, &piece, piece.count)
                guard count > 0 || errno == EINTR else { throw Gone() }
                if count > 0 { held += piece[0..<count] }
            } else if waits[1].revents != 0 || waits[0].revents != 0 {
                throw Gone()
            }
        }
    }
    deinit { close(told); close(watch) }
}
