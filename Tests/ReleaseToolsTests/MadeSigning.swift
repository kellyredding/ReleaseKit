import XCTest
@testable import ReleaseTools

/// A made-up app's shell, op, keytool, security and codesign, each answering from what a case sets here. No
/// keychain, search list or 1Password is anywhere near it: a search list is an array, and a keychain a name.
final class MadeSigning: AppShell {
    let folder: String
    var values: [String: String]
    var hooks: [String: ([String]) throws -> Int32] = [:]
    var ended = false
    /// Each thing that was done, in order, and all that was said.
    var did: [String] = []
    private(set) var said = "", printed = ""
    /// Every program's words and what was in its environment.
    private(set) var given: [String] = []

    static let pin = Checksum.sha1(Bytes("the release's".utf8)), other = Checksum.sha1(Bytes("another's".utf8))
    /// A file that stands for a keychain that exists.
    let login: String

    // What the tools answer.
    /// The keychains that were made, each with the identity in it, and the search list.
    var keychains: [String: String?] = [:], list: [String]
    /// The key file's password, and whose identity is in it.
    var password = "the key's", identity = pin
    /// By a command's name, what it answers in place of doing it: nil for one that can't be started.
    var fails: [String: Answer?] = [:]
    /// Run as the command of this name is asked for.
    var before: [String: () -> Void] = [:]
    /// The certificate a signature is by.
    var signs: (String) -> String? = { _ in "the release's" }
    private(set) var signed: [(path: String, words: [String])] = []
    /// What op answers, by its words.
    var op: ([String], Bytes?) -> Answer = { _, _ in Answer(status: 1, said: Bytes("[ERROR] not yet\n".utf8)) }

    init(_ folder: String) throws {
        (self.folder, login) = (folder, "\(folder)/account/login.keychain-db")
        list = [login]
        values = ["RK_TOOL": "sample-tool", "RK_BINARY_ID_PREFIX": "com.example.sample-tool", "RK_RELEASE_SHA1": Self.pin, "RK_IDENTITY": "Example Signing",
                  "RK_SIGNING_OP_ACCOUNT_VAR": "ACCOUNT", "RK_SIGNING_OP_ITEM_VAR": "ITEM", "ACCOUNT": "example.1password.com", "ITEM": "op://Vault/Item",
                  "PATH": "\(folder)/tools", "HOME": "\(folder)/account","TMPDIR": "\(folder)/tmp"]
        for name in ["tools", "account", "tmp", "app"] { try FileManager.default.createDirectory(atPath: "\(folder)/\(name)", withIntermediateDirectories: true) }
        for name in ["security", "op", "keytool"] {
            try "made up".write(toFile: "\(folder)/tools/\(name)", atomically: false, encoding: .utf8)
            chmod("\(folder)/tools/\(name)", 0o755)
        }
        try write(login, "")
        hooks["rkse_obtain"] = { [unowned self] words in try gives(words, "local") }
        hooks["rk_wait_for_op"] = { _ in 0 }
        hooks["rk_no_trace"] = { _ in 0 }
    }

    /// The key as it comes, by VIA, into the file that was asked for.
    func gives(_ words: [String], _ via: String, password: String? = nil) throws -> Int32 {
        try write(words[3], "a key")
        values[via == "remote" ? "RK_KEY_PASSWORD" : "rkse_password"] = password ?? self.password
        values["RK_KEY_VIA"] = via
        return 0
    }
    /// A key source of the app's own, which gives a remote key.
    func hasKeySource(password: String? = nil) { hooks["rkse_obtain"] = { [unowned self] in try gives($0, "remote", password: password) } }

    @discardableResult
    func write(_ path: String, _ text: String) throws -> String {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(RawText.encode(text)).write(to: URL(fileURLWithPath: path))
        return path
    }

    var world: World {
        var world = World.made(values.filter { ["PATH", "HOME", "TMPDIR"].contains($0.key) }, folder: folder, git: { _, _ in Answer(out: Bytes("abc1234\n".utf8)) })
        world.launch = { [unowned self] in start($0) }
        return world
    }
    func complain(_ text: String) { said += text }
    func say(_ text: String) { printed += text }

