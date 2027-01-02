import Foundation

/// Vendors a tagged ReleaseKit, or an untagged commit of main, into an app: `releasekit vendor KIT APP vX.Y.Z|COMMIT`,
/// started by bin/vendor. Nothing is fetched while the app builds, and each line of the app's that bin/check will refuse
/// is named last: they are the app's to fix, the copy in place.
struct Vendor {
    /// What to vendor, by its name: a release's tag, or a commit of main by its full sha.
    enum What: Equatable {
        case tag(String), commit(String)
        init?(_ name: String) {
            if name.hasPrefix("v"), Version.isPlain(String(name.dropFirst())) { self = .tag(name) }
            else if name.utf8.count == 40, name.utf8.allSatisfy({ $0.isDigit || (0x61...0x66).contains($0) }) { self = .commit(name) }
            else { return nil }
        }
    }

    /// The checkout of ReleaseKit this runs from.
    let kit: String
    let world: World
    let say: (String) -> Void, complain: (String) -> Void

    static func command(_ words: [String], _ world: World) -> Int32 {
        func complain(_ text: String) { Command.write("\(text)\n", to: 2) }
        guard words.count == 3 else { complain("usage: bin/vendor APP vX.Y.Z|COMMIT"); return 2 }
        let ending = Ending.shared
        ending.heed(startedInBackground: false) { number in signal(number, SIG_DFL); raise(number) }
        var status: Int32 = 0
        do {
            try Vendor(kit: words[0], world: world, say: { Command.write("\($0)\n", to: 1) }, complain: complain).run(app: words[1], name: words[2])
        } catch let stop as Stop {
            if !stop.words.isEmpty { complain(stop.words) }
            status = stop.status
        } catch {
            complain("bin/vendor: \((error as? Refusal)?.words ?? "it ended partway, so this is a failure")")
            status = 1
        }
        if let number = ending.settle() { signal(number, SIG_DFL); raise(number) }
        return status
    }

    private func refused(_ words: String) -> Stop { Stop("bin/vendor: \(words)") }

    func run(app given: String, name: String) throws {
        guard let what = What(name) else { throw refused("'\(name)' is not a release tag like v1.2.3, nor the full sha of a commit of main.") }
        let commit = try commit(what)
        guard Files.isFolder(world.path(given)) else { throw refused("no app checkout at \(given).") }
        // By the name it was given, as `cd` and `pwd` would say it.
        let app = "/" + world.path(given).split(separator: "/").reduce(into: [Substring]()) { if $1 == ".." { _ = $0.popLast() } else if $1 != "." { $0.append($1) } }.joined(separator: "/")
        guard !Repository.same(app, kit) else { throw refused("an app vendors ReleaseKit, not ReleaseKit itself.") }

        let stage = try Files.scratch("releasekit-vendor", world.environment), copy = "\(stage)/ReleaseKit"
        let cleanUp = Ending.shared.add { try? Files.remove(stage) }
        defer { Ending.shared.drop(cleanUp) }
        try Files.makeFolder("\(copy)/bin")
        // Which paths to take is this checkout's own knowledge, which its own bin/check holds the copy to.
        guard let archive = world.git(kit, [:]).answer(["archive", "--format=tar", commit] + VendoredPaths.all), !archive.isEmpty,
              world.start(["/usr/bin/tar", "-x", "-C", copy], input: .bytes(archive), errors: .own)?.status == 0 else { throw refused("couldn't read what ReleaseKit \(name) vendors.") }
        let shown: String
        switch what { case .tag(let tag): shown = tag; case .commit: shown = "main" }
        try write("\(copy)/VERSION", "\(shown)\n\(commit)\n")

        let check = try VendorCheck(app: app, world: world, say: say, complain: complain), choices = try Choices(at: app)
        var wrappers = ["check"]
        if choices[.installer] == "assembled" {
            guard InstallerHalf.isThere(app) else {
                throw refused("\(app) has no install.app.sh, the app's half of an assembled install.sh. An app that keeps its own install.sh says installer=own in releasekit.conf (README.md).")
            }
            wrappers.append("assemble")
        } else {
            try Files.remove("\(copy)/scripts/install-core.sh")
            if Files.isFile("\(app)/scripts/check-disclosure.app.sh") { wrappers.append("assemble") }
        }
        for mode in wrappers { try Files.put("\(copy)/bin/\(mode)", Assembly.wrapper(mode), mode: 0o755) }
        let sums = try Files.tree(copy).filter { $0.kind == .file }.map { "\(try Checksum.sha256(file: "\(copy)/\($0.path)"))  \($0.path)\n" }
        try write("\(copy)/SHA256SUMS", sums.joined())

        try Files.makeFolder("\(app)/vendor")
        try Files.remove("\(app)/vendor/ReleaseKit")
        try FileManager.default.moveItem(atPath: copy, toPath: "\(app)/vendor/ReleaseKit")
        func passes(_ status: Int32) throws { if status != 0 { throw Stop("", status: status) } }
        if wrappers.contains("assemble") { try passes(try check.run("assemble")) }
        var others: [String] = []
        try passes(try VendorCheck(app: app, world: world, say: { others.append($0) }, complain: complain).run("hooks"))
        try passes(try check.run("copy"))
        say("bin/vendor: vendored ReleaseKit \(shown == "main" ? "main at \(commit.prefix(12))" : shown) into \(app)/vendor/ReleaseKit (installer=\(choices[.installer]))")
        if let lines = world.start(["bash", "\(app)/vendor/ReleaseKit/scripts/build-lines", app], errors: .own), lines.status != 0, !lines.out.isEmpty {
            RawText.decode(lines.out).split(separator: "\n").forEach { complain("bin/vendor: \($0)") }
            complain("bin/vendor: vendor/ReleaseKit/bin/check fails until each line above is fixed.")
        }
        others.forEach { complain("bin/vendor: .githooks/\($0) isn't one of ReleaseKit's hooks: vendor/ReleaseKit/bin/check fails until it is gone.") }
    }

