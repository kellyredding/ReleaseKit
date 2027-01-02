import Foundation

/// A release key for a build for another platform, a PKCS12 keystore kept in 1Password beside its password, as
/// the app's signing identity is: the settings of what builds with one, and of what makes one.
struct KeystoreSettings {
    enum Use: String { case build, throwaway, make }

    static let names = ["RK_KEYSTORE_ALIAS", "RK_KEYSTORE_FILE_VAR", "RK_KEYSTORE_PASSWORD_VAR", "RK_KEYSTORE_SIGNING_NAME", "RK_KEYSTORE_LABEL", "RK_KEYSTORE_CERT_SHA256",
                        "RK_KEYSTORE_ITEM_VAR", "RK_KEYSTORE_TITLE", "RK_KEYSTORE_DNAME", "RK_KEYSTORE_NOTE", "RK_KEYSTORE_TAGS", "RK_SIGNING_OP_ACCOUNT_VAR"]

    var values: [String: String]
    var account = ""
    /// Nil for one to be made in the account's built-in vault, and for a throwaway key.
    var item: SigningSettings.Item?
    subscript(name: String) -> String { values[name] ?? "" }

    /// The ones USE needs, or each that is unset or malformed, WHO in front of each, and never a value.
    static func read(_ shell: AppShell, for use: Use, who: String) throws -> KeystoreSettings {
        var settings = KeystoreSettings(values: try shell.values(names)), missing: [String] = []
        func need(_ name: String, _ what: String, _ fits: (String) -> Bool = { _ in true }) {
            if settings[name].isEmpty { missing.append("the app sets no \(name)") } else if !fits(settings[name]) { missing.append("\(name) must be \(what)") }
        }
        func asked(_ ask: () throws -> Void) throws { do { try ask() } catch let stop as Stop { missing.append(stop.words) } }

        need("RK_KEYSTORE_ALIAS", "a keystore alias: letters, digits, '_', '.' or '-'") { $0.utf8.allSatisfy { $0.isWordByte || $0 == 0x2E || $0 == 0x2D } }
        if use != .make {
            for name in ["RK_KEYSTORE_FILE_VAR", "RK_KEYSTORE_PASSWORD_VAR"] {
                need(name, "the name of a variable", SigningSettings.isVariable)
                if settings[name].hasPrefix("OP_") { missing.append("\(name) must not name an OP_ variable: the build is given none") }
            }
        }
        if use == .build {
            need("RK_KEYSTORE_SIGNING_NAME", "the signing's name")
            need("RK_KEYSTORE_LABEL", "what is signed")
            let pin = settings["RK_KEYSTORE_CERT_SHA256"]
            if pin.isEmpty {
                missing.append("no release key is pinned: RK_KEYSTORE_CERT_SHA256 is empty.\n  Pin the SHA-256 printed when the key was made, lower case without colons, in a commit.")
            } else if pin.utf8.count != 64 || !pin.utf8.allSatisfy({ $0.isDigit || (0x61...0x66).contains($0) }) {
                missing.append("RK_KEYSTORE_CERT_SHA256 is not a SHA-256 in lower case without colons.")
            }
        }
        if use != .throwaway {
            try asked { settings.account = try SigningSettings.account(shell, settings.values) }
            try asked {
                let variable = settings["RK_KEYSTORE_ITEM_VAR"]
                guard !variable.isEmpty else { throw Stop("the app sets no RK_KEYSTORE_ITEM_VAR") }
                guard SigningSettings.isVariable(variable) else { throw Stop("RK_KEYSTORE_ITEM_VAR must be the name of a variable") }
                let value = try shell.value(variable) ?? ""
                if use == .make, value.isEmpty { need("RK_KEYSTORE_TITLE", "the new item's title") } else {
                    settings.item = try SigningSettings.Item.read(variable, value, maker: "the script that makes the key")
                }
            }
        }
        if use == .make { need("RK_KEYSTORE_DNAME", "the new key's subject, CN=…") { $0.hasPrefix("CN=") } }
        guard missing.isEmpty else { throw Stop(missing.joined(separator: "\n\(who): "), status: 2) }
        return settings
    }
}

/// keytool, JAVA_HOME's when that is set, else the one on PATH. A password reaches it through its environment,
/// never its arguments.
struct Keytool {
    let world: World, alias: String
    var path: String { (world.setting("JAVA_HOME").map { "\($0)/bin/" } ?? "") + "keytool" }

