import XCTest
@testable import ReleaseTools

/// Which certificate an app pins, where its identity is, what codesign is given for each piece, and what a shell
/// is told of them.
final class SigningSettingsTests: ToolsTestCase {
    private func stops(_ says: String, status: Int32 = 2, line: UInt = #line, _ run: () throws -> some Any) {
        XCTAssertThrowsError(try run(), line: line) { error in
            let stop = error as? Stop
            XCTAssertEqual(stop?.status, status, line: line)
            XCTAssertTrue(stop?.words.contains(says) == true, "\(error)", line: line)
        }
    }

    // MARK: - The pin

    func testThePin() throws {
        let root = try scratch(), certificate = try Self.certificate("one"), sum = Checksum.sha1(certificate), sha1 = String(repeating: "A1", count: 20)
        try write("\(root)/certificates/release.der", bytes: certificate)
        try write("\(root)/certificates/text.der", "no certificate")
        func pin(_ values: [String: String], folder: String = "/nowhere", root: String? = root) throws -> String {
            try SigningSettings.read(ToldShell(values), root: root, who: "test", home: nil).pin(folder: folder)
        }
        XCTAssertEqual(try pin(["RK_RELEASE_SHA1": sha1]), sha1)
        stops("no signing identity is pinned: RK_RELEASE_SHA1 in the app's settings is empty.\n  Run bin/signing-identity show (create, the first time), then pin what it prints, in a commit.") { try pin([:]) }
        stops("no signing identity is pinned: THE_PIN in bin/lib/settings.sh is empty.") { try pin(["RK_PIN_WHERE": "THE_PIN in bin/lib/settings.sh"]) }
        for bad in [sha1.lowercased(), "A1", sha1 + "A", "A1:" + sha1.dropFirst(3), sha1.dropLast() + "G"] { stops("RK_RELEASE_SHA1 in the app's settings is not a SHA-1 in upper case without colons.") { try pin(["RK_RELEASE_SHA1": bad]) } }

        let named = ["RK_CERTIFICATE": "certificates/release.der"]
        XCTAssertEqual(try pin(named), sum)
        XCTAssertEqual(try pin(["RK_CERTIFICATE": "\(root)/certificates/release.der"]), sum)
        // Asked again, with the pin it came to.
        XCTAssertEqual(try pin(named.merging(["RK_RELEASE_SHA1": sum]) { $1 }), sum)
        stops("the app sets both RK_CERTIFICATE (certificates/release.der) and RK_RELEASE_SHA1 (\(sha1)): keep RK_CERTIFICATE alone") { try pin(named.merging(["RK_RELEASE_SHA1": sha1]) { $1 }) }
        stops("no signing identity is pinned: the certificate gone.der isn't there.\n  Run bin/signing-identity create") { try pin(["RK_CERTIFICATE": "gone.der"]) }
        stops("the certificate certificates/text.der isn't a DER certificate.") { try pin(["RK_CERTIFICATE": "certificates/text.der"]) }
        chmod("\(root)/certificates/release.der", 0)
        // It is there, so a new identity is no answer.
        XCTAssertThrowsError(try pin(named)) { XCTAssertFalse(($0 as? Stop)?.words.contains("signing-identity") ?? true) }
        stops("the SHA-1 of the certificate certificates/release.der couldn't be worked out") { try pin(named) }
        chmod("\(root)/certificates/release.der", 0o644)
        // In ReleaseKit's own checkout, which is no app's, it is under the working directory.
        XCTAssertEqual(try pin(named, folder: root, root: nil), sum)
        stops("the certificate certificates/release.der isn't there") { try pin(named, folder: "/nowhere", root: nil) }
    }

