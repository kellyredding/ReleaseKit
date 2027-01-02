import Foundation

/// ReleaseKit's git hooks, and the range a landing checks: `releasekit git-hook ROOT HOOK …`, started by
/// scripts/git-hook with what the app's two halves say. Every word is said on stderr, as git shows it.
///
/// An app's own check of a line is bash, so where it has one, one bash goes over all the lines: they go
/// to standard output as Lines sets out, and the shell says how the hook ended.
struct GitHook {
    /// How the app's check for private details is run.
    enum PrivateCheck {
        /// The kit's own, with what the app's half looks for.
        case assembled(CheckDisclosure.Half)
        /// A script of the app's, or a stand-in: a program and its first words.
        case program([String])
        /// None that can be run, by its name from the root.
        case missing(String)
        /// One whose half couldn't be read.
        case unread
    }

    struct Settings {
        var root: String
        var mainAllowed = false
        var half = CommitRules.Half()
        var check = PrivateCheck.unread

        init(root: String) { self.root = root }
        init(root: String, _ half: ShellHalf, disclosure: ShellHalf?, mainAllowed: Bool) {
            self.root = root
            self.mainAllowed = mainAllowed
            self.half = .init(half)
            let words = half.first("private-check") ?? []
            switch words.first {
            case "assembled": check = disclosure.map { .assembled(.init($0)) } ?? .unread
            case "program" where words.count > 1: check = .program(Array(words.dropFirst()))
            case "missing" where words.count > 1: check = .missing(words[1])
            default: check = .unread
            }
        }
    }

    /// How a hook ended. A Refusal is for what couldn't be read, at 2.
    private struct Refused: Error { let words: String }

    let settings: Settings
    let world: World
    /// Each thing said, as it is said.
    let say: (String) -> Void
    /// The lines for the app's own check of one, each with its file and number.
    let hand: (String) -> Void

    private var git: Git { world.git(settings.root, [:]) }

    func run(_ arguments: [String]) -> Int32 {
        let hook = arguments.first ?? "git-hook"
        do {
            let rules = try CommitRules(settings.half)
            switch hook {
            case "pre-commit": return try beforeCommit(rules)
            case "commit-msg": return try message(rules, at: arguments.dropFirst().first ?? "")
            case "pre-merge-commit": throw Self.noMerges
            case "pre-push":
                try isPrivate(.push(arguments.dropFirst().first ?? ""))
                return 0
            case "range": return try range(rules, Array(arguments.dropFirst()))
            default: throw Refusal("there's no such hook")
            }
        } catch let refused as Refused {
            say("\(hook): \(refused.words)")
            return 1
        } catch {
            say("\(hook): refused; \((error as? Refusal)?.words ?? "the hook ended partway")")
            return 2
        }
    }

    // MARK: - The hooks

    /// The refused merge is still open, and no rebase starts until it is aborted.
    private static let noMerges = Refused(words: "refused; history stays linear, so nothing is merged. Run git merge --abort, then rebase instead, and bring a branch up only with git merge --ff-only")

    private func beforeCommit(_ rules: CommitRules) throws -> Int32 {
        let git = git
        let repository = try Repository(at: settings.root, git: git, told: world.environment["GIT_DIR"])
        if !settings.mainAllowed, try repository.branch(git) == "main" {
            throw Refused(words: "refused; never commit on main, not even a version bump. main moves only by fast-forwarding to development at a release: commit on a feature branch off development")
        }
        // The check has read all that is added, so the rules take it from there where they can.
        var added: [AddedLine]?, base = "HEAD"
        if case .assembled = settings.check { added = [] }
        if let on = try isPrivate(.staged, repository, { added?.append($0) }) { base = on }
        // A merge that stopped on a conflict is finished by git commit, which runs this hook and never
        // pre-merge-commit.
        if repository.merging { throw Self.noMerges }
        let bad = "refused; change the lines above and commit again"
        // That reading shows a renamed file's old lines too, and a binary's, so it only says that none
        // breaks a rule.
        if let added, !rules.half.judgesLines, !rules.read(added).contains(where: { !rules.faults(inLine: $0.text).isEmpty }) { return 0 }
        var diff = git.answer(["diff-index", "--cached"] + Diff.lines + [base])
        if diff == nil, added == nil, git.run(["rev-parse", "--quiet", "--verify", "HEAD"], nil)?.status == 1,
           let none = git.lines(["hash-object", "-t", "tree", "/dev/null"])?.first {
            diff = git.answer(["diff-index", "--cached"] + Diff.lines + [none])
        }
        return try lines(rules, diff, otherwise: 0, sentence: bad, hook: "pre-commit")
    }

    private func message(_ rules: CommitRules, at path: String) throws -> Int32 {
        guard let message = try? Files.read(world.path(path)) else { throw Refusal("there's no message to read at \(path)") }
        let faults = rules.faults(inMessage: message)
        faults.forEach { say("commit message: \($0)") }
        guard faults.isEmpty else { throw Refused(words: "refused; reword the message (it's kept in \(path)) and commit again") }
        try isPrivate(.message(path))
        return 0
    }

