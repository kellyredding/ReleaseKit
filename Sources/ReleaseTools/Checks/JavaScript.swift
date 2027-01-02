import Foundation
import JavaScriptCore

/// The JavaScript an app holds in Swift strings, which Xcode takes for plain text, so an error in one would
/// show only when a page runs it (README.md, "JavaScript in an app"): each multi-line string with the line
/// `// js-validate` above its declaration, read as Swift makes it.
struct MarkedScripts {
    static let mark = "// js-validate"
    private static let quotes = "\"\"\""

    struct Script: Equatable {
        var line: Int, name: String, text: String
        /// The source line each line of the text came from.
        var from: [Int]
        /// A \(...) in it ended inside a /* comment.
        var cut = false
    }
    enum Found: Equatable { case script(Script), fault(line: Int, String) }
    private struct Fault: Error { let line: Int, words: String }

    private let lines: [[Unicode.Scalar]], trimmed: [String]
    /// What is wrong with a text, or nil.
    private let wrong: (String) -> Bool

    init(_ source: String, wrong: @escaping (String) -> Bool) {
        lines = source.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map(Array.init)
        trimmed = lines.map { Self.trim(String(String.UnicodeScalarView($0))) }
        self.wrong = wrong
    }
    private static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func matches(_ pattern: NSRegularExpression, _ text: String) -> [NSTextCheckingResult] {
        pattern.matches(in: text, range: NSRange(location: 0, length: text.utf16.count))
    }
    private static let marks = try! NSRegularExpression(pattern: "(?i)(?:^|[^`A-Za-z0-9_-])(?:js[-_ ]?validate|validate[-_ ]?js)(?![A-Za-z0-9_`])")
    private static let declares = try! NSRegularExpression(pattern: "\\b(?:let|var|func)\\b")
    private static let names = try! NSRegularExpression(pattern: "(?:let|var)\\s+(\\w+)")

    /// How many #s a line opens a multi-line string with, or nil for one that opens none.
    private static func opens(_ line: some StringProtocol) -> Int? {
        let line = trim("." + line).dropFirst()
        guard line.hasSuffix(quotes) else { return nil }
        return line.dropLast(3).reversed().prefix { $0 == "#" }.count
    }
    /// The line that closes the string opened on line OPEN, or the number of lines.
    private func closing(_ open: Int, _ hashes: Int = 0) -> Int {
        ((open + 1)..<max(lines.count, open + 1)).first { trimmed[$0].hasPrefix(Self.quotes + String(repeating: "#", count: hashes)) } ?? lines.count
    }
    /// Whether the line that closes one string opens another.
    private func reopens(_ close: Int) -> Int? { close < lines.count ? Self.opens(trimmed[close].dropFirst(3)) : nil }
    private func isNote(_ line: Int) -> Bool { trimmed[line].hasPrefix("//") }

    // MARK: - What Swift makes of one

    /// Where the string that opens at AT ends, or AT itself when none does: a quote in a \(...) within it is
    /// that expression's own.
    private static func quoted(_ text: [Unicode.Scalar], _ at: Int) -> Int {
        var i = at + 1
        while i < text.count, text[i] != "\n" {
            if text[i] == "\"" { return i }
            if text[i] == "\\" {
                i += 1
                if i < text.count, text[i] == "(" {
                    guard let end = bracket(text, i) else { return at }
                    i = end
                }
            }
            i += 1
        }
        return at
    }
    /// Where the ( at AT is closed. A ) in quotes ends nothing.
    private static func bracket(_ text: [Unicode.Scalar], _ at: Int) -> Int? {
        var depth = 0, i = at
        while i < text.count {
            switch text[i] {
            case "\"": i = quoted(text, i)
            case "(": depth += 1
            case ")": depth -= 1; if depth == 0 { return i }
            default: break
            }
            i += 1
        }
        return nil
    }

