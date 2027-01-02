/// A line a diff adds, by the file's path from the repository's root and its number there.
struct AddedLine: Equatable {
    let file: String
    let line: Int
    let text: ArraySlice<UInt8>
}

/// What git's own diff says is added. Every form is asked of git with its words settled here, so that
/// no setting of a person's changes what is read.
enum Diff {
    /// For the search for private details: every byte a commit adds, a binary's too, and every name,
    /// with git's own list of the files before the lines themselves.
    static let whole = ["--raw", "--unified=0", "--patch", "--full-index", "--text", "--no-renames", "--no-color", "--no-ext-diff", "--no-textconv",
                        "--src-prefix=", "--dst-prefix=", "--submodule=short", "--ignore-submodules=none"]
    /// For the rules on lines: none of a renamed file's old ones, and none of what git takes for binary.
    static let lines = ["--unified=0", "--patch", "--find-renames", "--diff-filter=AMRT", "--no-color", "--no-ext-diff", "--no-textconv",
                        "--src-prefix=a/", "--dst-prefix=b/"]

    struct Torn: Error {}

    /// Adds to TEXT all that one commit's DIFF, asked by `whole`, adds: how many files that is. A merge
    /// shows a column for each parent, and a line new to all is new. BLOB gives a file git shows no
    /// lines of, by its id. Throws where the lines are of fewer files, or others, than git lists.
    static func read(_ diff: ArraySlice<UInt8>, commit: String = "", into text: inout SearchText, added: ((AddedLine) -> Void)? = nil,
                     blob: (String) throws -> ArraySlice<UInt8>) throws -> Int {
        var names: [String] = [], quotedNames: [ArraySlice<UInt8>] = []
        var number = 0, previous: ArraySlice<UInt8> = [], inHunk = false, link = false, unnamed = false
        var columns = 1, at = 0, id = ""
        try diff.eachLine { line in
            // Only a line of a hunk starts with one of these before the next "diff" line.
            if inHunk, let first = line.first, first == 0x2B || first == 0x2D || first == 0x20 || first == 0x5C {
                let marks = line.prefix(columns)
                if marks.contains(0x2D) || marks.contains(0x5C) { return }
                if !marks.contains(0x20) {
                    let words = line.dropFirst(columns)
                    text.add(words, at: at)
                    if link { text.addSpaced(words, at: at) }
                    added?(AddedLine(file: names[number - 1], line: at, text: words))
                }
                at += 1
            } else if line.begins("diff --") {
                // A file that became a link has two of these, and is one file to git.
                if line != previous { number += 1 }
                previous = line
                guard number <= names.count, line.ends(with: quotedNames[number - 1]) else { throw Torn() }
                (inHunk, link, unnamed) = (false, false, true)
                text.begin(.init(commit: commit, what: "file", number: number, name: names[number - 1]))
            } else if line.begins(":") {
                guard number == 0, let tab = line.firstIndex(of: 0x09) else { throw Torn() }
                quotedNames.append(line[(tab + 1)...])
                names.append(name(line[(tab + 1)...]))
            } else if line.begins("@@") {
                if unnamed { text.addName(at: SearchText.oldName); unnamed = false }
                columns = line.prefix(while: { $0 == 0x40 }).count - 1
                let words = line.split(separator: 0x20, maxSplits: columns + 3)
                guard words.count > columns + 1, let from = start(words[columns + 1]) else { throw Torn() }
                (at, inHunk) = (from, true)
            } else if !inHunk {
                if line.ends(with: " 120000".utf8) { link = true }
                if line.begins("new file mode ") {
                    text.addName(at: SearchText.newName)
                    unnamed = false
                } else if line.begins("index ") {
                    let ids = line.dropFirst(6).prefix { $0 != 0x20 }
                    id = String(decoding: ids.suffix(from: (ids.lastIndex(of: 0x2E) ?? ids.startIndex - 1) + 1), as: UTF8.self)
                } else if line.begins("Binary files ") {
                    // MEASURED (git 2.54): for a merge, --text counts for nothing.
                    if unnamed { text.addName(at: SearchText.oldName); unnamed = false }
                    if id.contains(where: { $0 != "0" }) {
                        var place = 0
                        try blob(id).eachLine { line in
                            place += 1
                            text.add(line, at: place)
                            if link { text.addSpaced(line, at: place) }
                        }
                    }
                }
            }
        }
        guard number == names.count else { throw Torn() }
        return number
    }

    /// The lines a diff asked by `lines` adds.
    static func added(_ diff: Bytes) throws -> [AddedLine] {
        var lines: [AddedLine] = [], file = "", at = 0, inHead = false
        try diff.eachLine { line in
            if line.begins("diff --git ") { (inHead, file) = (true, "") } else if inHead, line.begins("+++ ") {
                var given = line.dropFirst(4)
                // git marks the end of a name with a blank in it.
                if given.last == 0x09 { given.removeLast() }
                file = name(given)
                if file.hasPrefix("b/") { file.removeFirst(2) }
            } else if line.begins("@@ ") {
                let words = line.split(separator: 0x20, maxSplits: 4)
                guard words.count > 2, let from = start(words[2]) else { throw Torn() }
                (at, inHead) = (from, false)
            } else if !inHead, line.first == 0x2B {
                lines.append(AddedLine(file: file, line: at, text: line.dropFirst()))
                at += 1
            }
        }
        return lines
    }

    /// The line a hunk's "+12,3" starts at.
    private static func start(_ range: ArraySlice<UInt8>) -> Int? {
        guard range.first == 0x2B else { return nil }
        return Int(String(decoding: range.dropFirst().prefix { $0 != 0x2C }, as: UTF8.self))
    }

    /// A file's name as it is: git quotes one with a mark of its own in it.
    static func name(_ given: ArraySlice<UInt8>) -> String {
        guard given.count >= 2, given.first == 0x22, given.last == 0x22 else { return RawText.decode(given) }
        var name = Bytes(), escaped = false
        for byte in given.dropFirst().dropLast() {
            if escaped {
                escaped = false
                if "abfnrtv".utf8.contains(byte) { name.append(0x20) } else if byte == 0x22 || byte == 0x5C { name.append(byte) } else { name += [0x5C, byte] }
            } else if byte == 0x5C { escaped = true } else { name.append(byte) }
        }
        return RawText.decode(name[...])
    }
}