    /// What a landing would publish, never what `git replace` shows here. Only a commit's id is said:
    /// nothing has searched its subject.
    private func range(_ rules: CommitRules, _ ends: [String]) throws -> Int32 {
        let git = git, (from, to) = (ends[0], ends.count > 1 ? ends[1] : "HEAD")
        func commit(_ name: String) throws -> String {
            guard let id = git.lines(["rev-parse", "--quiet", "--verify", "\(name)^{commit}"])?.first else { throw Refusal("there's no commit \(name)") }
            return id
        }
        let base = try commit(from), tip = try commit(to)
        guard let parted = git.lines(["merge-base", base, tip])?.first else { throw Refusal("\(from) and \(to) share no commit") }
        guard let listed = git.answer(["rev-list", "--reverse", "--format=%x00%h%x00%P%x00%B%x00", "\(base)..\(tip)"]) else {
            throw Refusal("git couldn't list the commits")
        }
        // Each is the line "commit ID", then its fields, each between NULs, which no commit holds.
        let fields = listed.split(separator: 0, omittingEmptySubsequences: false)
        guard fields.count % 4 == 1 else { throw Refusal("git couldn't list the commits") }
        var refused = false
        for at in stride(from: 1, to: fields.count - 1, by: 4) {
            let short = RawText.decode(fields[at])
            if fields[at + 1].contains(0x20) {
                say("range: refused; commit \(short) is a merge commit, and history stays linear")
                refused = true
            }
            let faults = rules.faults(inMessage: fields[at + 2])
            faults.forEach { say("commit message: \($0)") }
            if !faults.isEmpty {
                say("range: refused; commit \(short) breaks the message rules above")
                refused = true
            }
        }
        let diff = git.answer(["diff-tree", "-r"] + Diff.lines + [parted, tip])
        let short = git.lines(["rev-parse", "--short", base])?.first ?? from
        return try lines(rules, diff, otherwise: refused ? 1 : 0, sentence: "refused; lines added since \(short) break the rules above", hook: "range")
    }

    // MARK: - What they share

    /// The lines DIFF adds, held to the rules: SENTENCE where one breaks any, and OTHERWISE's status.
    private func lines(_ rules: CommitRules, _ diff: Bytes?, otherwise: Int32, sentence: String, hook: String) throws -> Int32 {
        guard let diff, let added = try? Diff.added(diff) else { throw Refusal("git couldn't show the lines that are added") }
        var bad = false
        for line in rules.read(added) {
            for fault in rules.faults(inLine: line.text) {
                say("\(line.file):\(line.line): \(fault)")
                bad = true
            }
            if rules.half.judgesLines { hand(Lines.line(line)) }
        }
        guard rules.half.judgesLines else {
            if bad { throw Refused(words: sentence) }
            return otherwise
        }
        hand(Lines.end(status: bad ? 1 : otherwise, bad: bad, sentence: sentence))
        return bad ? 1 : otherwise
    }

    /// What the shell reads of the lines its app judges: for each, its number and file, then its text;
    /// then the status they leave but for the app's own refusals, whether a rule of the kit's was broken,
    /// and the sentence for either, without which the hook ended partway.
    enum Lines {
        static func line(_ line: AddedLine) -> String {
            "L\(line.line)\t\(line.file)\n\(RawText.decode(line.text.filter { $0 != 0 }))\n"
        }
        static func end(status: Int32, bad: Bool, sentence: String) -> String { "E\(status)\t\(bad ? 1 : 0)\t\(sentence)\n" }
    }

    /// The app's check for private details, or ReleaseKit's own in its own checkout. One that isn't there
    /// refuses: a missing file never turns the check off.
    @discardableResult
    private func isPrivate(_ what: CheckDisclosure.Mode.What, _ repository: Repository? = nil, _ take: ((AddedLine) -> Void)? = nil) throws -> String? {
        let refused = Refused(words: "refused by the disclosure audit")
        switch settings.check {
        case .missing(let name): throw Refused(words: "refused; \(name) isn't here to run, so nothing was checked for private details")
        case .unread: throw refused
        case .assembled(let half):
            guard let mode = CheckDisclosure.Mode(words(for: what)) else { throw refused }
            let (outcome, base) = CheckDisclosure(half: half, world: world, root: settings.root).run(mode, repository: repository, take)
            say(whole: outcome.out + outcome.err)
            guard outcome.status == 0 else { throw refused }
            return base
        case .program(let given):
            guard let answer = Programs.run(given[0], given.dropFirst() + words(for: what), environment: world.environment,
                                            in: world.folder, input: try pushed(what)) else { throw refused }
            say(whole: RawText.decode(answer.out) + RawText.decode(answer.said))
            guard answer.status == 0 else { throw refused }
            return nil
        }
    }
    private func words(for what: CheckDisclosure.Mode.What) -> [String] {
        switch what {
        case .message(let path): ["--message", path]
        case .push(let remote): ["--push", remote]
        default: ["--staged"]
        }
    }
    private func pushed(_ what: CheckDisclosure.Mode.What) throws -> Programs.Input {
        guard case .push = what else { return .nothing }
        guard let lines = world.input() else { throw Refusal("what is being pushed couldn't be read") }
        return .bytes(lines)
    }
    private func say(whole words: String) {
        var words = words
        if words.hasSuffix("\n") { words.removeLast() }
        if !words.isEmpty { say(words) }
    }
}