    /// The string between lines OPEN and CLOSE. The source's \n is a real newline by then, which a regular
    /// expression can't hold. \(...) becomes 0.
    private func made(_ open: Int, _ close: Int, _ name: String) throws -> Script {
        let indent = close < lines.count ? Array(lines[close].prefix { $0 == " " || $0 == "\t" }) : []
        let source = Array((open + 1 < close ? lines[(open + 1)..<close] : []).map { $0.starts(with: indent) ? Array($0.dropFirst(indent.count)) : $0 }.joined(separator: ["\n"]))
        let simple: [Unicode.Scalar: Unicode.Scalar] = ["t": "\t", "r": "\r", "0": "\0", "\\": "\\", "\"": "\"", "'": "'"]
        var script = Script(line: open + 1, name: name, text: "", from: [open + 2]), out = String.UnicodeScalarView(), at = open + 2, i = 0
        while i < source.count {
            defer { i += 1 }
            if source[i] == "\n" { at += 1; script.from.append(at) }
            guard source[i] == "\\" else { out.append(source[i]); continue }
            i += 1
            let next = i < source.count ? source[i] : nil
            if let next, let plain = simple[next] { out.append(plain); continue }
            if next == "n" { script.from.append(at); out.append("\n"); continue }
            if let end = source[i...].firstIndex(where: { $0 != " " && $0 != "\t" }), source[end] == "\n" { at += 1; i = end; continue }
            if next == "u", i + 1 < source.count, source[i + 1] == "{", let end = source[i...].firstIndex(of: "}"), (1...8).contains(end - i - 2),
               let value = UInt32(String(String.UnicodeScalarView(source[(i + 2)..<end])), radix: 16), let scalar = Unicode.Scalar(value) { out.append(scalar); i = end; continue }
            guard next == "(" else { throw Fault(line: at, words: "\\\(next.map(String.init) ?? "") isn't an escape Swift knows") }
            guard let end = Self.bracket(source, i) else { throw Fault(line: at, words: "a \\( that never ends: a \"\"\" string or a /* ) */ comment inside one isn't read") }
            let inside = String(String.UnicodeScalarView(source[i..<end]))
            if let opened = inside.range(of: "/*", options: .backwards) { script.cut = script.cut || inside.range(of: "*/", options: .backwards).map { $0.lowerBound < opened.lowerBound } ?? true }
            at += source[i..<end].filter { $0 == "\n" }.count
            i = end
            out.append("0")
        }
        script.text = String(out)
        return script
    }

    // MARK: - Those a file marks

    /// Each marked string, and each that should have been marked.
    func found() -> [Found] {
        var found: [Found] = [], claimed: Set<Int> = [], i = 0
        while i < lines.count {
            defer { i += 1 }
            guard trimmed[i] == Self.mark else {
                // A mark that isn't read is a comment all the same, so jsValidate in code is none, and nor is
                // one a sentence names with a ` around it.
                let line = trimmed[i], notes = ["//", "/*"].compactMap { line.range(of: $0)?.lowerBound } + (line.hasPrefix("*") ? [line.startIndex] : [])
                if let from = notes.min(), !Self.matches(Self.marks, String(line[from...])).isEmpty {
                    found.append(.fault(line: i + 1, "a mark that isn't read: write \(Self.mark) alone on the line above the string"))
                }
                continue
            }
            var open = i + 1
            while open <= i + 3, open < lines.count, trimmed[open] != Self.mark, isNote(open) || Self.opens(trimmed[open]) == nil { open += 1 }
            // A second declaration is another's string, and the mark's own has none.
            let declared = (open < lines.count ? trimmed[(i + 1)...open] : []).filter { !$0.hasPrefix("//") }.joined(separator: " ")
            guard open <= i + 3, open < lines.count, trimmed[open] != Self.mark, Self.matches(Self.declares, declared).count <= 1 else {
                found.append(.fault(line: i + 1, "\(Self.mark) has no \(Self.quotes) string below it"))
                continue
            }
            let name = Self.matches(Self.names, declared).first.map { (declared as NSString).substring(with: $0.range(at: 1)) } ?? "a string"
            // A string opened where this one closes is under the same mark.
            while true {
                claimed.insert(open)
                guard (open == i ? reopens(open) : Self.opens(trimmed[open])) == 0 else {
                    found.append(.fault(line: open + 1, "\(name) is a #\(Self.quotes) string, which isn't read: write it as a plain \(Self.quotes) one"))
                    break
                }
                let close = closing(open)
                guard close < lines.count else { found.append(.fault(line: open + 1, "\(name) never ends")); break }
                do { found.append(.script(try made(open, close, name))) } catch {
                    let fault = error as! Fault
                    found.append(.fault(line: fault.line, "\(name): \(fault.words)"))
                }
                i = close
                guard reopens(close) != nil else { break }
                open = close
            }
        }
        if found.contains(where: { if case .script = $0 { true } else { false } }) { found += forgotten(claimed) }
        return found
    }

