import XCTest
@testable import ReleaseTools

/// bin/vendor and the vendored bin/check and bin/assemble: what is refused, written and found. The kit is a copy of
/// this tree in a repository of its own, tagged v0.0.0, and the app is the sample one, vendored once for them all.
final class VendorTests: ToolsTestCase {
    private static var made: (folder: String, kit: Repo)?
    private static func make(_ folder: String) throws -> (folder: String, kit: Repo) {
        if let made { return made }
        let kit = try Repo("\(folder)/kit", home: "\(folder)/home"), files = FileManager.default
        for path in VendoredPaths.all + ["README.md", ".gitignore"] {
            try files.createDirectory(atPath: ("\(kit.root)/\(path)" as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try files.copyItem(atPath: "\(root)/\(path)", toPath: "\(kit.root)/\(path)")
        }
        try kit.git("add", "-A")
        try kit.git("commit", "-qm", "a kit")
        try kit.git("tag", "v0.0.0")
        let app = "\(folder)/vendored"
        try files.copyItem(atPath: "\(root)/test/sample-app", toPath: app)
        try Vendor(kit: kit.root, world: kit.world(), say: { _ in }, complain: { _ in }).run(app: app, name: "v0.0.0")
        made = (folder, kit)
        return made!
    }
    override class func tearDown() {
        if let made { try? FileManager.default.removeItem(atPath: made.folder) }
        made = nil
        super.tearDown()
    }

    private var app = "", kit: Repo!
    private var out: [String] = [], err: [String] = []
    private var copy: String { "\(app)/vendor/ReleaseKit" }

    override func setUpWithError() throws {
        if Self.made == nil {
            var template = Array("\(NSTemporaryDirectory())/releasekit-vendor-tests.XXXXXX".utf8CString)
            _ = try Self.make(String(cString: realpath(mkdtemp(&template), nil)))
        }
        kit = Self.made!.kit
        app = "\(try scratch())/app"
        try FileManager.default.copyItem(atPath: "\(Self.made!.folder)/vendored", toPath: app)
    }

    /// The app as it is before anything is vendored into it.
    private func fresh(_ conf: String...) throws {
        try FileManager.default.removeItem(atPath: app)
        try FileManager.default.copyItem(atPath: "\(Self.root)/test/sample-app", toPath: app)
        if !conf.isEmpty { try write("\(app)/releasekit.conf", conf.joined(separator: "\n")) }
    }
    private func vendor(_ name: String = "v0.0.0", from: Repo? = nil, into: String? = nil) -> String? {
        (out, err) = ([], [])
        let kit = from ?? kit!
        do {
            try Vendor(kit: kit.root, world: world(kit), say: { self.out.append($0) }, complain: { self.err.append($0) }).run(app: into ?? app, name: name)
            return nil
        } catch { return (error as? Stop)?.words ?? "\(error)" }
    }
    private func world(_ kit: Repo) -> World {
        var world = kit.world()
        world.program = World.starting(kit.environment)
        return world
    }
    private func run(_ mode: String) -> Int32 {
        (out, err) = ([], [])
        do {
            return try VendorCheck(app: app, world: world(kit),say: { self.out.append($0) }, complain: { self.err.append($0) }).run(mode)
        } catch {
            err.append((error as? Stop)?.words ?? (error as? Refusal).map { "vendor-check: \($0.words)" } ?? "\(error)")
            return (error as? Stop)?.status ?? 1
        }
    }
    private func finds(_ faults: String..., file: StaticString = #filePath, line: UInt = #line) {
        let status = run("check")
        XCTAssertEqual(status, faults.isEmpty ? 0 : 1, file: file, line: line)
        XCTAssertEqual(err, faults.map { "vendor-check: \($0)" }, file: file, line: line)
    }
    private func edit(_ path: String, _ change: (String) -> String) throws {
        let mode = try FileManager.default.attributesOfItem(atPath: "\(app)/\(path)")[.posixPermissions]!
        try write("\(app)/\(path)", bytes: RawText.encode(change(RawText.decode(try Files.read("\(app)/\(path)")))))
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: "\(app)/\(path)")
    }
    private func text(_ path: String) -> String { (try? Files.read("\(app)/\(path)")).map { RawText.decode($0) } ?? "nothing there" }
    private func isThere(_ path: String) -> Bool { Files.kind("\(app)/\(path)") != nil }

    // MARK: - What is refused

    func testWhatItRefuses() throws {
        try fresh()
        let own = "'0.0.0' is not a release tag like v1.2.3, nor the full sha of a commit of main."
        for (name, says) in [
            ("0.0.0", own), ("v1.2", own.replacingOccurrences(of: "0.0.0", with: "v1.2")), ("v1.2.3-rc", own.replacingOccurrences(of: "0.0.0", with: "v1.2.3-rc")),
            ("v9.9.9", "this ReleaseKit checkout has no tag v9.9.9."),
            (String(repeating: "0", count: 40), "this ReleaseKit checkout has no commit \(String(repeating: "0", count: 40))."),
        ] { XCTAssertEqual(vendor(name), "bin/vendor: \(says)") }
        XCTAssertEqual(vendor(into: kit.root), "bin/vendor: an app vendors ReleaseKit, not ReleaseKit itself.")
        XCTAssertEqual(vendor(into: "\(app)/nowhere"), "bin/vendor: no app checkout at \(app)/nowhere.")
        try write("\(app)/releasekit.conf", "installer=sometimes")
        XCTAssertTrue(vendor()?.hasPrefix("vendor-check: releasekit.conf: not a setting: installer=sometimes\nvendor-check: it takes installer=assembled|own, ") == true)
        unlink("\(app)/releasekit.conf")
        unlink("\(app)/install.app.sh")
        XCTAssertEqual(vendor(), "bin/vendor: \(app) has no install.app.sh, the app's half of an assembled install.sh. An app that keeps its own install.sh says installer=own in releasekit.conf (README.md).")
        XCTAssertFalse(isThere("vendor") || isThere("install.sh"))
        for words in [[], ["app"], ["app", "v0.0.0", "more"]] { XCTAssertEqual(Vendor.command([kit.root] + words, kit.world()), 2) }
    }

    /// A commit's id is its tree's, so each case here has a kit of its own.
    func testOnlyFromACleanCheckoutAtThatVeryCommit() throws {
        let folder = try scratch()
        try FileManager.default.copyItem(atPath: kit.root, toPath: "\(folder)/kit")
        let kit = try Repo("\(folder)/kit", home: "\(folder)/home")
        try fresh()
        try kit.put("untracked", "one")
        XCTAssertEqual(vendor(from: kit), "bin/vendor: this ReleaseKit checkout has changes; vendor from a clean tree.")
        unlink("\(kit.root)/untracked")
        func short(_ name: String) throws -> String { try kit.git("rev-parse", "--short", name) }
        try kit.git("commit", "-q", "--allow-empty", "-m", "another release")
        try kit.git("tag", "v0.0.1")
        XCTAssertEqual(vendor(from: kit), "bin/vendor: this ReleaseKit checkout is at v0.0.1, \(try short("HEAD")), not v0.0.0 (\(try short("v0.0.0"))), so it would vendor another release's files; check out v0.0.0 here (git checkout v0.0.0), then vendor again.")
        try kit.git("commit", "-q", "--allow-empty", "-m", "past every tag")
        XCTAssertTrue(vendor("v0.0.1", from: kit)?.hasPrefix("bin/vendor: this ReleaseKit checkout is at \(try short("HEAD")), not v0.0.1 (") == true)

        // An untagged commit of main, by its full sha, once it is pushed.
        let main = try kit.git("rev-parse", "HEAD"), twelve = String(main.prefix(12))
        XCTAssertEqual(vendor(twelve, from: kit), "bin/vendor: '\(twelve)' is not a release tag like v1.2.3, nor the full sha of a commit of main.")
        let unpushed = "bin/vendor: \(twelve) is not on this checkout's origin/main: vendor only a commit of main that is pushed (git fetch origin, then check it out)."
        XCTAssertEqual(vendor(main, from: kit), unpushed)
        try kit.git("update-ref", "refs/remotes/origin/main", main)
        try kit.git("checkout", "-q", "v0.0.0")
        XCTAssertEqual(vendor(main, from: kit), "bin/vendor: this ReleaseKit checkout is at v0.0.0, \(try short("HEAD")), not main's \(twelve), so it would vendor another commit's files; check out that commit here (git checkout \(main)), then vendor again.")
        XCTAssertFalse(isThere("vendor") || isThere("install.sh"))
        try kit.git("checkout", "-q", "main")
        XCTAssertNil(vendor(main, from: kit))
        XCTAssertEqual(out.last, "bin/vendor: vendored ReleaseKit main at \(twelve) into \(copy) (installer=assembled)")
        XCTAssertEqual(text("vendor/ReleaseKit/VERSION"), "main\n\(main)\n")
        XCTAssertTrue(text("install.sh").contains("\n# Assembled from install.app.sh and ReleaseKit main's install-core.sh\n"))
        XCTAssertEqual(run("copy"), 0)
        XCTAssertEqual(out, ["vendor-check: vendor/ReleaseKit is ReleaseKit main's, and install.sh is its assembly"])
        try kit.git("commit", "-q", "--allow-empty", "-m", "on main, not pushed")
        XCTAssertEqual(vendor(try kit.git("rev-parse", "HEAD"), from: kit)?.contains("is not on this checkout's origin/main"), true)
        XCTAssertEqual(VendoredCopy.version(at: copy).commit, main)
    }

    // MARK: - What is written

    func testAVendoredCopy() throws {
        // Every file of each path listed, as it is in the tree, its mode too, and what bin/vendor writes beside them.
        let written = ["SHA256SUMS", "VERSION", "bin/assemble", "bin/check"]
        let held = try Files.tree(copy).filter { $0.kind != .folder }.map(\.path)
        XCTAssertEqual(held.filter { !written.contains($0) }, try kit.git("ls-tree", "-r", "--name-only", "v0.0.0", "--", ".").split(separator: "\n").map(String.init)
            .filter { file in VendoredPaths.all.contains { file == $0 || file.hasPrefix("\($0)/") } }.sorted(by: Files.bytesBefore))
        for file in held where !written.contains(file) {
            XCTAssertEqual(try Files.read("\(copy)/\(file)"), try Files.read("\(kit.root)/\(file)"), file)
            XCTAssertEqual(Files.isProgram("\(copy)/\(file)"), Files.isProgram("\(kit.root)/\(file)"), file)
        }
        XCTAssertTrue(written.allSatisfy(held.contains))
        // What an app starts or includes from there, by name, whatever the list of paths says.
        XCTAssertEqual(held.filter { $0.hasPrefix("bin/") || !$0.contains("/") }, ["Package.swift", "SHA256SUMS", "VERSION", "bin/assemble", "bin/check", "bin/clean-env", "bin/full-check", "bin/install-test", "bin/keychain-list-guard",
                                                                                   "bin/side-by-side", "bin/spec-split", "bin/test-limit", "bin/two-stage", "releasekit-xcode.mk", "releasekit.mk"])
        XCTAssertEqual(Set(held.filter { $0.hasPrefix("Sources/") || $0.hasPrefix("scripts/") }), Set(try ["Sources", "scripts"].flatMap { top in try Files.tree("\(Self.root)/\(top)").filter { $0.kind == .file }.map { "\(top)/\($0.path)" } }))
        // None of the kit's own tests, its tooling or a rule of its own.
        XCTAssertEqual(held.filter { $0.hasPrefix("test/") }, ["test/forwarder", "test/installer", "test/saved-env"])
        XCTAssertFalse(held.contains { $0.hasPrefix("Tests/") || "/\($0)".contains("/.") })
        XCTAssertEqual(held.filter { $0.hasPrefix("Lint/") }, ["Lint/Canary/task-tuple.swift", "Lint/Canary/task-var.swift", "Lint/rule-tests/task-closure-reassigned-var-test.yml",
                                                               "Lint/rule-tests/task-closure-tuple-await-test.yml", "Lint/rules/task-closure-reassigned-var.yml", "Lint/rules/task-closure-tuple-await.yml"])
        for path in VendoredPaths.all { XCTAssertTrue(Files.isThere("\(Self.root)/\(path)"), "\(path) is listed, and isn't in this tree") }
        XCTAssertEqual(text("vendor/ReleaseKit/VERSION"), "v0.0.0\n\(try kit.git("rev-parse", "v0.0.0"))\n")
        // The checksums are shasum's own, which checks them, and cover each file but themselves.
        let sums = try XCTUnwrap(Programs.run("/usr/bin/shasum", ["-a", "256", "-c", "--quiet", "SHA256SUMS"], in: copy))
        XCTAssertEqual(sums.status, 0, RawText.decode(sums.out))
        XCTAssertEqual(VendoredCopy.lines(try Files.read("\(copy)/SHA256SUMS")).map(\.file), held.filter { $0 != "SHA256SUMS" })

        // The installer: the app's half before the core, inside one { … }, and the linter's approval of it.
        let installer = text("install.sh")
        XCTAssertTrue(installer.hasPrefix("#!/usr/bin/env bash\n# Assembled from install.app.sh and ReleaseKit v0.0.0's install-core.sh\n"))
        XCTAssertEqual(installer.components(separatedBy: "\n{\n").count, 2)
        XCTAssertTrue(installer.contains("\nshift\nrki_fetch=gh   # releasekit.conf's fetch\n") && installer.hasSuffix("\nRELEASEKIT_INSTALL_SH\n}\n") && !installer.contains("\nRK_RELEASE_SHA1="))
        XCTAssertLessThan(try XCTUnwrap(installer.range(of: "RK_REPO=\"example/sample-tool\"")).lowerBound, try XCTUnwrap(installer.range(of: "rki_record=")).lowerBound)
        XCTAssertTrue(Files.isProgram("\(app)/install.sh"))
        for name in Assembly.hooks { XCTAssertTrue(Files.isProgram("\(app)/.githooks/\(name)")) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "\(app)/.githooks").sorted(), Assembly.hooks.sorted())
        try write("\(app)/pinned.sh", bytes: Assembly.installer(tag: "v0.0.0", fetch: "curl", pin: .init(certificate: "certificates/release.der", sha1: String(repeating: "A", count: 40)),
                                                               ended: try Files.read("\(copy)/scripts/ended.sh"), half: try Files.read("\(app)/install.app.sh"), core: try Files.read("\(copy)/scripts/install-core.sh")))
        // And of the text each hands over, which the linter takes for no script.
        func handed(_ file: String) throws { try write("\(app)/handed-\(file)", "#!/bin/bash\n" + XCTUnwrap(text(file).components(separatedBy: "9<<'RELEASEKIT_INSTALL_SH'\n").last).components(separatedBy: "RELEASEKIT_INSTALL_SH\n")[0]) }
        for file in ["install.sh", "pinned.sh"] { try handed(file) }
        let lint = try XCTUnwrap(Programs.run(try XCTUnwrap(Programs.find("shellcheck", path: Repo.path)), ["--norc", "install.sh", "pinned.sh", "handed-install.sh", "handed-pinned.sh", "vendor/ReleaseKit/bin/check", "vendor/ReleaseKit/bin/assemble"], in: app))
        XCTAssertEqual(lint.status, 0, RawText.decode(lint.out))
        for file in ["pinned.sh", "handed-install.sh", "handed-pinned.sh"] { unlink("\(app)/\(file)") }
        // A half that holds the word its text would end at is still whole.
        let odd = RawText.decode(Assembly.installer(tag: "v0.0.0", fetch: "gh", pin: nil, ended: [], half: Bytes("RELEASEKIT_INSTALL_SH\n".utf8), core: []))
        XCTAssertTrue(odd.contains("9<<'RELEASEKIT_INSTALL_SH_'\n") && odd.hasSuffix("\nRELEASEKIT_INSTALL_SH\nRELEASEKIT_INSTALL_SH_\n}\n"), odd)
        finds()
        XCTAssertEqual(out, ["vendor-check: git can't list this app's files, so its build lines weren't looked at",
                             "vendor-check: vendor/ReleaseKit is ReleaseKit v0.0.0's, and install.sh is its assembly"])
    }

