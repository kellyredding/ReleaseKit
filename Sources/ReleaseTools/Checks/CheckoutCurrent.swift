import Darwin
import Foundation

/// Whether a checkout is as new as origin's, asked before anything is built from it to install, sign or push
/// to a device (README.md, "Old code is refused").
struct CheckoutCurrent {
    enum Fetched { case fetched
        /// origin has no such branch.
        case gone
        case failed
    }
    let root: String
    /// The branch releases are made from, beside development.
    var release = "main"
    /// git in the checkout; nil where it couldn't be started.
    let git: ([String]) -> Answer?
    /// Fetches one branch alone.
    let fetch: (String) -> Fetched

    /// What is said, and whether it may be built: not when the checkout is on development or the release
    /// branch and behind origin's. Another branch, a detached HEAD, no checkout, no origin, or no such branch
    /// there has nothing to compare.
    func judge() -> (goesOn: Bool, said: [String]) {
        guard let head = git(["symbolic-ref", "-q", "HEAD"]) else { return (false, ["couldn't read which branch this checkout is on; nothing was built. Try again."]) }
        let branch = head.status == 0 ? head.text.replacingOccurrences(of: "refs/heads/", with: "", options: .anchored) : ""
        guard head.text.hasPrefix("refs/heads/"), branch == "development" || branch == release else { return (true, []) }
        var said: [String] = []
        let fetched = fetch(branch)
        if fetched == .gone { return (true, []) }
        if fetched == .failed, git(["config", "--get", "remote.origin.url"])?.status == 1 { return (true, []) }
        // Commits only here, a tab, commits only there; none without a copy of origin's.
        let apart = git(["rev-list", "--left-right", "--count", "HEAD...refs/remotes/origin/\(branch)"])
        if fetched == .failed {
            let offline = "couldn't ask origin for \(branch) (offline, or not signed in?)"
            if let apart, apart.status != 0 { return (true, ["\(offline), and it was never fetched here, so nothing says whether this checkout is behind; going on."]) }
            said.append("\(offline); going by the last fetch.")
        }
        let counts = (apart.flatMap { $0.status == 0 ? $0.text : nil } ?? "").split(separator: "\t").map { Int($0) }
        guard counts.count == 2, let ahead = counts[0], let behind = counts[1] else {
            return (false, said + ["couldn't compare this checkout with origin's \(branch); nothing was built. Try again."])
        }
        guard behind > 0 else { return (true, said) }
        func commits(_ count: Int) -> String { count == 1 ? "1 commit" : "\(count) commits" }
        let own = ahead > 0 ? ", with \(commits(ahead)) of its own" : ""
        return (false, said + ["this checkout is \(commits(behind)) behind origin's \(branch)\(own), so this would build old code; nothing was built. Run this, then try again:\n"
            + "    git -C \(Self.quoted(root)) pull \(ahead > 0 ? "--rebase --autostash" : "--ff-only") origin \(branch)"])
    }

    /// PATH as one word of a shell's, as bash's %q writes it.
    static func quoted(_ path: String) -> String {
        if path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            return "$'" + path.unicodeScalars.map { scalar -> String in
                switch scalar { case "\n": "\\n"; case "\t": "\\t"; case "'": "\\'"; case "\\": "\\\\"; default: scalar.value < 0x20 || scalar.value == 0x7F ? String(format: "\\%03o", scalar.value) : String(scalar) }
            }.joined() + "'"
        }
        return path.unicodeScalars.map { scalar in scalar.isASCII && !(UInt8(scalar.value).isWordByte || "/.,:=+-@%_".unicodeScalars.contains(scalar)) ? "\\\(scalar)" : String(scalar) }.joined()
    }

    enum What { case package, push }

    /// RK_SANDBOX marks every test, and everything make runs. Nothing packaged under it can be installed, but
    /// make may run a real push, so there HOME decides too.
    static func isTest(_ what: What, _ world: World) -> Bool { world.setting("RK_SANDBOX") != nil && (what == .package || Home.mayKeep(world)) }

    /// Of the checkout at ROOT, said as WHO. RELEASE is RK_RELEASE_BRANCH, where the app sets one.
    static func check(_ root: String, for what: What, who: String, release: String?, _ world: World) -> Bool {
        if isTest(what, world) { return true }
        let (goesOn, said) = CheckoutCurrent(root: root, release: release?.nonEmpty ?? "main", git: { world.program(["git", "-C", root] + $0, nil) },
                                             fetch: { Self.fetch(root, $0, world.environment) }).judge()
        said.forEach { Command.write("\(who): \($0)\n", to: 2) }
        return goesOn
    }

    /// By the person's own sign-in. What git says is never shown: origin's address may hold a token. In a
    /// session of its own, git and ssh find no terminal to ask at, and all of it ends after LIMIT seconds, or
    /// with a Ctrl-C.
    static func fetch(_ root: String, _ branch: String, _ environment: [String: String], limit: Double = 30) -> Fetched {
        // git's words go to a file, and no other descriptor is its own: an ssh kept open for the next
        // connection would hold a pipe, and whoever reads it, until it ends.
        var template = Array("\(environment["TMPDIR"]?.nonEmpty ?? "/tmp")/releasekit-fetch.XXXXXX".utf8CString)
        let words = mkstemp(&template), path = String(cString: template)
        guard words >= 0 else { return .failed }
        unlink(path)
        defer { close(words) }
        let nothing = open("/dev/null", O_WRONLY | O_CLOEXEC)
        defer { close(nothing) }
        let asked = ["git", "-C", root, "fetch", "--quiet", "--no-tags", "--no-prune", "--no-recurse-submodules", "--no-auto-maintenance", "--no-write-fetch-head",
                     "origin", "+refs/heads/\(branch):refs/remotes/origin/\(branch)"]
        guard case .success(let pid) = Spawn.start(asked, environment: environment.merging(["LC_ALL": "C", "GIT_TERMINAL_PROMPT": "0"]) { $1 }, place: .session, also: [(nothing, 1), (words, 2)], alone: true) else { return .failed }
        // Until it is waited for below, its number is its own.
        var running = true
        // TERM first, which has git take its lock files away.
        func end(_ signal: Int32, _ seconds: Double) -> Int32? {
            kill(-pid, signal)
            return wait(seconds)
        }
        func wait(_ seconds: Double) -> Int32? {
            let until = Date(timeIntervalSinceNow: seconds)
            while Date() < until {
                // Once a signal has come, only the clean-up below goes on.
                Ending.shared.park()
                if let status = Spawn.ended(pid) { running = false; return status }
                usleep(10_000)
            }
            return nil
        }
        let cleanup = Ending.shared.add { if running, end(SIGTERM, 2) == nil { _ = end(SIGKILL, 2) } }
        defer { Ending.shared.drop(cleanup, run: false) }
        let status = wait(limit)
        if status == nil, end(SIGTERM, 2) == nil { _ = end(SIGKILL, 5) }
        if status == 0 { return .fetched }
        lseek(words, 0, SEEK_SET)
        guard status != nil, let said = try? Files.rest(of: words) else { return .failed }
        return RawText.decode(said).contains("find remote ref") ? .gone : .failed
    }
}
