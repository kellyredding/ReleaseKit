import XCTest
@testable import ReleaseTools

/// The keychain guard and a sandbox, the hooks turned on, shellcheck over an app's scripts, the guard on a
/// developer install, and gh's sign-in lent to a build: what each decides, and a few real runs of each script.
final class SmallCheckTests: KitTestCase {
    private func run(_ words: [String], _ more: [String: String] = [:], in place: String? = nil) throws -> Outcome {
        let answer = try XCTUnwrap(Programs.run(words[0], Array(words.dropFirst()), environment: try environment(more), in: place ?? folder))
        return Outcome(status: answer.status, out: RawText.decode(answer.out), err: RawText.decode(answer.said))
    }

    // MARK: - The keychain's search list

    func testTheKeychainGuard() {
        let login = "/base/Library/Keychains/login.keychain-db", list = "    \"\(login)\""
        func guarded(_ lists: [String?], status: Int32? = 0) -> (Outcome, ran: Int) {
            var lists = lists, ran = 0
            return (KeychainGuard(login: login, read: { lists.removeFirst() }).run(["make", "x"]) { _ in ran += 1; return status }, ran)
        }
        XCTAssertEqual(guarded([list, list]).0, Outcome(status: 0))
        XCTAssertEqual(guarded([list, list], status: 3).0, Outcome(status: 3))
        let changed = guarded([list, "\(list)\nother"])
        XCTAssertEqual(changed.0, Outcome(status: 1, err: "keychain-list-guard: the keychain search list changed while make x ran.\nBefore:\n\(list)\nAfter:\n\(list)\nother\nNothing was changed back: put the list right by hand.\n"))
        let lost = guarded(["other", "other"], status: 3).0
        XCTAssertTrue(lost.status == 1 && lost.err.hasPrefix("keychain-list-guard: the keychain search list doesn't name \(login) after make x ran.\n"), lost.err)
        // A list that can't be read is never one that is as it was.
        XCTAssertTrue(guarded([nil]) == (Outcome(status: 1, err: "keychain-list-guard: the keychain search list couldn't be read, so nothing was run\n"), 0))
        XCTAssertEqual(guarded([list, nil]).0.status, 1)
        XCTAssertEqual(guarded([list], status: nil).0.status, 127)
    }

    /// The script, over a stand-in for security that reads a file: the command has its own output and input.
    func testTheGuardsScript() throws {
        let list = "\(folder)/list", login = "\"\(folder)/Library/Keychains/login.keychain-db\"", guarding = "\(Self.root)/bin/keychain-list-guard"
        try write("\(folder)/security", "#!/bin/dash", "echo \"$*\" >>\"$R/asked\"", "cat \"$R/list\"")
        chmod("\(folder)/security", 0o755)
        try write(list, login)
        let more = ["RK_GUARD_SECURITY": "\(folder)/security"]
        XCTAssertEqual(try run([guarding, "/bin/dash", "-c", "echo out; echo err >&2; exit 4"], more), Outcome(status: 4, out: "out\n", err: "err\n"))
        XCTAssertEqual(read("asked"), "list-keychains -d user\nlist-keychains -d user\n")
        let changed = try run([guarding, "/bin/dash", "-c", "echo more >>\"$R/list\""], more)
        XCTAssertTrue(changed.status == 1 && changed.err.contains("list changed while /bin/dash -c"), changed.err)
        XCTAssertEqual(read("list"), "\(login)\nmore\n", "nothing is put back")
        XCTAssertEqual(try run([guarding], more), Outcome(status: 2, err: "usage: keychain-list-guard COMMAND [ARG...]\n"))
        XCTAssertEqual(try run([guarding, "/bin/echo", "ran"], ["RK_GUARD_SECURITY": "/nowhere"]),
                       Outcome(status: 1, err: "keychain-list-guard: RK_GUARD_SECURITY names /nowhere, which can't be run, so nothing was run\n"))
        // A Ctrl-C reaches the command too, and is waited out.
        let pid = try start([guarding, "/bin/bash", "-c", "trap 'sleep 0.3; echo stopped; exit 5' TERM; echo $$ >>\"$R/pids\"; while :; do sleep 0.05; done"], more)
        waitFor("pids")
        kill(pid, SIGTERM)
        XCTAssertEqual(wait(pid), 128 + SIGTERM)
        XCTAssertEqual(read("run.out"), "stopped\n")
        noneAlive(1)
    }

