import Foundation

/// Each line of an app that starts a Swift or Xcode build with no clean-env in front of it, since a build saves
/// the environment it is given (README.md, "What a build is given"). It reads text alone, and builds nothing.
///
/// A variable counts as what it holds, where it is used; clean-env covers what follows it in the same command.
/// A build this can't settle is named, not passed over, since a mark with a reason answers a false alarm and
/// nothing answers a silent miss; a word it can't tell from a message is passed over.
final class BuildLines {
    typealias Word = ShellText.Word

    static let mark = "RK_NO_CLEAN_ENV"

    private enum Kind { case shell, make, ci }
    /// A line's reason to go without clean-env, or none given.
    private final class Mark {
        let line: Int, reason: String?
        var used = false
        init(_ line: Int, _ reason: String?) { (self.line, self.reason) = (line, reason) }
    }
    /// What a variable is set to: a Makefile's text, a script's word, or an array's words.
    private final class Value {
        enum Held { case text(Bytes), word(Word), words([Word]) }
        let path: String, line: Int
        var held: Held, mark: Int?
        init(_ path: String, _ line: Int, _ held: Held) { (self.path, self.line, self.held) = (path, line, held) }
    }
    private final class File {
        let name: String, text: Bytes, lines: [Bytes], kind: Kind
        /// The names of the files it includes or sources.
        var takes: Set<String> = []
        var sets: [String: [Value]] = [:], exports: Set<String> = [], marks: [Int: Mark] = [:]
        var jobs: [() -> [ShellText.Command]] = []
        init(_ name: String, _ text: Bytes, _ kind: Kind) {
            (self.name, self.text, self.kind) = (name, text, kind)
            lines = text.split(separator: 0x0A, omittingEmptySubsequences: false).map(Bytes.init)
        }
    }
    private struct Origin: Hashable { let name: String, path: String, line: Int }
    private struct Build {
        let path: String, line: Int, tool: String, covered: Bool, mark: Mark?, origin: Origin?, unset: [String]
        var bare = false, left: String?
    }
    private struct Said { let path: String, line: Int, words: String }

    private var files: [String: File] = [:], order: [String] = [], problems: [Said] = []
    private var built: [Build] = [], origins: [Origin] = [], seen: [String: [String]] = [:]
    /// Which of a variable's values this pass takes, when it is set more than once: every one is tried, the
    /// first of each together, then the second.
    private var pass = 0, passes = 1
    private var busy: Set<String> = [], unset: Set<String> = []

    // MARK: - Patterns

