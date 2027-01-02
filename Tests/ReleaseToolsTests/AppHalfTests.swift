import XCTest
@testable import ReleaseTools

/// What an app's own script, bash, and the program say to each other. This process is the program for most
/// of it, and one shell answers many cases, under each bash an app may have; the real program ends by each
/// signal at the end.
final class AppHalfTests: ToolsTestCase {
    static let shells: [String] = {
        let latest = Programs.find("bash", path: ProcessInfo.processInfo.environment["PATH"] ?? "/bin") ?? "/bin/bash"
        return latest == "/bin/bash" ? [latest] : ["/bin/bash", latest]
    }()

    /// A script of an app's that holds LINES, started, and this process asking it.
    private final class Script {
        let half: AppHalf, folder: String, shell: pid_t
        private let asks: Int32, read: Int32, done = DispatchSemaphore(value: 0)

        init(_ bash: String, _ folder: String, _ lines: String) throws {
            self.folder = folder
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            var ends: [Int32] = [-1, -1]
            pipe(&ends)
            // By a number no script uses for itself.
            let given = fcntl(ends[0], F_DUPFD_CLOEXEC, 150)
            close(ends[0])
            _ = fcntl(ends[1], F_SETFD, FD_CLOEXEC)
            (read, asks) = (given, ends[1])
            let script = """
            echo "$$" >"\(folder)/shell"
            \(lines)
            . "\(ToolsTestCase.root)/scripts/app-half.sh"
            rk_program() { rk_program_at=/bin/bash; }
            rk_app_half bin/app "" -c 'exec /bin/cat <&\(given) >&185'
            echo "it went on"
            """
            try script.write(toFile: "\(folder)/app", atomically: false, encoding: .utf8)
            let (done, started) = (done, folder)
            var found: Answer?
            let box = { (answer: Answer?) in found = answer }
            Thread.detachNewThread {
                box(Programs.run(bash, ["\(started)/app"], environment: ["PATH": "/usr/bin:/bin", "HOME": started], in: started, input: .bytes(Bytes("typed\nmore\n".utf8)), holding: [given]))
                done.signal()
            }
            var number = ""
            for _ in 0..<1000 where !number.hasSuffix("\n") {
                number = (try? String(contentsOfFile: "\(folder)/shell", encoding: .utf8)) ?? ""
                if number.isEmpty { usleep(10_000) }
            }
            shell = try XCTUnwrap(pid_t(number.trimmingCharacters(in: .newlines)))
            half = try AppHalf(asks: asks, shell: shell, folder: folder)
            take = { found }
        }
        private let take: () -> Answer?
        /// How the script ended, once nothing more is asked of it.
        func ended() throws -> Outcome {
            close(asks)
            close(read)
            guard done.wait(timeout: .now() + 20) == .success, let answer = take() else { throw Refusal("the script is still running") }
            return Outcome(status: answer.status, out: RawText.decode(answer.out), err: RawText.decode(answer.said))
        }
    }
    private func eachShell(_ lines: String, _ run: (Script, String) throws -> Void) throws {
        for bash in Self.shells { try run(try Script(bash, "\(try scratch())/it", lines), bash) }
    }

    func testItsSettings() throws {
        let lines = """
        RK_TOOL=example RK_EMPTY= RK_LINES=$'one\\ntwo\\n' RK_BYTES=$'caf\\xe9 \\001\\177' RK_WORDS="a  b"
        RK_LIST=("one two" "" $'three\\nfour') RK_NONE=()
        rk_given() { printf '%s|' "$RK_GIVEN" "${RK_GONE-gone}"; /bin/bash -c 'printf %s "${RK_GIVEN-unseen}${RK_OUT-unseen}"'; }
        """
        try eachShell(lines) { script, bash in
            let half = script.half
            XCTAssertEqual(try half.values(["RK_TOOL", "RK_EMPTY", "RK_NOT", "RK_LINES", "RK_BYTES", "RK_WORDS"]),
                           ["RK_TOOL": "example", "RK_EMPTY": "", "RK_LINES": "one\ntwo\n", "RK_BYTES": RawText.decode(Bytes("caf".utf8) + [0xE9, 0x20, 1, 0x7F]), "RK_WORDS": "a  b"], bash)
            XCTAssertEqual(try half.list("RK_LIST"), ["one two", "", "three\nfour"], bash)
            for (name, holds) in [("RK_NONE", []), ("RK_NOT", []), ("RK_WORDS", ["a", "b"]), ("RK_LINES", ["one", "two"])] { XCTAssertEqual(try half.list(name), holds, "\(bash) \(name)") }
            XCTAssertNil(try half.value("RK_NOT"))
            try half.set("RK_GIVEN", "a 'b' $c\n")
            try half.set("RK_OUT", "seen", exported: true)
            try half.set("RK_GONE", "here")
            try half.unset("RK_GONE")
            XCTAssertEqual(RawText.decode(try half.said(by: "rk_given").out), "a 'b' $c\n|gone|unseenseen", bash)
            XCTAssertTrue(try half.defines("rk_given"))
            XCTAssertFalse(try half.defines("rk_not"))
            XCTAssertThrowsError(try half.set("RK_GIVEN", "a\0b")) { XCTAssertTrue($0 is Refusal) }
            half.end(0)
            XCTAssertEqual(try script.ended(), Outcome(status: 0), bash)
        }
    }

