import Foundation

/// A line of a SearchText with something private in it, and of which kind.
struct Find: Equatable {
    let line: Int
    let kind: String
}

/// Whether a text holds a private detail: each kind and each listed word in turn, and where.
struct Search {
    let text: SearchText
    let allowed: [String]
    private let folded: Bytes

    private init(_ text: SearchText, allowed: [String]) {
        self.text = text
        self.allowed = allowed
        folded = text.bytes.map(\.folded)
    }

    static func finds(in text: SearchText, kinds: [Kind], lists: [PrivateList]) throws -> [Find] {
        let search = Search(text, allowed: lists.flatMap(\.allowed))
        typealias Look = @Sendable () throws -> [Find]
        var looks: [Look] = kinds.map { kind in { try search.look(for: kind) } }
        for list in lists { for term in list.terms { looks.append { try search.look(for: term, in: list) } } }
        // As many at once as there are cores, where the text is long enough to be worth it.
        nonisolated(unsafe) var found = [Result<[Find], Error>](repeating: .success([]), count: looks.count)
        let lock = NSLock(), all = looks
        let run: @Sendable (Int) -> Void = { index in
            let result = Result { try all[index]() }
            lock.withLock { found[index] = result }
        }
        if text.bytes.count < 1 << 16 { looks.indices.forEach(run) } else { DispatchQueue.concurrentPerform(iterations: looks.count, execute: run) }
        return try found.flatMap { try $0.get() }
    }

    // MARK: - One kind, or one word

    private func look(for kind: Kind) throws -> [Find] {
        var covered: [String: Bool] = [:], finds: [Find] = []
        // A paragraph joined up is for the lists: a shape across two lines is none.
        let lines = kind.pattern.map { self.lines(with: $0, before: text.ownLines) } ?? (0..<text.ownLines).filter { Addresses.possible(text.line($0)) }
        do {
            for index in lines {
                let line = RawText.decode(text.line(index))
                let matches = try kind.pattern?.matches(line) ?? Addresses.matches(line)
                guard try !isFine(matches, in: line, kind) else { continue }
                let name = text.part(index).name
                let covers = try covered[name] ?? kind.covers(name)
                covered[name] = covers
                if covers { finds.append(Find(line: index, kind: kind.name)) }
            }
        } catch is SearchFailed {
            throw Refusal("the search for \"\(kind.name)\" couldn't be made, so nothing is proved clean")
        }
        return finds
    }

    private func look(for term: PrivateList.Term, in list: PrivateList) throws -> [Find] {
        let lines = Set(term.patterns.flatMap { self.lines(with: $0, before: text.count, unicode: true) }).sorted()
        do {
            return try lines.compactMap { index in
                let line = RawText.decode(text.line(index))
                let fine = try isFine(term.patterns.flatMap { try $0.matches(line) }, in: line, nil)
                return fine ? nil : Find(line: index, kind: "\(list.kind) (line \(term.line) of the list)")
            }
        } catch is SearchFailed {
            throw Refusal("the search for \"the private lists\" couldn't be made, so nothing is proved clean")
        }
    }

    /// Whether what is fine by itself accounts for each of these: the whole of one, or all of it held by
    /// a listed "allowed:" text.
    private func isFine(_ matches: [Range<Int>], in line: String, _ kind: Kind?) throws -> Bool {
        guard !matches.isEmpty else { return true }
        let whole = line as NSString
        var places: [Range<Int>]?
        for match in matches {
            let words = whole.substring(with: NSRange(match))
            if try kind?.allowed.contains(where: { try $0.holds(words) }) == true { continue }
            // A home's own shape can take in a full stop.
            let end = kind?.reads == .home && words.hasSuffix(".") ? match.upperBound - 1 : match.upperBound
            if places == nil { places = allowedPlaces(in: whole) }
            if !places!.contains(where: { $0.lowerBound <= match.lowerBound && end <= $0.upperBound }) { return false }
        }
        return true
    }

    /// Where each "allowed:" text stands by itself: with no letter, digit or "_" touching it.
    private func allowedPlaces(in line: NSString) -> [Range<Int>] {
        var places: [Range<Int>] = []
        for words in allowed {
            var from = 0
            while from < line.length {
                let found = line.range(of: words, options: .literal, range: NSRange(location: from, length: line.length - from))
                guard found.location != NSNotFound else { break }
                if !Self.isWord(before: found.location, in: line), !Self.isWord(at: NSMaxRange(found), in: line) {
                    places.append(found.location..<NSMaxRange(found))
                }
                from = found.location + 1
            }
        }
        return places
    }
    private static func isWord(before at: Int, in line: NSString) -> Bool {
        guard at > 0 else { return false }
        let pair = at > 1 && UTF16.isTrailSurrogate(line.character(at: at - 1))
        return isWord(at: at - (pair ? 2 : 1), in: line)
    }
    private static func isWord(at: Int, in line: NSString) -> Bool {
        guard at < line.length else { return false }
        let unit = line.character(at: at)
        let units = UTF16.isLeadSurrogate(unit) && at + 1 < line.length ? [unit, line.character(at: at + 1)] : [unit]
        guard let scalar = String(decoding: units, as: UTF16.self).unicodeScalars.first else { return false }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber, .connectorPunctuation: return true
        default: return scalar.properties.isAlphabetic || scalar.properties.isJoinControl
        }
    }

    // MARK: - The few lines worth a look

    /// The lines that can hold a match: those with one of the texts it needs, or all but the empty ones.
    private func lines(with pattern: SearchPattern, before end: Int, unicode: Bool = false) -> [Int] {
        guard !pattern.needs.isEmpty else { return (0..<end).filter { text.starts[$0 + 1] - text.starts[$0] > 1 } }
        var lines: Set<Int> = []
        for needed in pattern.needs { add(needed, to: &lines, before: end) }
        // K's sign and the long s are a K and an s in any case to Unicode alone.
        if unicode { for letter in [[0xC5, 0xBF], [0xE2, 0x84, 0xAA]] as [Bytes] { add(letter, to: &lines, before: end) } }
        return lines.sorted()
    }
    private func add(_ needed: Bytes, to lines: inout Set<Int>, before end: Int) {
        let limit = text.starts[end]
        folded.withUnsafeBytes { all in
            var from = 0, line = 0
            while from < limit, let found = memmem(all.baseAddress! + from, limit - from, needed, needed.count) {
                let at = all.baseAddress!.distance(to: UnsafeRawPointer(found))
                var high = end - 1
                while line < high {
                    let middle = (line + high + 1) / 2
                    if text.starts[middle] <= at { line = middle } else { high = middle - 1 }
                }
                lines.insert(line)
                from = text.starts[line + 1]
            }
        }
    }
}
