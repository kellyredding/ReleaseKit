import Foundation

/// Signs an app's artifacts: `releasekit sign SCRIPTS op|adhoc ARTIFACT…`, asked by scripts/sign.sh, and by a
/// package itself.
///
/// op signs with the release identity, fetched into a throwaway keychain that is gone however the signing ends.
/// Wherever it came from, it must be the pinned one: that is held before anything is signed, and again of each
/// signature made. The login keychain is never used: a key there needs the user's login password, asked for in a
/// dialog mid-build. adhoc signs with no identity, and asks for none.
final class Signing {
    static let who = "sign.sh"

    /// One thing codesign is asked to sign.
    struct Step: Equatable {
        var path: String
        /// Nil for a bundle, which is signed as its own CFBundleIdentifier.
        var identifier: String?
        var runtime: Bool
        /// What it is given of RK_ENTITLEMENTS.
        var entitlements: String?
        /// For a plain file, the file its signature goes into.
        var detached: String?

        func words(identity: String, keychain: String?) -> [String] {
            ["codesign", "--force"] + (keychain.map { ["--keychain", $0] } ?? []) + (runtime ? ["--options", "runtime"] : [])
                + (entitlements.map { ["--entitlements", $0] } ?? []) + (identifier.map { ["--identifier", $0] } ?? [])
                + ["--sign", identity, "--timestamp=none"] + (detached.map { ["--detached", $0] } ?? []) + [path]
        }
    }

    /// A plain file signed last, in the same signing, into the file SIGNATURE. MAKE writes it once all else is
    /// signed, as it may hold what those came to.
    struct List {
        var path: String, signature: String
        var make: () throws -> Void
    }

    private let shell: AppShell, scripts: String
    private var world: World
    private let say: (String) -> Void, complain: (String) -> Void

    /// SAY writes to the script's own output, and COMPLAIN to its stderr.
    init(_ shell: AppShell, scripts: String, world: World, say: @escaping (String) -> Void = { Command.write($0, to: 1) },
         complain: @escaping (String) -> Void = { Command.write($0, to: 2) }) {
        (self.shell, self.scripts, self.world, self.say, self.complain) = (shell, scripts, world, say, complain)
    }

    static func command(_ words: [String], _ world: World) -> Int32 {
        AppHalf.command(who, world) { half in
            guard let scripts = words.first else { throw Refusal("it is asked by scripts/sign.sh alone") }
            return try Signing(half, scripts: scripts, world: world).run(Array(words.dropFirst()))
        }
    }

    /// PIN, where it is given, is the one this was to be signed with when its build began.
    func run(_ words: [String], pin: String? = nil, list: List? = nil) throws -> Int32 {
        do {
            guard let mode = words.first, ["op", "adhoc"].contains(mode), words.count > 1 else {
                complain("usage: sign.sh op|adhoc <artifact>...\n")
                return 2
            }
            let steps = try plan(Array(words.dropFirst()), list: list)
            let make = list?.make ?? {}
            if mode == "adhoc" { try sign(steps, make, identity: "-", keychain: nil) } else { try signWithIdentity(steps, make, held: pin) }
            return 0
        } catch let stop as Stop {
            if !stop.words.isEmpty { complain("\(Self.who): \(stop.words)\n") }
            return stop.status
        }
    }

    // MARK: - What there is to sign

    private var root: String?

