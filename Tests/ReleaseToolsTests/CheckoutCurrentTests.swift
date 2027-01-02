import XCTest
@testable import ReleaseTools

/// Old code refused before it is built: what is decided of each answer git may give, then the real git, with
/// origin a repository on disk, for what only it can say.
final class CheckoutCurrentTests: KitTestCase {
    private let old = ", so this would build old code; nothing was built. Run this, then try again:\n    git -C /a\\ b "
    private let offline = "couldn't ask origin for main (offline, or not signed in?)"

    private func judged(_ branch: String?, apart: String? = "0\t0", _ fetched: CheckoutCurrent.Fetched = .fetched, origin: Bool = true, release: String = "main") -> (goesOn: Bool, said: [String], asked: Int) {
        var asked = 0
        let current = CheckoutCurrent(root: "/a b", release: release, git: { words in
            switch words[0] {
            case "symbolic-ref": branch.map { $0.isEmpty ? Answer(status: 1) : Answer(out: Bytes("refs/heads/\($0)\n".utf8)) }
            case "config": Answer(status: origin ? 0 : 1)
            default: apart.map { Answer(out: Bytes("\($0)\n".utf8)) } ?? Answer(status: 128)
            }
        }, fetch: { XCTAssertEqual($0, branch); asked += 1; return fetched }).judge()
        return (current.goesOn, current.said, asked)
    }

    func testWhatIsRefused() {
        XCTAssertTrue(judged("main", apart: "0\t2") == (false, ["this checkout is 2 commits behind origin's main\(old)pull --ff-only origin main"], 1))
        XCTAssertTrue(judged("development", apart: "1\t1") == (false, ["this checkout is 1 commit behind origin's development, with 1 commit of its own\(old)pull --rebase --autostash origin development"], 1))
        XCTAssertTrue(judged("trunk", apart: "0\t1", release: "trunk") == (false, ["this checkout is 1 commit behind origin's trunk\(old)pull --ff-only origin trunk"], 1))
        XCTAssertTrue(judged("main", apart: "0\t1", .failed) == (false, ["\(offline); going by the last fetch.", "this checkout is 1 commit behind origin's main\(old)pull --ff-only origin main"], 1))
        XCTAssertTrue(judged(nil) == (false, ["couldn't read which branch this checkout is on; nothing was built. Try again."], 0))
        for lost in ["", "x\ty", "1", nil] { XCTAssertTrue(judged("main", apart: lost) == (false, ["couldn't compare this checkout with origin's main; nothing was built. Try again."], 1)) }
    }

    func testWhatGoesOn() {
        for apart in ["0\t0", "3\t0"] { XCTAssertTrue(judged("main", apart: apart) == (true, [], 1)) }
        // Another branch, and none, are never asked about.
        for (branch, release) in [("kr/x", "main"), ("", "main"), ("main", "trunk")] { XCTAssertTrue(judged(branch, apart: "0\t9", release: release) == (true, [], 0)) }
        XCTAssertTrue(judged("main", apart: nil, .gone) == (true, [], 1))
        XCTAssertTrue(judged("main", apart: nil, .failed, origin: false) == (true, [], 1))
        XCTAssertTrue(judged("main", .failed) == (true, ["\(offline); going by the last fetch."], 1))
        XCTAssertTrue(judged("main", apart: nil, .failed) == (true, ["\(offline), and it was never fetched here, so nothing says whether this checkout is behind; going on."], 1))
    }