    func testTheSettingsAndThePaths() throws {
        func settings() -> String { XCTAssertEqual(run("settings"), 0); return out.joined(separator: " ") }
        XCTAssertEqual(settings(), "installer=assembled wrapped=true hardened_runtime=bundles fetch=gh local_sign=op git_hooks=kit main_commits=refused")
        unlink("\(app)/releasekit.conf")
        XCTAssertEqual(settings(), "installer=assembled wrapped=true hardened_runtime=none fetch=gh local_sign=op git_hooks=kit main_commits=refused")
        try write("\(app)/releasekit.conf", "fetch=carrier")
        XCTAssertEqual(run("settings"), 2)
        XCTAssertEqual(VendorCheck.command(["nothing", app], kit.world()), 2)
        XCTAssertEqual(VendorCheck.command(["check"], kit.world()), 2)
        try fresh()
        XCTAssertEqual(run("check"), 2)
        XCTAssertEqual(err, ["vendor-check: no vendor/ReleaseKit in \(app)"])
    }

    // MARK: - What bin/check finds

    func testWhatOfACopyIsntItsReleases() {
        var copy = VendoredCopy()
        (copy.tag, copy.commit) = ("v1.2.3", "0123456789abcdef")
        copy.listed = [("a", "one"), ("b", "two"), ("c", "three"), ("d", "four")]
        copy.sums = ["one": "a", "two": "other", "four": ""]
        copy.files = ["four", "more/five", "one", "two"]
        XCTAssertEqual(copy.faults, [
            "vendor/ReleaseKit/two differs from ReleaseKit v1.2.3's", "vendor/ReleaseKit/three is missing", "vendor/ReleaseKit/four differs from ReleaseKit v1.2.3's",
            "vendor/ReleaseKit/more/five is not ReleaseKit v1.2.3's",
        ])
        func another(_ copy: VendoredCopy) -> String { copy.faults.last!.components(separatedBy: ", though ").last! }
        (copy.listed, copy.files, copy.missing) = ([], [], ["test/forwarder"])
        XCTAssertEqual(copy.faults, ["vendor/ReleaseKit/test/forwarder is missing, though ReleaseKit v1.2.3 vendors it: this copy was vendored from a checkout at another tag; vendor again from a checkout at v1.2.3"])
        copy.tag = "main"
        XCTAssertEqual(another(copy), "ReleaseKit main at 0123456789ab vendors it: this copy was vendored from a checkout at another commit; vendor again from a checkout at main's 0123456789ab")
        copy.tag = ""
        XCTAssertEqual(another(copy), "ReleaseKit ? vendors it: this copy was vendored from a checkout at another tag; vendor again from a checkout at the tag")
        XCTAssertEqual(VendoredCopy.lines(Bytes("ab  a file\ncd  two\n".utf8)).map { "\($0.sum)|\($0.file)" }, ["ab|a file", "cd|two"])
    }

