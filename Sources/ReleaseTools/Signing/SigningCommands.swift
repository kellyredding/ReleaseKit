import Foundation

extension Command {
    /// Signing and its keys, each asked by the script of its name.
    static let signing = [
        Command(name: "sign", run: Signing.command),
        Command(name: "signing-identity", run: SigningIdentity.command),
        Command(name: "keystore", run: KeystoreBuild.command),
        Command(name: "keystore-new", run: NewKeystore.command),
        Command(name: "keystore-fingerprint", run: Keytool.command),
        Command(name: "signing-ask", run: SigningAsk.command),
    ]
}

/// What a shell says of its settings, once, and what is set there in answer: for a script of an app's own, which
/// runs on without the program. It has no hooks.
final class ToldShell: AppShell {
    private var values: [String: String]
    /// Each name set, in order, as it was set last.
    private(set) var answer: [(name: String, value: String)] = []
    var ended: Bool { false }

    init(_ values: [String: String]) { self.values = values }

    func values(_ names: [String]) -> [String: String] { values.filter { names.contains($0.key) } }
    func set(_ name: String, _ value: String, exported: Bool) {
        values[name] = value
        answer.removeAll { $0.name == name }
        answer.append((name, value))
    }
    func unset(_ name: String) { values[name] = nil }
    func defines(_ hook: String) -> Bool { false }
    func run(_ hook: String, _ arguments: [String], _ place: AppHalf.Place, input: AppHalf.Stream, output: AppHalf.Stream, errors: AppHalf.Stream) throws -> Int32 { throw AppHalf.Gone() }
}

/// `releasekit signing-ask WHAT WHO ROOT`, asked by scripts/signing-env.sh: the settings on its input, a name
/// and its value each ended by a NUL, then "end"; each name to set and its value the same way, or 2 with why on
/// stderr.
enum SigningAsk {
    static func command(_ words: [String], _ world: World) -> Int32 {
        guard words.count == 3, let input = world.input() else { return 2 }
        let given = input.split(separator: 0, omittingEmptySubsequences: false).dropLast().map { RawText.decode(Bytes($0)) }
        // One cut short names less than it holds.
        guard given.last == "end", given.count % 2 == 1 else { return 2 }
        var values: [String: String] = [:]
        for at in stride(from: 0, to: given.count - 1, by: 2) { values[given[at]] = given[at + 1] }
        let shell = ToldShell(values), who = words[1]
        do {
            try answer(words[0], shell, who: who, root: words[2].isEmpty ? nil : words[2], world)
            return Command.write(shell.answer.map { "\($0.name)\0\($0.value)\0" }.joined(), to: 1) ? 0 : 2
        } catch {
            if let stop = error as? Stop { Command.write("\(who): \(stop.words)\n", to: 2) }
            return 2
        }
    }

    static func answer(_ what: String, _ shell: AppShell, who: String, root: String?, _ world: World) throws {
        func read() throws -> SigningSettings { try SigningSettings.read(shell, root: root, who: who, home: world.environment["HOME"]) }
        func set(_ name: String, _ value: String) throws { try shell.set(name, value, exported: false) }
        switch what {
        case "settings": _ = try read()
        case "pin": try set("RK_RELEASE_SHA1", try read().pin(folder: world.folder))
        case "place":
            let item = try read().place(shell, who: who).item
            try set("RK_SIGNING_VAULT", item.vault)
            try set("RK_SIGNING_TITLE", item.title)
        case "account": _ = try SigningSettings.account(shell, try shell.values(["RK_SIGNING_OP_ACCOUNT_VAR"]))
        default:
            guard let use = KeystoreSettings.Use(rawValue: what) else { throw Stop("it is asked by scripts/signing-env.sh alone") }
            let item = try KeystoreSettings.read(shell, for: use, who: who).item
            try set("RK_ITEM_VAULT", item?.vault ?? "")
            try set("RK_ITEM_TITLE", item?.title ?? "")
        }
    }
}
