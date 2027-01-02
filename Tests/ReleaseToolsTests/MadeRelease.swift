import XCTest
@testable import ReleaseTools

/// A made-up app to release: its checkout is a real folder, and its shell, git, gh, make and bin/package
/// answer from what a case sets here. An archive is a file that names the folder it would unpack to.
final class MadeRelease: AppShell {
    typealias Said = (status: Int32, out: String)
    struct Shell: Error {}

    let root: String, home: String
    private let trees: String
    var values: [String: String]
    var hooks: [String: ([String]) throws -> Said] = [:]
    var environment: [String: String]
    private(set) var ended = false
    /// Each program and hook it was asked for, and all that was said.
    private(set) var asked: [String] = [], said = ""
    /// The same programs in the very words they were started with, each one's env in front.
    private(set) var started: [String] = []

    static let asset = "sample-tool-darwin-arm64.tar.gz", head = String(repeating: "a1", count: 20), other = String(repeating: "b2", count: 20), passed = String(repeating: "c3", count: 20)
    /// What an app once had a refusal end with, which none says now.
    static let tip = "The app's own tip."
    static let certificate = Bytes("a certificate".utf8), pin = Checksum.sha1(certificate)

    // What git, gh, make and the kit's records answer.
    var branch = "main", commit = head, origin = head, changes = "", tags: [String: String] = [:], message = "", pushed: Int32 = 0
    /// As git lists them, each with what it was told of it.
    var files = ["H VERSION", "H release-notes/v0.0.1.md", "H src/a.c"]
    var signedIn = true, release: Said = (1, "release not found"), missing: Set<String> = [], narrowed = "", listed: [String] = []
    /// The gates recorded, each with whether a full check wrote it.
    var records: [String: Bool] = ["check": false], make: [String: () -> Int32] = [:], makeSays = ""
    /// When make last began each gate since the tree was watched, and when its record is from, in seconds since 1970.
    var began: [String: Double] = [:], recordedAt: [String: Int] = [:], watched = true
    /// Whether the mark was there before the tree was watched, and a gate begun between the two is missed.
    private(set) var markedFirst = false
    var narrowFails = false, listsFail: String?, finds: Set<String> = [], disclosure: Int32 = 0
    /// What the package makes of the tree it starts with, and how it ends.
    var build: (String) throws -> Void = { _ in }, packages: Int32 = 0, signature: (String) -> String? = { _ in nil }
    /// Run as the program or hook whose words begin so is asked for.
    var before: [(words: String, run: () throws -> Void)] = []
    var typed: String?

