import Foundation

/// op, the 1Password CLI, as making a key uses it. It has the terminal's own input where it isn't given
/// another, as it may ask the person for something, and nothing private is ever one of its words.
struct OnePassword {
    let account: String, world: World

    /// What it printed with these words, or nil where it failed, its own error on the terminal.
    func said(_ words: [String], input: Programs.Input = .own) -> Bytes? {
        world.start(["op"] + words, input: input, errors: .own).flatMap { $0.status == 0 ? $0.out : nil }
    }

    // MARK: - Whether an item is there

    enum Taken: Equatable {
        case no
        case yes(archived: Bool)
        /// Why it can't be told.
        case unknown(String)
    }

    /// Whether 1Password has an item titled TITLE in VAULT, or anywhere where none is given, asked before
    /// something new is made under that name.
    ///
    /// op exits 1 whatever went wrong, and 1Password documents none of its words, so no one answer proves there is
    /// none: `op item get` must say "isn't an item", and `op item list`, which is documented to return every item
    /// the account can read, must succeed and name no such title, in any case of its letters. OBSERVED (a report
    /// of op 2.31.1's): `op item get` says so of an item that is there, too new for it to find by name. Both are
    /// asked for the Archive's too, which 1Password leaves out unless told: what is there signed something.
    func taken(_ title: String, vault: String?) -> Taken {
        let place = ["--account", account] + (vault.map { ["--vault", $0] } ?? [])
        /// Nil with why in the other.
        func listed(_ more: [String]) -> (Bool?, String) {
            guard let answer = world.start(["op", "item", "list"] + place + more + ["--format", "json"], input: .own), answer.status == 0 else { return (nil, "op couldn't list the items there") }
            guard let found = Self.names(title, answer.out) else { return (nil, "op's list of the items there couldn't be read") }
            return (found, "")
        }
        guard let got = world.start(["op", "item", "get", title] + place + ["--include-archive"], input: .own) else { return .unknown("op couldn't be started") }
        if got.status != 0 {
            let said = Files.trimmed(RawText.decode(got.said)).components(separatedBy: "\n").last ?? ""
            guard said.contains("isn't an item") else { return .unknown("op said: \(said.isEmpty ? "nothing" : said)") }
            let (found, why) = listed(["--include-archive"])
            guard let found else { return .unknown(why) }
            if !found { return .no }
        }
        return .yes(archived: listed(["--include-archive"]).0 == true && listed([]).0 == false)
    }

    /// Whether LIST, what `op item list` printed, names TITLE; nil where it is no list. Nothing at all is an
    /// empty one.
    static func names(_ title: String, _ list: Bytes) -> Bool? {
        if Files.trimmed(RawText.decode(list)).isEmpty { return false }
        guard let items = json(list) as? [[String: Any]] else { return nil }
        return items.contains { ($0["title"] as? String ?? "").lowercased() == title.lowercased() }
    }
    static func json(_ bytes: Bytes) -> Any? { try? JSONSerialization.jsonObject(with: Data(bytes), options: .fragmentsAllowed) }

    // MARK: - A new item

    /// 1Password's own Password template, filled in, and the field its password is in; nil where it has none.
    static func filled(_ template: Bytes, title: String, password: String, note: String = "", tags: [String]? = nil) -> (item: Bytes, field: String)? {
        guard var all = json(template) as? [String: Any], var fields = all["fields"] as? [[String: Any]],
              let secret = fields.first(where: { $0["purpose"] as? String == "PASSWORD" })?["id"] as? String, !secret.isEmpty else { return nil }
        for at in fields.indices {
            switch fields[at]["purpose"] as? String {
            case "PASSWORD": fields[at]["value"] = password
            case "NOTES" where !note.isEmpty: fields[at]["value"] = note
            default: break
            }
        }
        all["title"] = title
        all["fields"] = fields
        if let tags { all["tags"] = tags }
        return (try? JSONSerialization.data(withJSONObject: all)).map { (Bytes($0), secret) }
    }

    /// Where 1Password says it put an item.
    struct Made: Equatable { var id: String, vault: String, vaultID: String }
    static func made(_ said: Bytes) -> Made? {
        guard let all = json(said) as? [String: Any], let vault = all["vault"] as? [String: Any], let id = all["id"] as? String,
              let name = vault["name"] as? String, let number = vault["id"] as? String, ![id, name, number].contains("") else { return nil }
        return Made(id: id, vault: name, vaultID: number)
    }
}

/// What makes a key, for the script it is asked from, whose name is in front of every line.
struct KeyMaker {
    let who: String, shell: AppShell
    var world: World

    init(_ who: String, _ shell: AppShell, scripts: String, _ world: World) throws {
        (self.who, self.shell, self.world) = (who, shell, world)
        // As the shell has them now.
        for (name, value) in try shell.values(["PATH", "HOME", "TMPDIR", "JAVA_HOME"]) { self.world.environment[name] = value }
        try SigningKey.load(shell, scripts: scripts)
    }

    func needs(_ command: String, _ what: String) throws {
        let found = command.contains("/") ? Files.isProgram(command) : Programs.find(command, path: world.environment["PATH"] ?? "") != nil
        if !found { throw Stop(what) }
    }

    /// A folder for a new key, gone however the command ends: a line that can't be written, to a closed terminal say,
    /// would else end it there and then, with the key left behind.
    func folder(_ name: String, _ complain: @escaping (String) -> Void) throws -> String {
        let pipes = signal(SIGPIPE, SIG_IGN), folder: String
        do { folder = world.path(try Files.scratch(name, world.environment)) } catch { signal(SIGPIPE, pipes); throw error }
        Ending.shared.add {
            SigningKey.remove(folder, complain)
            signal(SIGPIPE, pipes)
        }
        return folder
    }

    /// Waits for 1Password to approve this shell, then refuses an item already there: HARM is what a second one
    /// would do.
    func holdNew(_ title: String, account: String, vault: String?, quoted: String, harm: String) throws {
        guard try shell.run("rk_wait_for_op", [who], .answer, input: .own, output: .own, errors: .own) == 0 else { throw Stop("") }
        switch OnePassword(account: account, world: world).taken(title, vault: vault) {
        case .no: return
        case .yes(let archived): throw Stop("\(quoted) already exists\(archived ? ", in 1Password's Archive, where it can be restored" : ""). \(harm)")
        case .unknown(let why): throw Stop("1Password couldn't say whether \"\(title)\" exists already, so nothing was made: \(why)")
        }
    }
}