    func testWhatIsntItsReleasesOnDisk() throws {
        let sign = text("vendor/ReleaseKit/scripts/sign.sh")
        try edit("vendor/ReleaseKit/scripts/sign.sh") { $0 + "# edited\n" }
        unlink("\(copy)/Lint/Canary/task-var.swift")
        try write("\(copy)/scripts/extra.sh", "one")
        finds("vendor/ReleaseKit/Lint/Canary/task-var.swift is missing", "vendor/ReleaseKit/scripts/sign.sh differs from ReleaseKit v0.0.0's", "vendor/ReleaseKit/scripts/extra.sh is not ReleaseKit v0.0.0's")
        try write("\(copy)/scripts/sign.sh", bytes: RawText.encode(sign))
        unlink("\(copy)/scripts/extra.sh")
        XCTAssertNil(vendor())
        // Nor is anything but a plain file one of its files.
        try FileManager.default.moveItem(atPath: "\(copy)/scripts/sign.sh", toPath: "\(app)/sign.sh")
        symlink("../../../sign.sh", "\(copy)/scripts/sign.sh")
        symlink("../../../sign.sh", "\(copy)/scripts/extra.sh")
        finds("vendor/ReleaseKit/scripts/sign.sh differs from ReleaseKit v0.0.0's", "vendor/ReleaseKit/scripts/extra.sh is not ReleaseKit v0.0.0's")
        XCTAssertNil(vendor())
        // A copy another release's bin/vendor wrote, its sums written for what it took.
        unlink("\(copy)/test/forwarder")
        try edit("vendor/ReleaseKit/SHA256SUMS") { $0.components(separatedBy: "\n").filter { !$0.hasSuffix("  test/forwarder") }.joined(separator: "\n") }
        finds("vendor/ReleaseKit/test/forwarder is missing, though ReleaseKit v0.0.0 vendors it: this copy was vendored from a checkout at another tag; vendor again from a checkout at v0.0.0")
        unlink("\(copy)/SHA256SUMS")
        finds("vendor/ReleaseKit/SHA256SUMS is missing; vendor again")
    }

