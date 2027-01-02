import Foundation
@testable import ReleaseTools
import TestGuardStart
import XCTest

/// Keeps every native test, and all it starts, in the sandbox of test/lib/guard.sh, which says what that
/// stops: entered as the tests' bundle is loaded (TestGuardStart), before any test and for good.
public enum TestGuard {
    /// The sandbox's rules, its home and what it hides, gone with the process that made it and all it left.
    public private(set) static var folder = ""
    /// The account's own PATH, with what no test may find hidden from whatever looks along it.
    public static var path: String { ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin" }
    /// Every program a test may not start, by its path: those no test can find, and the system's.
    public static var hidden: [String] { lines("hidden") }
    public static var denied: [String] { lines("denied") }
    private static func lines(_ name: String) -> [String] {
        ((try? String(contentsOfFile: "\(folder)/\(name)", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    /// For a test that wants Foundation's own Process, with ENVIRONMENT or this process's.
    public static func process(environment: [String: String]? = nil) -> Process {
        let process = Process()
        if let environment { process.environment = settled(environment) }
        return process
    }

    // MARK: - As the tests start

    fileprivate static func start() {
        func setting(_ name: String) -> String? { getenv(name).map { String(cString: $0) } }
        if let given = setting("RKT_GUARD"), isHeld(given) {
            folder = given
            // Started in a sandbox made for it, as a spec is.
            if setting("RKT_GUARD_MAKER") == "\(getpid())" { keep() }
        } else {
            enter()
            keep()
        }
        Programs.hold = look
    }
    /// It can see the mark and not read it.
    private static func isHeld(_ folder: String) -> Bool { access("\(folder)/mark", F_OK) == 0 && access("\(folder)/mark", R_OK) != 0 }

    private static func say(_ words: String) { FileHandle.standardError.write(Data("\(words)\n".utf8)) }

    /// Starts what ends all this process leaves, however it ends (test-keep), and waits until it looks.
    private static func keep() {
        final class Here {}
        func stop(_ why: String) -> Never {
            try? FileManager.default.removeItem(atPath: folder)
            say("What ends all that the tests leave (test/lib/guard.sh) couldn't be started, so no test was run: \(why)")
            _exit(1)
        }
        // The program this very build made, beside the tests' bundle.
        let built = Bundle(for: Here.self).bundleURL.deletingLastPathComponent().appendingPathComponent("releasekit").path
        let program = getenv("RKT_GUARD_KEEPER").map { String(cString: $0) } ?? built
        unsetenv("RKT_GUARD_KEEPER")
        let asked = open("\(folder)/asked", O_RDWR | O_CLOEXEC), told = open("\(folder)/told", O_RDWR | O_CLOEXEC)
        guard asked >= 0, told >= 0 else { stop("it can't be spoken to") }
        let keeper: pid_t
        switch Spawn.start([program, "test-keep", folder, "\(getpid())", "\(getppid())"], environment: ["PATH": "/usr/bin:/bin"], place: .session, also: [(2, 1)]) {
        case .failure(let failure): stop(failure.words)
        case .success(let pid): keeper = pid
        }
        /// The next line it says: "" once it has gone, or for none in a minute.
        func hear() -> String {
            var line: [UInt8] = [], byte: UInt8 = 0, waits = pollfd(fd: told, events: Int16(POLLIN), revents: 0), gone = false
            let until = Date(timeIntervalSinceNow: 60)
            while until.timeIntervalSinceNow > 0 {
                if poll(&waits, 1, gone ? 0 : 200) > 0 {
                    guard read(told, &byte, 1) == 1, byte != 0x0A else { break }
                    line.append(byte)
                } else if gone { break } else { gone = Spawn.ended(keeper) != nil }
            }
            return String(decoding: line, as: UTF8.self)
        }
        guard hear() == "ready" else { stop("it never said it looks") }
        Self.leave = {
            put("ended\n", to: asked)
            let said = hear()
            if said == "clean" { return }
            if said != "left" {
                try? FileManager.default.removeItem(atPath: folder)
                say("What ends all that the tests leave has gone, so some of it may be running.")
            }
            // What it couldn't tell or end, it has named.
            fflush(nil)
            _exit(1)
        }
        atexit { TestGuard.leave() }
    }
    nonisolated(unsafe) private static var leave: () -> Void = {}

    private static func enter() {
        func stop(_ why: String) -> Never {
            say("The tests' sandbox (test/lib/guard.sh) couldn't be made, so no test was run: \(why)")
            try? FileManager.default.removeItem(atPath: folder)
            _exit(1)
        }
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path + "/test/lib/guard.sh"
        var template = Array("\(NSTemporaryDirectory())/releasekit-guard.XXXXXX".utf8CString)
        guard let made = mkdtemp(&template), let real = realpath(made, nil) else { stop("no folder for it") }
        folder = String(cString: real)
        guard let said = Programs.run("/bin/bash", ["-p", "-c", ". \"$1\" && rkt_guard_make \"$2\" && rkt_guard_settings \"$2\"", "_", script, folder]),
              said.status == 0, let rules = try? String(contentsOfFile: "\(folder)/rules", encoding: .utf8) else { stop("its rules couldn't be written") }
        for setting in RawText.decode(said.out).split(separator: "\n") {
            let parts = setting.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { setenv(parts[0], parts[1], 1) } else { unsetenv(parts[0]) }
        }
        var why: UnsafeMutablePointer<CChar>?
        guard releasekit_test_sandbox(rules, &why) == 0, isHeld(folder) else { stop(why.map { String(cString: $0) } ?? "macOS refused it") }
    }

    // MARK: - Each program started by ReleaseTools

    /// What an environment of a test's own says nothing of: a home that isn't the account's, and no git but to a folder.
    private static func settled(_ given: [String: String]) -> [String: String] {
        ["HOME": "\(folder)/account", "RK_REAL_HOME": "\(folder)/account", "RK_GUARD_SECURITY": "\(folder)/keychain-list", "GIT_ALLOW_PROTOCOL": "file"].merging(given) { $1 }
    }

    /// The sandbox stops these anyway. Here the test that wanted one fails at once, by its name, whatever is
    /// made of the failure; and the real security may be given a keychain of the test's own.
    private static func look(_ asked: Programs.Asked) -> Programs.Asked? {
        var asked = asked
        asked.environment = asked.environment.map(settled)
        guard denied.contains(asked.path) || hidden.contains(asked.path) else { return asked }
        if asked.path == "/usr/bin/security", isThrowaway(asked) {
            asked.arguments = ["-f", "\(folder)/keychain-rules", asked.path] + asked.arguments
            asked.path = "/usr/bin/sandbox-exec"
            return asked
        }
        XCTFail("a test wanted this machine's own \(asked.path), which none may start: give it a stand-in")
        return nil
    }

    /// Commands that take one keychain by its path, and read or set neither the search list nor the default.
    private static let ofOneKeychain: Set<String> = ["create-keychain", "set-keychain-settings", "unlock-keychain", "import", "set-key-partition-list", "find-identity", "delete-keychain"]

    /// Whether security is asked for no more than a keychain in a folder of a test's own, under such a HOME.
    static func isThrowaway(_ asked: Programs.Asked) -> Bool {
        let words = asked.arguments == ["-i"] ? asked.input.flatMap(line) ?? [] : asked.arguments
        guard let command = words.first, let home = asked.environment?["HOME"], isTests(home) else { return false }
        // One that is no command of its own does nothing.
        if command.hasPrefix("rk-") { return true }
        let keychain = command == "import" ? words.firstIndex(of: "-k").flatMap { $0 + 1 < words.count ? words[$0 + 1] : nil } : words.last
        guard ofOneKeychain.contains(command), let keychain, keychain.hasSuffix(".keychain-db") else { return false }
        return isTests((keychain as NSString).deletingLastPathComponent)
    }
    private static func isTests(_ folder: String) -> Bool {
        guard let real = Outside.real(folder), let temporary = Outside.real(NSTemporaryDirectory()) else { return false }
        return folder.hasPrefix("/") && real.hasPrefix(temporary + "/")
    }
    /// The words of the one line that `security -i` is given, each in quotes; nil for any more, or another form.
    private static func line(_ input: Bytes) -> [String]? {
        guard input.count <= 4096, input.last == 0x0A, input.filter({ $0 == 0x0A }).count == 1 else { return nil }
        var words: [String] = [], word: Bytes?, escaped = false
        for byte in input.dropLast() {
            if word == nil {
                if byte == 0x22 { word = [] } else if byte != 0x20 { return nil }
            } else if escaped || (byte != 0x5C && byte != 0x22) {
                word!.append(byte)
                escaped = false
            } else if byte == 0x5C { escaped = true } else {
                words.append(RawText.decode(word!))
                word = nil
            }
        }
        return word == nil ? words : nil
    }
}

@_cdecl("releasekit_test_guard")
public func releasekitTestGuard() { TestGuard.start() }
