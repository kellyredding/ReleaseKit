import Darwin

/// The type, which shares its name with the call.
private typealias Event = Darwin.kevent

/// What a run waits on, all at once: processes ending, signals, a descriptor with something to read, and
/// an output whose reader has gone.
final class Events {
    struct Seen {
        var signals: [Int32] = []
        /// How each watched process ended, where the system says.
        var ended: [pid_t: Int32?] = [:]
        var readable: Set<Int32> = []
        var closedOutput = false
    }

    private let queue = kqueue()
    private var restore: [(Int32, sigaction)] = []

    init() { Descriptors.mine(queue) }
    deinit {
        for (signal, had) in restore { var had = had; sigaction(signal, &had, nil) }
        close(queue)
    }

    private func add(_ identifier: UInt, _ filter: Int32, _ flags: Int32 = 0, _ notes: UInt32 = 0) -> Bool {
        var change = kevent(ident: identifier, filter: Int16(filter), flags: UInt16(EV_ADD | flags), fflags: notes, data: 0, udata: nil)
        return kevent(queue, &change, 1, nil, 0, nil) == 0
    }

    /// Each signal is ignored from here and read as an event, until this goes.
    func listen(_ signals: [Int32]) {
        for number in signals {
            var ignore = sigaction(), had = sigaction()
            ignore.__sigaction_u.__sa_handler = SIG_IGN
            sigaction(number, &ignore, &had)
            restore.append((number, had))
            _ = add(UInt(number), EVFILT_SIGNAL)
        }
    }

    /// False where the process has already gone.
    @discardableResult
    func watch(process pid: pid_t) -> Bool {
        add(UInt(pid), EVFILT_PROC, 0, NOTE_EXIT | UInt32(bitPattern: NOTE_EXITSTATUS))
            || add(UInt(pid), EVFILT_PROC, 0, NOTE_EXIT)
    }

    func watch(input: Int32) { _ = add(UInt(input), EVFILT_READ) }

    /// An output that is a pipe or a socket says when its reader has gone.
    func watch(output: Int32) {
        var stats = stat()
        guard fstat(output, &stats) == 0, [S_IFIFO, S_IFSOCK].contains(stats.st_mode & S_IFMT) else { return }
        _ = add(UInt(output), EVFILT_WRITE, EV_CLEAR)
    }

    func wait(_ seconds: Double) -> Seen {
        var found = Array<Event>(repeating: Event(), count: 32)
        var limit = timespec(tv_sec: Int(max(seconds, 0)), tv_nsec: Int(max(seconds, 0).truncatingRemainder(dividingBy: 1) * 1e9))
        let count = kevent(queue, nil, 0, &found, 32, &limit)
        var seen = Seen()
        for event in found.prefix(max(Int(count), 0)) {
            switch Int32(event.filter) {
            case EVFILT_SIGNAL: seen.signals.append(Int32(event.ident))
            case EVFILT_PROC:
                seen.ended[pid_t(event.ident)] = event.fflags & UInt32(bitPattern: NOTE_EXITSTATUS) != 0 ? Spawn.status(Int32(truncatingIfNeeded: event.data)) : nil as Int32?
            case EVFILT_READ: seen.readable.insert(Int32(event.ident))
            case EVFILT_WRITE where event.flags & UInt16(EV_EOF) != 0: seen.closedOutput = true
            default: break
            }
        }
        return seen
    }
}

/// A line to a descriptor, whole: false once it can't be written, as when its reader has gone.
@discardableResult
func put(_ text: String, to file: Int32) -> Bool {
    let bytes = RawText.encode(text)
    var at = 0
    while at < bytes.count {
        let count = bytes[at...].withUnsafeBytes { Darwin.write(file, $0.baseAddress!, $0.count) }
        if count < 0 { if errno == EINTR { continue }; if errno == EAGAIN { usleep(10_000); continue }; return false }
        at += count
    }
    return true
}

/// Ends this program by SIGNAL, so whoever started it sees that it did.
func end(by signal: Int32) -> Int32 {
    var plain = sigaction()
    plain.__sigaction_u.__sa_handler = SIG_DFL
    sigaction(signal, &plain, nil)
    var open = sigset_t()
    sigemptyset(&open)
    sigaddset(&open, signal)
    sigprocmask(SIG_UNBLOCK, &open, nil)
    if Signals.number(Int(getpid())) { kill(getpid(), signal) }
    return 128 + signal
}
