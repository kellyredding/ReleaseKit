import Foundation

/// A pattern that can't be searched for. It says nothing of the pattern: that can be a private word.
struct BadPattern: Error {}

/// ripgrep's patterns, which an app's half and a list are written in, put as Foundation takes them.
///
/// The two read some things apart: what a letter, a digit or a word's edge is, which letters are one
/// in any case, and `++`. So each part is read here and written out in full, with its case and its
/// letters settled by the part itself, and a form this doesn't know is refused, never passed through.
/// README.md ("Private details") names the forms ripgrep took and this doesn't.
struct PatternSyntax {
    struct Flags {
        /// Any case, `\w` and its like by Unicode rather than ASCII, and `.` taking a line break.
        var anyCase = false, unicode = false, dotAll = false
    }

    /// A pattern as Foundation takes it, and the texts one of which, in any case, every match holds:
    /// none at all where that can't be told.
    struct Translated: Equatable {
        var pattern: String
        var needs: [Bytes]
    }

    static func translate(_ pattern: String, _ flags: Flags) throws -> Translated {
        var syntax = PatternSyntax(pattern)
        var flags = flags
        let (text, needs, loop) = try syntax.alternatives(&flags, depth: 0)
        guard syntax.next == nil else { throw BadPattern() }
        // A match that starts with a run of some characters starts where the run does, or where the
        // last match ended. Tried from every place in the run, a long line would take its square.
        guard let loop else { return Translated(pattern: text, needs: needs) }
        return Translated(pattern: "(?:(?<!\(loop))|\\G)(?:\(text))", needs: needs)
    }

    /// Text as a pattern for itself.
    static func quoted(_ text: String) -> String {
        var pattern = ""
        for scalar in text.unicodeScalars {
            if scalar.isASCII, !UInt8(scalar.value).isWordByte, scalar.value > 0x20 { pattern += "\\" }
            pattern.unicodeScalars.append(scalar)
        }
        return pattern
    }

    private let scalars: [Unicode.Scalar]
    private var at = 0

    private init(_ pattern: String) { scalars = Array(pattern.unicodeScalars) }

    private var next: Unicode.Scalar? { at < scalars.count ? scalars[at] : nil }
    private func sees(_ text: String) -> Bool { scalars[at...].starts(with: text.unicodeScalars) }
    private mutating func take(_ text: String) -> Bool {
        guard sees(text) else { return false }
        at += text.unicodeScalars.count
        return true
    }
    private mutating func take() throws -> Unicode.Scalar {
        guard let scalar = next else { throw BadPattern() }
        at += 1
        return scalar
    }
    private mutating func until(_ end: Unicode.Scalar) throws -> String {
        var text = String.UnicodeScalarView()
        while true {
            let scalar = try take()
            if scalar == end { return String(text) }
            text.append(scalar)
        }
    }

    // MARK: - Choices and sequences

    /// One part of a sequence: a character of one text, one of a set, an edge, or a group.
    private struct Part {
        var text: String
        var literal: UInt8?
        var set = false
        var edge = false
        var needs: [Bytes] = []
    }

    private mutating func alternatives(_ flags: inout Flags, depth: Int) throws
        -> (text: String, needs: [Bytes], loop: String?) {
        guard depth < 100 else { throw BadPattern() }
        var (text, needs, loop) = try sequence(&flags, depth: depth)
        while take("|") {
            let other = try sequence(&flags, depth: depth)
            text += "|" + other.text
            needs = needs.isEmpty || other.needs.isEmpty ? [] : needs + other.needs
            loop = nil
        }
        return (text, needs, loop)
    }

