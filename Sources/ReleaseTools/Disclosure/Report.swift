/// The finds as they are said: kind by kind, each place once, and never the text. A name that is a find,
/// of any kind, is shown as its number everywhere.
struct Report {
    /// A command that gives a numbered file's name back, asked for only once one is numbered.
    var fileLookup: () -> String = { "" }
    var refLookup = ""
    /// Whether an editor wrote the message, with git's own comments in it.
    var edited = false

    func words(_ finds: [Find], in text: SearchText) -> String {
        struct Said: Hashable { let kind, place: String }
        struct InPart: Hashable { let part: SearchText.Part; let kind: String }
        // A place below 0 is a name.
        let hidden = Set(finds.filter { text.place($0.line) < 0 }.map { text.part($0.line).name })
        // What a joined-up paragraph says again counts only where no line of it did.
        let whole = Set(finds.filter { $0.line < text.ownLines }.map { InPart(part: text.part($0.line), kind: $0.kind) })
        var words = "", kind: String?, said: Set<Said> = [], numberedFile = false, numberedRef = false, commented = false
        for find in finds {
            let part = text.part(find.line), line = text.place(find.line)
            if line == SearchText.oldName { continue }
            if find.line >= text.ownLines, whole.contains(InPart(part: part, kind: find.kind)) { continue }
            var place = part.commit.isEmpty ? "" : part.commit + " "
            if line == SearchText.newName || (part.number > 0 && hidden.contains(part.name)) {
                place += "\(part.what) \(part.number):" + (line == SearchText.newName ? " its name" : "\(line)")
                if part.what == "file" { numberedFile = true } else { numberedRef = true }
            } else if part.number == 0 { place += "\(part.what):\(line)" } else {
                place += (part.what == "file" ? "" : part.what + " ") + "\(part.name):\(line)"
            }
            guard said.insert(Said(kind: find.kind, place: place)).inserted else { continue }
            if find.kind != kind { words += "\n  \(find.kind)\n" }
            kind = find.kind
            words += "    \(place)\n"
            commented = commented || (edited && text.comments.contains(line))
        }
        if commented {
            words += "\nA line of the message that starts with # may be a comment of git, which names the\nfiles there: git commit -m has none.\n"
        }
        if numberedFile {
            words += "\nA file whose name is itself a find is given by its number, N. In a terminal of your own:\n  \(fileLookup())\n"
        }
        if numberedRef { words += "\nSo is a branch or a tag:\n  \(refLookup)\n" }
        return words
    }
}
