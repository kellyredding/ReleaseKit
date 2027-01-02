import XCTest
@testable import ReleaseTools

/// A release as a person runs it: an app's own bin/release in bash, the real git with an origin on this disk,
/// make, tar and codesign ad hoc, and a made-up gh, op and security. What a release decides is ReleaseTests';
/// here is what only the shell, those programs and the terminal show.
final class ReleaseRunTests: KitTestCase {
    private static let pin = Checksum.sha1(Bytes("a certificate".utf8))
    private static var made: String?
    private var app: String { "\(folder)/app" }
    private var bash: String { Programs.find("bash", path: Repo.path)! }
    private var said = ""

    /// The app, its home, its origin and the stand-ins, made once and copied for each test.
    override func setUpWithError() throws {
        try super.setUpWithError()
        if Self.made == nil {
            Self.made = "\(folder).made"
            try make(in: Self.made!)
        }
        for name in try FileManager.default.contentsOfDirectory(atPath: Self.made!) { try FileManager.default.copyItem(atPath: "\(Self.made!)/\(name)", toPath: "\(folder)/\(name)") }
        try git("remote", "set-url", "origin", "\(folder)/origin.git")
    }
    override class func tearDown() {
        if let made { try? FileManager.default.removeItem(atPath: made) }
        made = nil
        super.tearDown()
    }

