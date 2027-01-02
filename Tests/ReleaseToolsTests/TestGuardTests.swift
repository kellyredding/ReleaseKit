@testable import TestGuard
import XCTest
@testable import ReleaseTools

/// That the sandbox every test is in (test/lib/guard.sh, TestGuard) holds: by what can be found, read and
/// asked from in it, starting none of this machine's own.
final class TestGuardTests: KitTestCase {
    /// As an app's half, a git hook or a script with an environment of its own would ask.
    private func asks(_ script: String, _ environment: [String: String]? = nil) throws -> String {
        RawText.decode(try XCTUnwrap(Programs.run("/bin/bash", ["-c", script], environment: environment, in: folder)).out)
    }

    func testNoneOfThisMachinesOwnIsFound() throws {
        let account = String(cString: try XCTUnwrap(getpwuid(getuid())).pointee.pw_dir)
        let usual = "\(TestGuard.path):/opt/homebrew/bin:/usr/local/bin:\(account)/.local/bin"
        let lookup = "for name in op gh; do ! command -v \"$name\"; done; echo looked"
        for name in ["op", "gh"] { XCTAssertNil(Programs.find(name, path: usual), name) }
        var about = stat()
        for path in TestGuard.hidden { XCTAssertTrue(access(path, X_OK) != 0 && stat(path, &about) != 0, path) }
        // By a PATH of the test's own, in an environment of none of this, and from a hook of a real git.
        XCTAssertEqual(try asks(lookup), "looked\n")
        XCTAssertEqual(try asks("env -i PATH='\(usual)' /bin/bash -c '\(lookup)'"), "looked\n")
        let repo = try Repo("\(folder)/app", home: "\(folder)/home")
        try repo.put(".git/hooks/pre-commit", "#!/bin/bash", "PATH=\"$PATH:\(usual)\"", lookup, "echo \"${HOME#'\(folder)'} $GIT_ALLOW_PROTOCOL\"", "exit 1")
        chmod("\(repo.root)/.git/hooks/pre-commit", 0o755)
        let hook = try repo.tried(["commit", "-q", "--allow-empty", "-m", "fix: a"])
        XCTAssertEqual(hook.out + hook.err, "looked\n/home file\n")

        // The system's own are there, and the rules this process is under let none be started.
        XCTAssertTrue(TestGuard.denied.contains("/usr/bin/security") && TestGuard.denied.contains("/usr/bin/curl"))
        let rules = try String(contentsOfFile: "\(TestGuard.folder)/rules", encoding: .utf8)
        for path in TestGuard.denied { XCTAssertTrue(rules.contains("(deny process-exec* (literal \"\(path)\"))"), path) }
        // Nor can the account's keychains or sign-ins be looked at.
        for name in ["Library/Keychains", ".ssh", ".config/gh", ".config/op"] { XCTAssertNotEqual(access("\(account)/\(name)", R_OK), 0, name) }
    }

    func testNothingOffThisMachineAnswers() throws {
        // A range no one has (RFC 5737), so that nothing is reached should the sandbox fail: it would only wait.
        let end = socket(AF_INET, SOCK_DGRAM, 0)
        defer { close(end) }
        var there = sockaddr_in()
        (there.sin_len, there.sin_family, there.sin_port) = (UInt8(MemoryLayout<sockaddr_in>.size), sa_family_t(AF_INET), in_port_t(9).bigEndian)
        func reaches(_ address: String) -> Int32 {
            inet_pton(AF_INET, address, &there.sin_addr)
            let sent = withUnsafePointer(to: &there) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(end, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            return sent == 0 ? 0 : errno
        }
        XCTAssertEqual(reaches("192.0.2" + ".1"), EPERM)
        XCTAssertEqual(reaches("127.0.0.1"), 0)
        let repo = try Repo("\(folder)/app", home: "\(folder)/home")
        for remote in ["https://host.invalid/a", "ssh://host.invalid/a"] {
            // Even by a setting that lets git try.
            for allowed in ["file", "file:https:ssh"] { XCTAssertNotEqual(try repo.tried(["ls-remote", remote], ["GIT_ALLOW_PROTOCOL": allowed]).status, 0) }
        }
    }

    func testAProgramIsStartedWithNoneOfTheAccounts() throws {
        let account = String(cString: try XCTUnwrap(getpwuid(getuid())).pointee.pw_dir)
        let names = "compgen -e | grep -E '^(OP_|GH_TOKEN|GITHUB_TOKEN|SSH_AUTH_SOCK|BASH_ENV|GIT_CONFIG_COUNT)'; echo \"$HOME|$RK_REAL_HOME|$GIT_ALLOW_PROTOCOL\""
        let own = "\(TestGuard.folder)/account|\(TestGuard.folder)/account|file\n"
        XCTAssertFalse(TestGuard.folder.isEmpty || TestGuard.folder.hasPrefix(account))
        // Handed what this process has, and with an environment that says nothing of a home.
        for given in [nil, ["PATH": "/usr/bin:/bin"]] { XCTAssertEqual(try asks(names, given), own) }
        let process = TestGuard.process(environment: ["PATH": "/usr/bin:/bin"]), pipe = Pipe()
        (process.executableURL, process.arguments, process.standardOutput) = (URL(fileURLWithPath: "/bin/bash"), ["-c", names], pipe)
        try process.run()
        XCTAssertEqual(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), own)
        process.waitUntilExit()
    }