    /// Every piece, in the order it is signed, all of it listed before a key is asked for.
    private func plan(_ paths: [String], list: List?) throws -> [Step] {
        for path in paths where !Artifact.isFile(path) && !Artifact.isBundle(path) { throw Stop("not a binary or a .app bundle: \(path)", status: 2) }
        let values = try shell.values(["RK_BINARY_ID_PREFIX", "RK_ENTITLEMENTS", "RK_ROOT", "PATH", "HOME", "TMPDIR"])
        // As the shell has them now: a key source's own folder may be on PATH.
        for name in ["PATH", "HOME", "TMPDIR"] { world.environment[name] = values[name] }
        world.program = { [world] words, folder in world.start(words, in: folder) }
        guard let prefix = values["RK_BINARY_ID_PREFIX"], !prefix.isEmpty else { throw Stop("RK_BINARY_ID_PREFIX is not set", status: 2) }
        let app = AppRoot(scripts: scripts), choices: Choices
        do {
            try app.held(told: values["RK_ROOT"])
            root = app.root(told: values["RK_ROOT"])
            choices = try Choices(at: root)
        } catch let refusal as Refusal { throw Stop(refusal.words, status: 2) }
        let faults = choices.faults(who: Self.who)
        guard faults.isEmpty else {
            complain(faults.map { "\($0)\n" }.joined())
            throw Stop("", status: 2)
        }
        let entitlements = try SignatureRules.entitlements(Names.words(values["RK_ENTITLEMENTS"]), root: root ?? world.folder)
        let rules = SignatureRules(how: .adhoc, hardenedRuntime: choices[.hardened_runtime], entitlements: entitlements, prefix: prefix, world: world)
        let steps = try Self.steps(paths, rules)
        // The only signature that carries them is one with the hardened runtime.
        let hardened = Set(steps.filter(\.runtime).map { $0.identifier ?? rules.identifier(of: $0.path) })
        if let other = Names.words(values["RK_ENTITLEMENTS"]).map({ String($0.prefix { $0 != "=" }) }).first(where: { !hardened.contains($0) }) {
            throw Stop("RK_ENTITLEMENTS gives entitlements to \(other), but nothing signed here is that, with the hardened runtime (hardened_runtime=\(choices[.hardened_runtime]))", status: 2)
        }
        return steps + (list.map { [Step(path: $0.path, identifier: rules.identifier(of: $0.path), runtime: false, detached: $0.signature)] } ?? [])
    }

    /// A bundle inside-out, each piece of its nested code before whatever holds it. One that can't all be listed
    /// is refused: a bundle signed without a piece of it still verifies, over the signature the piece came with.
    static func steps(_ paths: [String], _ rules: SignatureRules) throws -> [Step] {
        func step(_ path: String, bundle: Bool, identifier: String?) throws -> Step {
            let runtime = try rules.wantsRuntime(bundle: bundle)
            return Step(path: path, identifier: identifier, runtime: runtime, entitlements: runtime ? rules.entitlements[identifier ?? rules.identifier(of: path)] : nil)
        }
        return try paths.flatMap { path -> [Step] in
            let artifact = Artifact(path)
            guard artifact.isBundle else { return [try step(path, bundle: false, identifier: rules.identifier(of: path))] }
            guard let code = try? artifact.nestedCode() else { throw Stop("the code inside \(artifact.name) couldn't all be listed, so it wasn't signed") }
            return try code.map { try step($0, bundle: true, identifier: Artifact.kind($0) == S_IFDIR ? nil : rules.identifier(of: $0)) }
                + [step(path, bundle: true, identifier: nil)]
        }
    }

    /// MAKE writes the list, just before it is signed.
    private func sign(_ steps: [Step], _ make: () throws -> Void, identity: String, keychain: String?) throws {
        for step in steps {
            if step.detached != nil { try make() }
            let name = (step.path as NSString).lastPathComponent
            guard let answer = world.start(step.words(identity: identity, keychain: keychain)) else { throw Stop("codesign couldn't be started, so \(name) wasn't signed") }
            // The path in it may hold a line break.
            let replacing = ": replacing existing signature"
            let lines = RawText.decode(answer.out + answer.said).replacingOccurrences(of: "\(step.path)\(replacing)", with: replacing)
                .split(separator: "\n").filter { !$0.contains(replacing) }
            say(lines.map { "\($0)\n" }.joined())
            guard answer.status == 0 else { throw Stop(lines.isEmpty ? "codesign failed, so \(name) wasn't signed" : "", status: answer.status) }
        }
    }

