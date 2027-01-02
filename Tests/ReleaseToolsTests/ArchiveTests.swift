import XCTest
@testable import ReleaseTools

/// A release's archive, made by the system's own tar as bin/package makes one: what is found in its
/// files, their names and what it records of each, and that one not read whole is refused.
final class ArchiveTests: ToolsTestCase {
    private var folder = ""
    override func setUpWithError() throws { folder = try scratch() }

    /// An archive of FILES in the folder "sample", each by its name, packed as the options say.
    private func pack(_ files: KeyValuePairs<String, Bytes>, links: [String: String] = [:], noting: String? = nil, _ options: String...) throws -> String {
        try? FileManager.default.removeItem(atPath: "\(folder)/sample")
        for (name, held) in files { try write("\(folder)/sample/\(name)", bytes: held) }
        for (name, target) in links { try FileManager.default.createSymbolicLink(atPath: "\(folder)/sample/\(name)", withDestinationPath: target) }
        if let noting { XCTAssertEqual(setxattr("\(folder)/sample/\(noting)", "com.example.note", "zebrafish", 9, 0, 0), 0) }
        return try tar(["--no-fflags", "--uid", "0", "--gid", "0", "--uname", "root", "--gname", "wheel"] + (noting == nil ? ["--no-xattrs"] : ["--xattrs"]) + options
            + ["-czf", "sample.tar.gz", "sample"])
    }
    private func tar(_ words: [String]) throws -> String {
        let made = try XCTUnwrap(Programs.run("/usr/bin/tar", words, environment: ["COPYFILE_DISABLE": "1", "PATH": "/usr/bin:/bin"], in: folder))
        XCTAssertEqual(made.status, 0, RawText.decode(made.said))
        return "\(folder)/sample.tar.gz"
    }
    private func look(_ archive: String, _ app: CheckDisclosure.Half) -> (outcome: Outcome, found: [Said]) {
        let outcome = CheckDisclosure(half: app, world: .made(["HOME": folder, "WORDS": "\(folder)/another", "RK_NO_PRIVATE_LIST": "1"]), root: "/nowhere").run(["--archive", archive])
        return (outcome, Said.read(outcome.out))
    }
    private func number(of name: String, in archive: String) throws -> Int {
        let listed = try XCTUnwrap(Programs.run("/usr/bin/tar", ["-tzf", archive]))
        return try XCTUnwrap(RawText.decode(listed.out).components(separatedBy: "\n").firstIndex(of: "sample/\(name)")) + 1
    }
    private var app: CheckDisclosure.Half {
        half(["addresses", "network address"], ["emails", "email address"], ["homes", "home folder", "example"],
             lists: ["listed word|WORDS|~/words.txt|words|any-case"], advice: "what the repository does\n")
    }

    func testWhatAnArchiveHoldsAndRecords() throws {
        try write("\(folder)/words.txt", "zebrafish", "fennec gmbh")
        try write("\(folder)/another", "nothing-here")
        let tool = Bytes("\u{1}\nhttp://\(Made.address)/\n\(Made.mail)\n/Users/example/x\n".utf8), version = Bytes("1.2.3\n".utf8)
        let (clean, none) = look(try pack(["bin/tool": tool, "VERSION": version], links: ["link": "bin/tool"]), app)
        XCTAssertEqual(none, [])
        XCTAssertEqual(clean.out, "private details: looked at the archive's 5 entries, 2 files, and what it records of them\n  listed word: 2 on ~/words.txt\nclean\n")

        // A word in a program, wherever in a long line of zeros it stands, as words or as UTF-16.
        let zeros = Bytes(repeating: 0, count: 5000), wide = Bytes("zebrafish".utf8.map { [$0, 0] as Bytes }.joined())
        let held = tool + Bytes("a zebrafish\n\(Made.home)/pat/kit\n".utf8) + zeros + wide + zeros + [0x0A] + zeros + Bytes("fennec\0gmbh\n".utf8)
            + Bytes(repeating: 0, count: 300_000) + Bytes("zebrafish\n".utf8)
        let long = String(repeating: "long", count: 30)
        let archive = try pack(["bin/tool": held, "zebrafish-1": version, "noted": version, "\(long)/\(long)-zebrafish": version],
                               links: ["to": "../zebrafish/x", "two": "fennec-gmbh"], noting: "noted")
        let (found, places) = look(archive, app)
        let program = [Said(listed(1), "sample/bin/tool:5"), Said("home folder", "sample/bin/tool:6"), Said(listed(1), "sample/bin/tool:7"),
                       Said(listed(2), "sample/bin/tool:8"), Said(listed(1), "sample/bin/tool:9")]
        let names = try [Said(listed(1), "file \(number(of: "zebrafish-1", in: archive)): its name"), Said(listed(1), "file \(number(of: "\(long)/\(long)-zebrafish", in: archive)): its name")]
        let recorded = try [("to", 1), ("two", 2), ("noted", 1)].map { Said(listed($0.1), "what is recorded of the entries:\(try number(of: $0.0, in: archive))") }
        XCTAssertTrue(Set(places).isSuperset(of: program + names + recorded), "\(places)")
        let extra = "an extra record of a file: its attributes, or a ._ file of them"
        XCTAssertTrue(places.contains { $0.kind == extra })
        // The record of a name too long for a file's own says that name as well.
        XCTAssertTrue(Set(places).subtracting(program + names + recorded).allSatisfy { $0.kind == extra || $0.place.hasPrefix("what is recorded") }, "\(places)")
        XCTAssertTrue(found.out.contains("  COPYFILE_DISABLE=1 tar -tzf ARCHIVE | sed -n Np\n"))
        XCTAssertFalse(found.out.contains("zebrafish") || found.out.contains("what the repository does"))

        unlink("\(folder)/words.txt")
        let listless = look(archive, app).outcome
        XCTAssertTrue(listless.out.contains("there's no list of private words at ~/words.txt") && !listless.out.contains("RK_NO_PRIVATE_LIST"))
    }

