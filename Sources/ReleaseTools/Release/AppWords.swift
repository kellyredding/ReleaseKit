import Foundation

/// Whether words name an app as a word of their own, however speech-to-text spells it (README.md, "Words
/// that name the app"). Places are counted in characters of Unicode, as the words are read.
struct AppWords {
    enum Answer: Equatable {
        case names, no, denied
        /// Named only inside another app's name, or only where the words may mean that app instead.
        case other(String), maybe(String)
    }

    struct Span: Equatable {
        var start: Int, end: Int
        /// The other app's name it is of, or is a part of.
        var name = ""
        func holds(_ span: Span) -> Bool { start <= span.start && span.end <= end }
    }

    /// The words said for a symbol, each as good as the symbol in any app's name.
    static let symbols: [Unicode.Scalar: [String]] = ["+": ["plus"], "&": ["and"], "@": ["at"], "#": ["sharp", "hash"], ".": ["dot"], "/": ["slash"]]

    /// The names a list gives, each trimmed and once. One of nothing but spaces, "-" and "_" names nothing.
    static func names(_ given: [String]) -> [String] {
        var seen = Set<String>()
        return given.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { name in name.unicodeScalars.contains { !isSpace($0) && $0 != "-" && $0 != "_" } && seen.insert(name).inserted }
    }
    static func names(list: String) -> [String] { names(list.unicodeScalars.split { $0 == "," || $0 == "\n" }.map { String($0) }) }

    // MARK: - A name

    /// A name as it may be said: its characters but spaces, "-" and "_", each with the words for it, and
    /// any spacing and one "-" or "_" between each two.
    struct Spoken {
        private let parts: [[[Unicode.Scalar]]]
        init(_ name: some Sequence<Unicode.Scalar>) {
            parts = name.filter { !isSpace($0) && $0 != "-" && $0 != "_" }.map { scalar in [[scalar]] + (symbols[scalar] ?? []).map { Array($0.unicodeScalars) } }
        }
        /// Where it ends in TEXT when it is said from AT on.
        func end(_ text: [Unicode.Scalar], from at: Int) -> Int? {
            guard !parts.isEmpty else { return nil }
            var at = at
            for (index, part) in parts.enumerated() {
                if index > 0 {
                    while at < text.count, isSpace(text[at]) { at += 1 }
                    if at < text.count, text[at] == "-" || text[at] == "_" { at += 1 }
                    while at < text.count, isSpace(text[at]) { at += 1 }
                }
                guard let said = part.first(where: { AppWords.says($0, text, at) }) else { return nil }
                at += said.count
            }
            return at
        }
    }

    private static func says(_ word: [Unicode.Scalar], _ text: [Unicode.Scalar], _ at: Int) -> Bool {
        at + word.count <= text.count && word.indices.allSatisfy { same(word[$0], text[at + $0]) }
    }
    private static func same(_ one: Unicode.Scalar, _ other: Unicode.Scalar) -> Bool {
        if one == other { return true }
        let (a, b) = (one.properties, other.properties)
        return a.lowercaseMapping == b.lowercaseMapping || a.uppercaseMapping == b.uppercaseMapping
    }

    /// Each place one of NAMES is said, past the last one's end, with an edge before it and what ENDS asks
    /// for after it.
    private static func places(_ names: [Spoken], in text: [Unicode.Scalar], edge: (Unicode.Scalar) -> Bool, ends: (Span) -> Bool) -> [Span] {
        var found: [Span] = [], at = 0
        while at < text.count {
            if at == 0 || edge(text[at - 1]),
               let span = names.lazy.compactMap({ name in name.end(text, from: at).map { Span(start: at, end: $0) } }).first(where: ends) {
                found.append(span)
                at = span.end
            }
            at += 1
        }
        return found
    }
    /// The same wherever it is said, an edge or none.
    private static func anywhere(_ name: Spoken, in text: [Unicode.Scalar]) -> [(Int, Int)] {
        var found: [(Int, Int)] = [], at = 0
        while at < text.count {
            if let end = name.end(text, from: at) { found.append((at, end)); at = end } else { at += 1 }
        }
        return found
    }

