import XCTest
@testable import ReleaseUpdate

final class UpdateArgumentsTests: BesideThePoolTestCase {

    func testNoWordsInstallTheLatestRelease() throws {
        XCTAssertEqual(try UpdateArguments.parse([]), UpdateOptions())
    }

    func testEachBareWordAndItsDashedForm() throws {
        for word in ["preview", "--preview"] {
            XCTAssertEqual(try UpdateArguments.parse([word]), UpdateOptions(preview: true), word)
        }
        for word in ["force", "--force"] {
            XCTAssertEqual(try UpdateArguments.parse([word]), UpdateOptions(force: true), word)
        }
        for word in ["help", "--help", "-h"] {
            XCTAssertEqual(try UpdateArguments.parse([word]), UpdateOptions(help: true), word)
        }
        for word in ["local", "--local"] {
            XCTAssertEqual(try UpdateArguments.parse([word]), UpdateOptions(local: true), word)
        }
    }

    func testLocalWithNoPath() throws {
        XCTAssertEqual(try UpdateArguments.parse(["--local"]), UpdateOptions(local: true))
    }

    func testLocalWithAPath() throws {
        XCTAssertEqual(try UpdateArguments.parse(["--local", "~/projects/example-tool"]),
                       UpdateOptions(local: true, localPath: "~/projects/example-tool"))
    }

    func testLocalFollowedByABareWordTakesItAsAWord() throws {
        XCTAssertEqual(try UpdateArguments.parse(["--local", "preview"]), UpdateOptions(local: true, preview: true))
        XCTAssertEqual(try UpdateArguments.parse(["local", "force"]), UpdateOptions(local: true, force: true))
    }

    func testLocalFollowedByAFlagTakesNoPath() throws {
        XCTAssertEqual(try UpdateArguments.parse(["--local", "--force"]), UpdateOptions(local: true, force: true))
    }

    func testVersionDropsItsV() throws {
        XCTAssertEqual(try UpdateArguments.parse(["--version", "v1.2.3"]), UpdateOptions(version: "1.2.3"))
        XCTAssertEqual(try UpdateArguments.parse(["--version", "1.2.3"]), UpdateOptions(version: "1.2.3"))
    }

    func testVersionWithNoValueIsRefused() {
        XCTAssertThrowsError(try UpdateArguments.parse(["--version"])) { error in
            XCTAssertEqual((error as? UpdateUsageError)?.description, "--version needs a version, like 0.1.0")
        }
    }

    func testVersionFollowedByAFlagIsRefused() {
        XCTAssertThrowsError(try UpdateArguments.parse(["--version", "-x"])) { error in
            XCTAssertEqual((error as? UpdateUsageError)?.description, "--version needs a version, like 0.1.0")
        }
    }

    func testLocalBesideVersionIsRefused() {
        XCTAssertThrowsError(try UpdateArguments.parse(["--local", "--version", "1.0.0"])) { error in
            XCTAssertEqual((error as? UpdateUsageError)?.description,
                           "--local builds your checkout; it cannot be combined with --version")
        }
    }

    func testAnUnknownWordIsRefused() {
        XCTAssertThrowsError(try UpdateArguments.parse(["latest"])) { error in
            XCTAssertEqual((error as? UpdateUsageError)?.description, "Unknown update option 'latest'")
        }
    }

    func testInstallArgumentsSpellInstallShFlags() {
        XCTAssertEqual(Updater.installArguments(UpdateOptions(version: "1.2.3", preview: true, force: true)),
                       ["--version", "1.2.3", "--preview", "--force"])
        XCTAssertEqual(Updater.installArguments(UpdateOptions(local: true, localPath: "x")), [])
    }
}
