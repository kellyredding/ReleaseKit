import Foundation

/// `make scripts-lint`: shellcheck over every shell script git tracks in an app, so no app keeps a list of
/// them. 0 only once shellcheck has passed every one.
struct ScriptsLint {
    let app: String, world: World

    /// A script is a file whose first line names a shell, as #! or as shellcheck's own comment, or one named
    /// .sh or .bash; so the git hooks and install.sh are among them. A folder named vendor holds another
    /// repository's files, which that one lints.
    static func isScript(_ path: String, first line: Bytes) -> Bool {
        if "/\(path)".contains("/vendor/") { return false }
        if path.hasSuffix(".sh") || path.hasSuffix(".bash") || line.begins("# shellcheck shell=") { return true }
        return shell.matches(line)
    }
    private static let shell = try! Ere("^#!.*[/[:space:]](ba|da|k|z)?sh([[:space:]]|$)", utf8: false)

    func run() -> Outcome {
        func die(_ words: String, _ out: String = "") -> Outcome { Outcome(status: 1, out: out, err: "scripts-lint: \(words)\n") }
        guard Programs.find("shellcheck", path: world.environment["PATH"] ?? "") != nil else { return die("shellcheck is missing. Run: brew install shellcheck") }
        guard let listed = world.git(["ls-files", "-z"], in: app), listed.status == 0 else { return die("git can't list this app's files, so no script was looked at") }
        var scripts: [String] = []
        for path in listed.parts {
            // A link's own file is tracked elsewhere, or isn't the app's.
            var about = stat()
            guard !"/\(path)".contains("/vendor/"), lstat("\(app)/\(path)", &about) == 0, about.st_mode & S_IFMT == S_IFREG else { continue }
            guard let first = Self.firstLine("\(app)/\(path)") else { return die("\(path) can't be read") }
            if Self.isScript(path, first: first) { scripts.append("./\(path)") }
        }
        guard !scripts.isEmpty else { return die("git tracks no shell script here, so none was looked at") }
        // A person's own settings (SHELLCHECK_OPTS, a .shellcheckrc above the checkout) must not decide what
        // an app's gate finds.
        let batches = stride(from: 0, to: scripts.count, by: 4).map { Array(scripts[$0..<min($0 + 4, scripts.count)]) }, lock = NSLock()
        var said = [String](repeating: "", count: batches.count), passed = true
        DispatchQueue.concurrentPerform(iterations: batches.count) { at in
            let answer = world.program(["/usr/bin/env", "-u", "SHELLCHECK_OPTS", "shellcheck", "--norc", "-x"] + batches[at], app)
            lock.withLock {
                guard answer?.status != 0 else { return }
                passed = false
                said[at] = answer.map { RawText.decode($0.out + $0.said) } ?? "shellcheck couldn't be started\n"
            }
        }
        guard passed else { return die("shellcheck didn't pass every one of \(scripts.count) scripts, as the lines above say", said.joined()) }
        return Outcome(status: 0, out: "scripts-lint: shellcheck passed all \(scripts.count) scripts\n")
    }

    private static func firstLine(_ path: String) -> Bytes? {
        let file = open(path, O_RDONLY | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var bytes = Bytes(repeating: 0, count: 200)
        let count = Darwin.read(file, &bytes, bytes.count)
        return count < 0 ? nil : Bytes(bytes.prefix(count).prefix { $0 != 0x0A })
    }
}