    /// Each of these another owner's alone, one too long for a file's own record; then a ._ file, and a
    /// path that needs an extra record, which is no find.
    func testAnotherOwnerAndAnExtraRecord() throws {
        let long = String(repeating: "long", count: 30)
        try write("\(folder)/blank", "fine")
        let rows = [("user", "pat", "wheel", 0, 0), ("group", "root", "pat", 0, 0), ("uid", "root", "wheel", 501, 0), ("gid", "root", "wheel", 0, 20),
                    ("long", long, "wheel", 0, 0), ("._tool", "root", "wheel", 0, 0), ("\(long)/\(long)", "root", "wheel", 0, 0)]
        try write("\(folder)/owners.mtree", "#mtree", rows.map {
            "sample/\($0.0) type=file uname=\($0.1) gname=\($0.2) uid=\($0.3) gid=\($0.4) mode=644 time=0 contents=\(folder)/blank"
        }.joined(separator: "\n"))
        _ = try tar(["--no-xattrs", "--no-fflags", "-cf", "zebrafish", "@owners.mtree"])
        let packed = try XCTUnwrap(Programs.run("/usr/bin/gzip", ["-cN", "zebrafish"], in: folder))
        try write("\(folder)/sample.tar.gz", bytes: packed.out)
        let (outcome, found) = look("\(folder)/sample.tar.gz", half(["keys", "private key"]))
        finds(found, Said("an owner or a group other than root and wheel, 0 and 0", "5 of the archive's 7 entries"),
              Said("an extra record of a file: its attributes, or a ._ file of them", "1 of the archive's 7 entries"),
              Said("a name or a comment in gzip's own header", "the archive"))
        XCTAssertEqual(outcome.status, 1)
        for word in ["pat", long, "501", "zebrafish"] { XCTAssertFalse(outcome.out.contains(word)) }
    }

    func testOneThatCantBeReadWhole() throws {
        let archive = try pack(["bin/tool": Bytes("fine\n".utf8), "VERSION": Bytes("1.2.3\n".utf8)])
        let whole = try XCTUnwrap(Programs.run("/usr/bin/gzip", ["-dc", archive])).out, packed = try Files.read(archive)
        func read(_ tar: Bytes) throws -> Int {
            var text = SearchText()
            return try Archive(tar, packed: Bytes(packed.prefix(4)), into: &text).entries
        }
        XCTAssertEqual(try read(whole), 4)
        // Cut partway through a file, and between two; a byte changed; more after its end; and none at all.
        var changed = whole
        changed[0] ^= 1
        for bad in [Bytes(whole.prefix(1100)), Bytes(whole.prefix(1536)), changed, whole + Bytes("zebrafish\n".utf8), Bytes(repeating: 0, count: 1024), []] {
            XCTAssertThrowsError(try read(bad)) { XCTAssertTrue($0 is Archive.Torn) }
        }
        try write("\(folder)/cut.tar.gz", bytes: Bytes(packed.prefix(200)))
        refuses(look("\(folder)/cut.tar.gz", half()).outcome, "the archive given couldn't be read")
        refuses(look("\(folder)/nothing", half()).outcome, "the archive given can't be read")
    }
}
