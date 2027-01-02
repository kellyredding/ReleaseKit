import Foundation

/// The app's installer test, the same in every app (`releasekit install-test KIT APP …`, started by
/// bin/install-test): packages the app's checkout ad hoc in a sandbox HOME, then runs the vendored test/installer
/// on that archive with the app's install.sh. Given a ready archive in RK_INSTALL_TEST_ARCHIVE, as bin/release
/// hands it the one it has just signed and verified, it packages nothing.
///
/// It exits with the installer test's status, or the package script's when that fails, and fails, however it
/// ends, when this machine's keychain search list changed.
struct InstallTest {
    /// What to do, by its words and what the environment hands it.
    struct Request: Equatable {
        /// An archive made already.
        var ready: String?
        /// The folder an archive is only made in, for a check that builds before it tests.
        var ahead: String?
        /// The app's own words for the installer test.
        var more: [String] = []

        init(_ words: [String], archive: String?, gatesLater: String?, folder: String) throws {
            func refuse(_ words: String) -> Stop { Stop(words, status: 2) }
            ready = archive.flatMap { $0.isEmpty ? nil : $0 }
            more = words
            if words.first == "--archive-only" {
                guard words.count == 2, !words[1].isEmpty else {
                    throw refuse("--archive-only takes the folder for the archive, and nothing else: the installer test's words go with the run that tests it")
                }
                guard ready == nil else { throw refuse("--archive-only makes an archive, and RK_INSTALL_TEST_ARCHIVE hands it one: not both") }
                (ahead, more) = (words[1].hasPrefix("/") ? words[1] : "\(folder)/\(words[1])", [])
            }
            // The package gates it sets aside are run by whoever asked for the archive alone.
            guard ahead != nil || gatesLater?.isEmpty != false else {
                throw refuse("RK_INSTALL_TEST_GATES_LATER goes with --archive-only: the checks it sets aside would never run here")
            }
        }
    }

    let kit: String, app: String
    let request: Request
    var world: World
    let say: (String) -> Void, complain: (String) -> Void

    static func command(_ words: [String], _ world: World) -> Int32 {
        func complain(_ text: String) { Command.write("\(text)\n", to: 2) }
        guard words.count >= 2 else { return 2 }
        let ending = Ending.shared
        ending.patience = 3600
        ending.heed(startedInBackground: false) { number in exit(128 + number) }
        var status: Int32
        do {
            let request = try Request(Array(words.dropFirst(2)), archive: world.environment["RK_INSTALL_TEST_ARCHIVE"],
                                      gatesLater: world.environment["RK_INSTALL_TEST_GATES_LATER"], folder: world.folder)
            var test = InstallTest(kit: words[0], app: words[1], request: request, world: world, say: { Command.write("\($0)\n", to: 1) }, complain: complain)
            status = try test.run()
        } catch {
            let stop = error as? Stop ?? Stop((error as? Refusal)?.words ?? "it ended partway, so this is a failure")
            if !stop.words.isEmpty { complain("install-test: \(stop.words)") }
            status = stop.status
        }
        let number = ending.settle()
        return Self.listChanged ? 1 : number.map { 128 + $0 } ?? status
    }
    private static var listChanged = false

    mutating func run() throws -> Int32 {
        func refuse(_ words: String) -> Stop { Stop(words, status: 2) }
        // Never an archive an earlier run left, which could be taken for this one's.
        if let ahead = request.ahead, !archives(in: ahead).isEmpty { throw refuse("\(ahead) holds an archive already; give --archive-only a folder of this run's own") }
        if let ready = request.ready {
            guard Files.isFile(ready) else { throw refuse("there is no archive at \(ready) (RK_INSTALL_TEST_ARCHIVE)") }
        } else {
            guard Files.isProgram("\(app)/bin/package") else { throw refuse("\(app) has no bin/package") }
        }
        guard Files.isFile("\(app)/install.sh") else { throw refuse("\(app) has no install.sh") }

        let real = Home.account(world), scratch = try Files.scratch("releasekit-install-test", world.environment)
        let keychains = try KeychainList(world)
        Ending.shared.add { [complain] in
            try? Files.remove(scratch)
            if !keychains.isSame {
                Self.listChanged = true
                complain("  FAIL  this machine's keychain search list changed while the test ran, or lost its login keychain")
            }
        }
        world.environment = try Sandbox.environment(world.environment, home: "\(scratch)/home")

        let archive: String
        if let ready = request.ready { archive = ready } else {
            try takeRecords(from: real)
            // This run's own id, by which bin/package, its child, tells the app's hooks and jobs it is an install
            // test (RK_INSTALL_TEST).
            world.environment["RK_INSTALL_TEST_RUN"] = "\(getpid())"
            let out = request.ahead ?? "\(scratch)/dist"
            try pass(["\(app)/bin/package", "--local", "--sign", "adhoc", "--out", out])
            let made = archives(in: out)
            guard made.count == 1 else { throw Stop("bin/package wrote \(made.count) archives, not one") }
            archive = made[0]
        }
        if request.ahead != nil {
            say("install-test: \(archive), not tested yet: RK_INSTALL_TEST_ARCHIVE hands it to the run that does")
            return 0
        }
        try pass(["\(kit)/test/installer", "--install-sh", "\(app)/install.sh", "--archive", archive, "--pass", "--no-register"] + pinned() + request.more)
        return 0
    }

