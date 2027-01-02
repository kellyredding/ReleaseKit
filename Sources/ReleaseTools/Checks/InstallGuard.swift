import Foundation

/// The guard on a developer install (scripts/install-guard): run by an agent, it refuses one whose
/// destinations reach the live installed copy, the one every running copy of the app uses.
struct InstallGuard {
    var name = "", destinations: [String] = [], lives: [String] = [], writesHome = false

    static func usage(_ why: String? = nil) -> Outcome {
        Outcome(status: 2, err: (why.map { "install-guard: \($0)\n" } ?? "") + "usage: install-guard [--live PATH]... [--writes-home] NAME DEST...\n")
    }

    static func run(_ words: [String], _ world: World) -> Outcome {
        var guarded = InstallGuard(), at = 0
        loop: while at < words.count {
            switch words[at] {
            case "--live":
                guard at + 1 < words.count, !words[at + 1].isEmpty else { return usage("--live takes a folder") }
                guarded.lives.append(words[at + 1])
                at += 2
            case "--writes-home": guarded.writesHome = true; at += 1
            case "--": at += 1; break loop
            case let word where word.hasPrefix("-"): return usage("unknown option '\(word)'")
            default: break loop
            }
        }
        guard words.count - at >= 2 else { return usage("takes what is installed, then each folder it writes into") }
        (guarded.name, guarded.destinations) = (words[at], Array(words[(at + 1)...]))
        guard !guarded.destinations.contains("") else { return usage("an empty destination (is a setting unset?)") }
        // Claude Code marks every shell it runs; a person's own terminal isn't marked.
        guard world.setting("CLAUDECODE") != nil else { return Outcome(status: 0) }
        let problems = guarded.problems(home: world.environment["HOME"] ?? "", account: Home.account(world), folder: world.folder)
        guard !problems.isEmpty else { return Outcome(status: 0) }
        return Outcome(status: 1, err: "install-guard: an agent can't install \(guarded.name) over its live install:\n" + problems.map { "  - \($0)\n" }.joined()
            + "Every running copy uses the live install. Install the checkout through its update command's --local instead, or point every destination (and HOME, for an install that writes under it) at scratch folders.\n")
    }

    /// PATH as the filesystem sees it: ~ for HOME, a relative path from FOLDER, links resolved as far as it
    /// exists, and the rest, which the install would make, with . and .. taken by hand.
    static func resolve(_ path: String, home: String, folder: String) -> String {
        let whole = path == "~" ? home : path.hasPrefix("~/") ? "\(home)/\(path.dropFirst(2))" : path.hasPrefix("/") ? path : "\(folder)/\(path)"
        var out = "/"
        for part in whole.split(separator: "/") where part != "." {
            if part == ".." { out = (out as NSString).deletingLastPathComponent; continue }
            out = out == "/" ? "/\(part)" : "\(out)/\(part)"
            var about = stat()
            if stat(out, &about) == 0, about.st_mode & S_IFMT == S_IFDIR, let real = realpath(out, nil) { out = String(cString: real); free(real) }
        }
        return out
    }

    /// Why each destination is refused: it is a live folder, is inside one, or holds one. ~/.local/bin, where
    /// every app's binaries are linked, always is one. One under HOME, however it is written, is live under
    /// this ACCOUNT's own home too, so a sandboxed HOME hides no destination spelled out as the real one.
    func problems(home: String, account: String?, folder: String) -> [String] {
        func real(_ path: String) -> String { Self.resolve(path, home: home, folder: folder) }
        var live: [String] = []
        for given in ["~/.local/bin"] + lives {
            let rest = given == "~" || given == home ? "." : given.hasPrefix("~/") ? String(given.dropFirst(2)) : given.hasPrefix("\(home)/") ? String(given.dropFirst(home.count + 1)) : nil
            let spelled = rest.map { rest in ([home] + (account.map { [$0] } ?? [])).map { "\($0)/\(rest)" } } ?? [given]
            for path in spelled.map(real) where !live.contains(path) { live.append(path) }
        }
        var problems: [String] = []
        for given in destinations {
            let place = real(given)
            for live in live {
                if place == live { problems.append("\(given) is the live install at \(live)") }
                else if place.hasPrefix("\(live)/") { problems.append("\(given) is inside the live install at \(live)") }
                else if place == "/" || live.hasPrefix("\(place)/") { problems.append("\(given) holds the live install at \(live)") }
            }
        }
        if writesHome, account.map({ real(home) == real($0) }) ?? true { problems.append("HOME is \(home), this account's own home, and the install writes under it") }
        return problems
    }
}
