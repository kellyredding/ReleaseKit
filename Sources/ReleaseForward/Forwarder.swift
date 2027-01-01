import Foundation

/// An app's `update` and `doctor`, each handed to the `releasekit-update` beside its program through
/// ReleaseKit's own forwarder (README.md, "A Swift program").
public struct Forwarder: Sendable {
    /// The word bash comes back to the program with for its own checks, ReleaseKit's status after it.
    static let entry = "doctor-own-checks"

    let app: String
    let checks: (@Sendable () -> [DoctorCheck])?

    /// `app` is the name ReleaseKit's lines give the app: its `RK_DISPLAY_NAME`, or else its `RK_TOOL`.
    /// A program with `checks` calls `ownChecks()` before it reads its arguments itself.
    public init(app: String, checks: (@Sendable () -> [DoctorCheck])? = nil) {
        self.app = app
        self.checks = checks
    }

    /// Becomes bash, which runs the update with `words`, the ones after the command, as they are.
    /// Returns, with 1, only when bash can't be started, which it has then said.
    public func update(_ words: [String]) -> Int32 {
        become(arguments("update", words))
    }

    /// Becomes bash, which runs ReleaseKit's checks with `words` and then comes back for the program's
    /// own. Returns as `update` does.
    public func doctor(_ words: [String]) -> Int32 {
        become(arguments("doctor", words))
    }

    /// Prints the program's own checks when `arguments`, the words after its name, are what bash comes
    /// back with, and returns the status to exit with. Nil for any other command.
    public func ownChecks(_ arguments: [String] = Array(CommandLine.arguments.dropFirst())) -> Int32? {
        ownChecks(arguments) { print($0) }
    }

    func ownChecks(_ arguments: [String], say: (String) -> Void) -> Int32? {
        guard let checks, arguments.first == Self.entry else { return nil }
        var made = checks()
        if made.isEmpty { made = [.off("\(app)'s own checks printed no checks")] }
        say("")
        for check in made { say(check.line) }
        let status = arguments.dropFirst().first.flatMap { Int32($0) } ?? 1
        guard status == 0 else { return status }
        return made.contains { $0.level == .off } ? 1 : 0
    }

    static var program: String { Bundle.main.executablePath ?? CommandLine.arguments[0] }

    /// bash's words after its own name.
    func arguments(_ command: String, _ words: [String], program: String = Self.program) -> [String] {
        let own = command == "doctor" && checks != nil ? ["--own-checks", Self.entry] : []
        return ["-c", forwarderScript, "releasekit-forward", command] + own + [app, program] + words
    }

    func become(_ arguments: [String], bash: String = "/bin/bash") -> Int32 {
        var words: [UnsafeMutablePointer<CChar>?] = ([bash] + arguments).map { strdup($0) } + [nil]
        defer { words.forEach { free($0) } }
        // An exec drops what stdout still buffers.
        fflush(stdout)
        // It keeps this thread's blocked signals and an ignored SIGPIPE, and bash can undo neither.
        // MEASURED: a Swift worker thread blocks every signal, and a TERM then never ended the helper.
        var none = sigset_t()
        var blocked = sigset_t()
        sigemptyset(&none)
        pthread_sigmask(SIG_SETMASK, &none, &blocked)
        let onPipe = signal(SIGPIPE, SIG_DFL)
        execv(bash, &words)
        signal(SIGPIPE, onPipe)
        pthread_sigmask(SIG_SETMASK, &blocked, nil)
        fputs(forwarderNoBash.replacingOccurrences(of: "%s", with: app), stderr)
        return 1
    }
}

/// One of an app's own checks, for its doctor. Only `off` makes the doctor exit other than 0.
public struct DoctorCheck: Sendable, Equatable {
    enum Level: String { case ok, info, warn, off }

    let level: Level
    let text: String

    public static func ok(_ text: String) -> DoctorCheck { DoctorCheck(level: .ok, text: text) }
    public static func info(_ text: String) -> DoctorCheck { DoctorCheck(level: .info, text: text) }
    public static func warn(_ text: String) -> DoctorCheck { DoctorCheck(level: .warn, text: text) }
    public static func off(_ text: String) -> DoctorCheck { DoctorCheck(level: .off, text: text) }

    /// ReleaseKit's line form, which `--json` is read from. Always one line: a second could read as a
    /// check of its own.
    var line: String {
        let words = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        return level.rawValue.padding(toLength: 5, withPad: " ", startingAt: 0)
            + words.filter { !$0.isEmpty }.joined(separator: " ")
    }
}
