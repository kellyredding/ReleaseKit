import Foundation

/// git, asked about one repository, whatever the person's settings say and running no hook.
struct Git {
    /// Each call starts one git: its words, and its input.
    typealias Run = ([String], Bytes?) -> Answer?
    let run: Run

    init(run: @escaping Run) { self.run = run }

    /// The real one, in FOLDER. A push sends the commits themselves, never what `git replace` or a
    /// graft shows here.
    init(in folder: String, environment: [String: String]) {
        var environment = environment
        for name in ["GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR"] { environment[name] = nil }
        environment["GIT_NO_REPLACE_OBJECTS"] = "1"
        environment["GIT_GRAFT_FILE"] = "/dev/null"
        environment["LC_ALL"] = "C"
        let settled = environment, path = Programs.find("git", path: environment["PATH"] ?? "/usr/bin:/bin")
        run = { words, input in
            guard let path else { return nil }
            return Programs.run(path, ["-c", "core.quotePath=false", "-c", "diff.suppressBlankEmpty=false", "-c", "i18n.logOutputEncoding=UTF-8",
                                       "-c", "core.hooksPath=/dev/null"] + words,
                                environment: settled, in: folder, input: input.map { .bytes($0) } ?? .nothing)
        }
    }

    /// What it printed, or nil when it failed in any way.
    func answer(_ words: [String], input: Bytes? = nil) -> Bytes? {
        guard let answer = run(words, input), answer.status == 0 else { return nil }
        return answer.out
    }

    /// The same as lines of text.
    func lines(_ words: [String], input: Bytes? = nil) -> [String]? {
        guard let bytes = answer(words, input: input) else { return nil }
        var lines: [String] = []
        bytes.eachLine { lines.append(RawText.decode($0)) }
        return lines
    }

    /// Asks for every file git has here, each after a letter for how it has it.
    static let everyFile = ["ls-files", "-v", "--", ":/"]
    /// Those of its LINES that git was told to overlook (assume-unchanged, skip-worktree): its status never says
    /// that one was changed, so a tree that holds one can't be said to be clean.
    static func overlooked(_ lines: [String]) -> [String] { lines.filter { !$0.hasPrefix("H ") }.map { String($0.dropFirst(2)) } }

    /// Each object by its id, whole, in the order asked: a commit's, a tag's or a file's type and bytes.
    func objects(_ ids: [String]) -> [(type: String, bytes: ArraySlice<UInt8>)]? {
        guard !ids.isEmpty else { return [] }
        guard let all = answer(["cat-file", "--batch"], input: Bytes((ids.joined(separator: "\n") + "\n").utf8)) else { return nil }
        var found: [(String, ArraySlice<UInt8>)] = [], at = 0
        for id in ids {
            guard let end = all[at...].firstIndex(of: 0x0A) else { return nil }
            let words = String(decoding: all[at..<end], as: UTF8.self).split(separator: " ")
            guard words.count == 3, words[0].hasPrefix(id) || id.contains("^"), let size = Int(words[2]),
                  end + 1 + size < all.count, all[end + 1 + size] == 0x0A else { return nil }
            found.append((String(words[1]), all[(end + 1)..<(end + 1 + size)]))
            at = end + 2 + size
        }
        return at == all.count ? found : nil
    }
}

/// Where a repository is, asked of git once.
struct Repository {
    let root: String
    /// Its own folder, real, and where it keeps objects, the index being used and its own one.
    let folder: String, objects: String, index: String
    let shallow: Bool
    /// Whether a merge is being finished.
    let merging: Bool
    var ownIndex: String { "\(folder)/index" }

