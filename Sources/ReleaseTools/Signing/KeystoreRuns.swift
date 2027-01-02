import Foundation

/// Builds the app for another platform, signed with its release key: `releasekit keystore WHO SCRIPTS FOLDER …`,
/// asked by scripts/keystore-core.sh, whose shell has the app's build. The key is held to the pin before the
/// build sees it, in a folder of the run's own.
struct KeystoreBuild {
    let who: String, shell: AppShell, scripts: String
    /// Where the app's script is, whose commit an approver is told.
    let folder: String
    var world: World
    let complain: (String) -> Void
    /// RK_KEYSTORE_ARTIFACTS, each word of it or each element.
    let artifacts: () throws -> [String]

    static func command(_ words: [String], _ world: World) -> Int32 {
        AppHalf.command(words.first ?? "keystore", world) { half in
            guard words.count >= 3 else { throw Refusal("it is asked by scripts/keystore-core.sh alone") }
            return try KeystoreBuild(who: words[0], shell: half, scripts: words[1], folder: words[2], world: world, complain: { Command.write($0, to: 2) },
                                     artifacts: { try half.list("RK_KEYSTORE_ARTIFACTS") }).run(Array(words.dropFirst(3)))
        }
    }

    func run(_ words: [String]) throws -> Int32 {
        do { return try build(words) } catch let stop as Stop {
            if !stop.words.isEmpty { complain("\(who): \(stop.words)\n") }
            return stop.status
        }
    }

