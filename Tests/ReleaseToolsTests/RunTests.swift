import XCTest
@testable import ReleaseTools

/// What only a real run shows: the start-up script building the program once and then only starting it,
/// the shell that reads an app's halves, one app's assembled copy, and git running each hook and heeding
/// it. Everything else is decided in one process, by the other classes here.
///
/// The kit here is a copy, so that its sources can be changed, and the programs are kept in a folder of
/// the run's own. The first to ask for the program builds it, so this class takes that long.
final class RunTests: ToolsTestCase {
    private static let phase = Made.phase
    private static var shared: (folder: String, kit: String, store: String)?
    /// How each of the first two starts ended, both at once and with no program yet.
    private static var first: [Answer?] = [nil, nil]
    private var repo: Repo!

    private static let bash = Programs.find("bash", path: Repo.path)!

    private static func make() throws -> (folder: String, kit: String, store: String) {
        if let shared { return shared }
        var template = Array("\(NSTemporaryDirectory())/releasekit-runs.XXXXXX".utf8CString)
        let folder = String(cString: realpath(mkdtemp(&template), nil))
        let made = (folder, "\(folder)/kit", "\(folder)/programs")
        shared = made
        for name in ["Package.swift", "Sources", "scripts", "bin", ".githooks", "releasekit.conf"] {
            try FileManager.default.createDirectory(atPath: made.1, withIntermediateDirectories: true)
            try FileManager.default.copyItem(atPath: "\(root)/\(name)", toPath: "\(made.1)/\(name)")
        }
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: 2) { index in
            let ended = Programs.run(bash, starting + [made.1], environment: ["PATH": Repo.path, "RK_SANDBOX": "1", "RK_PROGRAM_STORE": made.2, "HOME": folder, "TMPDIR": folder])
            lock.withLock { first[index] = ended }
        }
        return made
    }
    /// A shell that does no more than find the program, and say where it is.
    private static let starting = ["-c", ". \"$1/scripts/program.sh\"; rk_program '' \"$1\" && echo \"$rk_program_at\"", "_"]
    override class func tearDown() {
        if let shared { try? FileManager.default.removeItem(atPath: shared.folder) }
        shared = nil
        super.tearDown()
    }

    private var kit: String { Self.shared!.kit }
    private var store: String { Self.shared!.store }

    /// An app that takes that kit, its half of the check README.md's own example, with the hooks on.
    override func setUpWithError() throws {
        let made = try Self.make()
        repo = try startingRepo { app in
            repo = app
            try write("\(repo.root)/releasekit.conf", "installer=own")
            try write("\(repo.root)/scripts/check-disclosure.app.sh", try Self.readme(from: "# scripts/check-disclosure.app.sh"))
            try write("\(repo.environment["HOME"]!)/.config/example-tool/private-words.txt", "zebrafish")
            try FileManager.default.createDirectory(atPath: "\(repo.root)/vendor/ReleaseKit", withIntermediateDirectories: true)
            for name in try FileManager.default.contentsOfDirectory(atPath: made.kit) where !name.hasPrefix(".") && name != "releasekit.conf" {
                try FileManager.default.createSymbolicLink(atPath: "\(repo.root)/vendor/ReleaseKit/\(name)", withDestinationPath: "\(made.kit)/\(name)")
            }
            try write("\(repo.root)/vendor/ReleaseKit/VERSION", "v0.0.0")
            try write("\(repo.root)/vendor/ReleaseKit/SHA256SUMS", bytes: [])
            try write("\(repo.root)/.gitignore", "/vendor/")
            for mode in ["hooks", "assemble"] { XCTAssertEqual(try run([Self.bash, "\(made.kit)/scripts/vendor-check.sh", mode, repo.root], ["RK_SANDBOX": "1", "RK_PROGRAM_STORE": made.store]).status, 0) }
            try repo.git("config", "core.hooksPath", ".githooks")
            try repo.git("switch", "-q", "-c", "development")
        }
        repo.environment.merge(["RK_SANDBOX": "1", "RK_PROGRAM_STORE": made.store]) { $1 }
    }

    /// The lines of README.md from the one that starts so to the end of its block.
    private static func readme(from first: String) throws -> String {
        let lines = try String(contentsOfFile: "\(root)/README.md", encoding: .utf8).components(separatedBy: "\n")
        return lines[try XCTUnwrap(lines.firstIndex { $0.hasPrefix(first) })...].prefix { $0 != "```" }.joined(separator: "\n")
    }

    private func run(_ words: [String], in folder: String? = nil, _ more: [String: String] = [:], input: String? = nil) throws -> Outcome {
        let answer = try XCTUnwrap(Programs.run(words[0], Array(words.dropFirst()), environment: repo.environment.merging(more) { $1 }, in: folder ?? repo.root,
                                                input: input.map { .bytes(Bytes($0.utf8)) } ?? .nothing))
        everythingSaid += RawText.decode(answer.out + answer.said)
        return Outcome(status: answer.status, out: RawText.decode(answer.out), err: RawText.decode(answer.said))
    }
    private var everythingSaid = ""
    private func check(_ words: String..., more: [String: String] = [:]) throws -> Outcome { try run([Self.bash, "\(repo.root)/scripts/check-disclosure.sh"] + words, more) }
    private func hook(_ words: String..., more: [String: String] = [:]) throws -> Outcome { try run([Self.bash, "\(kit)/scripts/git-hook"] + words, more) }
    private func programs() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: store).filter { $0.count == 64 }.sorted() }
    private let building = "ReleaseKit: building its program, once for these sources…\n"

    // MARK: - Starting the program

    func testAStartBuildsItOnceAndThenOnlyStartsIt() throws {
        // Two at once, with no program yet: one builds it, and the other waits for that.
        let program = "\(store)/\(try programs()[0])/releasekit\n", message = try write("\(repo.root)/message", "fix: a")
        XCTAssertEqual(Self.first.map { RawText.decode($0?.out ?? []) }, [program, program])
        XCTAssertEqual(Set(Self.first.map { RawText.decode($0?.said ?? []) }), [building, ""])
        XCTAssertEqual(try programs().count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store).filter { $0.hasPrefix("building") }, [])
        XCTAssertEqual(try check("--message", message), Outcome(status: 0, out: "private details: looked at the commit's message\n  word on the private list: 1 on ~/.config/example-tool/private-words.txt\nclean\n"))

        // Nothing is started to find it again: with a PATH of nothing, the shell still does.
        XCTAssertEqual(try run([Self.bash] + Self.starting + [kit], ["PATH": "/nowhere"]), Outcome(status: 0, out: program))

        // A newer source that says the same is the same program, and its checksum is asked once.
        let source = "\(kit)/Sources/ReleaseTools/Refusal.swift", was = try Files.read(source)
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: source)
        XCTAssertEqual(try hook("commit-msg", message).err, try hook("commit-msg", message).err)
        XCTAssertEqual(try programs().count, 1)

        // One that can't be built refuses, each way it is started, and lets nothing by.
        try write(source, bytes: was + Bytes("// another\n".utf8))
        let tools = try scratch()
        try write("\(tools)/swift", "#!/bin/bash", "echo \"error: $*\"", "env", "exit 1")
        chmod("\(tools)/swift", 0o755)
        let broken = ["PATH": "\(tools):\(Repo.path)", "A_TOKEN": "secret"]
        let refused = try hook("commit-msg", message, more: broken)
        XCTAssertEqual(refused.status, 2)
        XCTAssertTrue(refused.err.contains("error: build -c release --product releasekit ") && refused.err.hasSuffix(
            "ReleaseKit: swift couldn't build its program, so nothing was checked\ncommit-msg: refused; ReleaseKit's program couldn't be started\n"), refused.err)
        // SwiftPM keeps what it is given, so it is given no more than a build needs.
        XCTAssertFalse(refused.err.contains("A_TOKEN"))
        let before = try repo.git("rev-list", "--all", "--count")
        try repo.put("a", "fine")
        try repo.git("add", "a")
        XCTAssertNotEqual(try repo.tried(["commit", "-qm", "fix: a"], broken).status, 0)
        XCTAssertEqual(try repo.git("rev-list", "--all", "--count"), before)
        // An app's own copy names the program it was assembled with, and goes on.
        XCTAssertEqual(try check("--message", message).status, 0)
        try write(source, bytes: was)
        let again = try hook("commit-msg", message)
        XCTAssertEqual(again.status, 0)
        XCTAssertFalse(again.err.contains(building))
        XCTAssertEqual(try programs().count, 1)
    }

    // MARK: - One app's assembled copy

    func testAnAssembledCopy() throws {
        let whole = "\(repo.root)/scripts/check-disclosure.sh", half = "\(repo.root)/scripts/check-disclosure.app.sh"
        XCTAssertEqual(try run([Self.bash, "\(kit)/scripts/vendor-check.sh", "disclosure", repo.root]), Outcome(status: 0))
        let lint = try run([try XCTUnwrap(Programs.find("shellcheck", path: Repo.path)), "--norc", whole])
        XCTAssertEqual(lint.status, 0, lint.out)
        let tree = try check()
        XCTAssertTrue(tree.status == 0 && tree.out.hasSuffix("\nclean\n"), tree.out + tree.err)

        // As a lone copy, in no repository and with nothing beside it.
        let alone = try scratch()
        try FileManager.default.copyItem(atPath: whole, toPath: "\(alone)/script")
        try write("\(alone)/text", "a zebrafish", "\(Made.home)/pat")
        for bash in [Self.bash, "/bin/bash"] {
            let found = try run([bash, "\(alone)/script", "--file", "\(alone)/text"], in: alone, ["CDPATH": repo.root])
            XCTAssertEqual(found.status, 1)
            XCTAssertEqual(Set(Said.read(found.out)), [Said("home folder", "\(alone)/text:2"), Said("word on the private list (line 1 of the list)", "\(alone)/text:1")])
            XCTAssertTrue(found.out.contains("An example uses a placeholder"), found.out)
        }
        // One whose program isn't built here, with no sources of its own by it, refuses and says what to do.
        let other = try run([Self.bash, "\(alone)/script", "--file", "\(alone)/text"], in: alone, ["RK_PROGRAM_STORE": alone])
        XCTAssertEqual(other.status, 2)
        XCTAssertTrue(other.err.contains("isn't built here for this copy") && other.err.hasSuffix("its program couldn't be started, so nothing is proved clean\n"), other.err)
        // Nor does it build what another folder has by that name.
        try write("\(alone)/vendor/ReleaseKit/scripts/program-build", "echo built by another")
        XCTAssertFalse(try run([Self.bash, "\(alone)/script"], in: alone, ["RK_PROGRAM_STORE": alone]).err.contains("built by another"))
        // The store is the account's own by its name, and that setting counts for the kit's tests alone.
        let found = try run([Self.bash, "-c", ". \"$1/scripts/program.sh\"; rk_program_find_store && echo \"$rk_program_store\"", "_", kit], ["RK_SANDBOX": "", "USER": "nobody"])
        XCTAssertEqual(found, Outcome(status: 0, out: "\(try XCTUnwrap(NSHomeDirectoryForUser(NSUserName())))/Library/Caches/ReleaseKit/programs\n"))

        // bin/check holds it to its half, and says what to edit.
        let differs = "vendor-check: scripts/check-disclosure.sh differs from its assembly of check-disclosure.app.sh and disclosure-core.sh: edit check-disclosure.app.sh, then run vendor/ReleaseKit/bin/assemble\n"
        func checked() throws -> String { try run([Self.bash, "\(kit)/scripts/vendor-check.sh", "check", repo.root]).err }
        // The same comparison by itself, as a release asks for it.
        func isAssembled() throws -> Bool { try run([Self.bash, "\(kit)/scripts/vendor-check.sh", "disclosure", repo.root]).status == 0 }
        let was = try Files.read(whole)
        try write(whole, bytes: was + Bytes("# edited\n".utf8))
        XCTAssertTrue(try checked().contains(differs))
        unlink(whole)
        XCTAssertFalse(try isAssembled())
        try write(half, bytes: try Files.read(half) + Bytes("# a new line\n".utf8))
        XCTAssertEqual(try run([Self.bash, "\(kit)/scripts/vendor-check.sh", "assemble", repo.root]).out, "vendor-check: wrote scripts/check-disclosure.sh\n")
        XCTAssertTrue(try isAssembled())
        XCTAssertTrue(RawText.decode(try Files.read(whole)).contains("\n# a new line\n"))
        try write(half, bytes: try Files.read(half) + Bytes("# one more\n".utf8))
        XCTAssertFalse(try isAssembled())
        // With no half, that file is the app's own.
        unlink(half)
        XCTAssertFalse(try checked().contains(differs))
    }

    func testAHalfTheCheckCantTake() throws {
        let path = try write("\(repo.root)/text", "fine"), script = "\(repo.root)/scripts/tries"
        func tried(_ half: String, _ words: String...) throws -> Outcome {
            let core = try Files.read("\(kit)/scripts/disclosure-core.sh"), start = try Files.read("\(kit)/scripts/program.sh")
            try write(script, bytes: Bytes("rkd_assembled_key=\(try programs()[0])\n\(half)\n".utf8) + start + core)
            return try run(["/bin/bash", script] + words)
        }
        XCTAssertEqual(try tried("rk_disclosure_kinds() { rk_disclosure_kind odd '' 'o[d]dity'; }", "--file", path).status, 0)
        // One that fails partway, in macOS's own bash too, whose trap would end it at 0.
        for half in ["echo \"$never_set\"", "false", "rk_disclosure_kind odd '' $'a\\037b'", "exit 0"] {
            refuses(try tried("rk_disclosure_kinds() { rk_disclosure_homes home; \(half); }", "--file", path), "it ended partway, so nothing is proved clean")
        }
        refuses(try tried("rk_disclosure_kinds() { :; }", "--file", path), "the app's half names no kind and no list")
        refuses(try tried("", "--file", path), "the app's half names no kind and no list")
        refuses(try tried("rk_disclosure_kinds() { rk_disclosure_kind odd '' fine; }; rk_disclosure_advice() { false; }", "--file", path), "rk_disclosure_advice failed")
        refuses(try tried("rk_disclosure_kinds() { rk_disclosure_homes home; }", "--nope"), "usage: check-disclosure.sh")
        // What the shell that reads it is told to do for the hooks never passes for clean.
        XCTAssertEqual(try run(["/bin/bash", script, "--file", path], ["rkd_half_alone": "1"]).status, 3)
    }

    func testTheLandingLinesOfTheReadme() throws {
        let landing = try write("\(repo.root)/../landing", try Self.readme(from: "# its landing script"))
        try repo.put("fine", "fine")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "--no-verify", "-m", "chore: start")
        try write("\(repo.root)/.git/refs/remotes/origin/main", try repo.git("rev-parse", "HEAD"))
        XCTAssertEqual(try run([Self.bash, landing]), Outcome(status: 0))
        // A commit landed before and never pushed is read too, by the app's own list, whatever the shell names.
        try repo.put("landed", "a zebrafish")
        try repo.git("add", "landed")
        try repo.git("commit", "-q", "--no-verify", "-m", "landed, never pushed")
        try repo.git("commit", "-q", "--no-verify", "--allow-empty", "-m", "being landed")
        let stopped = try run([Self.bash, landing], ["EXAMPLE_TOOL_PRIVATE_LIST": "\(repo.root)/fine"])
        XCTAssertEqual(stopped.status, 1)
        XCTAssertTrue(stopped.out.contains("looked at 2 commits") && stopped.out.contains(" landed:1\n"), stopped.out)
    }

    // MARK: - git itself

    func testGitRunsEachHookAndHeedsIt() throws {
        let phase = Self.phase
        // A commit: clean, then each thing a hook refuses, which leaves HEAD where it was.
        try repo.put("a file", "fine")
        try repo.git("add", "-A")
        let made = try repo.tried(["commit", "-qm", "fix: start"])
        XCTAssertEqual(made.status, 0, made.err)
        let first = try repo.git("rev-parse", "HEAD")
        func refused(_ words: String..., says: String..., line: UInt = #line) throws {
            let outcome = try repo.tried(["commit", "-q"] + words)
            XCTAssertNotEqual(outcome.status, 0, line: line)
            for say in says { XCTAssertTrue(outcome.err.contains(say), outcome.err, line: line) }
            XCTAssertFalse(outcome.err.contains("zebrafish"), line: line)
            XCTAssertEqual(try repo.git("rev-parse", "HEAD"), first, line: line)
        }
        try repo.put("b.sh", "echo zebrafish")
        try repo.git("add", "b.sh")
        try refused("-m", "fix: b", says: "\n    b.sh:1\n", "pre-commit: refused by the disclosure audit\n")
        try repo.put("b.sh", "# \(phase) 2")
        try refused("-am", "fix: b", says: "b.sh:1: \"\(phase) 2\"", "pre-commit: refused; change the lines above and commit again\n")
        try repo.put("b.sh", "fine")
        try refused("-am", "fix: for zebrafish", says: "\n    the message:1\n", "commit-msg: refused by the disclosure audit\n")
        try refused("-am", "Fixed stuff", says: "commit-msg: refused; reword the message (it's kept in .git/COMMIT_EDITMSG) and commit again\n")
        // From a folder below, and a hook's file run as a program there.
        try repo.put("below/c", "# \(phase) 2")
        try repo.git("add", "-A")
        let below = try run(["../.githooks/pre-commit"], in: "\(repo.root)/below")
        XCTAssertTrue(below.status == 1 && below.err.contains("below/c:1: ") && below.err.hasSuffix("commit again\n"), below.err)
        try repo.git("rm", "-qrf", "below")
        try repo.git("commit", "-qm", "fix: b")
        try repo.git("switch", "-q", "-c", "main")
        XCTAssertTrue(try repo.tried(["commit", "-q", "--allow-empty", "-m", "fix: x"]).err.contains("pre-commit: refused; never commit on main"))
        try repo.git("switch", "-q", "development")

        // A merge, and the advice as it is printed: abort, rebase, then fast-forward.
        try repo.git("branch", "-f", "main", first)
        try repo.git("switch", "-q", "-c", "side", first)
        try repo.put("c", "side")
        try repo.git("add", "c")
        try repo.git("commit", "-qm", "fix: side")
        let merge = try repo.tried(["merge", "--no-ff", "--no-edit", "development"])
        XCTAssertTrue(merge.status != 0 && merge.err.contains("pre-merge-commit: refused; history stays linear"), merge.err)
        try repo.git("merge", "--abort")
        try repo.git("rebase", "-q", "development")
        try repo.git("switch", "-q", "main")
        try repo.git("merge", "-q", "--ff-only", "side")
        XCTAssertEqual(try repo.git("rev-list", "--merges", "--count", "HEAD"), "0")

        // A push: every commit in it, and each name; nothing pushed when one is refused.
        let origin = "\(repo.root).origin"
        _ = try repo.tried(["init", "-q", "--bare", origin])
        try repo.git("remote", "add", "origin", origin)
        let pushed = try repo.tried(["push", "-q", "origin", "main"])
        XCTAssertTrue(pushed.status == 0 && pushed.err.contains("private details: looked at 3 commits, 3 messages, "), pushed.err)
        try repo.put("d", "a zebrafish")
        try repo.git("add", "d")
        try repo.git("commit", "-q", "--no-verify", "-m", "in")
        try repo.git("rm", "-q", "d")
        try repo.git("commit", "-q", "--no-verify", "-m", "out")
        for ref in ["main", "side:refs/heads/zebrafish"] {
            let stopped = try repo.tried(["push", "-q", "origin", ref])
            XCTAssertTrue(stopped.status != 0 && stopped.err.contains("pre-push: refused by the disclosure audit\n"), stopped.err)
            XCTAssertTrue(stopped.err.contains(ref == "main" ? " d:1\n" : "    ref 1: its name\n"), stopped.err)
        }
        XCTAssertEqual(try repo.tried(["for-each-ref", "--format=%(refname) %(objectname)"], in: origin).out, "refs/heads/main \(try repo.git("rev-parse", "side"))\n")

        // A range, as a landing asks for one, by the vendored path from a folder inside.
        try repo.put("in/a", "fine")
        let range = try run(["../vendor/ReleaseKit/scripts/git-hook", "range", "side"], in: "\(repo.root)/in")
        XCTAssertEqual(range.status, 1)
        XCTAssertTrue(range.err.contains("range: refused; commit \(try repo.git("rev-parse", "--short", "HEAD")) breaks the message rules above\n"), range.err)
        XCTAssertEqual(try hook("range", "main", "side"), Outcome(status: 0))
        XCTAssertFalse(everythingSaid.contains("zebrafish"))
    }

    /// A linked worktree, committed in by naming files: git checks an index of that commit's own there, and
    /// takes it away once the commit is refused.
    func testFilesCommittedByNamingThemInAWorktree() throws {
        try repo.put("zebrafish", "a")
        try repo.put("quiet", "fine")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "--no-verify", "-m", "chore: start")
        let aside = "\(repo.root).aside"
        try repo.git("worktree", "add", "-q", aside, "-b", "other")
        symlink("\(repo.root)/vendor", "\(aside)/vendor")
        for (name, text) in ["zebrafish": "zebrafish", "zebrafish-new": "fine", "beside": "zebrafish", "quiet": "zebrafish"] { try write("\(aside)/\(name)", text) }
        _ = try repo.tried(["add", "beside", "zebrafish-new"], in: aside)
        let refused = try repo.tried(["commit", "-qm", "fix: one", "--", "zebrafish", "zebrafish-new"], in: aside)
        XCTAssertNotEqual(refused.status, 0)
        XCTAssertEqual(Set(Said.read(refused.err).map(\.place)), ["file 1:1", "file 2: its name"], refused.err)
        // The command it gives leads back to that file, though the index has gone.
        let lookup = try XCTUnwrap(refused.err.components(separatedBy: "\n  git ").last?.components(separatedBy: " | sed").first)
        XCTAssertEqual(try repo.tried(lookup.components(separatedBy: " "), in: aside).out.components(separatedBy: "\n")[1], "zebrafish-new")
        // Its lines are held to the rules too.
        try write("\(aside)/w.sh", "# \(Self.phase) 2")
        _ = try repo.tried(["add", "w.sh"], in: aside)
        let lines = try repo.tried(["commit", "-qm", "fix: two", "--", "w.sh"], in: aside)
        XCTAssertTrue(lines.status != 0 && lines.err.contains("w.sh:1: \"\(Self.phase) 2\""), lines.err)
    }

    /// The check an app keeps of its own in the kit's place, and none at all.
    func testWhicheverCheckIsThere() throws {
        let check = "\(repo.root)/scripts/check-disclosure.sh", lines = "refs/heads/a 1 refs/heads/a 0\n"
        func pushes() throws -> Outcome { try run([Self.bash, "\(kit)/scripts/git-hook", "pre-push", "origin"], input: lines) }
        // One that asks env for bash is run by the hook's own.
        try write(check, "#!/usr/bin/env bash", "echo \"checked by $BASH: $* $(cat)\" >&2", "exit 1")
        XCTAssertEqual(try pushes(), Outcome(status: 1, err: "checked by \(Self.bash): --push origin refs/heads/a 1 refs/heads/a 0\npre-push: refused by the disclosure audit\n"))
        try write(check, "#!/bin/dash", "# another's words, and not ReleaseKit's", "echo \"$* $(cat)\" >&2")
        XCTAssertEqual(try pushes(), Outcome(status: 0, err: "--push origin refs/heads/a 1 refs/heads/a 0\n"))
        let none = "scripts/check-disclosure.sh isn't here to run, so nothing was checked for private details\n", message = try write("\(repo.root)/message", "fix: a")
        for gone in [{ _ = chmod(check, 0o644) }, { _ = unlink(check) }] {
            gone()
            XCTAssertEqual(try pushes(), Outcome(status: 1, err: "pre-push: refused; \(none)"))
            XCTAssertEqual(try hook("pre-commit"), Outcome(status: 1, err: "pre-commit: refused; \(none)"))
            XCTAssertEqual(try hook("commit-msg", message), Outcome(status: 1, err: "commit-msg: refused; \(none)"))
        }
        // Where git's answer to where this is never came, it is no checkout with no half.
        let tools = try scratch(), git = try XCTUnwrap(Programs.find("git", path: Repo.path))
        try write("\(tools)/git", "#!/bin/bash", "[ \"$*\" != 'rev-parse --show-toplevel' ] || exit 0", "exec '\(git)' \"$@\"")
        chmod("\(tools)/git", 0o755)
        XCTAssertEqual(try run([Self.bash, "\(kit)/scripts/git-hook", "pre-commit"], in: "\(repo.root)/scripts", ["PATH": "\(tools):\(Repo.path)"]),
                       Outcome(status: 2, err: "pre-commit: refused; git couldn't say where this checkout is\n"))
    }

    /// What a half runs reads nothing of what git says is pushed, or the check would be told of less.
    func testAHalfThatReadsItsInput() throws {
        try repo.put("a", "fine")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "--no-verify", "-m", "chore: start")
        try repo.git("remote", "add", "origin", "nowhere")
        let id = try repo.git("rev-parse", "HEAD"), half = "\(repo.root)/scripts/check-disclosure.app.sh"
        try write(half, bytes: try Files.read(half) + Bytes("rk_disclosure_kinds() { cat >/dev/null; rk_disclosure_keys key; }\nrk_disclosure_advice() { cat >/dev/null; }\n".utf8))
        XCTAssertEqual(try run([Self.bash, "\(kit)/scripts/vendor-check.sh", "assemble", repo.root]).status, 0)
        try self.half("cat >/dev/null")
        for words in [["\(kit)/scripts/git-hook", "pre-push", "origin"], ["\(repo.root)/scripts/check-disclosure.sh", "--push", "origin"]] {
            let pushed = try run([Self.bash] + words, input: "refs/heads/development \(id) refs/heads/development 0\n")
            XCTAssertTrue(pushed.status == 0 && (pushed.out + pushed.err).contains("looked at 1 commits"), "\(words) \(pushed)")
        }
    }

    /// git's own commands that commit with no hook run, and those that do after a conflict, as README.md
    /// says: here each hook there is refuses, naming itself.
    func testWhatCommitsWithNoHook() throws {
        try write("\(repo.root)/../both/pre-commit", "#!/bin/bash", "echo \"${0##*/}: ran\" >&2", "exit 1")
        chmod("\(repo.root)/../both/pre-commit", 0o755)
        symlink("pre-commit", "\(repo.root)/../both/commit-msg")
        func put(_ name: String, _ text: String) throws {
            try repo.put(name, text)
            try repo.git("add", name)
            try repo.git("commit", "-q", "--no-verify", "-m", "Wrong: \(text)")
        }
        try put("a", "start")
        try repo.git("branch", "main")
        try put("bad.js", "one")
        try repo.git("format-patch", "-q", "-1", "-o", "\(repo.root)/../patches")
        try put("c.txt", "side")
        try repo.git("switch", "-q", "main")
        func tried(_ words: String..., commits: Bool, line: UInt = #line) throws {
            let before = try repo.git("rev-parse", "HEAD"), outcome = try repo.tried(["-c", "core.hooksPath=\(repo.root)/../both"] + words)
            XCTAssertEqual(try repo.git("rev-parse", "HEAD") != before, commits, outcome.err, line: line)
            XCTAssertEqual(outcome.err.contains("pre-commit: ran"), !commits, outcome.err, line: line)
        }
        try tried("cherry-pick", "development~1", commits: true)
        try tried("revert", "--no-edit", "HEAD", commits: true)
        try tried("am", "-q", "\(repo.root)/../patches/0001-Wrong-one.patch", commits: true)
        try put("c.txt", "main")
        for words in [["cherry-pick", "development"], ["revert", "--no-edit", "HEAD~1"]] {
            try put("c.txt", "later \(words[0])")
            if words[0] == "revert" { try put("bad.js", "two") }
            _ = try repo.tried(words[0] == "revert" ? ["revert", "--no-edit", "HEAD~2"] : words)
            try repo.put("c.txt", "both")
            try repo.git("add", "c.txt")
            try tried(words[0], "--continue", commits: false)
            try tried("commit", "-q", "--no-edit", commits: false)
            try repo.git(words[0], "--abort")
        }
    }

    // MARK: - The app's half of the hooks

    private func half(_ lines: String...) throws { try write("\(repo.root)/scripts/git-hook.app.sh", lines.joined(separator: "\n")) }

    func testAHalfTheHooksCantUse() throws {
        try repo.put("src/x.sh", "echo x")
        try repo.git("add", "src")
        let unloaded = "pre-commit: refused; scripts/git-hook.app.sh didn't load, as the lines above say\n"
        for (lines, says) in [
            (["RK_COMMIT_LINE_IDS=(one)"], "pre-commit: refused; RK_COMMIT_LINE_IDS takes a pattern and then its sentence, each in turn\n"),
            (["rk_commit_line() {"], unloaded), (["false"], unloaded), (["set +e", "false"], unloaded), (["set +e", "rk_commit_line() {"], unloaded),
            (["x=\"$rkt_unset_name\""], unloaded), (["RK_COMMIT_LINE_IDS=($'a\\036' b)"], "pre-commit: refused; the hook ended partway\n"),
        ] {
            try write("\(repo.root)/scripts/git-hook.app.sh", lines.joined(separator: "\n"))
            let refused = try hook("pre-commit")
            XCTAssertTrue(refused.status != 0 && refused.err.hasSuffix(says), "\(lines): \(refused.err)")
        }
        // A trap of a half's own would take the kit's place, so setting one refuses.
        let trap = "pre-commit: refused; scripts/git-hook.app.sh calls trap: a half sets no trap, since one could let a commit through unchecked\n"
        for line in ["trap : EXIT", "trap : EXIT; x=\"$rkt_unset_name\"", "rk_commit_line() { trap : EXIT; : \"$rkt_unset_name\"; }"] {
            try half(line)
            let refused = try hook("pre-commit")
            XCTAssertTrue(refused.status == 1 && refused.err.hasSuffix(trap), refused.err)
        }
        // What the shell exports loosens nothing, and a half changes nothing the kit had settled.
        try repo.put("src/x.sh", "# \(Self.phase) 2")
        try repo.git("add", "src")
        try half("rk_disclosure_kinds() { :; }", "rk_program_told=", "rkh_disclosure=")
        let said = try hook("pre-commit", more: ["RK_COMMIT_SKIP_FILES": "*", "RK_HOOK_HALF": "end\u{1F}\u{1E}", "rk_program_told": "x"])
        XCTAssertNotEqual(said.status, 0)
        try half("")
        XCTAssertTrue(try hook("pre-commit", more: ["RK_COMMIT_SKIP_FILES": "*"]).err.contains("src/x.sh:1: "))
        // Words it doesn't take, and a setting it doesn't know.
        for words in [["range"], ["range", "a", "b", "c"], [], ["commit-msg"], ["pre-push"], ["prepare-commit-msg"]] {
            let usage = try run(["\(kit)/scripts/git-hook"] + words)
            XCTAssertTrue(usage.status == 2 && usage.err.hasPrefix("usage: git-hook "), "\(words)")
        }
        try write("\(repo.root)/releasekit.conf", "main_commit=allowed")
        let unknown = try hook("pre-commit")
        XCTAssertTrue(unknown.status == 2 && unknown.err.contains("pre-commit: releasekit.conf: not a setting: main_commit=allowed"), unknown.err)
        let outside = try scratch()
        XCTAssertTrue(try run(["\(kit)/scripts/git-hook", "pre-commit"], in: outside).err.hasSuffix("pre-commit: refused; this isn't a git checkout\n"))
    }

    func testAnAppsOwnCheckOfALine() throws {
        try repo.put("src/x.sh", "echo x")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "--no-verify", "-m", "chore: start")
        try repo.put("src/x.sh", "echo plain", "echo swallow", "echo disown", "echo not-yet", "# \(Self.phase) 2")
        try repo.git("add", "src")
        let seen = "\(repo.root)/../seen"
        try half("rk_commit_line() {", "  echo \"$BASH_VERSION $BASHPID\" >>\"\(seen)\"", "  case \"$2\" in *swallow*) cat >/dev/null ;; *disown*) rkh_last='E0' ;; esac",
                 "  case \"$2\" in *not-yet*) rk_commit_refuse \"not-yet stays out of $1\" ;; esac", "}")
        let refused = try repo.tried(["commit", "-qm", "test: add lines"])
        XCTAssertNotEqual(refused.status, 0)
        // One bash goes over them all, and what the line's check reads or sets takes none from the rules.
        let shells = try String(contentsOfFile: seen, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(shells.count, 5)
        XCTAssertEqual(Set(shells).count, 1)
        for says in ["src/x.sh:4: not-yet stays out of src/x.sh\n", "src/x.sh:5: \"\(Self.phase) 2\" means nothing once merged"] { XCTAssertTrue(refused.err.contains(says), refused.err) }
        XCTAssertTrue(refused.err.hasSuffix("pre-commit: refused; change the lines above and commit again\n"), refused.err)

        try repo.put("src/x.sh", "echo plain")
        try repo.git("add", "src")
        XCTAssertEqual(try repo.git("diff", "--cached", "--numstat"), "1\t1\tsrc/x.sh")
        let failed = "pre-commit: refused; the app's own check of a line failed at src/x.sh:1\n  rk_commit_line returns 0, and refuses with rk_commit_refuse\n"
        let left = try scratch()
        for (lines, status, says) in [
            (["rk_commit_line() { false; }"], 1, failed), (["rk_commit_line() { : \"$((1/0))\"; }"], 1, failed),
            (["rk_commit_line() { local v=08; : \"$((v + 1))\"; }"], 1, failed), (["set +e", "rk_commit_line() { false; }"], 1, failed),
            (["set +u", "rk_commit_line() { : \"$rkt_unset_name\"; }"], 1, failed), (["set +o pipefail", "rk_commit_line() { false | true; }"], 1, failed),
            (["rk_commit_line() { set +e; false; return 0; }"], 0, "clean\n"),
            (["rk_commit_line() { printf '%s\\n' \"$2\" | while read -r _; do rk_commit_refuse 'said from a pipeline'; done; }"], 1,
             "src/x.sh:1: said from a pipeline\npre-commit: refused; change the lines above and commit again\n"),
        ] as [([String], Int32, String)] {
            try write("\(repo.root)/scripts/git-hook.app.sh", lines.joined(separator: "\n"))
            let ended = try hook("pre-commit", more: ["TMPDIR": left])
            XCTAssertTrue(ended.status == status && ended.err.hasSuffix(says), "\(lines): \(ended.status) \(ended.err)")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: left), [], "\(lines)")
        }
        // A program that dies partway tells the shell nothing, and that refuses.
        try half("rk_commit_line() { :; }")
        let program = "\(store)/\(try programs()[0])/releasekit", was = try Files.read(program)
        defer { _ = try? write(program, bytes: was) }
        try write(program, "#!/bin/bash", "kill -9 $$")
        XCTAssertNotEqual(try hook("pre-commit").status, 0)
        try half("")
        XCTAssertNotEqual(try hook("pre-commit").status, 0)
    }

    // MARK: - ReleaseKit's own

    /// bin/check-disclosure's rules, each refusal and placeholder a line of its own (MAINTAINING.md, "The
    /// boundary"), with a list as long as a person's is: what the shell reads of it, judged here.
    func testReleaseKitsOwnBoundary() throws {
        let read = try run([Self.bash, "\(Self.root)/bin/check-disclosure"], in: repo.root, ["rkd_half_alone": "1"])
        XCTAssertEqual(read.status, 3)
        let own = CheckDisclosure.Half(try XCTUnwrap(ShellHalf(read.out)))
        XCTAssertEqual(own.lists.map { "\($0.variable) \($0.path) \($0.form) \($0.cases)" }, ["RELEASEKIT_PRIVATE_LIST ~/.config/releasekit/private-names.txt patterns exact-case"])
        XCTAssertTrue(try XCTUnwrap(own.advice).contains("an example uses a placeholder"))
        let names = try list("# A tool, a kit's modules, an app and a person, all made up.", #"\b[Ww]ombat\b"#, "wombat[-_]den|WombatDen",
                             #"^\s*(@testable\s+)?import\s+(Quokka|QuokkaKit)\b"#, #"\bOkapi\b"#, #"com\.gryphonexample\."#, "[Gg]ryphon",
                             "allowed: https://github.com/gryphonexample/ReleaseKit", "allowed: Copyright (c) 2026 Gryphon Example",
                             "allowed: Gryphon Example <gryphon@example.com>", "allowed: .wombat", form: "patterns", cases: "exact-case")
        let w = "1pass" + "word", n = ".ts" + ".net", o = Made.reference, s = Made.users
        let refused = [
            "a Wombat", "com.acme.wombat.tool", "let wombat = 1", "wombat-den", "WombatDen", "import Quokka", "@testable import QuokkaKit", "an Okapi", "com.gryphonexample.tool",
            "Gryphon", "https://github.com/gryphonexample/OtherKit", "https://github.com/gryphonexample/ReleaseKit, for Gryphon", "Copyright (c) 2026 Gryphon Example, and Gryphon",
            "M" + "ac", "this m" + "ac", "ph" + "one", "Andr" + "oid", "andr" + "oid-keystore", Made.mail, "release-bot+ci@" + "mail.acme.co.uk", "pat@example.com" + "pany.dev",
            "example@example.com, \(Made.mail)", "acme-team.\(w).com", "ACME.\(w).eu", "my.\(w).com", "team.example.\(w).com", "\(o)Acme Signing/Release Key", "\(o)Private/Item",
            "\(o)Vaults/Item", "op://Vault/Item \(o)Acme/Key", "tail1a2b3\(n)", "https://build-box.acme-corp\(n):8443", "build-box.example\(n)", "\(s)/pat", "\(s)/pat/projects/app",
            "\(s)/examples", "/Users/example \(s)/pat", "http://\(Made.address):80/", "sandbox\(Made.home)/pat", "pat@2x.png" + ".acme.dev", "BEGIN RSA PRIV" + "ATE KEY",
            "gh" + "o_Ab3dEf6hIj9kLm2nOp5q", "s" + "k-ant-Ab3dEf6hIj9kLm2nOp5q",
        ]
        let passes = [
            "wombats", "Okapis", "reimport Quokka", "https://github.com/gryphonexample/ReleaseKit.git", "Copyright (c) 2026 Gryphon Example", ".wombat", "GitHub", "macOS",
            "MAC verification", "telephone", "box", "react@18.3.1", "\"${list[@]}\"", "1password.com", "notes.ts", "/Users", "/usr/local", "example@example.com", "pat@example.org",
            "pat@mail.example.net", "pat@build.test", "pat@host.invalid", "Pat <pat@example.com>.", "example.1password.com", "Example.1password.ca", "<account>.1password.com",
            "op://Vault/Item", "op://Vault/Item/field", "op://Vault", "op://VAULT/ITEM", "op://vault/item", "op://Example/Item", "op://<vault>/<item>", "op://$VAULT/$ITEM",
            "op://${vault}/${item}", "example.ts.net", "example.example.ts.net", "<host>.example.ts.net", "<host>.<tailnet>.ts.net", "https://example.ts.net:8443", "/Users/example",
            "/Users/example/my app", "/Users/name", "/Users/Shared/Data", "/Users/<name>", "/Users/$USER", "/Users/${USER}", "icon@2x.png", "sandbox/home/.example-tool/bin",
            "sandbox/home/Applications/Example.app", "127.0.0.1:80", "192.0.2.5", "198.51.100.7", "203.0.113.9",
        ]
        let (_, found) = try look(own, files(["refused": refused, "passes": passes, "Okapi/notes.txt": []]), [names])
        let places = Set(found.map(\.place))
        for (index, text) in refused.enumerated() { XCTAssertTrue(places.contains("refused:\(index + 1)"), text) }
        for (index, text) in passes.enumerated() { XCTAssertFalse(places.contains("passes:\(index + 1)"), text) }
        XCTAssertTrue(places.contains("file 3: its name"))
    }

    /// In the kit's own checkout: commits on main allowed, its own half of the check, run from wherever.
    func testReleaseKitsOwnHooks() throws {
        for name in ["pre-commit", "commit-msg", "pre-merge-commit", "pre-push"] {
            XCTAssertEqual(try String(contentsOfFile: "\(Self.root)/.githooks/\(name)", encoding: .utf8), """
            #!/usr/bin/env bash
            # shellcheck disable=SC1090,SC1091
            h=scripts/git-hook; [ -x "$h" ] || h="$(git rev-parse --show-toplevel)/$h"; . "$h" \(name) "$@"

            """)
        }
        let own = try Repo(kit, home: try scratch())
        own.environment.merge(["RK_SANDBOX": "1", "RK_PROGRAM_STORE": store]) { $1 }
        try own.git("config", "core.hooksPath", ".githooks")
        try write("\(own.environment["HOME"]!)/.config/releasekit/private-names.txt", "zebrafish")
        try own.put("counted", "fine")
        try own.git("add", "counted")
        let decoy = try scratch()
        try write("\(decoy)/scripts/disclosure-core.sh", "echo another core; exit 0")
        let made = try own.tried(["commit", "-qm", "chore: start"], ["CDPATH": decoy])
        XCTAssertTrue(made.status == 0 && made.err.contains("name on the private list: 1 on ~/.config/releasekit/private-names.txt\nclean\n"), made.err)
        try own.put("counted", "a zebrafish")
        XCTAssertTrue(try own.tried(["commit", "-qam", "chore: more"]).err.contains("\n    counted:1\n"))
        unlink("\(own.environment["HOME"]!)/.config/releasekit/private-names.txt")
        repo = own
        let listless = try run([Self.bash, "bin/check-disclosure", "--message", "counted"], ["CDPATH": decoy])
        refuses(listless, "there's no list of private words at ~/.config/releasekit/private-names.txt")
    }
}
