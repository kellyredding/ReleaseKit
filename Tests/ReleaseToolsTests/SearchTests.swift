import XCTest
@testable import ReleaseTools

/// Whether a text holds a private detail, and how the find is said: lists, what they allow, names,
/// messages, bytes that are no text, and lines too long to look at twice.
final class SearchTests: ToolsTestCase {
    private let plain = [["addresses", "network address", #"127\.0\.0\.1"#], ["emails", "email address", #"[^@]*@example\.com"#],
                         ["homes", "home folder", "example"]]
    private func look(_ reading: Reading, _ lists: PrivateList...) throws -> [Said] {
        var app = half()
        app.kinds = plain
        return try look(app, reading, lists).found
    }

    // MARK: - Lists

    private func usual() throws -> PrivateList {
        try list("# made up", "", "zebrafish", "\tyak(uk)\r", "wombat", "Gryphon Works", "Quagga Gryphon", "\u{A0} bilby \u{A0}", "Été Works",
                 "allowed: patsmith", "allowed: .wombat", "allowed: xwombat", "allowed: Gryphon", "allowed: Quagga", "allowed: Pat Smith",
                 "allowed: Pat Smith <\(Made.mail)>", "allowed: \(Made.other)", "allowed: /home/" + "ci", "allowed: Été Works Example", "allowed:\u{A0}an bilby\u{A0}")
    }

    func testWhatAListAllowsIsThoseVeryWords() throws {
        let mail = Made.mail, q = Made.other
        let found = try look(files([
            "a": ["patsmith@" + "acme.dev", "/Users/" + "patsmith/x", "com.acme.wombat.tool", "the Gryphon Works", "a Quagga Gryphon", mail, "<\(mail)>",
                  "\(mail), or Pat Smith <\(mail)>", "\(q)0", "http://1\(q):80/", "a.wombat", ".wombats", "/home/" + "ci2"],
            "fine": [".wombat", "ls .wombat/x (.wombat)", "Pat Smith <\(mail)>, é Pat Smith <\(mail)>", "http://\(q):80/ \(q)..\(q) web01-\(q)",
                     "cd \"/home/" + "ci\" or /home/" + "ci.", "Gryphon, Quagga", "é, Été Works Example"],
            // A byte that is no UTF-8 is no letter, and one that is part of one is.
            "bytes-fine": ["\u{F7FF}xwombat\u{F7FF}", "xwombat\u{F7C3}", "\u{F7A9}xwombat", "q\u{F7A9}xwombat", "q\u{F780}\u{F780}xwombat"],
            "bytes": ["\u{F7FF}wombat\u{F7FF}", "\u{F7FF}xwombats", "éxwombat\u{F7FF}", "\u{F7FF}xwombat_\u{F7FF}", "\u{F7FF}xwombat\u{F7FF}wombat\u{F7FF}", "qéxwombat",
                      "q\u{F7A9}wombat", "q\u{F7A9}xwombats"],
            "space": ["bilby", "an bilby"], "yak": ["a yak(UK) here", "yakuk"],
        ]), try usual())
        let places = { (kind: String, file: String, lines: [Int]) in lines.map { Said(kind, "\(file):\($0)") } }
        var expected = places("email address", "a", [1, 6, 7, 8]) + places("home folder", "a", [2, 13]) + places("network address", "a", [9, 10])
        expected += places(listed(5), "a", [3, 11, 12]) + places(listed(5), "bytes", Array(1...8))
        expected += [Said(listed(6), "a:4"), Said(listed(7), "a:5"), Said(listed(8), "space:1"), Said(listed(4), "yak:1")]
        XCTAssertEqual(Set(found), Set(expected))
    }

    func testAListOfPatternsIsLookedForAsWrittenToo() throws {
        let first = try list("zebra.*sh", "yak(uk)", #"\bgnu\b"#, "É.*t", "allowed: The Zebra of fish", form: "patterns")
        let second = try list("Wombat", cases: "exact-case", kind: "former name")
        let found = try look(files(["a": ["ZEBRA and fish", "yak(uk)", "yakuk", "agnus", "a gnu", "été", "wombat", "Wombat", "The Zebra of fish",
                                          "The Zebra of fish, zebra fish", "the zebra of fish"]]), first, second)
        finds(found, Said(listed(1), "a:1"), Said(listed(1), "a:10"), Said(listed(1), "a:11"), Said(listed(2), "a:2"), Said(listed(2), "a:3"),
              Said(listed(3), "a:5"), Said(listed(4), "a:6"), Said("former name (line 1 of the list)", "a:8"))
    }

    func testOneOfAHundredWordsAllowedWhereItStands() throws {
        let words = (1...48).map { "made-up-\($0)-word" } + ["disclosure"] + (49...99).map { "made-up-\($0)-word" } + ["allowed: a made-up-49-word", "allowed: fine"]
        let all = try PrivateList(.init("listed word|WORDS|~/words.txt|words|any-case"), shown: "~/words.txt", text: Bytes(words.joined(separator: "\n").utf8))
        finds(try look(files(["a": ["a made-up-49-word", "the made-up-49-word", "check-disclosure-end"]]), all), Said(listed(50), "a:2"), Said(listed(49), "a:3"))
    }

    /// A word that is a find of its own, such as a number that reads as a place, or one a line of the
    /// check's own holds, is found like any other.
    func testAWordThatLooksLikeAPlaceOrTheChecksOwn() throws {
        finds(try look(files(["a": ["fine", "12"], "b": ["check", "clean"]]), try list("12", "check", "clean")),
              Said(listed(1), "a:2"), Said(listed(2), "b:1"), Said(listed(3), "b:2"))
    }

    func testAListThatCantBeUsed() throws {
        refuses("~/words.txt, has none in it") { try list("") }
        refuses("has none in it") { try list("# none", "   ", "allowed: fine") }
        refuses("says neither words nor patterns") { try list("a", form: "") }
        refuses("says neither any-case nor exact-case") { try list("a", cases: "some-case") }
        refuses("line 2 of the list of private words, ~/words.txt, isn't a pattern") { try list("zebra", "yak(", form: "patterns") }
        // Two that are one pattern only together.
        refuses("line 1 of the list of private words") { try list("zebra(", "# between", "yak)", form: "patterns") }
        refuses("line 1 of the list of private words") { try list("x*", form: "patterns") }
        XCTAssertFalse(everything.contains("zebra") || everything.contains("yak"))
    }

    // MARK: - Names, links and bytes

    func testANameThatIsAFindIsShownByItsNumber() throws {
        let zebra = try usual()
        var reading = files(["a:b": ["Zebrafish"], "zebrafish/x": ["a zebrafish"], "fine": ["zebrafish"], "-": ["zebrafish"], "\(Made.mail).txt": ["example@example.com"]])
        reading.report.fileLookup = { "git ls-files | sed -n Np" }
        var app = half()
        app.kinds = plain
        let (outcome, found) = try look(app, reading, [zebra])
        finds(found, Said(listed(3), "a:b:1"), Said(listed(3), "file 2: its name"), Said(listed(3), "file 2:1"), Said(listed(3), "fine:1"), Said(listed(3), "-:1"),
              Said("email address", "file 5: its name"))
        XCTAssertTrue(outcome.out.contains("given by its number, N. In a terminal of your own:\n  git ls-files | sed -n Np\n"))
        XCTAssertFalse(outcome.out.contains("zebrafish"))
    }

    func testAnOldNameHidesItselfAndIsNoFind() throws {
        var reading = Reading()
        reading.text.begin(.init(commit: "abc1234", what: "file", number: 1, name: "zebrafish"))
        reading.text.addName(at: SearchText.oldName)
        reading.text.add(Bytes("zebrafish".utf8)[...], at: 7)
        finds(try look(reading, try usual()), Said(listed(3), "abc1234 file 1:7"))
    }

    func testBytesThatAreNoText() throws {
        let q = Made.address
        func bytes(_ text: String) -> Bytes { Bytes(text.utf8) }
        var reading = Reading()
        let wide: Bytes = Bytes(bytes("zebrafish").map { [$0, 0] as Bytes }.joined()) + [0x0A, 0]
        for (name, held) in ["found.bin": bytes("a\n\0at \(q):80\n"), "versioned.bin": bytes("a\n\0v\(q)\n"), "wide": wide, "binary": [1, 2] + bytes("zebrafish") + [0, 3],
                             "no-end": bytes("one\nzebrafish"), "parted": bytes("gryphon\0works\n")] as KeyValuePairs {
            reading.text.begin(.init(what: name, name: name))
            reading.text.addLines(held)
        }
        finds(try look(reading, try usual()), Said("network address", "found.bin:2"), Said(listed(3), "wide:1"), Said(listed(3), "binary:1"),
              Said(listed(3), "no-end:2"), Said(listed(6), "parted:1"))
    }

    // MARK: - A message

    func testAListedNameOfTwoWordsHoweverItsMessageIsWrapped() throws {
        let words = try list("# made up", "", "zebrafish", "fennec gmbh ", "nosuchfirm inc")
        let found = try look(message(
            "for a ZEBRAFISH", "", "this is for nosuchfirm", "inc, who asked", "", "the first of three", "for fennec  gmbh, who", "asked", "",
            "a tab", "for fennec\tgmbh, who", "asked", "", "a no-break space", "for fennec\u{A0}gmbh, who", "asked", "",
            "some of each", "for fennec \u{A0}\t gmbh, who", "asked", "", "for nosuchfirm\u{A0}", "  inc", "", "for  nosuchfirm", "", "inc", "",
            "from \(Made.address)-50", "# zebrafish", "", "a fennec-gmbh one"), words)
        finds(found, Said(listed(3), "the message:1"), Said(listed(5), "the message:3"), Said(listed(4), "the message:7"), Said(listed(4), "the message:11"),
              Said(listed(4), "the message:15"), Said(listed(4), "the message:19"), Said(listed(5), "the message:22"), Said("network address", "the message:29"),
              Said(listed(3), "the message:30"), Said(listed(4), "the message:32"))
    }

    func testWhatGitKeepsUnderACutLine() {
        let cut = "------------------------ >8 ------------------------", diff = ["diff --git a/a b/a", "-a zebrafish"]
        func read(_ lines: [String], mark: String? = "#") -> [String] {
            String(decoding: Reading.withoutDiff(Bytes(lines.map { $0 + "\n" }.joined().utf8)) { mark }, as: UTF8.self).split(separator: "\n").map(String.init)
        }
        let kept = ["fix: a", "# \(cut)", "zebrafish", "# \(cut)", "# zebrafish", "# \(cut)", "# a", "zebrafish", "diff --git a/a b/a", "zebrafish", "; \(cut)"] + diff
            + ["# \(cut)", "fine"]
        XCTAssertEqual(read(kept + ["# \(cut)", "# a"] + diff), kept)
        XCTAssertEqual(read(["fix: a", "# \(cut)", "# \(Made.mail)"]), ["fix: a", "# \(cut)", "# \(Made.mail)"])
        // Another mark is git's then, and "auto" only git can tell.
        XCTAssertEqual(read(["# \(cut)"] + diff + ["; \(cut)", "; a"] + diff, mark: ";"), ["# \(cut)"] + diff)
        XCTAssertEqual(read(["# \(cut)"] + diff, mark: nil), ["# \(cut)"] + diff)
        XCTAssertEqual(Reading.commentMark(Answer(status: 1)), "#")
        XCTAssertEqual(Reading.commentMark(Answer(out: Bytes("core.commentchar #\ncore.commentstring //\n".utf8))), "//")
        XCTAssertNil(Reading.commentMark(Answer(out: Bytes("core.commentchar auto\n".utf8))))
        XCTAssertNil(Reading.commentMark(Answer(status: 128)))
    }

    func testAFindInACommentSaysHowToHaveNone() throws {
        let words = try list("zebrafish")
        for (edited, lines, says) in [(true, ["fix: a", "# zebrafish"], true), (false, ["fix: a", "# zebrafish"], false), (true, ["fix: a zebrafish"], false)] {
            let reading = Reading.message(Bytes(lines.joined(separator: "\n").utf8), edited: edited) { "#" }
            let (outcome, _) = try look(half(["keys", "private key"]), reading, [words], ["--message", "x"])
            XCTAssertEqual(outcome.out.contains("git commit -m has none"), says, "\(edited) \(lines)")
        }
    }

    // MARK: - A line of a megabyte

    func testALineOfAMegabyteTakesNoSquareOfIt() throws {
        let size = 1_000_000, letters = String(repeating: "abcdefghij", count: size / 10), digits = String(repeating: "12.34.", count: size / 6)
        let app = half(["emails", "email"], ["homes", "home"], ["local_hosts", "host"], ["references", "vault"], ["op_accounts", "account"], ["op_ids", "id"],
                       ["tailnets", "tailnet"], ["clouds", "cloud"], ["machine_names", "machine"], ["addresses", "address"],
                       ["kind", "odd", "", #"[a-z0-9.]+://[a-z]+"#], ["kind", "word", "", #"\w+;;"#])
        let words = try list("zebrafish", "allowed: a zebrafish")
        let began = Date()
        // Every kind has one thing its matches hold, so none is spared the line, and only the ends are finds.
        let bait = " @ . ;; : / ://  .local: .ts.net: .1password.com: .internal_ op:/ sk- gh_ BEGIN "
        let (_, found) = try look(app, files(["long": [letters + bait + digits + " \(Made.mail) zebrafish", "a zebrafish" + String(repeating: " ", count: size)]]),
                                  [words], names: ["zz-desk-two"])
        // Against some 20 minutes for the square of it.
        XCTAssertLessThan(Date().timeIntervalSince(began), 60)
        finds(found, Said("email", "long:1"), Said(listed(1), "long:1"))
    }

    // MARK: - ripgrep's patterns

    func testRipgrepsPatternsMeanWhatTheyDidThere() throws {
        // Pattern, what it finds, what it doesn't; in a kind, so in any case and by ASCII.
        for (pattern, finds, leaves) in [
            (#"\bcat\b"#, ["a Cat.", "écaté"], ["cats", "_cat"]), (#"\d{3}"#, ["a123"], ["12", "٣٤٥"]), (#"^a$"#, ["A"], ["ab", "ba"]), (#"a.c"#, ["abc", "a\rc", "aéc"], ["ac"]),
            (#"[[:alpha:]]+;"#, ["Ab;"], ["1;", "é;"]), (#"[^a-c]z"#, ["dz", "éz"], ["Bz", "z"]), (#"(?-i)Ab"#, ["Ab"], ["ab"]), (#"x(?i:Y)(?-i)z"#, ["xyz", "XYz"], ["xyZ"]),
            (#"\x41\x{42}\u0043"#, ["abc"], ["ab"]), (#"[\x80-\xff]q"#, ["\u{F7E9}q"], ["éq"]), (#"(?u:\w)!"#, ["é!", "a!"], ["…!"]), (#"a{2,}b?"#, ["caab"], ["ab"]),
            (#"[]a]x"#, ["]x", "ax"], ["bx"]), (#"[a\]-]x"#, ["-x", "]x"], ["bx"]), (#"(?P<one>a)(?:b|c)"#, ["AC"], ["ad"]), (#"\b{start}a\b{end-half}"#, ["a b"], ["ab", "ba"]),
            (#"\pL\p{Nd}"#, ["é1"], ["1é"]), (#"(?s:a.c)"#, ["abc"], ["ac"]), (#"a\.b\/c\-d"#, ["a.b/c-d"], ["aXb/c-d"]), (#"\Bat"#, ["cat"], ["at"]), (#"[\w.]+="#, ["a.b="], ["="]),
        ] as [(String, [String], [String])] {
            let made = try SearchPattern.toSearchFor(pattern)
            for text in finds { XCTAssertFalse(try made.matches(text).isEmpty, "\(pattern) finds \(text)") }
            for text in leaves { XCTAssertTrue(try made.matches(text).isEmpty, "\(pattern) leaves \(text)") }
            for text in finds where !made.needs.isEmpty {
                XCTAssertTrue(made.needs.contains { Bytes(text.utf8).map(\.folded).split(separator: $0, maxSplits: 1, omittingEmptySubsequences: false).count > 1 }, "\(pattern) needs \(made.needs)")
            }
        }
    }

    func testAPatternThisDoesntTakeIsRefused() {
        for pattern in ["a(", "b)", "(?=a)", "(?<!a)b", #"(a)\1"#, "a++", "a**", "{2}", "a{2,1}", "a{,2}", "*a", "[a", "[a&&b]", "[a--b]", "[a~~b]", "(?x)a", #"\y"#, #"a\"#,
                        "[b-a]", #"[a-\d]"#, "[[:nope:]]", "a\nb", #"a\nb"#, #"\Z"#, #"\p{Nope}"#, "(?i", #"\x{110000}"#, #"\b+a"#, "x*", "", "^$"] {
            XCTAssertThrowsError(try SearchPattern.toSearchFor(pattern), pattern) { XCTAssertTrue($0 is BadPattern, pattern) }
        }
    }

    func testAPatternThatTakesForEverRefuses() throws {
        let endless = try SearchPattern.toSearchFor("(x+x+)+y")
        XCTAssertThrowsError(try endless.matches(String(repeating: "x", count: 60) + " y", limit: 0.2)) { XCTAssertTrue($0 is SearchFailed) }
        // And one that runs out of room.
        let deep = try SearchPattern.toSearchFor("(?:a|b)*;;")
        XCTAssertThrowsError(try deep.matches(String(repeating: "ab", count: 2_000_000) + ";", limit: 20)) { XCTAssertTrue($0 is SearchFailed) }
    }

    /// Where a match ends in the middle of a run, the next begins there.
    func testEachMatchOfALine() throws {
        let made = try SearchPattern.toSearchFor(#"[a-z0-9.-]+@[a-z0-9.-]+\.[a-z]{2,}"#)
        XCTAssertTrue(made.needs == [Bytes("@".utf8)])
        XCTAssertEqual(try made.matches("a@" + "b.com@" + "c.org x@" + "y.zz.1@" + "z.org"), [0..<7, 14..<20, 20..<28])
        XCTAssertEqual(try SearchPattern.toSearchFor("a+").matches("aa b aaa"), [0..<2, 5..<8])
    }

    func testWhatEveryMatchNeeds() throws {
        func needs(_ pattern: String) throws -> [String] { try SearchPattern.toSearchFor(pattern).needs.map { String(decoding: $0, as: UTF8.self) } }
        XCTAssertEqual(try needs("://[a-z]+"), ["://"])
        XCTAssertEqual(try needs("/(Us[e]rs/x|home/[a-z])"), ["rs/x", "home/"])
        XCTAssertEqual(try needs("ab|c?d"), ["ab", "d"])
        XCTAssertEqual(try needs("ab|[cd]"), [])
        XCTAssertEqual(try needs("Abc?d*"), ["ab"])
        XCTAssertEqual(try needs("[a-z]{26}"), [])
        XCTAssertEqual(try needs(#"\bFoo\b bar"#), ["foo bar"])
    }
}
