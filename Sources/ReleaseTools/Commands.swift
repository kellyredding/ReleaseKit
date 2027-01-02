import Foundation

/// ReleaseKit's program: a subcommand for each thing a script of the kit's has it decide. A script starts
/// it through scripts/program.sh and hands it its app's half in the environment.
///
/// A new one is a file of its own with a type that takes plain values and a World, and a line in `all`.
public struct Command {
    public let name: String
    /// Its words after its name, what it may ask, and its exit status.
    let run: ([String], World) -> Int32

    public static let all = [
        Command(name: "check-disclosure") { arguments, world in
            guard let root = arguments.first, let half = ShellHalf(world.environment["RK_DISCLOSURE_HALF"]) else {
                return say(CheckDisclosure.refused(Refusal("it ended partway, so nothing is proved clean")))
            }
            return say(CheckDisclosure(half: .init(half), world: world, root: root).run(Array(arguments.dropFirst())))
        },
        Command(name: "git-hook") { arguments, world in
            guard arguments.count > 1, let half = ShellHalf(world.environment["RK_HOOK_HALF"]) else {
                write("\(arguments.dropFirst().first ?? "git-hook"): refused; the hook ended partway\n", to: 2)
                return 2
            }
            guard let choices = try? Choices(at: arguments[0]), case let faults = choices.faults(who: arguments[1]), faults.isEmpty else {
                let faults = (try? Choices(at: arguments[0]))?.faults(who: arguments[1]) ?? ["\(arguments[1]): releasekit.conf couldn't be read"]
                write(faults.map { $0 + "\n" }.joined(), to: 2)
                return 2
            }
            let settings = GitHook.Settings(root: arguments[0], half, disclosure: ShellHalf(world.environment["RK_DISCLOSURE_HALF"]),
                                            mainAllowed: choices[.main_commits] == "allowed")
            return GitHook(settings: settings, world: world, say: { write($0 + "\n", to: 2) }, hand: { write($0, to: 1) })
                .run(Array(arguments.dropFirst()))
        },
        Command(name: "approval") { arguments, world in say(Approval.run(arguments, world, terminal: Approval.terminal)) },
    ] + runners + checks

    /// The program itself. Usage: the words it was started with, its own name first
    public static func main(_ words: [String]) -> Int32 {
        guard words.count > 1, let command = all.first(where: { $0.name == words[1] }) else {
            write("usage: releasekit \(all.map(\.name).joined(separator: " | ")) …\n", to: 2)
            return 2
        }
        return command.run(Array(words.dropFirst(2)), .real)
    }

    private static func say(_ outcome: Outcome) -> Int32 {
        let whole = write(outcome.out, to: 1)
        write(outcome.err, to: 2)
        // A find no one could be told of is no pass, and neither is a "clean" that never got there.
        return whole ? outcome.status : 2
    }

    @discardableResult
    static func write(_ text: String, to file: Int32) -> Bool {
        let bytes = RawText.encode(text)
        var at = 0
        while at < bytes.count {
            let count = bytes[at...].withUnsafeBytes { Darwin.write(file, $0.baseAddress!, $0.count) }
            if count < 0 { if errno == EINTR { continue }; return false }
            at += count
        }
        return true
    }
}