    /// What install.app.sh sets once, there, and is never taken for nothing when it can't be read.
    func testWhatTheInstallersHalfSets() throws {
        let root = try scratch()
        try write("\(root)/release.der", bytes: try Self.certificate("one"))
        func taken(_ half: String, _ here: [String: String] = [:], conf: String = "", shared: Bool = true) throws -> [String: String] {
            try write("\(root)/install.app.sh", half)
            try write("\(root)/releasekit.conf", conf)
            return try SigningSettings.taken(here, root: root, shared: shared, who: "bin/x", home: nil)
        }
        let half = "RK_TOOL=sample-tool RK_DISPLAY_NAME='Sample Tool' RK_CERTIFICATE=release.der"
        XCTAssertEqual(try taken(half), ["RK_TOOL": "sample-tool", "RK_DISPLAY_NAME": "Sample Tool", "RK_CERTIFICATE": "release.der", "RK_SIGNING_NAME": "sample-tool", "RK_PIN_WHERE": "the certificate release.der"])
        // The same in both places is no fault, and what the app named itself stays.
        XCTAssertEqual(try taken(half, ["RK_TOOL": "sample-tool", "RK_CERTIFICATE": "release.der", "RK_PIN_WHERE": "there", "RK_SIGNING_NAME": "a-name"]), ["RK_DISPLAY_NAME": "Sample Tool"])
        for name in ["RK_TOOL", "RK_CERTIFICATE"] { refuses("\(name) is 'another' in the app's settings but") { try taken(half, [name: "another"]) } }
        // A SHA-1 in the app's settings: the certificate isn't read in its place.
        XCTAssertNil(try taken(half, ["RK_RELEASE_SHA1": "A"])["RK_CERTIFICATE"])
        XCTAssertEqual(try taken(half, shared: false), ["RK_CERTIFICATE": "release.der", "RK_PIN_WHERE": "the certificate release.der"])
        XCTAssertEqual(try taken(half, conf: "installer=own"), ["RK_PIN_WHERE": "RK_RELEASE_SHA1 in the app's settings"])
        // Nothing but a file read to its end can say it names none.
        for broken in ["RK_TOOL=a\nif then\n\(half)", "RK_TOOL='a\n\(half)", "cat <<END\n\(half)", "\(half)\nexit 0"] {
            refuses("install.app.sh couldn't be read whole, so which certificate it pins isn't known, and nothing was signed.") { try taken(broken) }
            XCTAssertNoThrow(try taken(broken, ["RK_RELEASE_SHA1": "A"]))
        }
        XCTAssertEqual(try taken("\(half)\nfalse")["RK_CERTIFICATE"], "release.der")
        // Never read twice for the names another has taken, and never in ReleaseKit's own checkout.
        try write("\(root)/install.app.sh", half)
        try write("\(root)/releasekit.conf", "")
        let shell = ToldShell(["rk_settings_shared_root": root])
        XCTAssertEqual(try SigningSettings.read(shell, root: root, who: "x", home: nil)["RK_TOOL"], "")
        XCTAssertEqual(try SigningSettings.taken([:], root: nil, who: "x", home: nil), ["RK_PIN_WHERE": "RK_RELEASE_SHA1 in the app's settings"])
    }

    // MARK: - Where the identity is

