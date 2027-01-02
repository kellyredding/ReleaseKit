/// A shell's text as the commands it holds, for `BuildLines`, which reads and never runs them.
enum ShellText {
    /// A piece of a word the text doesn't show.
    static let hidden: UInt8 = 0x02

    /// A variable a word is alone, or the value it gives one: its name, whether every element of it is meant,
    /// and its default.
    struct Ref { var name: String?, all = false, fallback: Bytes? }

    struct Word {
        /// Its text, less its quotes, and its line.
        var text: Bytes, line: Int
        var quoted = false
        var ref = Ref()
        /// The words of an array it sets, and what the value it gives a variable is.
        var elements: [Word]?, value: Ref?
        /// Which variable it came from, by its place in the origins.
        var origin: Int?

        init(_ text: Bytes, line: Int) { (self.text, self.line) = (text, line) }
        /// "NAME=" or "NAME+=" that it starts with: the name, whether it adds, and where the value starts.
        var sets: (name: String, adds: Bool, from: Int)? { ShellText.assignment(text) }
    }
    typealias Command = [Word]

    static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || (0x09...0x0D).contains(byte) }
    /// How long a variable's name is that starts at AT, 0 for none.
    static func name(_ text: some RandomAccessCollection<UInt8>, _ at: Int) -> Int {
        let rest = text.dropFirst(at)
        guard let first = rest.first, first.isLetter || first == 0x5F else { return 0 }
        return rest.prefix { $0.isWordByte }.count
    }
    static func assignment(_ text: Bytes) -> (name: String, adds: Bool, from: Int)? {
        var at = name(text, 0)
        guard at > 0 else { return nil }
        let name = String(decoding: text[..<at], as: UTF8.self), adds = at < text.count && text[at] == 0x2B
        if adds { at += 1 }
        return at < text.count && text[at] == 0x3D ? (name, adds, at + 1) : nil
    }

    /// TEXT's commands, those in $(...), `...` and (...) as commands of their own. NOTE is given each comment
    /// and its line.
    static func commands(_ text: Bytes, line: Int, note: ((Bytes, Int) -> Void)? = nil) -> [Command] {
        let reader = Reader(text, line), found = Found()
        while reader.at < text.count { reader.commands(closed: false, nested: found, own: found, note) }
        return found.all
    }

    final class Found { var all: [Command] = [] }

    private final class Reader {
        let text: Bytes
        var at = 0, line: Int
        init(_ text: Bytes, _ line: Int) { (self.text, self.line) = (text, line) }

        private func byte(_ offset: Int = 0) -> UInt8? { at + offset < text.count ? text[at + offset] : nil }
        private func starts(_ word: StaticString) -> Bool { text[at...].begins(word) }
        private func newlines(_ part: some Sequence<UInt8>) -> Int { part.reduce(0) { $0 + ($1 == 0x0A ? 1 : 0) } }
        private func end(of byte: UInt8, from: Int) -> Int? { text[from...].firstIndex(of: byte) }

        /// Up to the ) that closes it, where it is CLOSED by one. What is in $( ) goes to NESTED.
        func commands(closed: Bool, nested: Found, own: Found, _ note: ((Bytes, Int) -> Void)?) {
            var words: [Word] = [], word: Word?, pieces = 0, drops = false, depth = 0, piped = 0
            var heres: [(strips: Bool, end: Bytes)] = []
            func endWord() {
                guard let whole = word else { return }
                if !drops { words.append(whole) }
                (word, drops) = (nil, false)
            }
            func endCommand() {
                endWord()
                if !words.isEmpty { own.all.append(words) }
                (words, drops) = ([], false)
            }
            func add(_ part: some Sequence<UInt8>, quoted: Bool = false, _ ref: Ref = Ref()) {
                if word == nil { (word, pieces) = (Word([], line: line), 0) }
                word!.value = pieces == 1 && word!.sets?.from == word!.text.count ? ref : nil
                word!.text += part
                word!.quoted = word!.quoted || quoted
                word!.ref = pieces == 0 ? ref : Ref()
                pieces += 1
            }
            while let next = byte() {
                switch next {
                case 0x5C where byte(1) == 0x0A: at += 2; line += 1
                case 0x5C where byte(1) != nil: add([byte(1)!], quoted: true); at += 2
                case 0x0A:
                    at += 1
                    line += 1
                    endCommand()
                    piped = 0
                    heres.forEach(hereDocument)
                    heres = []
                case _ where ShellText.isSpace(next):
                    at += 1
                    endWord()
                case 0x23 where word == nil:
                    let end = end(of: 0x0A, from: at) ?? text.count
                    note?(Bytes(text[at..<end]), line)
                    at = end
                case 0x27 where end(of: 0x27, from: at + 1) != nil:
                    let end = end(of: 0x27, from: at + 1)!, inside = text[(at + 1)..<end]
                    at = end + 1
                    add(inside, quoted: true)
                    line += newlines(inside)
                case 0x22:
                    if let (inside, ref) = doubleQuoted(nested, note) { add(inside, quoted: true, ref) } else { add([next]); at += 1 }
                case 0x24, 0x60:
                    let (part, ref) = expansion(nested, note)
                    add(part, ref)
                case 0x5B where word == nil && byte(1) == 0x5B && byte(2).map(ShellText.isSpace) == true && testEnd() != nil:
                    let end = testEnd()!
                    line += newlines(text[at..<end])
                    at = end
                    add([0x5B, 0x5B])
                case 0x28:
                    at += 1
                    if let setting = word?.sets, setting.from == word!.text.count {
                        let elements = Found()
                        commands(closed: true, nested: nested, own: elements, note)
                        word!.elements = elements.all.flatMap { $0 }
                    } else if word != nil || !words.isEmpty, let close = text[at...].firstIndex(where: { !ShellText.isSpace($0) }), text[close] == 0x29 {
                        // A function's name.
                        at = close + 1
                        (word, words) = (nil, [])
                    } else if word != nil {
                        add([ShellText.hidden], quoted: true)
                        commands(closed: true, nested: Found(), own: Found(), nil)
                    } else { endCommand(); depth += 1; piped = 0 }
                case 0x29:
                    at += 1
                    if depth > 0 { endCommand(); depth -= 1 } else if closed { endCommand(); return } else {
                        // A case's pattern, its other choices taken for a pipe's commands.
                        (word, words) = (nil, [])
                        if piped > 0, piped <= own.all.count { own.all.removeLast(piped) }
                    }
                    piped = 0
                case 0x7C where byte(1) != 0x7C:
                    at += byte(1) == 0x26 ? 2 : 1
                    endCommand()
                    piped += 1
                case 0x3B, 0x7C,
                     0x26 where byte(1) != 0x3E:
                    if next == 0x3B {
                        at += 1
                        if byte() == 0x3B { at += 1 }
                        if byte() == 0x26 { at += 1 }
                    } else { at += next == 0x7C || byte(1) == 0x26 ? 2 : 1 }
                    endCommand()
                    piped = 0
                case 0x3C where byte(1) == 0x3C && byte(2) != 0x3C && hereStart() != nil:
                    let here = hereStart()!
                    heres.append((here.strips, here.end))
                    at = here.at
                    endWord()
                case 0x3C, 0x3E, 0x26:
                    if next == 0x26 { at += 1 }
                    var count = 0
                    while count < 3, byte() == 0x3C || byte() == 0x3E { at += 1; count += 1 }
                    if byte() == 0x26 || byte() == 0x7C { at += 1 }
                    if let given = word, given.text.allSatisfy(\.isDigit) { word = nil }
                    endWord()
                    drops = true
                default:
                    let plain = text[at...].prefix { !ShellText.isSpace($0) && !"\\'\"`$#&|;()<>[".utf8.contains($0) }
                    add(plain.isEmpty ? text[at...at] : plain)
                    at += max(plain.count, 1)
                }
            }
            endCommand()
        }

        /// Where a [[ ... ]] that starts here ends.
        private func testEnd() -> Int? {
            var i = at + 2
            while i + 2 < text.count {
                if ShellText.isSpace(text[i]), text[i + 1] == 0x5D, text[i + 2] == 0x5D { return i + 3 }
                i += 1
            }
            return nil
        }

        private func hereStart() -> (strips: Bool, end: Bytes, at: Int)? {
            var i = at + 2
            let strips = i < text.count && text[i] == 0x2D
            if strips { i += 1 }
            while i < text.count, text[i] == 0x20 || text[i] == 0x09 { i += 1 }
            guard i < text.count else { return nil }
            if text[i] == 0x27 || text[i] == 0x22 {
                guard let end = end(of: text[i], from: i + 1), end > i + 1, !text[i..<end].contains(0x0A) else { return nil }
                return (strips, Bytes(text[(i + 1)..<end]), end + 1)
            }
            if text[i] == 0x5C { i += 1 }
            let word = text[i...].prefix { $0.isWordByte || $0 == 0x2E || $0 == 0x2D }
            return word.isEmpty ? nil : (strips, Bytes(word), i + word.count)
        }

        /// Passes over a here-document's body, or nothing when it never ends.
        private func hereDocument(_ here: (strips: Bool, end: Bytes)) {
            let from = (at, line)
            while at < text.count {
                let end = end(of: 0x0A, from: at) ?? text.count, body = text[at..<end]
                line += 1
                at = min(end + 1, text.count)
                if (here.strips ? body.drop { $0 == 0x09 } : body).elementsEqual(here.end) { return }
            }
            (at, line) = from
        }

        /// A "..." string: its text, and the variable it is alone; nil for one that never ends, whose quote is
        /// then a character like any other.
        private func doubleQuoted(_ nested: Found, _ note: ((Bytes, Int) -> Void)?) -> (Bytes, Ref)? {
            let from = (at, line), had = nested.all.count
            at += 1
            var inside = Bytes(), pieces = 0, ref = Ref()
            while let next = byte() {
                if next == 0x22 { at += 1; return (inside, pieces == 1 ? ref : Ref()) }
                pieces += 1
                if next == 0x5C, let after = byte(1), after == 0x0A || "\\\"`$".utf8.contains(after) {
                    at += 2
                    if after == 0x0A { line += 1 } else { inside.append(after) }
                } else if next == 0x24 || next == 0x60 {
                    let (part, found) = expansion(nested, note)
                    (inside, ref) = (inside + part, found)
                } else {
                    let plain = text[at...].prefix { !"\"\\`$".utf8.contains($0) }, part = plain.isEmpty ? text[at...at] : plain
                    inside += part
                    line += newlines(part)
                    at += part.count
                    ref = Ref()
                }
            }
            (at, line) = from
            nested.all.removeLast(nested.all.count - had)
            return nil
        }

        /// Where the quote at FROM ends, a \ before any character of it its own.
        private func quoteEnd(_ from: Int) -> Int? {
            var i = from + 1
            while i < text.count {
                if text[i] == text[from] { return i }
                i += text[i] == 0x5C ? 2 : 1
            }
            return nil
        }
        /// Where the { at FROM is closed.
        private func braceEnd(_ from: Int) -> Int? {
            var i = from + 1
            while i < text.count {
                switch text[i] {
                case 0x7D: return i
                case 0x7B: guard let end = braceEnd(i) else { return nil }; i = end
                case 0x5C: i += 1
                case 0x27: guard let end = end(of: 0x27, from: i + 1) else { return nil }; i = end
                case 0x22: guard let end = quoteEnd(i) else { return nil }; i = end
                default: break
                }
                i += 1
            }
            return nil
        }

        /// What a $ or a ` starts: its text, or what hides it, and the variable it is.
        private func expansion(_ nested: Found, _ note: ((Bytes, Int) -> Void)?) -> (Bytes, Ref) {
            let hidden = [ShellText.hidden]
            if byte() == 0x60, let end = quoteEnd(at) {
                let inside = Bytes(text[(at + 1)..<end])
                nested.all += ShellText.commands(inside, line: line, note: note)
                line += newlines(inside)
                at = end + 1
                return (hidden, Ref())
            }
            guard byte() == 0x24, let after = byte(1) else { at += 1; return ([text[at - 1]], Ref()) }
            if after == 0x28 { at += 2; commands(closed: true, nested: nested, own: nested, note); return (hidden, Ref()) }
            if after == 0x27, let end = quoteEnd(at + 1) {
                let inside = text[(at + 2)..<end]
                line += newlines(inside)
                at = end + 1
                return (Bytes(inside), Ref())
            }
            let length = ShellText.name(text, at + 1)
            if length > 0 {
                let name = text[(at + 1)..<(at + 1 + length)]
                at += 1 + length
                return ([0x24] + name, Ref(name: String(decoding: name, as: UTF8.self)))
            }
            if after == 0x7B, let end = braceEnd(at + 1) ?? text[at...].prefix(while: { $0 != 0x0A }).firstIndex(of: 0x7D) {
                let inside = Bytes(text[(at + 2)..<end]), length = ShellText.name(inside, 0), rest = inside.dropFirst(length)
                line += newlines(inside)
                at = end + 1
                guard length > 0 else { return (hidden, Ref()) }
                let name = String(decoding: inside[..<length], as: UTF8.self), shown = [0x24] + inside[..<length]
                if rest.isEmpty { return (shown, Ref(name: name)) }
                if ["[@]", "[*]"].contains(String(decoding: rest, as: UTF8.self)) { return (shown, Ref(name: name, all: true)) }
                let value = rest.first == 0x3A ? rest.dropFirst() : rest
                if value.first == 0x2D || value.first == 0x3D { return (shown, Ref(name: name, fallback: Bytes(value.dropFirst()))) }
                return (hidden, Ref())
            }
            if after.isDigit || "@*#?$!-".utf8.contains(after) { at += 2; return (hidden, Ref()) }
            at += 1
            return ([0x24], Ref())
        }
    }
}
