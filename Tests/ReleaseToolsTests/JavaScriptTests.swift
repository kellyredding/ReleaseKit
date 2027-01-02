import XCTest
@testable import ReleaseTools

/// The JavaScript in an app's Swift: which strings are read, each as Swift makes it and parsed, never run; the
/// line each mistake is at; each mark that is refused; and which files are looked in.
final class JavaScriptTests: KitTestCase {
    private let parser = JavaScriptCheck.Parser(), quotes = "\"\"\"", mark = MarkedScripts.mark
    private let noString = "// js-validate has no \"\"\" string below it", noMark = "this string is JavaScript with no mark: write // js-validate on the line above it"
    private let notRead = "a mark that isn't read: write // js-validate alone on the line above the string"
    private let asPage = " (read as a page's script, not a module or a function's body)", cut = " (a /* ) */ comment inside a \\(…) isn't read)"

    /// A file of LINES, and each mistake, "LINE: WORDS", its second line left out.
    private func read(_ lines: [String], separator: String = "\n") -> (scripts: Int, mistakes: [String]) {
        let read = JavaScriptCheck.read("x.swift", lines.joined(separator: separator), parser)
        return (read.scripts.count, read.mistakes.map { String($0.components(separatedBy: "\n")[0].dropFirst("x.swift:".count)) })
    }
    private func passes(_ count: Int, _ lines: [String], separator: String = "\n", line: UInt = #line) {
        let found = read(lines, separator: separator)
        XCTAssertEqual(found.mistakes, [], line: line)
        XCTAssertEqual(found.scripts, count, line: line)
    }
    private func fails(_ at: Int, _ words: String, _ lines: [String], ending: String? = nil, separator: String = "\n", line: UInt = #line) {
        let found = read(lines, separator: separator).mistakes
        XCTAssertEqual(found.count, 1, "\(found)", line: line)
        XCTAssertTrue(found.first?.hasPrefix("\(at): \(words)") == true, "\(found)", line: line)
        if let ending { XCTAssertTrue(found.first?.hasSuffix(ending) == true, "\(found)", line: line) }
        if ending == nil { XCTAssertFalse(found.first?.contains(asPage) == true || found.first?.contains(cut) == true, "\(found)", line: line) }
    }
    /// A marked string named bad that holds LINES, its first at line 3.
    private func bad(_ lines: String...) -> [String] { [mark, "let bad = \(quotes)"] + lines + [quotes] }

    func testAMistakeAndItsLine() {
        XCTAssertEqual(JavaScriptCheck.read("a b.swift", (["import X", mark, "let bad = \(quotes)", "    const a = 1;", "    const b = (;", "    \(quotes)"]).joined(separator: "\n"), parser).mistakes,
                       ["a b.swift:5: bad: SyntaxError: Unexpected token ';'\n    const b = (;"])
        passes(2, bad("const a = 1;") + bad("throw new Error('never run');"))
        fails(3, "bad: SyntaxError: ", bad("return 1;"), ending: asPage)
        fails(3, "bad: SyntaxError: ", bad("return 1;", "const b = (;"), ending: asPage)
        for topped in [["import x from 'x';"], ["export const a = 1;"], ["await f();"], ["const a = await f();"], ["if (x) {", "  await f();", "}"], ["for (const a of b) {", "  await a;", "}"], ["if (x) { return; }"]] {
            XCTAssertTrue(read([mark, "let bad = \(quotes)"] + topped + [quotes]).mistakes.first?.hasSuffix(asPage) == true, "\(topped)")
        }
        fails(4, "bad: SyntaxError: ", bad("function f() {", "  const a = (;", "  return a;", "}"))
    }