    func testAnInstallerThatIsntItsAssembly() throws {
        let differs = "install.sh differs from its assembly of install.app.sh and install-core.sh: edit install.app.sh, then run vendor/ReleaseKit/bin/assemble"
        let was = text("install.sh"), conf = text("releasekit.conf")
        try edit("install.sh") { $0 + "# edited\n" }
        finds(differs)
        try write("\(app)/install.sh", bytes: RawText.encode(was))
        try edit("install.app.sh") { $0 + "# a new line\n" }
        finds(differs)
        XCTAssertEqual(run("assemble"), 0)
        XCTAssertEqual(out, ["vendor-check: wrote scripts/check-disclosure.sh", "vendor-check: wrote install.sh"])
        XCTAssertTrue(text("install.sh").contains("\n# a new line\n"))
        finds()
        try write("\(app)/releasekit.conf", conf + "fetch=curl")
        finds(differs)
        XCTAssertEqual(run("assemble"), 0)
        XCTAssertTrue(text("install.sh").contains("\nrki_fetch=curl   # releasekit.conf's fetch\n"))
        finds()
        try write("\(app)/releasekit.conf", "installer=own")
        finds("vendor/ReleaseKit was vendored for installer=assembled, but releasekit.conf says installer=own: vendor again")
        XCTAssertEqual(run("assemble"), 0)
        XCTAssertEqual(out, ["vendor-check: wrote scripts/check-disclosure.sh"])
        unlink("\(app)/scripts/check-disclosure.app.sh")
        XCTAssertEqual(run("assemble"), 1)
        XCTAssertEqual(err, ["vendor-check: releasekit.conf says installer=own: the app keeps its own install.sh, and nothing assembles it"])
        try write("\(app)/releasekit.conf", conf)
        unlink("\(app)/install.app.sh")
        finds("install.app.sh is missing: an assembled install.sh is made from it")
        XCTAssertEqual(run("assemble"), 1)
        XCTAssertEqual(err, ["vendor-check: \(app) has no install.app.sh"])
    }