    // MARK: - Reading the words

    private let text: [Unicode.Scalar]
    private let own: [Spoken]
    /// A character beside which a name still stands as a word of its own: no letter, digit, "_" or "-", nor
    /// any other character one of the app's names holds.
    private let held: Set<Unicode.Scalar>
    /// Where another app's name stands, loosely; where it is said in one go and in whole words; and where
    /// what is left of it, once this app's name is out of it, stands apart.
    private let taken: [Span], othersNamed: [Span], loose: [Span]
    /// Each place this app is named, and those not inside another app's name.
    private let spans: [Span], ownPlaces: [Span]

    init(_ words: String, names: [String], others: [String]) {
        let text = Array(words.unicodeScalars)
        let lowered = Set(names.map { $0.lowercased() })
        let others = others.filter { !lowered.contains($0.lowercased()) }
        let own = names.map { Spoken($0.unicodeScalars) }
        let held = Set(names.flatMap { $0.unicodeScalars }.filter { !isAlnum($0) && !isSpace($0) }).union(["-", "_"])
        func edge(_ scalar: Unicode.Scalar) -> Bool { !isAlnum(scalar) && !held.contains(scalar) }
        /// A name said in one go: no line break, sentence end or dash with a space beside it in it.
        func joined(_ span: Span) -> Bool {
            let said = text[span.start..<span.end]
            return !said.indices.contains { at in
                if ["\n", "\r", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}"].contains(said[at]) { return true }
                let after = at + 1 < said.endIndex ? said[at + 1] : "x"
                if isSpace(after), "-.,;:!?".unicodeScalars.contains(said[at]) { return true }
                return isSpace(said[at]) && after == "-"
            }
        }
        func whole(_ span: Span) -> Bool {
            (span.start == 0 || edge(text[span.start - 1])) && (span.end == text.count || edge(text[span.end]))
        }
        taken = others.flatMap { other in Self.anywhere(Spoken(other.unicodeScalars), in: text).map { Span(start: $0.0, end: $0.1, name: other) } }
        let othersNamed = taken.filter { joined($0) && whole($0) }

        // What is left of each other app's name once one of this app's is taken out of it, a plural or not.
        var rests: [Span] = []
        for other in others {
            let scalars = Array(other.unicodeScalars)
            for name in own {
                for place in Self.places([name], in: scalars, edge: { !isAlnum($0) }, ends: { $0.end == scalars.count || !isAlnum(scalars[$0.end]) }) {
                    for left in [scalars[..<place.start], scalars[place.end...]] {
                        var rest = Array(left.drop { !isAlnum($0) })
                        while let last = rest.last, !isAlnum(last) { rest.removeLast() }
                        if rest.count > 2, Self.same(rest.last!, "s") { rest.removeLast() }
                        rests += Self.places([Spoken(rest)], in: text, edge: { !isAlnum($0) }, ends: { span in
                            let plural = span.end < text.count && Self.same(text[span.end], "s") ? 1 : 0
                            return span.end + plural == text.count || !isAlnum(text[span.end + plural])
                        }).map { Span(start: $0.start, end: $0.end, name: other) }
                    }
                }
            }
        }
        let all = Self.places(own, in: text, edge: edge, ends: { $0.end == text.count || edge(text[$0.end]) })
        loose = rests.filter { rest in !othersNamed.contains { $0.holds(rest) } && !all.contains { joined($0) && $0.holds(rest) } }

        // Where the name stands as an owner: an apostrophe after it, past any closing marks, with an s, or
        // without one where the name ends in s and no single quotation mark opens right before it.
        // Looked for by itself, as another of the names may be part of the owner.
        let owners = Self.places(own, in: text, edge: edge, ends: { span in
            // Each of several, as in "''": what stands after any of them may be the s.
            var after = span.end, marked: [Int] = []
            while after < text.count, "\"\u{201D})*`\\]'\u{2019}".unicodeScalars.contains(text[after]) {
                after += 1
                if text[after - 1] == "'" || text[after - 1] == "\u{2019}" { marked.append(after) }
            }
            func isS(_ at: Int) -> Bool { at < text.count && Self.same(text[at], "s") }
            func ends(_ at: Int) -> Bool { at >= text.count || !isAlnum(text[at]) }
            guard marked.contains(where: { ends(isS($0) ? $0 + 1 : $0) }) else { return false }
            if marked.contains(where: isS) { return true }
            guard isS(span.end - 1) else { return false }
            return span.start == 0 || (text[span.start - 1] != "'" && text[span.start - 1] != "\u{2018}")
        })
        spans = all.filter { span in joined(span) && !owners.contains { $0.holds(span) } }
        ownPlaces = spans.filter { span in !othersNamed.contains { $0.holds(span) } }
        (self.text, self.own, self.held, self.othersNamed) = (text, own, held, othersNamed)
    }

