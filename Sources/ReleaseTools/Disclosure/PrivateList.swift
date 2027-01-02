/// An app's list of private words, or of patterns, a line each.
struct PrivateList {
    struct Term {
        /// Its line in the list, which is all a find ever says of it.
        let line: Int
        /// The word as it is written, and, in a list of patterns, the pattern it is too.
        let patterns: [SearchPattern]
    }

    let kind: String
    /// What the list is called: its path as the app gives it, or the variable that names another.
    let shown: String
    let terms: [Term]
    /// What is fine by itself: those very words.
    let allowed: [String]

    /// What an app's half says of a list: KIND|VARIABLE|FILE|words or patterns|any-case or exact-case.
    struct Entry {
        let kind, variable, path, form, cases: String
        init(_ text: String) {
            var parts = text.split(separator: "|", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
            parts += Array(repeating: "", count: 5 - parts.count)
            (kind, variable, path, form, cases) = (parts[0], parts[1], parts[2], parts[3], parts[4])
        }
    }

    init(_ entry: Entry, shown: String, text: Bytes) throws {
        guard entry.form == "words" || entry.form == "patterns" else {
            throw Refusal("RK_PRIVATE_LISTS says neither words nor patterns for \(shown)")
        }
        guard entry.cases == "any-case" || entry.cases == "exact-case" else {
            throw Refusal("RK_PRIVATE_LISTS says neither any-case nor exact-case for \(shown)")
        }
        var number = 0, terms: [Term] = [], allowed: [String] = []
        try text.eachLine { line in
            number += 1
            var word = RawText.decode(line)
            if number == 1, word.unicodeScalars.first == "\u{FEFF}" { word.unicodeScalars.removeFirst() }
            word = Self.trimmed(word)
            guard !word.isEmpty, !word.hasPrefix("#") else { return }
            if word.hasPrefix("allowed:") {
                let fine = Self.trimmed(String(word.dropFirst("allowed:".count)))
                if !fine.isEmpty { allowed.append(fine) }
                return
            }
            do {
                let anyCase = entry.cases == "any-case"
                var patterns = [try SearchPattern.toSearchFor(PatternSyntax.quoted(word), unicode: true, anyCase: anyCase)]
                if entry.form == "patterns" { patterns.append(try .toSearchFor(word, unicode: true, anyCase: anyCase)) }
                terms.append(Term(line: number, patterns: patterns))
            } catch {
                throw Refusal("line \(number) of the list of private words, \(shown), isn't a pattern that can be searched for")
            }
        }
        guard !terms.isEmpty else { throw Refusal("the list of private words, \(shown), has none in it") }
        (kind, self.shown, self.terms, self.allowed) = (entry.kind, shown, terms, allowed)
    }

    /// A no-break space at an end can't be seen, and would keep a word from matching.
    private static func trimmed(_ text: String) -> String {
        let blank: (Unicode.Scalar) -> Bool = { " \t\r\u{0B}\u{0C}\u{A0}".unicodeScalars.contains($0) }
        var scalars = text.unicodeScalars[...]
        while let first = scalars.first, blank(first) { scalars.removeFirst() }
        while let last = scalars.last, blank(last) { scalars.removeLast() }
        return String(String.UnicodeScalarView(scalars))
    }
}
