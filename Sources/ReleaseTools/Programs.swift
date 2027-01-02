import Darwin

/// What a program said, and how it ended.
struct Answer {
    var status: Int32 = 0
    var out = Bytes()
    var said = Bytes()
}

/// A program this one starts. None is given this one's own input, and what it says goes back to who
/// asked, since git's words can hold a private name. MEASURED (Swift 6.4.4): Foundation's Process finds
/// out some 70 ms late that a program has ended, which is most of a git's time.
enum Programs {
    enum Input { case nothing, bytes(Bytes) }

    /// Nil where it couldn't be started, or what it said couldn't be read.
    static func run(_ path: String, _ arguments: [String], environment: [String: String]? = nil,
                    in folder: String? = nil, input: Input = .nothing) -> Answer? {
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
        // Nothing else this holds open is the program's.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
        var feed: (end: Int, bytes: Bytes)?
        switch input {
        case .nothing: posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        case .bytes(let bytes):
            guard let given = pair() else { return nil }
            posix_spawn_file_actions_adddup2(&actions, ends[given], 0)
            feed = (given + 1, bytes)
        }
        posix_spawn_file_actions_adddup2(&actions, ends[out + 1], 1)
        posix_spawn_file_actions_adddup2(&actions, ends[said + 1], 2)
        if let folder, posix_spawn_file_actions_addchdir_np(&actions, folder) != 0 { return nil }

        var words: [UnsafeMutablePointer<CChar>?] = ([path] + arguments).map { strdup($0) } + [nil]
        var settings: [UnsafeMutablePointer<CChar>?] = environment.map { $0.map { strdup("\($0.key)=\($0.value)") } + [nil] } ?? []
        defer { (words + settings).forEach { free($0) } }
        var process = pid_t()
        let started = environment == nil ? posix_spawn(&process, path, &actions, &attributes, &words, environ)
            : posix_spawn(&process, path, &actions, &attributes, &words, &settings)
        guard started == 0 else { return nil }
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
        var status: Int32 = 0
        while waitpid(process, &status, 0) < 0 { guard errno == EINTR else { return nil } }
        let signal = status & 0x7F
        answer.status = signal == 0 ? (status >> 8) & 0xFF : 128 + signal
        return whole ? answer : nil
    }

    /// Where PATH has NAME.
    static func find(_ name: String, path: String) -> String? {
        path.split(separator: ":").map { "\($0)/\(name)" }.first { access($0, X_OK) == 0 }
    }
}