    var answer: Answer {
        if ownPlaces.contains(where: isDenied) { return .denied }
        if ownPlaces.contains(where: { doubt($0) == nil }) { return .names }
        if let place = ownPlaces.first { return .maybe(doubt(place)!.name) }
        if let place = spans.first { return .other(othersNamed.first { $0.holds(place) }!.name) }
        if let other = othersNamed.first { return .other(other.name) }
        return .no
    }

    /// The first place they plainly name the app, with up to two words on each side and every run of
    /// spaces one, widened to the whole of any other app's name that would be cut. Empty where there is none.
    var example: String {
        guard var place = ownPlaces.first(where: { doubt($0) == nil }) else { return "" }
        func back(_ at: Int, _ words: Int) -> Int {
            var at = at
            while at > 0, !isSpace(text[at - 1]) { at -= 1 }
            for _ in 0..<words {
                var next = at
                while next > 0, isSpace(text[next - 1]) { next -= 1 }
                guard next < at, next > 0 else { break }
                while next > 0, !isSpace(text[next - 1]) { next -= 1 }
                at = next
            }
            return at
        }
        func on(_ at: Int, _ words: Int) -> Int {
            var at = at
            while at < text.count, !isSpace(text[at]) { at += 1 }
            for _ in 0..<words {
                var next = at
                while next < text.count, isSpace(text[next]) { next += 1 }
                guard next > at, next < text.count else { break }
                while next < text.count, !isSpace(text[next]) { next += 1 }
                at = next
            }
            return at
        }
        place = Span(start: back(place.start, 2), end: on(place.end, 2))
        func cut(_ at: Int) -> Span? { taken.first { $0.start < at && at < $0.end } }
        while cut(place.start) != nil || cut(place.end) != nil {
            for other in taken {
                if other.start < place.start, place.start < other.end { place.start = other.start }
                if other.start < place.end, place.end < other.end { place.end = other.end }
            }
            place = Span(start: back(place.start, 0), end: on(place.end, 0))
        }
        return text[place.start..<place.end].split(whereSeparator: isSpace).map { String(String.UnicodeScalarView($0)) }.joined(separator: " ")
    }

    // MARK: - Another app, and a no

    /// The other app that a place naming this one may mean, or nil where it plainly means this one.
    private func doubt(_ place: Span) -> Span? {
        taken.first { $0.holds(place) } ?? loose.first { isNear(place, $0) }
    }