    func testWhereItIs() throws {
        let whole = ["RK_SIGNING_OP_ACCOUNT_VAR": "ACCOUNT", "RK_SIGNING_OP_ITEM_VAR": "ITEM", "ACCOUNT": "example.1password.com", "ITEM": "op://Vault/An Item"]
        func place(_ change: [String: String?]) throws -> SigningSettings.Place {
            let shell = ToldShell(whole.mapValues { Optional($0) }.merging(change) { $1 }.compactMapValues { $0 })
            return try SigningSettings.read(shell, root: nil, who: "x", home: nil).place(shell, who: "x")
        }
        let found = try place([:])
        XCTAssertTrue(found.account == "example.1password.com" && found.item.vault == "Vault" && found.item.title == "An Item" && found.item.reference == "op://Vault/An Item")
        for value in [nil, ""] as [String?] {
            stops("ACCOUNT is not set. Set it in your shell profile to the 1Password account that holds the signing keys, its sign-in address or account ID:\n  export ACCOUNT='<account>.1password.com'") { try place(["ACCOUNT": value]) }
            stops("ITEM is not set. Set it in your shell profile to the 1Password item (bin/signing-identity create prints it):\n  export ITEM='op://<vault>/<item>'") { try place(["ITEM": value]) }
            stops("the app sets no RK_SIGNING_OP_ACCOUNT_VAR") { try place(["RK_SIGNING_OP_ACCOUNT_VAR": value]) }
            stops("the app sets no RK_SIGNING_OP_ITEM_VAR") { try place(["RK_SIGNING_OP_ITEM_VAR": value]) }
        }
        // Both named in one run, each by whoever asks.
        stops("ACCOUNT is not set. Set it in your shell profile to the 1Password account that holds the signing keys, its sign-in address or account ID:\n  export ACCOUNT='<account>.1password.com'\nx: ITEM is not set.") { try place(["ACCOUNT": nil, "ITEM": nil]) }
        for bad in ["Item", "op://Vault", "op://Vault/", "op:///Item", "op://Vault/ ", "op://Vault/Item/field", "https://Vault/Item"] {
            XCTAssertNil(SigningSettings.Item(bad), bad)
            XCTAssertThrowsError(try place(["ITEM": bad])) { error in
                XCTAssertEqual((error as? Stop)?.words, "ITEM must be a 1Password item, op://VAULT/ITEM, with no field:\n  export ITEM='op://<vault>/<item>'")
            }
        }
        for name in ["RK_SIGNING_OP_ACCOUNT_VAR", "RK_SIGNING_OP_ITEM_VAR"] { stops("\(name) must be the name of a variable") { try place([name: "a b"]) } }
        stops("(a maker prints it)") { try SigningSettings.Item.read("X", nil, maker: "a maker") }
    }

    // MARK: - What is signed, and how

