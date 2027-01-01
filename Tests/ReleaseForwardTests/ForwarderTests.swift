import XCTest
@testable import ReleaseForward

/// What the library gives bash, what it does with the doctor's own checks, and what it says when bash
/// can't be started. `test/forwarder-swift-spec` holds a program built with it to ReleaseKit's rule.
final class ForwarderTests: XCTestCase {
    private let program = "/Users/example/.example-tool/bin/example-tool"

    private func script(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return String(decoding: try Data(contentsOf: root.appendingPathComponent("scripts/\(name)")), as: UTF8.self)
    }

    // MARK: - The text

    func testTheForwarderIsTheScriptByteForByte() throws {
        XCTAssertEqual(Array(forwarderScript.utf8), Array(try script("update-forward.sh").utf8),
                       "run bin/write-forwarder-text")
    }

    func testTheNoBashLineIsTheFileByteForByte() throws {
        XCTAssertEqual(Array(forwarderNoBash.utf8), Array(try script("update-forward-no-bash.txt").utf8),
                       "run bin/write-forwarder-text")
    }

    // MARK: - What bash is given

    func testTheUpdateGivesBashItsWordsAsTheyAre() {
        let words = ["--version", "1.2.3", "", "two words", "--doctor", "--json"]
        for forwarder in [Forwarder(app: "Example Tool"), Forwarder(app: "Example Tool") { [.ok("the config")] }] {
            XCTAssertEqual(forwarder.arguments("update", words, program: program),
                           ["-c", forwarderScript, "releasekit-forward", "update", "Example Tool", program] + words)
        }
    }

    func testADoctorWithChecksOfItsOwnNamesTheWordToComeBackWith() {
        XCTAssertEqual(
            Forwarder(app: "Example Tool") { [] }.arguments("doctor", ["--json"], program: program),
            ["-c", forwarderScript, "releasekit-forward", "doctor", "--own-checks", "doctor-own-checks",
             "Example Tool", program, "--json"])
    }

    func testADoctorWithNoneNamesNone() {
        XCTAssertEqual(
            Forwarder(app: "Example Tool").arguments("doctor", ["--apps-dir", "/Apps Folder"], program: program),
            ["-c", forwarderScript, "releasekit-forward", "doctor", "Example Tool", program, "--apps-dir", "/Apps Folder"])
    }

    // MARK: - The doctor's own checks

    private func ownChecks(_ checks: [DoctorCheck], _ arguments: [String]) -> (status: Int32?, said: [String]) {
        var said: [String] = []
        let status = Forwarder(app: "Example Tool") { checks }.ownChecks(arguments) { said.append($0) }
        return (status, said)
    }

    func testItsOwnChecksArePrintedInReleaseKitsLineForm() {
        let made = ownChecks([.ok("the config"), .info("the cache: 2 MB"), .warn("the log is large"), .off("no key")],
                             ["doctor-own-checks", "0"])
        XCTAssertEqual(made.said, ["", "ok   the config", "info the cache: 2 MB", "warn the log is large", "off  no key"])
    }

    func testACheckIsOneLineWhateverItsText() {
        XCTAssertEqual(ownChecks([.ok(" the helper said:\n  ok   \r\n\noff  this ")], ["doctor-own-checks", "0"]).said,
                       ["", "ok   the helper said: ok off  this"])
    }

    func testReleaseKitsStatusStandsUnlessItIs0() {
        for (given, checks, status) in [
            ("0", [DoctorCheck.ok("a")], Int32(0)), ("0", [.info("a"), .warn("b")], 0), ("0", [], 0),
            ("0", [.ok("a"), .off("b")], 1), ("1", [.ok("a")], 1), ("4", [.off("a")], 4), ("130", [.ok("a")], 130),
        ] {
            XCTAssertEqual(ownChecks(checks, ["doctor-own-checks", given]).status, status, "\(given), \(checks)")
        }
    }

    func testWithoutAStatusItCanReadItFails() {
        XCTAssertEqual(ownChecks([.ok("a")], ["doctor-own-checks"]).status, 1)
        XCTAssertEqual(ownChecks([.ok("a")], ["doctor-own-checks", "ok"]).status, 1)
    }

    func testAnyOtherCommandIsTheProgramsAndNoCheckIsMade() {
        let forwarder = Forwarder(app: "Example Tool") { XCTFail("made a check"); return [] }
        for arguments in [[], ["doctor"], ["update", "doctor-own-checks"]] {
            XCTAssertNil(forwarder.ownChecks(arguments) { XCTFail($0) }, "\(arguments)")
        }
        XCTAssertNil(Forwarder(app: "Example Tool").ownChecks(["doctor-own-checks", "0"]) { XCTFail($0) })
    }

    // MARK: - When bash can't be started

    /// What `body` writes to standard error.
    private func standardError(_ body: () -> Void) throws -> String {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("release-forward-\(UUID().uuidString)")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
        defer { try? FileManager.default.removeItem(at: file) }
        let handle = try FileHandle(forWritingTo: file)
        let before = dup(STDERR_FILENO)
        dup2(handle.fileDescriptor, STDERR_FILENO)
        body()
        dup2(before, STDERR_FILENO)
        close(before)
        return try String(contentsOf: file, encoding: .utf8)
    }

    func testWhenBashCantStartItSaysReleaseKitsLineAloneAndReturns1() throws {
        let forwarder = Forwarder(app: "Example Tool")
        for command in ["update", "doctor"] {
            var status: Int32?
            let said = try standardError {
                status = forwarder.become(forwarder.arguments(command, []), bash: "/nonexistent/bash")
            }
            XCTAssertEqual(status, 1)
            XCTAssertEqual(said, "Error: /bin/bash can't be started, so this copy of Example Tool can't update itself"
                               + " or check its install.\n")
        }
    }

    func testWhenBashCantStartTheSignalsAreAsTheyWere() throws {
        let onPipe = signal(SIGPIPE, SIG_IGN)
        var usr2 = sigset_t()
        var before = sigset_t()
        sigemptyset(&usr2)
        sigaddset(&usr2, SIGUSR2)
        pthread_sigmask(SIG_BLOCK, &usr2, &before)
        defer {
            signal(SIGPIPE, onPipe)
            pthread_sigmask(SIG_SETMASK, &before, nil)
        }
        let forwarder = Forwarder(app: "Example Tool")
        _ = try standardError { _ = forwarder.become(forwarder.arguments("update", []), bash: "/nonexistent/bash") }
        var action = sigaction()
        sigaction(SIGPIPE, nil, &action)
        XCTAssertEqual(unsafeBitCast(action.__sigaction_u.__sa_handler, to: Int.self), unsafeBitCast(SIG_IGN, to: Int.self),
                       "SIGPIPE is ignored again")
        var blocked = sigset_t()
        pthread_sigmask(SIG_SETMASK, nil, &blocked)
        XCTAssertEqual(sigismember(&blocked, SIGUSR2), 1, "what the thread blocked is blocked again")
    }
}
