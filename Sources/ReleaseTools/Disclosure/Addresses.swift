/// Dotted quads that are addresses, and not a version or a drawing's numbers.
///
/// The whole run of letters, digits, dots and dashes around one decides, after any `%2F` or written
/// `\n` right before it. A dash is a minus sign, but beside a word or another address.
enum Addresses {
    /// Whether a line can hold one at all.
    static func possible(_ line: ArraySlice<UInt8>) -> Bool {
        line.withUnsafeBufferPointer { line in
            var dots = 0, at = 1
            while at + 1 < line.count {
                if line[at] == 0x2E, line[at - 1].isDigit, line[at + 1].isDigit { dots += 1; if dots == 3 { return true } }
                at += 1
            }
            return false
        }
    }

    static func matches(_ text: String) -> [Range<Int>] {
        // All of a run is ASCII, so any other character is only what ends one.
        let line = text.utf16.map { $0 < 0x80 ? UInt8($0) : 0xFF }
        var found: [Range<Int>] = [], at = 0
        while at < line.count {
            guard inRun(line[at]) else { at += 1; continue }
            var end = at
            while end < line.count, inRun(line[end]) { end += 1 }
            let run = line[at..<end]
            // What an escape ends with is no part of what comes after it.
            let before = at > 0 ? line[at - 1] : 0
            var escape = before == 0x5C && "nrt".utf8.contains(run[at].folded) ? 1
                : before == 0x25 && run.count > 2 && isHex(run[at]) && isHex(run[at + 1]) ? 2 : 0
            if !hasQuad(run.dropFirst(escape)) { escape = 0 }
            if hasQuad(run) { judge(Bytes(run), escape) { found.append(at + $0.lowerBound..<at + $0.upperBound) } }
            at = end
        }
        return found
    }

    private static func inRun(_ byte: UInt8) -> Bool { byte.isDigit || byte.isLetter || byte == 0x2E || byte == 0x2D }
    private static func isHex(_ byte: UInt8) -> Bool { byte.isDigit || (0x61...0x66).contains(byte.folded) }

    private static func hasQuad(_ run: ArraySlice<UInt8>) -> Bool {
        // Groups of digits joined by single dots; the ends of the first and the last don't matter.
        var groups = 0, at = run.startIndex
        while at < run.endIndex {
            guard run[at].isDigit else { groups = 0; at += 1; continue }
            var end = at
            while end < run.endIndex, run[end].isDigit { end += 1 }
            groups = groups > 0 && (end - at <= 3 || groups == 3) ? groups + 1 : 1
            if groups == 4 { return true }
            if end < run.endIndex, run[end] == 0x2E, end + 1 < run.endIndex, run[end + 1].isDigit { at = end + 1 } else { groups = 0; at = end + 1 }
        }
        return false
    }

    private static func judge(_ given: Bytes, _ escape: Int, _ take: (Range<Int>) -> Void) {
        var run = given
        // Two dots part what stands on either side of them, each keeping its place.
        var at = 0
        while at + 1 < run.count { if run[at] == 0x2E, run[at + 1] == 0x2E { run[at] = 0x20; run[at + 1] = 0x20; at += 2 } else { at += 1 } }
        for at in run.indices.dropFirst() where run[at] == 0x2E && run[at - 1] == 0x20 { run[at] = 0x20 }
        for at in 0..<escape { run[at] = 0x20 }
        for part in run.split(separator: 0x20, omittingEmptySubsequences: true) {
            let pieces = part.split(separator: 0x2D, omittingEmptySubsequences: false)
            for (index, piece) in pieces.enumerated() {
                guard let quad = address(piece) else { continue }
                if index > 0, !endsInAWord(pieces[index - 1]), address(pieces[index - 1]) == nil { continue }
                if index + 1 < pieces.count, let first = pieces[index + 1].first, first.isDigit || first == 0x2E,
                   address(pieces[index + 1]) == nil { continue }
                take(quad)
            }
        }
    }

    /// The quad of a piece that is an address: after words of three letters or more (zm is a drawing),
    /// and before a name, or a port after a dot, as netstat prints one.
    private static func address(_ piece: ArraySlice<UInt8>) -> Range<Int>? {
        var at = piece.startIndex
        while true {
            var end = at
            while end < piece.endIndex, piece[end].isLetter { end += 1 }
            if end == at { break }
            guard end - at >= 3, end < piece.endIndex, piece[end] == 0x2E else { return nil }
            at = end + 1
        }
        let from = at
        for group in 0..<4 {
            var end = at
            while end < piece.endIndex, piece[end].isDigit { end += 1 }
            guard (1...3).contains(end - at) else { return nil }
            at = end
            if group < 3 { guard at < piece.endIndex, piece[at] == 0x2E else { return nil }; at += 1 }
        }
        let rest = piece[at...]
        guard let dot = rest.first else { return from..<at }
        guard dot == 0x2E else { return nil }
        let after = rest.dropFirst()
        guard let first = after.first, first.isDigit else { return from..<at }
        return (4...5).contains(after.count) && after.allSatisfy(\.isDigit) ? from..<at : nil
    }

    /// Ends in a word of two letters or more, or of three and then digits.
    private static func endsInAWord(_ piece: ArraySlice<UInt8>) -> Bool {
        let last = piece.suffix(from: piece.lastIndex(of: 0x2E).map { $0 + 1 } ?? piece.startIndex)
        let letters = last.prefix(while: \.isLetter).count
        return letters == last.count ? letters >= 2 : letters >= 3 && last.dropFirst(letters).allSatisfy(\.isDigit)
    }
}
