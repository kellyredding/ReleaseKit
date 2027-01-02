import Foundation

/// The app's choices: releasekit.conf at its root, optional, one KEY=VALUE a line, with # comments and
/// blank lines. Each is one of a few values ReleaseKit knows; an app's names, paths and lists are RK_
/// variables its scripts set instead. README.md, "Settings and hooks", lists each.
struct Choices: Equatable {
    enum Key: String, CaseIterable {
        case installer, wrapped, hardened_runtime, fetch, local_sign, git_hooks, main_commits

        /// Every value it takes, its default first.
        var takes: [String] {
            switch self {
            case .installer: ["assembled", "own"]
            case .wrapped: ["true", "false"]
            case .hardened_runtime: ["none", "bundles", "all"]
            case .fetch: ["gh", "curl"]
            case .local_sign: ["op", "auto"]
            case .git_hooks: ["kit", "none"]
            case .main_commits: ["refused", "allowed"]
            }
        }
    }

    /// The git hooks an app's .githooks/ holds (git_hooks=kit).
    static let gitHooks = ["pre-commit", "commit-msg", "pre-merge-commit", "pre-push"]

    private var lines: [String] = []

    init(text: Bytes = []) { text.eachLine { lines.append(RawText.decode($0)) } }

    /// Those of the app at ROOT. One with no file, or no ROOT, has each default.
    init(at root: String?) throws {
        guard let root, !root.isEmpty, Self.isFile("\(root)/releasekit.conf") else { self.init(); return }
        guard let text = try? Files.read("\(root)/releasekit.conf") else { throw Refusal("releasekit.conf couldn't be read") }
        self.init(text: text)
    }

    /// The last line's that sets it, whatever that is (`faults` says what it may be), or its default.
    subscript(key: Key) -> String {
        let set = lines.last { $0.hasPrefix("\(key.rawValue)=") }.map { String($0.dropFirst(key.rawValue.count + 1)) }
        return set.flatMap { $0.isEmpty ? nil : $0 } ?? key.takes[0]
    }

    /// Each line that isn't a setting and a value it takes, then what they all take; none where all are.
    func faults(who: String) -> [String] {
        let bad = lines.filter { line in
            if line.isEmpty || line.hasPrefix("#") { return false }
            guard let equals = line.firstIndex(of: "="), let key = Key(rawValue: String(line[..<equals])) else { return true }
            return !key.takes.contains(String(line[line.index(after: equals)...]))
        }
        guard !bad.isEmpty else { return [] }
        return bad.map { "\(who): releasekit.conf: not a setting: \($0)" }
            + ["\(who): it takes \(Key.allCases.map { "\($0.rawValue)=\($0.takes.joined(separator: "|"))" }.joined(separator: ", "))"]
    }

    static func isFile(_ path: String) -> Bool {
        var about = stat()
        return stat(path, &about) == 0 && about.st_mode & S_IFMT == S_IFREG
    }
}

/// What the app's names say, wherever its scripts set them.
enum Names {
    /// As bash splits an unquoted word, or `read -a` a line: none empty.
    static func words(_ text: String?) -> [String] {
        (text ?? "").unicodeScalars.split { " \t\n".unicodeScalars.contains($0) }.map { String($0) }
    }

    /// The app's name in words, the same everywhere: RK_DISPLAY_NAME, else RK_TOOL, else "this app".
    static func app(_ values: [String: String]) -> String {
        for name in ["RK_DISPLAY_NAME", "RK_TOOL"] { if let value = values[name], !value.isEmpty { return value } }
        return "this app"
    }

    /// The architectures RK_ARCHS lists (default arm64) as people know them: "Apple Silicon or Intel".
    static func archs(_ list: String?) throws -> String {
        let archs = words(list.flatMap { $0.isEmpty ? nil : $0 } ?? "arm64")
        guard !archs.isEmpty else { throw Refusal("RK_ARCHS names no architecture") }
        return try archs.map { arch in
            switch arch {
            case "arm64": "Apple Silicon"
            case "x86_64": "Intel"
            default: throw Refusal("RK_ARCHS takes arm64 and x86_64, not \(arch)")
            }
        }.joined(separator: " or ")
    }
}

/// Where the app is that the scripts in SCRIPTS are vendored into.
struct AppRoot {
    let scripts: String
    private static let vendored = "/vendor/ReleaseKit/scripts"

    /// The app they are in; nil in ReleaseKit's own checkout, which is no app's.
    var around: String? { scripts.hasSuffix(Self.vendored) ? String(scripts.dropLast(Self.vendored.count)) : nil }

    /// The app whose settings count: RK_ROOT when set, else the one these scripts are in, never the
    /// working directory's.
    func root(told: String?) -> String? { told.flatMap { $0.isEmpty ? nil : $0 } ?? around }

    /// PATH, a file of the app's that its settings name: under its root unless it is whole, and under the
    /// working directory only in ReleaseKit's own checkout.
    func path(_ path: String, told: String?, folder: String) -> String { path.hasPrefix("/") ? path : "\(root(told: told) ?? folder)/\(path)" }

    /// Refuses an RK_ROOT that is another folder than the app's own where the app shares its repository,
    /// whose one copy of ReleaseKit it reaches by a link: the other app beside it would lend its name, its
    /// certificate and its choices to what is signed. An app with a repository to itself has no link, and
    /// its RK_ROOT is followed wherever it points.
    func held(told: String?) throws {
        guard let told, !told.isEmpty, let around else { return }
        var link = stat()
        guard lstat("\(around)/vendor/ReleaseKit", &link) == 0, link.st_mode & S_IFMT == S_IFLNK, !Repository.same(told, around) else { return }
        throw Refusal("RK_ROOT is \(told), but this is the ReleaseKit of the app in \(around), so nothing was signed: unset RK_ROOT.")
    }
}
