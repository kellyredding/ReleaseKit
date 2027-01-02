import Darwin
import Foundation

/// A commit and its tree's id, as a clean checkout is on them.
struct GateTree: Equatable {
    var commit: String, tree: String

    /// "COMMIT TREE", or nil for any other words.
    init?(_ words: String) {
        let ids = words.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard ids.count == 2, ids.allSatisfy({ $0.utf8.count == 40 && $0.utf8.allSatisfy { $0.isDigit || (0x61...0x66).contains($0) } }) else { return nil }
        (commit, tree) = (ids[0], ids[1])
    }
    init(commit: String, tree: String) { (self.commit, self.tree) = (commit, tree) }
    var words: String { "\(commit) \(tree)" }

    /// ROOT's, when its tree is clean: nothing git status lists, new files included, whatever the person's
    /// git settings show, and no file git was told to overlook. Nil where it isn't, or git couldn't say.
    static func clean(_ git: Git) -> GateTree? {
        // Asked first, as every make asks this and a tree being worked on has changes.
        guard git.answer(["status", "--porcelain", "--untracked-files=normal"]) == [] else { return nil }
        guard let files = git.lines(Git.everyFile), Git.overlooked(files).isEmpty else { return nil }
        return git.lines(["rev-parse", "HEAD^{commit}", "HEAD^{tree}"]).flatMap { GateTree($0.joined(separator: " ")) }
    }
}

/// What a gate's record says (README.md, "A gate's record"): written when a gate passes on a clean tree, and
/// trusted for that exact tree, so a package, a release or a full check needn't run the gate again. One named
/// full-check says a whole run of it ended well, its install test and keychain guard too, which belong to no
/// gate.
struct GateRecord: Equatable {
    /// What one is trusted for beside its tree.
    enum By: String { case tree
        /// A gate that reads more than the tree (RK_GATE_BY_COMMIT), or a check inside the build.
        case commit
    }

    var gate: String
    var at: GateTree
    var by = By.tree
    /// vendor/ReleaseKit/VERSION's two lines.
    var kit: String
    /// The gates of the full check that wrote it, every one the app has lists for; none for the gate alone.
    var held: [String] = []
    /// The targets the gate ran, which it vouches for too.
    var covers: [String] = []
    /// Seconds since 1970.
    var passed: Int
    /// bin/package --toolchain's lines.
    var toolchain: String

    static func isName(_ word: String) -> Bool {
        let bytes = Bytes(word.utf8)
        guard let first = bytes.first, first.isDigit || first.isLetter else { return false }
        return bytes.allSatisfy { $0.isWordByte || $0 == 0x2E || $0 == 0x2D }
    }

    /// A full check's has a place of its own, so neither is written over the other's.
    static let full = "+full"
    var file: String { held.isEmpty ? gate : gate + Self.full }

    var text: String {
        (["ReleaseKit gate record 3", "gate \(gate)", "tree \(at.tree)", "commit \(at.commit)", "trusted by \(by.rawValue)", "kit \(kit)",
          "written by \(held.isEmpty ? "the gate alone" : "a full check of \(held.joined(separator: " "))")",
          "covers \(covers.joined(separator: " "))", "passed \(passed)", "toolchain", toolchain].joined(separator: "\n")) + "\n"
    }

    /// Nil for a file named FILE that isn't one, whole and of this form.
    init?(file: String, text: String) {
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        func after(_ word: String, _ at: Int) -> String? { lines[at].hasPrefix(word + " ") ? String(lines[at].dropFirst(word.count + 1)) : nil }
        let full = file.hasSuffix(Self.full), gate = full ? String(file.dropLast(Self.full.count)) : file
        guard lines.count >= 10, Self.isName(gate), lines[0] == "ReleaseKit gate record 3", lines[1] == "gate \(gate)", lines[9] == "toolchain",
              let tree = after("tree", 2), let commit = after("commit", 3), let at = GateTree("\(commit) \(tree)"),
              let by = after("trusted by", 4).flatMap(By.init), let kit = after("kit", 5), let wrote = after("written by", 6),
              lines[7].hasPrefix("covers"), let when = after("passed", 8), when.utf8.count < 16, when.utf8.allSatisfy(\.isDigit), let passed = Int(when) else { return nil }
        let held = wrote.hasPrefix("a full check of ") ? Names.words(String(wrote.dropFirst(16))) : []
        guard full ? !held.isEmpty : wrote == "the gate alone" else { return nil }
        self.init(gate: gate, at: at, by: by, kit: kit, held: held, covers: Names.words(String(lines[7].dropFirst(6))), passed: passed,
                  toolchain: lines[10...].joined(separator: "\n"))
    }

