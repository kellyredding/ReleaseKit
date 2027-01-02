/// The one place a package asks for its signing. Signing is still shell, scripts/sign.sh and
/// scripts/signing-env.sh, which the app's own shell loads, with the key source that may be one of its hooks:
/// each thing asked here is one of the rkp_sign_ functions of scripts/package-core.sh.
struct PackageSigning {
    let half: AppHalf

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
        func mayAsk() throws { if try half.run("rkp_sign_env", [], .answer) != 0 { throw Stop("", status: 2) } }
        // Without op, local_sign=auto still signs through a key source that could take this signing now: one only
        // loaded may still need op, and auto never fails for it.
        if words.sign == nil, words.local, localSign != "op", try !hasOp() {
            try mayAsk()
            if try half.run("rkp_sign_can_take", [], .answer) != 0 { mode = "adhoc" }
        }
        // An installed key source is loaded now, so a line about it comes before the build, and the refusal below
        // sees what it loaded; signing then finds it loaded.
        if mode == "op" {
            try mayAsk()
            if try half.run("rkp_sign_load", [], .answer) != 0 { throw Stop("the key source ended partway; nothing was packaged or signed.") }
        }
        let without = "bin/package --local --sign adhoc\(pinned ? " (a pinned install.sh refuses it; make install-test passes it)" : "")"
        if words.local, localSign == "op", mode == "op", try !hasOp(), try !half.defines("rk_key_source") {
            throw Stop("local_sign=op signs a local build with the release identity, and the 1Password CLI (op) is not installed.\nTo build without it: \(without)")
        }
        guard words.local || mode == "op" else { throw Stop("a release must be signed with the release identity (--sign op).") }
        guard mode == "op" else { return Settled(mode: mode) }
        // Each names what it lacks, so both are asked.
        let ready = try ["rkp_sign_settings", "rkp_sign_pin"].map { try half.run($0, [], .aside) == 0 }
        guard ready == [true, true] else {
            if words.local { Package.complain("To build without them: \(without)") }
            throw Stop("", status: 2)
        }
        // Again in the shell itself, now that it passes, for the pin the manifest records.
        guard try half.run("rkp_sign_pin", [], .answer) == 0, let pin = try half.value("RK_RELEASE_SHA1"), !pin.isEmpty else {
            throw Stop("the release certificate's pin couldn't be read; nothing was packaged or signed.")
        }
        return Settled(mode: mode, pin: pin)
    }
    private func hasOp() throws -> Bool { try half.run("rkp_has", ["op"], .answer) == 0 }

    /// Signs each of ARTIFACTS. WHAT tells whoever approves it what is being signed. The signing's own status
    /// passes through unchanged, a key source's codes too.
    func sign(_ artifacts: [String], mode: String, what: String) throws {
        try half.set("RK_SIGNING_WHAT", what)
        // Its output isn't logged: op talks to the 1Password app on the person's behalf, and may ask them.
        let status = try half.run("rkp_sign", [mode] + artifacts, .aside)
        if status != 0 { throw Stop("signing failed", status: status) }
    }
}