    private mutating func sequence(_ flags: inout Flags, depth: Int) throws
        -> (text: String, needs: [Bytes], loop: String?) {
        var text = "", best: [Bytes] = [], run = Bytes(), loop: String?, first = true
        // The longer the shortest of them, the fewer lines hold one by chance.
        func worth(_ needs: [Bytes]) -> Int { needs.map(\.count).min() ?? 0 }
        func keep(_ needs: [Bytes]) { if worth(needs) > worth(best) { best = needs } }
        while let scalar = next, scalar != "|", scalar != ")" {
            guard let part = try part(&flags, depth: depth) else { continue }
            let (repeats, least, endless) = try quantifier(after: part)
            text += part.text + repeats
            if repeats.isEmpty, let literal = part.literal {
                run.append(literal.folded)
            } else if !part.edge {
                if least > 0, let literal = part.literal { run.append(literal.folded) }
                keep([run])
                run = []
                if least > 0, !part.needs.isEmpty { keep(part.needs) }
            }
            if first, part.set, endless { loop = part.text }
            first = false
        }
        keep([run])
        return (text, worth(best) > 0 ? best : [], depth == 0 ? loop : nil)
    }

    private mutating func quantifier(after part: Part) throws -> (text: String, least: Int, endless: Bool) {
        var text = "", least = 0, endless = true
        if take("*") { text = "*" } else if take("+") { (text, least) = ("+", 1) } else if take("?") { (text, endless) = ("?", false) } else if take("{") {
            let counts = try until("}").split(separator: ",", omittingEmptySubsequences: false)
            guard (1...2).contains(counts.count), let from = Self.count(counts[0]) else { throw BadPattern() }
            (least, endless) = (from, counts.count == 2 && counts[1].isEmpty)
            var to = from
            if counts.count == 2, !endless {
                guard let most = Self.count(counts[1]), most >= from else { throw BadPattern() }
                to = most
            }
            text = endless ? "{\(from),}" : "{\(from),\(to)}"
        } else {
            return ("", 1, false)
        }
        guard !part.edge else { throw BadPattern() }
        if take("?") { text += "?" }
        // To Foundation "a*+" is another thing than "(a*)+".
        if let after = next, "*+?{".unicodeScalars.contains(after) { throw BadPattern() }
        return (text, least, endless)
    }
    private static func count(_ text: Substring) -> Int? {
        text.utf8.allSatisfy(\.isDigit) ? Int(text).flatMap { $0 <= 1000 ? $0 : nil } : nil
    }

    // MARK: - One part

    /// Nil for what only changes the flags of all after it.
    private mutating func part(_ flags: inout Flags, depth: Int) throws -> Part? {
        let scalar = try take()
        switch scalar {
        case "(": return try group(&flags, depth: depth)
        case "[": return Part(text: try set(flags), set: true)
        case ".": return Part(text: flags.dotAll ? "[\\s\\S]" : "[^\\n]", set: true)
        case "^": return Part(text: "\\A", edge: true)
        case "$": return Part(text: "\\z", edge: true)
        case "*", "+", "?", "{", "\n": throw BadPattern()
        case "\\": return try escape(flags)
        default: return literal(scalar, flags)
        }
    }

    private func literal(_ scalar: Unicode.Scalar, _ flags: Flags) -> Part {
        var text = Self.code(scalar)
        if flags.anyCase {
            if flags.unicode { text = "(?i:\(text))" } else if scalar.isASCII, UInt8(scalar.value).isLetter {
                text = "[\(text)\(Self.code(Unicode.Scalar(UInt8(scalar.value) ^ 0x20)))]"
            }
        }
        return Part(text: text, literal: scalar.isASCII ? UInt8(scalar.value) : nil)
    }
    private static func code(_ scalar: Unicode.Scalar) -> String { "\\x{\(String(scalar.value, radix: 16))}" }