    /// The one ROOT is the top of. A hook is given GIT_DIR, which must be that one's.
    init(at root: String, git: Git, told: String?) throws {
        guard let lines = git.lines(["rev-parse", "--absolute-git-dir", "--show-cdup", "--is-inside-work-tree", "--is-shallow-repository",
                                     "--git-path", "objects", "--git-path", "index", "--git-path", "MERGE_HEAD"]) else {
            throw Refusal("it isn't in a git repository")
        }
        // In .git, where a lone copy may be, git gives --show-cdup no line at all.
        guard lines.count == 7, lines[1].isEmpty, lines[2] == "true" else {
            throw Refusal("it isn't in a folder at the top of its repository")
        }
        func whole(_ path: String) -> String { path.hasPrefix("/") ? path : "\(root)/\(path)" }
        self.root = root
        (folder, shallow) = (lines[0], lines[3] == "true")
        (objects, index, merging) = (whole(lines[4]), whole(lines[5]), access(whole(lines[6]), F_OK) == 0)
        guard let told, !told.isEmpty else { return }
        guard let real = realpath(whole(told), nil) else { throw Self.another }
        defer { free(real) }
        guard String(cString: real) == folder || Self.same(whole(told), folder) else { throw Self.another }
    }
    private static let another = Refusal("git is working on another repository than this script's")

    /// The same file or folder, by whichever name.
    static func same(_ one: String, _ other: String) -> Bool {
        var first = stat(), second = stat()
        return stat(one, &first) == 0 && stat(other, &second) == 0 && first.st_ino == second.st_ino && first.st_dev == second.st_dev
    }

    /// The branch HEAD is on, or nil for none. Read from git's own file where that says it plainly.
    func branch(_ git: Git) throws -> String? {
        let unread = Refusal("git couldn't say which branch this is")
        var link = stat()
        if lstat("\(folder)/HEAD", &link) == 0, link.st_mode & S_IFMT == S_IFREG, let text = try? Files.read("\(folder)/HEAD") {
            let head = RawText.decode(text).trimmingCharacters(in: .newlines)
            if head.utf8.count >= 40, head.utf8.allSatisfy({ $0.isDigit || (0x61...0x66).contains($0) }) { return nil }
            let prefix = "ref: refs/heads/"
            if head.hasPrefix(prefix), !head.hasSuffix(".invalid") {
                // A branch can be only another name for main.
                let common = (try? Files.read("\(folder)/commondir")).map { RawText.decode($0).trimmingCharacters(in: .newlines) }
                let at = common.map { $0.hasPrefix("/") ? $0 : "\(folder)/\($0)" } ?? folder
                let name = String(head.dropFirst(prefix.count))
                let itself = (try? Files.read("\(at)/refs/heads/\(name)")) ?? []
                if !itself.begins("ref:") { return name }
            }
        }
        guard let answer = git.run(["symbolic-ref", "--quiet", "--short", "HEAD"], nil) else { throw unread }
        if answer.status == 1 { return nil }
        let name = RawText.decode(answer.out).trimmingCharacters(in: .newlines)
        guard answer.status == 0, !name.isEmpty else { throw unread }
        return name
    }
}

enum Files {
    /// A regular file's bytes, whole.
    static func read(_ path: String) throws -> Bytes {
        // A pipe by that name would wait for someone to write to it.
        let file = open(path, O_RDONLY | O_NONBLOCK)
        guard file >= 0 else { throw CocoaError(.fileReadUnknown) }
        defer { close(file) }
        var about = stat()
        guard fstat(file, &about) == 0, about.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileReadUnknown) }
        return try rest(of: file, about: Int(about.st_size))
    }

    /// All that is left to read there.
    static func rest(of file: Int32, about size: Int = 0) throws -> Bytes {
        var bytes = Bytes()
        bytes.reserveCapacity(size + 1)
        var piece = Bytes(repeating: 0, count: 1 << 16)
        while true {
            let count = Darwin.read(file, &piece, piece.count)
            if count == 0 { return bytes }
            if count < 0 { if errno == EINTR { continue }; throw CocoaError(.fileReadUnknown) }
            bytes.append(contentsOf: piece[0..<count])
        }
    }
}
