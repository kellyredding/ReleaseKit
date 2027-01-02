import Foundation

/// An app's vendored copy of ReleaseKit, in APP/vendor/ReleaseKit, its install.sh, its check for private details and
/// its git hooks: `releasekit vendor-check MODE APP`, started by scripts/vendor-check.sh.
struct VendorCheck {
    let app: String
    let world: World
    let say: (String) -> Void, complain: (String) -> Void
    private let choices: Choices

    private var vendor: String { "\(app)/vendor/ReleaseKit" }
    private var isAssembled: Bool { choices[.installer] == "assembled" }
    private static let disclosure = "scripts/check-disclosure"
    static let usage = "usage: vendor-check.sh check|copy|assemble|hooks|disclosure|settings APP, or paths"

    /// Refuses a releasekit.conf it doesn't know.
    init(app: String, world: World, say: @escaping (String) -> Void, complain: @escaping (String) -> Void) throws {
        (self.app, self.world, self.say, self.complain) = (app, world, say, complain)
        do { choices = try Choices(at: app) } catch let refusal as Refusal { throw Stop("vendor-check: \(refusal.words)", status: 2) }
        let faults = choices.faults(who: "vendor-check")
        if !faults.isEmpty { throw Stop(faults.joined(separator: "\n"), status: 2) }
    }

    static func command(_ words: [String], _ world: World) -> Int32 {
        func say(_ text: String) { Command.write("\(text)\n", to: 1) }
        func complain(_ text: String) { Command.write("\(text)\n", to: 2) }
        if words == ["paths"] { say(VendoredPaths.all.joined(separator: "\n")); return 0 }
        guard words.count == 2 else { complain(usage); return 2 }
        do { return try VendorCheck(app: words[1], world: world, say: say, complain: complain).run(words[0]) } catch {
            complain((error as? Stop)?.words ?? "vendor-check: \((error as? Refusal)?.words ?? "it ended partway, so this is a failure")")
            return (error as? Stop)?.status ?? 1
        }
    }

    func run(_ mode: String) throws -> Int32 {
        if mode == "settings" {
            Choices.Key.allCases.forEach { say("\($0.rawValue)=\(choices[$0])") }
            return 0
        }
        guard Files.isFolder(vendor) else { throw Stop("vendor-check: no vendor/ReleaseKit in \(app)", status: 2) }
        switch mode {
        case "check": return try check(whole: true)
        case "copy": return try check(whole: false)
        case "assemble": try assemble()
        case "hooks": try writeHooks().forEach(say)
        case "disclosure": return isDisclosureAssembled() ? 0 : 1
        default: throw Stop(Self.usage, status: 2)
        }
        return 0
    }

    // MARK: - Assembling

    private func read(_ path: String) throws -> Bytes {
        guard let bytes = try? Files.read(path) else { throw Stop("vendor-check: \(path) couldn't be read") }
        return bytes
    }
    private var tag: String { VendoredCopy.version(at: vendor).tag }