    private mutating func group(_ flags: inout Flags, depth: Int) throws -> Part? {
        var inner = flags
        if take("?") {
            if sees("P<") || (sees("<") && !sees("<=") && !sees("<!")) {
                guard try until(">").count > 1 else { throw BadPattern() }
            } else {
                var on = true, named = false
                flags: while true {
                    switch try take() {
                    case "-" where on: on = false
                    case "i": inner.anyCase = on
                    case "u": inner.unicode = on
                    case "s": inner.dotAll = on
                    // Text is a line at a time, so a line's start is the text's either way.
                    case "m": break
                    case ":": break flags
                    case ")" where named:
                        flags = inner
                        return nil
                    default: throw BadPattern()
                    }
                    named = true
                }
            }
        }
        let (text, needs, _) = try alternatives(&inner, depth: depth + 1)
        guard take(")") else { throw BadPattern() }
        return Part(text: "(?:\(text))", needs: needs)
    }

    // MARK: - Escapes

    private static let word = "0-9A-Za-z_", space = "\\t-\\r\\x{20}"

    /// What `\d`, `\w`, `\s` or one of their opposites stands for, to go inside a set.
    private static func letters(_ scalar: Unicode.Scalar, _ flags: Flags) -> String? {
        let text: String
        switch scalar {
        case "d", "D": text = flags.unicode ? "\\p{Nd}" : "0-9"
        case "w", "W": text = flags.unicode ? "\\p{Alphabetic}\\p{M}\\p{Nd}\\p{Pc}\\p{Join_Control}" : word
        case "s", "S": text = flags.unicode ? "\\p{White_Space}" : space
        default: return nil
        }
        return scalar.properties.isUppercase ? "[^\(text)]" : "[\(text)]"
    }

    private mutating func escape(_ flags: Flags) throws -> Part {
        let scalar = try take()
        if let letters = Self.letters(scalar, flags) { return Part(text: letters, set: true) }
        let word = Self.letters("w", flags)!
        let start = "(?<!\(word))(?=\(word))", end = "(?<=\(word))(?!\(word))"
        func edge(_ text: String) -> Part { Part(text: "(?:\(text))", edge: true) }
        switch scalar {
        case "A": return edge("\\A")
        case "z": return edge("\\z")
        case "<": return edge(start)
        case ">": return edge(end)
        case "B": return edge("(?<=\(word))(?=\(word))|(?<!\(word))(?!\(word))")
        case "b":
            guard sees("{") else { return edge("\(start)|\(end)") }
            // In ripgrep a number there repeats nothing, and is no edge's name either.
            _ = take("{")
            switch try until("}") {
            case "start": return edge(start)
            case "end": return edge(end)
            case "start-half": return edge("(?<!\(word))")
            case "end-half": return edge("(?!\(word))")
            default: throw BadPattern()
            }
        case "p", "P": return Part(text: try property(scalar), set: true)
        default: return literal(try escaped(scalar, flags), flags)
        }
    }

    private mutating func property(_ scalar: Unicode.Scalar) throws -> String {
        let name = take("{") ? try until("}") : String(Character(try take()))
        guard !name.isEmpty, name.utf8.allSatisfy({ $0.isWordByte || $0 == 0x3D }) else { throw BadPattern() }
        return "\\\(scalar){\(name)}"
    }

    /// The one character an escape stands for.
    private mutating func escaped(_ scalar: Unicode.Scalar, _ flags: Flags) throws -> Unicode.Scalar {
        switch scalar {
        case "a": return "\u{07}"
        case "f": return "\u{0C}"
        case "t": return "\t"
        case "r": return "\r"
        case "v": return "\u{0B}"
        case "x", "u", "U":
            let braced = take("{")
            var digits = ""
            if braced { digits = try until("}") } else {
                for _ in 0..<(scalar == "x" ? 2 : scalar == "u" ? 4 : 8) { digits.unicodeScalars.append(try take()) }
            }
            guard digits.utf8.allSatisfy({ $0.isDigit || (0x61...0x66).contains($0.folded) }), digits.utf8.count <= 8,
                  let value = UInt32(digits, radix: 16), value != 0x0A else { throw BadPattern() }
            // By bytes, a number past ASCII is a byte that is no UTF-8.
            let byte = !flags.unicode && (0x80...0xFF).contains(value)
            guard let found = Unicode.Scalar(byte ? RawText.base + value : value) else { throw BadPattern() }
            return found
        default:
            guard scalar.isASCII, !UInt8(scalar.value).isDigit, !UInt8(scalar.value).isLetter, scalar != "\n" else { throw BadPattern() }
            return scalar
        }
    }

