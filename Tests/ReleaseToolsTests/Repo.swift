import XCTest
@testable import ReleaseTools

/// A throwaway repository, and the real git in it with no setting of this account's.
final class Repo {
    let root: String
    var environment: [String: String]

    /// Xcode's own git ahead of /usr/bin's, which is a program that finds and starts it.
    static let path = {
        let given = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        let xcode = (try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link")).map { "\($0)/usr/bin" }
        return xcode.flatMap { access("\($0)/git", X_OK) == 0 ? "\($0):\(given)" : nil } ?? given
    }()

    init(_ root: String, home: String) throws {
        self.root = root
        environment = ["HOME": home, "PATH": Self.path, "TMPDIR": NSTemporaryDirectory(),
                       "USER": NSUserName(), "GIT_CONFIG_GLOBAL": "\(home)/gitconfig", "GIT_CONFIG_NOSYSTEM": "1", "GIT_EDITOR": ":"]
        for who in ["AUTHOR", "COMMITTER"] {
            environment["GIT_\(who)_NAME"] = "Example"
            environment["GIT_\(who)_EMAIL"] = "example@example.com"
        }
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        try "[gc]\n\tauto = 0\n[maintenance]\n\tauto = false\n".write(toFile: "\(home)/gitconfig", atomically: false, encoding: .utf8)
        // As git init makes one, without its start; one copied here is left as it is.
        guard !FileManager.default.fileExists(atPath: "\(root)/.git") else { return }
        for folder in ["objects", "refs/heads", "info"] { try FileManager.default.createDirectory(atPath: "\(root)/.git/\(folder)", withIntermediateDirectories: true) }
        try "ref: refs/heads/main\n".write(toFile: "\(root)/.git/HEAD", atomically: false, encoding: .utf8)
        try "[core]\n\trepositoryformatversion = 0\n\tbare = false\n".write(toFile: "\(root)/.git/config", atomically: false, encoding: .utf8)
    }

    /// How a git ended and all it said, whatever that was.
    func tried(_ words: [String], input: Bytes? = nil, in folder: String? = nil, _ more: [String: String] = [:]) throws -> Outcome {
        let path = try XCTUnwrap(Programs.find("git", path: environment["PATH"]!))
        let answer = try XCTUnwrap(Programs.run(path, words, environment: environment.merging(more) { _, new in new }, in: folder ?? root,
                                                input: input.map { .bytes($0) } ?? .nothing))
        return Outcome(status: answer.status, out: RawText.decode(answer.out), err: RawText.decode(answer.said))
    }
    /// One that has to pass: what it printed.
    @discardableResult
    func git(_ words: String..., input: String? = nil) throws -> String {
        let outcome = try tried(words, input: input.map { RawText.encode($0) })
        guard outcome.status == 0 else { throw Refusal("git \(words): \(outcome.err)") }
        return outcome.out.trimmingCharacters(in: .newlines)
    }
    func put(_ path: String, _ lines: String...) throws {
        let whole = "\(root)/\(path)"
        try FileManager.default.createDirectory(atPath: (whole as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(RawText.encode(lines.map { $0 + "\n" }.joined())).write(to: URL(fileURLWithPath: whole))
    }

    /// The world a command sees here. CHANGED takes each git's words, input and answer, and gives its own.
    func world(_ more: [String: String] = [:], input: Bytes? = nil, folder: String? = nil,
               changed: (([String], Answer?) -> Answer?)? = nil) -> World {
        let environment = environment.merging(more) { _, new in new }
        return World(environment: environment, folder: folder ?? root, input: { input }, git: { root, own in
            let real = Git(in: root, environment: environment.merging(own) { _, new in new })
            return changed.map { changed in Git { words, input in changed(words, real.run(words, input)) } } ?? real
        }, machineNames: { [] })
    }
}

/// A commit for git fast-import, and its files.
struct Stream {
    private(set) var text = ""
    mutating func commit(_ branch: String, _ mark: Int, _ message: String, author: String = "Example", committer: String = "Example", _ more: String...) {
        text += "commit refs/heads/\(branch)\nmark :\(mark)\nauthor \(author) <example@example.com> 17000000\(mark + 10) +0000\n"
        text += "committer \(committer) <example@example.com> 17000000\(mark + 10) +0000\ndata \(RawText.encode(message).count)\n\(message)\n"
        text += more.map { $0 + "\n" }.joined()
    }
    mutating func file(_ path: String, _ lines: String..., mode: String = "100644") {
        let held = lines.joined(separator: "\n") + (mode == "120000" ? "" : "\n")
        text += "M \(mode) inline \(path)\ndata \(RawText.encode(held).count)\n\(held)\n"
    }
    mutating func link(_ path: String, _ target: String) { file(path, target, mode: "120000") }
    mutating func add(_ lines: String) { text += lines }
}