    /// What was wanted is refused as it is asked for, and says so.
    func testATestThatForgotAStandInFailsByItsName() {
        var started = false
        // What Programs.run and Spawn.start ask first, which starts nothing itself.
        for path in TestGuard.denied + TestGuard.hidden {
            XCTExpectFailure("its stand-in is missing", options: {
                let options = XCTExpectedFailure.Options()
                options.issueMatcher = { $0.compactDescription.contains("this machine's own \(path),") }
                return options
            }()) { started = Programs.hold(.init(path: path, arguments: ["--version"], environment: [:], input: nil)) != nil || started }
        }
        XCTAssertFalse(started)
    }

    /// The real security is given one keychain of the test's own, by its path, and nothing else.
    func testOnlyAThrowawayKeychainIsAThrowaway() throws {
        func may(_ words: [String], home: String? = nil, input: String? = nil) -> Bool {
            TestGuard.isThrowaway(.init(path: "/usr/bin/security", arguments: words, environment: home == "none" ? nil : ["HOME": home ?? folder], input: input.map { Bytes($0.utf8) }))
        }
        let own = "\(folder)/a.keychain-db"
        for words in [["create-keychain", "-p", "x", own], ["import", "\(folder)/a.p12", "-k", own, "-P", "x"], ["find-identity", "-p", "codesigning", own], ["delete-keychain", own]] { XCTAssertTrue(may(words), "\(words)") }
        XCTAssertTrue(may(["-i"], input: "\"create-keychain\" \"-p\" \"a \\\" b\" \"\(own)\"\n"))
        for words in [["list-keychains", "-d", "user"], ["list-keychains", "-d", "user", "-s", own], ["default-keychain"], ["login-keychain", "-s", own], ["find-generic-password", own], ["find-identity"], ["delete-keychain", "login.keychain-db"],
                      ["unlock-keychain", "/Library/Keychains/a.keychain-db"], ["delete-keychain", "\(folder)/../../../a.keychain-db"], ["import", own], ["-i"], []] { XCTAssertFalse(may(words), "\(words)") }
        XCTAssertFalse(may(["delete-keychain", own], home: "none") || may(["delete-keychain", own], home: "/"))
        for line in ["\"list-keychains\"\n", "delete-keychain \(own)\n", "\"delete-keychain\" \"\(own)\"", "\"delete-keychain\" \"\(own)\"\n\"list-keychains\"\n"] { XCTAssertFalse(may(["-i"], input: line), line) }
    }

    /// No test starts a program but through what holds it, or looks for one where the account keeps its own.
    func testNoTestGoesAroundIt() throws {
        let files = FileManager.default, tests = "\(Self.root)/Tests"
        let around = [#"(?<![.\w])Process\(\)"#, #"posix_spawnp?\("#, "NSTask", #"\bpopen\("#, #"(?<!\.)\bexecv\w*\("#, "sandbox-exec", "osascript", "\"/usr/bin/open\"", "sandbox_init",
                      #"processInfo\.environment\["PATH"\]"#, #"getenv\("PATH"\)"#, "/etc/paths", "path_helper", #"Programs\.hold"#]
        var looked = 0
        for path in try XCTUnwrap(files.enumerator(atPath: tests)).compactMap({ $0 as? String }) where path.hasSuffix(".swift") && !path.hasPrefix("TestGuard/") && !path.hasSuffix("/TestGuardTests.swift") {
            looked += 1
            for (number, line) in try String(contentsOfFile: "\(tests)/\(path)", encoding: .utf8).components(separatedBy: "\n").enumerated() {
                for way in around where line.range(of: way, options: .regularExpression) != nil { XCTFail("\(path):\(number + 1) goes around TestGuard: \(line)") }
            }
        }
        XCTAssertGreaterThan(looked, 50)
        // A spec has it by loading helpers.sh, and none makes or leaves a sandbox of its own.
        let specs = try files.contentsOfDirectory(atPath: "\(Self.root)/test").filter { $0.hasSuffix("-spec") } + ["installer-selftest"]
        for spec in specs {
            let text = try String(contentsOfFile: "\(Self.root)/test/\(spec)", encoding: .utf8)
            XCTAssertTrue(text.contains("\n. \"$here/lib/helpers.sh\"\n"), spec)
            XCTAssertFalse(text.contains("sandbox-exec"), spec)
            // One with an exit trap of its own fails there for what it left that couldn't be told or ended.
            if text.range(of: #"(?m)^ *trap .* EXIT"#, options: .regularExpression) != nil { XCTAssertTrue(text.contains("rkt_exit_guard"), spec) }
        }
    }
}