    init(_ folder: String) throws {
        (root, home, trees) = ("\(folder)/app", "\(folder)/home", "\(folder)/trees")
        environment = ["HOME": home, "TMPDIR": "\(folder)/tmp", "RK_SANDBOX": "1", "RKT_SKIP_INSTALL_TEST": "1"]
        values = ["RK_TOOL": "sample-tool", "RK_REPO": "example/sample-tool", "RK_ASSET": Self.asset, "RK_IDENTITY": "Example Signing", "RK_BINARY_ID_PREFIX": "com.example.sample-tool",
                  "RK_MIN_MACOS": "14", "RK_RELEASE_GATES": "check", "RK_RELEASE_SHA1": Self.pin, "RK_PIN_WHERE": "RK_RELEASE_SHA1 in bin/lib/app.sh",
                  "RK_SIGNING_OP_ACCOUNT_VAR": "SAMPLE_ACCOUNT", "RK_SIGNING_OP_ITEM_VAR": "SAMPLE_ITEM", "SAMPLE_ACCOUNT": "example.1password.com", "SAMPLE_ITEM": "op://Vault/Item"]
        for name in ["NOT_APPROVED", "NOT_ON_MAIN", "DIRTY_TREE", "NOT_PUSHED", "NO_NOTES", "GH_SIGNED_OUT", "TAG_EXISTS", "MISSING_TOOL", "CHECK_FAILED", "SIGNING_FAILED"] { values["RK_TIP_\(name)"] = Self.tip }
        for path in [home, trees, "\(folder)/tmp"] { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
        for (path, text) in ["VERSION": "0.0.1\n", "release-notes/v0.0.1.md": "- The first release.\n", "releasekit.conf": "installer=own\n", "scripts/check-disclosure.app.sh": "a half",
                             "scripts/check-disclosure.sh": "a whole", "vendor/ReleaseKit/bin/assemble": "a program"] { try put(path, text) }
        chmod("\(root)/vendor/ReleaseKit/bin/assemble", 0o755)
        hooks["rk_approve"] = { _ in (0, "") }
    }
    func put(_ path: String, _ text: String) throws {
        let whole = "\(root)/\(path)"
        try FileManager.default.createDirectory(atPath: (whole as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: whole))
    }
    func drop(_ path: String) { try? FileManager.default.removeItem(atPath: "\(root)/\(path)") }
    func holds(_ path: String) -> Bool { access("\(root)/\(path)", F_OK) == 0 }
    func text(_ path: String) throws -> String { RawText.decode(try Files.read("\(root)/\(path)")) }

    /// Runs bin/release WORDS, and gives how it ended.
    @discardableResult
    func run(_ words: String...) throws -> Int32 {
        (asked, started, said, ended) = ([], [], "", false)
        // Each run is a shell of its own, and what it set goes with it.
        let given = values
        defer { values = given }
        var world = World.made(environment, folder: root)
        world.program = { [unowned self] words, folder in codesign(words, folder) }
        let release = Release(self, kit: "/kit", root: root, world: world, checks: .init(
            narrowed: { [unowned self] in
                if narrowFails { throw Stop("make couldn't be asked") }
                return narrowed.isEmpty ? nil : narrowed
            },
            listed: { [unowned self] in
                if let listsFail { throw Stop(listsFail) }
                return listed
            },
            records: { [unowned self] in
                asked.append("records")
                return { [unowned self] gate, since, full in records[gate].flatMap { since <= recordedAt[gate] ?? 0 || asked.contains("make full-check") ? ($0 || !full ? Self.passed : nil) : nil } }
            },
            run: { [unowned self] gates, _ in try gates.reduce(true) { try start(["make", $1]).status == 0 && $0 } },
            watch: { [unowned self] in (watched, markedFirst) = (true, holds("dist/.checked-commit")) },
            began: { [unowned self] gate in watched ? began[gate] : .infinity }),
            say: { [unowned self] in said += $0 }, complain: { [unowned self] in said += $0 })
        release.terminal = typed.map { typed in { [unowned self] prompt in said += prompt + "\n"; return typed } }
        return try release.run(words)
    }
    func line(_ text: String) -> Int? { said.components(separatedBy: "\n").firstIndex { $0.contains(text) } }
    func did(_ words: String) -> Bool { asked.contains { $0.hasPrefix(words) } }
    /// Nothing was tagged, pushed or published, and none of it was tried.
    var untouched: Bool { !did("git tag") && !did("git push") && !did("gh release create") && !did("gh release upload") }

    // MARK: - The shell

    func values(_ names: [String]) throws -> [String: String] { values.filter { names.contains($0.key) } }
    func set(_ name: String, _ value: String, exported: Bool) throws { values[name] = value }
    func unset(_ name: String) throws { values[name] = nil }
    func defines(_ hook: String) throws -> Bool { hooks[hook] != nil }
    /// A hook that ends its shell with this status, as an exit in it does.
    func ends(_ status: Int32, _ said: String = "") -> Said { ended = true; return (status == 0 ? 1 : status, said) }

    func run(_ hook: String, _ arguments: [String], _ place: AppHalf.Place, input: AppHalf.Stream, output: AppHalf.Stream, errors: AppHalf.Stream) throws -> Int32 {
        let (status, out) = try start([hook] + arguments)
        switch output {
        case .file("/dev/null"): break
        case .file(let path): try Data(out.utf8).write(to: URL(fileURLWithPath: path))
        default: said += out
        }
        return status
    }

    private func start(_ given: [String]) throws -> Said {
        started.append(given.joined(separator: " "))
        var words = given
        // What a sh stands in front of.
        if words[0] == "/bin/sh" {
            if words[5] == "env" {
                let answer = try start(Array(words[5...]))
                try Data(answer.out.utf8).write(to: URL(fileURLWithPath: words[4]))
                return answer
            }
            if let at = words.firstIndex(of: "bash") { words = Array(words[at...]) } else { words = [words[6], "--sign", "op", "--out", words[7], "run", words[4], words[5]] }
        }
        while words[0] == "env" || words[0].contains("=") || words[0] == "-u" { words.removeFirst(words[0] == "-u" ? 2 : 1) }
        let shown = words.joined(separator: " ").replacingOccurrences(of: "\(root)/", with: "").replacingOccurrences(of: "--no-print-directory ", with: "")
        asked.append(shown)
        if let at = before.firstIndex(where: { shown.hasPrefix($0.words) }) { try before.remove(at: at).run() }
        if let hook = hooks[words[0]] { return try hook(Array(words.dropFirst())) }
        let rest = Array(words.dropFirst())
        switch (words[0] as NSString).lastPathComponent {
        case "rk_approval_source_load", "cd": return (0, "")
        case "command": return (missing.contains(rest.last!) ? 1 : 0, "")
        case "git": return git(rest)
        case "gh": return gh(rest)
        case "du": return (0, "4.0K\tx\n")
        case "bash" where shown.contains("vendor-check.sh"): return (disclosure, "")
        case "bash":
            let what = rest.count > 2 ? (rest[2] as NSString).lastPathComponent : "files"
            return finds.contains(what) ? (1, "FAILED: \(what) looks private.\n") : (0, "private details: looked at \(what)\nclean\n")
        case "make":
            let target = rest.last!
            if rest.contains("-n") { return (missing.contains(target) ? 2 : 0, "") }
            return (make[target]?() ?? 0, makeSays)
        case "package":
            guard rest.contains("--sign") else { return (0, "") }
            return try package(to: rest[3])
        case "tar":
            try FileManager.default.copyItem(atPath: RawText.decode(try Files.read(rest[1])).components(separatedBy: "\n")[0], toPath: "\(rest[3])/sample-tool")
            return (0, "")
        case "sample-tool": return (0, "\(try toolSays(words[0]))\n")
        case "sample-copy": return (0, "sample-copy 0.0.1\n")
        default: throw Shell()
        }
    }
    /// What a program of the archive's prints is beside it, where a case changes it.
    private func toolSays(_ path: String) throws -> String { (try? Files.read("\(path).says")).map { RawText.decode($0) } ?? "sample-tool 0.0.1" }

    private func git(_ words: [String]) -> Said {
        switch words.joined(separator: " ") {
        case "rev-parse --abbrev-ref HEAD": return (0, "\(branch)\n")
        case "status --porcelain --untracked-files=normal": return (missing.contains("git status") ? 1 : 0, changes)
        case "ls-files -v -- :/": return (missing.contains("git ls-files") ? 128 : 0, files.map { $0 + "\n" }.joined())
        case "rev-parse HEAD": return (0, missing.contains("git rev-parse") ? "" : "\(commit)\n")
        case "rev-parse origin/main": return (0, missing.contains("git rev-parse") ? "" : "\(origin)\n")
        case "rev-parse -q --verify refs/tags/v0.0.1^{commit}": return tags["here"].map { (0, "\($0)\n") } ?? (1, "")
        case let said where said.hasPrefix("ls-remote"): return (pushed, "")
        case let said where said.hasPrefix("for-each-ref"): return (0, message)
        case let said where said.hasPrefix("tag -a"):
            message = (try? Files.read(words[4])).map { RawText.decode($0) } ?? ""
            tags["here"] = words[5]
            return (0, "")
        case "push -q origin v0.0.1": tags["origin"] = tags["here"]; return (missing.contains("git push") ? 1 : 0, "")
        case "fetch -q origin main --tags": return (missing.contains("git fetch") ? 128 : 0, "")
        default: return (129, "git: \(words)\n")
        }
    }

    /// What was uploaded, by name, as gh read it.
    private(set) var uploaded: [String: Bytes] = [:], notes = ""
    private func gh(_ words: [String]) -> Said {
        switch words.prefix(2).joined(separator: " ") {
        case "auth status": return (signedIn ? 0 : 1, "")
        case "release view": return release
        default:
            if missing.contains("gh upload") { return (1, "gh: no answer\n") }
            for file in words where file.contains(Self.asset) { uploaded[(file as NSString).lastPathComponent] = try? Files.read(file) }
            if let at = words.firstIndex(of: "--notes-file") { notes = (try? Files.read(words[at + 1])).map { RawText.decode($0) } ?? "" }
            return (0, "")
        }
    }

    // MARK: - Its archive

    private var made = 0
    private func package(to folder: String) throws -> Said {
        guard packages == 0 else { return (packages, "bin/package: signing failed\n") }
        made += 1
        try archive(into: folder, build)
        return (0, "")
    }
    /// An archive of the app at its commit in FOLDER, as CHANGE leaves its files, with its checksum.
    @discardableResult
    func archive(into folder: String, _ change: (String) throws -> Void = { _ in }) throws -> String {
        let tree = "\(trees)/\(UUID().uuidString)"
        func put(_ path: String, _ bytes: Bytes) throws {
            try FileManager.default.createDirectory(atPath: ("\(tree)/\(path)" as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data(bytes).write(to: URL(fileURLWithPath: "\(tree)/\(path)"))
            chmod("\(tree)/\(path)", 0o755)
        }
        let viewer = Artifact("\(tree)/Sample Viewer.app")
        try put("bin/sample-tool", MadeProgram.slice())
        try put("Sample Viewer.app/Contents/MacOS/Sample Viewer", MadeProgram.slice())
        try put("Sample Viewer.app/Contents/Info.plist", Bytes(try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleExecutable": "Sample Viewer", "CFBundleIdentifier": "com.example.sample-tool.viewer"], format: .xml, options: 0)))
        try viewer.stamp(version: "0.0.1", commit: String(Self.head.prefix(12)))
        try put("VERSION", Bytes("0.0.1\n".utf8))
        let manifest = Manifest.Made(tree, viewer)
        try put("manifest.json", Bytes(manifest.text.utf8))
        try Self.list(tree)
        try put(FileList.signature, Bytes("a signature".utf8))
        try change(tree)
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let bytes = Bytes("\(tree)\n".utf8), sum = Checksum.sha256(bytes)
        try Data(bytes).write(to: URL(fileURLWithPath: "\(folder)/\(Self.asset)"))
        try Data("\(sum)  \(Self.asset)\n".utf8).write(to: URL(fileURLWithPath: "\(folder)/\(Self.asset).sha256"))
        return sum
    }
    /// The same in dist/, with the mark a dry run of its commit leaves.
    func checkedArchive(_ change: (String) throws -> Void = { _ in }) throws {
        drop("dist")
        try put("dist/.checked-commit", "\(Self.head) \(try archive(into: "\(root)/dist", change))\n")
    }
    /// The list bin/package would write of TREE as it is now.
    static func list(_ tree: String) throws {
        try Data(RawText.encode(FileList.text(tree, tool: "sample-tool", version: "0.0.1", commit: String(head.prefix(12))))).write(to: URL(fileURLWithPath: "\(tree)/\(FileList.name)"))
    }
    /// The manifest with NEW in place of OLD, and listed so, unless it is to be as no list says.
    static func edit(_ tree: String, _ old: String, _ new: String, listed: Bool = true) throws {
        let path = "\(tree)/manifest.json", text = RawText.decode(try Files.read(path))
        guard text.contains(old) else { throw Refusal("the manifest holds no \(old): \(text)") }
        try Data(text.replacingOccurrences(of: old, with: new).utf8).write(to: URL(fileURLWithPath: path))
        if listed { try list(tree) }
    }

    private func codesign(_ words: [String], _ folder: String?) -> Answer? {
        let path = words.last!
        if words.contains("--verify") { return Answer(status: signature(path) == "broken" ? 1 : 0) }
        if words.contains("--extract-certificates=cert") {
            try? Data(signature(path) == "another" ? Bytes("another".utf8) : Self.certificate).write(to: URL(fileURLWithPath: "\(folder!)/cert0"))
            return Answer()
        }
        let name = (path as NSString).lastPathComponent
        let id = Artifact.plist("\(path)/Contents/Info.plist", "CFBundleIdentifier") ?? "com.example.sample-tool.\(name == "sample-copy" ? "sample-tool" : name)"
        return Answer(said: Bytes("Executable=\(path)\nIdentifier=\(id)\nCodeDirectory v=20400 size=1 flags=0x0(none) hashes=1+1\nAuthority=Example Signing\nSealed=none\n".utf8))
    }
}

extension Manifest {
    /// The one bin/package writes for a made-up archive's files.
    static func Made(_ tree: String, _ viewer: Artifact) -> Manifest {
        var manifest = Manifest("{\n}\n")!
        let sum = (try? Checksum.sha256(file: "\(tree)/bin/sample-tool")) ?? ""
        manifest.fields = [text("version", "0.0.1"), text("commit", String(MadeRelease.head.prefix(12))), .init(name: "dirty", value: "false"), text("signing", "op"),
                           text("certificate_sha1", MadeRelease.pin)] + sums([.init(name: "sample-tool", value: sum)])
            + [text("archs", "arm64"), text("min_macos", "14"), versions([.init(name: "sample-tool", value: "0.0.1")])]
        manifest.bundles = [.init(name: viewer.name, identifier: "com.example.sample-tool.viewer", version: "0.0.1", sha256: (try? viewer.checksum()) ?? "")]
        return manifest
    }
}