    private func run(_ words: [String], password: String) -> Answer? {
        world.start([path] + words, environment: world.environment.merging(["RKKS_STOREPASS": password]) { $1 })
    }

    /// Whether it made a new key in FILE.
    func make(_ file: String, password: String, bits: Int, days: Int, subject: String) -> Bool {
        run(["-genkeypair", "-keystore", file, "-storetype", "PKCS12", "-alias", alias, "-keyalg", "RSA", "-keysize", "\(bits)", "-validity", "\(days)", "-dname", subject,
             "-storepass:env", "RKKS_STOREPASS", "-keypass:env", "RKKS_STOREPASS"], password: password)?.status == 0 && Files.isFile(file)
    }

    /// The certificate SHA-256 of the key at FILE as keytool shows it, upper case with colons between bytes; nil
    /// where PASSWORD doesn't open it.
    func fingerprint(_ file: String, password: String) -> String? {
        guard let answer = run(["-list", "-v", "-keystore", file, "-storetype", "PKCS12", "-alias", alias, "-storepass:env", "RKKS_STOREPASS"], password: password),
              answer.status == 0 else { return nil }
        return Self.fingerprint(answer.out)
    }
    static func fingerprint(_ listing: Bytes) -> String? {
        RawText.decode(listing).components(separatedBy: "\n").lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.hasPrefix("SHA256: ") }
            .map { String($0.dropFirst(8)) }.flatMap { found in
                let pairs = found.components(separatedBy: ":")
                return pairs.count == 32 && pairs.allSatisfy { $0.utf8.count == 2 && $0.utf8.allSatisfy { $0.isDigit || (0x41...0x46).contains($0) } } ? found : nil
            }
    }
    /// As RK_KEYSTORE_CERT_SHA256 pins it.
    static func pinned(_ fingerprint: String) -> String { fingerprint.replacingOccurrences(of: ":", with: "").lowercased() }

    /// `releasekit keystore-fingerprint ALIAS FILE`, for rk_keystore_fingerprint of scripts/keystore.sh, the
    /// password in its environment.
    static func command(_ words: [String], _ world: World) -> Int32 {
        guard words.count == 2, let password = world.environment["RKKS_STOREPASS"],
              let found = Keytool(world: world, alias: words[0]).fingerprint(words[1], password: password) else { return 1 }
        return Command.write("\(found)\n", to: 1) ? 0 : 1
    }
}

/// The files a build makes to be installed, which are an app's own to name, so nothing else is ever removed.
struct KeystoreArtifacts {
    let paths: [String], root: String

    /// Each of NAMED, whole, under ROOT, the app's folder, whose own steps back (a script's folder and "..") are taken
    /// first, as `cd` takes them: only one in what the app names is a way out of it.
    init(_ named: [String], root given: String) {
        var steps: [Substring] = []
        for step in given.split(separator: "/") where step != "." { if step == ".." { _ = steps.popLast() } else { steps.append(step) } }
        let root = "/\(steps.joined(separator: "/"))"
        self.root = root
        paths = named.map { path in
            var whole = path.hasPrefix("/") ? path : "\(root)/\(path)"
            while let twice = whole.range(of: "//") { whole.replaceSubrange(twice, with: "/") }
            return whole
        }
    }

    /// Why PATH is no file in the app's own folder; nil for one that is, or that isn't there yet.
    func notOurs(_ path: String) -> String? {
        let parts = path.components(separatedBy: "/").dropFirst()
        if parts.contains(where: { ["", ".", ".."].contains($0) }) { return "has an empty, . or .. part" }
        var at = path
        while true {
            if Files.kind(at) == .link { return "goes through a link, \(at)" }
            guard let slash = at.lastIndex(of: "/"), slash != at.startIndex else { return "is outside the app's folder, \(root)" }
            at = String(at[..<slash])
            if Repository.same(at, root) { break }
        }
        return Files.isThere(path) && !Files.isFile(path) ? "isn't a file" : nil
    }

    /// Each that couldn't be removed.
    func remove() -> [String] {
        paths.filter { path in
            guard notOurs(path) == nil else { return true }
            return unlink(path) != 0 && errno != ENOENT && errno != ENOTDIR
        }
    }
    /// Each that is no file there.
    func missing() -> [String] { paths.filter { !Files.isFile($0) || notOurs($0) != nil } }
}
