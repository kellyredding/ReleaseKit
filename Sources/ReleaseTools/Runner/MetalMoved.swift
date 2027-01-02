import Darwin
import Foundation

/// When a build couldn't start one of Xcode's Metal tools, the saved build plans of this checkout's to
/// delete, unless the end of the log, shown already, says it (a run nested in a job).
enum MetalMoved {
    static let says = "Xcode's Metal tools have moved since the last build."
    private static let plan = "Build/Intermediates.noindex/XCBuildData"

    static func said(_ log: Bytes, folder: String, environment: [String: String]) -> String? {
        var lines: [String] = []
        log[...].eachLine { lines.append(RawText.decode(Array($0))) }
        let moved = lines.contains { line in
            line.range(of: "unable to spawn process").map { line[$0.upperBound...].contains("MetalToolchain") } ?? false
        }
        guard moved, !lines.suffix(40).contains(where: { $0.contains(says) }) else { return nil }
        var plans: [String] = []
        if let git = Programs.find("git", path: environment["PATH"] ?? "/usr/bin:/bin"),
           let answer = Programs.run(git, ["rev-parse", "--show-toplevel"], environment: environment, in: folder), answer.status == 0 {
            plans = Self.plans(under: RawText.decode(answer.out).trimmingCharacters(in: .newlines))
        }
        let these = plans.count > 1 ? "these folders" : "this folder"
        if plans.isEmpty { plans = ["\(plan) in the app's build folder"] }
        return "\n--- \(says) Delete \(these), and nothing else, then run it again:\n" + plans.map { "    \($0)\n" }.joined()
    }

    /// Those of the checkout at ROOT: never one beyond a link, nor of a checkout inside it (a worktree, a
    /// package's clone), which has a .git of its own.
    static func plans(under root: String) -> [String] {
        var found: [String] = []
        func look(_ folder: String, own: Bool) {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return }
            let own = folder == root || (own && !names.contains(".git"))
            for name in names.sorted() where name != ".git" {
                let path = "\(folder)/\(name)"
                var stats = stat()
                guard lstat(path, &stats) == 0, stats.st_mode & S_IFMT == S_IFDIR else { continue }
                if path.hasSuffix("/\(plan)") {
                    if own { found.append(path) }
                } else {
                    look(path, own: own)
                }
            }
        }
        if !root.isEmpty { look(root, own: true) }
        return found
    }
}
