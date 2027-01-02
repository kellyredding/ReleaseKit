import XCTest
@testable import ReleaseTools

/// Making a signing identity or a keystore, and building with one, over made-up tools: one is made only where
/// 1Password says there is none, and the key and its password are seen by nothing that doesn't need them.
final class KeyMakingTests: ToolsTestCase {
    private var made: MadeSigning!, vault = Vault()

    override func setUpWithError() throws {
        made = try MadeSigning(try scratch())
        vault = Vault()
        made.op = { [vault] in vault.answer($0, $1) }
        made.values.merge(["RK_DISPLAY_NAME": "Sample Tool", "KEY": "op://Vault/Item", "RK_KEYSTORE_ITEM_VAR": "KEY", "RK_KEYSTORE_ALIAS": "example", "RK_KEYSTORE_SIGNING_NAME": "sample-other",
                           "RK_KEYSTORE_LABEL": "sample-tool for the other platform", "RK_KEYSTORE_FILE_VAR": "KEY_FILE", "RK_KEYSTORE_PASSWORD_VAR": "KEY_PASSWORD",
                           "RK_KEYSTORE_CERT_SHA256": Keytool.pinned(MadeSigning.fingerprint("CN=release")), "RK_KEYSTORE_TITLE": "A Release Key", "RK_KEYSTORE_DNAME": "CN=release",
                           "RK_KEYSTORE_NOTE": "a note", "RK_KEYSTORE_TAGS": "one two"]) { $1 }
    }
    override func tearDown() {
        _ = Ending.shared.settle()
        super.tearDown()
    }

