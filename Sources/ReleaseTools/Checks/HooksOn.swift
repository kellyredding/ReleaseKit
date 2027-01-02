import Foundation

/// `make hooks`: turns on the git hooks an app keeps in .githooks/, for this checkout. 0 when git runs them
/// all, or the app takes none (git_hooks=none), which it is told; 1 when git would pass one over.
struct HooksOn {
    let app: String, world: World

    func run() -> Outcome {
        do { return Outcome(status: 0, out: "make hooks: \(try turnedOn())\n") } catch {
            return Outcome(status: 1, err: "make hooks: \((error as? Refusal)?.words ?? "it couldn't be done")\n")
        }
    }

    private func turnedOn() throws -> String {
        func git(_ words: String...) -> String? { world.git(words, in: app).flatMap { $0.status == 0 ? $0.text : nil } }
        let top = git("rev-parse", "--show-toplevel"), isTop = top.map { Repository.same($0, app) } ?? false
        if try Choices(at: app)[.git_hooks] == "none" {
            let part = top.map { isTop ? "" : ". This folder is part of the checkout at \($0): turn that one's on there" } ?? ""
            return "this app takes no git hooks (git_hooks=none in releasekit.conf), so there are none to turn on\(part)"
        }
        // git looks for .githooks/ at the top of a checkout alone, and passes over a missing folder, and a
        // hook it can't run, without a word.
        guard isTop else { throw Refusal("this folder isn't the top of a git checkout, so git would run no hook from it") }
        let left = Choices.gitHooks.filter { !Choices.isFile("\(app)/.githooks/\($0)") || access("\(app)/.githooks/\($0)", X_OK) != 0 }
        guard left.isEmpty else {
            throw Refusal("git can't run \(left.joined(separator: " ")) from .githooks/, each missing or not executable, so nothing was turned on. vendor/ReleaseKit/bin/check says what to do")
        }
        guard git("config", "core.hooksPath", ".githooks") != nil else { throw Refusal("git couldn't set core.hooksPath here") }
        // A checkout's own config.worktree, or the environment, wins over what was set.
        guard git("config", "core.hooksPath") == ".githooks" else {
            throw Refusal("git still takes its hooks from another folder: see git config --show-origin core.hooksPath")
        }
        return "on in this checkout: \(Choices.gitHooks.joined(separator: " "))"
    }
}
