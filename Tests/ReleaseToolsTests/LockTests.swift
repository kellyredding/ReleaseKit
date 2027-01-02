import XCTest
@testable import ReleaseTools

/// A checkout's lock, whose build a product is, and a file another app installs.
final class LockTests: ToolsTestCase {
    private func processes(_ above: [pid_t: time_t]) -> Lock.Above { { above } }

    func testWhoHoldsIt() {
        let above: [pid_t: time_t] = [40: 100, 50: 200]
        for (text, when, holder) in [("40\n", 100, 40), ("50\n", 198, 50), ("50\n", 197, nil), ("41\n", 900, nil), ("40", 900, nil), ("", 900, nil),
                                     (" 40\n", 900, nil), ("40x\n", 900, nil), ("4294967336\n", 900, nil)] as [(String, time_t, pid_t?)] {
            XCTAssertEqual(Lock.isHeld(by: Bytes(text.utf8), written: when, above: above), holder, "\(text) \(when)")
        }
        let real = Lock.processes(above: getpid())
        XCTAssertNotNil(real[getppid()])
        XCTAssertNil(real[getpid()])
        XCTAssertTrue(real.values.allSatisfy { $0 <= time(nil) + 1 })
    }

    func testOneAtATime() throws {
        let file = "\(try scratch())/build/lock"
        var said = ""
        let first = try Lock(file, for: "build") { said += $0 }
        XCTAssertEqual(try String(contentsOfFile: file, encoding: .utf8), "\(getpid())\n")
        // A second waits, says so once, and has it when the first lets go.
        let has = expectation(description: "it has it")
        Thread.detachNewThread { let second = try? Lock(file, for: "build") { said += $0; first.letGo() }; second?.letGo(); has.fulfill() }
        wait(for: [has], timeout: 20)
        XCTAssertEqual(said, "Waiting for another build in this checkout\n")
        // One who started the waiter would be waited for for ever, and the waiter wipes no one's number.
        let held = try Lock(file, for: "build") { _ in }, other = open(file, O_RDWR)
        defer { close(other) }
        refuses("couldn't lock \(file) for a build: one that started it holds that until it ends (process \(getpid())), so this would wait for ever") {
            try Lock.take(other, file, "build", holder: 7, above: processes([getpid(): 0])) { _ in XCTFail("it waits") }
        }
        XCTAssertEqual(try String(contentsOfFile: file, encoding: .utf8), "\(getpid())\n")
        // Another lock is taken inside it, and one further up than the waiter's own parent is found as well.
        let inside = open("\((file as NSString).deletingLastPathComponent)/another", O_RDWR | O_CREAT, 0o644)
        defer { close(inside) }
        XCTAssertNoThrow(try Lock.take(inside, "another", "build", holder: 7, above: processes([getpid(): 0])) { _ in XCTFail("it waits") })
        refuses("(process \(getpid()))") { try Lock.take(other, file, "build", holder: 7, above: processes([8: 0, 9: 0, getpid(): 0])) { _ in } }
        held.letGo()
        refuses("couldn't lock /nowhere/lock") { try Lock("/nowhere/lock", for: "build") { _ in } }
    }

    /// The moment another has taken it and has still to write its number, the file naming one who started
    /// this waiter: it waits, for whoever writes holds the folder.
    func testOneThatHasYetToWriteItsNumber() throws {
        let folder = try scratch(), file = try write("\(folder)/lock", "41"), others = open(file, O_RDWR), door = open(folder, O_RDONLY), mine = open(file, O_RDWR)
        defer { [others, door, mine].forEach { close($0) } }
        XCTAssertEqual([flock(door, LOCK_EX), flock(others, LOCK_EX)], [0, 0])
        let has = expectation(description: "it has it")
        var said = "", failed: Error?
        Thread.detachNewThread {
            do { try Lock.take(mine, file, "build", holder: 7, above: { [41: 0] }) { said += $0; flock(others, LOCK_UN) } } catch { failed = error }
            has.fulfill()
        }
        usleep(300_000)
        XCTAssertEqual(said, "")
        _ = ftruncate(others, 0)
        _ = pwrite(others, "99\n", 3, 0)
        flock(door, LOCK_UN)
        wait(for: [has], timeout: 20)
        XCTAssertNil(failed)
        XCTAssertEqual(said, "Waiting for another build in this checkout\n")
        XCTAssertEqual(try String(contentsOfFile: file, encoding: .utf8), "7\n")
    }