    // MARK: - Sets

    private static let named = [
        "alnum": "0-9A-Za-z", "alpha": "A-Za-z", "ascii": "\\x{0}-\\x{7f}", "blank": "\\t\\x{20}",
        "cntrl": "\\x{0}-\\x{1f}\\x{7f}", "digit": "0-9", "graph": "\\x{21}-\\x{7e}", "lower": "a-z",
        "print": "\\x{20}-\\x{7e}", "punct": "\\x{21}-\\x{2f}\\x{3a}-\\x{40}\\x{5b}-\\x{60}\\x{7b}-\\x{7e}",
        "space": "\\t-\\r\\x{20}", "upper": "A-Z", "word": "0-9A-Za-z_", "xdigit": "0-9A-Fa-f",
    ]

    /// From after its "[" to its "]".
    private mutating func set(_ flags: Flags, depth: Int = 0) throws -> String {
        guard depth < 20 else { throw BadPattern() }
        let opposite = take("^")
        var text = "", first = true
        while true {
            if !first, take("]") { break }
            // ripgrep's sums of sets, which the two reckon apart.
            guard !sees("&&"), !sees("--"), !sees("~~") else { throw BadPattern() }
            if sees("[:") {
                at += 2
                let none = take("^")
                guard let name = Self.named[try until(":")], take("]") else { throw BadPattern() }
                let cased = flags.anyCase && (name == "a-z" || name == "A-Z") ? "A-Za-z" : name
                text += none ? "[^\(cased)]" : cased
            } else if take("[") {
                text += try set(flags, depth: depth + 1)
            } else if let from = try member(flags, &text) {
                var to = from
                if sees("-"), at + 1 < scalars.count, scalars[at + 1] != "]" {
                    guard !sees("--"), try take() == "-", next != "[" else { throw BadPattern() }
                    var none = ""
                    guard let end = try member(flags, &none), end.value >= from.value else { throw BadPattern() }
                    to = end
                }
                text += Self.range(from.value, to.value)
                if flags.anyCase, !flags.unicode {
                    // The other case of what letters the range holds.
                    for (low, high, shift) in [(UInt32(0x41), UInt32(0x5A), 32), (0x61, 0x7A, -32)] {
                        let (start, end) = (max(low, from.value), min(high, to.value))
                        if start <= end { text += Self.range(UInt32(Int(start) + shift), UInt32(Int(end) + shift)) }
                    }
                }
            }
            first = false
        }
        let set = "[\(opposite ? "^" : "")\(text)]"
        return depth == 0 && flags.anyCase && flags.unicode ? "(?i:\(set))" : set
    }
    private static func range(_ from: UInt32, _ to: UInt32) -> String {
        "\\x{\(String(from, radix: 16))}" + (from == to ? "" : "-\\x{\(String(to, radix: 16))}")
    }

    /// The next character of a set, or nil having added a set of its own to TEXT.
    private mutating func member(_ flags: Flags, _ text: inout String) throws -> Unicode.Scalar? {
        let scalar = try take()
        guard scalar == "\\" else {
            guard scalar != "\n" else { throw BadPattern() }
            return scalar
        }
        let after = try take()
        if let letters = Self.letters(after, flags) { text += letters; return nil }
        if after == "p" || after == "P" { text += try property(after); return nil }
        guard after != "<", after != ">" else { throw BadPattern() }
        return try escaped(after, flags)
    }
}
