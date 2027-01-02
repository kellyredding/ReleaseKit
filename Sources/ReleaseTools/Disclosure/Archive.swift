/// A release's archive, read from tar's own blocks: unpacking drops what it records of each file, and
/// tar's list shows little of it. It is refused where a block isn't tar's, and for anything after its end.
struct Archive {
    struct Torn: Error {}

    private(set) var entries = 0
    private(set) var files = 0
    /// What needs no list to be a find: each sentence and where.
    private(set) var recorded = ""

    /// Adds every name, file and record of TAR, unpacked, to TEXT. PACKED is the archive's own start,
    /// where gzip keeps the name or a comment of the file it packed, when it is told one.
    init(_ tar: Bytes, packed: Bytes, into text: inout SearchText) throws {
        guard packed.count >= 4 else { throw Torn() }
        var at = 0
        func take(_ size: Int) throws -> ArraySlice<UInt8> {
            guard size >= 0, at + size <= tar.count else { throw Torn() }
            defer { at += size }
            return tar[at..<(at + size)]
        }
        func rest(of size: Int) throws { _ = try take((512 - size % 512) % 512) }
        func words(_ bytes: ArraySlice<UInt8>) -> String { RawText.decode(bytes) }

        var owned = 0, extra = 0, lines = Bytes(), line = "", theirs = false
        var next: [String: String] = [:], all: [String: String] = [:]
        while true {
            let head = try take(512)
            if head.allSatisfy({ $0 == 0 }) { break }
            func field(_ from: Int, _ size: Int) -> ArraySlice<UInt8> { head[(head.startIndex + from)..<(head.startIndex + from + size)] }
            func name(_ from: Int, _ size: Int) -> String {
                let given = field(from, size)
                return words(given.prefix(upTo: (given.lastIndex { $0 != 0 } ?? given.startIndex - 1) + 1))
            }
            let sum = head.reduce(0) { $0 + Int($1) } - field(148, 8).reduce(0) { $0 + Int($1) } + 8 * 0x20
            guard try sum == Self.number(field(148, 8)) else { throw Torn() }
            var path = name(0, 100)
            let (owner, group, size) = (try Self.number(field(108, 8)), try Self.number(field(116, 8)), try Self.number(field(124, 12)))
            let type = field(156, 1).first!, link = name(157, 100), ustar = field(257, 5).elementsEqual("ustar".utf8)
            let (user, team, prefix) = (name(265, 32), name(297, 32), name(345, 155))
            if !prefix.isEmpty, ustar { path = "\(prefix)/\(path)" }
            // An extra record has a header of its own, with a name and an owner in it.
            theirs = theirs || Self.someones(user, team, "\(owner)", "\(group)")
            line += [user, team, "\(owner)", "\(group)", link, ""].joined(separator: " ")
            if type == UInt8(ascii: "x") || type == UInt8(ascii: "g") {
                for (key, value) in try Self.records(try take(size)) { if type == UInt8(ascii: "g") { all[key] = value } else { next[key] = value } }
                try rest(of: size)
                line += path + " "
                continue
            }
            var more = all.merging(next) { _, new in new }
            next = [:]
            if type == UInt8(ascii: "L") || type == UInt8(ascii: "K") {
                let given = try take(size)
                try rest(of: size)
                more[type == UInt8(ascii: "L") ? "path" : "linkpath"] = words(given.prefix(upTo: (given.lastIndex { $0 != 0 } ?? given.startIndex - 1) + 1))
                next = more
                continue
            }
            entries += 1
            guard let held = more["size"].map({ Int($0) }) ?? size else { throw Torn() }
            if let real = more["path"] { line += path + " "; path = real }
            if theirs || Self.someones(more["uname"] ?? "", more["gname"] ?? "", more["uid"] ?? "0", more["gid"] ?? "0") { owned += 1 }
            let plain: Set = ["path", "linkpath", "size", "mtime", "uname", "gname", "uid", "gid"]
            let last = path.unicodeScalars.suffix(from: path.unicodeScalars.lastIndex(of: "/").map { path.unicodeScalars.index(after: $0) } ?? path.unicodeScalars.startIndex)
            if last.starts(with: "._".unicodeScalars) || more.keys.contains(where: { !plain.contains($0) }) { extra += 1 }
            line += more.filter { $0.key != "path" }.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            // As in any name, a dash is only punctuation.
            line = Self.onOneLine(line)
            lines += RawText.encode("\(line) \(String(line.map { $0 == "-" ? " " : $0 }))\n")
            (line, theirs) = ("", false)
            let shown = Self.onOneLine(path)
            text.begin(.init(what: "file", number: entries, name: shown))
            text.addName(at: SearchText.newName)
            guard type == UInt8(ascii: "0") || type == 0 else { continue }
            files += 1
            text.addLines(try take(held))
            try rest(of: held)
        }
        // Nothing follows the end but the zeros that fill the last block.
        guard entries > 0, tar[at...].allSatisfy({ $0 == 0 }) else { throw Torn() }
        text.begin(.init(what: "what is recorded of the entries"))
        text.addLines(lines)
        if owned > 0 { recorded += "\n  an owner or a group other than root and wheel, 0 and 0\n    \(owned) of the archive's \(entries) entries\n" }
        if extra > 0 { recorded += "\n  an extra record of a file: its attributes, or a ._ file of them\n    \(extra) of the archive's \(entries) entries\n" }
        if packed[3] & 0x1C != 0 { recorded += "\n  a name or a comment in gzip's own header\n    the archive\n" }
    }

