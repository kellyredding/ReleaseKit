import XCTest
@testable import ReleaseTools

/// What is read to be searched, from a real git: a commit being made, the files as they are, and every
/// commit, branch and tag; that none of it is read short; and what is refused rather than called clean.
final class ReadingTests: ToolsTestCase {
    private var repo: Repo!
    private var home = ""
    private let words = ["# made up", "", "zebrafish", "fennec gmbh ", "nosuchfirm inc"]

    override func setUpWithError() throws {
        let folder = try scratch()
        home = "\(folder)/home"
        repo = try Repo("\(folder)/app", home: home)
        try write("\(home)/words.txt", words.joined(separator: "\n"))
    }

    private var app: CheckDisclosure.Half {
        half(["addresses", "network address", #"127\.0\.0\.1"#], ["kind", "host in a fixture", "^fixtures/", "://[a-z.]+"],
             lists: ["listed word|SAMPLE_WORDS|~/words.txt|words|any-case"], advice: "what the repository does\n")
    }
    private func look(_ arguments: String..., world: World? = nil, half: CheckDisclosure.Half? = nil) -> (outcome: Outcome, found: [Said]) {
        let outcome = CheckDisclosure(half: half ?? app, world: world ?? repo.world(), root: repo.root).run(arguments)
        return (outcome, Said.read(outcome.out))
    }

    // MARK: - A commit being made

    func testWhatIsStaged() throws {
        try repo.put("old", "zebrafish")
        try repo.git("add", "-A")
        try repo.git("commit", "-qm", "in")
        for (name, text) in ["a": "zebrafish", "b": "fine", "c": "zebrafish", "b b": "fine", "zebrafish-2": "fine", "two\n\(Made.address)": "fine", "0-loose": "fine"] as KeyValuePairs {
            try repo.put(name, text)
        }
        try write("\(repo.root)/../outside", "zebrafish")
        try FileManager.default.createSymbolicLink(atPath: "\(repo.root)/link", withDestinationPath: "../outside")
        try repo.git("add", "a", "b", "c", "b b", "zebrafish-2", "link", "two\n\(Made.address)")
        // Edited out again, or changed, or deleted, on disk alone.
        try repo.put("a", "fine")
        try repo.put("b", "zebrafish")
        try FileManager.default.removeItem(atPath: "\(repo.root)/c")
        let (outcome, found) = look("--staged")
        finds(found, Said(listed(3), "a:1"), Said(listed(3), "c:1"), Said(listed(3), "file 7: its name"), Said("network address", "file 6: its name"))
        XCTAssertTrue(outcome.out.hasPrefix("private details: looked at 7 files, as staged\n"), outcome.out)
        XCTAssertTrue(outcome.out.contains("git diff --cached --no-renames --name-only | sed -n Np"))
        XCTAssertTrue(outcome.out.contains("\nFAILED: the places above look private.\nwhat the repository does\n"))
        XCTAssertFalse(outcome.out.contains("zebrafish"))
        XCTAssertEqual(try repo.git("diff", "--cached", "--no-renames", "--name-only", "-z").split(separator: "\0")[6], "zebrafish-2")

        // Lines of fewer files than git lists, or none at all.
        refuses(look("--staged", world: repo.world(changed: { words, answer in
            guard words.contains("--patch"), var short = answer, let from = short.out.firstRange(of: Bytes("diff --git b b b b\n".utf8)) else { return answer }
            let next = short.out[from.upperBound...].firstRange(of: Bytes("\ndiff --git ".utf8))!
            short.out.removeSubrange(from.lowerBound...next.lowerBound)
            return short
        })).outcome, "aren't of the same ones")
        for failed in [nil, Answer(status: 128), Answer(status: 0, out: Bytes(":100644 100644 a b M\ta\n".utf8))] as [Answer?] {
            refuses(look("--staged", world: repo.world(changed: { words, answer in words.contains("--patch") ? failed : answer })).outcome, "check-disclosure.sh: ")
        }
        try repo.git("reset", "-q", "--hard")
        XCTAssertEqual(look("--staged").outcome.out, "private details: looked at 0 files, as staged\n  listed word: 3 on ~/words.txt\nclean\n")
    }

    func testAnIndexOfGitsOwnAndAFirstCommit() throws {
        try repo.put("a", "zebrafish")
        try repo.put("zebrafish-3", "fine")
        try repo.git("add", "-A")
        // git commit -a's is gone once the commit is refused, and a tree of it isn't.
        try FileManager.default.copyItem(atPath: "\(repo.root)/.git/index", toPath: "\(repo.root)/.git/index.next")
        try FileManager.default.removeItem(atPath: "\(repo.root)/.git/index")
        let (outcome, found) = look("--staged", world: repo.world(["GIT_INDEX_FILE": "\(repo.root)/.git/index.next", "GIT_DIR": ".git"]))
        finds(found, Said(listed(3), "a:1"), Said(listed(3), "file 2: its name"))
        let lookup = try XCTUnwrap(outcome.out.components(separatedBy: "\n  git ").last?.components(separatedBy: " | sed").first)
        XCTAssertEqual(try repo.tried(lookup.components(separatedBy: " ")).out.components(separatedBy: "\n")[1], "zebrafish-3")
    }

    // MARK: - The files as they are

    func testTheFilesAsTheyAre() throws {
        try repo.put("yak", "fine")
        try repo.git("add", "yak")
        try repo.git("update-index", "--add", "--cacheinfo", "100644,e69de29bb2d1d6434b8b29ae775ad8c2e48c5391,gone")
        let before = try repo.git("ls-files", "-s"), objects = try FileManager.default.subpathsOfDirectory(atPath: "\(repo.root)/.git/objects")
        try repo.put("yak", "a zebrafish")
        try repo.put("zebrafish/x", "fine")
        try repo.put("--verbose", "zebrafish")
        try repo.put(".gitignore", "ignored")
        try repo.put("ignored", "zebrafish")
        try FileManager.default.createSymbolicLink(atPath: "\(repo.root)/link", withDestinationPath: "/somewhere/zebrafish/x")
        try write("\(home)/another", "nothing-here")
        // By --release, the app's own list whatever a variable names.
        let named = repo.world(["SAMPLE_WORDS": "\(home)/another"])
        let (outcome, found) = look("--release", world: named)
        finds(found, Said(listed(3), "yak:1"), Said(listed(3), "file 5: its name"), Said(listed(3), "--verbose:1"), Said(listed(3), "link:1"))
        XCTAssertTrue(outcome.out.hasPrefix("private details: looked at 5 files, each as it is now\n"), outcome.out)
        XCTAssertTrue(outcome.out.contains("  host in a fixture: LOOKED FOR IN NO FILE"))
        let other = look(world: named).outcome
        XCTAssertEqual(other.status, 0)
        XCTAssertTrue(other.out.contains("  listed word: 1 on $SAMPLE_WORDS\n") && !other.out.contains(home), other.out)
        XCTAssertEqual(try repo.git("ls-files", "-s"), before)
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: "\(repo.root)/.git/objects"), objects)
    }

    func testWhatCantBeReadIsNeverClean() throws {
        refuses(look().outcome, "git lists no files")
        try write("\(repo.root)/a", "fine")
        chmod("\(repo.root)/a", 0)
        refuses(look().outcome, "a file here couldn't be read")
        unlink("\(repo.root)/a")
        try repo.put("zebrafish/new", "zebrafish")
        chmod("\(repo.root)/zebrafish", 0)
        refuses(look().outcome, "a folder here, or a file in one, couldn't be read")
        chmod("\(repo.root)/zebrafish", 0o755)
        try repo.git("add", "zebrafish")
        try repo.put("zebrafish/new", "a zebrafish")
        for mode in [0, 0o444] as [mode_t] {
            chmod("\(repo.root)/zebrafish", mode)
            refuses(look().outcome, "a folder here, or a file in one, couldn't be read")
        }
        chmod("\(repo.root)/zebrafish", 0o755)
        XCTAssertFalse(everything.contains("zebrafish"))
        try repo.git("commit", "-qm", "in")
        try write("\(repo.root)/.git/index", "not an index")
        for mode in [["--release"], ["--staged"]] {
            refuses(CheckDisclosure(half: app, world: repo.world(), root: repo.root).run(mode), "couldn't be read")
        }
        try write("\(repo.root)/.git/refs/remotes/origin/zebrafish", "zebrafish")
        refuses(look("--history").outcome, "a branch or tag here is broken")
        try FileManager.default.copyItem(atPath: "\(repo.root)/.git/refs/heads/main", toPath: "\(repo.root)/.git/shallow")
        refuses(look("--history").outcome, "this clone is shallow")
        XCTAssertFalse(everything.contains("zebrafish"))
    }

    func testGitsHarmlessWarningsStopNothing() throws {
        try repo.git("config", "core.autocrlf", "input")
        try write("\(repo.root)/a", bytes: Bytes("a\r\n".utf8))
        let inside = try Repo("\(repo.root)/inside", home: home)
        try inside.put("b", "fine")
        try inside.git("add", "b")
        try inside.git("commit", "-qm", "in")
        var said = ""
        let world = repo.world(changed: { _, answer in said += RawText.decode(answer?.said ?? []); return answer })
        XCTAssertEqual(look(world: world).outcome.status, 0)
        XCTAssertTrue(said.contains("CRLF will be replaced") && said.contains("embedded git repository"), said)
    }

    func testTheRepositoryIsItsOwn() throws {
        let other = try Repo("\(home)/other", home: home)
        refuses(look("--staged", world: repo.world(["GIT_DIR": "\(other.root)/.git"])).outcome, "git is working on another repository")
        refuses(look("--staged", world: repo.world(["GIT_DIR": "\(other.root)/nothing"])).outcome, "git is working on another repository")
        XCTAssertEqual(look("--staged", world: repo.world(["GIT_DIR": "\(repo.root)/.git"])).outcome.status, 0)
        let check = { (root: String) in CheckDisclosure(half: self.app, world: self.repo.world(), root: root).run([]) }
        refuses(check(home), "it isn't in a git repository")
        refuses(check("\(repo.root)/.git/refs"), "it isn't in a folder at the top of its repository")
        try repo.put("in/a", "fine")
        refuses(check("\(repo.root)/in"), "it isn't in a folder at the top of its repository")
        for world in [repo.world(["PATH": "/nowhere"]), repo.world(changed: { words, answer in words.first == "rev-parse" ? Answer() : answer })] {
            XCTAssertEqual(look("--staged", world: world).outcome.status, 2)
        }
    }

    // MARK: - Commits, branches and tags

    /// Main's commits, a side merged into another branch, and ten plain ones. Ids by mark.
    private func history() throws -> [Int: String] {
        var all = Stream()
        func threeBinary(_ text: String) {
            all.file("x.lock", text)
            all.file("gone.lock", text)
            all.add("M 100644 inline bytes\ndata <<END\n\(text)\0\nEND\n")
            all.link("link.lock", text)
        }
        all.commit("main", 1, "start")
        all.file(".gitattributes", "*.lock binary")
        threeBinary("base")
        all.file("old", "zebrafish")
        all.file("turns", "fine")
        all.commit("side", 2, "side", "from :1")
        threeBinary("side")
        all.file("side", "fine")
        all.commit("merged", 3, "ours", "from :1")
        threeBinary("ours")
        all.commit("merged", 4, "merge", "merge :2")
        all.add("M 100644 inline x.lock\ndata 16\nfine\na zebrafish\nM 100644 inline bytes\ndata 13\na zebrafish\0\n\n")
        all.file("empty.lock", "")
        all.link("link.lock", "to/zebrafish")
        all.file("merged", "zebrafish")
        all.add("D gone.lock\n")
        all.commit("main", 5, "add", "from :1")
        all.file("a", "one", "zebrafish", "three")
        all.commit("main", 6, "take out")
        all.file("a", "one", "three")
        all.commit("main", 7, "plain", author: "Zebrafish")
        all.commit("main", 8, "by hand", committer: "Zebrafish")
        all.commit("main", 9, "a name")
        all.file("zebrafish", "one")
        all.commit("main", 10, "in it")
        all.file("zebrafish", "one", "zebrafish")
        all.commit("main", 11, "and gone", "D zebrafish")
        all.commit("main", 12, "names git puts in quotes")
        all.file(#""fixtures/a\"b""#, "http://host")
        all.file(#""tab\there""#, "zebrafish")
        all.file(#""back\\slash""#, "zebrafish")
        all.commit("main", 13, "a link")
        all.link("turns", "/somewhere/zebrafish")
        all.commit("main", 14, "for a ZEBRAFISH\n\nfor  nosuchfirm\ninc")
        all.commit("main", 15, "bad")
        all.file("r", "zebrafish")
        all.commit("main", 16, "bad too", "D r")
        all.file("r2", "zebrafish")
        all.commit("main", 17, "the end", "D r2")
        for mark in 20...30 {
            if mark == 20 { all.commit("plain", mark, "plain", "from :17") } else { all.commit("plain", mark, "plain"); all.file("f\(mark)", "fine") }
        }
        all.add("reset refs/tags/zebrafish-1\nfrom :17\n\ntag v1\nfrom :17\ntagger Example <example@example.com> 1700000099 +0000\ndata 11\na zebrafish\n")
        try repo.git("fast-import", "--quiet", "--export-marks=\(home)/marks", input: all.text)
        var ids: [Int: String] = [:]
        for line in try String(contentsOfFile: "\(home)/marks", encoding: .utf8).split(separator: "\n") {
            let words = line.split(separator: " ")
            ids[Int(words[0].dropFirst())!] = String(words[1])
        }
        return ids
    }

    func testEveryCommitBranchAndTag() throws {
        let ids = try history()
        func at(_ mark: Int, _ place: String, _ kind: String? = nil) -> Said { Said(kind ?? listed(3), "\(ids[mark]!.prefix(7)) \(place)") }
        let main = [at(5, "a:2"), at(7, "the author:1"), at(8, "the committer:1"), at(9, "file 1: its name"), at(10, "file 1:2"),
                    at(12, "fixtures/a\"b:1", "host in a fixture"), at(12, "tab here:1"), at(12, "back\\slash:1"), at(13, "turns:1"), at(14, "the message:1"),
                    at(14, "the message:3", listed(5)), at(15, "r:1"), at(16, "r2:1")]
        let merge = [at(4, "merged:1"), at(4, "x.lock:2"), at(4, "bytes:1"), at(4, "link.lock:1")]

        // One commit replaced and one left out, here alone: read as they are pushed.
        try write("\(repo.root)/.git/refs/replace/\(ids[15]!)", ids[14]!)
        try write("\(repo.root)/.git/info/grafts", "\(ids[17]!) \(ids[15]!)")
        let landing = look("--commits", "main", "^\(ids[1]!)", "merged")
        XCTAssertEqual(Set(landing.found), Set(main + merge))
        XCTAssertTrue(landing.outcome.out.hasPrefix("private details: looked at 16 commits, 16 messages, 28 changed files\n"), landing.outcome.out)
        try FileManager.default.removeItem(atPath: "\(repo.root)/.git/refs/replace")
        try FileManager.default.removeItem(atPath: "\(repo.root)/.git/info/grafts")

        // A merge's binary git can't give the whole of.
        for short in [nil, Answer(status: 1), Answer(out: Bytes("fine\n".utf8))] as [Answer?] {
            refuses(look("--commits", "\(ids[4]!)^!", world: repo.world(changed: { $0.first == "cat-file" ? short : $1 })).outcome, "couldn't be read")
        }
        refuses(look("--commits", "HEAD..HEAD").outcome, "git lists no commits")
        refuses(look("--commits", "main..nowhere").outcome, "couldn't be read")
        // Fewer commits than git lists, and one cut short.
        refuses(look("--commits", "plain~2..plain", world: repo.world(changed: { words, answer in
            guard words.first == "diff-tree", var short = answer else { return answer }
            short.out = Bytes(short.out[..<short.out.firstRange(of: [0x0A, 0x00] as Bytes)!.upperBound].dropLast())
            return short
        })).outcome, "git lists 2 commits and 1 were read")
        refuses(look("--commits", "plain~2..plain", world: repo.world(changed: { words, answer in
            guard words.first == "diff-tree", var short = answer else { return answer }
            short.out = Bytes(short.out.dropLast(short.out.count / 3))
            return short
        })).outcome, "couldn't be read")
        let plain = look("--commits", "plain~10..plain")
        XCTAssertEqual(plain.outcome.out, "private details: looked at 10 commits, 10 messages, 10 changed files\n  listed word: 3 on ~/words.txt\nclean\n")

        // A push of three refs, and all that origin has.
        try repo.git("config", "remote.origin.url", "nowhere")
        let zeros = String(repeating: "0", count: 40)
        func pushed(_ remote: String, _ lines: String..., more: [String: String] = [:]) -> (outcome: Outcome, found: [Said]) {
            look("--push", remote, world: repo.world(more, input: Bytes(lines.joined(separator: "\n").utf8)))
        }
        let tag = try repo.git("rev-parse", "v1")
        let push = pushed("origin", "refs/heads/main \(ids[17]!) refs/heads/main \(zeros)", "refs/tags/v1 \(tag) refs/tags/v1 \(zeros)",
                          "(delete) \(zeros) refs/heads/gone \(ids[17]!)", "refs/heads/main \(ids[17]!) refs/heads/zebrafish \(zeros)")
        let published = main + [at(1, "old:1"), Said(listed(3), "message of ref v1:6")]
        XCTAssertEqual(Set(push.found), Set(published + [Said(listed(3), "ref 3: its name")]))
        XCTAssertTrue(push.outcome.out.contains("\nSo is a branch or a tag:\n  Its number, N, is its place in this push.\n"))
        for name in ["main", "zebrafish"] { try write("\(repo.root)/.git/refs/remotes/origin/\(name)", ids[17]!) }
        let again = pushed("origin", "refs/heads/main \(ids[17]!) refs/heads/fine \(zeros)")
        XCTAssertTrue(again.outcome.out.hasPrefix("private details: looked at 0 commits, 0 messages, 0 changed files, 1 branches and tags\n"), again.outcome.out)
        XCTAssertEqual(again.outcome.status, 0)
        XCTAssertEqual(pushed("origin", "(delete) \(zeros) refs/heads/fine \(ids[17]!)").outcome, Outcome(status: 0, out: "private details: nothing but deletions is being pushed\n"))
        let toAddress = pushed("\(home)/origin.git", "refs/heads/main \(ids[17]!) refs/heads/fine \(zeros)", more: ["RK_NO_PRIVATE_LIST": "1"]).outcome
        refuses(toAddress, "push to a remote by its name")
        XCTAssertFalse(toAddress.err.contains(home))
        refuses(look("--push", "origin").outcome, "what is being pushed couldn't be read")
        for what in ["tree", "blob"] {
            let object = try repo.git("rev-parse", what == "tree" ? "main^{tree}" : "main:a")
            refuses(pushed("origin", "refs/tags/odd \(object) refs/tags/odd \(zeros)").outcome, "couldn't be read")
        }

        let all = look("--history")
        XCTAssertEqual(Set(all.found), Set(published + [Said(listed(3), "ref 2: its name"), Said(listed(3), "ref 4: its name")]))
        XCTAssertTrue(all.outcome.out.hasPrefix("private details: looked at 14 commits, 15 messages, 20 changed files, 4 branches and tags\n"), all.outcome.out)
        XCTAssertTrue(all.outcome.out.contains("git for-each-ref refs/remotes/origin refs/tags | sed -n Np"))
        refuses(look("--history", world: repo.world(changed: { $0.first == "for-each-ref" ? Answer(status: 1) : $1 })).outcome, "the branches and tags couldn't be listed")
        refuses(look("--history", world: repo.world(changed: { $0.first == "cat-file" ? Answer() : $1 })).outcome, "couldn't be read")
        XCTAssertFalse((push.outcome.out + all.outcome.out + landing.outcome.out).lowercased().contains("zebrafish"))
    }

    /// git gives a commit's words in the encoding a person asks it for, where a listed word is other bytes.
    func testAPersonsOwnEncodingForGitsWords() throws {
        try write("\(home)/words.txt", "Été Works")
        try repo.git("commit", "-q", "--allow-empty", "-m", "for Été Works")
        for (name, value) in [("i18n.logOutputEncoding", "ISO-8859-1"), ("i18n.commitEncoding", "ISO-8859-1")] {
            try repo.git("config", name, value)
            finds(look("--commits", "HEAD").found, Said("listed word (line 1 of the list)", "\(try repo.git("rev-parse", "HEAD").prefix(7)) the message:1"))
        }
    }

    // MARK: - A list, and a machine with none

    func testAMachineWithNoList() throws {
        try repo.put("a", "fine")
        try repo.git("add", "a")
        try repo.git("commit", "-qm", "in")
        let blank = try write("\(home)/blank", "fine")
        let waived = repo.world(["RK_NO_PRIVATE_LIST": "1"]), missing = "there's no list of private words at ~/words.txt", offer = "RK_NO_PRIVATE_LIST=1"
        for mode in [[], ["--staged"], ["--message", blank]] {
            refuses(CheckDisclosure(half: app, world: waived, root: repo.root).run(mode), "every list is here: unset it")
        }
        try FileManager.default.moveItem(atPath: "\(home)/words.txt", toPath: "\(home)/away")
        for mode in [[], ["--staged"], ["--message", blank]] {
            let check = CheckDisclosure(half: app, world: repo.world(), root: repo.root).run(mode)
            refuses(check, missing)
            XCTAssertTrue(check.out.contains(offer) && check.out.contains("Its words were not looked for."), "\(mode)")
            let without = CheckDisclosure(half: app, world: waived, root: repo.root).run(mode)
            XCTAssertEqual(without.status, 0)
            XCTAssertTrue(without.out.contains("  listed word: NOT LOOKED FOR") && without.out.hasSuffix("clean\n"), without.out)
        }
        // For a landing, a release or a lone copy it counts for nothing, and isn't offered.
        try write("\(repo.root)/.git/refs/remotes/origin/main", try repo.git("rev-parse", "HEAD"))
        try repo.git("config", "remote.origin.url", "nowhere")
        let id = try repo.git("rev-parse", "HEAD")
        for mode in [["--commits", "HEAD"], ["--history"], ["--release"], ["--release", blank], ["--file", blank], ["--push", "origin"]] {
            let world = repo.world(["RK_NO_PRIVATE_LIST": "1"], input: Bytes("refs/heads/main \(id) refs/heads/main 0\n".utf8))
            let check = CheckDisclosure(half: app, world: world, root: repo.root).run(mode)
            refuses(check, missing)
            XCTAssertFalse(check.out.contains(offer), "\(mode)")
        }
        // A find's status stands, and the missing list is said too.
        let mail = try write("\(home)/mail", "fix: a", "see \(Made.address)")
        let both = look("--message", mail)
        XCTAssertEqual(both.outcome.status, 1)
        XCTAssertTrue(both.outcome.out.contains(missing) && both.outcome.out.contains("what the repository does"))
        // One list here and one not: the one here is still looked for.
        var two = app
        two.lists.append(.init("former name|SAMPLE_FORMER|~/away|words|exact-case"))
        let former = look("--message", try write("\(home)/mail", "a zebrafish"), world: waived, half: two)
        finds(former.found, Said("former name (line 3 of the list)", "the message:1"))
        XCTAssertTrue(former.outcome.out.contains("  listed word: NOT LOOKED FOR"))
    }

    func testAListThatCantBeRead() throws {
        let list = "\(home)/words.txt"
        chmod(list, 0)
        refuses(look("--staged").outcome, "the list of private words, ~/words.txt, can't be read")
        unlink(list)
        symlink("nowhere", list)
        refuses(look("--staged", world: repo.world(["RK_NO_PRIVATE_LIST": "1"])).outcome, "~/words.txt, can't be read")
        // In a folder that can't be entered, it is there all the same: no word of a machine with none excuses it.
        try write("\(home)/shut/words.txt", "zebrafish")
        chmod("\(home)/shut", 0)
        var shut = app
        shut.lists = [.init("listed word|SAMPLE_WORDS|~/shut/words.txt|words|any-case")]
        refuses(look("--staged", world: repo.world(["RK_NO_PRIVATE_LIST": "1"]), half: shut).outcome, "~/shut/words.txt, can't be read")
        chmod("\(home)/shut", 0o755)
        let named = look("--staged", world: repo.world(["SAMPLE_WORDS": "\(home)/nothing"])).outcome
        refuses(named, "the list of private words, $SAMPLE_WORDS, can't be read")
        XCTAssertFalse(named.err.contains(home))
    }

    // MARK: - Files and messages given

    func testFilesGivenByPath() throws {
        let other = try scratch(), posing = "one\n\u{02}\u{1F}the message\u{1F}0\u{1F}\u{1F}message\nzebrafish\n"
        try write("\(other)/docs/fixtures/a", "fine", "see http://host")
        try write("\(other)/b c", "to \(Made.address)", "zebrafish")
        try write("\(other)/zebrafish/x", Made.address)
        try write("\(other)/posing", bytes: Bytes(posing.utf8))
        try write("\(other)/-", "zebrafish")
        try write("\(other)/blank", "fine")
        try write("\(other)/empty", bytes: [])
        let paths = ["\(other)/docs/fixtures/a", "\(other)/b c", "\(other)/zebrafish/x", "posing", "-", "empty"] + Array(repeating: "blank", count: 600)
        let check = CheckDisclosure(half: app, world: repo.world(folder: other), root: "/nowhere")
        let outcome = check.run(["--file"] + paths)
        // A path it was given is shown, whatever is in it: the caller has it.
        finds(Said.read(outcome.out), Said("host in a fixture", "\(other)/docs/fixtures/a:2"), Said("network address", "\(other)/b c:1"), Said(listed(3), "\(other)/b c:2"),
              Said("network address", "\(other)/zebrafish/x:1"), Said(listed(3), "posing:3"), Said(listed(3), "-:1"))
        XCTAssertTrue(outcome.out.hasPrefix("private details: looked at 606 files\n"))
        let released = check.run(["--release", "blank", "posing"])
        XCTAssertTrue(released.out.hasPrefix("private details: looked at blank posing\n"), released.out)
        refuses(check.run(["--file", "blank", "nothing"]), "file 2 of those given can't be read")
        refuses(check.run(["--file", other]), "file 1 of those given can't be read")
        for words in [["--file"], ["--nope"], ["--message"], ["--staged", "x"], ["--commits"], ["--push"], ["--archive"]] {
            refuses(check.run(words), "usage: check-disclosure.sh")
        }
        XCTAssertEqual(check.run(["--message", "blank"]).out, "private details: looked at the commit's message\n  listed word: 3 on ~/words.txt\nclean\n")
    }

    func testAMessageAnEditorLeft() throws {
        let cut = "------------------------ >8 ------------------------"
        let path = try write("\(home)/message", "fix: a", "# \(cut)", "diff --git a/a b/a", "-a zebrafish")
        for (editor, mark, status) in [("vi", "#", 0), (":", "#", 1), ("vi", ";", 1), ("vi", "auto", 1)] as [(String, String, Int32)] {
            try repo.git("config", "core.commentChar", mark)
            XCTAssertEqual(look("--message", path, world: repo.world(["GIT_EDITOR": editor])).outcome.status, status, "\(editor) \(mark)")
        }
    }

    func testWhatToDoAboutAFindHasToBeSaid() throws {
        var failing = app
        (failing.advice, failing.adviceFailed) = (nil, true)
        let path = try write("\(home)/message", "a zebrafish"), fine = try write("\(home)/fine", "fine")
        refuses(look("--message", path, half: failing).outcome, "rk_disclosure_advice failed")
        XCTAssertEqual(look("--message", fine, half: failing).outcome.status, 0)
    }
}