    func testWhatSwiftMakesOfIt() {
        fails(3, "bad: SyntaxError: Unterminated regular expression literal", bad("const a = /x\\ny/;"), ending: "'/x'")
        passes(1, bad("const a = '\\\\n', b = \\\"x\\\", c = \\'y\\', d = '\\t\\u{41}\\0';"))
        fails(5, "bad: SyntaxError: ", bad("const a = 1;\\nconst b = 2;", "const c = 3;", "const d = (;"))
        fails(5, "bad: SyntaxError: ", bad("const a = \\(f(1,", "  2));", "const b = (;"))
        passes(1, bad("const a = \\(f(\")\")) + \\(g(\"(\"));"))
        fails(3, "bad: a \\( that never ends: a \"\"\" string or a /* ) */ comment inside one isn't read", bad("const a = \\(f(1;"))
        let nested = "\\(f(\"\\(g(1))\"))"
        passes(1, bad("const a = (\(nested));"))
        passes(1, bad("const a = (\\(f(\"\\(g(\"(\"))\")));"))
        fails(3, "bad: SyntaxError: ", bad("const a = (\(nested);"))
        fails(3, "bad: SyntaxError: ", bad("const a = \(nested));"))
        fails(3, "bad: SyntaxError: ", bad("const a = \\(x /* ) */);"), ending: cut)
        passes(1, bad("const a = \\(x /* y */);"))
        fails(3, "bad: SyntaxError: ", bad("const a = \\(x /* y */), b = (;"))
        fails(3, "bad: a \\( that never ends", bad("const a = \\(b ? \"\"\"", "x", "\"\"\" : \"\");"))
        // One line joined to the next, less the string's indent.
        passes(1, [mark, "let a = \(quotes)", "  const a = 'one\\", "  two';", "  \(quotes)"])
        fails(5, "a: SyntaxError: ", [mark, "let a = \(quotes)", "  const a = 1, \\", "  b = 2;", "  const c = (;", "  \(quotes)"])
        fails(3, "bad: \\q isn't an escape Swift knows", bad("const a = '\\q';"))
        fails(3, "bad: \\u isn't an escape Swift knows", bad("const a = '\\u{110000}';"))
        for separator in ["\r\n"] {
            passes(1, [mark, "let a = \(quotes)", "const a = 'one\\", "two';", quotes], separator: separator)
            fails(5, "a: SyntaxError: ", [mark, "let a = \(quotes)", "const a = 1, \\", "b = 2;", "const c = (;", quotes], separator: separator)
        }
    }

    func testWhichStringAMarkIsFor() {
        passes(1, [mark, "let a = \(quotes)", "const a = 1;", "\(quotes) + x"])
        fails(5, "long: SyntaxError: ", [mark, "static let long:", "  String =", "  \(quotes)", "const a = (;", quotes])
        passes(1, [mark, "// what it is \(quotes)", "let a = \(quotes)", "const a = 1;", quotes])
        fails(4, "a: SyntaxError: ", [mark, "// let b = \(quotes)", "let a = \(quotes)", "const a = (;", quotes])
        // One opened on a marked one's closing line is under the same mark.
        for between in [" + ", ", b: "] {
            fails(5, "a: SyntaxError: ", [mark, "let a = \(quotes)", "const a = 1;", "\(quotes)\(between)\(quotes)", "const b = (;", quotes])
            passes(2, [mark, "let a = \(quotes)", "const a = 1;", "\(quotes)\(between)\(quotes)", "const b = 1;", quotes])
        }
        fails(7, "a: SyntaxError: ", [mark, "let a = \(quotes)", "const a = 1;", "\(quotes) + \(quotes)", "const b = 1;", "\(quotes) + \(quotes)", "const c = (;", quotes])
        fails(4, "a is a #\"\"\" string", [mark, "let a = \(quotes)", "const a = 1;", "\(quotes) + #\(quotes)", "const b = (;", "\(quotes)#"])
        fails(4, "a never ends", [mark, "let a = \(quotes)", "const a = 1;", "\(quotes) + \(quotes)", "const b = 1;"])
        for lines in [["let x = 1", mark, "let y = 2"], [mark, "let y = \"one line\"", "let z = \(quotes)", "const a = 1;", quotes].map { $0 }] {
            XCTAssertEqual(read(lines).mistakes, ["\(lines.firstIndex(of: mark)! + 1): \(noString)"])
        }
        // A second declaration is another's string, however it declares.
        for next in ["let html = \(quotes)", "var html = \(quotes)", "static func html() -> String { \(quotes)"] {
            fails(2, noString, ["enum Page {", mark, "let focus = \"el.focus(;\"", next, "<p>", quotes, "}"])
        }
        passes(1, ["let focus = \"el.focus();\"", mark, "let html = \(quotes)", "go();", quotes])
        fails(2, noString, ["", mark, mark, "let a = \(quotes)", "const a = 1;", quotes])
        fails(1, noString, [mark, "", "", "", "let a = \(quotes)", "const a = 1;", quotes])
        passes(1, [mark, "func f() { g(\(quotes)", "const a = 1;", "\(quotes)) }"])
    }