    private func write(_ path: String, _ text: String) throws { try Data(RawText.encode(text)).write(to: URL(fileURLWithPath: path)) }

    /// The commit to take, once this checkout is clean and at that very one: which paths a release vendors is its own
    /// knowledge, so a checkout at another would take that one's.
    private func commit(_ what: What) throws -> String {
        let git = world.git(kit, [:])
        func one(_ words: String...) -> String? { git.lines(words)?.first }
        guard let changes = git.lines(["status", "--porcelain"]) else { throw refused("git couldn't say whether this ReleaseKit checkout has changes.") }
        guard changes.isEmpty else { throw refused("this ReleaseKit checkout has changes; vendor from a clean tree.") }
        guard let head = one("rev-parse", "HEAD"), let short = one("rev-parse", "--short", "HEAD") else { throw refused("git couldn't say which commit this ReleaseKit checkout is at.") }
        let at = (one("describe", "--tags", "--exact-match", "HEAD").map { "\($0), " } ?? "") + short
        switch what {
        case .tag(let tag):
            guard let commit = one("rev-parse", "-q", "--verify", "refs/tags/\(tag)^{commit}") else { throw refused("this ReleaseKit checkout has no tag \(tag).") }
            guard head == commit else {
                throw refused("this ReleaseKit checkout is at \(at), not \(tag) (\(one("rev-parse", "--short", commit) ?? commit)), so it would vendor another release's files; check out \(tag) here (git checkout \(tag)), then vendor again.")
            }
            return commit
        case .commit(let sha):
            guard one("rev-parse", "-q", "--verify", "\(sha)^{commit}") != nil else { throw refused("this ReleaseKit checkout has no commit \(sha).") }
            // Untagged, so VERSION says main: only a commit main holds, and one pushed, which anyone can fetch.
            guard git.run(["merge-base", "--is-ancestor", sha, "refs/remotes/origin/main"], nil)?.status == 0 else {
                throw refused("\(sha.prefix(12)) is not on this checkout's origin/main: vendor only a commit of main that is pushed (git fetch origin, then check it out).")
            }
            guard head == sha else {
                throw refused("this ReleaseKit checkout is at \(at), not main's \(sha.prefix(12)), so it would vendor another commit's files; check out that commit here (git checkout \(sha)), then vendor again.")
            }
            return sha
        }
    }
}