    func testWhoIsAsked() {
        let home = Home.account(.made())!
        XCTAssertFalse(CheckoutCurrent.isTest(.package, .made()))
        XCTAssertFalse(CheckoutCurrent.isTest(.package, .made(["RK_SANDBOX": ""])))
        XCTAssertTrue(CheckoutCurrent.isTest(.package, .made(["RK_SANDBOX": "1", "HOME": home])))
        // make marks all it runs a test, a real push too.
        XCTAssertFalse(CheckoutCurrent.isTest(.push, .made(["RK_SANDBOX": "1", "HOME": home])))
        XCTAssertTrue(CheckoutCurrent.isTest(.push, .made(["RK_SANDBOX": "1", "HOME": folder])))
        for (path, word) in [("/a/b-c_1.2", "/a/b-c_1.2"), ("/a 'b'", "/a\\ \\'b\\'"), ("/a\nb'", "$'/a\\nb\\''"), ("/é", "/é")] { XCTAssertEqual(CheckoutCurrent.quoted(path), word) }
    }

    /// Behind, with a commit of its own and an edit: the command it names mends it, and only origin's branch
    /// here moves.
    func testTheRealGit() throws {
        let origin = try Repo("\(folder)/origin", home: "\(folder)/home")
        try origin.put("a", "one")
        try origin.git("add", "-A")
        try origin.git("commit", "-qm", "chore: one")
        try origin.git("clone", "-q", "file://\(origin.root)", "\(folder)/app 1")
        let app = try Repo("\(folder)/app 1", home: "\(folder)/home")
        try origin.put("a", "two")
        try origin.git("commit", "-qam", "chore: two")
        try origin.git("tag", "v1.0.0")
        try app.put("b", "own")
        try app.git("add", "-A")
        try app.git("commit", "-qm", "chore: own")
        try app.put("b", "edited")
        var environment = app.environment
        environment["GIT_ALLOW_PROTOCOL"] = "file"
        func judge() -> (goesOn: Bool, said: [String]) {
            CheckoutCurrent(root: app.root, git: { World.starting(environment)(["git", "-C", app.root] + $0, nil) }, fetch: { CheckoutCurrent.fetch(app.root, $0, environment) }).judge()
        }
        let refused = judge(), command = try XCTUnwrap(refused.said.first?.components(separatedBy: "\n").last)
        XCTAssertTrue(!refused.goesOn && command == "    git -C \(CheckoutCurrent.quoted(app.root)) pull --rebase --autostash origin main", command)
        XCTAssertEqual(try app.git("tag"), "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: "\(app.root)/.git/FETCH_HEAD"))
        XCTAssertEqual(Programs.run("/bin/bash", ["-c", command], environment: environment)?.status, 0)
        XCTAssertEqual(try app.git("log", "--format=%s"), "chore: own\nchore: two\nchore: one")
        XCTAssertEqual(try String(contentsOfFile: "\(app.root)/b", encoding: .utf8), "edited\n")
        XCTAssertTrue(judge() == (true, []))
        XCTAssertEqual(CheckoutCurrent.fetch(app.root, "elsewhere", environment), .gone)
        try app.git("remote", "set-url", "origin", "\(folder)/not-there")
        XCTAssertEqual(CheckoutCurrent.fetch(app.root, "main", environment), .failed)
    }

    /// A fetch that hangs is ended with all it started, and one that leaves a connection open isn't waited for.
    func testAFetchThatHangs() throws {
        let git = try write("\(folder)/tools/git", "#!/bin/bash", "sleep 60 & echo $! >>\"$R/pids\"; echo $$ >>\"$R/pids\"; echo \"$GIT_TERMINAL_PROMPT\" >\"$R/prompt\"", "[ -n \"$LEAVES\" ] || { trap 'echo ended >\"$R/term\"; exit 1' TERM; wait; }")
        chmod(git, 0o755)
        var environment = try environment(["PATH": "\(folder)/tools:/usr/bin:/bin"])
        // Time enough for a program never run before to start and note itself, beside every other job.
        XCTAssertEqual(CheckoutCurrent.fetch(folder, "main", environment, limit: 3), .failed)
        XCTAssertTrue(read("prompt") == "0\n" && read("term") == "ended\n")
        noneAlive(2)
        environment["LEAVES"] = "1"
        XCTAssertEqual(CheckoutCurrent.fetch(folder, "main", environment), .fetched)
    }
}