    /// Whether the rest of another app's name stands right by a place this one is named, a version one
    /// word, and no other app named between the two counted: "the cds for xy and ab".
    private func isNear(_ place: Span, _ rest: Span) -> Bool {
        if rest.start >= place.end { return Self.words(between(place.end, rest.start)) <= 1 }
        let said = between(rest.end, place.start)
        return Self.words(said) == 0 || Self.belonging.matches(said)
    }
    private func between(_ from: Int, _ to: Int) -> String {
        var at = from, said = String.UnicodeScalarView()
        for other in othersNamed.sorted(by: { $0.start < $1.start }) where other.start >= from && other.end <= to && other.start >= at {
            said.append(contentsOf: text[at..<other.start])
            at = other.end
        }
        if at < to { said.append(contentsOf: text[at..<to]) }
        return String(said)
    }
    private static func words(_ said: String) -> Int {
        let said = Array(said.unicodeScalars)
        var count = 0, at = 0
        while at < said.count {
            guard isAlnum(said[at]) else { at += 1; continue }
            count += 1
            while at < said.count, isAlnum(said[at]) || (said[at] == "." && at + 1 < said.count && isAlnum(said[at + 1])) { at += 1 }
        }
        return count
    }

    /// Whether a plain no stands right by such a place, on its line, marks around the name aside. A yes
    /// holds the same words: "Changes? No", then "Release ab"; "no ab issues left"; "release ab, later the
    /// cd". So some count only where a thought ends.
    private func isDenied(_ place: Span) -> Bool {
        var start = place.start
        while start > 0, "\"\u{201C}'\u{2018}`*([".unicodeScalars.contains(text[start - 1]) { start -= 1 }
        let before = String(String.UnicodeScalarView(text[..<start])), after = String(String.UnicodeScalarView(text[place.end...]))
        return (Self.noBefore.matches(before) && !Self.yesBefore.matches(before))
            || (Self.plainNo.matches(before) && Self.thoughtEnds.matches(after))
            || Self.waits.matches(after) || Self.waitsAfterMark.matches(after)
    }

    private struct Pattern {
        let regex: NSRegularExpression
        /// "~" in it is the space within a line.
        init(_ pattern: String) {
            let gap = "[\\p{White_Space}&&[^\\n\\r]]+"
            regex = try! NSRegularExpression(pattern: pattern.replacingOccurrences(of: "~", with: gap), options: .caseInsensitive)
        }
        func matches(_ text: String) -> Bool { regex.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) != nil }
    }
    private static let alnum = "\\p{Alphabetic}\\p{Nd}", space = "\\p{White_Space}"
    private static let belonging = Pattern("\\A(?:[^.!?;\\n]|[.!?;](?=[^\(space)]))*[\(space)]*\\b(?:for|of|from)[\(space)]+(?:(?:and|the)\\b|[^\(alnum)])*\\z")
    private static let not = "don['\u{2019}]?t|do~not|not", hold = "hold~off~on"
    private static func rightBefore(_ no: String) -> Pattern { Pattern("(?:\\A|[^\(alnum)])(?:\(no))~(?:(?:releas|shipp?)(?:e|ing)?~)?(?:the~)?\\z") }
    private static let noBefore = rightBefore("\(not)|\(hold)")
    private static let yesBefore = rightBefore("why~not|(?:\(not)|no~need~to)~\(hold)")
    private static let plainNo = Pattern("(?:\\A|[^\(alnum)])no(?:~to)?~\\z")
    private static let named = "\\A[\"\u{201D}'\u{2019}`*)\\]]*(?:~v?[0-9]+(?:\\.[0-9]+)*)?"
    private static let ends = "(?=[\(space)]*(?:\\z|[.,;:!?\\n\\r]))"
    private static let thoughtEnds = Pattern("\(named)(?:~(?:today|tonight|yet|(?:for~)?now))?\(ends)")
    private static let waits = Pattern("\(named)~(?:can~wait(?!~no~(?:longer|more))|not~yet|later)(?![\(alnum)])")
    private static let waitsAfterMark = Pattern("\(named)[,?]~(?:can~wait|not~yet|later)(?:~(?:please|today|tonight))?\(ends)")
}

private func isSpace(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.isWhitespace }
private func isAlnum(_ scalar: Unicode.Scalar) -> Bool {
    scalar.isASCII ? UInt8(scalar.value).isDigit || UInt8(scalar.value).isLetter : scalar.properties.isAlphabetic || scalar.properties.generalCategory == .decimalNumber
}
