import XCTest
@testable import ReleaseUpdate

final class ProcessUpdateRunnerTests: BesideThePoolTestCase {
    private let runner = ProcessUpdateRunner()

    func testStdinReachesTheChildAndStdoutComesBack() async throws {
        let result = try await runner.run(["cat"], stdin: Data("hello\n".utf8), captureStdout: true)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(String(decoding: result.stdout, as: UTF8.self), "hello\n")
    }

    func testTheChildsStatusPassesThrough() async throws {
        let result = try await runner.run(["sh", "-c", "exit 3"], stdin: nil, captureStdout: false)
        XCTAssertEqual(result.status, 3)
    }

    func testAChildKilledByASignalReports128PlusIt() async throws {
        let result = try await runner.run(["sh", "-c", "kill -TERM $$"], stdin: nil, captureStdout: false)
        XCTAssertEqual(result.status, 128 + SIGTERM)
    }

    func testAChildThatLeavesStdinUnreadEndsOnlyItself() async throws {
        let big = Data(repeating: 0x61, count: 4 << 20)
        let result = try await runner.run(["true"], stdin: big, captureStdout: false)
        XCTAssertEqual(result.status, 0)
    }

    func testWhichFindsAProgramOnPathAndNothingElse() {
        XCTAssertNotNil(runner.which("sh"))
        XCTAssertNil(runner.which("no-such-program-\(UUID().uuidString)"))
    }
}