    func testTheCheckForPrivateDetails() throws {
        XCTAssertEqual(run("disclosure"), 0)
        XCTAssertEqual(out + err, [])
        try edit("scripts/check-disclosure.app.sh") { $0 + "# a new line\n" }
        XCTAssertEqual(run("disclosure"), 1)
        finds("scripts/check-disclosure.sh differs from its assembly of check-disclosure.app.sh and disclosure-core.sh: edit check-disclosure.app.sh, then run vendor/ReleaseKit/bin/assemble")
        XCTAssertEqual(run("assemble"), 0)
        XCTAssertEqual(run("disclosure"), 0)
        // Sources that can't be summed name no program.
        let program = text("vendor/ReleaseKit/scripts/program-build")
        unlink("\(copy)/scripts/program-build")
        XCTAssertEqual(run("assemble"), 1)
        XCTAssertEqual(err, ["vendor-check: the sources of ReleaseKit's program couldn't be read in vendor/ReleaseKit: vendor again"])
        XCTAssertEqual(run("disclosure"), 1)
        try write("\(copy)/scripts/program-build", bytes: RawText.encode(program))
        XCTAssertEqual(run("disclosure"), 0)
    }

    // MARK: - The pin

    private func certificate(_ path: String) throws -> String {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let made = try XCTUnwrap(Programs.run("/usr/bin/openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "/dev/null", "-out", path, "-outform", "DER", "-days", "1", "-subj", "/CN=Sample Tool Release Signing"]))
        XCTAssertEqual(made.status, 0, RawText.decode(made.said))
        return Checksum.sha1(try Files.read(path))
    }

    func testThePinWrittenIn() throws {
        let half = text("install.app.sh"), der = "\(app)/certificates/release.der"
        let sha1 = try certificate(der), other = try certificate("\(app)/../other.der")
        let differs = "install.sh differs from its assembly of install.app.sh and install-core.sh: edit install.app.sh, then run vendor/ReleaseKit/bin/assemble"
        func pins(_ held: String, _ is: String) -> String { "install.sh pins certificate SHA-1 \(held), but install.app.sh's RK_CERTIFICATE, certificates/release.der, is \(`is`): run vendor/ReleaseKit/bin/assemble" }
        try write("\(app)/install.app.sh", half + "RK_CERTIFICATE=certificates/release.der")
        XCTAssertEqual(run("assemble"), 0)
        let line = "RK_RELEASE_SHA1=\(sha1)   # the SHA-1 of install.app.sh's RK_CERTIFICATE, certificates/release.der"
        XCTAssertEqual(text("install.sh").components(separatedBy: "\n")[12], line)
        finds()
        let pinned = text("install.sh")

        // Another certificate in its place, a pin edited by hand, and none.
        let was = try Files.read(der)
        try write(der, bytes: try Files.read("\(app)/../other.der"))
        finds(pins(sha1, other), differs)
        try write(der, bytes: was)
        let zeros = String(repeating: "0", count: 40)
        try write("\(app)/install.sh", bytes: RawText.encode(pinned.replacingOccurrences(of: sha1, with: zeros)))
        finds(pins(zeros, sha1), differs)
        let pinless = pinned.replacingOccurrences(of: "\(line)\n", with: "")
        try write("\(app)/install.sh", bytes: RawText.encode(pinless))
        finds(pins("none", sha1), differs)

        // The installers themselves: one that names a certificate and holds no pin installs nothing, and one that
        // holds its pin never reads a certificate planted where it runs.
        func installs(_ words: String...) throws -> Outcome {
            let elsewhere = "\(app)/../elsewhere", home = "\(app)/../install-home"
            try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
            try write("\(elsewhere)/certificates/release.der", bytes: try Files.read("\(app)/../other.der"))
            let ended = try XCTUnwrap(Programs.run("/bin/bash", ["\(app)/install.sh"] + words, environment: ["HOME": home, "PATH": "/usr/bin:/bin", "TMPDIR": try scratch(), "RK_SANDBOX": "1"], in: elsewhere))
            return Outcome(status: ended.status, out: RawText.decode(ended.out), err: RawText.decode(ended.said))
        }
        let refused = try installs("--no-register")
        XCTAssertTrue(refused.status == 1 && refused.err.contains("this installer names a pinned certificate but holds no pin; nothing was installed."), refused.err)
        try write("\(app)/install.sh", bytes: RawText.encode(pinned))
        let stage = "\(app)/../stage"
        try write("\(stage)/sample-tool/bin/sample-tool", bytes: try Files.read("/bin/echo"))
        chmod("\(stage)/sample-tool/bin/sample-tool", 0o755)
        XCTAssertEqual(Programs.run("/usr/bin/codesign", ["--force", "--sign", "-", "\(stage)/sample-tool/bin/sample-tool"])?.status, 0)
        try write("\(stage)/sample-tool/manifest.json", "{\n  \"version\": \"0.0.1\",\n  \"commit\": \"0123456789ab\",\n  \"dirty\": false\n}")
        XCTAssertEqual(Programs.run("/usr/bin/tar", ["--no-xattrs", "-czf", "\(stage)/archive.tar.gz", "-C", stage, "sample-tool"])?.status, 0)
        let planted = try installs("--from", "\(stage)/archive.tar.gz", "--no-register")
        XCTAssertTrue(planted.status == 1 && planted.err.contains("not the pinned \(sha1)"), planted.err)

        // A pin that can't be told is no answer, in bin/assemble and bin/check alike, over an installer that holds
        // none: the one a lost reading would write, and would pass.
        try write("\(app)/install.sh", bytes: RawText.encode(pinless))
        try write("\(app)/certificates/text.der", "not a certificate")
        let unread = "install.app.sh couldn't be read whole, so whether it pins a certificate isn't known. A syntax error in it, or an exit at its top level, ends the reading early."
        for (more, says) in [
            ("RK_CERTIFICATE=certificates/release.der\nRK_RELEASE_SHA1=\(sha1)", "install.app.sh sets both RK_CERTIFICATE and RK_RELEASE_SHA1: keep RK_CERTIFICATE alone, and bin/assemble writes its SHA-1."),
            ("RK_CERTIFICATE=certificates/release.der\nexit 0", unread), ("if true; then\ndone\nRK_CERTIFICATE=certificates/release.der", unread),
            ("RK_CERTIFICATE=/etc/release.der", "install.app.sh's RK_CERTIFICATE is /etc/release.der: it takes a path under the app's root."),
            ("RK_CERTIFICATE=../release.der", "install.app.sh's RK_CERTIFICATE is ../release.der: it takes a path under the app's root."),
            ("RK_CERTIFICATE=certificates/nothing.der", "install.app.sh's RK_CERTIFICATE names certificates/nothing.der, which isn't there."),
            ("RK_CERTIFICATE=certificates/text.der", "certificates/text.der isn't a DER certificate."),
        ] {
            try write("\(app)/install.app.sh", half + more)
            finds(says)
            XCTAssertEqual(run("assemble"), 1, more)
            XCTAssertEqual(err, ["vendor-check: \(says)"])
            XCTAssertEqual(text("install.sh"), pinless)
        }
        // Nor is one lost where there are too few files left to read with, however few: the program says so, or can't start.
        try write("\(app)/install.app.sh", half + "RK_CERTIFICATE=certificates/release.der")
        var passed = 0
        for most in 3...40 {
            func asked(_ mode: String) throws -> Answer {
                try XCTUnwrap(Programs.run("/bin/bash", ["-c", "ulimit -n \(most); exec \"$@\"", "_", KitTestCase.built, "vendor-check", mode, app], environment: kit.environment.merging(["TMPDIR": "\(app)/.."]) { $1 }))
            }
            XCTAssertNotEqual(try asked("copy").status, 0, "\(most)")
            let wrote = try asked("assemble").status == 0
            XCTAssertEqual(text("install.sh"), wrote ? pinned : pinless, "\(most)")
            if wrote { passed += 1 }
            try write("\(app)/install.sh", bytes: RawText.encode(pinless))
        }
        XCTAssertTrue((1..<38).contains(passed), "\(passed) passed, where some have enough and some don't")
        chmod("\(app)/install.app.sh", 0)
        finds(unread)
        XCTAssertEqual(run("assemble"), 1)
        XCTAssertEqual(text("install.sh"), pinless)
    }

    /// An app with a pin that released before archives listed their files is told to name those, by its own tags alone.
    func testTheArchivesFromBeforeTheList() throws {
        let half = text("install.app.sh"), repo = try Repo(app, home: "\(app)/../home")
        func assembled(_ more: String) throws {
            try write("\(app)/install.app.sh", half + more)
            XCTAssertEqual(run("assemble"), 0, "\(err)")
        }
        func released(_ tag: String, without: String...) throws {
            try repo.git("add", "-A")
            for path in without { try repo.git("rm", "-rqf", "--cached", path) }
            try repo.git("commit", "-q", "--allow-empty", "-m", tag)
            try repo.git("tag", tag)
        }
        func untag(_ tags: String...) throws { for tag in tags { try repo.git("tag", "-d", tag) } }
        let list = "vendor/ReleaseKit/Sources/ReleaseTools/Artifacts/FileList.swift", pin = "RK_RELEASE_SHA1=\(String(repeating: "A", count: 40))\n"
        func forgotten(_ tag: String) -> String {
            "install.app.sh pins a certificate and sets no RK_EARLIER_ARCHIVES, though \(tag) was released before an archive listed its files: name the SHA-256 of each such archive install.sh is still to install, the latest among them (README.md, \"The installer\"), then run vendor/ReleaseKit/bin/assemble"
        }
        // One that never released, or only with the list, though its repository held tags before it, or of other forms.
        try assembled(pin)
        try released("v0.0.9", without: "install.sh", "vendor")
        try released("v0.0.10-beta", without: list)
        finds()
        try released("v1.0.0")
        finds()
        // One that released before it, and since.
        try untag("v1.0.0")
        try released("v0.1.0", without: "vendor")
        try released("v0.2.0", without: list)
        try released("v0.10.0")
        finds(forgotten("v0.1.0"))
        XCTAssertEqual(run("copy"), 0, "only the app's own check says so")
        try assembled(pin + "RK_EARLIER_ARCHIVES=\"\n  \(Checksum.sha256([]))\n\"\n")
        finds()
        // One with no pin, and a checkout with no tags.
        try assembled("")
        finds()
        try assembled(pin)
        finds(forgotten("v0.1.0"))
        try untag("v0.0.9", "v0.0.10-beta", "v0.1.0", "v0.2.0", "v0.10.0")
        finds()
    }

    /// An app for Apple silicon alone, which is what one that names no architecture is: on an Intel machine its
    /// installer stops before it asks for the release, and leaves nothing.
    func testAnInstallerOnAnIntelMachine() throws {
        let tools = "\(app)/../tools", home = "\(app)/../install-home", half = text("install.app.sh")
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        try write("\(tools)/uname", "#!/bin/bash", "[ \"$*\" = -m ] && echo \"$MACHINE\" || exec /usr/bin/uname \"$@\"")
        try write("\(tools)/gh", "#!/bin/bash", "echo asked >>\"${0%/*}/asked\"", "exit 1")
        for name in ["uname", "gh"] { chmod("\(tools)/\(name)", 0o755) }
        func installs(on machine: String) throws -> (status: Int32, said: String, asked: Bool) {
            unlink("\(tools)/asked")
            let ended = try XCTUnwrap(Programs.run("/bin/bash", ["\(app)/install.sh", "--no-register"], environment: ["MACHINE": machine, "HOME": home, "PATH": "\(tools):/usr/bin:/bin", "TMPDIR": try scratch(), "RK_SANDBOX": "1"]))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: home), [])
            return (ended.status, RawText.decode(ended.out + ended.said), Files.isThere("\(tools)/asked"))
        }
        XCTAssertFalse(half.contains("RK_ARCHS"))
        for more in ["", "RK_ARCHS=arm64"] {
            try write("\(app)/install.app.sh", half + more)
            XCTAssertEqual(run("assemble"), 0)
            let refused = try installs(on: "x86_64")
            XCTAssertTrue(refused == (1, "install.sh: sample-tool releases are built for Apple Silicon (arm64) only.\n", false), "\(refused)")
            XCTAssertTrue(try installs(on: "arm64").asked)
        }
        try write("\(app)/install.app.sh", half + "RK_ARCHS=\"arm64 x86_64\"")
        XCTAssertEqual(run("assemble"), 0)
        XCTAssertTrue(try installs(on: "x86_64").asked)
    }