    /// For another run, in a shell of its own.
    func reset() { (did, said, printed, given, signed, ended) = ([], "", "", [], [], false) }
    /// Signs PATHS, and how it ended.
    func sign(_ paths: [String], _ mode: String = "op", scripts: String? = nil, pin: String? = nil, list: (path: String, signature: String)? = nil) throws -> Int32 {
        reset()
        return try Signing(self, scripts: scripts ?? "\(folder)/scripts", world: world, say: say, complain: complain).run([mode] + paths, pin: pin, list: list)
    }
    /// What is left anywhere of a run that has ended.
    var left: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: "\(folder)/tmp")) ?? ["no folder"]) + keychains.keys.filter { $0.contains("release-signing") } + list.filter { $0.contains("release-signing") }
    }

    // MARK: - The shell

    func values(_ names: [String]) -> [String: String] { values.filter { names.contains($0.key) } }
    func set(_ name: String, _ value: String, exported: Bool) { values[name] = value }
    func unset(_ name: String) { values[name] = nil }
    func defines(_ hook: String) -> Bool { hooks[hook] != nil }
    func run(_ hook: String, _ arguments: [String], _ place: AppHalf.Place, input: AppHalf.Stream, output: AppHalf.Stream, errors: AppHalf.Stream) throws -> Int32 {
        did.append(hook == "rkse_report" ? ([hook] + arguments).joined(separator: " ") : hook)
        if hook == "rkse_report" { return hooks[hook].map { (try? $0(arguments)) ?? 1 } ?? 0 }
        let status = try hooks[hook]?(arguments) ?? 127
        if place == .shell, status != 0 { ended = true }
        return status
    }

    // MARK: - The system's tools

    private func start(_ start: World.Start) -> Answer? {
        given += start.words + start.environment.map { "\($0.key)=\($0.value)" }
        switch (start.words[0] as NSString).lastPathComponent {
        case "openssl": return start.run()
        case "op":
            guard case .bytes(let bytes) = start.input else { return asked(start, "op", nil) }
            return asked(start, "op", bytes)
        case "keytool": return asked(start, "keytool", nil)
        case "codesign": return asked(start, start.words.contains("--sign") ? "codesign" : "extract", nil)
        case "security":
            if start.words.count == 2, start.words[1] == "-i" {
                guard case .bytes(let line) = start.input, line.count <= 4095, line.filter({ $0 == 0x0A }).count == 1, line.last == 0x0A else { return Answer(status: 9, said: Bytes("more than one line".utf8)) }
                let words = Self.words(Bytes(line.dropLast()))
                var answer = asked(start, words[0], nil, words)
                if let status = answer?.status, status != 0 { answer!.said += Bytes("\(words[0]): returned \(status)\n".utf8) }
                return answer
            }
            let words = Array(start.words.dropFirst())
            return asked(start, words[0] == "list-keychains" && words.contains("-s") ? "set-list" : words[0], nil, words)
        default: return Answer(status: 99)
        }
    }

    /// One line as `security -i` takes it apart.
    static func words(_ line: Bytes) -> [String] {
        var words: [String] = [], word = Bytes(), inside = false, escaped = false
        for byte in line {
            if escaped { word.append(byte); escaped = false } else if byte == 0x5C, inside { escaped = true } else if byte == 0x22 {
                if inside { words.append(RawText.decode(word)); word = [] }
                inside.toggle()
            } else if inside { word.append(byte) }
        }
        return words
    }

    private func asked(_ start: World.Start, _ name: String, _ input: Bytes?, _ words: [String] = []) -> Answer? {
        did.append(name)
        before[name]?()
        if let answer = fails[name] { return answer }
        func refuses(_ status: Int32, _ why: String) -> Answer { Answer(status: status, said: Bytes("security: \(why)\n".utf8)) }
        switch name {
        case "op": return op(Array(start.words.dropFirst()), input)
        case "keytool": return keytool(start)
        case "codesign":
            let words = start.words, path = words.last!, at = words.firstIndex(of: "--keychain")
            if let at, !list.contains(words[at + 1]) || (keychains[words[at + 1]] ?? nil) == nil { return Answer(status: 1, said: Bytes("\(path): no identity found\n".utf8)) }
            signed.append((path, words))
            return Answer(said: Bytes("\(path): replacing existing signature\n".utf8))
        case "extract":
            // Found from the folder it is started in, as the real one finds it.
            let asked = start.words.last!
            if signed.contains(where: { [$0.path, "\(folder)/\($0.path)"].contains(asked) }), let by = signs(asked) { _ = try? write("\(start.folder)/cert0", by) }
            return Answer()
        case "list-keychains": return Answer(out: Bytes(list.map { "    \"\($0)\"\n" }.joined().utf8))
        case "set-list":
            list = Array(words.drop { $0 != "-s" }.dropFirst())
            return Answer()
        case "create-keychain":
            keychains[words.last!] = .some(nil)
            return Answer()
        case "delete-keychain": return keychains.removeValue(forKey: words[1]) == nil ? refuses(50, "no such keychain") : Answer()
        case "find-identity": return Answer(out: Bytes("  1) \((keychains[words.last!] ?? nil) ?? "none") \"Example Signing\" (CSSMERR_TP_NOT_TRUSTED)\n     1 identities found\n".utf8))
        case "import":
            guard words[5] == password else { return refuses(1, "SecKeychainItemImport: MAC verification failed during PKCS12 import (wrong password?)") }
            keychains[words[3]] = identity
            return Answer(out: Bytes("1 identity imported.\n".utf8))
        default: return keychains[words.last!] == nil ? refuses(50, "no such keychain") : Answer()
        }
    }

    /// A keystore is a text of its alias, password and subject, whose fingerprint is its subject's own sum.
    private func keytool(_ start: World.Start) -> Answer {
        func word(_ name: String) -> String { start.words.firstIndex(of: name).map { start.words[$0 + 1] } ?? "" }
        let file = word("-keystore"), password = start.environment[word("-storepass:env")] ?? ""
        if start.words.contains("-genkeypair") {
            _ = try? write(file, [word("-alias"), password, word("-dname")].joined(separator: "\n"))
            return Answer()
        }
        guard let held = (try? Files.read(file)).map({ RawText.decode($0).components(separatedBy: "\n") }), held.count == 3, held[0] == word("-alias"), held[1] == password else { return Answer(status: 1) }
        return Answer(out: Bytes("Alias name: \(held[0])\nCertificate fingerprints:\n\t SHA1: 00:11:22\n\t SHA256: \(Self.fingerprint(held[2]))\n".utf8))
    }
    static func fingerprint(_ subject: String) -> String {
        let sum = Array(Checksum.sha256(Bytes(subject.utf8)).uppercased())
        return stride(from: 0, to: 64, by: 2).map { String(sum[$0...($0 + 1)]) }.joined(separator: ":")
    }
}

extension ToolsTestCase {
    /// A DER certificate named NAME, made here by the real openssl.
    static func certificate(_ name: String) throws -> Bytes {
        let made = try XCTUnwrap(Programs.run("/usr/bin/openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=\(name)", "-days", "2", "-keyout", "/dev/null"]))
        return try XCTUnwrap(SigningIdentity.certificate(made.out))
    }
}