    func testItsHooks() throws {
        let lines = """
        rk_sets() { RK_SEEN="$1"; RK_COUNT=$#; cd /; IFS=:; }
        rk_sees() { printf '%s|%s|%s|' "$RK_SEEN" "$RK_COUNT" "$PWD"; printf '<%s>' "$@"; }
        rk_fails() { RK_SEEN=changed; false; echo "went on"; }
        rk_answers() { RK_TAKES=2; false; return 3; }
        rk_says() { echo out; echo err >&2; echo "step" >&3; }
        rk_reads() { read -r line || line=nothing; echo "$line"; }
        rk_exits() { exit 0; }
        """
        try eachShell(lines) { script, bash in
            let half = script.half
            XCTAssertEqual(try half.run("rk_sets", ["a b\n", ""], .shell), 0)
            let sees = { RawText.decode(try half.said(by: "rk_sees", ["x y", "", "*"]).out) }
            XCTAssertEqual(try sees(), "a b\n|2|/|<x y><><*>", bash)
            // A failing command in the middle of one fails it, and what it set in a shell of its own is gone.
            let failed = try half.said(by: "rk_fails")
            XCTAssertTrue(failed.status == 1 && failed.out.isEmpty, bash)
            XCTAssertEqual(try half.run("rk_exits", [], .aside), 0)
            XCTAssertEqual(try sees(), "a b\n|2|/|<x y><><*>", bash)
            XCTAssertEqual(try half.run("rk_answers", [], .answer), 3)
            XCTAssertEqual(try half.value("RK_TAKES"), "2")
            XCTAssertEqual(try half.run("rk_nowhere", [], .aside, errors: .nothing), 127)
            // Its words go where they are asked to, and each step's line to the script's own output.
            XCTAssertEqual(RawText.decode(try half.said(by: "rk_says", [], .shell, errors: .output).out), "out\nerr\n", bash)
            XCTAssertEqual(try half.run("rk_says", [], .shell), 0)
            XCTAssertEqual(RawText.decode(try half.said(by: "rk_reads").out), "typed\n", bash)
            XCTAssertEqual(RawText.decode(try half.said(by: "rk_reads", [], .shell, input: .nothing).out), "nothing\n", bash)
            XCTAssertEqual(RawText.decode(try half.said(by: "rk_reads", [], .shell).out), "more\n", bash)
            half.end(4)
            XCTAssertEqual(try script.ended(), Outcome(status: 4, out: "step\nout\nstep\n", err: "err\n"), bash)
        }
    }

    /// One that fails in the shell itself ends it: a 0 there too, and only the clean-up's hooks run on.
    func testAHookThatEndsItsShell() throws {
        for (body, ends) in [("false; echo on", 1), ("exit 0", 1), ("exit 7", 7), ("return 5", 5), ("echo \"$RK_NOT\"", nil), ("RK_KEY=kept; (exit 9); echo on", 9)] as [(String, Int32?)] {
            try eachShell("RK_KEY=none\ntrap 'echo \"the app saw $?\"' EXIT\nrk_it() { \(body); }\nrk_after() { echo \"after: $RK_KEY\"; exit 3; }") { script, bash in
                let status = try script.half.run("rk_it", [], .shell, output: .nothing, errors: .nothing)
                ends.map { XCTAssertEqual(status, $0, "\(bash) \(body)") }
                XCTAssertNotEqual(status, 0, "\(bash) \(body)")
                XCTAssertEqual(try script.half.run("rk_after", [], .shell), 3)
                XCTAssertEqual(try script.half.run("rk_after", [], .aside), 3)
                script.half.end(status)
                let after = "after: \(body.contains("KEY") ? "kept" : "none")\n"
                XCTAssertEqual(try script.ended(), Outcome(status: status, out: after + after + "the app saw \(status)\n"), "\(bash) \(body)")
            }
        }
    }

