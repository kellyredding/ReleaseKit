import Foundation

/// How a command ends, whatever ends it: each clean-up runs once, the last added first, and a signal
/// then ends the program by that signal, so whoever started it sees it. Until `heed` is called a signal
/// ends the program at once, as any other.
final class Ending: @unchecked Sendable {
    static let shared = Ending()

    private enum State { case working, cleaning, interrupted }
    private let lock = NSLock()
    private var state = State.working
    private var signalled: Int32?
    private var cleanups: [(id: Int, run: () -> Void)] = []
    private var count = 0
    private var children: Set<pid_t> = []
    private var finish: (Int32) -> Void = { _ in }
    private var heeded: [Int32] = [], sources: [DispatchSourceSignal] = []
    private let queue = DispatchQueue(label: "releasekit.ending")
    private static let onQueue = DispatchSpecificKey<Bool>()

    /// Each is told of a signal as soon as it comes. Set before `heed`.
    var told: [(Int32) -> Void] = []
    /// How long a program this one started has to end once a signal has come. Then the clean-up goes on
    /// without it: it is never killed, as it may have a clean-up of its own.
    var patience = 10.0

    /// FINISH ends the program by the signal, once all is cleaned up. STARTED BY BASH's `<( )`, this has
    /// SIGINT ignored though no one asked for it; any other signal that is ignored stays so.
    func heed(startedInBackground: Bool, finish: @escaping (Int32) -> Void) {
        self.finish = finish
        queue.setSpecific(key: Self.onQueue, value: true)
        if startedInBackground { signal(SIGQUIT, SIG_DFL) }
        for number in [SIGINT, SIGTERM, SIGHUP] {
            let before = signal(number, SIG_IGN)
            if unsafeBitCast(before, to: Int.self) == unsafeBitCast(SIG_IGN, to: Int.self), !(startedInBackground && number == SIGINT) { continue }
            heeded.append(number)
            let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
            source.setEventHandler { [self] in interrupt(number) }
            source.resume()
            sources.append(source)
        }
    }

    /// Runs RUN however the program ends, unless it is dropped by the number this returns.
    @discardableResult
    func add(_ run: @escaping () -> Void) -> Int {
        lock.withLock { count += 1; cleanups.append((count, run)); return count }
    }
    /// Makes something and adds what takes it away, which MAKE returns, as one: a signal comes before both or
    /// after both, never between. Nil where nothing could be made.
    func adding(_ make: () -> (() -> Void)?) -> Int? {
        park()
        return lock.withLock {
            guard let run = make() else { return nil }
            count += 1
            cleanups.append((count, run))
            return count
        }
    }
    /// Runs one early, or only forgets it.
    func drop(_ id: Int, run: Bool = true) {
        let found = lock.withLock { () -> (() -> Void)? in
            guard let at = cleanups.firstIndex(where: { $0.id == id }) else { return nil }
            return cleanups.remove(at: at).run
        }
        if run { found?() }
    }

    /// Runs one to its end with the command going on after it, which no signal cuts short: one that comes
    /// meanwhile ends the command, as it would have, once this is done.
    func complete(_ id: Int) {
        park()
        let found = lock.withLock { () -> (() -> Void)? in
            guard state == .working, let at = cleanups.firstIndex(where: { $0.id == id }) else { return nil }
            state = .cleaning
            return cleanups.remove(at: at).run
        }
        park()
        guard let found else { return }
        found()
        let came = lock.withLock { () -> Int32? in
            state = signalled == nil ? .working : .interrupted
            return signalled
        }
        if let came { queue.async { [self] in interrupted(came, []) } }
        park()
    }

    /// The clean-up of a command that has come to its end: the signal that came meanwhile, if any.
    func settle() -> Int32? {
        park()
        let go = lock.withLock { () -> Bool in
            guard state == .working else { return false }
            state = .cleaning
            return true
        }
        if !go { park() }
        clean()
        return lock.withLock { state = .working; return signalled }
    }

    /// A command that has something to clean up: RUN's status once that is done, or the signal's end.
    func command(_ run: () -> Int32) -> Int32 {
        func end(_ number: Int32) { signal(number, SIG_DFL); raise(number) }
        heed(startedInBackground: false, finish: end)
        let status = run()
        guard let signalled = settle() else { return status }
        end(signalled)
        return 128 + signalled
    }