    private func pin() throws -> Assembly.Pin? {
        let pin = try Pin(at: app, home: world.environment["HOME"])
        return pin.certificate.flatMap { certificate in pin.sha1.map { Assembly.Pin(certificate: certificate, sha1: $0) } }
    }
    private func installer(_ pin: Assembly.Pin?) throws -> Bytes {
        Assembly.installer(tag: tag, fetch: choices[.fetch], pin: pin, ended: try read("\(vendor)/scripts/ended.sh"), half: try read("\(app)/install.app.sh"),
                           core: try read("\(vendor)/scripts/install-core.sh"))
    }
    /// The checksum of the program's sources is program.sh's own, which finds it by that.
    private func disclosure() throws -> Bytes {
        guard let key = world.said(["/bin/bash", "-c", #". "$1/scripts/program.sh" && rk_program_key "$1""#, "_", vendor]), key.utf8.count == 64 else {
            throw Stop("vendor-check: the sources of ReleaseKit's program couldn't be read in vendor/ReleaseKit: vendor again")
        }
        return Assembly.disclosure(tag: tag, key: key, half: try read("\(app)/\(Self.disclosure).app.sh"), program: try read("\(vendor)/scripts/program.sh"),
                                   core: try read("\(vendor)/scripts/disclosure-core.sh"))
    }
    private var hasDisclosureHalf: Bool { Files.isFile("\(app)/\(Self.disclosure).app.sh") }
    func isDisclosureAssembled() -> Bool {
        guard let want = try? disclosure(), let have = try? Files.read("\(app)/\(Self.disclosure).sh") else { return false }
        return want == have
    }

    private func assemble() throws {
        if hasDisclosureHalf {
            try Files.put("\(app)/\(Self.disclosure).sh", try disclosure(), mode: 0o755)
            say("vendor-check: wrote \(Self.disclosure).sh")
            if !isAssembled { return }
        }
        guard isAssembled else { throw Stop("vendor-check: releasekit.conf says installer=own: the app keeps its own install.sh, and nothing assembles it") }
        guard InstallerHalf.isThere(app) else { throw Stop("vendor-check: \(app) has no install.app.sh") }
        try Files.put("\(app)/install.sh", try installer(try pin()), mode: 0o755)
        say("vendor-check: wrote install.sh")
    }

    // MARK: - The git hooks

    private func hook(_ name: String) -> String { "\(app)/.githooks/\(name)" }

    /// Writes the kit's four, or, where the app takes none, takes away any that is still the kit's; each other file
    /// there is named.
    private func writeHooks() throws -> [String] {
        if choices[.git_hooks] == "none" {
            for name in Assembly.hooks where Files.isFile(hook(name)) && (try? Files.read(hook(name))) == Assembly.hook(name) { try Files.remove(hook(name)) }
            return []
        }
        try Files.makeFolder("\(app)/.githooks")
        // A link there goes by itself, and is never written through.
        for name in Assembly.hooks { try Files.put(hook(name), Assembly.hook(name), mode: 0o755) }
        return otherHooks()
    }
    private func otherHooks() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: "\(app)/.githooks")) ?? []).filter { !$0.hasPrefix(".") && !Assembly.hooks.contains($0) }.sorted()
    }

    /// A hook that is missing, or that git can't run, is passed over without a word.
    private func hookFaults(tag: String, others: Bool) -> [String] {
        guard choices[.git_hooks] == "kit" else { return [] }
        let faults = Assembly.hooks.compactMap { name -> String? in
            let shown = ".githooks/\(name)"
            guard Files.isFile(hook(name)) else { return "\(shown) is missing: vendor again, or set git_hooks=none in releasekit.conf" }
            guard (try? Files.read(hook(name))) == Assembly.hook(name) else { return "\(shown) differs from ReleaseKit \(tag)'s: vendor again; the app's own rules go in scripts/git-hook.app.sh" }
            return Files.isProgram(hook(name)) ? nil : "\(shown) can't be run, so git passes it over: chmod +x \(shown)"
        }
        return faults + (others ? otherHooks() : []).map { ".githooks/\($0) isn't one of ReleaseKit's hooks: remove it; the app's own rules go in scripts/git-hook.app.sh" }
    }

    // MARK: - Checking

    /// WHOLE looks at the app's own lines and files too; without it, it is bin/vendor's look at what it wrote.
    private func check(whole: Bool) throws -> Int32 {
        let read: VendoredCopy?
        do { read = try VendoredCopy(at: vendor) } catch let refusal as Refusal { throw Stop("vendor-check: \(refusal.words)") }
        guard let copy = read else { throw Stop("vendor-check: vendor/ReleaseKit/SHA256SUMS is missing; vendor again") }
        let name = copy.tag.isEmpty ? "?" : copy.tag
        var faults = copy.faults + installerFaults()
        if hasDisclosureHalf, !isDisclosureAssembled() {
            faults.append("\(Self.disclosure).sh differs from its assembly of check-disclosure.app.sh and disclosure-core.sh: edit check-disclosure.app.sh, then run vendor/ReleaseKit/bin/assemble")
        }
        faults += hookFaults(tag: name, others: whole)
        if whole {
            faults += earlierFaults()
            let lines = BuildLines.run([app], world)
            faults += lines.out.split(separator: "\n").map(String.init)
            switch lines.status {
            case 0, 1: break
            case 3: say("vendor-check: git can't list this app's files, so its build lines weren't looked at")
            default: faults.append("the app's build lines couldn't be read")
            }
        }
        guard faults.isEmpty else {
            faults.forEach { complain("vendor-check: \($0)") }
            return 1
        }
        say(isAssembled ? "vendor-check: vendor/ReleaseKit is ReleaseKit \(copy.tag)'s, and install.sh is its assembly"
            : "vendor-check: vendor/ReleaseKit is ReleaseKit \(copy.tag)'s; install.sh is the app's own")
        return 0
    }

    private func installerFaults() -> [String] {
        let vendoredAs = Files.isFile("\(vendor)/scripts/install-core.sh") ? "assembled" : "own"
        guard vendoredAs == choices[.installer] else {
            return ["vendor/ReleaseKit was vendored for installer=\(vendoredAs), but releasekit.conf says installer=\(choices[.installer]): vendor again"]
        }
        guard isAssembled else { return [] }
        guard InstallerHalf.isThere(app) else { return ["install.app.sh is missing: an assembled install.sh is made from it"] }
        do {
            let pin = try pin(), held = try? Files.read("\(app)/install.sh")
            guard try held != installer(pin) else { return [] }
            return Self.faults(installer: held ?? [], pin: pin)
        } catch {
            return [(error as? Refusal)?.words ?? (error as? Stop).map { $0.words.replacingOccurrences(of: "vendor-check: ", with: "") } ?? "install.sh couldn't be held to its assembly"]
        }
    }

    /// A pinned installer takes an archive with no list of its files only where RK_EARLIER_ARCHIVES names it, so an
    /// app that released any sets that. Its own tags say so, here: a checkout with none to read is told nothing.
    private func earlierFaults() -> [String] {
        let home = world.environment["HOME"]
        guard isAssembled, (try? Pin(at: app, home: home))?.sha1 != nil, let named = InstallerHalf.values(app, ["RK_EARLIER_ARCHIVES"], home: home),
              Names.words(named[0]).isEmpty, let tag = Self.releasedWithNoList(world.git(app, ["GIT_NO_LAZY_FETCH": "1"])) else { return [] }
        return ["install.app.sh pins a certificate and sets no RK_EARLIER_ARCHIVES, though \(tag) was released before an archive listed its files: name the SHA-256 of each such archive install.sh is still to install, the latest among them (README.md, \"The installer\"), then run vendor/ReleaseKit/bin/assemble"]
    }
    /// The first release GIT has a tag for, where its bin/package wrote no list. A tag with no install.sh is none of
    /// the app's. Its tree alone is read, as a clone may hold no more of it.
    static func releasedWithNoList(_ git: Git) -> String? {
        let installer = "install.sh", list = "vendor/ReleaseKit/Sources/ReleaseTools/Artifacts/FileList.swift"
        for tag in git.lines(["tag", "--list", "v*", "--sort=version:refname"]) ?? [] where Version.isPlain(String(tag.dropFirst())) {
            guard let held = git.lines(["ls-tree", "--name-only", "refs/tags/\(tag)", "--", installer, list]), held.contains(installer) else { continue }
            return held.contains(list) ? nil : tag
        }
        return nil
    }

    /// Of an install.sh that isn't its assembly: the pin is named first, when it is what differs.
    static func faults(installer: Bytes, pin: Assembly.Pin?) -> [String] {
        let held = Assembly.pin(in: installer)
        let differs = held == pin?.sha1 ? [] : [
            "install.sh pins certificate SHA-1 \(held ?? "none"), but install.app.sh's RK_CERTIFICATE, \(pin?.certificate ?? ""), is \(pin?.sha1 ?? "none"): run vendor/ReleaseKit/bin/assemble",
        ]
        return differs + ["install.sh differs from its assembly of install.app.sh and install-core.sh: edit install.app.sh, then run vendor/ReleaseKit/bin/assemble"]
    }
}
