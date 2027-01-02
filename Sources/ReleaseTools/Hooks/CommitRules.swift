import Darwin

/// What a commit's message and the lines it adds are held to (README.md, "Git hooks").
struct CommitRules {
    /// An app's ids: each a pattern of bash's, and the sentence for one, %s being what was found.
    struct Id {
        let pattern: Ere
        let sentence: String
    }

    /// What is the app's own, out of its scripts/git-hook.app.sh.
    struct Half {
        var messageIds: [String] = [], lineIds: [String] = [], examples: [String] = []
        /// Files whose lines aren't read, and those read in their comments alone, by bash's globs.
        var skipped: [String] = [], commentsOnly: [String] = []
        /// Whether it judges each line itself too, which one bash does.
        var judgesLines = false

        init() {}
        init(_ half: ShellHalf) {
            messageIds = half.first("message-ids") ?? []
            lineIds = half.first("line-ids") ?? []
            examples = half.first("id-examples") ?? []
            skipped = half.first("skip-files") ?? []
            commentsOnly = half.first("comment-files") ?? []
            judgesLines = half.first("judges-lines") != nil
        }
    }

    let half: Half
    private let messageIds: [Id], lineIds: [Id]

    /// Refuses a list that isn't pattern and sentence pairs, or holds a pattern bash can't read, which
    /// would match nothing without a word.
    init(_ half: Half) throws {
        func ids(_ name: String, _ list: [String], utf8: Bool) throws -> [Id] {
            guard list.count % 2 == 0 else { throw Refusal("\(name) takes a pattern and then its sentence, each in turn") }
            return try stride(from: 0, to: list.count, by: 2).map { at in
                guard (try? Ere(list[at], utf8: utf8)) != nil,
                      let pattern = try? Ere("(^|[^A-Za-z0-9_])(\(list[at]))([^A-Za-z0-9_]|$)", utf8: utf8) else {
                    throw Refusal("\(name) holds a pattern bash can't read: \(list[at])")
                }
                return Id(pattern: pattern, sentence: list[at + 1])
            }
        }
        self.half = half
        messageIds = try ids("RK_COMMIT_MESSAGE_IDS", half.messageIds, utf8: true)
        lineIds = try ids("RK_COMMIT_LINE_IDS", half.lineIds, utf8: false)
    }

    /// The app's ids in TEXT, each in its sentence.
    private func own(_ ids: [Id], in text: ArraySlice<UInt8>) -> [String] {
        guard !ids.isEmpty else { return [] }
        var masked = RawText.decode(text)
        for example in half.examples where !example.isEmpty { masked = masked.replacingOccurrences(of: example, with: " ", options: .literal) }
        let bytes = RawText.encode(masked)
        return ids.compactMap { id in
            let groups = id.pattern.groups(bytes, 3)
            guard !groups.isEmpty else { return nil }
            guard let at = id.sentence.range(of: "%s") else { return id.sentence }
            return id.sentence.replacingCharacters(in: at, with: RawText.decode(groups[2]))
        }
    }

    // MARK: - Words that meant something only to the session that wrote them