    // MARK: - With the release identity

    private func signWithIdentity(_ steps: [Step], _ make: () throws -> Void, held: String?) throws {
        var settings = try SigningSettings.read(shell, root: root, who: Self.who, home: world.environment["HOME"])
        // A package's own, from when it began, which the certificate is held to again below.
        if let held, settings["RK_RELEASE_SHA1"] == held, !settings["RK_CERTIFICATE"].isEmpty { settings.values["RK_RELEASE_SHA1"] = nil }
        let pin = try settings.pin(folder: world.folder)
        if let held, held != pin { throw Stop("the app's certificate is \(pin) now, not \(held), which it was as the build began, so nothing was signed.") }
        let place = try settings.place(shell, who: Self.who)

        func nothing(_ why: String) -> Stop {
            complain("Nothing was signed: \(why)\n")
            return Stop("")
        }
        guard let found = (world.environment["PATH"] ?? "").split(separator: ":").map({ "\($0)/security" }).first(where: Files.isProgram) else { throw nothing("there's no security command on PATH.") }
        let security = SecurityTool(path: world.path(found), world: world)

        // A line that can't be written, to a closed terminal say, ends neither the signing nor its clean-up.
        let pipes = signal(SIGPIPE, SIG_IGN)
        defer { signal(SIGPIPE, pipes) }
        try SigningKey.load(shell, scripts: scripts)
        // Before the folder, as what is added first runs last.
        let key = try SigningKey(shell, name: settings["RK_SIGNING_NAME"], failing: "signing \(settings.label) failed at this machine")
        let work: String
        // Whole, whatever TMPDIR is: security takes any other path for one in the account's own folder of keychains.
        do { work = world.path(try Files.scratch("releasekit-sign", world.environment)) } catch { throw nothing("no folder could be made under TMPDIR.") }
        let name = "release-signing.keychain-db", keychain = "\(work)/\(name)"
        // The list may have it by its physical path: TMPDIR is under /var, a link.
        let own = [keychain, realpath(work, nil).map { real in defer { free(real) }; return "\(String(cString: real))/\(name)" } ?? keychain]

        var obtaining = false
        let cleanUp = Ending.shared.add { [self] in
            if obtaining { complain("To build without it: bin/package --local --sign adhoc\n") }
            restore(security, own)
            _ = security.run(["delete-keychain", keychain])
            SigningKey.remove(work, complain)
            key.giveBack()
        }
        defer {
            Ending.shared.complete(cleanUp)
            // Only now, so a key source that hangs can be stopped, and nothing it does keeps the keychain.
            key.settle()
        }
        func fail(_ outcome: String, _ why: String) -> Stop {
            key.outcome = ["failed", outcome]
            return nothing(why)
        }

        let password = NewPassword.hex(24)
        _ = try checkedList(security, fail)
        guard SecurityTool.line(["create-keychain", "-p", password, keychain]) != nil else {
            throw fail("the temporary folder's path can't be handed to security",
                       "the path of the folder for temporary files, TMPDIR, holds a line break or is too long, so macOS's security command can't be given it.")
        }
        obtaining = true
        let got = try key.obtain(.init(label: settings.label, what: settings["RK_SIGNING_WHAT"].isEmpty ? settings.label : settings["RK_SIGNING_WHAT"],
                                       place: place, field: "signing/p12", file: "\(work)/signing.p12"))
        obtaining = false

        guard Files.isFile("\(work)/signing.p12"), !got.password.isEmpty else {
            throw fail("no identity came back", "\(got.remote ? got.source : "the key source") returned no identity file or no password.")
        }
        let from = got.remote ? "\(got.source.prefix(1).uppercased())\(got.source.dropFirst())'s" : "1Password's"
        let importing = ["import", "\(work)/signing.p12", "-k", keychain, "-P", got.password, "-T", "/usr/bin/codesign"]
        guard SecurityTool.line(importing) != nil else {
            throw fail("the password can't be handed to security", "\(from) password holds a line break or is too long, so macOS's security command can't be given it safely.")
        }
        /// What one security command answered, or the signing ends by its status.
        func asked(_ answer: Answer?) throws -> Answer {
            guard let answer else { throw fail("security couldn't be started", "macOS's security command couldn't be started.") }
            complain(RawText.decode(answer.said))
            guard answer.status == 0 else {
                if answer.said.isEmpty { throw fail("security failed", "macOS's security command failed, saying nothing.") }
                throw Stop("", status: answer.status)
            }
            return answer
        }
        _ = try asked(security.whisper(["create-keychain", "-p", password, keychain]))
        // No auto-lock and no lock on sleep: a keychain that locks mid-run raises a dialog for a password no one
        // knows.
        _ = try asked(security.run(["set-keychain-settings", keychain]))
        _ = try asked(security.whisper(["unlock-keychain", "-p", password, keychain]))
        let imported = security.whisper(importing)
        if got.remote, let imported, imported.status != 0 {
            complain(RawText.decode(imported.said))
            throw fail("the password didn't open the identity", "the password from \(got.source) didn't open its identity file.")
        }
        do { _ = try asked(imported) } catch { throw Stop("") }
        _ = try asked(security.whisper(["set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", password, keychain]))
        guard SecurityTool.holds(pin, try asked(security.run(["find-identity", "-p", "codesigning", keychain])).out) else {
            throw fail("the identity isn't the pinned one", "\(from) identity isn't the pinned \(pin) (\(settings["RK_PIN_WHERE"])).")
        }
        _ = try asked(security.run(["list-keychains", "-d", "user", "-s"] + checkedList(security, fail) + [keychain]))

        do {
            try sign(steps, make, identity: pin, keychain: keychain)
            let rules = SignatureRules(how: .identity, world: world)
            for step in steps {
                let label = (step.path as NSString).lastPathComponent, sha1 = try rules.certificate(of: step.path, label: label, detached: step.detached)
                guard sha1 == pin else {
                    key.outcome = ["failed", "what was signed isn't signed by the pinned identity"]
                    throw Stop("\(label) is signed by certificate \(sha1), not the pinned \(pin)")
                }
            }
        } catch let stop as Stop {
            // Said now, before the key source's own last words.
            if !stop.words.isEmpty { complain("\(Self.who): \(stop.words)\n") }
            throw Stop("", status: stop.status)
        }
        key.outcome = ["signed"]
    }