    private func clean() {
        while let next = lock.withLock({ cleanups.popLast() }) { next.run() }
    }

    /// The same as the signal itself, for one that is known of sooner; the signal, when it comes, adds nothing.
    func heard(_ number: Int32) {
        guard !isCleaning, lock.withLock({ heeded.contains(number) }) else { return }
        queue.sync { interrupt(number) }
    }

    private func interrupt(_ number: Int32) {
        let (first, running) = lock.withLock { () -> (Bool, Set<pid_t>) in
            guard signalled == nil else { return (false, []) }
            signalled = number
            guard state == .working else { return (false, []) }
            state = .interrupted
            return (true, children)
        }
        if first { interrupted(number, running) }
    }
    private func interrupted(_ number: Int32, _ running: Set<pid_t>) {
        told.forEach { $0(number) }
        // A Ctrl-C has reached them all already, and a second one would cut short how they stop.
        if number == SIGINT { wait(for: running, 1) }
        lock.withLock { for child in children where running.contains(child) { kill(child, number) } }
        wait(for: running, patience)
        clean()
        finish(number)
    }
    private func wait(for running: Set<pid_t>, _ seconds: Double) {
        let until = Date(timeIntervalSinceNow: seconds)
        while Date() < until, lock.withLock({ !children.isDisjoint(with: running) }) { usleep(20_000) }
    }

    // MARK: - What Programs asks

    private var isCleaning: Bool { DispatchQueue.getSpecific(key: Self.onQueue) == true }

    /// Nothing but a clean-up goes on once a signal has come.
    func park() {
        while !isCleaning, lock.withLock({ state == .interrupted }) { sleep(60) }
    }

    /// Starts a child, and holds its number as its own until `reaped`. START is given the signals to set
    /// back for it: none in a clean-up, whose programs a second Ctrl-C leaves alone.
    func child(_ start: ([Int32]) -> pid_t?) -> pid_t? {
        park()
        return lock.withLock {
            let cleaning = isCleaning || state == .cleaning
            if state == .interrupted, !cleaning { return nil }
            guard let child = start(cleaning ? [] : heeded) else { return nil }
            children.insert(child)
            return child
        }
    }
    /// The child's status, as waitpid gives it, or nil where it can't be had.
    func reaped(_ child: pid_t) -> Int32? {
        // Looked at without taking it, so that its number is no one else's while it is held here.
        var about = siginfo_t()
        while waitid(P_PID, id_t(child), &about, WEXITED | WNOWAIT) < 0 { guard errno == EINTR else { break } }
        var status: Int32 = 0
        let got = lock.withLock { () -> pid_t in
            children.remove(child)
            var got = waitpid(child, &status, 0)
            while got < 0, errno == EINTR { got = waitpid(child, &status, 0) }
            return got
        }
        // One that a terminal's Ctrl-C ended has often gone before this program is told of its own.
        if got == child, lock.withLock({ heeded.contains(status & 0x7F) && state == .working }) {
            for _ in 0..<25 where lock.withLock({ state == .working }) { usleep(20_000) }
        }
        park()
        return got == child ? status : nil
    }
}

/// A folder under TMPDIR for one command, gone when it ends.
enum Scratch {
    static func folder(_ name: String, _ environment: [String: String], ending: Ending = .shared) throws -> String {
        try made(name, environment, ending: ending).folder
    }
    /// The same, with the number of its clean-up, for one that goes sooner.
    static func made(_ name: String, _ environment: [String: String], ending: Ending = .shared) throws -> (folder: String, cleanUp: Int) {
        let under = environment["TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
        var template = Array("\(under)/\(name).XXXXXX".utf8CString), folder = ""
        let cleanUp = ending.adding {
            guard let made = mkdtemp(&template) else { return nil }
            let path = String(cString: made)
            folder = path
            return { try? FileManager.default.removeItem(atPath: path) }
        }
        guard let cleanUp else { throw Refusal("no folder could be made under \(under)") }
        return (folder, cleanUp)
    }
}