    /// In a file that marks its scripts, each other string that is one: it parses, and holds more than words.
    private func forgotten(_ claimed: Set<Int>) -> [Found] {
        var found: [Found] = [], i = 0
        while i < lines.count {
            defer { i += 1 }
            guard !isNote(i), let hashes = Self.opens(trimmed[i]) else { continue }
            let close = closing(i, hashes)
            if hashes == 0, !claimed.contains(i) {
                let text = (try? made(i, close, "").text) ?? ""
                if text.contains(where: { ";(=".contains($0) }), !wrong(text) {
                    found.append(.fault(line: i + 1, "this string is JavaScript with no mark: write \(Self.mark) on the line above it"))
                }
            }
            // A closing line that opens another string is read again.
            i = reopens(close) != nil ? close - 1 : close
        }
        return found
    }
}

/// `js-check [--list] [FOLDER [MORE...]]`: each marked string and each .js file under the folders, parsed by
/// JavaScriptCore, the engine a web view runs, and never run.
enum JavaScriptCheck {
    /// What is wrong with a text, and the line of it that is on.
    final class Parser {
        private let context = JSGlobalContextCreate(nil)
        deinit { JSGlobalContextRelease(context) }
        private func string(_ value: JSStringRef?) -> String {
            guard let value else { return "" }
            defer { JSStringRelease(value) }
            return String(utf16CodeUnits: JSStringGetCharactersPtr(value), count: JSStringGetLength(value))
        }

        func wrong(_ text: String) -> (line: Int, words: String)? {
            let units = Array(text.utf16), script = JSStringCreateWithCharacters(units, units.count)
            defer { JSStringRelease(script) }
            var thrown: JSValueRef?
            if JSCheckScriptSyntax(context, script, nil, 1, &thrown) { return nil }
            let name = JSStringCreateWithUTF8CString("line"), error = JSValueToObject(context, thrown, nil)
            defer { JSStringRelease(name) }
            let line = error.map { JSValueToNumber(context, JSObjectGetProperty(context, $0, name, nil), nil) } ?? 1
            return (line.isFinite ? max(1, Int(line)) : 1, string(JSValueToStringCopy(context, thrown, nil)))
        }