    func testASandbox() throws {
        let given = ["HOME": "/real", "RK_KEY_SOURCE_PATH": "/k", "RK_APPROVAL_SOURCE_PATH": "/a", "RK_TOOL": "t"], home = "\(folder)/home"
        XCTAssertEqual(try Sandbox.environment(given, home: home), ["HOME": home, "RK_SANDBOX": "1", "RK_TOOL": "t"])
        XCTAssertTrue(exists("home/Library/Preferences") && exists("home/Library/Keychains/login.keychain-db"))
    }

    // MARK: - make hooks

    func testHooksOn() throws {
        let repo = try Repo("\(folder)/app", home: "\(folder)/home"), hooks = { HooksOn(app: $0, world: self.real(repo)).run() }
        let missing = "make hooks: git can't run pre-commit commit-msg pre-merge-commit pre-push from .githooks/, each missing or not executable, so nothing was turned on. vendor/ReleaseKit/bin/check says what to do\n"
        XCTAssertEqual(hooks(repo.root), Outcome(status: 1, err: missing))
        for name in Choices.gitHooks { try repo.put(".githooks/\(name)", "#!/bin/sh") }
        for name in Choices.gitHooks.dropLast() { chmod("\(repo.root)/.githooks/\(name)", 0o755) }
        XCTAssertTrue(hooks(repo.root).err.hasPrefix("make hooks: git can't run pre-push from .githooks/"))
        chmod("\(repo.root)/.githooks/pre-push", 0o755)
        // Told of another repository, it still asks this one.
        repo.environment["GIT_DIR"] = "/nowhere"
        XCTAssertEqual(hooks(repo.root), Outcome(status: 0, out: "make hooks: on in this checkout: pre-commit commit-msg pre-merge-commit pre-push\n"))
        repo.environment["GIT_DIR"] = nil
        XCTAssertEqual(try repo.git("config", "core.hooksPath"), ".githooks")
        // What wins over what was set.
        repo.environment.merge(["GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "core.hooksPath", "GIT_CONFIG_VALUE_0": "/other"]) { $1 }
        XCTAssertEqual(hooks(repo.root), Outcome(status: 1, err: "make hooks: git still takes its hooks from another folder: see git config --show-origin core.hooksPath\n"))
        repo.environment["GIT_CONFIG_COUNT"] = nil
        // A part of a checkout, and none.
        try repo.put("part/a", "a")
        let part = "make hooks: this folder isn't the top of a git checkout, so git would run no hook from it\n"
        XCTAssertEqual(hooks("\(repo.root)/part"), Outcome(status: 1, err: part))
        XCTAssertEqual(hooks(folder), Outcome(status: 1, err: part))
        try repo.put("releasekit.conf", "git_hooks=none")
        try repo.put("part/releasekit.conf", "git_hooks=none")
        let none = "make hooks: this app takes no git hooks (git_hooks=none in releasekit.conf), so there are none to turn on"
        XCTAssertEqual(hooks(repo.root), Outcome(status: 0, out: none + "\n"))
        XCTAssertEqual(hooks("\(repo.root)/part"), Outcome(status: 0, out: none + ". This folder is part of the checkout at \(repo.root): turn that one's on there\n"))
        // By its script, from where an app has it.
        try FileManager.default.createDirectory(atPath: "\(repo.root)/vendor/ReleaseKit", withIntermediateDirectories: true)
        for name in ["scripts", "bin", "Sources", "Package.swift"] { symlink("\(Self.root)/\(name)", "\(repo.root)/vendor/ReleaseKit/\(name)") }
        XCTAssertEqual(try run(["\(repo.root)/vendor/ReleaseKit/scripts/hooks-on"], ["RK_PROGRAM_STORE": try store(root: "\(repo.root)/vendor/ReleaseKit")]).out, none + "\n")
    }
    /// The world of a repository, whose programs are real.
    private func real(_ repo: Repo) -> World {
        var world = repo.world()
        world.program = World.starting(repo.environment)
        return world
    }

    // MARK: - make scripts-lint

    func testWhatIsAScript() {
        for (path, first, is_) in [("a.sh", "", true), ("bin/a.bash", "x", true), ("bin/a", "#!/usr/bin/env bash", true), ("a", "#!/bin/sh -e", true), ("a", "#! /bin/zsh", true), ("a", "#!/bin/dash\r", true),
                                   ("lib/a", "# shellcheck shell=bash", true), ("a", "#!/usr/bin/env python3", false), ("a", "#!/opt/sh/python", false), ("a.zsh", "", false), ("a", "sh", false),
                                   ("vendor/a.sh", "", false), ("x/vendor/y/a", "#!/bin/sh", false), ("vendored/a.sh", "", true)] {
            XCTAssertEqual(ScriptsLint.isScript(path, first: Bytes(first.utf8)), is_, "\(path) \(first)")
        }
    }

    func testScriptsLint() throws {
        let repo = try Repo("\(folder)/app", home: "\(folder)/home")
        func lint() -> Outcome { ScriptsLint(app: repo.root, world: real(repo)).run() }
        XCTAssertEqual(lint(), Outcome(status: 1, err: "scripts-lint: git tracks no shell script here, so none was looked at\n"))
        for name in ["one.sh", "a b.sh", "-c.sh", "four.sh", "five.sh"] { try repo.put(name, "#!/bin/bash", "echo \"$1\"") }
        try repo.put("vendor/bad.sh", "echo $1")
        try repo.put("new.sh", "echo $1")
        try repo.git("add", "-A", ":!new.sh")
        symlink("/nowhere", "\(repo.root)/link.sh")
        try repo.git("add", "link.sh")
        // A person's settings change nothing.
        try write("\(folder)/.shellcheckrc", "disable=SC2086")
        repo.environment["SHELLCHECK_OPTS"] = "--exclude=SC2086"
        XCTAssertEqual(lint(), Outcome(status: 0, out: "scripts-lint: shellcheck passed all 5 scripts\n"))
        try repo.put("five.sh", "#!/bin/bash", "echo $1")
        let bad = lint()
        XCTAssertEqual(bad.status, 1)
        XCTAssertTrue(bad.out.contains("In ./five.sh line 2:") && bad.out.contains("SC2086") && !bad.out.contains("one.sh"), bad.out)
        XCTAssertEqual(bad.err, "scripts-lint: shellcheck didn't pass every one of 5 scripts, as the lines above say\n")
        chmod("\(repo.root)/one.sh", 0)
        XCTAssertEqual(lint(), Outcome(status: 1, err: "scripts-lint: one.sh can't be read\n"))
        XCTAssertEqual(ScriptsLint(app: folder, world: real(repo)).run().err, "scripts-lint: git can't list this app's files, so no script was looked at\n")
        repo.environment["PATH"] = "/usr/bin:/bin"
        XCTAssertEqual(lint(), Outcome(status: 1, err: "scripts-lint: shellcheck is missing. Run: brew install shellcheck\n"))
    }

    // MARK: - The guard on an install

    private let bin = ".lo" + "cal/bin"

    func testAnInstallOverTheLiveOne() throws {
        let account = "\(folder)/account", sandbox = "\(folder)/sandbox", scratch = "\(folder)/scratch"
        for made in ["\(account)/.example-tool/bin", "\(account)/Applications/Example.app", sandbox, scratch] { try FileManager.default.createDirectory(atPath: made, withIntermediateDirectories: true) }
        symlink("\(account)/.example-tool", "\(scratch)/link")
        let live = ["--live", "\(account)/.example-tool", "--live", "\(account)/Applications/Example.app"]
        func run(_ words: [String], home: String? = nil, agent: String? = "1") -> Outcome {
            InstallGuard.run(words, .made(["HOME": home ?? account, "RK_REAL_HOME": account, "CLAUDECODE": agent ?? ""], folder: scratch))
        }
        let words = { (said: String) in Outcome(status: 1, err: "install-guard: an agent can't install Example over its live install:\n  - \(said)\nEvery running copy uses the live install. Install the checkout through its update command's --local instead, or point every destination (and HOME, for an install that writes under it) at scratch folders.\n") }
        for (destination, said) in [("\(account)/.example-tool/bin", "is inside the live install at \(account)/.example-tool"), ("\(account)/.example-tool", "is the live install at \(account)/.example-tool"),
                                    ("~/\(bin)", "is the live install at \(account)/\(bin)"), ("~//.example-tool/bin/", "is inside the live install at \(account)/.example-tool"),
                                    ("../scratch/../account/.example-tool/new/..", "is the live install at \(account)/.example-tool"), ("link/bin", "is inside the live install at \(account)/.example-tool"),
                                    ("~/Applications", "holds the live install at \(account)/Applications/Example.app")] {
            XCTAssertEqual(run(live + ["Example", destination]), words("\(destination) \(said)"))
        }
        // Under a sandboxed HOME: the account's own spelled out, one given under HOME in full, and its own.
        XCTAssertEqual(run(["--live", "~/.example-tool", "Example", "\(account)/.example-tool/bin"], home: sandbox).status, 1)
        XCTAssertEqual(run(["--live", "\(sandbox)/.example-tool", "Example", "\(account)/.example-tool/bin"], home: sandbox).status, 1)
        XCTAssertEqual(run(["--live", "~/.example-tool", "Example", "~/.example-tool"], home: sandbox).status, 1)
        XCTAssertEqual(run(live + ["--writes-home", "Example", "\(scratch)/bin"]), words("HOME is \(account), this account's own home, and the install writes under it"))
        // And what goes on, saying nothing.
        for (given, home, agent) in [(["Example", "\(scratch)/bin", "new"], account, "1"), (["--writes-home", "Example", "\(scratch)/bin"], sandbox, "1"), (["Example", "\(account)/.example-tool-2"], account, "1"),
                                     (["Example", "\(account)/.example-tool"], account, ""), (["--writes-home", "Example", "\(account)/.example-tool"], account, "")] as [([String], String, String)] {
            XCTAssertEqual(run(live + given, home: home, agent: agent), Outcome(status: 0), "\(given)")
        }
        let usage = "usage: install-guard [--live PATH]... [--writes-home] NAME DEST...\n"
        for (given, why) in [(["Example"], "takes what is installed, then each folder it writes into"), (["Example", ""], "an empty destination (is a setting unset?)"), (["--nope", "Example", "x"], "unknown option '--nope'"),
                             (["--live"], "--live takes a folder"), (["--live", "", "a", "b"], "--live takes a folder")] {
            XCTAssertEqual(run(given, agent: nil), Outcome(status: 2, err: "install-guard: \(why)\n" + usage))
        }
        XCTAssertEqual(run(["Example", "\(scratch)/a", "--nope"]), Outcome(status: 0), "a destination, after the name")
        XCTAssertEqual(run(["Example", "\(account)/\(bin)"]), words("\(account)/\(bin) is the live install at \(account)/\(bin)"), "live with no --live")
        // First in an app's install, by its script.
        let script = ["\(Self.root)/scripts/install-guard"] + live + ["Example", "\(account)/.example-tool/bin"]
        XCTAssertEqual(try self.run(script, ["CLAUDECODE": "1", "HOME": account, "RK_REAL_HOME": account]).status, 1)
        XCTAssertEqual(try self.run(script, ["HOME": account]), Outcome(status: 0))
        // As README.md has one: the recipe's first line, the build after it, so make -j can't start that beside it.
        try write("\(folder)/app/Makefile", "install:", "\t@\"$$KIT/scripts/install-guard\" --live '~/.example-tool' Example \"$(BINDIR)\"", "\t@$(MAKE) --no-print-directory build",
                  "\t@mkdir -p \"$(BINDIR)\" && cp build/tool \"$(BINDIR)/tool\"", "build:", "\t@mkdir -p build && echo built >build/tool")
        func makes(_ place: String, _ more: [String: String]) throws -> Outcome {
            try self.run(["/usr/bin/make", "-j4", "install", "BINDIR=\(place)"], ["HOME": account, "RK_REAL_HOME": account].merging(more) { $1 }, in: "\(folder)/app")
        }
        let stopped = try makes("\(account)/.example-tool/bin", ["CLAUDECODE": "1"])
        XCTAssertTrue(stopped.status != 0 && stopped.err.contains("an agent can't install Example over its live install") && !exists("app/build"), stopped.err)
        XCTAssertEqual(try makes("\(scratch)/made", ["CLAUDECODE": "1"]).status, 0)
        XCTAssertEqual(read("scratch/made/tool"), "built\n")
        XCTAssertEqual(try makes("\(account)/.example-tool/bin", [:]).status, 0)
        XCTAssertEqual(read("account/.example-tool/bin/tool"), "built\n")
    }

    // MARK: - gh's sign-in

    private let key = "credential.https://github.com.helper"

    func testWhatIsLent() throws {
        func lent(_ environment: [String: String], home: String = "/h") throws -> [String: String] { Dictionary(uniqueKeysWithValues: try GitCredentials.lent(environment, home: home).map { ($0.name, $0.value) }) }
        let plain = try lent([:])
        XCTAssertEqual(plain.filter { $0.key != "GIT_CONFIG_VALUE_2" }, ["GIT_CONFIG_COUNT": "3", "GIT_CONFIG_KEY_0": key, "GIT_CONFIG_VALUE_0": "", "GIT_CONFIG_KEY_1": key, "GIT_CONFIG_VALUE_1": "!HOME='/h' gh auth git-credential",
                                                                         "GIT_CONFIG_KEY_2": key, "GIT_TERMINAL_PROMPT": "0"])
        XCTAssertTrue(try String(contentsOfFile: "\(Self.root)/bin/clean-env", encoding: .utf8).contains(plain["GIT_CONFIG_VALUE_2"]!), "bin/clean-env lets that very text through")
        XCTAssertEqual(try lent(["GIT_CONFIG_COUNT": ""]), plain)
        // Once, and after the caller's own.
        XCTAssertEqual(try lent(plain), ["GIT_TERMINAL_PROMPT": "0"])
        let after = try lent(["GIT_CONFIG_COUNT": "01", "GIT_CONFIG_KEY_0": "core.editor", "GIT_CONFIG_VALUE_0": "x"])
        XCTAssertEqual([after["GIT_CONFIG_COUNT"], after["GIT_CONFIG_KEY_1"], after["GIT_CONFIG_KEY_0"]], ["4", key, nil])
        XCTAssertEqual(try lent([:], home: "/a 'b'")["GIT_CONFIG_VALUE_1"], "!HOME='/a '\\''b'\\''' gh auth git-credential")
        for bad in ["two", "-1", "1 "] { refuses("GIT_CONFIG_COUNT is '\(bad)', not a count of git config entries") { try lent(["GIT_CONFIG_COUNT": bad]) } }

        let tools = "\(folder)/tools"
        func lends(_ said: String?, _ more: [String: String] = [:]) throws -> (said: String?, asked: [String]) {
            var asked: [String] = []
            var world = World.made(["PATH": tools, "RK_REAL_HOME": folder].merging(more) { $1 })
            world.program = { words, _ in asked = words; return said.map { Answer(status: 1, said: Bytes($0.utf8)) } }
            return (try GitCredentials.lend(world).said, asked)
        }
        let none = ", so this goes on with no GitHub sign-in: a private package can't be fetched"
        XCTAssertTrue(try lends("") == ("gh isn't installed" + none, []))
        chmod(try write("\(tools)/gh", "x"), 0o755)
        XCTAssertTrue(try lends("You are not logged into any GitHub hosts.") == ("gh isn't signed in" + none, ["/usr/bin/env", "-u", "GH_TOKEN", "-u", "GITHUB_TOKEN", "HOME=\(folder)", "gh", "auth", "status"]))
        for said in ["Logged in", "error connecting", nil] { XCTAssertNil(try lends(said).said) }
        refuses("couldn't find this user's home folder") { try lends("", ["RK_REAL_HOME": "\(folder)/none"]) }
        XCTAssertEqual(Home.account(.made()), NSHomeDirectoryForUser(NSUserName()))
    }

    /// The function, in the shell that builds, as make's own /bin/sh reads it too; and what a real git makes of
    /// it, with a stand-in gh and a keychain helper in git's system config.
    func testWhatGitMakesOfIt() throws {
        let tools = "\(folder)/tools", real = "\(folder)/a 'real' home"
        try FileManager.default.createDirectory(atPath: real, withIntermediateDirectories: true)
        try write("\(tools)/gh", "#!/bin/bash", "echo \"gh $*|$HOME|${GH_TOKEN+token}\" >>\"$R/log\"", "if [ \"$2\" = status ]; then [ -z \"$OUT\" ] || { echo 'You are not logged into any GitHub hosts.'; exit 1; }; exit; fi",
                  "[ -n \"$OUT\" ] || printf 'username=x\\npassword=example-gh-password\\n'")
        try write("\(tools)/git-credential-example", "#!/bin/bash", "echo \"keychain $*\" >>\"$R/log\"", "printf 'username=x\\npassword=example-keychain-password\\n'")
        for name in ["gh", "git-credential-example"] { chmod("\(tools)/\(name)", 0o755) }
        try write("\(folder)/system", "[credential]", "\thelper = example")
        let fill = "for host in github.com example.org; do printf 'protocol=https\\nhost=%s\\n\\n' $host | git credential fill 2>&1 | grep -E 'password|wants'; done"
        func built(_ shell: [String], _ lines: String, _ more: [String: String] = [:]) throws -> Outcome {
            unlink("\(folder)/log")
            return try run(shell + ["-c", lines], ["PATH": "\(tools):\(Repo.path)", "RK_REAL_HOME": real, "GIT_CONFIG_SYSTEM": "\(folder)/system", "GIT_CONFIG_GLOBAL": "/dev/null", "GH_TOKEN": "made-up-token"].merging(more) { $1 })
        }
        let lend = ". \"$KIT/scripts/git-credentials.sh\" && rk_git_credentials_from_gh make && "
        XCTAssertEqual(try built(["/bin/bash"], fill).out, "password=example-keychain-password\npassword=example-keychain-password\n", "without it, the keychain is asked")
        for shell in [["/bin/sh"], ["/bin/bash"]] {
            XCTAssertEqual(try built(shell, lend + fill), Outcome(status: 0, out: "password=example-gh-password\npassword=example-keychain-password\n"))
            XCTAssertEqual(read("log"), "gh auth status|\(real)|\ngh auth git-credential get|\(real)|token\nkeychain get\n")
        }
        let out = try built(["/bin/sh"], lend + lend + "echo \"$GIT_CONFIG_COUNT\"; " + fill, ["OUT": "1"])
        XCTAssertEqual(out.out, "3\nGitHub wants a sign-in for this, and gh has none it takes. Run: gh auth login\npassword=example-keychain-password\n")
        XCTAssertTrue(out.err.hasPrefix("make: gh isn't signed in, so this goes on"), out.err)
        // A sign-in taken says nothing; one GitHub refuses says to sign in, and isn't kept.
        let login = #"printf 'protocol=https\nhost=github.com\nusername=x\npassword=example-gh-password\n\n'"#
        let told = try built(["/bin/sh"], lend + login + " | git credential approve && echo taken >&2 && " + login + " | git credential reject")
        XCTAssertEqual([told.status == 0 ? "" : "failed", told.err], ["", "taken\nGitHub wants a sign-in for this, and gh has none it takes. Run: gh auth login\n"])
        XCTAssertTrue(read("log").split(separator: "\n").allSatisfy { $0.hasPrefix("gh auth ") }, read("log"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: real), [], "nothing is written in the real home")
        XCTAssertEqual(read("system"), "[credential]\n\thelper = example\n")
        XCTAssertFalse(exists(".gitconfig") || exists(".config"), "nor in the build's own")
        // And no script of the kit's, nor the program, asks gh for a token or to set up git, or reads one.
        for part in ["scripts", "bin", "Sources"] {
            for name in try XCTUnwrap(FileManager.default.enumerator(atPath: "\(Self.root)/\(part)")).compactMap({ $0 as? String }) {
                let lines = ((try? String(contentsOfFile: "\(Self.root)/\(part)/\(name)", encoding: .utf8)) ?? "").components(separatedBy: "\n")
                for line in lines.map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.hasPrefix("#") && !line.hasPrefix("//") {
                    let rest = line.replacingOccurrences(of: #""-u", "GH_TOKEN""#, with: "").replacingOccurrences(of: "env -u GH_TOKEN", with: "")
                    XCTAssertFalse(["auth token", #""auth", "token""#, "setup-git", "GH_TOKEN"].contains { rest.contains($0) }, "\(part)/\(name): \(line)")
                }
            }
        }
        // A helper of the caller's own may hold a token, which tracing never prints.
        let traced = try built(["/bin/sh"], "set -x; " + lend + "echo on", ["GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "x.y", "GIT_CONFIG_VALUE_0": "a-made-up-helper"])
        XCTAssertTrue(traced.out == "on\n" && traced.err.contains("+ echo on") && !traced.err.contains("made-up"), traced.err)
        let refused = try built(["/bin/sh"], lend + "echo on", ["GIT_CONFIG_COUNT": "two"])
        XCTAssertTrue(refused.status == 1 && refused.out.isEmpty && refused.err.contains("make: GIT_CONFIG_COUNT is 'two'"), refused.err)
    }
}
