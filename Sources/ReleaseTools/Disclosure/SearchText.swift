import Foundation

/// One text of everything to search, and where each line of it is from: one way for a commit, a push,
/// the tree, the history, a file and an archive, so that none misses what another learnt.
struct SearchText {
    /// What a run of lines is from: a file of a commit, its message, a branch's name.
    struct Part: Hashable {
        /// The commit's short id, or nothing.
        var commit = ""
        /// "file", "the message", or the path of a file given.
        var what: String
        /// Its place among a commit's files or a push's refs, by which a name that is a find is shown;
        /// 0 for what is shown by WHAT alone.
        var number = 0
        /// Its path, or its ref's name.
        var name = ""
    }

    /// The name of a file that is new, a find of its own; and of any other, which only hides itself.
    static let newName = -1, oldName = -2

    private(set) var bytes = Bytes()
    /// Where each line starts, and one more for the end.
    private(set) var starts = [0]
    private(set) var parts: [Part] = []
    private var partOf: [Int32] = [], placeOf: [Int32] = []
    /// A message's paragraphs, each on one line, after everything else: for the lists alone.
    private(set) var ownLines = 0
    private var joined: [(text: Bytes, part: Int32, line: Int)] = []
    /// The lines of a message that start with "#".
    private(set) var comments: Set<Int> = []

    var count: Int { starts.count - 1 }
    func line(_ index: Int) -> ArraySlice<UInt8> { bytes[starts[index]..<(starts[index + 1] - 1)] }
    func part(_ index: Int) -> Part { parts[Int(partOf[index])] }
    func place(_ index: Int) -> Int { Int(placeOf[index]) }

    // MARK: - Writing it

    mutating func begin(_ part: Part) { parts.append(part) }

    private mutating func write<Line: Collection>(_ line: Line, _ at: Int) where Line.Element == UInt8 {
        bytes.append(contentsOf: line)
        bytes.append(0x0A)
        starts.append(bytes.count)
        partOf.append(Int32(parts.count - 1))
        placeOf.append(Int32(clamping: at))
    }

    /// A line with a NUL in it, as a program's has, is read as words and as UTF-16.
    mutating func add(_ line: ArraySlice<UInt8>, at: Int) {
        guard line.contains(where: { $0 < 2 }) else { return write(line, at) }
        write(line.filter { $0 >= 2 }, at)
        write(line.map { $0 < 2 ? 0x20 : $0 }, at)
    }

    /// In a name, a link or a message, no drawing, a dash is only punctuation.
    mutating func addSpaced(_ line: ArraySlice<UInt8>, at: Int) {
        if line.contains(0x2D) { write(line.map { $0 == 0x2D ? 0x20 : $0 }, at) }
    }

    /// The name of the part begun last. Usage: newName or oldName for AT
    mutating func addName(at: Int) {
        let name = RawText.encode(parts[parts.count - 1].name)
        add(name[...], at: at)
        addSpaced(name[...], at: at)
        if name.begins("Users/") { write([0x2F] + name, at) }
    }

    mutating func addLines(_ text: some Collection<UInt8>) {
        var at = 0
        Bytes(text).eachLine { at += 1; add($0, at: at) }
    }

    /// A commit's or a tag's message. It is wrapped, so a listed name of two words can be on two lines,
    /// and any white space between them looks like any other, a no-break space's too.
    mutating func addMessage(_ text: some Collection<UInt8>) {
        var at = 0, paragraph = Bytes(), lines = 0, start = 0
        let part = Int32(parts.count - 1)
        func unwrap(_ joined: inout [(text: Bytes, part: Int32, line: Int)]) {
            if lines > 1 { joined.append((paragraph, part, start)) }
            lines = 0
        }
        Bytes(text).eachLine { line in
            at += 1
            add(line, at: at)
            if line.first == 0x23 { comments.insert(at) }
            addSpaced(line, at: at)
            let single = Self.singleSpaced(line)
            if single[...] != line {
                add(single[...], at: at)
                addSpaced(single[...], at: at)
            }
            if line.allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }) { return unwrap(&joined) }
            var words = single[...]
            if words.first == 0x20 { words.removeFirst() }
            if words.last == 0x20 { words.removeLast() }
            if lines == 0 { (paragraph, start) = (Bytes(words), at) } else { paragraph += [0x20] + words }
            lines += 1
        }
        unwrap(&joined)
    }

    private static func singleSpaced(_ line: ArraySlice<UInt8>) -> Bytes {
        var words = Bytes(), at = line.startIndex, blank = false
        while at < line.endIndex {
            if line[at] == 0x20 || (0x09...0x0D).contains(line[at]) { blank = true; at += 1; continue }
            if line[at] == 0xC2, at + 1 < line.endIndex, line[at + 1] == 0xA0 { blank = true; at += 2; continue }
            if blank { words.append(0x20); blank = false }
            words.append(line[at])
            at += 1
        }
        return blank ? words + [0x20] : words
    }

    /// Once all is read. Nothing is added after it.
    mutating func finish() {
        ownLines = count
        for (text, part, line) in joined {
            write(text, line)
            partOf[partOf.count - 1] = part
        }
        joined = []
    }
}