        private static let top = try! NSRegularExpression(pattern: "(?m)^(?:import|export|await|return)\\b|^[^\\s/][^={\\n]*=[ \\t]*await\\b")
        private static let body = try! NSRegularExpression(pattern: "\\b(?:await|return)\\b")
        /// Whether TEXT has at its top what a module or a function's body may hold: at the margin, or anywhere
        /// an async function's body would take it.
        func isTopped(_ text: String) -> Bool {
            func has(_ pattern: NSRegularExpression) -> Bool { pattern.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) != nil }
            return has(Self.top) || (has(Self.body) && wrong("(async function () {\n\(text)\n})") == nil)
        }
    }

    /// One file's: each script as --list names it, and each mistake. Not PARSING, a script is only named.
    static func read(_ file: String, _ source: String, _ parser: Parser, parsing: Bool = true) -> (scripts: [String], mistakes: [String]) {
        let source = source.replacingOccurrences(of: "\r\n", with: "\n"), lines = source.components(separatedBy: "\n")
        var scripts: [String] = [], mistakes: [String] = []
        func look(_ text: String, _ line: Int, _ name: String?, _ from: [Int]?, cut: Bool) {
            scripts.append("\(file):\(line): \(name ?? "the whole file")")
            guard parsing, let bad = parser.wrong(text) else { return }
            let at = from.map { $0[min(bad.line, $0.count) - 1] } ?? bad.line
            let why = (parser.isTopped(text) ? " (read as a page's script, not a module or a function's body)" : "") + (cut ? " (a /* ) */ comment inside a \\(…) isn't read)" : "")
            mistakes.append("\(file):\(at): \(name.map { "\($0): " } ?? "")\(bad.words)\(why)\n    \(at <= lines.count ? lines[at - 1].trimmingCharacters(in: .whitespacesAndNewlines) : "")")
        }
        if file.hasSuffix(".js") { look(source, 1, nil, nil, cut: false); return (scripts, mistakes) }
        for one in MarkedScripts(source, wrong: { parser.wrong($0) != nil }).found() {
            switch one {
            case .fault(let line, let words): mistakes.append("\(file):\(line): \(words)")
            case .script(let script): look(script.text, script.line, script.name, script.from, cut: script.cut)
            }
        }
        return (scripts, mistakes)
    }

    /// Each .swift and .js file but a .min.js under PATH, named from FOLDER, its links followed: all but what is
    /// in FOLDER's own build, a node_modules, a *.xcodeproj or a name starting with a dot.
    static func files(under path: String, in folder: String) throws -> [String] {
        var found: [String] = []
        func look(_ path: String, _ above: [FileID]) throws {
            let name = (path as NSString).lastPathComponent
            if name.count > 1 && name.hasPrefix(".") && name != ".." || name == "node_modules" || name.hasSuffix(".xcodeproj") || path == "./build" { return }
            var about = stat()
            // A link to nothing is no file.
            guard stat("\(folder)/\(path)", &about) == 0 || stat(path, &about) == 0 && path.hasPrefix("/") else { if errno == ENOENT { return }; throw Refusal("") }
            let whole = path.hasPrefix("/") ? path : "\(folder)/\(path)"
            if about.st_mode & S_IFMT == S_IFREG {
                if name.hasSuffix(".swift") || name.hasSuffix(".js") && !name.hasSuffix(".min.js") { found.append(path) }
            } else if about.st_mode & S_IFMT == S_IFDIR {
                let this = FileID(device: Int64(about.st_dev), inode: about.st_ino)
                // A link back up would go round for ever.
                guard !above.contains(this), let names = try? FileManager.default.contentsOfDirectory(atPath: whole) else { throw Refusal("") }
                for name in names.sorted() { try look("\(path)/\(name)", above + [this]) }
            }
        }
        try look(path, [])
        return found
    }

    static func run(_ words: [String], _ world: World) -> Outcome {
        let usage = Outcome(status: 2, err: "usage: js-check [--list] [FOLDER [MORE...]]\n")
        let list = words.first == "--list", words = list ? Array(words.dropFirst()) : words
        let given = world.path(words.first ?? ".")
        guard let real = realpath(given, nil) else { return usage }
        let folder = String(cString: real)
        free(real)
        var about = stat()
        guard words.first != "", stat(folder, &about) == 0, about.st_mode & S_IFMT == S_IFDIR else { return usage }
        let more = words.dropFirst().map { $0.hasPrefix("/") || $0.hasPrefix("../") ? $0 : "./\($0)" }
        guard !words.contains(""), more.allSatisfy({ access($0.hasPrefix("/") ? $0 : "\(folder)/\($0)", F_OK) == 0 }) else { return usage }
        var files: [String] = []
        do { for path in ["."] + more { files += try Self.files(under: path, in: folder) } } catch {
            return Outcome(status: 1, err: "js-check: not every file in \(folder) could be listed, so no script was checked. The app's scripts aren't what's wrong.\n")
        }
        var seen: Set<String> = [], scripts: [String] = [], mistakes: [String] = []
        let parser = Parser()
        // Once each, since one folder given may hold another.
        for path in files {
            let file = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
            guard seen.insert(file).inserted else { continue }
            guard let bytes = try? Files.read(path.hasPrefix("/") ? path : "\(folder)/\(path)"), let source = String(bytes: bytes, encoding: .utf8) else {
                mistakes.append("\(file):1: can't be read as UTF-8 text")
                continue
            }
            let read = read(file, source, parser, parsing: !list)
            scripts += read.scripts
            mistakes += read.mistakes
        }
        let count = "js-check: \(scripts.count == 1 ? "1 script" : "\(scripts.count) scripts") checked\(mistakes.isEmpty ? "" : ", mistakes found: \(mistakes.count)")\n"
        return Outcome(status: mistakes.isEmpty ? 0 : 1, out: list ? scripts.map { $0 + "\n" }.joined() : count, err: mistakes.map { $0 + "\n" }.joined())
    }
}
