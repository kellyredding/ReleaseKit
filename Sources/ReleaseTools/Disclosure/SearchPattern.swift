import Foundation

/// A search that gave up: the matching ran out of room, or one line took too long.
struct SearchFailed: Error {}

/// One pattern of ripgrep's, ready to look through a line at a time. Places are offsets in UTF-16.
struct SearchPattern: @unchecked Sendable {
    /// One of these, in small letters, is in every line with a match; none where that isn't known.
    let needs: [Bytes]
    private let regex: NSRegularExpression

    init(_ pattern: String, unicode: Bool = false, anyCase: Bool = false, whole: Bool = false) throws {
        let made = try PatternSyntax.translate(pattern, .init(anyCase: anyCase, unicode: unicode))
        needs = made.needs
        do {
            regex = try NSRegularExpression(pattern: whole ? "\\A(?:\(made.pattern))\\z" : made.pattern, options: .useUnixLineSeparators)
        } catch {
            throw BadPattern()
        }
    }

    /// For a search, where one that finds nothing at all in every line would say nothing.
    static func toSearchFor(_ pattern: String, unicode: Bool = false, anyCase: Bool = true) throws -> SearchPattern {
        let made = try SearchPattern(pattern, unicode: unicode, anyCase: anyCase)
        guard try !made.holds("") else { throw BadPattern() }
        return made
    }

    /// Longer than any line takes but by a pattern whose time grows with the square of it.
    static let limit: TimeInterval = 60

    func matches(_ text: String, limit: TimeInterval = limit) throws -> [Range<Int>] {
        var found: [Range<Int>] = [], failed = false
        let began = Date()
        regex.enumerateMatches(in: text, options: [.reportProgress, .reportCompletion],
                               range: NSRange(location: 0, length: text.utf16.count)) { match, flags, stop in
            if let match {
                if match.range.length > 0 { found.append(match.range.location..<match.range.upperBound) }
            } else if flags.contains(.internalError) || (flags.contains(.progress) && Date().timeIntervalSince(began) > limit) {
                failed = true
                stop.pointee = true
            }
        }
        if failed { throw SearchFailed() }
        return found
    }

    /// Whether it matches anywhere, nothing at all counting too: for a name, or the whole of a find.
    func holds(_ text: String) throws -> Bool {
        var found = false, failed = false
        regex.enumerateMatches(in: text, options: .reportCompletion, range: NSRange(location: 0, length: text.utf16.count)) { match, flags, stop in
            if match != nil { found = true; stop.pointee = true } else if flags.contains(.internalError) { failed = true }
        }
        if failed { throw SearchFailed() }
        return found
    }
}
