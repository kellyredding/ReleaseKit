import Foundation

/// The self-signed identity that signs an app's releases, which lives only in 1Password: `releasekit
/// signing-identity SCRIPTS ROOT create|show|pin`, asked by scripts/signing-identity.
struct SigningIdentity {
    static let who = "bin/signing-identity"
    private static let harm = "A new identity would have macOS treat every release as a new program, announcing its background items again."

    let shell: AppShell, scripts: String, root: String, world: World
    let say: (String) -> Void, complain: (String) -> Void

    static func command(_ words: [String], _ world: World) -> Int32 {
        AppHalf.command(who, world) { half in
            guard words.count >= 2 else { throw Refusal("it is asked by scripts/signing-identity alone") }
            return try SigningIdentity(shell: half, scripts: words[0], root: words[1], world: world, say: { Command.write($0, to: 1) },
                                       complain: { Command.write($0, to: 2) }).run(Array(words.dropFirst(2)))
        }
    }

    func run(_ words: [String]) throws -> Int32 {
        do { return try answer(words) } catch let stop as Stop {
            if !stop.words.isEmpty { complain("\(Self.who): \(stop.words)\n") }
            return stop.status
        }
    }

    private func answer(_ words: [String]) throws -> Int32 {
        do { try AppRoot(scripts: scripts).held(told: root) } catch let refusal as Refusal { throw Stop(refusal.words, status: 2) }
        let settings = try SigningSettings.read(shell, root: root, who: Self.who, home: world.environment["HOME"])
        for name in ["RK_TOOL", "RK_IDENTITY", "RK_SIGNING_OP_ACCOUNT_VAR", "RK_SIGNING_OP_ITEM_VAR"] where settings[name].isEmpty { throw Stop("the app sets no \(name)", status: 2) }
        switch words.first ?? "" {
        case "create", "show": break
        case "pin":
            // For an enrolment line or a test, from the app's settings alone.
            say("\(try settings.pin(folder: world.folder))\n")
            return 0
        case "-h", "--help":
            say(Self.usage(settings))
            return 0
        default:
            say(Self.usage(settings))
            return 2
        }

        let named = settings["RK_CERTIFICATE"], certificate = named.isEmpty || words[0] != "create" ? nil : named.hasPrefix("/") ? named : "\(root)/\(named)"
        if let certificate, Files.kind(certificate) != nil { throw Stop("the certificate \(named) is already there, pinning the identity this app has. \(Self.harm)") }
        let account = try SigningSettings.account(shell, settings.values), variable = settings["RK_SIGNING_OP_ITEM_VAR"]
        guard SigningSettings.isVariable(variable) else { throw Stop("RK_SIGNING_OP_ITEM_VAR must be the name of a variable", status: 2) }
        // Unset, it is the item to be made.
        let item = try shell.value(variable).flatMap { $0.isEmpty ? nil : $0 }.map { try SigningSettings.Item.read(variable, $0) }
        let title = item?.title ?? settings["RK_IDENTITY"], place = ["--account", account] + (item.map { ["--vault", $0.vault] } ?? [])

        let maker = try KeyMaker(Self.who, shell, scripts: scripts, world)
        try maker.needs("op", "the 1Password CLI (op) is not installed.")
        if words[0] == "show" {
            guard try shell.run("rk_wait_for_op", [Self.who], .answer, input: .own, output: .own, errors: .own) == 0 else { return 1 }
            guard let shown = maker.world.start(["op", "item", "get", title] + place + ["--fields", "label=sha1"], input: .own, errors: .own) else { throw Stop("op couldn't be started.") }
            say(RawText.decode(shown.out))
            return shown.status
        }
        try maker.holdNew(title, account: account, vault: item?.vault, quoted: "\"\(title)\"", harm: Self.harm)
        try create(settings, title: title, account: account, place: place, variable: variable, certificate: certificate, named: named, maker)
        return 0
    }