    /// Held by what was started with it, for as long as that runs, though its holder lets go.
    func testWhatIsStartedWithIt() throws {
        let file = "\(try scratch())/lock", first = try Lock(file, for: "build") { _ in }, began = DispatchSemaphore(value: 0), descriptor = first.descriptor
        Thread.detachNewThread { _ = Programs.run("/bin/sleep", ["1"], holding: [descriptor]) { _ in began.signal() } }
        began.wait()
        first.letGo()
        var said = ""
        try Lock(file, for: "build") { said += $0 }.letGo()
        XCTAssertEqual(said, "Waiting for another build in this checkout\n")
    }

    func testWhoseBuild() throws {
        let app = "\(try scratch())/build/An App.app"
        XCTAssertNil(BuildRecord.run(app))
        try BuildRecord.write(app, run: nil)
        XCTAssertEqual(BuildRecord.run(app), "")
        try BuildRecord.write(app, run: "12-34")
        XCTAssertEqual(BuildRecord.run(app), "12-34")
        XCTAssertTrue(BuildRecord.record(app).hasSuffix("/build/.An App.app.made"))
        XCTAssertEqual(BuildRecord.record("a"), "./.a.made")
        refuses("couldn't be written") { try BuildRecord.write("/nowhere/a", run: nil) }
    }

    // MARK: - A file another app installs

    private typealias About = SourceFile.About
    private func unsafe(_ files: [String: About], _ file: String = "/base/a/it") -> SourceFile.Unsafe? {
        // A link leads to the one it names, by its whole path.
        func reached(_ path: String) -> About? { files[path].flatMap { about in about.link.map { files[$0.hasPrefix("/") ? $0 : "/base/a/\($0)"] } ?? about } }
        return SourceFile.unsafe(file, me: 501, look: { files[$0] }, reaches: reached, real: { files[$0] == nil ? nil : $0 }, name: { "user\($0)" })
    }

    func testWhoCouldChangeIt() {
        let mine = About(mode: 0o755, owner: 501), roots = About(mode: 0o755, owner: 0)
        let sound = ["/": roots, "/base": roots, "/base/a": mine, "/base/a/it": About(mode: 0o644, owner: 501)]
        func with(_ path: String, _ mode: mode_t, _ owner: uid_t, _ link: String? = nil) -> [String: About] { sound.merging([path: About(mode: mode, owner: owner, link: link)]) { $1 } }
        XCTAssertNil(unsafe(sound))
        XCTAssertNil(unsafe([:]), "one that isn't there is no one's to change")
        XCTAssertEqual(unsafe(with("/base/a/it", 0o664, 501)), .writable)
        XCTAssertEqual(unsafe(with("/base/a/it", 0o646, 501)), .writable)
        XCTAssertEqual(unsafe(with("/base/a/it", 0o644, 502)), .owner("user502"))
        XCTAssertEqual(unsafe(with("/base/a/it", 0o644, 0)), .owner("user0"))
        XCTAssertEqual(unsafe(with("/base/a", 0o775, 501)), .folder("/base/a"))
        XCTAssertEqual(unsafe(with("/base", 0o757, 0)), .folder("/base"))
        XCTAssertNil(unsafe(with("/base", 0o1777, 0)), "as /tmp is")
        XCTAssertEqual(unsafe(with("/base", 0o1777, 501)), .folder("/base"))
        XCTAssertEqual(unsafe(with("/base", 0o755, 502)), .folderOwner("/base", "user502"))
        // By a link, what it leads to and all above that.
        var linked = with("/base/a/it", 0o120755, 501, "/opt/it").merging(["/opt": mine, "/opt/it": About(mode: 0o644, owner: 501)]) { $1 }
        XCTAssertNil(unsafe(linked))
        linked["/opt"] = About(mode: 0o777, owner: 501)
        XCTAssertEqual(unsafe(linked), .folder("/opt"))
        linked["/opt/it"] = About(mode: 0o666, owner: 501)
        XCTAssertEqual(unsafe(linked), .writable)
    }