    init(gate: String, at: GateTree, by: By = .tree, kit: String, held: [String] = [], covers: [String] = [], passed: Int, toolchain: String) {
        (self.gate, self.at, self.by, self.kit, self.held, self.covers, self.passed, self.toolchain) = (gate, at, by, kit, held, covers, passed, toolchain)
    }

    /// Whether it says TARGET passed on what is there now.
    func holds(_ target: String, _ now: GateNow, since: Int = 0, full: Bool = false) -> Bool {
        // No kit or toolchain is one that couldn't be read, never the one a record holds.
        !now.kit.isEmpty && !now.toolchain.isEmpty && at.tree == now.at.tree && (by == .tree || at.commit == now.at.commit)
            && kit == now.kit && toolchain == now.toolchain && passed >= since && (!full || !held.isEmpty)
            && (target == gate || covers.contains(target))
    }
}

/// What a record has to be for: the clean tree, the kit and this machine's toolchain.
struct GateNow: Equatable {
    var at: GateTree, kit: String, toolchain: String

    /// The kit SCRIPTS belongs to, as its VERSION names it (tag and commit), or "unvendored" outside an app.
    static func kit(_ scripts: String) -> String {
        let lines = ((try? Files.read("\(scripts)/../VERSION")).map { RawText.decode($0) } ?? "").components(separatedBy: "\n")
        func line(_ at: Int, _ none: String) -> String { lines.count > at ? Names.words(lines[at]).joined(separator: " ").nonEmpty ?? none : none }
        return "\(line(0, "unvendored")) \(line(1, "-"))"
    }
}

extension String { var nonEmpty: String? { isEmpty ? nil : self } }

/// Where the records are kept, outside every checkout: each one file of trees/TREE, and all of it this user's
/// alone, or nothing there is trusted or written. Folders of commits, where records once went, are never read.
struct GateStore {
    let folder: String
    /// Each process above this one, and when it began.
    var above: () -> [pid_t: time_t] = { Lock.processes(above: getpid()) }

    init(home: String?) { folder = "\(home ?? "/nowhere")/Library/Caches/ReleaseKit/gate-records" }

    private func folder(of tree: GateTree) -> String { "\(folder)/trees/\(tree.tree)" }
    private func folders(_ tree: GateTree) -> [String] { [(folder as NSString).deletingLastPathComponent, folder, "\(folder)/trees", folder(of: tree)] }

    /// Each is there, no link, this user's, and neither its group nor anyone else may write it.
    static func isPrivate(_ paths: [String]) -> Bool {
        !paths.isEmpty && paths.allSatisfy { path in
            var about = stat()
            return lstat(path, &about) == 0 && about.st_mode & S_IFMT != S_IFLNK && about.st_uid == geteuid() && about.st_mode & 0o022 == 0
        }
    }

