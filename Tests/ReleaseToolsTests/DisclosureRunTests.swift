import XCTest
@testable import ReleaseTools

/// What only the program itself shows of the check for private details: what a stop leaves of the files it
/// had copied, and a half's words as the shell hands them over.
final class DisclosureRunTests: KitTestCase {
    private static let bash = Programs.find("bash", path: Repo.path)!
    private var repo: Repo!
    private var temporary: String { "\(folder)/tmp" }

    override func setUpWithError() throws {
        try super.setUpWithError()
        repo = try Repo("\(folder)/app", home: "\(folder)/home")
        try FileManager.default.createDirectory(atPath: temporary, withIntermediateDirectories: true)
    }
    private func left() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: temporary) }

    /// The program, started by a shell that hands it HALF, written as bash's $'…' takes it.
    private func check(_ half: String, _ words: String = "", path: String? = nil) throws -> pid_t {
        try write("\(folder)/start", "export RK_DISCLOSURE_HALF=$'\(half)end\\037\\036'\nexec '\(Self.built)' check-disclosure '\(repo.root)' \(words)")
        return try start([Self.bash, "\(folder)/start"], repo.environment.merging(["TMPDIR": temporary, "PATH": path ?? repo.environment["PATH"]!]) { $1 })
    }

    /// The tree is read through a store of objects of its own, which holds every file here as it is now.
    func testNothingIsLeftOfTheTreeItCopied() throws {
        try repo.put("a", "an oddity")
        XCTAssertEqual(wait(try check("kind\\037kind\\037odd\\037\\037o[d]dity\\037\\036")), 1, read("run.err"))
        XCTAssertEqual(Said.read(read("run.out")), [Said("odd", "a:1")])
        XCTAssertEqual(try left(), [])

        // Nor by a stop that comes once the files are there, which ends the check by its signal.
        let git = try XCTUnwrap(Programs.find("git", path: Repo.path))
        try write("\(folder)/tools/git", "#!/bin/bash\n'\(git)' \"$@\" || exit\ncase \" $* \" in *' add '*) echo $$ >>\"$R/pids\"; exec sleep 300 ;; esac")
        XCTAssertEqual(chmod("\(folder)/tools/git", 0o755), 0)
        for signal in [SIGTERM, SIGINT, SIGHUP] {
            try? FileManager.default.removeItem(atPath: "\(folder)/pids")
            repo.environment["R"] = folder
            let caller = try check("kind\\037kind\\037odd\\037\\037o[d]dity\\037\\036", path: "\(folder)/tools:\(Repo.path)")
            waitFor("pids")
            XCTAssertEqual(try left().count, 1)
            kill(caller, signal)
            XCTAssertEqual(wait(caller), 128 + signal, read("run.err"))
            XCTAssertEqual(try left(), [], "\(signal)")
            XCTAssertFalse(read("run.out").contains("clean"))
            noneAlive(1)
        }
    }

    /// A signal that comes just as a command's folder is made: it goes all the same.
    func testAFolderMadeAsASignalComesIsRemoved() throws {
        let ending = Ending(), ended = expectation(description: "it ended")
        defer { signal(SIGHUP, SIG_DFL); signal(SIGTERM, SIG_DFL); signal(SIGINT, SIG_DFL) }
        ending.heed(startedInBackground: false) { XCTAssertEqual($0, SIGHUP); ended.fulfill() }
        let folder = "\(temporary)/made"
        XCTAssertNotNil(ending.adding {
            mkdir(folder, 0o700)
            kill(getpid(), SIGHUP)
            usleep(300_000)
            return { rmdir(folder) }
        })
        wait(for: [ended], timeout: 20)
        XCTAssertEqual(try left(), [])
    }

    /// A pattern in a file that is no UTF-8 names that very byte, as a file in that encoding holds it.
    func testAByteOfAHalfsThatIsNoText() throws {
        let text = try write("\(folder)/text", bytes: Bytes("caf".utf8) + [0xE9, 0x0A] + Bytes("café\n".utf8))
        XCTAssertEqual(wait(try check("kind\\037kind\\037odd\\037\\037caf\\351\\037\\036", "--file '\(text)'")), 1, read("run.out") + read("run.err"))
        XCTAssertEqual(Said.read(read("run.out")), [Said("odd", "\(text):1")])
    }
}
