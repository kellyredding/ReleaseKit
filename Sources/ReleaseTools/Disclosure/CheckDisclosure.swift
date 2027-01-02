import Foundation

/// The check for private details (README.md, "Private details"): `releasekit check-disclosure ROOT …`,
/// started by scripts/disclosure-core.sh with what the app's half says.
///
/// It never says clean of what it didn't read: whatever can't be asked, read or searched ends it at 2.
/// Nothing it says holds a find, a listed word, a pattern or git's own words.
struct CheckDisclosure {
    /// What an app's half looks for.
    struct Half {
        var kinds: [[String]] = []
        var lists: [PrivateList.Entry] = []
        /// What it says to do about a find; nil where it says nothing, and FAILED where saying it failed.
        var advice: String?
        var adviceFailed = false
        /// Whether there is a half at all: a release's archive is searched without one too.
        var isThere = true

        init() {}
        init(_ half: ShellHalf) {
            kinds = half.all("kind")
            lists = half.all("list").map { PrivateList.Entry($0.first ?? "") }
            advice = half.first("advice")?.first
            adviceFailed = half.first("advice-failed") != nil
            isThere = half.first("no-half") == nil
        }
    }

    /// What to read, and what follows from how it was asked.
    struct Mode: Equatable {
        enum What: Equatable {
            case tree, staged, message(String), commits([String]), push(String), history, files([String]), archive(String)
        }
        var what: What
        /// A release is held to the app's own lists, never to one the environment names.
        var ownLists = false
        /// Where RK_NO_PRIVATE_LIST counts: where a person runs this by hand or commits, and never for a
        /// landing, a release or a lone copy.
        var mayWaive: Bool { !ownLists && (what == .tree || what == .staged || isMessage) }
        private var isMessage: Bool { if case .message = what { true } else { false } }

        init?(_ arguments: [String]) {
            let rest = Array(arguments.dropFirst())
            switch (arguments.first ?? "", rest.count) {
            case ("", 0): what = .tree
            case ("--staged", 0): what = .staged
            case ("--history", 0): what = .history
            case ("--message", 1): what = .message(rest[0])
            case ("--push", 1): what = .push(rest[0])
            case ("--archive", 1): (what, ownLists) = (.archive(rest[0]), true)
            case ("--release", 0): (what, ownLists) = (.tree, true)
            case ("--release", _): (what, ownLists) = (.files(rest), true)
            case ("--commits", 1...): what = .commits(rest)
            case ("--file", 1...): what = .files(rest)
            default: return nil
            }
        }
    }

    static let usage = "usage: check-disclosure.sh [--staged | --message FILE | --commits REVISION... | --push REMOTE | --history | --release [PATH...] | --file PATH... | --archive ARCHIVE.tar.gz]"

    let half: Half
    let world: World
    /// The folder whose repository this is.
    let root: String

    func run(_ arguments: [String]) -> Outcome {
        guard let mode = Mode(arguments) else { return Self.refused(Refusal(Self.usage)) }
        return run(mode).outcome
    }

    static func refused(_ why: Refusal) -> Outcome { Outcome(status: 2, err: "check-disclosure.sh: \(why.words)\n") }

    /// The check, with the lines a commit being made adds given to TAKE too, and what it was held to.
    func run(_ mode: Mode, repository: Repository? = nil, _ take: ((AddedLine) -> Void)? = nil) -> (outcome: Outcome, base: String?) {
        do {
            let lists = try self.lists(mode)
            var base: String?
            guard let reading = try read(mode, repository, take, &base) else {
                return (Outcome(status: 0, out: "private details: nothing but deletions is being pushed\n"), nil)
            }
            return (try judge(reading, lists, mode), base)
        } catch {
            return (Self.refused(error as? Refusal ?? Refusal("it ended partway, so nothing is proved clean")), nil)
        }
    }

    // MARK: - The lists

    struct Lists {
        var found: [PrivateList] = []
        /// A line for each, on how many words it has or that it wasn't looked for.
        var notes = ""
        /// Why a list's words weren't looked for, where no one said that was fine.
        var missing: String?
    }

    func lists(_ mode: Mode) throws -> Lists {
        var lists = Lists(), waived = false
        let waives = mode.mayWaive && world.setting("RK_NO_PRIVATE_LIST") == "1"
        for entry in half.lists {
            let named = mode.ownLists ? nil : world.setting(entry.variable)
            var path = named ?? entry.path
            let shown = named == nil ? entry.path : "$\(entry.variable)"
            if named == nil {
                if path.hasPrefix("~") { path = (world.environment["HOME"] ?? "") + path.dropFirst() }
                var link = stat()
                // One in a folder that can't be entered is there, and is refused below as it can't be read.
                if lstat(world.path(path), &link) != 0, [ENOENT, ENOTDIR].contains(errno) {
                    if waives {
                        waived = true
                        lists.notes += "  \(entry.kind): NOT LOOKED FOR, as RK_NO_PRIVATE_LIST says there's no list here\n"
                    } else {
                        lists.missing = "there's no list of private words at \(shown), or named in $\(entry.variable)"
                    }
                    continue
                }
            }
            guard let text = try? Files.read(world.path(path)) else { throw Refusal("the list of private words, \(shown), can't be read") }
            let list = try PrivateList(entry, shown: shown, text: text)
            lists.notes += "  \(list.kind): \(list.terms.count) on \(shown)\n"
            lists.found.append(list)
        }
        guard waives == waived else { throw Refusal("RK_NO_PRIVATE_LIST is for a machine with no list, and every list is here: unset it") }
        return lists
    }