    /// One that has turned `set -e` off ends nothing by failing, and its status is its own all the same.
    func testAHookThatTurnsErrexitOff() throws {
        try eachShell("rk_it() { set +e; false; return \"$1\"; }") { script, bash in
            for status: Int32 in [3, 0, 1] { XCTAssertEqual(try script.half.run("rk_it", ["\(status)"], .shell), status, bash) }
            XCTAssertFalse(script.half.ended, bash)
            script.half.end(0)
            XCTAssertEqual(try script.ended(), Outcome(status: 0), bash)
        }
    }

    func testAJobRunsBesideTheRest() throws {
        try eachShell("rk_build() { echo began; until [ -e \"$1\" ]; do sleep 0.05; done; echo built; return 6; }\nrk_makes() { : >\"$1\"; }\nrk_waits() { : >\"$1\"; exec sleep 20; }") { script, bash in
            let folder = script.folder
            let job = try script.half.start("rk_build", ["\(folder)/go"], output: .file("\(folder)/log"), statusFile: "\(folder)/status")
            XCTAssertEqual(getpgid(job.process), job.process, bash)
            XCTAssertEqual(try script.half.run("rk_makes", ["\(folder)/go"], .shell), 0)
            try gone(job.process)
            XCTAssertEqual(try String(contentsOfFile: job.statusFile, encoding: .utf8), "6\n")
            XCTAssertEqual(try String(contentsOfFile: "\(folder)/log", encoding: .utf8), "began\nbuilt\n")
            // One that was ended says nothing of how.
            let ended = try script.half.start("rk_waits", ["\(folder)/waits"], output: .nothing, statusFile: "\(folder)/status")
            for _ in 0..<400 where !FileManager.default.fileExists(atPath: "\(folder)/waits") { usleep(20_000) }
            kill(-ended.process, SIGKILL)
            try gone(ended.process)
            XCTAssertFalse(FileManager.default.fileExists(atPath: ended.statusFile))
            script.half.end(0)
            XCTAssertEqual(try script.ended().status, 0, bash)
        }
    }
    private func gone(_ process: pid_t) throws {
        for _ in 0..<400 { if kill(process, 0) != 0 { return }; usleep(50_000) }
        throw Refusal("\(process) is still running")
    }

    func testAnEndPartwayIsAFailureOnEitherSide() throws {
        // The shell's, with something it left running still holding all it was given.
        try eachShell("rk_dies() { sleep 15 & echo $! >left; kill -9 $$; }") { script, bash in
            XCTAssertThrowsError(try script.half.run("rk_dies", [], .shell)) { XCTAssertTrue($0 is AppHalf.Gone, bash) }
            XCTAssertThrowsError(try script.half.value("RK_TOOL"), bash)
            kill(pid_t(try String(contentsOfFile: "\(script.folder)/left", encoding: .utf8).trimmingCharacters(in: .newlines))!, SIGKILL)
        }
        // The program's.
        try eachShell("rk_it() { :; }") { script, bash in
            XCTAssertEqual(try script.half.run("rk_it", [], .shell), 0)
            XCTAssertEqual(try script.ended(), Outcome(status: 1, err: "bin/app: it ended partway, so this is a failure\n"), bash)
        }
    }

    // MARK: - The real program

    private static let program = Bundle(for: AppHalfTests.self).bundleURL.deletingLastPathComponent().path + "/releasekit"