    func testAMarkThatIsntRead() {
        for wrong in ["// JS-validate", "//js-validate", "// js-validate: the page", "// jsvalidate", "// js_validate", "// js validate", "// validate-js", "// validate_js", "// Validate JS", "// validatejs", "/* js-validate */", "* js validate", "/// js-validate"] { fails(2, notRead, ["", wrong, "let a = 1"]) }
        fails(1, notRead, ["let a = \(quotes) \(mark)", "x", quotes])
        fails(1, notRead, ["let a = 1 \(mark)"])
        passes(0, ["// A string marked `js-validate` is parsed.", "let jsValidate = 1", "// unjs-validated", "func jsValidate() { page.jsValidate() }", "let n = 1 * jsValidate"])
        fails(2, "bad is a #\"\"\" string, which isn't read: write it as a plain \"\"\" one", [mark, "let bad = #\(quotes)", "const a = (;", "\(quotes)#"])
        fails(3, "bad never ends", ["", mark, "let bad = \(quotes)", "const a = 1;"])
    }

    func testAStringLeftUnmarked() {
        let marked = bad("const a = 1;")
        for script in ["const b = 1;", "go()", "x = 2"] { XCTAssertEqual(read(marked + ["let b = \(quotes)", script, quotes]).mistakes, ["5: \(noMark)"]) }
        passes(2, marked + bad("const b = 1;"))
        passes(1, marked + ["let a = \(quotes)", "Only words; and (more) = of them", quotes, "let b = \(quotes)", "\\(made)", quotes, "// let old = \(quotes)", "let c = 1"])
        passes(0, ["let b = \(quotes)", "const b = 1;", quotes])
        XCTAssertEqual(read(marked + ["let b = \(quotes)", "words", "\(quotes) + \(quotes)", "const b = 1;", quotes]).mistakes, ["7: \(noMark)"])
        passes(1, marked + ["let b = #\(quotes)", "\(quotes)", "const b = 1;", "\(quotes)#"])
    }

    // MARK: - Which files

    private func check(_ words: String..., in place: String? = nil) -> Outcome { JavaScriptCheck.run(words, .made(folder: place ?? folder)) }

    func testTheFiles() throws {
        let script = bad("const a = (;").joined(separator: "\n"), fine = bad("const a = 1;").joined(separator: "\n")
        XCTAssertEqual(check(), Outcome(status: 0, out: "js-check: 0 scripts checked\n"))
        try write("\(folder)/app/Sources/a.swift", fine)
        XCTAssertEqual(check("app"), Outcome(status: 0, out: "js-check: 1 script checked\n"))
        try write("\(folder)/app/Resources/page.js", "const a = 1;", "const b = (;")
        try write("\(folder)/app/Resources/page.min.js", "const b = (;")
        try write("\(folder)/app/Resources/module.js", "export const a = 1;")
        for hidden in ["build/x.js", "node_modules/x.js", "a/node_modules/x.js", "X.xcodeproj/x.js", ".hidden/x.js", "a/.x.js", "a/notes.txt"] { try write("\(folder)/app/\(hidden)", "const b = (;") }
        try write("\(folder)/app/Sources/build/bad.swift", script)
        try write("\(folder)/app/Sources/Café page.js", "(;")
        let all = check("app")
        XCTAssertEqual(all.out, "js-check: 5 scripts checked, mistakes found: 4\n")
        XCTAssertEqual(all.err.components(separatedBy: "\n").filter { !$0.hasPrefix("    ") && !$0.isEmpty }.map { $0.components(separatedBy: ": ")[0] },
                       ["Resources/module.js:1", "Resources/page.js:2", "Sources/Café page.js:1", "Sources/build/bad.swift:3"])
        XCTAssertTrue(all.err.contains("Resources/module.js:1: SyntaxError: ") && all.err.contains(asPage), all.err)
        // --list names each and parses none, so no mistake in one is its concern.
        XCTAssertEqual(check("--list", "app"), Outcome(status: 0, out: "Resources/module.js:1: the whole file\nResources/page.js:1: the whole file\nSources/Café page.js:1: the whole file\nSources/a.swift:2: bad\nSources/build/bad.swift:2: bad\n"))
        // A string left unmarked is still a mistake, said apart from the list.
        try write("\(folder)/one/a.swift", bad("const a = (;").joined(separator: "\n"), "let b = \(quotes)", "x = 1", quotes)
        XCTAssertEqual(check("--list", "one"), Outcome(status: 1, out: "a.swift:2: bad\n", err: "a.swift:5: \(noMark)\n"))
    }