    private func make(in made: String) throws {
        let app = "\(made)/app", kit = Self.root
        func program(_ path: String, _ lines: String...) throws {
            try write("\(made)/\(path)", bytes: Bytes(lines.map { $0 + "\n" }.joined().utf8))
            chmod("\(made)/\(path)", 0o755)
        }
        try program("tools/gh", "#!/bin/bash", "echo \"$*\" >>\"$LOGS/gh\"", "case \"$1 $2\" in", "'auth status') [ -z \"${SIGNED_OUT:-}\" ] ;;", "'release view') echo 'release not found' >&2; exit 1 ;;",
                    "'release create') for file in \"$@\"; do case \"$file\" in */*.tar.gz*) cp \"$file\" \"$LOGS/\" ;; esac; done ;;", "*) exit 1 ;; esac")
        try program("tools/op", "#!/bin/bash", "echo \"$*\" >>\"$LOGS/op\"", "exit 1")
        try program("tools/security", "#!/bin/bash", "if [ \"$1\" = -i ]; then IFS= read -r line; eval \"set -- $line\"; fi", "case \"$1\" in", "list-keychains) [ $# != 3 ] || echo \"    \\\"$HOME/login.keychain-db\\\"\" ;;",
                    "find-identity) echo '  1) \(Self.pin) \"Example Signing\"' ;;", "create-keychain) : >\"${!#}\" ;;", "delete-keychain) rm -f \"${2:?}\" ;;", "esac")
        // The real one, ad hoc alone, its words made the pinned identity's.
        try program("tools/codesign", "#!/bin/bash", "case \" $* \" in", "*' --sign '*) args=()", "while [ $# -gt 0 ]; do case \"$1\" in --sign) args+=(--sign -); shift ;; --keychain) shift ;; *) args+=(\"$1\") ;; esac; shift; done",
                    "exec /usr/bin/codesign \"${args[@]}\" ;;", "*' --extract-certificates'*) printf 'a certificate' >cert0 ;;", "*' -dv '*) /usr/bin/codesign \"$@\" || exit 1; echo 'Authority=Example Signing' >&2 ;;", "*) exec /usr/bin/codesign \"$@\" ;; esac")
        try program("tools/shellcheck", "#!/bin/bash")
        try program("guard", "#!/bin/bash", "echo \"    \\\"$HOME/Library/Keychains/login.keychain-db\\\"\"")
        for name in ["Library/Keychains/", ""] { try write("\(made)/person/\(name)login.keychain-db", bytes: []) }
        try FileManager.default.createDirectory(atPath: "\(made)/person/Library/Preferences", withIntermediateDirectories: true)
        try write("\(made)/certificate", bytes: Bytes("a certificate".utf8))
        try write("\(made)/logs/hooks", bytes: [])
        for name in ["tmp", "person/.approver"] { try FileManager.default.createDirectory(atPath: "\(made)/\(name)", withIntermediateDirectories: true) }

        try write("\(app)/bin/app.sh", """
            RK_TOOL=sample-tool RK_REPO=example/sample-tool RK_ASSET=sample-tool-darwin-arm64.tar.gz RK_BINARY_ID_PREFIX=com.example.sample-tool
            RK_IDENTITY="Example Signing" RK_RELEASE_SHA1=\(Self.pin) RK_PIN_WHERE="RK_RELEASE_SHA1 in bin/app.sh"
            RK_SIGNING_OP_ACCOUNT_VAR=SAMPLE_ACCOUNT RK_SIGNING_OP_ITEM_VAR=SAMPLE_ITEM
            RK_RELEASE_GATES="${GATES-spec-check}" RK_PACKAGE_GATES="" RK_APPROVAL_SOURCE_PATH="${SOURCE-$HOME/.approver/approval-source.sh}"
            rk_build() { echo "build" >>"$LOGS/hooks"; printf '%s\\n' "$LOGS/../sample-tool"; }
            rk_key_source() { echo "key $3" >>"$LOGS/hooks"; [ -z "${KEY_STATUS:-}" ] || return "$KEY_STATUS"; : >"$5"; RK_KEY_VIA=remote RK_KEY_PASSWORD=made-up; }
            rk_key_done() { echo "key done $2" >>"$LOGS/hooks"; }
            rk_verify() { test -x "$1/bin/sample-tool"; echo "verify ${1##*/} $2" >>"$LOGS/hooks"; }
            rk_description_preamble() { echo "It is the sample."; }
            case "${APPROVE:-}" in
              "") ;;
              none) RK_APPROVAL_SOURCE_PATH="" ;;
              *) rk_approve() { eval "$APPROVE"; echo "went on" >>"$LOGS/hooks"; } ;;
            esac
            """)
        for name in ["release", "package"] {
            try program("app/bin/\(name)", "#!/usr/bin/env bash", "here=\"$(cd \"${0%/*}\" && pwd)\"", ". \"$here/app.sh\"", ". \"$here/../vendor/ReleaseKit/scripts/\(name)-core.sh\" \"$@\"")
        }
        try write("\(app)/install.app.sh", "RK_TOOL=sample-tool", "RK_REPO=example/sample-tool", "RK_ASSET=sample-tool-darwin-arm64.tar.gz", "RK_ROOT_DIR=\"$HOME/.sample-tool\"", "RK_MIN_MACOS=14")
        try write("\(app)/scripts/check-disclosure.app.sh", "rk_disclosure_kinds() { rk_disclosure_homes \"home folder\" '(?i)example' 'name' 'Shared'; }")
        try write("\(app)/releasekit.conf", "git_hooks=none")
        try write("\(app)/Makefile", "RK_GATE_VARIABLES = NARROW", "ifdef LISTS", "RK_TESTS_check = one", "endif", "one:", "\t@:", "spec-check:", "\t@echo spec-check >>\"$$LOGS/hooks\"; echo \"its own noise\"; [ -z \"$$GATE_FAILS\" ]",
                  "\t@$(RK_GATE_PASSED)", "include vendor/ReleaseKit/releasekit.mk", "RK_INSTALL_TEST_ARGS = --expect .sample-tool/bin/sample-tool --version-cmd .local/bin/sample-tool --certificate ../certificate --authority 'Example Signing'")
        try write("\(app)/VERSION", "0.0.1")
        try write("\(app)/release-notes/v0.0.1.md", "- The first release.")
        try write("\(app)/.gitignore", "/dist/", "/vendor/")
        // The approval source another app installs, guarded on all that it calls.
        try write("\(made)/person/.approver/approval-source.sh", """
            declare -F rk_die rk_say rk_usage_die rk_refuse_unless_named rk_refuse_unrelayed rk_relay_help rk_app_name ${LATER:-} >/dev/null || return 0
            rk_app_option() { case "$1" in --word) [ $# -ge 2 ] || rk_usage_die "--word needs the word"; word="$2"; RK_OPTION_TAKES=2 ;; *) return 1 ;; esac; }
            rk_approve() { rk_refuse_unless_named "${word:-}" "${word:-}" "the word"; RK_RECORD_LINE="Released on the word: $word"; echo "approve $*" >>"$LOGS/hooks"; }
            rk_approval_help() { rk_relay_help "$(rk_app_name)" "--word WORD"; }
            """)

        // The kit, by links, but for the full check, which a test holds still.
        let vendored = "\(app)/vendor/ReleaseKit"
        try FileManager.default.createDirectory(atPath: "\(vendored)/bin", withIntermediateDirectories: true)
        // A gate's record is for the app its own script is really in.
        try FileManager.default.copyItem(atPath: "\(kit)/scripts", toPath: "\(vendored)/scripts")
        for name in try FileManager.default.contentsOfDirectory(atPath: kit) where !name.hasPrefix(".") && !["bin", "scripts", "releasekit.conf"].contains(name) {
            try FileManager.default.createSymbolicLink(atPath: "\(vendored)/\(name)", withDestinationPath: "\(kit)/\(name)")
        }
        for name in try FileManager.default.contentsOfDirectory(atPath: "\(kit)/bin") where name != "full-check" {
            try FileManager.default.createSymbolicLink(atPath: "\(vendored)/bin/\(name)", withDestinationPath: "\(kit)/bin/\(name)")
        }
        try program("app/vendor/ReleaseKit/bin/full-check", "#!/bin/bash", "trap 'sleep 0.3; echo \"Interrupted: stopped one.\"; trap - INT; kill -s INT \"$$\"' INT", "echo \"full check: one\"", "[ -n \"${HELD:-}\" ] || { echo \"full check: FAILED\"; exit 1; }",
                    ": >\"$LOGS/held\"", "while :; do sleep 0.1; done")
        try write("\(vendored)/VERSION", "v0.0.0")
        try write("\(vendored)/SHA256SUMS", bytes: [])

        let source = try write("\(made)/main.c", "#include <stdio.h>", "int main(void) { puts(\"sample-tool 0.0.1\"); return 0; }")
        let built = try XCTUnwrap(Programs.run("/usr/bin/xcrun", ["clang", "-arch", "arm64", "-mmacosx-version-min=14.0", "-o", "\(made)/sample-tool", source]))
        XCTAssertEqual(built.status, 0, RawText.decode(built.said))
        let assembled = try XCTUnwrap(Programs.run(bash, ["\(vendored)/scripts/vendor-check.sh", "assemble", app], environment: try environment(["RK_PROGRAM_STORE": try store(root: vendored)])))
        XCTAssertEqual(assembled.status, 0, RawText.decode(assembled.said))
        try git("init", "-q", "-b", "main", in: app)
        try git("init", "-q", "--bare", "-b", "main", "\(made)/origin.git", in: app)
        try git("remote", "add", "origin", "\(made)/origin.git", in: app)
        try git("add", "-A", in: app)
        try git("commit", "-qm", "the sample", in: app)
        try git("push", "-q", "origin", "main", in: app)
    }