    private func archives(in folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".tar.gz") && !$0.hasPrefix(".") }.sorted().map { "\(folder)/\($0)" }
    }
    private func pass(_ words: [String]) throws {
        guard let answer = world.start(words, input: .own, out: .own, errors: .own, holding: fcntl(3, F_GETFD) >= 0 ? [3] : []) else { throw Stop("\(words[0]) couldn't be started") }
        if answer.status != 0 { throw Stop("", status: answer.status) }
    }

    /// An installer pinned to the app's certificate passes the ad hoc archive when the installer test shows every
    /// signature as that certificate's, by its name.
    private func pinned() -> [String] {
        guard InstallerHalf.isThere(app), let named = InstallerHalf.values(app, ["RK_CERTIFICATE", "RK_IDENTITY"], home: world.environment["HOME"]), !named[0].isEmpty else { return [] }
        return ["--certificate", "\(app)/\(named[0])"] + (named[1].isEmpty ? [] : ["--authority", named[1]])
    }

    /// The real home's gate records for this tree, copied into the sandbox's store only where the kit would trust
    /// them there, so a gate that passed on it isn't run again: bin/package holds them to the same clean tree,
    /// commit, kit and toolchain as it would at the real home. Nothing is written to that one.
    private func takeRecords(from real: String?) throws {
        guard let real, let tree = world.git(app, [:]).lines(["rev-parse", "-q", "--verify", "HEAD^{tree}"])?.first, tree.utf8.count == 40 else { return }
        try GateStore(home: real).lend(tree, to: GateStore(home: world.environment["HOME"]))
    }
}

/// A home folder of a test's own, as scripts/sandbox-home.sh makes an app's tests one.
enum Sandbox {
    /// The settings a shell profile exports for every app at this machine that point outside any sandbox, at
    /// another app's installed files.
    static let machineSettings = ["RK_KEY_SOURCE_PATH", "RK_APPROVAL_SOURCE_PATH"]

    /// GIVEN with HOME a new one at FOLDER, and marked a test: an install under that mark goes only into a
    /// sandboxed HOME. Signing wants the keychain list to name one that exists.
    static func environment(_ given: [String: String], home folder: String) throws -> [String: String] {
        try Files.makeFolder("\(folder)/Library/Preferences")
        try Files.makeFolder("\(folder)/Library/Keychains")
        try Data().write(to: URL(fileURLWithPath: "\(folder)/Library/Keychains/login.keychain-db"))
        var environment = given
        machineSettings.forEach { environment[$0] = nil }
        (environment["HOME"], environment["RK_SANDBOX"]) = (folder, "1")
        return environment
    }
}

/// This machine's keychain search list, read before a test and after, which is all a test does to it: security
/// keeps it under HOME, so one reached by mistake changes the sandbox's.
struct KeychainList {
    private let world: World, before: String
    init(_ world: World) throws {
        guard let before = Self.read(world) else { throw Stop("this machine's keychain search list couldn't be read, so nothing would say whether the test changed it") }
        (self.world, self.before) = (world, before)
    }
    private static func read(_ world: World) -> String? { world.said([KeychainGuard.security(world), "list-keychains", "-d", "user"]) }
    /// Whether it is as it was, and still names the login keychain.
    var isSame: Bool { Self.read(world) == before && before.contains("\"\(world.environment["HOME"] ?? "")/Library/Keychains/login.keychain-db\"") }
}