    /// A bundle with a helper, a library, a framework and a link, and a program beside it.
    private func app() throws -> (bundle: String, program: String) {
        let folder = try scratch(), bundle = "\(folder)/Sample Viewer.app", contents = "\(bundle)/Contents"
        func plist(_ path: String, _ values: [String: String]) throws { try write(path, bytes: Bytes(try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0))) }
        try plist("\(contents)/Info.plist", ["CFBundleExecutable": "Sample Viewer", "CFBundleIdentifier": "com.example.viewer"])
        try plist("\(contents)/Frameworks/Greeting.framework/Resources/Info.plist", ["CFBundleIdentifier": "com.example.greeting"])
        for path in ["MacOS/Sample Viewer", "Helpers/helper", "Frameworks/lib.dylib", "Frameworks/Greeting.framework/Greeting"] { try write("\(contents)/\(path)", bytes: MadeProgram.slice()) }
        try write("\(contents)/Resources/words.txt", "words")
        try write("\(contents)/Resources/empty.bundle/words.txt", "words")
        try FileManager.default.createSymbolicLink(atPath: "\(contents)/Helpers/link", withDestinationPath: "helper")
        return (bundle, try write("\(folder)/plain", bytes: MadeProgram.slice()))
    }

    func testEachPieceInsideOut() throws {
        let (bundle, program) = try app(), contents = "\(bundle)/Contents"
        func steps(_ runtime: String, _ entitlements: [String: String] = [:]) throws -> [Signing.Step] {
            try Signing.steps([bundle, program], SignatureRules(how: .adhoc, hardenedRuntime: runtime, entitlements: entitlements, prefix: "com.example", world: .made()))
        }
        let all = try steps("none")
        XCTAssertEqual(all.map(\.path), ["\(contents)/Frameworks/Greeting.framework/Greeting", "\(contents)/Frameworks/Greeting.framework", "\(contents)/Frameworks/lib.dylib", "\(contents)/Helpers/helper", bundle, program])
        XCTAssertEqual(all.map(\.identifier), ["com.example.Greeting", nil, "com.example.lib.dylib", "com.example.helper", nil, "com.example.plain"])
        XCTAssertEqual(all.map(\.runtime), Array(repeating: false, count: 6))
        XCTAssertEqual(try steps("bundles").map(\.runtime), [true, true, true, true, true, false])
        XCTAssertEqual(try steps("all").map(\.runtime), Array(repeating: true, count: 6))
        // Each by the identifier it is signed as, and none without the runtime that carries them.
        let given = ["com.example.viewer": "/v", "com.example.helper": "/h", "com.example.greeting": "/g", "com.example.plain": "/p"]
        XCTAssertEqual(try steps("bundles", given).map(\.entitlements), [nil, "/g", nil, "/h", "/v", nil])
        XCTAssertEqual(try steps("none", given).compactMap(\.entitlements), [])
        XCTAssertEqual(try steps("all", given).last?.words(identity: "-", keychain: nil), ["codesign", "--force", "--options", "runtime", "--entitlements", "/p", "--identifier", "com.example.plain", "--sign", "-", "--timestamp=none", program])
        XCTAssertThrowsError(try steps("some"))
        // A piece that can't be looked at is never passed over.
        chmod("\(contents)/Helpers/helper", 0)
        stops("the code inside Sample Viewer.app couldn't all be listed, so it wasn't signed", status: 1) { try steps("none") }
        chmod("\(contents)/Helpers/helper", 0o755)
        chmod("\(contents)/Helpers", 0)
        stops("the code inside Sample Viewer.app couldn't all be listed", status: 1) { try steps("none") }
        chmod("\(contents)/Helpers", 0o755)
    }

    func testWhatASigningRefusesToSign() throws {
        let made = try MadeSigning(try scratch()), app = "\(made.folder)/app", tool = try made.write("\(app)/sample-tool", "a program")
        func refused(_ says: String, _ paths: [String]? = nil, _ mode: String = "adhoc", scripts: String? = nil, with change: [String: String] = [:], line: UInt = #line) throws {
            let before = made.values
            made.values.merge(change) { $1 }
            defer { made.values = before }
            XCTAssertEqual(try made.sign(paths ?? [tool], mode, scripts: scripts), 2, line: line)
            XCTAssertTrue(made.said.hasPrefix(says), made.said, line: line)
            XCTAssertEqual(made.did, [], line: line)
        }
        for (mode, paths) in [("sometimes", [tool]), ("op", []), ("", [tool])] { try refused("usage: sign.sh op|adhoc <artifact>...\n", paths, mode) }
        let bundle = "\(app)/Real.app", link = "\(app)/Linked.app", folder = "\(app)/Not A Bundle"
        for path in [bundle, folder] { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: bundle)
        for path in ["\(app)/gone", folder, link] { try refused("sign.sh: not a binary or a .app bundle: \(path)\n", [path]) }
        try refused("sign.sh: RK_BINARY_ID_PREFIX is not set\n", with: ["RK_BINARY_ID_PREFIX": ""])
        try refused("sign.sh: no signing identity is pinned: ", nil, "op", with: ["RK_RELEASE_SHA1": ""])
        try refused("sign.sh: ACCOUNT is not set.", nil, "op", with: ["ACCOUNT": ""])

        // The app's own choices and files, of the app these scripts are vendored into, or RK_ROOT's.
        let scripts = "\(app)/vendor/ReleaseKit/scripts", other = "\(made.folder)/other"
        try made.write("\(app)/releasekit.conf", "hardened_runtime=all\n")
        try made.write("\(other)/releasekit.conf", "hardened_runtime=sometimes\n")
        for (path, name) in [(app, "a"), (other, "b")] { try write("\(path)/it.entitlements", bytes: Bytes(try PropertyListSerialization.data(fromPropertyList: [name: true], format: .xml, options: 0))) }
        try refused("sign.sh: releasekit.conf: not a setting: hardened_runtime=sometimes\nsign.sh: it takes installer=", scripts: scripts, with: ["RK_ROOT": other])
        let given = ["RK_ENTITLEMENTS": "com.example.sample-tool.sample-tool=it.entitlements"]
        made.values.merge(given) { $1 }
        XCTAssertEqual(try made.sign([tool], "adhoc", scripts: scripts), 0, made.said)
        XCTAssertEqual(made.signed[0].words[2...5], ["--options", "runtime", "--entitlements", "\(app)/it.entitlements"])
        try made.write("\(other)/releasekit.conf", "hardened_runtime=all\n")
        made.values["RK_ROOT"] = other
        XCTAssertEqual(try made.sign([tool], "adhoc", scripts: scripts), 0)
        XCTAssertEqual(made.signed[0].words[5], "\(other)/it.entitlements")
        made.values["RK_ROOT"] = nil
        // In ReleaseKit's own checkout, nothing is read from the folder it runs in.
        try refused("sign.sh: RK_ENTITLEMENTS gives com.example.sample-tool.sample-tool ", with: ["RK_ENTITLEMENTS": "com.example.sample-tool.sample-tool=gone"])
        try made.write("\(app)/releasekit.conf", "hardened_runtime=bundles\n")
        try refused("sign.sh: RK_ENTITLEMENTS gives entitlements to com.example.sample-tool.sample-tool, but nothing signed here is that, with the hardened runtime (hardened_runtime=bundles)\n", scripts: scripts)
        for bad in ["it.entitlements", "=it.entitlements", "a/b=it.entitlements", "a="] { try refused("sign.sh: RK_ENTITLEMENTS takes IDENTIFIER=PLIST words, not '\(bad)'\n", scripts: scripts, with: ["RK_ENTITLEMENTS": bad]) }

        // An app that shares its repository, named by another's root.
        try made.write("\(made.folder)/shared/ReleaseKit/scripts/sign.sh", "")
        let linked = "\(made.folder)/two"
        try FileManager.default.createDirectory(atPath: "\(linked)/vendor", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: "\(linked)/vendor/ReleaseKit", withDestinationPath: "\(made.folder)/shared/ReleaseKit")
        try refused("sign.sh: RK_ROOT is \(other), but this is the ReleaseKit of the app in \(linked), so nothing was signed: unset RK_ROOT.\n", scripts: "\(linked)/vendor/ReleaseKit/scripts", with: ["RK_ROOT": other,"RK_ENTITLEMENTS": ""])
    }

    // MARK: - What a shell is told

    func testWhatAShellIsTold() throws {
        let world = World.made()
        func told(_ what: String, _ values: [String: String]) throws -> [String: String] {
            let shell = ToldShell(values)
            try SigningAsk.answer(what, shell, who: "x", root: nil, world)
            return Dictionary(uniqueKeysWithValues: shell.answer.map { ($0.name, $0.value) })
        }
        let sha1 = String(repeating: "A", count: 40), account = ["RK_SIGNING_OP_ACCOUNT_VAR": "ACCOUNT", "ACCOUNT": "example.1password.com"]
        XCTAssertEqual(try told("settings", ["RK_TOOL": "a"]), ["RK_SIGNING_NAME": "a", "RK_PIN_WHERE": "RK_RELEASE_SHA1 in the app's settings", "rkse_settled": "yes"])
        XCTAssertEqual(try told("pin", ["RK_RELEASE_SHA1": sha1])["RK_RELEASE_SHA1"], sha1)
        let place = try told("place", account.merging(["RK_SIGNING_OP_ITEM_VAR": "ITEM", "ITEM": "op://Vault/Item"]) { $1 })
        XCTAssertTrue(place["RK_SIGNING_VAULT"] == "Vault" && place["RK_SIGNING_TITLE"] == "Item")
        XCTAssertEqual(try told("account", account), [:])
        XCTAssertThrowsError(try told("account", [:]))
        XCTAssertThrowsError(try told("anything", account))
        // Its input whole, or nothing of it.
        for input in ["RK_TOOL\0a\0", "RK_TOOL\0end\0", "", "RK_TOOL\0a\0end", "end\0end\0"] { XCTAssertEqual(SigningAsk.command(["settings", "x", ""], .made(input: Bytes(input.utf8))), 2, input) }
        XCTAssertEqual(SigningAsk.command(["settings", "x", ""], .made()), 2)
    }
}
