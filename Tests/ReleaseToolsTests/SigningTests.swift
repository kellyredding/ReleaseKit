import XCTest
@testable import ReleaseTools

/// What signing decides, and a whole signing over made-up tools: where each password goes, which identity is
/// taken, and what is left behind by every way out.
final class SigningTests: ToolsTestCase {
    private var made: MadeSigning!, tool = ""

    override func setUpWithError() throws {
        made = try MadeSigning(try scratch())
        tool = try made.write("\(made.folder)/app/sample-tool", "a program")
    }
    override func tearDown() {
        _ = Ending.shared.settle()
        super.tearDown()
    }

    /// The signing ended by STATUS and left nothing: no keychain, no folder, the list as it was, and no password
    /// anywhere it might be seen.
    private func ends(_ status: Int32, _ says: String, signs: Bool = false, line: UInt = #line) throws {
        let list = made.list
        XCTAssertEqual(try made.sign([tool]), status, made.said, line: line)
        XCTAssertEqual(made.said, says, line: line)
        XCTAssertEqual(made.signed.map(\.path), signs ? [tool] : [], line: line)
        XCTAssertEqual(made.list, list, line: line)
        clean(line: line)
    }
    private func clean(line: UInt = #line) {
        XCTAssertEqual(made.left, [], line: line)
        XCTAssertEqual(made.values["TMPDIR"], "\(made.folder)/tmp", line: line)
        for secret in [made.password, "another password"] {
            XCTAssertFalse(made.given.contains { $0.contains(secret) }, "a program was given the password", line: line)
            XCTAssertFalse((made.said + made.printed).contains(secret), made.said, line: line)
        }
        XCTAssertTrue(made.values["RK_KEY_PASSWORD"] == nil && made.values["rkse_password"] == nil, line: line)
    }

    // MARK: - The whole of it

    func testASigning() throws {
        try ends(0, "", signs: true)
        XCTAssertEqual(made.did, ["list-keychains", "rkse_obtain", "create-keychain", "set-keychain-settings", "unlock-keychain", "import", "set-key-partition-list", "find-identity",
                                  "list-keychains", "set-list", "codesign", "extract", "list-keychains", "set-list", "delete-keychain"])
        let words = made.signed[0].words, keychain = words[3]
        XCTAssertEqual(words, ["codesign", "--force", "--keychain", keychain, "--identifier", "com.example.sample-tool.sample-tool", "--sign", MadeSigning.pin, "--timestamp=none", tool])
        XCTAssertTrue(keychain.hasPrefix("\(made.folder)/tmp/releasekit-sign.") && keychain.hasSuffix("/release-signing.keychain-db"))
        // The shell is asked for the key with all an approver sees, its TMPDIR the signing's own folder meanwhile.
        var asked: [String] = [], folder = ""
        made.hooks["rkse_obtain"] = { [unowned made] words in (asked, folder) = (words, made!.values["TMPDIR"]!); return try made!.gives(words, "local") }
        made.values.merge(["RK_DISPLAY_NAME": "Sample Tool", "RK_SIGNING_WHAT": "sample-tool 1.2.3 (abc)", "RK_SIGNING_NAME": "a-name"]) { $1 }
        try ends(0, "", signs: true)
        XCTAssertEqual(asked, ["a-name", "Sample Tool", "sample-tool 1.2.3 (abc)", "\(folder)/signing.p12", "example.1password.com", "op://Vault/Item", "signing/p12"])
        XCTAssertTrue(folder.hasPrefix("\(made.folder)/tmp/releasekit-sign."))
        // One that was unset is unset again.
        made.values["TMPDIR"] = nil
        XCTAssertEqual(try made.sign([tool]), 0)
        XCTAssertNil(made.values["TMPDIR"])
    }