    private func names(_ tree: GateTree) -> [String] {
        guard Self.isPrivate(folders(tree)) else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder(of: tree))) ?? []).sorted()
    }
    private func record(_ tree: GateTree, _ file: String, as name: String) -> GateRecord? {
        let path = "\(folder(of: tree))/\(file)"
        guard Self.isPrivate([path]), let text = try? Files.read(path) else { return nil }
        return GateRecord(file: name, text: RawText.decode(text))
    }

    /// Every record there for the tree, by its file's name.
    func records(_ tree: GateTree) -> [(file: String, record: GateRecord)] {
        names(tree).compactMap { name in name.hasPrefix(".") ? nil : record(tree, name, as: name).map { (name, $0) } }
    }

    /// The commit TARGET passed on, by a record that holds for it here and now: one it was written for, or one
    /// that covers it. With FULL, only one a full check wrote. OWN, TARGET itself asks, as it begins: where its
    /// record holds it isn't run, so that record stays. Any other that asks may be a part of what runs, whose
    /// failure would then leave it there.
    func trusted(_ target: String, _ now: GateNow, since: Int = 0, full: Bool = false, own: Bool = false) -> String? {
        if own { keep(now.at) { ($0 == target || $0 == target + GateRecord.full) && $1.holds(target, now, since: since, full: full) } }
        return records(now.at).first { $0.record.holds(target, now, since: since, full: full) }?.record.at.commit
    }

    // MARK: - A check that runs

    /// The records a check put by as it began are named for the process it runs in, until it passes.
    private struct Begun {
        let process: pid_t, name: String
        static let mark = ".begun."
        init?(_ file: String) {
            guard file.hasPrefix(Self.mark), case let words = file.dropFirst(Self.mark.count).split(separator: ".", maxSplits: 1), words.count == 2,
                  let process = pid_t(words[0]) else { return nil }
            (self.process, name) = (process, String(words[1]))
        }
        static func file(_ name: String, _ process: pid_t) -> String { "\(mark)\(process).\(name)" }
    }

    /// Takes away the records of the GATES that are about to run on TREE in PROCESS, a full check's of them
    /// too, so an earlier pass never stays on record after a failure. What takes them again is `kept`.
    func begin(_ gates: [String], _ tree: GateTree, process: pid_t) throws {
        // First, as a make goes on to run them whatever this comes to.
        note(gates, tree)
        for name in names(tree) where gates.contains(name) || gates.contains(where: { name == $0 + GateRecord.full }) {
            let path = "\(folder(of: tree))/\(name)", aside = "\(folder(of: tree))/\(Begun.file(name, process))"
            guard rename(path, aside) == 0 || (errno == ENOENT || unlink(path) == 0) else {
                throw Refusal("the record that \(name) passed on this tree before couldn't be taken away")
            }
            // Its place in time is now, which tells this process from an earlier one of the same number.
            utimes(aside, nil)
        }
    }

    // MARK: - What has run since

    private static let ran = ".ran."
    /// A gate may leave no record however it ends, so where a release watches, that it ran is noted. Where that
    /// can't be, no one watches any more.
    private func note(_ gates: [String], _ tree: GateTree) {
        guard access(watched(tree), F_OK) == 0, Self.isPrivate(folders(tree)) else { return }
        for gate in gates where GateRecord.isName(gate) && !Self.touch("\(folder(of: tree))/\(Self.ran)\(gate)") { unlink(watched(tree)) }
    }
    private func watched(_ tree: GateTree) -> String { "\(folder(of: tree))/.watched" }
    private static func touch(_ path: String) -> Bool {
        let file = open(path, O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { return false }
        defer { close(file) }
        return futimes(file, nil) == 0
    }

    /// From now on each gate that begins on TREE is noted, for a release that holds an archive to what it ran.
    func watch(_ tree: GateTree) throws {
        try makeFolders(tree)
        guard Self.touch(watched(tree)) else { throw Refusal("couldn't write in \(folder(of: tree))") }
    }
    /// When GATE last began on TREE, in seconds since 1970; nil where it hasn't since TREE was watched, and no
    /// end of time where it isn't watched, so no one knows.
    func began(_ gate: String, _ tree: GateTree) -> Double? {
        var about = stat()
        guard Self.isPrivate(folders(tree) + [watched(tree)]) else { return .infinity }
        guard lstat("\(folder(of: tree))/\(Self.ran)\(gate)", &about) == 0 else { return errno == ENOENT ? nil : .infinity }
        return Double(about.st_mtimespec.tv_sec) + Double(about.st_mtimespec.tv_nsec) / 1e9
    }

    /// Puts back those that a process above this one put by, as WANTED says of each: a check that wasn't run
    /// after all, as its record held, or a full check's once the gate has passed alone.
    func keep(_ tree: GateTree, _ wanted: (String, GateRecord) -> Bool) {
        let files = names(tree).filter { $0.hasPrefix(Begun.mark) }
        guard !files.isEmpty, case let above = above() else { return }
        for file in files {
            guard let begun = Begun(file), let began = above[begun.process] else { continue }
            let path = "\(folder(of: tree))/\(file)", place = "\(folder(of: tree))/\(begun.name)"
            var about = stat()
            guard lstat(path, &about) == 0, about.st_mtimespec.tv_sec + 2 >= began, let record = record(tree, file, as: begun.name),
                  wanted(begun.name, record) else { continue }
            if access(place, F_OK) != 0 { rename(path, place) }
        }
    }

    private func makeFolders(_ tree: GateTree) throws {
        let folders = folders(tree)
        try? FileManager.default.createDirectory(atPath: (folders[0] as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        // One by one, as each is made only in one that is this user's, and the one that isn't is named.
        for folder in folders {
            mkdir(folder, 0o700)
            guard Self.isPrivate([folder]) else { throw Refusal("\(folder) isn't this user's alone") }
        }
    }

    // MARK: - One that passed

    /// By rename, in folders made this user's alone. A full check's, which vouches for more, takes the gate's
    /// own away. Folders of trees, or of commits from before, untouched for 30 days go.
    func write(_ record: GateRecord) throws {
        guard !Names.words(record.kit).isEmpty, !Names.words(record.toolchain).isEmpty else { throw Refusal("the kit's version or this machine's toolchain couldn't be read") }
        try makeFolders(record.at)
        let folder = folder(of: record.at), place = "\(folder)/\(record.file)"
        // As mktemp does it: 600, whatever umask says.
        var template = Array("\(folder)/.\(record.gate).XXXXXX".utf8CString)
        let file = mkstemp(&template), made = String(cString: template)
        guard file >= 0 else { throw Refusal("couldn't write in \(folder)") }
        let bytes = RawText.encode(record.text)
        let written = bytes.withUnsafeBytes { Darwin.write(file, $0.baseAddress!, $0.count) } == bytes.count
        guard close(file) == 0, written, rename(made, place) == 0 else {
            unlink(made)
            throw Refusal("couldn't write \(place)")
        }
        if !record.held.isEmpty { unlink("\(folder)/\(record.gate)") }
        utimes(folder, nil)
        sweep()
    }

    /// The records of TREE that are trusted here, in the store of another home as well: an install test's
    /// sandbox, whose package then holds each to what it is for, as it would at the real one.
    func lend(_ tree: String, to other: GateStore) throws {
        let at = GateTree(commit: "", tree: tree), manager = FileManager.default, names = names(at).filter { !$0.hasPrefix(".") }
        guard !names.isEmpty else { return }
        try? manager.createDirectory(atPath: ((other.folder as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        for folder in other.folders(at) where mkdir(folder, 0o700) != 0 && errno != EEXIST { throw Refusal("\(folder) couldn't be made") }
        for name in names {
            let path = "\(folder(of: at))/\(name)", gate = name.hasSuffix(GateRecord.full) ? String(name.dropLast(GateRecord.full.count)) : name
            guard GateRecord.isName(gate), Self.isPrivate([path]), Choices.isFile(path) else { continue }
            try? manager.copyItem(atPath: path, toPath: "\(other.folder(of: at))/\(name)")
        }
    }

    private func sweep() {
        let old = time(nil) - 30 * 86400
        for under in ["\(folder)/trees", folder] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: under)) ?? [] where under != folder || name != "trees" {
                var about = stat()
                guard lstat("\(under)/\(name)", &about) == 0, about.st_mode & S_IFMT == S_IFDIR, about.st_mtimespec.tv_sec < old else { continue }
                try? FileManager.default.removeItem(atPath: "\(under)/\(name)")
            }
        }
    }
}

/// What the app's checks and build depend on beyond the commit, one fact a line: macOS, Xcode's folder,
/// TOOLCHAINS, the SDK, swift, and each of the app's RK_TOOLS, then each tool the kit itself runs a gate with
/// and shellcheck, where the app leaves it out.
enum Toolchain {
    /// What a build's preflight needs too. shellcheck isn't among them, as a machine that only builds needs none.
    static let kits = ["make"]

    static func lines(tools: [String], _ world: World) -> String {
        // Side by side, as each is a program to wait for.
        let asked = [["sw_vers"], ["xcode-select", "-p"], ["xcrun", "--show-sdk-path"], ["xcrun", "--show-sdk-build-version"], ["swift", "--version"]]
        var said = [String](repeating: "", count: asked.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: asked.count) { at in
            let answer = world.program(asked[at], nil)
            let text = RawText.decode(answer?.out ?? []).trimmingCharacters(in: .newlines)
            lock.withLock { said[at] = text }
        }
        func first(_ text: String) -> String { text.components(separatedBy: "\n")[0] }
        func macOS(_ name: String) -> String {
            said[0].components(separatedBy: "\n").first { $0.hasPrefix("\(name):") }.map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) } ?? ""
        }
        var lines = ["macos \(macOS("ProductVersion")) \(macOS("BuildVersion"))", "developer-dir \(world.setting("DEVELOPER_DIR") ?? said[1])",
                     "toolchains \(world.setting("TOOLCHAINS") ?? "-")", "sdk \(said[2]) \(said[3])", "swift \(first(said[4]))"]
        var seen: Set<String> = []
        for tool in tools + kits + ["shellcheck"] where seen.insert(tool).inserted { lines.append("tool \(tool) \(place(tool, world.environment["PATH"] ?? ""))") }
        return lines.joined(separator: "\n")
    }

    /// Where it resolves, links followed, with that file's size and time; "none" for one that isn't there.
    private static func place(_ tool: String, _ path: String) -> String {
        guard let found = tool.contains("/") ? (access(tool, X_OK) == 0 ? tool : nil) : Programs.find(tool, path: path), found.hasPrefix("/") else { return "none" }
        let real = realpath(found, nil).map { real -> String in defer { free(real) }; return String(cString: real) } ?? found
        var about = stat()
        return "\(real) \(lstat(real, &about) == 0 ? "\(about.st_size) \(about.st_mtimespec.tv_sec)" : "none")"
    }
}
