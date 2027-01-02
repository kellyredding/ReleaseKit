import XCTest
@testable import ReleaseTools

/// scripts/program.sh and program-build: that the program started is the one of the very sources there now, and that no
/// build takes another's. The kits are a few small files, and swift is a stand-in whose program says what its kit's one
/// source holds. RunTests has the real swift build the real one.
final class ProgramStartTests: KitTestCase {
    private var store: String { "\(folder)/store" }

    override func setUpWithError() throws {
        try super.setUpWithError()
        // It says each build, and waits in one whose kit has a file "holds" until that says to go.
        try write("\(folder)/tools/swift", "#!/bin/bash", "while [ $# -gt 0 ]; do case \"$1\" in --package-path) kit=\"$2\" ;; --scratch-path) at=\"$2\" ;; esac; shift; done",
                  "mkdir -p \"$at/release\"", "printf '#!/bin/bash\\necho \"%s\"\\n' \"$(cat \"$kit/Sources/ReleaseTools/one.swift\")\" >\"$at/release/releasekit\"", "chmod +x \"$at/release/releasekit\"",
                  "echo \"${kit##*/}\" >>'\(folder)/builds'", "# Its parent is program-build, and lockf is that one's.",
                  "[ ! -e \"$kit/holds\" ] || { ps -o ppid= -p $PPID | tr -d ' ' >>'\(folder)/lockf'; echo $$ >>'\(folder)/pids'; until [ -e \"$kit/go\" ] || [ ! -d '\(folder)' ]; do sleep 0.05; done; }")
        chmod("\(folder)/tools/swift", 0o755)
    }

    /// A kit at PATH whose program says TEXT, each of its files as old as DAYS.
    private func kit(_ path: String, _ text: String, days: Int) throws {
        for name in ["bin/clean-env", "scripts/ended.sh", "scripts/program-build", "scripts/program.sh"] {
            try write("\(folder)/\(path)/\(name)", bytes: try Files.read("\(Self.root)/\(name)"))
            chmod("\(folder)/\(path)/\(name)", 0o755)
        }
        for name in ["Package.swift", "Sources/releasekit/main.swift", "Sources/ReleaseTools/More/two.swift", "Sources/ReleaseSandbox/one.c", "Sources/ReleaseSandbox/include/one.h"] { try write("\(folder)/\(path)/\(name)", "one for them all") }
        try write("\(folder)/\(path)/Sources/ReleaseTools/one.swift", text)
        try age(path, days: days)
    }
    private func age(_ path: String, days: Int) throws {
        let then = timeval(tv_sec: began - days * 86400, tv_usec: 0), whole = "\(folder)/\(path)"
        for entry in Files.isFolder(whole) ? try Files.tree(whole).map({ "\(whole)/\($0.path)" }) + [whole] : [whole] { XCTAssertEqual(utimes(entry, [then, then]), 0) }
    }
    private let began = time(nil)
    private func starts(_ path: String, name: String = "run") throws -> pid_t {
        try start(["/bin/bash", "-c", ". \"$1/scripts/program.sh\"; rk_program '' \"$1\" && \"$rk_program_at\"", "_", "\(folder)/\(path)"], name: name, ["RK_PROGRAM_STORE": store, "PATH": "\(folder)/tools:\(Repo.path)"])
    }
    /// What the program of the kit there says.
    private func says(_ path: String, line: UInt = #line) throws -> String {
        XCTAssertEqual(wait(try starts(path), line: line), 0, read("run.err"), line: line)
        return Files.trimmed(read("run.out"))
    }
    private func move(_ from: String, _ to: String) throws { try FileManager.default.moveItem(atPath: "\(folder)/\(from)", toPath: "\(folder)/\(to)") }

