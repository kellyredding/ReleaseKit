import Darwin

/// A program started to run beside this one. It holds every descriptor the caller holds, but those this
/// program opened for itself (`Descriptors.mine`), and hears every signal, whatever this one ignores.
enum Spawn {
    enum Place {
        case group
        /// A session of its own, so no terminal.
        case session
        /// The group this program is in.
        case here
    }

    struct Failure: Error { let words: String }

    /// PROGRAM is looked for on PATH. Its input is /dev/null, and OUT takes its output and errors. ALONE, it
    /// holds nothing the caller holds but what it is given here.
    static func start(_ words: [String], environment: [String: String], in folder: String? = nil, place: Place,
                      out: Int32? = nil, also: [(from: Int32, to: Int32)] = [], alone: Bool = false) -> Result<pid_t, Failure> {
        guard let program = words.first, let path = program.contains("/") ? program : Programs.find(program, path: environment["PATH"] ?? "/usr/bin:/bin") else {
            return .failure(Failure(words: "\(words.first ?? ""): \(String(cString: strerror(ENOENT)))"))
        }
        guard let asked = Programs.hold(.init(path: path, arguments: Array(words.dropFirst()), environment: environment, input: nil)) else {
            return .failure(Failure(words: "\(program): \(String(cString: strerror(EPERM)))"))
        }
        let environment = asked.environment ?? environment
        var actions: posix_spawn_file_actions_t?, attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        var flags = POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        switch place {
        case .group: flags |= POSIX_SPAWN_SETPGROUP; posix_spawnattr_setpgroup(&attributes, 0)
        case .session: flags |= POSIX_SPAWN_SETSID
        case .here: break
        }
        if alone { flags |= POSIX_SPAWN_CLOEXEC_DEFAULT }
        posix_spawnattr_setflags(&attributes, Int16(flags))
        var every = sigset_t(), none = sigset_t()
        sigfillset(&every)
        sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attributes, &every)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        if let out {
            posix_spawn_file_actions_adddup2(&actions, out, 1)
            posix_spawn_file_actions_adddup2(&actions, out, 2)
        }
        for pair in also { posix_spawn_file_actions_adddup2(&actions, pair.from, pair.to) }
        if let folder, posix_spawn_file_actions_addchdir_np(&actions, folder) != 0 { return .failure(Failure(words: "\(folder) couldn't be entered")) }
        var arguments: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) } + [nil]
        var settings: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (arguments + settings).forEach { free($0) } }
        var process = pid_t()
        let status = posix_spawn(&process, path, &actions, &attributes, &arguments, &settings)
        return status == 0 ? .success(process) : .failure(Failure(words: "\(program): \(String(cString: strerror(status)))"))
    }

    /// How a child ended, as a shell would say it; nil while it runs. This takes its number back.
    static func ended(_ pid: pid_t, wait: Bool = false) -> Int32? {
        var status: Int32 = 0
        while true {
            let found = waitpid(pid, &status, wait ? 0 : WNOHANG)
            if found == pid { return Self.status(status) }
            if found < 0, errno == EINTR { continue }
            // Nothing to wait for is a child that someone else has taken, how it ended unknown.
            return found < 0 ? 127 : nil
        }
    }

    static func status(_ raw: Int32) -> Int32 { raw & 0x7F == 0 ? (raw >> 8) & 0xFF : 128 + (raw & 0x7F) }
}

/// A descriptor of this program's own, which no program it starts is to hold.
enum Descriptors {
    static func mine(_ fd: Int32) { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
    static func free(from first: Int32, below end: Int32) -> Int32? {
        (first..<end).first { fcntl($0, F_GETFD) == -1 }
    }
    /// Input, output and errors each open, on nothing where the caller closed one, so that no file of this
    /// program's takes its place.
    static func standard() {
        for fd in Int32(0)...2 where fcntl(fd, F_GETFD) == -1 { _ = open("/dev/null", O_RDWR) }
    }
}