    // MARK: - Reading

    /// Nil for a push that publishes nothing.
    private func read(_ mode: Mode, _ known: Repository?, _ take: ((AddedLine) -> Void)?, _ base: inout String?) throws -> Reading? {
        let git = world.git(root, [:])
        switch mode.what {
        case .files(let paths):
            var reading = try Reading.files(paths, in: world)
            reading.looked = mode.ownLists ? paths.joined(separator: " ") : "\(paths.count) files"
            return reading
        case .message(let path):
            guard let bytes = try? Files.read(world.path(path)) else { throw Refusal("file 1 of those given can't be read") }
            // A comment of git's is in a message only where an editor ran.
            return .message(bytes, edited: world.environment["GIT_EDITOR"] != ":") {
                Reading.commentMark(git.run(["config", "--get-regexp", #"^core\.comment(char|string)$"#], nil))
            }
        case .archive(let path): return try .archive(world.path(path))
        default: break
        }
        let repository = try known ?? Repository(at: root, git: git, told: world.environment["GIT_DIR"])
        let reader = Reader(repository: repository, git: git, world: world)
        switch mode.what {
        case .staged:
            let (reading, on) = try reader.staged(take)
            base = on
            return reading
        case .commits(let revisions): return try reader.history(revisions)
        case .push(let remote):
            guard let lines = world.input() else { throw Refusal("what is being pushed couldn't be read") }
            return try reader.push(to: remote, lines)
        case .history: return try reader.published()
        default: return try reader.tree()
        }
    }

    // MARK: - Judging it

    /// The half's kinds, and the two looked for in every app, whose half names one only to call it
    /// something else or to say what is fine.
    func kinds(_ mode: Mode) throws -> [Kind] {
        var kinds: [Kind] = [], isArchive = false
        if case .archive = mode.what { isArchive = true }
        if !isArchive, !half.isThere || (half.kinds.isEmpty && half.lists.isEmpty) {
            throw Refusal("the app's half names no kind and no list to look for")
        }
        for words in half.kinds { kinds += try Kinds.named(words.first ?? "", Array(words.dropFirst()), machine: world.machineNames) }
        for (word, name) in [("tokens", "API token"), ("keys", "private key")] where !half.kinds.contains(where: { $0.first == word }) {
            kinds += try Kinds.named(word, [name], machine: world.machineNames)
        }
        return isArchive ? try Kinds.ofAnArchive(kinds) : kinds
    }

    func judge(_ given: Reading, _ lists: Lists, _ mode: Mode) throws -> Outcome {
        var reading = given, notes = lists.notes
        reading.text.finish()
        let kinds = try kinds(mode)
        // Only of the whole tree can it be said that a kind has no file at all.
        if mode.what == .tree {
            let names = Set(reading.text.parts.map(\.name))
            for kind in kinds where kind.files != nil {
                if try !names.contains(where: kind.covers) { notes += "  \(kind.name): LOOKED FOR IN NO FILE, as its pattern for files matches none here\n" }
            }
        }
        let finds = try Search.finds(in: reading.text, kinds: kinds, lists: lists.found)
        let found = [reading.report.words(finds, in: reading.text), reading.recorded].filter { !$0.isEmpty }.joined(separator: "\n")
        var out = "private details: looked at \(reading.looked)\n\(found)\(notes)"
        if !found.isEmpty {
            out += "\nFAILED: the places above look private.\n"
            // The app's advice is about its repository's text, not what a build wrote.
            if case .archive = mode.what {} else {
                out += half.advice ?? ""
                if half.adviceFailed { return Outcome(status: 2, out: out, err: "check-disclosure.sh: the app's rk_disclosure_advice failed\n") }
            }
        }
        if let missing = lists.missing {
            out += "\nFAILED: \(missing). Its words were not looked for.\n"
            if mode.mayWaive { out += "On a machine that has no such list, for one run by hand (a landing doesn't take it): RK_NO_PRIVATE_LIST=1\n" }
        }
        if !found.isEmpty { return Outcome(status: 1, out: out) }
        return lists.missing == nil ? Outcome(status: 0, out: out + "clean\n") : Outcome(status: 2, out: out)
    }
}