    /// A pattern, and words that are in every match, so that few lines are looked at twice. Written as
    /// patterns, so that this file never breaks its own rules.
    struct Phrase {
        let needs: Bytes
        let pattern: Ere
        init(_ needs: String, _ pattern: String) {
            (self.needs, self.pattern) = (Bytes(needs.utf8), try! Ere(pattern, utf8: false))
        }
        func found(in text: ArraySlice<UInt8>) -> String? {
            let held = text.withUnsafeBytes { memmem($0.baseAddress ?? UnsafeRawPointer(bitPattern: 1)!, $0.count, needs, needs.count) != nil }
            return held ? pattern.groups(text, 1).first.map { RawText.decode($0) } : nil
        }
    }
    private static let messagePhrases = [
        Phrase("PR", "PR ?#"), Phrase(" on", "stack(s|ed) on"), Phrase(" PR", "in (the prior|the next|a later) PR"), Phrase("added", "added in PR"),
        Phrase(" PR", "(before|after) PR"), Phrase("This ", "This (commit|change|PR|branch)"), Phrase("Phase", "Phase "), Phrase(" plan", "v[0-9]+ plan"),
        Phrase("pitch", "pitch line"), Phrase("per plan", "per plan (§|v[0-9])"),
    ]
    private static let linePhrases = [
        Phrase("Phase ", "Phase [0-9]"), Phrase("PR", "PR ?#[0-9]"), Phrase("per plan ", "per plan (v[0-9]|§)"), Phrase(" plan", "v[0-9]+ plan"),
    ]
    /// A tool's name alone is not attribution: a commit may name the program it runs.
    private static let attribution = try! Ere(#"[Cc][Oo]-[Aa][Uu][Tt][Hh][Oo][Rr][Ee][Dd]-[Bb][Yy]:|Generated with|noreply@anthropic\.com"#, utf8: false)
    private static let subject = try! Ere(#"^(feat|fix|docs|style|refactor|perf|test|chore)(\([^()]+\))?: [^ ]"#, utf8: false)

    // MARK: - A message

    /// Each way a commit's message breaks the rules. Comment lines and a verbose commit's diff are passed
    /// over, and a subject git writes itself lets the whole message through.
    func faults(inMessage message: some Collection<UInt8>) -> [String] {
        var faults: [String] = [], number = 0, hasSubject = false, over = false
        Bytes(message).eachLine { line in
            guard !over else { return }
            number += 1
            if line.elementsEqual("# ------------------------ >8 ------------------------".utf8) { over = true; return }
            if line.first == 0x23 { return }
            if !hasSubject {
                if line.allSatisfy({ $0 == 0x20 || (0x09...0x0D).contains($0) }) { return }
                hasSubject = true
                if ["Merge ", "fixup! ", "squash! ", "amend! ", "Revert \"", "Reapply \""].contains(where: { line.starts(with: $0.utf8) }) { over = true; return }
                let length = RawText.decode(line).unicodeScalars.count
                if length > 72 { faults.append("the subject is \(length) characters; keep it to 72") }
                if !Self.subject.matches(Bytes(line)) {
                    faults.append("the subject isn't <type>(<scope>): <description>, with a type of feat, fix, docs, style, refactor, perf, test or chore (the scope is optional)")
                }
            } else if line.count > 80 {
                let length = RawText.decode(line).unicodeScalars.count
                if length > 80 { faults.append("line \(number) is \(length) characters; wrap the body at 80") }
            }
            for phrase in Self.messagePhrases {
                if let words = phrase.found(in: line) { faults.append("line \(number): \"\(words)\" means nothing once merged; name what changed instead") }
            }
            if let words = Self.attribution.groups(line, 1).first { faults.append("line \(number): no attribution (\"\(RawText.decode(words))\")") }
            faults += own(messageIds, in: line).map { "line \(number): \($0)" }
        }
        return faults
    }

    // MARK: - Added lines

    enum HowRead { case all, comments, none }

    /// How a file's added lines are read. The kit's own copy is nothing an app can change.
    func howRead(_ file: String) -> HowRead {
        if file.hasSuffix(".md") || file.hasPrefix("vendor/ReleaseKit/") { return .none }
        let bytes = RawText.encode(file) + [0]
        func matches(_ globs: [String]) -> Bool {
            globs.contains { glob in
                (RawText.encode(glob) + [0]).withUnsafeBufferPointer { glob in
                    bytes.withUnsafeBufferPointer { file in
                        file.withMemoryRebound(to: CChar.self) { file in glob.withMemoryRebound(to: CChar.self) { fnmatch($0.baseAddress!, file.baseAddress!, 0) == 0 } }
                    }
                }
            }
        }
        return matches(half.skipped) ? .none : matches(half.commentsOnly) ? .comments : .all
    }

    /// The lines the rules read, each as it is read: its comment alone in a comment file.
    func read(_ lines: [AddedLine]) -> [AddedLine] {
        var last: (file: String, how: HowRead)?
        return lines.compactMap { line in
            if last?.file != line.file { last = (line.file, howRead(line.file)) }
            switch last!.how {
            case .none: return nil
            case .all: return line
            case .comments:
                let comment = Self.comment(in: line.text, of: line.file)
                return comment.isEmpty ? nil : AddedLine(file: line.file, line: line.line, text: comment)
            }
        }
    }

    /// Each way a line the rules read breaks one of the kit's, or holds an id of the app's.
    func faults(inLine text: ArraySlice<UInt8>) -> [String] {
        Self.linePhrases.compactMap { phrase in
            phrase.found(in: text).map { "\"\($0)\" means nothing once merged; say what the code holds instead" }
        } + own(lineIds, in: text)
    }

    private static let slashed: Set<String> = ["swift", "kt", "kts", "java", "js", "mjs", "cjs", "jsx", "ts", "tsx", "c", "h", "m", "mm", "go", "rs"]

    /// A line's comment: from "#" (not "#{") or "//", outside a string, and whole inside /* */.
    static func comment(in text: ArraySlice<UInt8>, of file: String) -> ArraySlice<UInt8> {
        let words = text.drop { $0 == 0x20 || $0 == 0x09 }
        if words.first == 0x2A || words.begins("/*") { return text }
        let slashes = file.contains(".") && slashed.contains(String(file.split(separator: ".", omittingEmptySubsequences: false).last!))
        var quote: UInt8?, at = text.startIndex
        while at < text.endIndex {
            let byte = text[at], next = at + 1 < text.endIndex ? text[at + 1] : 0
            if let open = quote {
                if byte == 0x5C { at += 1 } else if byte == open { quote = nil }
            } else if byte == 0x22 || byte == 0x60 || byte == 0x27 { quote = byte } else if slashes ? byte == 0x2F && next == 0x2F : byte == 0x23 && next != 0x7B { return text[at...] }
            at += 1
        }
        return []
    }
}