    /// The script ends by the signal, whichever of the two it reaches, once the clean-up has run, and the
    /// hook goes no further.
    func testASignal() throws {
        let hook = """
        rk_it() { RK_KEY=kept; echo ready >"$PWD/ready"; sleep 30; echo "went on"; }
        rk_after_it() { echo >"$PWD/cleaning"; sleep 0.2; echo "after: $RK_KEY"; }
        rk_program() { rk_program_at="\(Self.program)"; }
        """
        for bash in Self.shells {
            for (number, whom) in [(SIGINT, "both"), (SIGINT, "program"), (SIGTERM, "both"), (SIGTERM, "program"), (SIGHUP, "shell")] {
                let folder = try scratch()
                try write("\(folder)/app", hook, ". \"\(Self.root)/scripts/app-half.sh\"", "rk_app_half bin/app \"\" hook rk_it")
                let out = open("\(folder)/out", O_WRONLY | O_CREAT, 0o600)
                defer { close(out) }
                var actions: posix_spawn_file_actions_t?, attributes: posix_spawnattr_t?, all = sigset_t()
                posix_spawn_file_actions_init(&actions)
                posix_spawnattr_init(&attributes)
                defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
                posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
                for end in [Int32(1), 2] { posix_spawn_file_actions_adddup2(&actions, out, end) }
                posix_spawn_file_actions_addchdir_np(&actions, folder)
                sigemptyset(&all)
                for each in [SIGINT, SIGTERM, SIGHUP] { sigaddset(&all, each) }
                posix_spawnattr_setsigdefault(&attributes, &all)
                posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF))
                var words: [UnsafeMutablePointer<CChar>?] = [strdup(bash), strdup("\(folder)/app"), nil]
                var settings: [UnsafeMutablePointer<CChar>?] = [strdup("PATH=/usr/bin:/bin"), strdup("TMPDIR=\(folder)"), nil]
                defer { (words + settings).forEach { free($0) } }
                var shell = pid_t()
                XCTAssertEqual(posix_spawn(&shell, bash, &actions, &attributes, &words, &settings), 0)
                for _ in 0..<400 where !FileManager.default.fileExists(atPath: "\(folder)/ready") { usleep(20_000) }
                let program = try XCTUnwrap(child(of: shell, named: "releasekit"), bash)
                let sleep = try XCTUnwrap(child(of: shell, named: "sleep"), bash)
                // A hook's own foreground program ends by the terminal's Ctrl-C too, or the shell waits for it.
                switch whom {
                case "both": kill(-shell, number)
                case "program": kill(program, number); kill(sleep, SIGKILL)
                default: kill(shell, number); kill(sleep, SIGKILL)
                }
                // Told again while it cleans up, the program still does all of it.
                if whom == "program" {
                    for _ in 0..<400 where !FileManager.default.fileExists(atPath: "\(folder)/cleaning") { usleep(5_000) }
                    kill(program, number)
                }
                var status: Int32 = 0, waited = 0
                while waitpid(shell, &status, WNOHANG) == 0 {
                    usleep(20_000)
                    waited += 1
                    if waited == 1000 { kill(-shell, SIGKILL); XCTFail("still running: \(bash) \(number) \(whom)") }
                }
                let said = try String(contentsOfFile: "\(folder)/out", encoding: .utf8)
                // Now and then bash 3.2 ends with the signal's status, and not by it.
                XCTAssertTrue(status & 0x7F == number || (bash == "/bin/bash" && status >> 8 == 128 + number), "\(bash) \(number) \(whom) \(status): \(said)")
                XCTAssertTrue(said.hasSuffix("after: kept\n") && !said.contains("went on"), "\(bash) \(number) \(whom): \(said)")
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder).sorted(), ["app", "cleaning", "out", "ready"], bash)
            }
        }
    }
    private func child(of process: pid_t, named name: String) -> pid_t? {
        for _ in 0..<400 { if let found = now(of: process, named: name) { return found }; usleep(20_000) }
        return nil
    }
    private func now(of process: pid_t, named name: String) -> pid_t? {
        var all = [pid_t](repeating: 0, count: 64)
        let count = proc_listchildpids(process, &all, Int32(all.count * MemoryLayout<pid_t>.size))
        return all.prefix(Int(max(0, count))).first { child in
            var path = [CChar](repeating: 0, count: 4096)
            return proc_pidpath(child, &path, UInt32(path.count)) > 0 && String(cString: path).hasSuffix("/\(name)")
        }
    }

    func testTheRealProgramEndsAsTheHookDoes() throws {
        for (body, status) in [("echo \"$1\"", Int32(0)), ("exit 5", 5)] {
            let folder = try scratch()
            try write("\(folder)/app", "rk_it() { \(body); }", "rk_program() { rk_program_at=\"\(Self.program)\"; }",
                      ". \"\(Self.root)/scripts/app-half.sh\"", "rk_app_half bin/app \"\" hook rk_it 'a b'")
            let answer = try XCTUnwrap(Programs.run("/bin/bash", ["\(folder)/app"], environment: ["PATH": "/usr/bin:/bin", "TMPDIR": folder]))
            XCTAssertEqual(answer.status, status)
            XCTAssertEqual(RawText.decode(answer.out + answer.said), status == 0 ? "a b\n" : "")
        }
        // Started with no shell to ask.
        XCTAssertEqual(Programs.run(Self.program, ["hook", "rk_it"])?.status, 1)
    }
}