    /// Each piece of a bundle is by the release's certificate, its own path given from the folder the signing was run
    /// in: one signed by another inside it is never passed for the release's, nor one that can't be read.
    func testABundleByTheReleasesIdentity() throws {
        let bundle = "app/Sample.app", contents = "\(made.folder)/\(bundle)/Contents"
        try write("\(contents)/Info.plist", bytes: Bytes(try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": "Sample", "CFBundleIdentifier": "com.example.sample"], format: .xml, options: 0)))
        for path in ["MacOS/Sample", "Helpers/helper"] { try write("\(contents)/\(path)", bytes: MadeProgram.slice()) }
        let here = FileManager.default.currentDirectoryPath
        XCTAssertTrue(FileManager.default.changeCurrentDirectoryPath(made.folder))
        defer { FileManager.default.changeCurrentDirectoryPath(here) }
        // As codesign has it, which looks for what it is asked of from the folder it is started in.
        let signs = { (by: @escaping (String) -> String?) in { (path: String) in path.hasPrefix("/") ? by(path) : nil } }
        made.signs = signs { _ in "the release's" }
        made.hasKeySource()
        XCTAssertEqual(try made.sign([bundle, "app/sample-tool"]), 0, made.said)
        XCTAssertEqual(made.signed.map(\.path), ["\(bundle)/Contents/Helpers/helper", bundle, "app/sample-tool"])
        XCTAssertTrue(made.signed.allSatisfy { $0.words[2] == "--keychain" && $0.words.contains(MadeSigning.pin) })
        XCTAssertEqual(made.did.filter { $0.hasPrefix("rkse_report") }, ["rkse_report sample-tool signed"])
        clean()
        for (by, says) in [("another's", "helper is signed by certificate \(MadeSigning.other), not the pinned \(MadeSigning.pin)"), (nil, "no certificate could be read from helper's signature")] as [(String?, String)] {
            made.signs = signs { $0.hasSuffix("helper") ? by : "the release's" }
            XCTAssertEqual(try made.sign([bundle]), 1)
            XCTAssertEqual(made.said, "sign.sh: \(says)\n")
            XCTAssertTrue(made.did.last!.hasPrefix("rkse_report sample-tool failed "))
            clean()
        }
    }

    /// An archive's list is signed in the same signing, last, into a file of its own, and held to the pin as the rest.
    /// It is made once all else is signed, with the key asked for once.
    func testAListWithWhatItSigns() throws {
        let path = "\(made.folder)/app/files.sha256", signature = "\(path).signature"
        let list = Signing.List(path: path, signature: signature) { [unowned made] in made!.did.append("made"); try made!.write(path, "a list") }
        XCTAssertEqual(try made.sign([tool], list: list), 0, made.said)
        XCTAssertEqual(made.signed.map(\.path), [tool, path])
        XCTAssertEqual(Array(made.signed[1].words.dropFirst(4)), ["--identifier", "com.example.sample-tool.files.sha256", "--sign", MadeSigning.pin, "--timestamp=none", "--detached", signature, path])
        XCTAssertEqual(made.did.filter { ["rkse_obtain", "codesign", "made", "extract"].contains($0) }, ["rkse_obtain", "codesign", "made", "codesign", "extract", "extract"])
        XCTAssertTrue(made.given.contains(signature))
        clean()
        XCTAssertEqual(try made.sign([tool], "adhoc", list: list), 0, made.said)
        XCTAssertEqual(made.did, ["codesign", "made", "codesign"])
        made.signs = { $0 == path ? "another's" : "the release's" }
        XCTAssertEqual(try made.sign([tool], list: list), 1)
        XCTAssertEqual(made.said, "sign.sh: files.sha256 is signed by certificate \(MadeSigning.other), not the pinned \(MadeSigning.pin)\n")
        clean()
        // One that can't be made ends the signing there, and the key is gone as it is after any other.
        made.hasKeySource()
        XCTAssertEqual(try made.sign([tool], list: .init(path: path, signature: signature) { throw Stop("no list", status: 4) }), 4)
        XCTAssertEqual(made.said, "sign.sh: no list\n")
        XCTAssertEqual(made.signed.map(\.path), [tool])
        XCTAssertTrue(made.did.last!.hasPrefix("rkse_report sample-tool failed "))
        clean()
    }

    /// security takes a path that isn't whole for one in the account's own folder of keychains.
    func testAFolderForTemporaryFilesThatIsNoWholePath() throws {
        let here = FileManager.default.currentDirectoryPath
        XCTAssertTrue(FileManager.default.changeCurrentDirectoryPath(made.folder))
        defer { FileManager.default.changeCurrentDirectoryPath(here) }
        made.values["TMPDIR"] = "tmp"
        XCTAssertEqual(try made.sign([tool]), 0, made.said)
        XCTAssertTrue(made.signed[0].words[3].hasPrefix("\(made.folder)/tmp/releasekit-sign."), made.signed[0].words[3])
        XCTAssertEqual(made.left, [])
        // One whose path no line of security's can hold is refused before anyone is asked for the key.
        let broken = "\(made.folder)/a line\nbreak"
        try FileManager.default.createDirectory(atPath: broken, withIntermediateDirectories: true)
        for (folder, says) in [(broken, "the path of the folder for temporary files, TMPDIR, holds a line break or is too long, so macOS's security command can't be given it."), ("/nowhere", "no folder could be made under TMPDIR.")] {
            made.values["TMPDIR"] = folder
            XCTAssertEqual(try made.sign([tool]), 1)
            XCTAssertEqual(made.said, "Nothing was signed: \(says)\n")
            XCTAssertFalse(made.did.contains("rkse_obtain") || made.did.contains("create-keychain"))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: broken), [])
    }

    /// One security, the one the list was first read through, though it goes and PATH finds another by its name.
    func testASecurityThatGoes() throws {
        try made.write("\(made.folder)/other/security", "another")
        chmod("\(made.folder)/other/security", 0o755)
        made.values["PATH"] = "\(made.folder)/tools:\(made.folder)/other"
        made.before["codesign"] = { [unowned made] in unlink("\(made!.folder)/tools/security") }
        XCTAssertEqual(try made.sign([tool]), 0, made.said)
        XCTAssertEqual(Set(made.given.filter { $0.hasSuffix("/security") }), ["\(made.folder)/tools/security"])
    }

    /// The key's own folder that can't be taken away is never left without a word.
    func testAFolderThatStays() throws {
        var folder = ""
        made.before["codesign"] = { [unowned made] in
            folder = (made!.list.last! as NSString).deletingLastPathComponent
            _ = try? made!.write("\(folder)/held/it", "x")
            chmod("\(folder)/held", 0)
        }
        XCTAssertEqual(try made.sign([tool]), 0)
        XCTAssertEqual(made.said, "\(folder) couldn't be removed, and may hold the release key: remove it.\n")
        chmod("\(folder)/held", 0o755)
    }

    func testAdHocAsksForNothing() throws {
        made.values = made.values.filter { ["RK_BINARY_ID_PREFIX", "PATH", "TMPDIR", "HOME"].contains($0.key) }
        XCTAssertEqual(try made.sign([tool], "adhoc"), 0)
        XCTAssertEqual(made.did, ["codesign"])
        XCTAssertEqual(made.signed[0].words, ["codesign", "--force", "--identifier", "com.example.sample-tool.sample-tool", "--sign", "-", "--timestamp=none", tool])
        made.fails["codesign"] = .some(Answer(status: 3, said: Bytes("x: replacing existing signature\nx: main executable failed\n".utf8)))
        XCTAssertEqual(try made.sign([tool], "adhoc"), 3)
        XCTAssertEqual(made.printed, "x: main executable failed\n")
        for (answer, says) in [(Answer(status: 3), "sign.sh: codesign failed, so sample-tool wasn't signed\n"), (nil, "sign.sh: codesign couldn't be started, so sample-tool wasn't signed\n")] as [(Answer?, String)] {
            made.fails["codesign"] = .some(answer)
            XCTAssertNotEqual(try made.sign([tool], "adhoc"), 0)
            XCTAssertEqual(made.said, says)
        }
    }

    func testAKeySource() throws {
        made.hasKeySource()
        try ends(0, "", signs: true)
        // Told once, last of all, with its keychain gone and its own TMPDIR back.
        XCTAssertEqual(Array(made.did.suffix(2)), ["delete-keychain", "rkse_report sample-tool signed"])
        made.hooks["rkse_report"] = { [unowned made] _ in XCTAssertTrue(made!.left.isEmpty && made!.values["TMPDIR"] == "\(made!.folder)/tmp"); return 5 }
        try ends(0, "", signs: true)
        // A local key is no one's to report, whatever the caller's shell said before.
        made.values["RK_KEY_VIA"] = "remote"
        made.hooks["rkse_obtain"] = { [unowned made] in try made!.gives($0, "local") }
        try ends(0, "", signs: true)
        XCTAssertFalse(made.did.contains { $0.hasPrefix("rkse_report") })

        // Its refusal is its own, with its status, and one that failed having answered hears that it failed.
        let without = "To build without it: bin/package --local --sign adhoc\n"
        made.hooks["rkse_obtain"] = { _ in 3 }
        try ends(3, without)
        XCTAssertEqual(made.did, ["list-keychains", "rkse_obtain", "list-keychains", "delete-keychain"])
        made.hooks["rkse_obtain"] = { [unowned made] _ in made!.values["RK_KEY_VIA"] = "remote"; return 1 }
        try ends(1, without)
        XCTAssertEqual(made.did.last, "rkse_report sample-tool failed signing sample-tool failed at this machine")
        // It is told with no TMPDIR where there was none.
        made.values["TMPDIR"] = nil
        made.hooks["rkse_report"] = { [unowned made] _ in XCTAssertNil(made!.values["TMPDIR"]); return 0 }
        XCTAssertEqual(try made.sign([tool]), 1)
        XCTAssertTrue(made.did.last!.hasPrefix("rkse_report "))
    }

    /// The certificate install.app.sh names, of the app these scripts are vendored into, or of RK_ROOT's, and never one
    /// under the folder the signing is run in.
    func testThePinOfTheAppTheseScriptsAreIn() throws {
        let app = "\(made.folder)/app", other = "\(made.folder)/other", scripts = "\(app)/vendor/ReleaseKit/scripts"
        var pins: [String: String] = [:]
        for root in [app, other] {
            let certificate = try Self.certificate((root as NSString).lastPathComponent)
            pins[root] = Checksum.sha1(certificate)
            try write("\(root)/release.der", bytes: certificate)
            try made.write("\(root)/install.app.sh", "RK_CERTIFICATE=release.der\n")
        }
        made.values["RK_RELEASE_SHA1"] = nil
        // Each run in a shell of its own.
        let values = made.values
        func signs(_ root: String?, _ identity: String, _ settings: [String: String] = [:], scripts from: String? = nil) throws -> Int32 {
            made.values = values.merging(settings) { $1 }
            made.values["RK_ROOT"] = root
            made.identity = identity
            made.signs = { _ in nil }
            return try made.sign([tool], scripts: from ?? scripts)
        }
        // Each gets as far as the signature, whose stand-in names no certificate.
        for (root, settings) in [(nil, [:]), (nil, ["RK_CERTIFICATE": "release.der"]), (other, [:])] as [(String?, [String: String])] {
            XCTAssertEqual(try signs(root, pins[root ?? app]!, settings), 1)
            XCTAssertTrue(made.said == "sign.sh: no certificate could be read from sample-tool's signature\n" && made.signed.count == 1 && made.signed[0].words.contains(pins[root ?? app]!), made.said)
            XCTAssertEqual(try signs(root, pins[root == nil ? other : app]!, settings), 1)
            XCTAssertEqual(made.said, "Nothing was signed: 1Password's identity isn't the pinned \(pins[root ?? app]!) (the certificate release.der).\n")
        }
        XCTAssertEqual(try signs(nil, pins[app]!, ["RK_CERTIFICATE": "another.der"]), 2)
        XCTAssertTrue(made.said.hasPrefix("sign.sh: RK_CERTIFICATE is 'another.der' in the app's settings but 'release.der' in install.app.sh") && made.did.isEmpty, made.said)
        XCTAssertEqual(try signs(nil, pins[app]!, scripts: "\(made.folder)/scripts"), 2)
        XCTAssertTrue(made.said.hasPrefix("sign.sh: no signing identity is pinned: RK_RELEASE_SHA1 in the app's settings is empty.") && made.did.isEmpty, made.said)
    }

    // MARK: - What is refused

    func testAnotherIdentityIsNeverTaken() throws {
        made.identity = MadeSigning.other
        try ends(1, "Nothing was signed: 1Password's identity isn't the pinned \(MadeSigning.pin) (RK_RELEASE_SHA1 in the app's settings).\n")
        made.hasKeySource()
        made.values["RK_KEY_SOURCE_NAME"] = "the stand-in signer"
        try ends(1, "Nothing was signed: The stand-in signer's identity isn't the pinned \(MadeSigning.pin) (RK_RELEASE_SHA1 in the app's settings).\n")
        XCTAssertEqual(made.did.last, "rkse_report sample-tool failed the identity isn't the pinned one")
        XCTAssertFalse(made.did.contains("set-list"))
        made.hasKeySource(password: "another password")
        try ends(1, "security: SecKeychainItemImport: MAC verification failed during PKCS12 import (wrong password?)\nNothing was signed: the password from the stand-in signer didn't open its identity file.\n")
        // A local key is 1Password's, whatever a key source is called.
        made.hooks["rkse_obtain"] = { [unowned made] in try made!.gives($0, "local") }
        try ends(1, "Nothing was signed: 1Password's identity isn't the pinned \(MadeSigning.pin) (RK_RELEASE_SHA1 in the app's settings).\n")
        made.hasKeySource()

        // What was signed is held to it again, and a signature that can't be read is no pass.
        made.identity = MadeSigning.pin
        for (by, says) in [("another's", "sample-tool is signed by certificate \(MadeSigning.other), not the pinned \(MadeSigning.pin)"), (nil, "no certificate could be read from sample-tool's signature")] as [(String?, String)] {
            made.signs = { _ in by }
            try ends(1, "sign.sh: \(says)\n", signs: true)
            XCTAssertTrue(made.did.last!.hasPrefix("rkse_report sample-tool failed "))
        }
        made.signs = { _ in "the release's" }
        made.fails["codesign"] = .some(Answer())
        try ends(1, "sign.sh: no certificate could be read from sample-tool's signature\n")
    }

    func testTheCertificateThatChangesAsItIsBuilt() throws {
        let certificate = try Self.certificate("one"), pin = Checksum.sha1(certificate), file = "\(made.folder)/app/release.der"
        try write(file, bytes: certificate)
        made.values.merge(["RK_CERTIFICATE": "release.der", "RK_RELEASE_SHA1": pin, "RK_ROOT": "\(made.folder)/app"]) { $1 }
        made.identity = pin
        made.signs = { _ in nil }
        XCTAssertEqual(try made.sign([tool], pin: pin), 1)
        XCTAssertEqual(made.signed.count, 1, made.said)
        let other = try Self.certificate("other")
        try write(file, bytes: other)
        XCTAssertEqual(try made.sign([tool], pin: pin), 1)
        XCTAssertEqual(made.said, "sign.sh: the app's certificate is \(Checksum.sha1(other)) now, not \(pin), which it was as the build began, so nothing was signed.\n")
        XCTAssertEqual(made.did, [])
        made.values["RK_CERTIFICATE"] = nil
        made.values["RK_RELEASE_SHA1"] = MadeSigning.other
        XCTAssertEqual(try made.sign([tool], pin: pin), 1)
        XCTAssertEqual(made.did, [])
    }

    func testAPasswordThatCantBeTaken() throws {
        let line = "password holds a line break or is too long, so macOS's security command can't be given it safely.\n"
        for remote in [false, true] {
            let whose = remote ? "The key source's" : "1Password's"
            for password in ["a\nhelp", "\n", String(repeating: "x", count: 4000), String(repeating: "\"", count: 2000)] {
                if remote { made.hasKeySource(password: password) } else { made.hooks["rkse_obtain"] = { [unowned made] in try made!.gives($0, "local", password: password) } }
                try ends(1, "Nothing was signed: \(whose) \(line)")
                XCTAssertFalse(made.did.contains("create-keychain"))
            }
            if remote { made.hasKeySource(password: "another password") } else { made.hooks["rkse_obtain"] = { [unowned made] in try made!.gives($0, "local", password: "another password") } }
            let security = "security: SecKeychainItemImport: MAC verification failed during PKCS12 import (wrong password?)\n"
            try ends(1, security + (remote ? "Nothing was signed: the password from the key source didn't open its identity file.\n" : ""))
            if remote { XCTAssertEqual(made.did.last, "rkse_report sample-tool failed the password didn't open the identity") }
            // None at all, and no file.
            if remote { made.hasKeySource(password: "") } else { made.hooks["rkse_obtain"] = { [unowned made] in try made!.gives($0, "local", password: "") } }
            try ends(1, "Nothing was signed: the key source returned no identity file or no password.\n")
        }
        made.hooks["rkse_obtain"] = { [unowned made] _ in made!.values.merge(["RK_KEY_VIA": "remote", "RK_KEY_PASSWORD": "x", "RK_KEY_SOURCE_NAME": "the signer"]) { $1 }; return 0 }
        try ends(1, "Nothing was signed: the signer returned no identity file or no password.\n")

        // Any other reaches it as it is.
        for password in ["a \"b\" c\\\"d' $HOME #é€\\", "\\", "\"", " ", "\u{1}\t", RawText.decode([0xE9, 0x41])] {
            made.password = password
            made.hasKeySource()
            XCTAssertEqual(try made.sign([tool]), 0, made.said)
            XCTAssertEqual(made.left, [])
        }
    }

    func testTheWordsSecurityIsGiven() {
        XCTAssertEqual(SecurityTool.line(["a b", "c\"d", "e\\f"]).map { RawText.decode($0) }, #""a b" "c\"d" "e\\f" "#)
        XCTAssertNotNil(SecurityTool.line([String(repeating: "x", count: 4091)]))
        for words in [[String(repeating: "x", count: 4092)], ["a\nb"], ["a\0b"]] { XCTAssertNil(SecurityTool.line(words)) }
        XCTAssertEqual(SecurityTool.withoutReturned(Bytes("security: why\nimport: returned -1\nimport: returned 51\n".utf8), "import"), Bytes("security: why\n".utf8))
        XCTAssertEqual(SecurityTool.withoutReturned(Bytes("other: returned 1\nimport: returned nothing\n".utf8), "import"), Bytes("other: returned 1\nimport: returned nothing\n".utf8))
        let pin = MadeSigning.pin
        for (said, holds) in [("  1) \(pin) \"A\"", true), ("  2) \(pin.lowercased()) \"A\"\n", true), ("", false), ("  1) \(MadeSigning.other) \"\(pin)\"", false), ("\(pin)", false), ("x) \(pin)", false), (") \(pin)", false)] {
            XCTAssertEqual(SecurityTool.holds(pin, Bytes(said.utf8)), holds, said)
        }
        XCTAssertFalse(SecurityTool.holds("", Bytes("  1)  \"A\"".utf8)))
        let password = NewPassword.hex(24)
        XCTAssertTrue(password.utf8.count == 48 && password != NewPassword.hex(24))
    }

    /// Each tool that fails, can't be started or says nothing, at each step.
    func testAToolThatFails() throws {
        let nothing = "Nothing was signed: macOS's security command ", why = Answer(status: 51, said: Bytes("security: why\n".utf8))
        for remote in [false, true] {
            if remote { made.hasKeySource() }
            func refused(_ name: String, _ answer: Answer?, _ status: Int32?, _ says: String, signed: Bool = false, line: UInt = #line) throws {
                made.fails = [name: answer]
                let ended = try made.sign([tool])
                if let status { XCTAssertEqual(ended, status, name, line: line) } else { XCTAssertNotEqual(ended, 0, name, line: line) }
                XCTAssertTrue(made.said.hasPrefix(says), "\(name): \(made.said)", line: line)
                XCTAssertEqual(made.signed.isEmpty, !signed, name, line: line)
                XCTAssertEqual(made.list, [made.login], name, line: line)
                clean(line: line)
                if remote, made.did.contains("rkse_obtain") { XCTAssertTrue(made.did.last!.hasPrefix("rkse_report sample-tool failed "), name, line: line) }
                XCTAssertEqual(made.did.filter { $0.hasPrefix("rkse_report") }.count, remote && made.did.contains("rkse_obtain") ? 1 : 0, line: line)
            }
            for name in ["create-keychain", "set-keychain-settings", "unlock-keychain", "set-key-partition-list", "find-identity", "set-list"] {
                try refused(name, why, 51, "security: why\n")
                try refused(name, Answer(status: 51), 1, "\(nothing)failed, saying nothing.\n")
                try refused(name, nil, 1, "\(nothing)couldn't be started.\n")
            }
            try refused("import", nil, 1, "\(nothing)couldn't be started.\n")
            try refused("import", why, 1, remote ? "security: why\nNothing was signed: the password from the key source didn't open its identity file.\n" : "security: why\n")
            for name in ["create-keychain", "import", "find-identity"] { try refused(name, Answer(), nil, "") }
            try refused("set-list", Answer(), 1, "")
            try refused("codesign", Answer(status: 4), 4, "sign.sh: codesign failed, so sample-tool wasn't signed\n")
            try refused("codesign", nil, 1, "sign.sh: codesign couldn't be started, so sample-tool wasn't signed\n")
            for answer in [Answer(status: 1), Answer(), nil] { try refused("extract", answer, 1, "sign.sh: no certificate could be read from sample-tool's signature\n", signed: true) }
            // Before the key is asked for.
            for answer in [Answer(status: 1), nil] { try refused("list-keychains", answer, 1, "Nothing was signed: the keychain search list couldn't be read") }
            XCTAssertFalse(made.did.contains("rkse_obtain"))
        }
        made.fails = [:]
        unlink("\(made.folder)/tools/security")
        try ends(1, "Nothing was signed: there's no security command on PATH.\n")
        // A folder of that name is no command.
        try FileManager.default.createDirectory(atPath: "\(made.folder)/tools/security", withIntermediateDirectories: true)
        try ends(1, "Nothing was signed: there's no security command on PATH.\n")
        XCTAssertEqual(made.did, [])
    }

    // MARK: - The search list

    func testASearchListThatNamesNothing() throws {
        let says = "Nothing was signed: the keychain search list names no keychain that exists, so it was left as it is.\n"
        for list in [[], ["/nowhere/a.keychain-db"]] {
            made.list = list
            try ends(1, says)
            XCTAssertEqual(made.did, ["list-keychains", "list-keychains", "delete-keychain"])
            // A key source that was never asked hears nothing, whatever the caller's shell says of one.
            made.values["RK_KEY_VIA"] = "remote"
            try ends(1, says)
            XCTAssertEqual(made.did, ["list-keychains", "list-keychains", "delete-keychain"])
        }
        // Once the key is here: nothing signed, and the key source told.
        made.list = [Self.root]
        made.hasKeySource()
        made.before["find-identity"] = { [unowned made] in made!.list = [] }
        XCTAssertEqual(try made.sign([tool]), 1)
        XCTAssertTrue(made.said == says && made.list == [] && made.signed.isEmpty && made.did.last == "rkse_report sample-tool failed the keychain search list names no keychain that exists", made.said)
        clean()
    }

    func testTheListIsPutBackAsItIsThen() throws {
        let other = try made.write("\(made.folder)/account/other.keychain-db", ""), gone = "/nowhere/gone.keychain-db", also = "/nowhere/also.keychain-db"
        let login = made.login
        /// A signing while which the others on the list become MEANWHILE.
        func signs(_ meanwhile: [String], _ after: [String]?, says: String, line: UInt = #line) throws {
            made.list = [login]
            made.before["codesign"] = { [unowned made] in made!.list = meanwhile + [made!.list.last!] }
            XCTAssertEqual(try made.sign([tool]), 0, made.said, line: line)
            after.map { XCTAssertEqual(made.list, $0, line: line) }
            XCTAssertEqual(made.said, says, line: line)
        }
        // Another signing's, added meanwhile, stays; one that is gone isn't set again.
        try signs([other, login], [other, login], says: "")
        try signs([login, gone], [login], says: "The keychain search list was put back without \(gone), which doesn't exist.\n")
        try signs([gone, other, also], [other], says: "The keychain search list was put back without \(gone), \(also), which don't exist.\n")
        try signs([gone], nil, says: "The keychain search list wasn't put back: no keychain on it but the signing's own exists.\n")
        XCTAssertEqual(made.did.filter { $0 == "set-list" }.count, 1)

        let own = ["/tmp/a", "/private/tmp/a"]
        func restore(_ list: [String], _ there: String...) -> SecurityTool.Restore { SecurityTool.restore(list, without: own, exists: there.contains) }
        XCTAssertEqual(restore([], "/b"), .nothing)
        XCTAssertEqual(restore(["/b"], "/b"), .nothing)
        XCTAssertEqual(restore(["/b", "/private/tmp/a"], "/b"), .set(["/b"], gone: []))
        XCTAssertEqual(restore(["/tmp/a", "/b", "/c"], "/c"), .set(["/c"], gone: ["/b"]))
        XCTAssertEqual(restore(["/tmp/a"]), .left)
        XCTAssertEqual(restore(["/b", "/tmp/a"]), .left)
        XCTAssertEqual(SecurityTool.paths(Bytes("    \"/a b/c\"\n\n\t\"/d\"\n/e\n".utf8)), ["/a b/c", "/d", "/e"])
    }
}