    // MARK: - The git hooks

    func testTheGitHooks() throws {
        let push = text(".githooks/pre-push")
        XCTAssertEqual(push, """
            #!/usr/bin/env bash
            # shellcheck disable=SC1090,SC1091
            h=vendor/ReleaseKit/scripts/git-hook; [ -x "$h" ] || h="$(git rev-parse --show-toplevel)/$h"; . "$h" pre-push "$@"

            """)
        try edit(".githooks/pre-push") { $0 + "exit 0\n" }
        unlink("\(app)/.githooks/commit-msg")
        chmod("\(app)/.githooks/pre-commit", 0o644)
        try write("\(app)/.githooks/prepare-commit-msg", "#!/bin/sh")
        finds(".githooks/pre-commit can't be run, so git passes it over: chmod +x .githooks/pre-commit",
              ".githooks/commit-msg is missing: vendor again, or set git_hooks=none in releasekit.conf",
              ".githooks/pre-push differs from ReleaseKit v0.0.0's: vendor again; the app's own rules go in scripts/git-hook.app.sh",
              ".githooks/prepare-commit-msg isn't one of ReleaseKit's hooks: remove it; the app's own rules go in scripts/git-hook.app.sh")

        // Vendored over: an app's own is written over, a link isn't written through, and a file of another name stays
        // and is named.
        try write("\(app)/linked", "a file of the app's")
        unlink("\(app)/.githooks/pre-push")
        symlink("../linked", "\(app)/.githooks/pre-push")
        XCTAssertNil(vendor())
        XCTAssertEqual(err, ["bin/vendor: .githooks/prepare-commit-msg isn't one of ReleaseKit's hooks: vendor/ReleaseKit/bin/check fails until it is gone."])
        XCTAssertEqual(text("linked"), "a file of the app's\n")
        XCTAssertEqual(Files.kind("\(app)/.githooks/pre-push"), .file)
        unlink("\(app)/.githooks/prepare-commit-msg")
        finds()

        // git_hooks=none takes the kit's away, and leaves one the app wrote.
        try edit("releasekit.conf") { $0 + "git_hooks=none\n" }
        try write("\(app)/.githooks/pre-commit", "#!/bin/sh")
        XCTAssertNil(vendor())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "\(app)/.githooks"), ["pre-commit"])
        finds()
        try fresh("git_hooks=none")
        XCTAssertNil(vendor())
        XCTAssertFalse(isThere(".githooks"))
        finds()
    }

    // MARK: - An app's own build lines, and its own installer

    func testAnAppsOwnBuildLines() throws {
        let repo = try Repo(app, home: "\(app)/../home")
        try repo.git("add", "-A")
        finds()
        XCTAssertEqual(out, ["vendor-check: vendor/ReleaseKit is ReleaseKit v0.0.0's, and install.sh is its assembly"])
        try repo.put("tools/Makefile", "build:", "\tswift build")
        try repo.git("add", "-A")
        XCTAssertEqual(run("check"), 1)
        XCTAssertTrue(err.first?.hasPrefix("vendor-check: tools/Makefile:2: swift build starts with no clean-env in front") == true, "\(err)")
        XCTAssertEqual(run("copy"), 0)
        XCTAssertNil(vendor())
        XCTAssertTrue(err.first?.hasPrefix("bin/vendor: tools/Makefile:2: swift build starts") == true && err.last == "bin/vendor: vendor/ReleaseKit/bin/check fails until each line above is fixed.", "\(err)")
        try repo.put("tools/Makefile", "build:", "# RK_NO_CLEAN_ENV: a stand-in", "\tswift build")
        XCTAssertNil(vendor())
        XCTAssertEqual(err, [])
    }

    func testAnAppThatKeepsItsOwnInstaller() throws {
        try fresh("installer=own")
        unlink("\(app)/install.app.sh")
        try write("\(app)/install.sh", "# the app's own")
        XCTAssertNil(vendor())
        XCTAssertTrue(isThere("vendor/ReleaseKit/bin/assemble"))
        XCTAssertEqual(out.last, "bin/vendor: vendored ReleaseKit v0.0.0 into \(copy) (installer=own)")
        unlink("\(app)/scripts/check-disclosure.app.sh")
        XCTAssertNil(vendor())
        XCTAssertFalse(isThere("vendor/ReleaseKit/bin/assemble") || isThere("vendor/ReleaseKit/scripts/install-core.sh"))
        XCTAssertEqual(text("install.sh"), "# the app's own\n")
        try edit("install.sh") { $0 + "# the app changes it\n" }
        finds()
        XCTAssertEqual(out.last, "vendor-check: vendor/ReleaseKit is ReleaseKit v0.0.0's; install.sh is the app's own")
    }
}