    /// In octal, or, with its top bit set, a number too big for that.
    private static func number(_ field: ArraySlice<UInt8>) throws -> Int {
        if let first = field.first, first & 0x80 != 0 {
            return try field.dropFirst().reduce(Int(first & 0x7F)) { all, byte in
                let (shifted, over) = all.multipliedReportingOverflow(by: 256)
                guard !over else { throw Torn() }
                return shifted + Int(byte)
            }
        }
        let blank: (UInt8) -> Bool = { $0 == 0 || $0 == 0x20 || (0x09...0x0D).contains($0) }
        let digits = field.drop(while: { blank($0) && $0 != 0 }).prefix { (0x30...0x37).contains($0) }
        guard field.suffix(from: digits.endIndex).allSatisfy(blank), digits.isEmpty ? field.allSatisfy(blank) : true else { throw Torn() }
        return digits.reduce(0) { $0 * 8 + Int($1 - 0x30) }
    }

    private static func someones(_ user: String, _ team: String, _ ids: String...) -> Bool {
        !["", "root"].contains(user) || !["", "wheel"].contains(team) || ids.contains { $0.isEmpty || $0.contains { $0 != "0" } }
    }

    /// An extra record's own: each "LENGTH KEY=VALUE\n".
    private static func records(_ given: ArraySlice<UInt8>) throws -> [(String, String)] {
        var found: [(String, String)] = [], rest = given
        while !rest.isEmpty {
            let digits = rest.prefix(while: \.isDigit)
            guard let length = Int(String(decoding: digits, as: UTF8.self)), length > digits.count + 1, length <= rest.count else { throw Torn() }
            let record = rest.prefix(length).dropFirst(digits.count)
            guard record.first == 0x20, record.last == 0x0A, let equals = record.firstIndex(of: 0x3D), equals > record.startIndex + 1 else { throw Torn() }
            found.append((RawText.decode(record[(record.startIndex + 1)..<equals]), RawText.decode(record[(equals + 1)...].dropLast())))
            rest = rest.dropFirst(length)
        }
        return found
    }

    private static func onOneLine(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { $0 == "\n" || $0 == "\u{1F}" || $0 == "\u{02}" ? " " : $0 }))
    }
}
