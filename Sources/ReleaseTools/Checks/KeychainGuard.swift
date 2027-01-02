import Darwin
import Foundation

/// The user's keychain search list, as a check reads it before and after it runs a command. It is only ever
/// read here, and nothing is put back: what changed it is to be found.
struct KeychainGuard {
    let login: String
    /// The list, or nil where it couldn't be read.
    let read: () -> String?

    /// What is wrong once WHAT has run, a line each; none when the list is as it was BEFORE.
    func faults(before: String, after: String?, what: String) -> [String] {
        guard let after else { return ["the keychain search list couldn't be read after \(what) ran."] }
        var faults: [String] = []
        if after != before { faults.append("the keychain search list changed while \(what) ran.") }
        if !after.contains("\"\(login)\"") { faults.append("the keychain search list doesn't name \(login) after \(what) ran.") }
        return faults
    }

    /// `keychain-list-guard COMMAND [ARG...]`: the command's status when the list is as it was, 1 when it
    /// isn't, and 2 for usage. RUN gives how the command ended.
    func run(_ words: [String], _ run: ([String]) -> Int32?) -> Outcome {
        func say(_ lines: [String]) -> String { lines.map { "keychain-list-guard: \($0)\n" }.joined() }
        guard let before = read() else { return Outcome(status: 1, err: say(["the keychain search list couldn't be read, so nothing was run"])) }
        guard let status = run(words) else { return Outcome(status: 127, err: say(["\(words[0]) couldn't be started"])) }
        let after = read(), faults = faults(before: before, after: after, what: words.joined(separator: " "))
        guard !faults.isEmpty else { return Outcome(status: status) }
        return Outcome(status: 1, err: say(faults) + "Before:\n\(before)\nAfter:\n\(after ?? "")\nNothing was changed back: put the list right by hand.\n")
    }

    static func command(_ words: [String], _ world: World) -> Int32 {
        guard !words.isEmpty else { return Command.say(Outcome(status: 2, err: "usage: keychain-list-guard COMMAND [ARG...]\n")) }
        // It goes on for as long as the command does, whose stop takes the time it takes.
        Ending.shared.patience = .infinity
        return Ending.shared.command { watched(words, security(world), world) }
    }

    private static func watched(_ words: [String], _ security: String, _ world: World) -> Int32 {
        func run(_ words: [String]) -> Int32? {
            guard let path = words[0].contains("/") ? words[0] : Programs.find(words[0], path: world.environment["PATH"] ?? "/usr/bin:/bin") else { return nil }
            return Programs.run(path, Array(words.dropFirst()), input: .own, out: .own, said: .own, holding: (3..<256).filter { fcntl($0, F_GETFD) >= 0 })?.status
        }
        guard access(security, X_OK) == 0 else {
            // A word in the environment for what isn't there would have any check go by unwatched.
            guard world.setting("RK_GUARD_SECURITY") == nil else {
                Command.write("keychain-list-guard: RK_GUARD_SECURITY names \(security), which can't be run, so nothing was run\n", to: 2)
                return 1
            }
            Command.write("keychain-list-guard: there's no \(security), so the keychain search list isn't watched\n", to: 2)
            return run(words) ?? 127
        }
        return Command.say(KeychainGuard(world).run(words, run))
    }

    /// RK_GUARD_SECURITY stands in for it in ReleaseKit's own tests alone.
    static func security(_ world: World) -> String { world.setting("RK_GUARD_SECURITY") ?? "/usr/bin/security" }

    /// The real one, of the home this world has.
    init(_ world: World) {
        let security = Self.security(world)
        login = "\(world.environment["HOME"] ?? "")/Library/Keychains/login.keychain-db"
        read = { world.program([security, "list-keychains", "-d", "user"], nil).flatMap { $0.status == 0 ? $0.text : nil } }
    }
    init(login: String, read: @escaping () -> String?) { (self.login, self.read) = (login, read) }
}