    private func build(_ words: [String]) throws -> Int32 {
        // An old build is gone before anything below can refuse or fail: whoever installs the file after this,
        // without a look at how it ended, then finds the new one or none.
        let app = AppRoot(scripts: scripts), told = try shell.value("RK_ROOT")
        do { try app.held(told: told) } catch let refusal as Refusal { throw Stop(refusal.words, status: 2) }
        let named = try artifacts()
        guard !named.isEmpty else {
            throw Stop("the app sets no RK_KEYSTORE_ARTIFACTS, so a build that fails could leave an older one to be installed.\n  Name in it, in the script that builds, each file the build makes to be installed: RK_KEYSTORE_ARTIFACTS=PATH, under the app's root.", status: 2)
        }
        let made = KeystoreArtifacts(named, root: world.path(app.root(told: told) ?? world.folder))
        let faults = made.paths.compactMap { path in made.notOurs(path).map { "RK_KEYSTORE_ARTIFACTS names \(path), which \($0): it takes files the build makes in the app's own folder." } }
        guard faults.isEmpty else { throw Stop(faults.joined(separator: "\n\(who): "), status: 2) }
        if let left = made.remove().first { throw Stop("the build already at \(left) couldn't be removed, so nothing was built.") }

        // First, the names install.app.sh shares, which name the run's folder and the app.
        let names = try SigningSettings.read(shell, root: app.root(told: told), who: "bin/\(who)", home: world.environment["HOME"])
        if let other = words.first(where: { $0 != "--throwaway" }) { throw Stop("unknown option '\(other)'", status: 2) }
        let throwaway = !words.isEmpty
        try shell.set("RK_KEYSTORE_THROWAWAY", "\(throwaway)", exported: false)
        guard try shell.defines("rk_keystore_build") else { throw Stop("the app defines no rk_keystore_build", status: 2) }
        if names["RK_DISPLAY_NAME"].isEmpty { try shell.set("RK_DISPLAY_NAME", names["RK_TOOL"], exported: false) }
        let settings = try KeystoreSettings.read(shell, for: throwaway ? .throwaway : .build, who: who)

        let maker = try KeyMaker(who, shell, scripts: scripts, world), keytool = Keytool(world: maker.world, alias: settings["RK_KEYSTORE_ALIAS"])
        try maker.needs(keytool.path, "needs keytool, which comes with a JDK (JAVA_HOME's, when it is set)")
        if !throwaway, try shell.run("rk_key_source_can_take", [settings["RK_KEYSTORE_SIGNING_NAME"]], .answer, input: .own, output: .own, errors: .own) != 0 {
            try maker.needs("op", "needs the 1Password CLI, op")
        }
        // To the run's end: the build is given the password too.
        _ = try shell.run("rk_no_trace", [], .answer, input: .own, output: .own, errors: .own)

        // A key source that gave the key hears how the build ended last of all, with no password in its
        // environment.
        let key = try SigningKey(shell, name: settings["RK_KEYSTORE_SIGNING_NAME"], failing: "the build failed")
        var passed = false
        let pipes = signal(SIGPIPE, SIG_IGN)
        defer { signal(SIGPIPE, pipes) }
        // Whole, since the build may go to another folder before it reads the key.
        let work = world.path(try Files.scratch("\(names["RK_TOOL"].isEmpty ? "releasekit" : names["RK_TOOL"])-keystore", maker.world.environment)), file = "\(work)/keystore.p12"
        let cleanUp = Ending.shared.add { [complain, who] in
            SigningKey.remove(work, complain)
            // What a build that didn't pass made, or half made.
            if !passed { for path in made.remove() { complain("\(who): \(path) couldn't be removed: don't install it.\n") } }
            key.giveBack()
        }
        defer {
            Ending.shared.complete(cleanUp)
            key.settle()
        }

        let password: String
        if throwaway {
            password = NewPassword.hex(16)
            guard keytool.make(file, password: password, bits: 2048, days: 2, subject: "CN=throwaway") else { throw Stop("keytool couldn't make a throwaway key") }
        } else {
            guard let item = settings.item else { throw AppHalf.Gone() }
            let commit = maker.world.git(folder, [:]).lines(["rev-parse", "--short", "HEAD"])?.first ?? "unknown"
            let got = try key.obtain(.init(label: settings["RK_KEYSTORE_LABEL"], what: "commit \(commit)", place: .init(account: settings.account, item: item), field: "keystore", file: file))
            password = got.password
            let from = got.remote ? got.source : "1Password", pin = settings["RK_KEYSTORE_CERT_SHA256"]
            // A password that opens another keystore, or a swapped file, stops here.
            guard let found = keytool.fingerprint(file, password: password).map(Keytool.pinned) else {
                key.outcome = ["failed", "the release key's password didn't open it"]
                complain("Nothing was signed: the release key's password from \(from) didn't open it.\n")
                throw Stop("")
            }
            guard found == pin else {
                key.outcome = ["failed", "the release key isn't the pinned one"]
                complain("Nothing was signed: the release key from \(from) has certificate \(found), not the pinned \(pin).\n")
                throw Stop("")
            }
        }

        // The build and its plugins get the key, not the 1Password session that fetched it.
        let status = try shell.run("rkks_build", [settings["RK_KEYSTORE_FILE_VAR"], file, settings["RK_KEYSTORE_PASSWORD_VAR"], password], .aside, input: .own, output: .own, errors: .own)
        guard status == 0 else { return status }
        let missing = made.missing()
        for path in missing {
            key.outcome = ["failed", "the build made no \((path as NSString).lastPathComponent)"]
            complain("\(who): the build passed, but made no file at \(path), which RK_KEYSTORE_ARTIFACTS names.\n")
        }
        guard missing.isEmpty else { return 1 }
        passed = true
        key.outcome = ["signed"]
        return 0
    }
}

/// Makes the key KeystoreBuild signs with, straight into 1Password: `releasekit keystore-new WHO SCRIPTS …`,
/// asked by scripts/keystore-new.sh. It reads the item back and holds it to the key it made, then prints the
/// certificate's SHA-256, which is public, for the app to pin. An item already there is never replaced: a new
/// key couldn't update what the old one signed.
struct NewKeystore {
    let who: String, shell: AppShell, scripts: String, world: World
    let say: (String) -> Void, complain: (String) -> Void

    static func command(_ words: [String], _ world: World) -> Int32 {
        AppHalf.command(words.first ?? "keystore-new", world) { half in
            guard words.count >= 2 else { throw Refusal("it is asked by scripts/keystore-new.sh alone") }
            return try NewKeystore(who: words[0], shell: half, scripts: words[1], world: world, say: { Command.write($0, to: 1) }, complain: { Command.write($0, to: 2) })
                .run(Array(words.dropFirst(2)))
        }
    }