    private func create(_ settings: SigningSettings, title: String, account: String, place: [String], variable: String, certificate: String?, named: String, _ maker: KeyMaker) throws {
        let op = OnePassword(account: account, world: maker.world), identity = settings["RK_IDENTITY"], app = Names.app(settings.values)
        let file = "\(try Scratch.folder("releasekit-identity", maker.world.environment))/signing.p12"
        let password = NewPassword.hex(24)
        let made = try Self.make(identity, password: password, file: file, maker.world)

        guard let template = op.said(["item", "template", "get", "Password", "--account", account]) else { throw Stop("op couldn't get the Password template.") }
        guard let filled = OnePassword.filled(template, title: title, password: password) else { throw Stop("1Password's Password template has no password field.") }
        // In op's assignments a dot parts section from field, so `signing.p12[file]` is field p12 in section
        // signing, read back as ITEM/signing/p12. With no --vault, op uses the account's built-in one.
        guard let said = op.said(["item", "create"] + place + [
            "--format", "json", "-", "sha1[text]=\(made.sha1)", "common name[text]=\(identity)",
            "notes[text]=Self-signed code-signing identity for \(app) releases (bin/release). Losing it means a new certificate, and every release after it treated by macOS as a new program.",
            "signing.p12[file]=\(file)"], input: .bytes(filled.item)) else { throw Stop("op couldn't create \"\(title)\".") }
        guard let stored = OnePassword.made(said) else { throw Stop("op created \"\(title)\" but did not say in which vault.") }
        let back = op.said(["item", "get", title, "--account", account, "--vault", stored.vaultID, "--fields", "label=sha1"]).map { Files.trimmed(RawText.decode($0)) } ?? ""
        guard back == made.sha1 else { throw Stop("stored SHA-1 (\(back)) does not match the new identity (\(made.sha1)).") }

        say("Stored \"\(title)\" in the vault \(stored.vault). SHA-1: \(made.sha1)\n\nNext:\n  1. In your shell profile: export \(variable)='op://\(stored.vault)/\(title)'\n")
        guard let certificate else {
            say("  2. Pin it as \(settings["RK_PIN_WHERE"]), in a commit: \(made.sha1)\n")
            return
        }
        do {
            try Files.makeFolder((certificate as NSString).deletingLastPathComponent)
            try Files.put(certificate, made.certificate, mode: 0o644)
        } catch { throw Stop("the identity is stored, but its certificate couldn't be written to \(named).") }
        say("  2. Commit \(named), the certificate it pins: \(made.sha1)\n")
    }

    /// A new identity named NAME, in FILE, a PKCS12 that PASSWORD opens. Its key is in no other file, and no
    /// program's argument holds the password.
    static func make(_ name: String, password: String, file: String, days: Int = 3650, _ world: World) throws -> (certificate: Bytes, sha1: String) {
        let none = Stop("openssl made no identity, so nothing was stored."), openssl = "/usr/bin/openssl"
        guard let both = world.start([openssl, "req", "-x509", "-newkey", "rsa:3072", "-nodes", "-keyout", "/dev/stdout", "-out", "/dev/stdout", "-days", "\(days)",
                                      "-subj", "/CN=\(name)", "-addext", "keyUsage=critical,digitalSignature", "-addext", "extendedKeyUsage=critical,codeSigning",
                                      "-addext", "basicConstraints=critical,CA:false"]), both.status == 0,
              let certificate = certificate(both.out), let sha1 = Pin.sha1(der: certificate) else { throw none }
        // The key and the certificate take its input, so the password comes by a pipe of its own.
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else { throw none }
        defer { close(ends[0]) }
        let line = Bytes("\(password)\n".utf8), written = write(ends[1], line, line.count)
        close(ends[1])
        guard written == line.count, world.start([openssl, "pkcs12", "-export", "-out", file, "-passout", "fd:\(ends[0])", "-name", name],
                                                 input: .bytes(both.out), holding: [ends[0]])?.status == 0,
              (try? Files.read(file))?.isEmpty == false else { throw none }
        return (certificate, sha1)
    }
    /// The certificate in TEXT, as its own bytes.
    static func certificate(_ text: Bytes) -> Bytes? {
        let parts = RawText.decode(text).components(separatedBy: "-----BEGIN CERTIFICATE-----")
        guard parts.count == 2, let end = parts[1].range(of: "-----END CERTIFICATE-----") else { return nil }
        return Data(base64Encoded: String(parts[1][..<end.lowerBound]), options: .ignoreUnknownCharacters).map { Bytes($0) }
    }

    static func usage(_ settings: SigningSettings) -> String {
        """
        Manages the self-signed identity that signs \(Names.app(settings.values))'s releases, "\(settings["RK_IDENTITY"])".
        It lives only in 1Password; nothing is kept in a keychain or on disk.

        Usage: bin/signing-identity create|show|pin

          create  Make the identity and store it in 1Password. Refuses if it exists.
                  Prints the item to set \(settings["RK_SIGNING_OP_ITEM_VAR"]) to, and the SHA-1 to pin.
          show    Print its SHA-1, read from 1Password.
          pin     Print the SHA-1 this app pins, from its settings, with no 1Password.

        Two variables, set in your own shell profile, never in a repository:

          \(settings["RK_SIGNING_OP_ACCOUNT_VAR"])  the 1Password account to use: its sign-in address
              or account ID (op --account). Needed.
          \(settings["RK_SIGNING_OP_ITEM_VAR"])  the identity's item, op://VAULT/ITEM. Unset, create
              makes "\(settings["RK_IDENTITY"])" in the account's built-in vault, and show looks for
              that title in every vault.

        Run it from a real terminal: 1Password's approval does not reach a shell
        without one, such as an agent's.

        """
    }
}