    /// The search list as it is now. codesign --keychain only searches keychains already on it, and one that
    /// names no keychain that exists, an empty one above all, is left alone: adding to it would drop the login
    /// keychain for good. Asked before the key is, so no one approves a signing that can't happen, and again as
    /// the keychain is added.
    private func checkedList(_ security: SecurityTool, _ fail: (String, String) -> Stop) throws -> [String] {
        guard let list = security.searchList() else { throw fail("the keychain search list couldn't be read", "the keychain search list couldn't be read, so it was left as it is.") }
        guard list.contains(where: Files.isThere) else {
            throw fail("the keychain search list names no keychain that exists", "the keychain search list names no keychain that exists, so it was left as it is.")
        }
        return list
    }

    private func restore(_ security: SecurityTool, _ own: [String]) {
        guard let list = security.searchList() else { return }
        switch SecurityTool.restore(list, without: own, exists: Files.isThere) {
        case .nothing: break
        case .left: complain("The keychain search list wasn't put back: no keychain on it but the signing's own exists.\n")
        case .set(let kept, let gone):
            if !gone.isEmpty { complain("The keychain search list was put back without \(gone.joined(separator: ", ")), which \(gone.count == 1 ? "doesn't" : "don't") exist.\n") }
            _ = security.run(["list-keychains", "-d", "user", "-s"] + kept)
        }
    }
}
