import Foundation

/// This account's home folder, from the password database and never from HOME, which a test sandboxes.
enum Home {
    /// Nil where there is none. RK_REAL_HOME stands in for it in ReleaseKit's own tests alone; no app sets it.
    static func account(_ world: World) -> String? {
        let home = world.setting("RK_REAL_HOME") ?? getpwuid(geteuid()).map { String(cString: $0.pointee.pw_dir) }
        return home.flatMap { $0.hasPrefix("/") && Files.isFolder($0) ? $0 : nil }
    }

    /// Whether what is kept under HOME may be read and written: always but under RK_SANDBOX, which every test
    /// sets, and there only where HOME is known to be another folder than this account's own.
    static func mayKeep(_ world: World) -> Bool {
        guard world.setting("RK_SANDBOX") != nil else { return true }
        guard let real = account(world).flatMap(Outside.real), let home = world.setting("HOME").flatMap(Outside.real) else { return false }
        return real != home
    }
}

extension World {
    /// Starts WORDS' program, found on PATH or by its path, in the folder this was started in unless another is
    /// named, with this world's environment unless it is given its own; nil where it couldn't be started.
    func start(_ words: [String], environment given: [String: String]? = nil, in folder: String? = nil, input: Programs.Input = .nothing,
               out: Programs.Output = .back, errors: Programs.Output = .back, holding: [Int32] = []) -> Answer? {
        launch(Start(words: words, environment: given ?? environment, folder: folder ?? self.folder, input: input, out: out, errors: errors, holding: holding))
    }

    /// What it printed, without its last line breaks, or nil where it failed in any way.
    func said(_ words: [String], in folder: String? = nil) -> String? {
        start(words, in: folder).flatMap { $0.status == 0 ? Files.trimmed(RawText.decode($0.out)) : nil }
    }

    /// A program to start, and all it is given.
    struct Start {
        var words: [String], environment: [String: String], folder: String
        var input: Programs.Input, out: Programs.Output, errors: Programs.Output, holding: [Int32]

        func run() -> Answer? {
            guard let path = words[0].contains("/") ? words[0] : Programs.find(words[0], path: environment["PATH"] ?? "/usr/bin:/bin") else { return nil }
            return Programs.run(path, Array(words.dropFirst()), environment: environment, in: folder, input: input, out: out, said: errors, holding: holding)
        }
    }
}
