import XCTest
@testable import ReleaseTools

/// What the tests of the check and the hooks share. Every word, name and address in them is made up, and
/// one that would be a find, or break a rule on lines, is put together as the test runs, so that no
/// check of ReleaseKit's own finds it in these files.
enum Made {
    static let person = "pat", mail = "pat@" + "acme.dev"
    static let address = "10.20.30" + ".40", other = "10.20.31" + ".40"
    static let users = "/Us" + "ers", home = "/ho" + "me", local = ".lo" + "cal", reference = "op" + "://"
    static let keyLine = "BEGIN PRIV" + "ATE KEY"
    static let letters = "Ab3dEf6hIj9kLm2nOp5q"
    static let token = "gh" + "p_" + letters + letters
    static let phase = "Pha" + "se", pr = "PR " + "#", plan = "pl" + "an"
}

/// A find as the check prints it: its kind and its place.
struct Said: Hashable, CustomStringConvertible {
    let kind, place: String
    init(_ kind: String, _ place: String) { (self.kind, self.place) = (kind, place) }
    var description: String { "\(kind)|\(place)" }

    static func read(_ out: String) -> [Said] {
        var kind = "", found: [Said] = []
        for line in out.components(separatedBy: "\n") {
            if line.hasPrefix("    ") { found.append(Said(kind, String(line.dropFirst(4)))) } else if line.hasPrefix("  ") { kind = String(line.dropFirst(2)) }
        }
        return found
    }
}

extension World {
    /// One that answers nothing: no setting, no input, no git and no name.
    static func made(_ environment: [String: String] = [:], folder: String = "/nowhere", input: Bytes? = nil,
                     names: [String?] = [], git: @escaping Git.Run = { _, _ in nil }) -> World {
        World(environment: environment, folder: folder, input: { input }, git: { _, _ in Git(run: git) }, machineNames: { names })
    }
}

class ToolsTestCase: XCTestCase {
    /// In a run of every test each class of this bundle is a job of ScriptsTests' pool, which loads the bundle
    /// again for it by name, so the bundle's own run starts none of it, neither a set-up nor a test. Here, above
    /// each class's set-up, as XCTest goes on to setUpWithError past a skip in any it calls sooner.
    override func invokeTest() {
        if !Self.isLeftToThePool(CommandLine.arguments) { super.invokeTest() }
    }
    /// SwiftPM names tests after -XCTest for --filter and --skip, and none for all of them.
    static func isLeftToThePool(_ arguments: [String]) -> Bool { !arguments.contains("-XCTest") }

    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
    /// All that any check has said, for what may never be printed.
    private(set) var everything = ""

    private static var start: String?
    /// A repository of the test's own, in the folder "app" beside its "home", as MAKE leaves one: made
    /// once for the class, and copied for each test.
    func startingRepo(_ make: (Repo) throws -> Void) throws -> Repo {
        let folder = try scratch()
        if Self.start == nil {
            let first = "\(try scratch()).start"
            try make(try Repo("\(first)/app", home: "\(first)/home"))
            Self.start = first
        }
        for name in ["app", "home"] { try FileManager.default.copyItem(atPath: "\(Self.start!)/\(name)", toPath: "\(folder)/\(name)") }
        return try Repo("\(folder)/app", home: "\(folder)/home")
    }
    override class func tearDown() {
        if let start { try? FileManager.default.removeItem(atPath: start) }
        start = nil
    }

    private var made: [String] = []
    /// A folder of the test's own, gone after it.
    func scratch() throws -> String {
        var template = Array("\(NSTemporaryDirectory())/releasekit-tools.XXXXXX".utf8CString)
        let folder = String(cString: try XCTUnwrap(mkdtemp(&template)))
        made.append(folder)
        // Without a link in it, as git gives a folder's name.
        return String(cString: try XCTUnwrap(realpath(folder, nil)))
    }
    override func tearDown() {
        for folder in made where (try? FileManager.default.removeItem(atPath: folder)) == nil {
            // A case left one that can't be entered.
            _ = Programs.run("/bin/chmod", ["-R", "u+rwX", folder])
            try? FileManager.default.removeItem(atPath: folder)
        }
        made = []
    }

    @discardableResult
    func write(_ path: String, _ text: String...) throws -> String { try write(path, bytes: Bytes(text.map { $0 + "\n" }.joined().utf8)) }
    @discardableResult
    func write(_ path: String, bytes: Bytes) throws -> String {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(bytes).write(to: URL(fileURLWithPath: path))
        return path
    }

    /// A half that looks for these: each a kind's word and what follows it.
    func half(_ kinds: [String]..., lists: [String] = [], advice: String? = nil) -> CheckDisclosure.Half {
        var half = CheckDisclosure.Half()
        (half.kinds, half.lists, half.advice) = (kinds, lists.map { PrivateList.Entry($0) }, advice)
        return half
    }

    /// The check of TEXT, in this process, and each find.
    func look(_ half: CheckDisclosure.Half, _ reading: Reading, _ lists: [PrivateList] = [], _ mode: [String] = ["--file", "x"],
              names: [String?] = []) throws -> (outcome: Outcome, found: [Said]) {
        let check = CheckDisclosure(half: half, world: .made(names: names), root: "/nowhere")
        let outcome = try check.judge(reading, .init(found: lists), try XCTUnwrap(CheckDisclosure.Mode(mode)))
        everything += outcome.out + outcome.err
        return (outcome, Said.read(outcome.out))
    }

    /// Files of text, each by its name, as a commit of them would be read.
    func files(_ files: KeyValuePairs<String, [String]>) -> Reading {
        var reading = Reading()
        for (index, file) in files.enumerated() {
            reading.text.begin(.init(what: "file", number: index + 1, name: file.key))
            reading.text.addName(at: SearchText.newName)
            reading.text.addLines(RawText.encode(file.value.map { $0 + "\n" }.joined()))
        }
        return reading
    }
    func message(_ lines: String...) -> Reading {
        var reading = Reading()
        reading.text.begin(.init(what: "the message"))
        reading.text.addMessage(RawText.encode(lines.map { $0 + "\n" }.joined()))
        return reading
    }

    func list(_ lines: String..., form: String = "words", cases: String = "any-case", kind: String = "listed word") throws -> PrivateList {
        try PrivateList(.init("\(kind)|WORDS|~/words.txt|\(form)|\(cases)"), shown: "~/words.txt", text: RawText.encode(lines.map { $0 + "\n" }.joined()))
    }
    func listed(_ line: Int) -> String { "listed word (line \(line) of the list)" }

    /// That each was found, and nothing else was.
    func finds(_ found: [Said], _ expected: Said..., file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Set(found), Set(expected), file: file, line: line)
        XCTAssertEqual(found.count, Set(found).count, "a place twice", file: file, line: line)
    }
    func refuses(_ outcome: Outcome, _ words: String, file: StaticString = #filePath, line: UInt = #line) {
        everything += outcome.out + outcome.err
        XCTAssertEqual(outcome.status, 2, outcome.out, file: file, line: line)
        XCTAssertTrue((outcome.out + outcome.err).contains(words), outcome.out + outcome.err, file: file, line: line)
        XCTAssertFalse("\n\(outcome.out)".contains("\nclean\n"), file: file, line: line)
    }
    func refuses(_ words: String, file: StaticString = #filePath, line: UInt = #line, _ make: () throws -> some Any) {
        XCTAssertThrowsError(try make(), file: file, line: line) { error in
            let said = (error as? Refusal)?.words ?? "\(error)"
            everything += said
            XCTAssertTrue(said.contains(words), said, file: file, line: line)
        }
    }
}