    func testWhereItLooks() throws {
        for (name, text) in [("app/a.js", "1;"), ("beside/Sources/x.js", "(;"), ("beside/one.js", "1;")] { try write("\(folder)/\(name)", text) }
        symlink("../beside", "\(folder)/app/linked")
        symlink("/nowhere", "\(folder)/app/gone.js")
        symlink("../beside/Sources/x.js", "\(folder)/app/file.js")
        let found = check("app", "../beside", "linked/../beside/one.js", "a.js")
        XCTAssertTrue(found.status == 1 && found.err.contains("file.js:1: ") && found.err.contains("linked/Sources/x.js:1: ") && found.err.contains("../beside/Sources/x.js:1: "), found.err)
        XCTAssertEqual(check("app", "../beside/one.js").out, "js-check: 5 scripts checked, mistakes found: 2\n")
        try write("\(folder)/other/latin.js", bytes: [0x2F, 0x2F, 0xE9])
        XCTAssertEqual(check("other"), Outcome(status: 1, out: "js-check: 0 scripts checked, mistakes found: 1\n", err: "latin.js:1: can't be read as UTF-8 text\n"))
        let cannot = "js-check: not every file in \(folder)/app could be listed, so no script was checked. The app's scripts aren't what's wrong.\n"
        try write("\(folder)/app/locked/a.js", "1;")
        chmod("\(folder)/app/locked", 0)
        XCTAssertEqual(check("app"), Outcome(status: 1, err: cannot))
        chmod("\(folder)/app/locked", 0o755)
        symlink("..", "\(folder)/app/locked/up")
        XCTAssertEqual(check("app"), Outcome(status: 1, err: cannot))
        for words in [["none"], ["app", "none"], ["app", "-delete"], ["a file"], [""]] { XCTAssertEqual(JavaScriptCheck.run(words, .made(folder: folder)), Outcome(status: 2, err: "usage: js-check [--list] [FOLDER [MORE...]]\n")) }
    }

    /// The script, and each claim of the README's about what it can't see.
    func testItsScriptAndItsWords() throws {
        try write("\(folder)/app/a.js", "1;")
        let answer = try XCTUnwrap(Programs.run("\(Self.root)/scripts/js-check", ["app"], environment: try environment(), in: folder))
        XCTAssertEqual(RawText.decode(answer.out + answer.said), "js-check: 1 script checked\n")
        passes(1, bad("const a = 1;") + ["#if DEBUG", "let b = \(quotes)", "const b = (;", quotes, "#endif"])
        let readme = try String(contentsOfFile: "\(Self.root)/README.md", encoding: .utf8), section = try XCTUnwrap(readme.components(separatedBy: "\n### JavaScript in an app\n").last)
        passes(1, try XCTUnwrap(section.components(separatedBy: "```swift\n").dropFirst().first?.components(separatedBy: "\n```").first).components(separatedBy: "\n"))
        let said = section.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for words in ["`.mjs`, `.cjs`, `.html` and `.JS` files", "A `\"\"\"` string or a `/* ) */` comment inside one isn't read, and fails.",
                      "**A script with no mark passes if it doesn't parse,** since it can't be told from HTML: a new one, say, or a broken `#else` copy.",
                      "`import`, `export`, and a `return` or `await` outside a function are refused.",
                      "a misspelt one (`js-valdate`), one in backticks, and one on a line of a `/* */` block with no `*`. Only the count shows it.",
                      "each source and package the project takes from beside it", "a package beside the app's folder that only another package takes"] { XCTAssertTrue(said.contains(words), words) }
    }
}
