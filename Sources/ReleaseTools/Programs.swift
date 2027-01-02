import Darwin

/// What a program said, and how it ended.
struct Answer {
    var status: Int32 = 0
    var out = Bytes()
    var said = Bytes()
}

/// A program this one starts. What it says goes back to who asked, since git's words can hold a private
/// name, and it has no input, unless who asked says otherwise. MEASURED (Swift 6.4.4): Foundation's Process
/// finds out some 70 ms late that a program has ended, which is most of a git's time.
enum Programs {
    enum Input { case nothing, bytes(Bytes), own }
    enum Output {
        /// Into the answer, which is whole only once no one holds it open: not for one that may leave something
        /// running.
        case back
        case nowhere
        /// This program's own, the terminal say.
        case own
        case to(Int32)
        /// For what it says on stderr: wherever its output goes.
        case output
    }

    /// A program about to be started, here or by Spawn.
    struct Asked {
        var path: String, arguments: [String], environment: [String: String]?, input: Bytes?
    }
    /// What is started for it, or nil for nothing. Always just what was asked: only ReleaseKit's own tests put
    /// another in its place, in their own process (Tests/TestGuard), and no setting does.
    nonisolated(unsafe) static var hold: (Asked) -> Asked? = { $0 }

    /// Nil where it couldn't be started, or what it said couldn't be read. HOLDING are descriptors it is
    /// left open, a lock's or the 3 that rk_say writes to.
    static func run(_ path: String, _ arguments: [String], environment: [String: String]? = nil,
                    in folder: String? = nil, input: Input = .nothing, out output: Output = .back, said errors: Output = .back,
                    holding: [Int32] = [], started told: (pid_t) -> Void = { _ in }) -> Answer? {
        var given: Bytes?
        if case .bytes(let bytes) = input { given = bytes }
        guard let asked = hold(Asked(path: path, arguments: arguments, environment: environment, input: given)) else { return nil }
        let (path, arguments, environment) = (asked.path, asked.arguments, asked.environment)
        var ends: [Int32] = []
        defer { for end in ends where end >= 0 { close(end) } }
        /// The place in ENDS of a pipe's two, the reading one first.
        func pair() -> Int? {
            var two: [Int32] = [-1, -1]
            guard pipe(&two) == 0 else { return nil }
            ends += two
            return ends.count - 2
        }
        guard let out = pair(), let said = pair() else { return nil }
        var actions: posix_spawn_file_actions_t?, attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        var feed: (end: Int, bytes: Bytes)?
        switch input {
        case .nothing: posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        case .own: posix_spawn_file_actions_addinherit_np(&actions, 0)
        case .bytes(let bytes):
            guard let given = pair() else { return nil }
            posix_spawn_file_actions_adddup2(&actions, ends[given], 0)
            feed = (given + 1, bytes)
        }
        for (end, number, pipe) in [(output, Int32(1), ends[out + 1]), (errors, 2, ends[said + 1])] {
            switch end {
            case .back: posix_spawn_file_actions_adddup2(&actions, pipe, number)
            case .nowhere: posix_spawn_file_actions_addopen(&actions, number, "/dev/null", O_WRONLY, 0)
            case .own: posix_spawn_file_actions_addinherit_np(&actions, number)
            case .to(let other): posix_spawn_file_actions_adddup2(&actions, other, number)
            case .output: posix_spawn_file_actions_adddup2(&actions, 1, number)
            }
        }
        for end in holding { posix_spawn_file_actions_addinherit_np(&actions, end) }
        if let folder, posix_spawn_file_actions_addchdir_np(&actions, folder) != 0 { return nil }

        // Its own bytes, for a path or a password that is no UTF-8 (RawText).
        func held(_ word: String) -> UnsafeMutablePointer<CChar>? { strdup(RawText.encode(word).map { CChar(bitPattern: $0) } + [0]) }
        var words: [UnsafeMutablePointer<CChar>?] = ([path] + arguments).map(held) + [nil]
        var settings: [UnsafeMutablePointer<CChar>?] = environment.map { $0.map { held("\($0.key)=\($0.value)") } + [nil] } ?? []
        defer { (words + settings).forEach { free($0) } }
        let started = Ending.shared.child { heeded in
            // Nothing else this holds open is the program's, nor is a signal this one heeds ignored there.
            var flags = POSIX_SPAWN_CLOEXEC_DEFAULT, signals = sigset_t()
            if !heeded.isEmpty {
                sigemptyset(&signals)
                heeded.forEach { sigaddset(&signals, $0) }
                posix_spawnattr_setsigdefault(&attributes, &signals)
                flags |= POSIX_SPAWN_SETSIGDEF
            }
            posix_spawnattr_setflags(&attributes, Int16(flags))
            var process = pid_t()
            let status = environment == nil ? posix_spawn(&process, path, &actions, &attributes, &words, environ)
                : posix_spawn(&process, path, &actions, &attributes, &words, &settings)
            return status == 0 ? process : nil
        }
        guard let process = started else { return nil }
        told(process)
        for end in [out + 1, said + 1] + (feed.map { [$0.end - 1] } ?? []) { close(ends[end]); ends[end] = -1 }
        if let feed { _ = fcntl(ends[feed.end], F_SETNOSIGPIPE, 1); _ = fcntl(ends[feed.end], F_SETFL, O_NONBLOCK) }

        // Each pipe is emptied as it fills, or the program would wait for ever to write to the other.
        var answer = Answer(), written = 0, whole = true, piece = Bytes(repeating: 0, count: 1 << 16)
        func finished(_ end: Int) { close(ends[end]); ends[end] = -1 }
        if let feed, feed.bytes.isEmpty { finished(feed.end) }
        while ends[out] >= 0 || ends[said] >= 0 || (feed.map { ends[$0.end] >= 0 } ?? false) {
            var waits = [pollfd(fd: ends[out], events: Int16(POLLIN), revents: 0), pollfd(fd: ends[said], events: Int16(POLLIN), revents: 0),
                         pollfd(fd: feed.map { ends[$0.end] } ?? -1, events: Int16(POLLOUT), revents: 0)]
            guard poll(&waits, 3, -1) >= 0 || errno == EINTR else { whole = false; break }
            for (index, end) in [out, said].enumerated() where ends[end] >= 0 && waits[index].revents != 0 {
                let count = read(ends[end], &piece, piece.count)
                if count > 0 {
                    if index == 0 { answer.out += piece[0..<count] } else { answer.said += piece[0..<count] }
                } else if count == 0 || errno != EINTR {
                    whole = whole && count == 0
                    finished(end)
                }
            }
            if let feed, ends[feed.end] >= 0, waits[2].revents != 0 {
                let count = feed.bytes[written...].withUnsafeBytes { write(ends[feed.end], $0.baseAddress!, $0.count) }
                if count > 0 { written += count }
                // One that reads no more has said what it has to say of that by its status.
                if written == feed.bytes.count || (count < 0 && errno != EAGAIN && errno != EINTR) { finished(feed.end) }
            }
        }
        guard let status = Ending.shared.reaped(process) else { return nil }
        let signal = status & 0x7F
        answer.status = signal == 0 ? (status >> 8) & 0xFF : 128 + signal
        return whole ? answer : nil
    }

    /// Where PATH has NAME.
    static func find(_ name: String, path: String) -> String? {
        // A folder may be entered, which X_OK says too.
        path.split(separator: ":").map { "\($0)/\(name)" }.first(where: Files.isProgram)
    }
}