    /// Each folder on the way to a file is looked at, as the one it is in is.
    func testEachFolderOnTheWay() throws {
        let folder = try scratch()
        try write("\(folder)/safe/apps/it", "x")
        for name in ["open", "mine"] { try FileManager.default.createDirectory(atPath: "\(folder)/\(name)", withIntermediateDirectories: true) }
        chmod("\(folder)/safe/apps/it", 0o644)
        symlink("../safe", "\(folder)/open/way")
        symlink("../open/way/apps", "\(folder)/mine/apps")
        for path in ["open/way/apps/it", "mine/apps/it"] { XCTAssertNil(SourceFile.unsafe("\(folder)/\(path)"), path) }
        chmod("\(folder)/open", 0o777)
        for path in ["open/way/apps/it", "mine/apps/it"] { XCTAssertEqual(SourceFile.unsafe("\(folder)/\(path)"), .folder("\(folder)/open"), path) }
        XCTAssertNil(SourceFile.unsafe("\(folder)/safe/apps/it"))
        // One that leads to itself has nothing to load at its end.
        symlink("round", "\(folder)/safe/round")
        XCTAssertNil(SourceFile.unsafe("\(folder)/safe/round/it"))
        // Root's own file is no one's to hand this account.
        XCTAssertEqual(SourceFile.unsafe("/private/etc/hosts"), .owner("root"))
    }

    func testARealOne() throws {
        let folder = try scratch(), file = try write("\(folder)/apps/it", "x")
        chmod(file, 0o644)
        XCTAssertNil(SourceFile.unsafe(file))
        symlink("apps/it", "\(folder)/link")
        XCTAssertNil(SourceFile.unsafe("\(folder)/link"))
        chmod("\(folder)/apps", 0o777)
        XCTAssertEqual(SourceFile.unsafe("\(folder)/link"), .folder("\(folder)/apps"))
        chmod(file, 0o666)
        XCTAssertEqual(SourceFile.unsafe("\(folder)/link"), .writable)
        XCTAssertEqual(SourceFile.first(":\(folder):\(folder)/none:\(folder)/link:\(file)"), "\(folder)/link")
        XCTAssertNil(SourceFile.first("\(folder)"))
        XCTAssertNil(SourceFile.first(""))

        symlink(folder, "\(folder)/base")
        XCTAssertEqual(SourceFile.shown(file, home: folder), "~/apps/it")
        XCTAssertEqual(SourceFile.shown(file, home: "\(folder)/base"), "~/apps/it")
        XCTAssertEqual(SourceFile.shown(folder, home: folder), "~")
        for home in [nil, "", "/", "\(folder)/ap"] { XCTAssertEqual(SourceFile.shown(file, home: home), file) }
        let program = try write("\(folder)/.lo" + "cal/bin/comes-with-it", "#!/bin/sh")
        XCTAssertNil(SourceFile.path(having: "comes-with-it", path: "/bin", home: folder))
        chmod(program, 0o755)
        XCTAssertEqual(SourceFile.path(having: "comes-with-it", path: "/bin", home: folder), "/bin:\((program as NSString).deletingLastPathComponent)")
        XCTAssertEqual(SourceFile.path(having: "ls", path: "/bin", home: folder), "/bin")
    }

    func testWhyItWasntLoaded() {
        let says = { SourceFile.says($0, "Signing", "key source", "/base/a/it", home: "/base/a", me: "me") }
        XCTAssertEqual(says(.writable), "Signing: the key source at ~/it can be changed by users other than its owner, so it wasn't loaded; to load it, run: chmod go-w ~/it")
        XCTAssertEqual(says(.owner("you")), "Signing: the key source at ~/it belongs to you, not me, so it wasn't loaded; install it again as me")
        XCTAssertEqual(says(.folder("/opt")), "Signing: the key source at ~/it is in /opt, which users other than its owner can change, so it wasn't loaded; to load it, run: chmod go-w /opt")
        XCTAssertEqual(says(.folderOwner("/opt", "you")), "Signing: the key source at ~/it is in /opt, which belongs to you, not me, so it wasn't loaded; install it again in a folder of me's own")
    }
}
