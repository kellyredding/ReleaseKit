/// How a package is signed: which identity, settled before anything is built, and the signing itself (Signing).
struct PackageSigning {
    let half: AppHalf
    /// The kit's scripts, and the app's root.
    let scripts: String, root: String
    let world: World

    struct Settled: Equatable {
        /// op, with the release identity, or adhoc.
        var mode: String
        /// The release certificate's SHA-1, for one signed with it.
        var pin: String?
    }

    /// How this package is signed: refused now, before minutes of building, where it couldn't be.
    ///
    /// Local builds sign with the release identity whenever op is installed, and fail rather than fall back: an
    /// ad hoc build makes macOS announce a launch agent that runs it as new, which is easy to miss in the output,
    /// and an app whose installer holds the archive to its pin refuses one anyway.
    func settle(words: PackageWords, localSign: String, pinned: Bool) throws -> Settled {
        var mode = words.sign ?? "op"
        func read() throws -> SigningSettings { try SigningSettings.read(half, root: root, who: "bin/package", home: world.environment["HOME"]) }
        // Without op, local_sign=auto still signs through a key source that could take this signing now: one only
        // loaded may still need op, and auto never fails for it.
        if words.sign == nil, words.isLocal, localSign != "op", try !hasOp() {
            let name = try read()["RK_SIGNING_NAME"]
            try SigningKey.load(half, scripts: scripts)
            if try half.run("rk_key_source_can_take", [name], .answer) != 0 { mode = "adhoc" }
        }
        let without = "bin/package --local --sign adhoc\(pinned ? " (a pinned install.sh refuses it; make install-test passes it)" : "")"
        guard mode == "op" else {
            guard words.isLocal else { throw Stop("a release must be signed with the release identity (--sign op).") }
            return Settled(mode: mode)
        }
        // An installed key source is loaded now, so a line about it comes before the build, and the refusal below
        // sees what it loaded; signing then finds it loaded. Whether there is one is no failure.
        let settings = try read()
        try SigningKey.load(half, scripts: scripts)
        _ = try half.run("rk_key_source_load", [], .answer)
        if half.ended { throw Stop("the key source ended partway; nothing was packaged or signed.") }
        if words.isLocal, localSign == "op", try !hasOp(), try !half.defines("rk_key_source") {
            throw Stop("local_sign=op signs a local build with the release identity, and the 1Password CLI (op) is not installed.\nTo build without it: \(without)")
        }
        // Each names what it lacks, so both are asked.
        var pin: String?, lacks = false
        for ask in [{ _ = try settings.place(half, who: "bin/package") }, { pin = try settings.pin(folder: root) }] {
            do { try ask() } catch let stop as Stop {
                Package.complain("bin/package: \(stop.words)")
                lacks = true
            }
        }
        guard !lacks, let pin else {
            if words.isLocal { Package.complain("To build without them: \(without)") }
            throw Stop("", status: 2)
        }
        // For the app's own hooks.
        try half.set("RK_RELEASE_SHA1", pin)
        return Settled(mode: mode, pin: pin)
    }
    private func hasOp() throws -> Bool { try half.run("command", ["-v", "op"], .answer, output: .nothing) == 0 }

    /// Signs each of ARTIFACTS as SETTLED, and then the list of the archive's other files in FOLDER, which MAKE
    /// writes once they are signed: one signing, and one approval. WHAT tells whoever approves it what is being
    /// signed. The signing's own status passes through unchanged, a key source's codes too, and so does what MAKE
    /// throws.
    func sign(_ artifacts: [String], listIn folder: String, _ settled: Settled, what: String, make: @escaping () throws -> Void) throws {
        try half.set("RK_SIGNING_WHAT", what)
        var unmade: Error?
        let list = Signing.List(path: "\(folder)/\(FileList.name)", signature: "\(folder)/\(FileList.signature)") {
            do { try make() } catch { unmade = error; throw Stop("") }
        }
        let status = try Signing(half, scripts: scripts, world: world).run([settled.mode] + artifacts, pin: settled.pin, list: list)
        if let unmade { throw unmade }
        if status != 0 { throw Stop("signing failed", status: status) }
    }
}
