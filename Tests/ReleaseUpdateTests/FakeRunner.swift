import Foundation
@testable import ReleaseUpdate

struct FakeCall: Equatable {
    var argv: [String]
    var stdin: Data?
}

struct FakeReply {
    var status: Int32 = 0
    var stdout = Data()
    /// Runs before the reply returns, given the argv: a package script's output, say.
    var effect: (@Sendable ([String]) -> Void)?
}

struct FakeRunnerUnscripted: Error {
    var argv: [String]
}

/// Answers each argv from a script, matched by its leading words, and records
/// every call. Only `git` may run for real, when asked: nothing reaches the
/// network or installs anything.
final class FakeRunner: UpdateRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [FakeCall] = []
    private let onPath: Set<String>
    private let replies: [(prefix: [String], reply: FakeReply)]
    private let realGit: Bool

    init(onPath: Set<String> = ["gh", "bash", "git"], replies: [([String], FakeReply)] = [], realGit: Bool = false) {
        self.onPath = onPath
        self.replies = replies.map { (prefix: $0.0, reply: $0.1) }
        self.realGit = realGit
    }

    var calls: [FakeCall] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    /// Every call but git's, which only finds the checkout.
    var programCalls: [FakeCall] {
        calls.filter { $0.argv.first != "git" }
    }

    /// Ahead of a real git's words, so it reads neither the system config nor the
    /// account's, either of which may name the keychain's helper. A child is given
    /// the environment this process started with, so `env`, which starts it, is
    /// told in its words.
    static let noConfig = ["GIT_CONFIG_NOSYSTEM=1", "GIT_CONFIG_GLOBAL=/dev/null"]

    func run(_ argv: [String], stdin: Data?, captureStdout: Bool) async throws -> (status: Int32, stdout: Data) {
        record(FakeCall(argv: argv, stdin: stdin))
        if realGit && argv.first == "git" {
            return try await ProcessUpdateRunner().run(Self.noConfig + argv, stdin: stdin, captureStdout: captureStdout)
        }
        return try reply(argv)
    }

    func ask(_ argv: [String]) async throws -> (status: Int32, stdout: Data) {
        record(FakeCall(argv: argv, stdin: nil))
        if realGit && argv.first == "git" {
            return try await ProcessUpdateRunner().ask(Self.noConfig + argv)
        }
        return try reply(argv)
    }

    private func record(_ call: FakeCall) {
        lock.lock()
        recorded.append(call)
        lock.unlock()
    }

    private func reply(_ argv: [String]) throws -> (status: Int32, stdout: Data) {
        guard let match = replies.first(where: { argv.starts(with: $0.prefix) }) else {
            throw FakeRunnerUnscripted(argv: argv)
        }
        match.reply.effect?(argv)
        return (match.reply.status, match.reply.stdout)
    }

    func which(_ name: String) -> String? {
        onPath.contains(name) ? "/fake/bin/\(name)" : nil
    }
}

/// Collects what the updater says.
final class ConsoleLines: @unchecked Sendable {
    private let lock = NSLock()
    private var outLines: [String] = []
    private var errLines: [String] = []

    var out: String {
        lock.lock()
        defer { lock.unlock() }
        return outLines.joined(separator: "\n")
    }

    var err: String {
        lock.lock()
        defer { lock.unlock() }
        return errLines.joined(separator: "\n")
    }

    var console: UpdateConsole {
        UpdateConsole(
            out: { [self] line in lock.lock(); outLines.append(line); lock.unlock() },
            err: { [self] line in lock.lock(); errLines.append(line); lock.unlock() }
        )
    }
}