    /// 1Password as op tells of it, with what was made in it.
    private final class Vault {
        var there = false, archived = false, getSays: String?, listed: Answer? = Answer(out: Bytes(#"[{"id": "x", "title": "Another"}]"#.utf8))
        var template = #"{"title": "", "category": "PASSWORD", "fields": [{"id": "password", "purpose": "PASSWORD"}, {"id": "notesPlain", "purpose": "NOTES"}]}"#
        var created: [String: Any]?, attached: Bytes?, words: [[String]] = [], files = ["keystore.p12"], spoils = false, shown = ""
        var fails: Set<String> = []

        var password: String { (created?["fields"] as? [[String: Any]])?.first { $0["purpose"] as? String == "PASSWORD" }?["value"] as? String ?? "" }
        func answer(_ words: [String], _ input: Bytes?) -> Answer {
            self.words.append(words)
            func said(_ text: String) -> Answer { Answer(out: Bytes(text.utf8)) }
            let what = words[0] == "read" ? "read \(words.last!.components(separatedBy: "/").last!)" : words.prefix(2).joined(separator: " ")
            if fails.contains(what) { return Answer(status: 1) }
            switch what {
            case "item template": return said(template)
            case "item get":
                if words.contains("--fields") { return said("\(shown)\n") }
                if words[2] == "item1" { return said(#"{"id": "item1", "files": [\#(files.map { "{\"name\": \"\($0)\"}" }.joined(separator: ","))]}"#) }
                if there || (archived && words.contains("--include-archive")) { return Answer() }
                return Answer(status: 1, said: Bytes((getSays ?? "[ERROR] \"\(words[2])\" isn't an item. Specify the item with its UUID, name, or domain.\n").utf8))
            case "item list":
                if archived { return said(words.contains("--include-archive") ? #"[{"title": "item"}, {"title": "example signing"}]"# : "[]") }
                return listed ?? Answer(status: 1)
            case "item create":
                created = input.flatMap { OnePassword.json($0) as? [String: Any] }
                attached = words.last.flatMap { try? Files.read($0.components(separatedBy: "[file]=").last!) }
                if shown.isEmpty { shown = words.first { $0.hasPrefix("sha1[text]=") }.map { String($0.dropFirst(11)) } ?? "" }
                // The password is in its answer, as it is in op's own.
                return said(#"{"id": "item1", "vault": {"id": "Example","name": "Vault"}, "fields": [{"value": "\#(password)"}]}"#)
            case "read password": return said(password)
            case "read keystore.p12":
                try? Data((attached ?? []) + (spoils ? Bytes("else".utf8) : [])).write(to: URL(fileURLWithPath: words[words.firstIndex(of: "--out-file")! + 1]))
                return Answer()
            default: return Answer(status: 2)
            }
        }
        var wasMade: Bool { created != nil }
    }
    /// Nothing is left, and no password was a word of a program's, or in the environment of one that isn't keytool.
    private func clean(_ password: String, line: UInt = #line) {
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "\(made.folder)/tmp"), [], line: line)
        guard !password.isEmpty else { return }
        XCTAssertFalse((made.said + made.printed).contains(password), line: line)
        XCTAssertEqual(made.given.filter { $0.contains(password) && $0 != "RKKS_STOREPASS=\(password)" }, [], line: line)
    }

    // MARK: - A signing identity

    private func identity(_ words: String...) throws -> Int32 {
        made.reset()
        vault.words = []
        // What the whole command removes as it ends.
        defer { _ = Ending.shared.settle() }
        return try SigningIdentity(shell: made, scripts: "\(made.folder)/scripts", root: "\(made.folder)/app", world: made.world, say: made.say, complain: made.complain).run(words)
    }

    func testAnIdentityIsMade() throws {
        made.values["RK_RELEASE_SHA1"] = nil
        XCTAssertEqual(try identity("create"), 0, made.said)
        let sha1 = vault.shown, password = vault.password
        XCTAssertTrue(SigningSettings.isSHA1(sha1) && password.utf8.count == 48)
        XCTAssertEqual(made.said, "")
        XCTAssertEqual(made.printed, "Stored \"Item\" in the vault Vault. SHA-1: \(sha1)\n\nNext:\n  1. In your shell profile: export ITEM='op://Vault/Item'\n  2. Pin it as RK_RELEASE_SHA1 in the app's settings, in a commit: \(sha1)\n")
        XCTAssertEqual(vault.created?["title"] as? String, "Item")
        XCTAssertEqual(vault.words.map { $0.prefix(2).joined(separator: " ") }, ["item get", "item list", "item template", "item create", "item get"])
        let create = vault.words[3]
        XCTAssertEqual(create.prefix(9), ["item", "create", "--account", "example.1password.com", "--vault", "Vault", "--format", "json", "-"])
        XCTAssertEqual(create[9...11], ["sha1[text]=\(sha1)", "common name[text]=Example Signing",
                                        "notes[text]=Self-signed code-signing identity for Sample Tool releases (bin/release). Losing it means a new certificate, and every release after it treated by macOS as a new program."])
        XCTAssertTrue(create[12].hasPrefix("signing.p12[file]=") && create.count == 13)
        clean(password)

        // Its password opens the key file stored beside it, whose certificate is the one named, for code signing.
        let file = try write("\(made.folder)/it.p12", bytes: try XCTUnwrap(vault.attached))
        func opens(_ with: String, _ words: [String]) -> Answer? { Programs.run("/usr/bin/openssl", ["pkcs12", "-in", file, "-passin", "env:P"] + words, environment: ["P": with]) }
        let held = try XCTUnwrap(opens(password, ["-nokeys"]))
        XCTAssertEqual(SigningIdentity.certificate(held.out).map { Checksum.sha1($0) }, sha1)
        XCTAssertTrue(RawText.decode(try XCTUnwrap(opens(password, ["-nocerts", "-nodes"])).out).contains("PRIVATE"))
        XCTAssertNotEqual(opens("another", ["-nokeys"])?.status, 0)
        try write("\(made.folder)/it.der", bytes: try XCTUnwrap(SigningIdentity.certificate(held.out)))
        let about = RawText.decode(try XCTUnwrap(Programs.run("/usr/bin/openssl", ["x509", "-inform", "DER", "-in", "\(made.folder)/it.der", "-noout", "-text"])).out)
        for words in ["CN=Example Signing", "Code Signing", "CA:FALSE", "Digital Signature", "3072 bit"] { XCTAssertTrue(about.contains(words), about) }

        // With no item named, in the account's own vault, by its common name, and its certificate written to be committed.
        made.values.merge(["ITEM": "", "RK_CERTIFICATE": "certificates/release.der"]) { $1 }
        vault.shown = ""
        XCTAssertEqual(try identity("create"), 0, made.said)
        XCTAssertFalse(vault.words.dropLast().contains { $0.contains("--vault") })
        XCTAssertEqual(vault.created?["title"] as? String, "Example Signing")
        XCTAssertEqual(Checksum.sha1(try Files.read("\(made.folder)/app/certificates/release.der")), vault.shown)
        XCTAssertTrue(made.printed.hasSuffix("  2. Commit certificates/release.der, the certificate it pins: \(vault.shown)\n"))
        // Which then pins the one the app has.
        vault.created = nil
        XCTAssertEqual(try identity("create"), 1)
        XCTAssertTrue(made.said.hasPrefix("bin/signing-identity: the certificate certificates/release.der is already there, pinning the identity this app has. A new identity would have macOS treat every release as a new program") && made.did.isEmpty)
        XCTAssertEqual(try identity("pin"), 0)
        XCTAssertTrue(made.printed == "\(vault.shown)\n" && made.did.isEmpty)
    }

    func testAnIdentityIsMadeOnlyWhereThereIsNone() throws {
        func refused(_ says: String, line: UInt = #line) throws {
            XCTAssertEqual(try identity("create"), 1, line: line)
            XCTAssertEqual(made.said, "bin/signing-identity: \(says)\n", line: line)
            XCTAssertTrue(!vault.wasMade && !made.given.contains("/usr/bin/openssl"), line: line)
            clean("", line: line)
        }
        let harm = "A new identity would have macOS treat every release as a new program, announcing its background items again."
        vault.there = true
        try refused("\"Item\" already exists. \(harm)")
        (vault.there, vault.archived) = (false, true)
        try refused("\"Item\" already exists, in 1Password's Archive, where it can be restored. \(harm)")
        vault.archived = false
        // The list knows of one that is too new to be found by its name, its letters in any case.
        vault.listed = Answer(out: Bytes(#"[{"title": "ITEM"}]"#.utf8))
        try refused("\"Item\" already exists. \(harm)")
        let cant = "1Password couldn't say whether \"Item\" exists already, so nothing was made:"
        for (says, answer) in [("op couldn't list the items there", nil), ("op's list of the items there couldn't be read", Answer(out: Bytes(#"{"error": "busy"}"#.utf8))), ("op's list of the items there couldn't be read", Answer(out: Bytes("[{".utf8)))] as [(String, Answer?)] {
            vault.listed = answer
            try refused("\(cant) \(says)")
        }
        for (said, shown) in [("a line\n[ERROR] could not connect\n", "[ERROR] could not connect"), ("", "nothing")] {
            vault.getSays = said
            try refused("\(cant) op said: \(shown)")
        }
        made.fails["op"] = .some(nil)
        try refused("\(cant) op couldn't be started")
        made.fails = [:]
        made.hooks["rk_wait_for_op"] = { _ in 1 }
        XCTAssertEqual(try identity("create"), 1)
        XCTAssertTrue(made.said.isEmpty && vault.words.isEmpty)
        XCTAssertEqual(try identity("show"), 1)
        XCTAssertTrue(vault.words.isEmpty)
        made.hooks["rk_wait_for_op"] = { _ in 0 }
        unlink("\(made.folder)/tools/op")
        try refused("the 1Password CLI (op) is not installed.")
    }

    func testWhatStopsAnIdentityPartway() throws {
        func stops(_ says: String, stored: Bool = false, line: UInt = #line) throws {
            vault.created = nil
            XCTAssertEqual(try identity("create"), 1, line: line)
            XCTAssertEqual(made.said, "bin/signing-identity: \(says)\n", line: line)
            XCTAssertTrue(made.printed.isEmpty && vault.wasMade == stored, line: line)
            clean(vault.password, line: line)
        }
        for template in [#"{"fields": []}"#, #"{"fields": [{"id": "a", "purpose": "NOTES"}]}"#, "", "[]"] {
            vault.template = template
            try stops("1Password's Password template has no password field.")
        }
        vault.template = Vault().template
        vault.fails = ["item template"]
        try stops("op couldn't get the Password template.")
        vault.fails = ["item create"]
        try stops("op couldn't create \"Item\".")
        vault.fails = []
        vault.shown = MadeSigning.other
        vault.created = nil
        XCTAssertEqual(try identity("create"), 1)
        XCTAssertTrue(made.said.hasPrefix("bin/signing-identity: stored SHA-1 (\(MadeSigning.other)) does not match the new identity ("), made.said)
        clean(vault.password)

        // openssl that fails, says nothing or can't be started makes none.
        let none = "openssl made no identity, so nothing was stored."
        for answers in [[nil], [Answer(status: 1)], [Answer()], [Answer(out: Bytes("-----BEGIN CERTIFICATE-----\nnot\n-----END CERTIFICATE-----\n".utf8))]] as [[Answer?]] {
            var world = made.world
            world.launch = { _ in answers[0] }
            XCTAssertThrowsError(try SigningIdentity.make("x", password: "p", file: "\(made.folder)/x.p12", world)) { XCTAssertEqual(($0 as? Stop)?.words, none) }
        }
        for status in [Int32(0), 1] {
            var world = made.world
            world.launch = { $0.words[1] == "pkcs12" ? Answer(status: status) : $0.run() }
            XCTAssertThrowsError(try SigningIdentity.make("x", password: "p", file: "\(made.folder)/x.p12", world)) { XCTAssertEqual(($0 as? Stop)?.words, none) }
        }
    }

    func testWhatAnIdentityIsAskedFor() throws {
        XCTAssertEqual(try identity("pin"), 0)
        XCTAssertTrue(made.printed == "\(MadeSigning.pin)\n" && made.did.isEmpty)
        vault.shown = MadeSigning.pin
        XCTAssertEqual(try identity("show"), 0)
        XCTAssertEqual(made.printed, "\(MadeSigning.pin)\n")
        XCTAssertEqual(vault.words, [["item", "get", "Item", "--account", "example.1password.com", "--vault", "Vault", "--fields", "label=sha1"]])
        for (words, status) in [(["--help"], Int32(0)), (["-h"], 0), ([], 2), (["sometimes"], 2)] as [([String], Int32)] {
            made.reset()
            XCTAssertEqual(try SigningIdentity(shell: made, scripts: "/s", root: "\(made.folder)/app", world: made.world, say: made.say, complain: made.complain).run(words), status)
            XCTAssertTrue(made.printed.hasPrefix("Manages the self-signed identity that signs Sample Tool's releases, \"Example Signing\".\n") && made.printed.contains("\nUsage: bin/signing-identity create|show|pin\n\n  create  Make"), made.printed)
        }
        for name in ["RK_TOOL", "RK_IDENTITY", "RK_SIGNING_OP_ACCOUNT_VAR", "RK_SIGNING_OP_ITEM_VAR"] {
            let held = made.values[name]
            made.values[name] = ""
            XCTAssertEqual(try identity("pin"), 2)
            XCTAssertEqual(made.said, "bin/signing-identity: the app sets no \(name)\n")
            made.values[name] = held
        }
        for (name, value, says) in [("ACCOUNT", "", "ACCOUNT is not set."), ("ITEM", "a secret place", "ITEM must be a 1Password item, op://VAULT/ITEM, with no field:"), ("RK_RELEASE_SHA1", "", "no signing identity is pinned:")] {
            let held = made.values[name]
            made.values[name] = value
            XCTAssertEqual(try identity(name == "RK_RELEASE_SHA1" ? "pin" : "show"), 2)
            XCTAssertTrue(made.said.hasPrefix("bin/signing-identity: \(says)") && !made.said.contains("secret") && vault.words.isEmpty, made.said)
            made.values[name] = held
        }
    }

    // MARK: - A new keystore

    private func keystore(_ words: String...) throws -> Int32 {
        made.reset()
        vault.words = []
        defer { _ = Ending.shared.settle() }
        return try NewKeystore(who: "new-key", shell: made, scripts: "\(made.folder)/scripts", world: made.world, say: made.say, complain: made.complain).run(words)
    }

    func testAKeystoreIsMade() throws {
        for (item, title, place) in [("op://Vault/Item", "Item", ["--vault", "Vault"]), ("", "A Release Key", [])] {
            made.values["KEY"] = item
            vault.created = nil
            XCTAssertEqual(try keystore(), 0, made.said)
            let print = MadeSigning.fingerprint("CN=release"), password = vault.password
            XCTAssertEqual(made.printed, "saved '\(title)' in Vault and read it back: it matches.\nNext:\n  1. In your shell profile: export KEY='op://Vault/\(title)'\n"
                + "  2. In the app's signing settings, in a commit: RK_KEYSTORE_CERT_SHA256 set to the line below.\nSHA-256 certificate fingerprint:\n\(print)\nlower case, no colons:\n\(Keytool.pinned(print))\n")
            XCTAssertTrue(vault.created?["title"] as? String == title && vault.created?["tags"] as? [String] == ["one", "two"] && password.utf8.count == 64)
            XCTAssertEqual((vault.created?["fields"] as? [[String: Any]])?.last?["value"] as? String, "a note")
            XCTAssertEqual(RawText.decode(vault.attached ?? []), "example\n\(password)\nCN=release")
            XCTAssertEqual(vault.words.first { $0[1] == "create" }?.dropLast(), ["item", "create", "--account", "example.1password.com"] + place + ["--format", "json", "-"])
            let make = made.given.firstIndex(of: "-genkeypair")!
            XCTAssertEqual(Array(made.given[(make + 1)...(make + 12)]).filter { !$0.contains("/") }, ["-keystore", "-storetype", "PKCS12", "-alias", "example", "-keyalg", "RSA", "-keysize", "4096", "-validity", "36500"])
            clean(password)
        }
    }

    func testWhatAKeystoreIsNotMadeOver() throws {
        func refused(_ says: String, _ status: Int32 = 1, made isMade: Bool = false, line: UInt = #line) throws {
            vault.created = nil
            XCTAssertEqual(try keystore(), status, line: line)
            XCTAssertTrue(made.said.hasPrefix("new-key: \(says)"), made.said, line: line)
            XCTAssertTrue(vault.wasMade == isMade && made.printed.isEmpty, line: line)
            clean(vault.password, line: line)
        }
        let harm = "A new key couldn't update an app the old one signed, so nothing changed.\n"
        vault.there = true
        try refused("'Item' already exists. \(harm)")
        (vault.there, vault.archived) = (false, true)
        try refused("'Item' already exists, in 1Password's Archive, where it can be restored. \(harm)")
        vault.archived = false
        vault.listed = nil
        try refused("1Password couldn't say whether \"Item\" exists already, so nothing was made: op couldn't list the items there\n")
        XCTAssertFalse(made.did.contains("keytool"))
        // A vault with nothing in it at all.
        for listed in ["", "\n", "[]"] {
            vault.listed = Answer(out: Bytes(listed.utf8))
            XCTAssertEqual(try keystore(), 0, made.said)
        }
        // And with none of what only a build needs.
        for name in ["RK_KEYSTORE_FILE_VAR", "RK_KEYSTORE_PASSWORD_VAR", "RK_KEYSTORE_SIGNING_NAME", "RK_KEYSTORE_LABEL", "RK_KEYSTORE_CERT_SHA256"] { made.values[name] = nil }
        XCTAssertEqual(try keystore(), 0, made.said)
        // Each step's own failure, and a key that isn't the one that was made.
        vault.fails = ["item template"]
        try refused("op couldn't get the Password template\n")
        vault.fails = ["item create"]
        try refused("op couldn't create 'Item'\n")
        vault.fails = ["read keystore.p12"]
        try refused("op couldn't read the keystore back from op://Example/item1\n", made: true)
        vault.fails = ["read password"]
        try refused("op couldn't read the password back from op://Example/item1\n", made: true)
        vault.fails = []
        vault.spoils = true
        try refused("the key read back from op://Example/item1 does not match; delete 'Item' and run this again\n", made: true)
        for files in [[], ["a", "b"]] {
            vault.files = files
            try refused("'Item' has \(files.count) attachments instead of one keystore; delete it and run this again\n", made: true)
        }
        made.fails["keytool"] = .some(nil)
        try refused("keytool couldn't make the key\n")
        made.fails["keytool"] = .some(Answer())
        try refused("keytool couldn't make the key\n")
        made.fails = [:]
        made.values.merge(["KEY": "", "RK_KEYSTORE_TITLE": "", "RK_KEYSTORE_DNAME": ""]) { $1 }
        try refused("the app sets no RK_KEYSTORE_TITLE\nnew-key: the app sets no RK_KEYSTORE_DNAME\n", 2)
        XCTAssertEqual(try keystore("--now"), 2)
        XCTAssertEqual(made.said, "new-key: takes no arguments\n")
        for (tool, says) in [("op", "needs the 1Password CLI, op\n"), ("keytool", "needs keytool, which comes with a JDK\n")] {
            made.values.merge(["KEY": "op://Vault/Item", "RK_KEYSTORE_DNAME": "CN=release"]) { $1 }
            unlink("\(made.folder)/tools/\(tool)")
            try refused(says)
        }
    }

    // MARK: - A build with one

    private var apk: String { "\(made.folder)/app/out/app.apk" }
    private var artifacts = ["out/app.apk"]
    /// What the build saw, and a run of it over an old build.
    private var built: [String] = []
    private func builds(_ words: String..., over old: Bool = true, root: String? = nil, scripts: String? = nil, build: @escaping () throws -> Int32) throws -> Int32 {
        made.reset()
        built = []
        if old { try made.write(apk, "old") }
        made.hooks["rk_keystore_build"] = { _ in 99 }
        made.hooks["rkks_build"] = { [unowned self] words in
            built = words
            XCTAssertTrue(["tmp", "\(made.folder)/tmp"].contains(made.values["TMPDIR"]) && words[1].hasPrefix("\(made.folder)/tmp/") && Files.isFile(words[1]) && !exists(apk), words[1])
            return try build()
        }
        made.values["RK_ROOT"] = root ?? "\(made.folder)/app"
        return try KeystoreBuild(who: "build", shell: made, scripts: scripts ?? "\(made.folder)/scripts", folder: made.folder, world: made.world, complain: made.complain, artifacts: { [artifacts] in artifacts }).run(words)
    }
    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
    private func passes() throws -> Int32 { try made.write(apk, "new"); return 0 }
    /// The key as either place gives it: its file, and its password beside it.
    private func gives(_ via: String, subject: String = "CN=release", password: String = "the key's") {
        made.hooks["rkse_obtain"] = { [unowned made] words in
            _ = try made!.gives(words, via, password: password)
            try made!.write(words[3], "example\nthe key's\n\(subject)")
            made!.did.append(words.joined(separator: "|"))
            return 0
        }
    }

    func testABuildWithAKeystore() throws {
        for via in ["local", "remote"] {
            gives(via)
            XCTAssertEqual(try builds(build: passes), 0, made.said)
            XCTAssertTrue(made.said.isEmpty && built.count == 4 && built[0] == "KEY_FILE" && built[1].hasSuffix("/keystore.p12") && built[2] == "KEY_PASSWORD" && built[3] == "the key's", made.said)
            XCTAssertTrue(made.did.contains("sample-other|sample-tool for the other platform|commit abc1234|\(built[1])|example.1password.com|op://Vault/Item|keystore"), "\(made.did)")
            XCTAssertEqual(RawText.decode(try Files.read(apk)), "new")
            XCTAssertEqual(made.did.last == "rkse_report sample-other signed", via == "remote")
            XCTAssertEqual(made.values["RK_KEYSTORE_THROWAWAY"], "false")
            XCTAssertLessThan(made.did.firstIndex(of: "rk_no_trace")!, made.did.firstIndex(of: "rkse_obtain")!)
            clean("the key's")

            // Its failure is the run's, and nothing of it, or of the one before, is left to install.
            for (status, build) in [(7, { [self] in _ = try passes(); return 7 }), (3, { 3 })] as [(Int32, () throws -> Int32)] {
                XCTAssertEqual(try builds(build: build), status)
                XCTAssertFalse(exists(apk))
                if via == "remote" { XCTAssertEqual(made.did.last, "rkse_report sample-other failed the build failed") }
                clean("the key's")
            }
            XCTAssertEqual(try builds { 0 }, 1)
            XCTAssertEqual(made.said, "build: the build passed, but made no file at \(apk), which RK_KEYSTORE_ARTIFACTS names.\n")
            if via == "remote" { XCTAssertEqual(made.did.last, "rkse_report sample-other failed the build made no app.apk") }

            // A key that isn't the pinned one, or that its password doesn't open, is never built with.
            let from = via == "remote" ? "the key source" : "1Password"
            for (subject, password, says, heard) in [
                ("CN=else", "the key's", "Nothing was signed: the release key from \(from) has certificate \(Keytool.pinned(MadeSigning.fingerprint("CN=else"))), not the pinned \(made.values["RK_KEYSTORE_CERT_SHA256"]!).\n", "the release key isn't the pinned one"),
                ("CN=release", "another password", "Nothing was signed: the release key's password from \(from) didn't open it.\n", "the release key's password didn't open it"),
            ] {
                gives(via, subject: subject, password: password)
                XCTAssertEqual(try builds(build: passes), 1)
                XCTAssertTrue(made.said == says && built.isEmpty && !exists(apk), made.said)
                if via == "remote" { XCTAssertEqual(made.did.last, "rkse_report sample-other failed \(heard)") }
                clean(password)
            }
        }
        made.hooks["rkse_obtain"] = { _ in 4 }
        XCTAssertEqual(try builds(build: passes), 4)
        XCTAssertTrue(built.isEmpty && !exists(apk) && made.said.isEmpty)
    }

    func testAThrowawayKey() throws {
        made.values = made.values.filter { !["ACCOUNT", "KEY", "RK_KEYSTORE_ITEM_VAR", "RK_KEYSTORE_CERT_SHA256", "RK_KEYSTORE_SIGNING_NAME", "RK_KEYSTORE_LABEL", "RK_SIGNING_OP_ACCOUNT_VAR"].contains($0.key) }
        unlink("\(made.folder)/tools/op")
        XCTAssertEqual(try builds("--throwaway", build: passes), 0, made.said)
        XCTAssertEqual(made.did, ["rk_no_trace", "keytool", "rkks_build"])
        XCTAssertTrue(built[3].utf8.count == 32 && made.values["RK_KEYSTORE_THROWAWAY"] == "true" && made.given.contains("CN=throwaway") && made.given.contains("2"))
        clean(built[3])
        made.fails["keytool"] = .some(Answer(status: 1))
        XCTAssertEqual(try builds("--throwaway", build: passes), 1)
        XCTAssertTrue(made.said == "build: keytool couldn't make a throwaway key\n" && !exists(apk))
    }

    func testWhatABuildNeeds() throws {
        func refused(_ says: String, _ status: Int32 = 2, _ words: [String] = [], with change: [String: String?] = [:], line: UInt = #line) throws {
            let held = made.values
            made.values = made.values.mapValues { Optional($0) }.merging(change) { $1 }.compactMapValues { $0 }
            defer { made.values = held }
            XCTAssertEqual(try words.isEmpty ? builds(build: passes) : builds(words[0], build: passes), status, line: line)
            XCTAssertEqual(made.said, "build: \(says)\n", line: line)
            // And the old build is gone all the same.
            XCTAssertTrue(built.isEmpty && !exists(apk) && !made.did.contains("rkse_obtain"), line: line)
        }
        for name in ["RK_KEYSTORE_ALIAS", "RK_KEYSTORE_FILE_VAR", "RK_KEYSTORE_PASSWORD_VAR", "RK_KEYSTORE_SIGNING_NAME", "RK_KEYSTORE_LABEL", "RK_KEYSTORE_ITEM_VAR", "RK_SIGNING_OP_ACCOUNT_VAR"] {
            try refused("the app sets no \(name)", with: [name: nil])
        }
        try refused("the app sets no RK_KEYSTORE_ALIAS\nbuild: the app sets no RK_KEYSTORE_LABEL", with: ["RK_KEYSTORE_ALIAS": nil, "RK_KEYSTORE_LABEL": ""])
        try refused("RK_KEYSTORE_ALIAS must be a keystore alias: letters, digits, '_', '.' or '-'", with: ["RK_KEYSTORE_ALIAS": "a b"])
        try refused("RK_KEYSTORE_FILE_VAR must be the name of a variable", with: ["RK_KEYSTORE_FILE_VAR": "1A"])
        try refused("RK_KEYSTORE_PASSWORD_VAR must not name an OP_ variable: the build is given none", with: ["RK_KEYSTORE_PASSWORD_VAR": "OP_KEY"])
        try refused("no release key is pinned: RK_KEYSTORE_CERT_SHA256 is empty.\n  Pin the SHA-256 printed when the key was made, lower case without colons, in a commit.", with: ["RK_KEYSTORE_CERT_SHA256": ""])
        for bad in ["A" + String(repeating: "a", count: 63), "ab"] { try refused("RK_KEYSTORE_CERT_SHA256 is not a SHA-256 in lower case without colons.", with: ["RK_KEYSTORE_CERT_SHA256": bad]) }
        try refused("KEY must be a 1Password item, op://VAULT/ITEM, with no field:\n  export KEY='op://<vault>/<item>'", with: ["KEY": "a secret place"])
        try refused("KEY is not set. Set it in your shell profile to the 1Password item (the script that makes the key prints it):\n  export KEY='op://<vault>/<item>'", with: ["KEY": nil])
        try refused("unknown option '--another'", 2, ["--another"])
        try refused("needs keytool, which comes with a JDK (JAVA_HOME's, when it is set)", 1, with: ["JAVA_HOME": "/nowhere"])
        // op, unless a key source could take it now.
        unlink("\(made.folder)/tools/op")
        made.hooks["rk_key_source_can_take"] = { $0 == ["sample-other"] ? 1 : 9 }
        try refused("needs the 1Password CLI, op", 1)
        made.hooks["rk_key_source_can_take"] = { _ in 0 }
        gives("remote")
        XCTAssertEqual(try builds(build: passes), 0, made.said)
    }

    func testTheFilesABuildMakes() throws {
        let app = "\(made.folder)/app", outside = try made.write("\(made.folder)/other.apk", "theirs")
        gives("local")
        try FileManager.default.createDirectory(atPath: "\(app)/out/folder", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: "\(app)/link", withDestinationPath: made.folder)
        try FileManager.default.createSymbolicLink(atPath: "\(app)/linked.apk", withDestinationPath: outside)
        for (path, why) in [("../other.apk", "has an empty, . or .. part"), ("out/./app.apk", "has an empty, . or .. part"), ("out/", "has an empty, . or .. part"), ("link/other.apk", "goes through a link, \(app)/link"), ("linked.apk", "goes through a link, \(app)/linked.apk"),
                            (outside, "is outside the app's folder, \(app)"), ("/other.apk", "is outside the app's folder, \(app)"), ("out/folder", "isn't a file"), (app, "is outside the app's folder, \(app)")] {
            artifacts = ["out/app.apk", path]
            XCTAssertEqual(try builds(build: passes), 2, path)
            XCTAssertEqual(made.said, "build: RK_KEYSTORE_ARTIFACTS names \(path.hasPrefix("/") ? path : "\(app)/\(path)"), which \(why): it takes files the build makes in the app's own folder.\n")
            XCTAssertTrue(exists(apk) && exists(outside) && made.did.isEmpty)
        }
        artifacts = []
        XCTAssertEqual(try builds("--throwaway", build: passes), 2)
        XCTAssertTrue(made.said.hasPrefix("build: the app sets no RK_KEYSTORE_ARTIFACTS, so a build that fails could leave an older one to be installed.\n  Name in it"))

        // Each of several, a space in one, and by a whole path: one not made fails them all.
        artifacts = ["out//app.apk", "\(app)/out/a second.apk"]
        XCTAssertEqual(try builds { [self] in try made.write("\(app)/out/a second.apk", "new"); return try passes() }, 0, made.said)
        XCTAssertEqual(try builds(build: passes), 1)
        XCTAssertTrue(made.said.contains("made no file at \(app)/out/a second.apk") && !exists(apk) && !exists("\(app)/out/a second.apk"))
        // One that can't be taken away is never built over, or left without a word.
        artifacts = ["out/app.apk"]
        try made.write(apk, "old")
        chmod("\(app)/out", 0o555)
        XCTAssertEqual(try builds(over: false, build: passes), 1)
        XCTAssertEqual(made.said, "build: the build already at \(apk) couldn't be removed, so nothing was built.\n")
        chmod("\(app)/out", 0o755)
        XCTAssertEqual(try builds { [self] in _ = try passes(); chmod("\(app)/out", 0o555); return 6 }, 6)
        XCTAssertEqual(made.said, "build: \(apk) couldn't be removed: don't install it.\n")
        chmod("\(app)/out", 0o755)
    }

    /// Whose files a build may take away, and by whose names it goes.
    func testTheAppABuildIsOf() throws {
        let app = "\(made.folder)/app", other = "\(made.folder)/other"
        gives("local")
        // A root with steps back in it, as a script finds it from its own folder, is the same one.
        try FileManager.default.createDirectory(atPath: "\(app)/bin", withIntermediateDirectories: true)
        for root in ["\(app)/bin/..", "\(app)/./bin/../", "\(app)//"] { XCTAssertEqual(try builds(root: root, build: passes), 0, "\(root): \(made.said)") }
        XCTAssertEqual(try builds(root: "\(app)/bin/..", build: { 3 }), 3)
        XCTAssertFalse(exists(apk))

        // The build is given the key by a whole path, whatever TMPDIR is, as it may go to another folder first.
        let here = FileManager.default.currentDirectoryPath
        XCTAssertTrue(FileManager.default.changeCurrentDirectoryPath(made.folder))
        defer { FileManager.default.changeCurrentDirectoryPath(here) }
        made.values["TMPDIR"] = "tmp"
        XCTAssertEqual(try builds(build: passes), 0, made.said)
        made.values["TMPDIR"] = "\(made.folder)/tmp"

        // The key's folder is the app's by its name, install.app.sh's where its script sets none.
        let scripts = "\(app)/vendor/ReleaseKit/scripts"
        func folder() -> String { ((built[1] as NSString).deletingLastPathComponent as NSString).lastPathComponent }
        XCTAssertEqual(try builds(build: passes), 0)
        XCTAssertTrue(folder().hasPrefix("sample-tool-keystore."), folder())
        try made.write("\(app)/install.app.sh", "RK_TOOL=its-app RK_DISPLAY_NAME='Its App'\n")
        made.values["rk_settings_shared_root"] = nil
        XCTAssertEqual(try builds(scripts: scripts, build: passes), 2)
        XCTAssertTrue(made.said.hasPrefix("build: RK_TOOL is 'sample-tool' in the app's settings but 'its-app' in install.app.sh") && !exists(apk) && built.isEmpty, made.said)
        made.values.merge(["RK_TOOL": "", "RK_DISPLAY_NAME": "", "rk_settings_shared_root": ""]) { $1 }
        XCTAssertEqual(try builds(root: "", scripts: scripts, build: passes), 0, made.said)
        XCTAssertTrue(folder().hasPrefix("its-app-keystore.") && made.values["RK_DISPLAY_NAME"] == "Its App", folder())
        unlink("\(app)/install.app.sh")
        made.values.merge(["RK_TOOL": "", "rk_settings_shared_root": ""]) { $1 }
        XCTAssertEqual(try builds(build: passes), 0, made.said)
        XCTAssertTrue(folder().hasPrefix("releasekit-keystore."), folder())

        // Two apps of one repository, whose copy of ReleaseKit is the same: neither's build is taken away for the other's.
        let linked = "\(made.folder)/two", theirs = try made.write("\(other)/out/app.apk", "theirs"), own = try made.write("\(linked)/out/app.apk", "its own")
        try FileManager.default.createDirectory(atPath: "\(linked)/vendor", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: "\(linked)/vendor/ReleaseKit", withDestinationPath: "\(made.folder)/shared")
        XCTAssertEqual(try builds(root: other, scripts: "\(linked)/vendor/ReleaseKit/scripts", build: passes), 2)
        XCTAssertEqual(made.said, "build: RK_ROOT is \(other), but this is the ReleaseKit of the app in \(linked), so nothing was signed: unset RK_ROOT.\n")
        XCTAssertTrue(exists(theirs) && exists(own) && built.isEmpty)
        made.values.merge(["RK_ROOT": other, "RK_TOOL": "sample-tool"]) { $1 }
        made.reset()
        XCTAssertEqual(try SigningIdentity(shell: made, scripts: "\(linked)/vendor/ReleaseKit/scripts", root: other, world: made.world, say: made.say, complain: made.complain).run(["pin"]), 2)
        XCTAssertTrue(made.said.hasPrefix("bin/signing-identity: RK_ROOT is \(other), but this is") && made.printed.isEmpty, made.said)
        made.reset()
        XCTAssertEqual(try SigningIdentity(shell: made, scripts: "\(linked)/vendor/ReleaseKit/scripts", root: linked, world: made.world, say: made.say, complain: made.complain).run(["pin"]), 0, made.said)
    }

    /// A key source's password may be any bytes, and keytool takes it by its environment as it is.
    func testAPasswordIsItsOwnBytes() throws {
        let odd = Bytes([0x61, 0xE9, 0xFF, 0x20]), word = RawText.decode(odd)
        let answer = try XCTUnwrap(Programs.run("/bin/sh", ["-c", "printf '%s|%s' \"$1\" \"$P\"", "_", word], environment: ["P": word]))
        XCTAssertEqual(answer.out, odd + [0x7C] + odd)
    }

    func testWhatKeytoolSays() {
        let print = MadeSigning.fingerprint("x")
        for (said, found) in [("\t SHA256: \(print)\n", print), ("SHA256: \(print)\nSHA256: \(MadeSigning.fingerprint("y"))\n", print), ("", nil), ("SHA256: \n", nil), ("SHA256: AB:CD\n", nil), ("SHA1: \(print)\n", nil), ("SHA256: \(print.lowercased())\n", nil)] as [(String, String?)] {
            XCTAssertEqual(Keytool.fingerprint(Bytes(said.utf8)), found, said)
        }
    }
}