    private static func pattern(_ text: String, _ options: NSRegularExpression.Options = [.dotMatchesLineSeparators]) -> NSRegularExpression {
        // ASCII's own, as the files are read by bytes.
        try! NSRegularExpression(pattern: text.replacingOccurrences(of: "\\s", with: "[ \\t\\n\\r\\f\\x0B]").replacingOccurrences(of: "\\w", with: "[A-Za-z0-9_]"), options: options)
    }
    /// The whole of PATTERN's first match in TEXT and each of its groups, nil for one that took no part.
    private static func groups(_ pattern: NSRegularExpression, _ text: String) -> [String?]? {
        guard let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) else { return nil }
        return (0..<match.numberOfRanges).map { match.range(at: $0).location == NSNotFound ? nil : (text as NSString).substring(with: match.range(at: $0)) }
    }
    private static func has(_ pattern: NSRegularExpression, _ text: String) -> Bool { pattern.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) != nil }

    private static let noted = pattern("\\A#+\\s*RK_NO_CLEAN_ENV(?![A-Za-z0-9_])(?::\\s*([^ \\t\\n\\r\\f\\x0B].*))?")
    private static let cleanName = pattern("clean_?env", [.caseInsensitive])
    private static let cleanWord = pattern("(?:\\A|[ \\t\\n\\r\\f\\x0B,/])clean-env(?:[ \\t\\n\\r\\f\\x0B,]|\\z)")
    private static let tools = pattern("(?<![A-Za-z0-9_])(swift|xcodebuild)(?![A-Za-z0-9_\\x03])")
    private static let shellCall = pattern("\\Ashell\\s(.*)\\z"), valueCall = pattern("\\A(?:call\\s+)?([A-Za-z0-9_.-]+)\\s*(?:,.*)?\\z")
    private static let define = pattern("\\A\\s*(?:(?:override|export)\\s+)*define(?![A-Za-z0-9_])"), endef = pattern("\\A\\s*endef(?![A-Za-z0-9_])")
    private static let include = pattern("\\A\\s*(?:-|s)?include\\s+(.*)\\z"), export = pattern("\\A\\s*export\\s+([A-Za-z0-9_ \\t\\n\\r\\f.-]+)\\z")
    private static let assign = pattern("\\A\\s*((?:(?:export|override|private)\\s+)*)(?:[^=:\\n]*:\\s*)?([A-Za-z0-9_.-]+)\\s*(\\+|\\?|::?:?)?=\\s*(.*)\\z")
    private static let oneLine = pattern("\\A[^=]*?:[^;]*;(.*)\\z"), shebang = pattern("\\A#!.*[/ \\t](?:ba|z|da|k)?sh(?:\\s|\\z)")
    private static let key = pattern("\\A(\\s*(?:-\\s+)?)([A-Za-z0-9_-]+):(?:\\s+(.*))?\\z"), item = pattern("\\A(\\s*)-\\s+(.*)\\z"), block = pattern("\\A[|>][-+0-9]*\\s*(?:#.*)?\\z")

    // MARK: - What a build is

    /// Asks something, or sets Xcode up. MEASURED (Xcode 27.3, Swift 6.4.4): those that read a project, a clean
    /// alone and `swift build --show-bin-path` save no environment; the rest open none.
    private static let asks = Set(["version", "showsdks", "showComponent", "list", "downloadComponent", "downloadPlatform", "showBuildSettings", "showdestinations", "resolvePackageDependencies",
                                   "license", "runFirstLaunch", "checkFirstLaunchStatus", "help", "usage"].map { "-" + $0 })
    private static let actions: Set<String> = ["build", "build-for-testing", "test", "test-without-building", "archive", "analyze", "install", "installsrc", "docbuild"]
    /// An option's own word is no action: a build folder is often named build.
    private static let takesWord = Set(["project", "workspace", "target", "scheme", "configuration", "sdk", "arch", "destination", "derivedDataPath", "archivePath", "resultBundlePath", "xcconfig", "testPlan"].map { "-" + $0 })
    /// Commands whose words are text, targets or names to look for, never a command.
    private static let talks: Set<String> = ["echo", "printf", ":", "grep", "rg", "git", "make"]
    private static let leads: Set<String> = ["if", "then", "elif", "else", "while", "until", "do", "!", "{", "}", "time", "exec", "env", "nohup", "command", "xcrun"]
    private static let starts: Set<String> = ["local", "declare", "typeset", "export", "readonly", "then", "do", "else", "if", "while", "!", "{"]

    private static func swiftBuild(_ rest: [String]) -> String? {
        var afterOption = false
        for word in rest {
            if ["build", "test", "run"].contains(word) { return word == "build" && rest.contains("--show-bin-path") ? nil : "swift \(word)" }
            if word.hasPrefix("-") || word.hasPrefix("+") { afterOption = word != "--"; continue }
            if !afterOption || word == "package" || word.hasSuffix(".swift") { return nil }
            afterOption = false
        }
        return nil
    }

    /// Named among another command's words, it is a command only with words of its own to act on.
    private static func xcodeBuild(first: Bool, _ rest: [Word]) -> String? {
        var words: [String] = [], own = false
        for word in rest.map(text) {
            if !own { words.append(word) }
            own = !own && takesWord.contains(word)
        }
        if words.contains(where: asks.contains) || words.contains("clean") && !words.contains(where: actions.contains) { return nil }
        if !first {
            guard let next = words.first, let word = rest.first, !word.quoted || word.ref.name != nil else { return nil }
            let byte = next.utf8.first
            guard byte == 0x2D || byte == 0x24 || byte == ShellText.hidden || actions.contains(next) || (word.sets.map { !$0.adds } ?? false) else { return nil }
        }
        return "xcodebuild"
    }

    private static func text(_ word: Word) -> String { RawText.decode(word.text) }

    // MARK: - Variables

    /// Every file whose variables PATH sees: those it includes or sources, and, since a fragment sees what its
    /// includer does, those that include it and theirs. A file is known by its name alone, as its path may hold
    /// a variable.
    private func sees(_ path: String) -> [String] {
        if let found = seen[path] { return found }
        func spread(_ from: [String], _ next: (File) -> [String]) -> [String] {
            var queue = from, all = Set(from)
            while let at = queue.popLast() { for found in next(files[at]!) where all.insert(found).inserted { queue.append(found) } }
            return Array(all)
        }
        let up = spread([path]) { file in self.order.filter { self.files[$0]!.takes.contains(file.name) } }
        let all = spread(up) { file in self.order.filter { file.takes.contains(self.files[$0]!.name) } }
        let found = [path] + all.filter { $0 != path }.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        seen[path] = found
        return found
    }
    /// NAME's values as PATH sees it: its own, else those of a file it sees, else those a Makefile exports.
    private func values(_ path: String, _ name: String) -> [Value] {
        for at in sees(path) { if let found = files[at]!.sets[name] { return found } }
        for at in order where files[at]!.exports.contains(name) { if let found = files[at]!.sets[name] { return found } }
        return []
    }
    private func taken(_ values: [Value]) -> Value {
        passes = max(passes, values.count)
        return values[min(pass, values.count - 1)]
    }
    private func origin(_ name: String, _ value: Value) -> Int { origins.append(Origin(name: name, path: value.path, line: value.line)); return origins.count - 1 }
    private static func marker(_ value: Value) -> Bytes? { value.mark.map { RawText.encode("\u{1}\(value.path)\u{1}\($0)\u{1}") } }

    /// A Makefile's TEXT as the shell gets it. OPAQUE leaves out what $(shell ...) runs, for a value that ran it
    /// where it was set.
    private func shell(_ path: String, _ text: Bytes, opaque: Bool = false) -> Bytes {
        var out = Bytes(), at = 0
        while at < text.count {
            guard text[at] == 0x24 else {
                let plain = text[at...].prefix { $0 != 0x24 }
                out += plain
                at += plain.count
                continue
            }
            let next = at + 1 < text.count ? text[at + 1] : nil
            if next == 0x24 { out.append(0x24); at += 2; continue }
            guard next == 0x28 || next == 0x7B, let end = Self.close(text, at + 1) else { out.append(ShellText.hidden); at += 2; continue }
            let inside = RawText.decode(text[(at + 2)..<end])
            at = end + 1
            if let call = Self.groups(Self.shellCall, inside) {
                out += opaque ? [ShellText.hidden] : Bytes("$(".utf8) + shell(path, RawText.encode(call[1]!)) + [0x29]
            } else if let call = Self.groups(Self.valueCall, inside) { out += make(path, call[1]!) } else {
                out += Self.has(Self.cleanWord, RawText.decode(shell(path, RawText.encode(inside), opaque: true))) ? Bytes("clean-env".utf8) : [ShellText.hidden]
            }
        }
        return out
    }
    /// Where the ( or { at FROM is closed.
    private static func close(_ text: Bytes, _ from: Int) -> Int? {
        let (open, close): (UInt8, UInt8) = text[from] == 0x28 ? (0x28, 0x29) : (0x7B, 0x7D)
        var depth = 0
        for at in from..<text.count {
            if text[at] == open { depth += 1 } else if text[at] == close { depth -= 1; if depth == 0 { return at } }
        }
        return nil
    }

    private func make(_ path: String, _ name: String) -> Bytes {
        if name == "MAKE" { return Bytes("make".utf8) }
        let all = values(path, name).filter { if case .text = $0.held { true } else { false } }
        guard !all.isEmpty else {
            if name == "RK_CLEAN_ENV", sees(path).contains(where: { files[$0]!.takes.contains("releasekit.mk") }) { return Bytes("clean-env".utf8) }
            if Self.has(Self.cleanName, name) { unset.insert(name) }
            return [ShellText.hidden]
        }
        let value = taken(all)
        guard case .text(let held) = value.held, busy.insert(name).inserted else { return [ShellText.hidden] }
        defer { busy.remove(name) }
        let text = RawText.decode(shell(value.path, held, opaque: true)), found = Self.tools.matches(in: text, range: NSRange(location: 0, length: text.utf16.count))
        guard !found.isEmpty else { return RawText.encode(text) }
        var out = "", from = 0
        for match in found {
            let end = match.range.location + match.range.length
            out += (text as NSString).substring(with: NSRange(location: from, length: end - from)) + "\u{3}\(origin(name, value))\u{3}"
            from = end
        }
        out += (text as NSString).substring(from: from)
        return (Self.marker(value).map { $0 + [0x20] } ?? []) + RawText.encode(out)
    }

    /// WORD as the words it stands for, when it is a variable the file shows.
    private func standsFor(_ path: String, _ word: Word) -> [Word] {
        guard let name = word.ref.name else { return [word] }
        let isBusy = busy.contains("$\(name)"), all = isBusy ? [] : values(path, name), isClean = Self.has(Self.cleanName, name)
        let clean = [Word(Bytes("clean-env".utf8), line: word.line)]
        busy.insert("$\(name)")
        defer { if !isBusy { busy.remove("$\(name)") } }
        guard !all.isEmpty else {
            if isClean { return clean }
            guard let fallback = word.ref.fallback else { return [word] }
            return ShellText.commands(fallback, line: word.line).flatMap { $0 }.flatMap { standsFor(path, $0) }
        }
        let value = taken(all)
        var words: [Word]
        switch value.held {
        case .text(let text): words = ShellText.commands(shell(value.path, text, opaque: true), line: 1).flatMap { $0 }
        case .words(let held): words = held
        case .word(let held):
            // Quoted, a string stays one word, a command only to eval or a shell's -c.
            if word.quoted, !word.ref.all, held.text.contains(where: ShellText.isSpace) {
                var one = held
                (one.line, one.quoted, one.ref) = (word.line, true, .init())
                return [one]
            }
            words = held.ref.name != nil ? [held] : ShellText.commands(held.text, line: 1).flatMap { $0 }
        }
        words = words.flatMap { standsFor(value.path, $0) }
        // Named for it and set to what the text doesn't show, it is taken at its word.
        if isClean, words.count == 1, let only = words.first?.text, only == [ShellText.hidden] || (only.first == 0x24 && only.count > 1 && ShellText.name(only, 1) == only.count - 1) { return clean }
        let from = origin(name, value)
        words = words.map { one in
            var one = one
            (one.line, one.origin) = (word.line, one.origin ?? from)
            return one
        }
        return (Self.marker(value).map { [Word($0, line: word.line)] } ?? []) + words
    }

    // MARK: - Judging

    /// Notes each build COMMAND starts, behind clean-env already or not.
    private func judge(_ path: String, _ command: ShellText.Command, _ covered: Bool) {
        var words = command, covered = covered, mark: Mark?, first = true
        while let word = words.first, Self.leads.contains(Self.text(word)) || word.sets.map({ !word.quoted || !$0.adds }) == true { words.removeFirst() }
        guard let start = words.first.map(Self.text), !["for", "select", "-v", "-V"].contains(start) else { return }
        words = words.flatMap { standsFor(path, $0) }
        for (at, word) in words.enumerated() {
            let whole = Self.text(word)
            if whole.hasPrefix("\u{1}") {
                let parts = whole.components(separatedBy: "\u{1}")
                if parts.count == 4, let line = Int(parts[2]) { mark = files[parts[1]]?.marks[line] }
                continue
            }
            var tool = whole.components(separatedBy: "/").last!, origin = word.origin
            if let from = tool.firstIndex(of: "\u{3}"), let to = tool[tool.index(after: from)...].firstIndex(of: "\u{3}") {
                origin = Int(tool[tool.index(after: from)..<to])
                tool.removeSubrange(from...to)
            }
            let rest = Array(words[(at + 1)...])
            if tool == "clean-env" { covered = true; continue }
            if word.sets.map({ !$0.adds }) == true || Self.leads.contains(tool) { continue }
            if first, Self.talks.contains(tool) { return }
            if tool == "eval" {
                ShellText.commands(Bytes(rest.map(\.text).joined(separator: [0x20])), line: word.line).forEach { judge(path, $0, covered) }
                return
            }
            if ["sh", "bash", "zsh", "dash", "ksh"].contains(tool), let flag = rest.dropLast().firstIndex(where: { one in
                let text = Self.text(one)
                return text.count > 1 && text.hasPrefix("-") && text.hasSuffix("c") && text.dropFirst().utf8.allSatisfy(\.isWordByte)
            }) {
                ShellText.commands(rest[flag + 1].text, line: rest[flag + 1].line).forEach { judge(path, $0, covered) }
                return
            }
            let build = tool == "swift" ? Self.swiftBuild(rest.map(Self.text)) : tool == "xcodebuild" ? Self.xcodeBuild(first: first, rest) : nil
            first = false
            guard let build else { continue }
            built.append(Build(path: path, line: word.line, tool: build, covered: covered, mark: mark, origin: origin.map { origins[$0] }, unset: unset.sorted()))
            return
        }
    }
    /// Judges what READ gives, once for each value a variable of its may hold.
    private func judgeEach(_ path: String, _ read: () -> [ShellText.Command]) {
        (pass, passes) = (0, 1)
        while pass < passes, pass < 8 {
            unset = []
            read().forEach { judge(path, $0, false) }
            pass += 1
        }
        pass = 0
    }

    // MARK: - Reading files

    private func note(_ file: File) -> (Bytes, Int) -> Void {
        { comment, line in
            guard comment.count > Self.mark.utf8.count, let found = Self.groups(Self.noted, RawText.decode(comment)) else { return }
            if file.marks[line] == nil { file.marks[line] = Mark(line, found[1]) }
        }
    }
    /// Whether a line goes on to the next, by an odd number of \ at its end.
    private static func goesOn(_ line: Bytes) -> Bool { line.reversed().prefix { $0 == 0x5C }.count % 2 == 1 }

    /// The line a command that LINE is part of starts on.
    private static func start(_ file: File, _ line: Int) -> Int {
        var line = line
        while line > 1, goesOn(file.lines[line - 2]) { line -= 1 }
        return line
    }
    /// The mark on the command that starts at LINE: on it, or in the comment above.
    private static func marked(_ file: File, _ line: Int) -> Mark? {
        let start = start(file, line)
        func isComment(_ line: Bytes) -> Bool {
            let rest = line.drop(while: ShellText.isSpace)
            return rest.first == 0x23 || ("-@+".utf8.contains(rest.first ?? 0) && rest.dropFirst().drop(while: ShellText.isSpace).first == 0x23)
        }
        var at = start - 1
        while at >= 1, isComment(file.lines[at - 1]) { if let mark = file.marks[at] { return mark }; at -= 1 }
        at = start
        while at <= file.lines.count, Self.start(file, at) == start { if let mark = file.marks[at] { return mark }; at += 1 }
        return nil
    }

    private func set(_ file: File, _ name: String, adds: Bool, _ value: Value) {
        guard adds, let had = file.sets[name], !had.isEmpty else { file.sets[name, default: []].append(value); return }
        for one in had {
            switch (one.held, value.held) {
            case (.text(let text), .text(let more)): one.held = .text(text + [0x20] + more)
            case (.words(let words), .words(let more)): one.held = .words(words + more)
            default: break
            }
        }
    }

    private func readShell(_ path: String, _ file: File) {
        let commands = ShellText.commands(file.text, line: 1, note: note(file))
        for command in commands {
            let words = command.drop { word in
                let text = Self.text(word)
                return Self.starts.contains(text) || text.hasPrefix("-") && text.utf8.count > 1 && text.dropFirst().utf8.allSatisfy(\.isWordByte)
            }
            if words.count > 1, [".", "source"].contains(Self.text(words.first!)), let name = Self.text(words.dropFirst().first!).components(separatedBy: "/").last, !name.isEmpty { file.takes.insert(name) }
            for word in words {
                guard let (name, adds, from) = word.sets else { break }
                if let elements = word.elements { set(file, name, adds: adds, Value(path, word.line, .words(elements))) } else {
                    var held = Word(Bytes(word.text[from...]), line: word.line)
                    (held.quoted, held.ref) = (word.quoted, word.value ?? .init())
                    set(file, name, adds: adds, Value(path, word.line, .word(held)))
                }
            }
        }
        file.jobs = [{ commands }]
    }

    private func readMake(_ path: String, _ file: File) {
        let note = note(file)
        func recipe(_ text: Bytes, _ line: Int) {
            file.jobs.append { [unowned self] in
                let text = shell(path, text), rest = text.drop { ShellText.isSpace($0) || "@+-".utf8.contains($0) }
                return ShellText.commands(Bytes(rest), line: line + text.prefix(text.count - rest.count).filter { $0 == 0x0A }.count, note: note)
            }
        }
        var defining = false, at = 0
        while at < file.lines.count {
            let line = at + 1
            var bytes = file.lines[at]
            while at < file.lines.count - 1, Self.goesOn(bytes) { at += 1; bytes += [0x0A] + file.lines[at] }
            at += 1
            if bytes.first == 0x09, !defining { recipe(bytes, line); continue }
            if defining { if Self.has(Self.endef, RawText.decode(bytes)) { defining = false } else { recipe(bytes, line) }; continue }
            if Self.has(Self.define, RawText.decode(bytes)) { defining = true; continue }
            if let comment = bytes.indices.first(where: { bytes[$0] == 0x23 && ($0 == 0 || bytes[$0 - 1] != 0x5C) }) {
                let words = Bytes(bytes[comment...])
                bytes = Bytes(bytes[..<comment])
                note(words, line + bytes.filter { $0 == 0x0A }.count)
            }
            var text = RawText.decode(bytes)
            if let taken = Self.groups(Self.include, text) {
                for word in taken[1]!.split(whereSeparator: \.isWhitespace) { file.takes.insert(String(word.split(separator: "/").last ?? "")) }
                continue
            }
            if let found = Self.groups(Self.assign, text) {
                text = found[4]!.replacingOccurrences(of: "\\\n", with: " ")
                if found[1]!.contains("export") { file.exports.insert(found[2]!) }
                set(file, found[2]!, adds: found[3] == "+", Value(path, line, .text(RawText.encode(text))))
            } else if let names = Self.groups(Self.export, text) { file.exports.formUnion(names[1]!.split(whereSeparator: \.isWhitespace).map(String.init)) }
            else if let one = Self.groups(Self.oneLine, text) { recipe(RawText.encode(one[1]!), line); continue }
            // What make itself runs, wherever it stands outside a recipe.
            let runs = RawText.encode(text)
            guard text.contains("$(shell") || text.contains("${shell") else { continue }
            file.jobs.append { [unowned self] in
                var commands: [ShellText.Command] = [], at = 0
                while at + 1 < runs.count {
                    guard runs[at] == 0x24, runs[at + 1] == 0x28, let end = Self.close(runs, at + 1) else { at += 1; continue }
                    let call = Bytes(runs[at...end])
                    if call.begins("$(shell"), call.count > 7, ShellText.isSpace(call[7]) { commands += ShellText.commands(shell(path, call), line: line) }
                    at = end + 1
                }
                return commands
            }
        }
    }

    /// A CI file's commands: what its run and script keys hold, on their own line, in a block or in a list.
    private func readCI(_ file: File) {
        let note = note(file)
        var list = -1, at = -1
        let lines = file.lines.map { RawText.decode($0) }
        while at + 1 < lines.count {
            at += 1
            var line = at + 1, indent: Int, value: String
            let bare = lines[at].drop { $0.isWhitespace }
            if bare.hasPrefix("#") { note(RawText.encode(String(bare)), line); continue }
            if let found = Self.groups(Self.key, lines[at]) {
                (indent, value) = (found[1]!.utf8.count, found[3] ?? "")
                let runs = ["run", "command", "script", "before_script", "after_script"].contains(found[2]!)
                list = runs && value.isEmpty ? indent : -1
                guard runs, !value.isEmpty else { continue }
            } else if list >= 0, let found = Self.groups(Self.item, lines[at]) { (indent, value) = (found[1]!.utf8.count, found[2]!) } else { continue }
            if Self.has(Self.block, value) {
                var block: [String] = []
                while at < lines.count - 1, case let next = lines[at + 1], next.allSatisfy(\.isWhitespace) || next.prefix(while: \.isWhitespace).count > indent { block.append(next); at += 1 }
                let margin = block.first { !$0.allSatisfy(\.isWhitespace) }.map { $0.prefix(while: \.isWhitespace) } ?? ""
                value = block.map { $0.hasPrefix(margin) ? String($0.dropFirst(margin.count)) : $0 }.joined(separator: "\n")
                line += 1
            } else if value.count > 1, let quote = value.first, quote == "\"" || quote == "'", value.last == quote { value = String(value.dropFirst().dropLast()) }
            let (held, from) = (RawText.encode(value), line)
            file.jobs.append { ShellText.commands(held, line: from, note: note) }
        }
    }

    // MARK: - The run

    /// The files git tracks in an app that are a Makefile or *.mk, a shell script by its name or first line, or
    /// a CI file, but nothing in a folder named vendor, which is another repository's to fix.
    private func read(_ app: String, _ paths: [String]) {
        for path in paths where !"/\(path)".contains("/vendor/") {
            let whole = "\(app)/\(path)", name = path.components(separatedBy: "/").last!
            var about = stat()
            guard lstat(whole, &about) == 0, about.st_mode & S_IFMT == S_IFREG else { continue }
            let ending = name.split(separator: ".", omittingEmptySubsequences: false).dropFirst().last.map(String.init)
            var kind: Kind? = ["Makefile", "makefile", "GNUmakefile"].contains(name) || ending == "mk" ? .make
                : (path.hasPrefix(".github/") || path.hasPrefix(".circleci/")) && ["yml", "yaml"].contains(ending) || name == ".gitlab-ci.yml" ? .ci
                : ["sh", "bash", "zsh", "command"].contains(ending) ? .shell : nil
            guard let start = Self.start(of: whole) else { problems.append(Said(path: path, line: 1, words: "can't be read, so its build lines weren't looked at")); continue }
            if kind == nil, start.begins("#!"), Self.has(Self.shebang, RawText.decode(start)) { kind = .shell }
            guard let kind, let bytes = try? Files.read(whole) else { continue }
            files[path] = File(name, bytes.contains(0x0D) ? Self.unixLines(bytes) : bytes, kind)
            order.append(path)
        }
        for path in order {
            let file = files[path]!
            switch file.kind { case .shell: readShell(path, file); case .make: readMake(path, file); case .ci: readCI(file) }
        }
    }
    /// Its first line, or as much of it as names a shell; nil where it can't be read.
    private static func start(of path: String) -> Bytes? {
        let file = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { Darwin.close(file) }
        var bytes = Bytes(repeating: 0, count: 512)
        let count = Darwin.read(file, &bytes, bytes.count)
        return count < 0 ? nil : Bytes(bytes.prefix(count).prefix { $0 != 0x0A })
    }
    private static func unixLines(_ bytes: Bytes) -> Bytes {
        bytes.indices.compactMap { bytes[$0] == 0x0D && $0 + 1 < bytes.count && bytes[$0 + 1] == 0x0A ? nil : bytes[$0] }
    }

    /// Every name a $ stands in front of somewhere, as $NAME, $(NAME) or $(call NAME.
    private func namesUsed() -> Set<String> {
        var used: Set<String> = []
        for file in files.values {
            let text = file.text
            var at = 0
            while let dollar = text[at...].firstIndex(of: 0x24) {
                at = dollar + 1
                var from = at
                if from < text.count, text[from] == 0x28 || text[from] == 0x7B { from += 1 }
                for from in [from, text[from...].begins("call") ? from + 4 + text[(from + 4)...].prefix(while: ShellText.isSpace).count : from] {
                    let run = text[from...].prefix { $0.isWordByte || $0 == 0x2E || $0 == 0x2D }
                    for end in run.indices where end + 1 == run.endIndex || !run[end + 1].isWordByte { used.insert(String(decoding: run[run.startIndex...end], as: UTF8.self)) }
                }
            }
        }
        return used
    }

    /// Each build line there is, and what is wrong.
    private func look() -> [Build] {
        for path in order { for value in files[path]!.sets.values.joined() { value.mark = Self.marked(files[path]!, value.line)?.line } }
        for path in order { files[path]!.jobs.forEach { judgeEach(path, $0) } }
        // A variable nothing uses is judged where it is set: what does use it may be somewhere this can't see. A
        // string of a script's may be only a message.
        let used = namesUsed()
        for path in order {
            for (name, values) in files[path]!.sets.sorted(by: { $0.key < $1.key }) where !used.contains(name) {
                for value in values {
                    switch value.held {
                    case .word: break
                    case .words(let words): judgeEach(path) { [words] }
                    case .text(let text): judgeEach(path) { ShellText.commands(self.shell(path, text, opaque: true), line: value.line) }
                    }
                }
            }
        }
        var lines: [String: Build] = [:]
        for var build in built {
            let mark = build.covered ? nil : build.mark ?? Self.marked(files[build.path]!, build.line)
            mark?.used = true
            build.left = mark.map { $0.reason ?? "no reason given" }
            build.bare = !build.covered && mark == nil
            let at = "\(build.path)\0\(build.line)\0\(build.tool)"
            if lines[at] == nil || build.bare { lines[at] = build }
        }
        for path in order {
            for mark in files[path]!.marks.values {
                if mark.reason == nil { problems.append(Said(path: path, line: mark.line, words: "\(Self.mark) gives no reason: say after it why the line goes without clean-env, # \(Self.mark): REASON")) }
                else if !mark.used { problems.append(Said(path: path, line: mark.line, words: "\(Self.mark) leaves out no build line, on this one or right below: take it away")) }
            }
        }
        return Array(lines.values)
    }

    private func words(_ build: Build) -> String {
        let make = files[build.path]!.kind == .make
        let kit = (make ? String(repeating: "../", count: build.path.filter { $0 == "/" }.count) : "") + "vendor/ReleaseKit"
        if let name = build.unset.first {
            return "\(build.tool) starts with no clean-env in front, since nothing this Makefile holds or includes sets \(name): set it to \(kit)/bin/clean-env, or include \(kit)/releasekit.mk for RK_CLEAN_ENV"
        }
        let included = make && sees(build.path).contains { files[$0]!.takes.contains("releasekit.mk") || files[$0]!.sets["RK_CLEAN_ENV"] != nil }
        let place = build.origin.map { ", or of what \($0.name) holds, set \($0.path == build.path ? "on line \($0.line)" : "in \($0.path):\($0.line)")" } ?? ""
        return "\(build.tool) starts with no clean-env in front, so its build folder keeps the environment it is given, credentials included: put \(included ? "$(RK_CLEAN_ENV)" : "\(kit)/bin/clean-env") right in front of it\(place)"
    }

    /// `build-lines [--list] APP`: FILE:LINE and what to do for each, at 1; with --list, every build line it
    /// sees instead; 3 when git can't list APP's files.
    static func run(_ words: [String], _ world: World) -> Outcome {
        let list = words.first == "--list", rest = list ? Array(words.dropFirst()) : words
        guard rest.count == 1, case let app = world.path(rest[0]), Files.isFolder(app) else { return Outcome(status: 2, err: "usage: build-lines [--list] APP\n") }
        // The whole list before any of it is used: one git couldn't finish is no list.
        guard let listed = world.git(["ls-files", "-z"], in: app), listed.status == 0 else { return Outcome(status: 3) }
        let lines = BuildLines()
        lines.read(app, listed.parts)
        let builds = lines.look(), bare = builds.filter(\.bare)
        var said = list ? builds.map { build in
            Said(path: build.path, line: build.line, words: build.bare ? "\(build.tool), with no clean-env" : build.left.map { "\(build.tool), left out: \($0)" } ?? "\(build.tool), behind clean-env")
        } : bare.map { Said(path: $0.path, line: $0.line, words: lines.words($0)) } + lines.problems
        said.sort { one, other in
            one.path != other.path ? one.path.utf8.lexicographicallyPrecedes(other.path.utf8) : one.line != other.line ? one.line < other.line : one.words < other.words
        }
        func shown(_ path: String) -> String { String(String.UnicodeScalarView(path.unicodeScalars.map { $0.value < 0x20 || $0.value == 0x7F ? "?" : $0 })) }
        let how = "a build line that must go without clean-env says why, at its end or in a comment right above: # \(mark): REASON\n"
        return Outcome(status: said.isEmpty || list ? 0 : 1, out: said.map { "\(shown($0.path)):\($0.line): \($0.words)\n" }.joined() + (bare.isEmpty || list ? "" : how))
    }
}