    func run(_ words: [String]) throws -> Int32 {
        do { try make(words) } catch let stop as Stop {
            if !stop.words.isEmpty { complain("\(who): \(stop.words)\n") }
            return stop.status
        }
        return 0
    }

    private func make(_ words: [String]) throws {
        let names = try SigningSettings.read(shell, root: AppRoot(scripts: scripts).root(told: try shell.value("RK_ROOT")), who: "bin/\(who)", home: world.environment["HOME"])
        guard words.isEmpty else { throw Stop("takes no arguments", status: 2) }
        let settings = try KeystoreSettings.read(shell, for: .make, who: who)
        let title = settings.item?.title ?? settings["RK_KEYSTORE_TITLE"], place = ["--account", settings.account] + (settings.item.map { ["--vault", $0.vault] } ?? [])
        let maker = try KeyMaker(who, shell, scripts: scripts, world), keytool = Keytool(world: maker.world, alias: settings["RK_KEYSTORE_ALIAS"])
        try maker.needs(keytool.path, "needs keytool, which comes with a JDK")
        try maker.needs("op", "needs the 1Password CLI, op")
        try maker.holdNew(title, account: settings.account, vault: settings.item?.vault, quoted: "'\(title)'", harm: "A new key couldn't update an app the old one signed, so nothing changed.")

        let work = try maker.folder("\(names["RK_TOOL"].isEmpty ? "releasekit" : names["RK_TOOL"])-new-key", complain)
        let op = OnePassword(account: settings.account, world: maker.world), file = "\(work)/keystore.p12", password = NewPassword.hex(32)
        guard keytool.make(file, password: password, bits: 4096, days: 36500, subject: settings["RK_KEYSTORE_DNAME"]) else { throw Stop("keytool couldn't make the key") }
        guard let made = keytool.fingerprint(file, password: password) else { throw Stop("keytool listed no SHA-256 fingerprint") }

        guard let template = op.said(["item", "template", "get", "Password", "--account", settings.account]) else { throw Stop("op couldn't get the Password template") }
        guard let filled = OnePassword.filled(template, title: title, password: password, note: settings["RK_KEYSTORE_NOTE"], tags: Names.words(settings["RK_KEYSTORE_TAGS"])) else {
            throw Stop("1Password's Password template has no password field")
        }
        guard let said = op.said(["item", "create"] + place + ["--format", "json", "-", "keystore[file]=\(file)"], input: .bytes(filled.item)) else { throw Stop("op couldn't create '\(title)'") }
        guard let stored = OnePassword.made(said) else { throw Stop("op created '\(title)' but did not say where; delete it and run this again") }
        let base = "op://\(stored.vaultID)/\(stored.id)"

        guard let back = op.said(["item", "get", stored.id, "--account", settings.account, "--format", "json"]).flatMap(OnePassword.json) as? [String: Any] else { throw Stop("op couldn't read '\(title)' back") }
        let files = (back["files"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        guard files.count == 1 else { throw Stop("'\(title)' has \(files.count) attachments instead of one keystore; delete it and run this again") }
        guard op.said(["read", "--account", settings.account, "--force", "--out-file", "\(work)/read-back.p12", "\(base)/\(files[0])"]) != nil else { throw Stop("op couldn't read the keystore back from \(base)") }
        guard let held = op.said(["read", "--account", settings.account, "--no-newline", "\(base)/\(filled.field)"]) else { throw Stop("op couldn't read the password back from \(base)") }
        guard keytool.fingerprint("\(work)/read-back.p12", password: Files.trimmed(RawText.decode(held))) == made else { throw Stop("the key read back from \(base) does not match; delete '\(title)' and run this again") }

        say("""
            saved '\(title)' in \(stored.vault) and read it back: it matches.
            Next:
              1. In your shell profile: export \(settings["RK_KEYSTORE_ITEM_VAR"])='op://\(stored.vault)/\(title)'
              2. In the app's signing settings, in a commit: RK_KEYSTORE_CERT_SHA256 set to the line below.
            SHA-256 certificate fingerprint:
            \(made)
            lower case, no colons:
            \(Keytool.pinned(made))

            """)
    }
}
