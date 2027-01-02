import Foundation

extension AppShell {
    func value(_ name: String) throws -> String? { try values([name])[name] }
    /// The value of the variable that NAME's own value names, nil where either is unset or empty.
    func named(by name: String, in values: [String: String]) throws -> String? {
        guard let variable = values[name], SigningSettings.isVariable(variable), let value = try value(variable), !value.isEmpty else { return nil }
        return value
    }
}

/// Where an app's release identity is in 1Password, and the pin every signing holds it to. The values come from
/// the app's own shell, and what install.app.sh sets once, from there.
struct SigningSettings {
    static let names = InstallerHalf.shared + [
        "RK_SIGNING_OP_ACCOUNT_VAR", "RK_SIGNING_OP_ITEM_VAR", "RK_RELEASE_SHA1", "RK_CERTIFICATE", "RK_PIN_WHERE", "RK_SIGNING_NAME",
        "RK_SIGNING_LABEL", "RK_SIGNING_WHAT", "RK_BINARY_ID_PREFIX", "RK_ENTITLEMENTS",
    ]

    /// Something in 1Password, op://VAULT/TITLE.
    struct Item: Equatable {
        var vault: String, title: String
        var reference: String { "op://\(vault)/\(title)" }

        /// Nil where REFERENCE is no such item, with a field after it say.
        init?(_ reference: String) {
            guard reference.hasPrefix("op://") else { return nil }
            let parts = reference.dropFirst(5).components(separatedBy: "/")
            guard parts.count == 2, parts.allSatisfy({ $0.unicodeScalars.contains { !" \t\n\u{0B}\u{0C}\r".unicodeScalars.contains($0) } }) else { return nil }
            (vault, title) = (parts[0], parts[1])
        }

        /// The item that the variable NAME holds as VALUE, or what to do about it. MAKER makes such an item.
        static func read(_ name: String, _ value: String?, maker: String = "bin/signing-identity create") throws -> Item {
            guard let value, !value.isEmpty else {
                throw Stop("\(name) is not set. Set it in your shell profile to the 1Password item (\(maker) prints it):\n  export \(name)='op://<vault>/<item>'", status: 2)
            }
            guard let item = Item(value) else {
                throw Stop("\(name) must be a 1Password item, op://VAULT/ITEM, with no field:\n  export \(name)='op://<vault>/<item>'", status: 2)
            }
            return item
        }
    }

    /// Where the identity is: what op is given.
    struct Place: Equatable { var account: String, item: Item }

    var values: [String: String]
    /// The app's root, or nil in ReleaseKit's own checkout, which is no app's.
    let root: String?

    static func isVariable(_ name: String) -> Bool {
        guard let first = name.utf8.first, !first.isDigit else { return false }
        return name.utf8.allSatisfy(\.isWordByte)
    }
    subscript(name: String) -> String { values[name] ?? "" }

    /// What the names the app sets in install.app.sh come to, and the defaults of the rest. Only the names that
    /// change. SHARED is false once the names it shares with every script have been taken from there.
    ///
    /// The certificate is read there only where the app's own settings pin nothing by SHA-1, and a file that
    /// can't be read to its end is refused then, never taken for one that names none.
    static func taken(_ here: [String: String], root: String?, shared: Bool = true, who: String, home: String?) throws -> [String: String] {
        var taken: [String: String] = [:]
        let names = (shared ? InstallerHalf.shared : []) + ((here["RK_RELEASE_SHA1"] ?? "").isEmpty ? ["RK_CERTIFICATE"] : [])
        if let root, !names.isEmpty, try Choices(at: root)[.installer] == "assembled", InstallerHalf.isThere(root) {
            let there = InstallerHalf.values(root, names, home: home)
            guard there != nil || names.last != "RK_CERTIFICATE" else {
                throw Refusal("install.app.sh couldn't be read whole, so which certificate it pins isn't known, and nothing was signed. A syntax error in it, or an exit at its top level, ends the reading early.")
            }
            taken = try InstallerHalf.merged(names, here: here, there: there ?? [], who: who)
        }
        func set(_ name: String, _ value: String) { if (taken[name] ?? here[name] ?? "").isEmpty, !value.isEmpty { taken[name] = value } }
        set("RK_SIGNING_NAME", taken["RK_TOOL"] ?? here["RK_TOOL"] ?? "")
        let certificate = taken["RK_CERTIFICATE"] ?? here["RK_CERTIFICATE"] ?? ""
        set("RK_PIN_WHERE", certificate.isEmpty ? "RK_RELEASE_SHA1 in the app's settings" : "the certificate \(certificate)")
        return taken
    }

