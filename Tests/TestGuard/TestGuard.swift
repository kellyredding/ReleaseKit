import Foundation
@testable import ReleaseTools
import TestGuardStart
import XCTest

/// Keeps every native test, and all it starts, in the sandbox of test/lib/guard.sh, which says what that
/// stops: entered as the tests' bundle is loaded (TestGuardStart), before any test and for good.
public enum TestGuard {
    /// The sandbox's rules, its home and what it hides, gone with the process that made it.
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
        if let given = getenv("RKT_GUARD").map({ String(cString: $0) }), isHeld(given) { folder = given } else { enter() }
        Programs.hold = look
    }
    /// It can see the mark and not read it.
    private static func isHeld(_ folder: String) -> Bool { access("\(folder)/mark", F_OK) == 0 && access("\(folder)/mark", R_OK) != 0 }

    private static func enter() {
        func stop(_ why: String) -> Never {
            FileHandle.standardError.write(Data("The tests' sandbox (test/lib/guard.sh) couldn't be made, so no test was run: \(why)\n".utf8))
            exit(1)
        }
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path + "/test/lib/guard.sh"
        var template = Array("\(NSTemporaryDirectory())/releasekit-guard.XXXXXX".utf8CString)
        guard let made = mkdtemp(&template), let real = realpath(made, nil) else { stop("no folder for it") }
        folder = String(cString: real)
        atexit { try? FileManager.default.removeItem(atPath: TestGuard.folder) }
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