    private static let person = ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "GIT_AUTHOR_NAME": "Example", "GIT_AUTHOR_EMAIL": "example@example.com", "GIT_COMMITTER_NAME": "Example", "GIT_COMMITTER_EMAIL": "example@example.com"]
    @discardableResult
    private func git(_ words: String..., in place: String? = nil) throws -> String {
        let answer = try XCTUnwrap(Programs.run(try XCTUnwrap(Programs.find("git", path: Repo.path)), words, environment: Self.person.merging(["PATH": Repo.path, "HOME": folder]) { $1 }, in: place ?? app))
        XCTAssertEqual(answer.status, 0, "\(words): \(RawText.decode(answer.said))")
        return RawText.decode(answer.out).trimmingCharacters(in: .newlines)
    }

    private func settings(_ more: [String: String]) throws -> [String: String] {
        let mine = ["PATH": "\(folder)/tools:\(Repo.path)", "HOME": "\(folder)/person", "TMPDIR": "\(folder)/tmp", "LOGS": "\(folder)/logs", "SAMPLE_ACCOUNT": "example.1password.com", "SAMPLE_ITEM": "op://Vault/Item",
                    "RKT_SKIP_INSTALL_TEST": "1", "RK_GUARD_SECURITY": "\(folder)/guard", "RK_PROGRAM_STORE": try store(root: "\(app)/vendor/ReleaseKit")]
        // The app's assembled check names the program by its sources.
        let check = read("app/scripts/check-disclosure.sh").components(separatedBy: "\n")
        let key = try XCTUnwrap(check.first { $0.hasPrefix("rkd_assembled_key=") }).filter { $0.isHexDigit && !$0.isUppercase }.suffix(64)
        try? FileManager.default.createDirectory(atPath: "\(folder)/programs/\(key)", withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(atPath: "\(folder)/programs/\(key)/releasekit", withDestinationPath: Self.built)
        return Self.person.merging(mine) { $1 }.merging(more) { $1 }
    }
    /// bin/release WORDS, and how it ended.
    private func release(_ words: String..., more: [String: String] = [:]) throws -> Int32 {
        let status = wait(try start([bash, "\(app)/bin/release"] + words, try settings(more)), seconds: 300)
        said = read("run.out") + read("run.err")
        return status
    }
    private var hooks: [String] { read("logs/hooks").split(separator: "\n").map(String.init) }
    private func untouched(line: UInt = #line) throws {
        XCTAssertEqual(try git("tag", "-l", in: "\(folder)/origin.git") + git("tag", "-l"), "", line: line)
        XCTAssertFalse(read("logs/gh").contains("release create"), line: line)
    }

    /// Xcode's own tools leave folders of that name.
    private func leftNothing(line: UInt = #line) throws {
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "\(folder)/tmp").filter { !$0.hasPrefix("TemporaryDirectory.") }, [], line: line)
    }

    func testAWholeDryRunAndItsRelease() throws {
        // The installer's own test runs in this one, on the very archive.
        let word = ["--word", "Release Sample Tool, please"]
        XCTAssertEqual(try release("--dry-run", word[0], word[1], more: ["RKT_SKIP_INSTALL_TEST": ""]), 0, said)
        for line in ["private details: looked at ", "==> Releasing sample-tool 0.0.1\n", "==> Running every check side by side: make spec-check\n", "==> Packaging\n", "==> Wrote \(app)/dist/sample-tool-darwin-arm64.tar.gz (",
                     "    archive verified: sample-tool 0.0.1, signed by Example Signing (\(Self.pin))\n", "==> Installing the archive in a throwaway home: make install-test\n    install-test passed in ",
                     "It is the sample.\n\n## What's new\n\n- The first release.\n\nReleased on the word: Release Sample Tool, please\n"] { XCTAssertTrue(said.contains(line), "\(line)\n\(said)") }
        XCTAssertFalse(said.contains("went on") || said.contains("sample-tool-archive."), said)
        XCTAssertEqual(hooks.filter { !$0.hasPrefix("key sample") }, ["approve true sample-tool 0.0.1", "spec-check", "build", "key done signed", "verify sample-tool 0.0.1"])
        try untouched()
        let head = try git("rev-parse", "HEAD"), sum = try Checksum.sha256(file: "\(app)/dist/sample-tool-darwin-arm64.tar.gz")
        XCTAssertEqual(read("app/dist/.checked-commit"), "\(head) \(sum)\n")
        try leftNothing()

        XCTAssertEqual(try release(word[0], word[1]), 0, said)
        XCTAssertTrue(said.contains("==> Reusing the archive a dry run checked and built for \(head.prefix(12)) (--fresh to redo)\n"), said)
        XCTAssertEqual(hooks.suffix(2), ["approve false sample-tool 0.0.1", "verify sample-tool 0.0.1"])
        XCTAssertEqual(try git("rev-parse", "v0.0.1^{commit}", in: "\(folder)/origin.git"), head)
        XCTAssertEqual(try git("tag", "-l", "--format=%(contents)", "v0.0.1", in: "\(folder)/origin.git"), "sample-tool 0.0.1\n\nReleased on the word: Release Sample Tool, please")
        XCTAssertTrue(read("logs/gh").contains("release create v0.0.1 --repo example/sample-tool --title sample-tool 0.0.1 --notes-file "))
        XCTAssertEqual(try Checksum.sha256(file: "\(folder)/logs/sample-tool-darwin-arm64.tar.gz"), sum)
        XCTAssertEqual(read("logs/sample-tool-darwin-arm64.tar.gz.sha256"), "\(sum)  sample-tool-darwin-arm64.tar.gz\n")
        XCTAssertFalse(exists("logs/op"))
        try leftNothing()
    }

    func testTheAppsShellAndItsApproval() throws {
        let last = "bin/release: not approved; nothing was tagged or published.\n"
        for (approve, status, words) in [("return 3", 3, last), ("exit 0", 1, last), ("false", 1, last), ("set +e; return 1", 1, last),("rk_die \"the app says no\"", 1, "bin/release: the app says no\n\(last)"),
                                         ("rk_refuse_unless_named \"release the other one\" \"release it\"", 1, "so it approves no release of sample-tool: ask again for approval in words that name sample-tool.\n\(last)"),
                                         ("rk_words_name_app \"release sample-tool\" || rk_refuse_unnamed \"it\"", 2, "in place of rk_words_name_app and rk_refuse_unnamed.\n\(last)")] as [(String, Int32, String)] {
            XCTAssertEqual(try release("--dry-run", more: ["APPROVE": approve]), status, said)
            XCTAssertTrue(said.hasSuffix(words), said)
        }
        XCTAssertEqual(hooks, [])

        // A record line with a private detail in it, which the app's real check finds: named by its kind and line alone.
        for words in [["--dry-run"], []] {
            let person = "/Users/" + "pat"
            XCTAssertEqual(words.isEmpty ? try release(more: ["APPROVE": "RK_RECORD_LINE=\"Kept in \(person).\""]) : try release(words[0], more: ["APPROVE": "RK_RECORD_LINE=\"Kept in \(person).\""]), 1, said)
            XCTAssertTrue(said.contains("  home folder\n    tag-message:3\n") && said.contains("bin/release: the check of the tag's message for private details didn't pass, so nothing was tagged or published."), said)
            XCTAssertFalse(said.contains("/pat") || said.contains("==> Releasing"), said)
        }
        try write("\(folder)/logs/hooks", bytes: [])

        // The approval source's own option, its refusals, and one that couldn't be loaded.
        XCTAssertEqual(try release("--word"), 2)
        XCTAssertEqual(said, "bin/release: --word needs the word\n")
        XCTAssertEqual(try release("--nope"), 2)
        XCTAssertEqual(said, "bin/release: unknown option '--nope'\n")
        XCTAssertEqual(try release("--word", "release it"), 1)
        XCTAssertTrue(said.hasPrefix("bin/release: the word doesn't name sample-tool ") && said.hasSuffix(last), said)
        let refused = "bin/release: no approval source could be loaded, so nothing can approve this release; a dry run needs none.\n"
        for (more, says) in [(["SOURCE": "\(folder)/person/none.sh"], "Approving at this machine: there's no approval source at ~/none.sh\n"),
                             (["LATER": "rk_from_a_later_release"], "Approving at this machine: the approval source at ~/.approver/approval-source.sh is a different version from what sample-tool's release takes; update whichever of the two is older\n")] {
            XCTAssertEqual(try release(more: more), 1)
            XCTAssertEqual(said, says + refused)
        }
        // One that ends the shell it is read into approves no more than one that couldn't be.
        try write("\(folder)/person/ends.sh", "exit 0")
        XCTAssertEqual(try release("--dry-run", more: ["SOURCE": "\(folder)/person/ends.sh"]), 1)
        XCTAssertEqual(said, "bin/release: the approval source ended bin/release as it was read, so nothing can approve this release; nothing was tagged or published.\n")
        chmod("\(folder)/person/.approver/approval-source.sh", 0o664)
        XCTAssertEqual(try release(), 1)
        XCTAssertTrue(said.contains("can be changed by users other than its owner, so it wasn't loaded") && said.hasSuffix(refused), said)
        chmod("\(folder)/person/.approver/approval-source.sh", 0o644)
        XCTAssertEqual(try release("--help", more: ["RK_HELP": "The app's own help."]), 0)
        XCTAssertTrue(said.contains("\nThe app's own help.\n\nA release of sample-tool goes only on its approver's word,") && said.contains("\n  bin/release --word WORD\n"), said)

        // With nothing that approves: a yes typed at a terminal, and never without one.
        XCTAssertEqual(try release(more: ["APPROVE": "none"]), 1)
        XCTAssertTrue(said.hasPrefix("bin/release: with no approval source, a release of sample-tool goes on only on a yes typed at a terminal,"), said)
        // Ctrl-D twice ends the input with no Return.
        for (typed, words) in [("no\n", "not approved, as only yes releases sample-tool"), ("yes\u{4}\u{4}", "not approved, as only yes releases sample-tool"), ("yes\n", "gh is not signed in")] {
            var (keys, terminal) = (Int32(-1), Int32(-1))
            XCTAssertEqual(openpty(&keys, &terminal, nil, nil, nil), 0)
            for end in [keys, terminal] { Descriptors.mine(end) }
            // With an echo no one reads, the system holds the shell back as it ends.
            var mode = termios()
            tcgetattr(terminal, &mode)
            mode.c_lflag &= ~tcflag_t(ECHO)
            tcsetattr(terminal, TCSANOW, &mode)
            let line = Bytes(typed.utf8)
            XCTAssertEqual(Darwin.write(keys, line, line.count), line.count)
            let out = open("\(folder)/shown", O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o644)
            defer { for end in [keys, terminal, out] { close(end) } }
            let run = try Spawn.start([bash, "\(app)/bin/release"], environment: try environment(try settings(["APPROVE": "none", "SIGNED_OUT": "1"])), in: folder, place: .session,
                                      also: [(terminal, 0), (out, 1), (out, 2)]).get()
            XCTAssertEqual(wait(run), 1)
            XCTAssertTrue(read("shown").contains("Type yes to release it:") && read("shown").contains(words), read("shown"))
        }
        try untouched()
    }

    func testWhatGitMakeAndSigningRefuse() throws {
        let word = ["--dry-run", "--word", "release sample-tool"]
        func stops(_ words: String, status: Int32 = 1, _ more: [String: String] = [:], line: UInt = #line) throws {
            XCTAssertEqual(try release(word[0], word[1], word[2], more: more), status, said, line: line)
            XCTAssertTrue(said.contains(words), said, line: line)
        }
        try stops("bin/release: the checks wouldn't run as their Makefile says: NARROW is set in the environment. Unset NARROW, then release again.\n", ["NARROW": "1"])
        for (told, undo) in [("--assume-unchanged", "--no-assume-unchanged"), ("--skip-worktree", "--no-skip-worktree")] {
            try git("update-index", told, "VERSION")
            try stops("bin/release: git was told to overlook changes in VERSION, so nothing would say what was changed there,")
            try git("update-index", undo, "VERSION")
        }
        try stops("SAMPLE_ACCOUNT is not set", status: 2, ["SAMPLE_ACCOUNT": ""])
        try stops("bin/release: a check failed; nothing was packaged. Fix it, then release again.\n", ["GATE_FAILS": "1"])
        XCTAssertTrue(said.contains("its own noise") && said.contains("spec-check FAILED"), said)
        XCTAssertFalse(hooks.contains("build"))
        // The key source's own status, and a check its record then spares.
        try stops("bin/package: signing failed\n", status: 4, ["KEY_STATUS": "4"])
        XCTAssertTrue(said.hasSuffix("bin/package: signing failed\n"), said)
        try stops("bin/package: signing failed\n", status: 4, ["KEY_STATUS": "4"])
        XCTAssertTrue(said.contains("==> Passed before, on this same tree (commit \(try git("rev-parse", "HEAD").prefix(12))), so not run again: make spec-check\n"), said)
        // Once it has failed again on that tree, by a --fresh release here, its earlier pass counts no more.
        XCTAssertEqual(try release("--fresh", word[0], word[1], word[2], more: ["GATE_FAILS": "1"]), 1)
        XCTAssertTrue(said.contains("spec-check FAILED"), said)
        try stops("==> Running every check side by side: make spec-check\n", status: 4, ["KEY_STATUS": "4"])
        // What make says of the gates lost on the way, which is never taken for nothing to say.
        try write("\(folder)/tools/make", "#!/bin/bash", "[ \"${!#}\" != releasekit-gate-why ] || { rm -f \"${RK_GATE_WHY:?}\"; exit 0; }", "exec \(try XCTUnwrap(Programs.find("make", path: Repo.path))) \"$@\"")
        chmod("\(folder)/tools/make", 0o755)
        try stops("bin/release: make couldn't be asked whether the checks would run as their Makefile says; nothing was packaged.\n")
        XCTAssertFalse(said.contains("==> Running"), said)
        unlink("\(folder)/tools/make")
        // make can't say which gates a full check holds; and one that fails, its own lines the last.
        try stops("bin/release: make couldn't say which gates a full check holds, so nothing was packaged or signed.", ["RK_TEST_LIMIT": "900"])
        try stops("anything is signed: no full check is recorded on this same tree, for make check. This takes minutes.\nfull check: one\nfull check: FAILED\n", ["LISTS": "1"])
        XCTAssertTrue(said.hasSuffix("Its own last words:\nfull check: one\nfull check: FAILED\n"), said)
        // A commit made at the origin, which only a fetch tells this checkout of.
        let parent = try git("rev-parse", "main", in: "\(folder)/origin.git"), tree = try git("rev-parse", "main^{tree}", in: "\(folder)/origin.git")
        try git("update-ref", "refs/heads/main", try git("commit-tree", "-p", parent, "-m", "from elsewhere", tree, in: "\(folder)/origin.git"), in: "\(folder)/origin.git")
        try stops("bin/release: main is not origin/main.")
        try untouched()
    }

    func testACtrlCDuringTheFullCheck() throws {
        let run = try start([bash, "\(app)/bin/release", "--dry-run", "--word", "release sample-tool"], try settings(["LISTS": "1", "HELD": "1"]))
        for _ in 0..<1500 where !exists("logs/held") { usleep(20_000) }
        kill(-run, SIGINT)
        XCTAssertEqual(wait(run), 128 + SIGINT)
        said = read("run.out") + read("run.err")
        XCTAssertTrue(said.contains("Interrupted: stopped one.\n"), said)
        XCTAssertFalse(said.contains("the full check didn't pass") || hooks.contains("build"), said)
        try leftNothing()
        try untouched()
    }
}