    /// The settings as SHELL has them, and what they come to left there.
    static func read(_ shell: AppShell, root: String?, who: String, home: String?) throws -> SigningSettings {
        var values = try shell.values(names + ["rk_settings_shared_root"])
        // Set by whatever took them there before.
        let shared = root == nil || values["rk_settings_shared_root"] != root
        do {
            for (name, value) in try taken(values, root: root, shared: shared, who: who, home: home) {
                values[name] = value
                try shell.set(name, value, exported: false)
            }
        } catch let refusal as Refusal { throw Stop(refusal.words, status: 2) }
        if let root { try shell.set("rk_settings_shared_root", root, exported: false) }
        // So scripts/signing-env.sh doesn't ask for them again.
        try shell.set("rkse_settled", "yes", exported: false)
        return SigningSettings(values: values, root: root)
    }

    /// What is being signed, to whoever approves it.
    var label: String { ["RK_SIGNING_LABEL", "RK_DISPLAY_NAME", "RK_TOOL"].lazy.map { self[$0] }.first { !$0.isEmpty } ?? "the release" }

    // MARK: - Where it is

    static func account(_ shell: AppShell, _ values: [String: String]) throws -> String {
        guard let variable = values["RK_SIGNING_OP_ACCOUNT_VAR"], !variable.isEmpty else { throw Stop("the app sets no RK_SIGNING_OP_ACCOUNT_VAR", status: 2) }
        guard isVariable(variable) else { throw Stop("RK_SIGNING_OP_ACCOUNT_VAR must be the name of a variable", status: 2) }
        guard let account = try shell.named(by: "RK_SIGNING_OP_ACCOUNT_VAR", in: values) else {
            throw Stop("\(variable) is not set. Set it in your shell profile to the 1Password account that holds the signing keys, its sign-in address or account ID:\n  export \(variable)='<account>.1password.com'", status: 2)
        }
        return account
    }

    /// Each thing missing is named, never with its value, WHO in front of each.
    func place(_ shell: AppShell, who: String) throws -> Place {
        var missing: [String] = [], account = "", item: Item?
        func asked(_ ask: () throws -> Void) throws { do { try ask() } catch let stop as Stop { missing.append(stop.words) } }
        try asked { account = try Self.account(shell, values) }
        try asked {
            let variable = self["RK_SIGNING_OP_ITEM_VAR"]
            guard !variable.isEmpty else { throw Stop("the app sets no RK_SIGNING_OP_ITEM_VAR", status: 2) }
            guard Self.isVariable(variable) else { throw Stop("RK_SIGNING_OP_ITEM_VAR must be the name of a variable", status: 2) }
            item = try Item.read(variable, try shell.value(variable))
        }
        guard missing.isEmpty, let item else { throw Stop(missing.joined(separator: "\n\(who): "), status: 2) }
        return Place(account: account, item: item)
    }

    // MARK: - The pin

    /// The SHA-1 of the release certificate. FOLDER is where a path is looked for in ReleaseKit's own checkout.
    func pin(folder: String) throws -> String {
        let sha1 = self["RK_RELEASE_SHA1"], named = self["RK_CERTIFICATE"], whence = self["RK_PIN_WHERE"]
        guard !named.isEmpty else {
            if Self.isSHA1(sha1) { return sha1 }
            throw Stop((sha1.isEmpty ? "no signing identity is pinned: \(whence) is empty." : "\(whence) is not a SHA-1 in upper case without colons.")
                + "\n  Run bin/signing-identity show (create, the first time), then pin what it prints, in a commit.", status: 2)
        }
        let path = named.hasPrefix("/") ? named : "\(root ?? folder)/\(named)"
        let make = "\n  Run bin/signing-identity create the first time, which writes it, or extract it from anything a release signed (README.md, \"Adopting ReleaseKit\", step 10); commit it."
        guard Choices.isFile(path) else { throw Stop("no signing identity is pinned: the certificate \(named) isn't there.\(make)", status: 2) }
        guard let bytes = try? Files.read(path) else {
            // It is there, so a new identity is no answer to this.
            throw Stop("the SHA-1 of the certificate \(named) couldn't be worked out, so nothing was signed or checked against it. Run this again.", status: 2)
        }
        guard let sum = Pin.sha1(der: bytes) else { throw Stop("the certificate \(named) isn't a DER certificate.\(make)", status: 2) }
        guard sha1.isEmpty || sha1 == sum else {
            throw Stop("the app sets both RK_CERTIFICATE (\(named)) and RK_RELEASE_SHA1 (\(sha1)): keep RK_CERTIFICATE alone, whose SHA-1 is the pin.", status: 2)
        }
        return sum
    }
    static func isSHA1(_ text: String) -> Bool { text.utf8.count == 40 && text.utf8.allSatisfy { $0.isDigit || (0x41...0x46).contains($0) } }
}