    /// Sources put in others' place are older than the last look at that path when they are a vendored copy, as old as their
    /// commit, or another checkout's.
    func testOlderSourcesInTheSamePlace() throws {
        try kit("app/kit", "the first", days: 3)
        try kit("newer", "the second", days: 2)
        XCTAssertEqual(try says("app/kit"), "the first")
        XCTAssertEqual(try says("app/kit"), "the first")
        XCTAssertEqual(read("builds"), "kit\n")
        try move("app/kit", "kept")
        try move("newer", "app/kit")
        XCTAssertEqual(try says("app/kit"), "the second")
        // And back, which builds nothing again.
        try move("app/kit", "newer")
        try move("kept", "app/kit")
        XCTAssertEqual(try says("app/kit"), "the first")
        XCTAssertEqual(read("builds"), "kit\nkit\n")
        // A link that is led to another is no other.
        try FileManager.default.createSymbolicLink(atPath: "\(folder)/linked", withDestinationPath: "\(folder)/app/kit")
        XCTAssertEqual(try says("linked"), "the first")
        unlink("\(folder)/linked")
        try FileManager.default.createSymbolicLink(atPath: "\(folder)/linked", withDestinationPath: "\(folder)/newer")
        XCTAssertEqual(try says("linked"), "the second")
        XCTAssertEqual(read("builds"), "kit\nkit\n")
        // One edited where it is.
        try write("\(folder)/newer/Sources/ReleaseTools/one.swift", "the third")
        XCTAssertEqual(try says("newer"), "the third")
    }

    /// A checkout copied over another by what keeps each file's time, and each folder's: what was read there is as old as
    /// it was where it came from, in the very file that was there or in another.
    func testSourcesCopiedOverOthers() throws {
        try kit("kit", "the first", days: 3)
        XCTAssertEqual(try says("kit"), "the first")
        for (days, words) in [(2, ["/bin/cp", "-pR"]), (1, ["/usr/bin/rsync", "-a"])] {
            // Every other file is as it is there, by its time as well.
            let text = "by \(words[0])", changed = "Sources/ReleaseTools/one.swift"
            try kit("from", text, days: 3)
            try age("from/\(changed)", days: days)
            XCTAssertEqual(Programs.run(words[0], [words[1], "\(folder)/from/", "\(folder)/kit/"])?.status, 0)
            for (path, days) in [("Package.swift", 3), ("Sources/ReleaseTools", 3), (changed, days)] {
                var about = stat()
                stat("\(folder)/kit/\(path)", &about)
                XCTAssertEqual(about.st_mtimespec.tv_sec, began - days * 86400, "\(path) by \(words[0])")
            }
            XCTAssertEqual(try says("kit"), text)
            XCTAssertEqual(try says("kit"), text)
        }
        XCTAssertEqual(read("builds"), "kit\nkit\nkit\n", "once for each")
        // Nor does one that can't be written, or removed, stand in the way of the next.
        XCTAssertEqual(chflags("\(folder)/kit/Sources/ReleaseTools/one.swift", UInt32(UF_IMMUTABLE)), 0)
        chmod("\(folder)/kit/Sources/ReleaseTools", 0o555)
        try write("\(folder)/kit/Package.swift", "another")
        XCTAssertEqual(try says("kit"), "by /usr/bin/rsync")
        XCTAssertEqual(chflags("\(folder)/kit/Sources/ReleaseTools/one.swift", 0), 0)
        chmod("\(folder)/kit/Sources/ReleaseTools", 0o755)
        XCTAssertEqual(try says("kit"), "by /usr/bin/rsync")
    }

    /// A lockf ended by itself lets the next build in while its own goes on, and neither's program is the other's.
    func testABuildWhoseLockWasLost() throws {
        for name in ["one", "two"] {
            try kit(name, "the program of \(name)", days: 1)
            try write("\(folder)/\(name)/holds", "")
        }
        let one = try starts("one", name: "one")
        waitFor("pids")
        XCTAssertEqual(kill(try XCTUnwrap(pids("lockf").first { $0 > 1 }), SIGTERM), 0)
        let two = try starts("two", name: "two")
        waitFor("pids", 2)
        try write("\(folder)/one/go", "")
        // Its build ends, and takes nothing of the other's for its own.
        XCTAssertNotEqual(wait(one), 0)
        for _ in 0..<200 where pids().first.map({ kill($0, 0) == 0 }) == true { usleep(20_000) }
        usleep(300_000)
        try write("\(folder)/two/go", "")
        XCTAssertEqual(wait(two), 0, read("two.err"))
        XCTAssertEqual(read("two.out"), "the program of two\n")
        XCTAssertEqual(try says("one"), "the program of one")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store).filter { $0.hasPrefix("building") }, [])
    }
}
