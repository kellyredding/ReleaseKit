import XCTest
@testable import ReleaseTools

/// Whether an app is wired to ReleaseKit: stand-in apps vendoring this checkout's scripts, each script of
/// theirs run by a real bash, in this process for most of it, and then by the kit's own script.
final class WiringTests: KitTestCase {
    private var home: String { "\(folder)/home" }
    private var app: String { "\(folder)/app" }
    private let guards = "rk_die rk_say rk_usage_die rk_refuse_unless_named rk_refuse_unrelayed rk_relay_help rk_app_name"

    override func setUpWithError() throws {
        try super.setUpWithError()
        for (name, lines) in [("plain", ""), ("full", "RK_KEY_SOURCE_COMMAND=example-signer\n")] {
            try put("home/keys/\(name).sh", "echo \"sourced \(name)\" >>\"$RKT_HOOKS\"\n\(lines)rk_key_source() { :; }\nrk_key_done() { :; }\nrk_key_source_possible() { return 0; }")
        }
        for (name, more) in [("ready", ""), ("old", " rk_from_a_later_release")] {
            try put("home/approvers/\(name).sh", "declare -F \(guards)\(more) >/dev/null || return 0\nrk_app_option() { return 1; }\nrk_approve() { :; }")
        }
        for (folder, name) in [("keys", "plain"), ("approvers", "ready")] {
            try FileManager.default.copyItem(atPath: "\(home)/\(folder)/\(name).sh", toPath: "\(home)/\(folder)/writable.sh")
            chmod("\(home)/\(folder)/writable.sh", 0o664)
        }
        try put("app/install.app.sh", "RK_TOOL=example-tool\nRK_DISPLAY_NAME=\"Example Tool\"\nRK_REPO=example/example-tool\nRK_ASSET=example-tool.tar.gz\nRK_MIN_MACOS=14")
        try put("app/releasekit.conf", "hardened_runtime=none")
        try put("app/bin/lib/app.sh", """
        RK_BINARY_ID_PREFIX=com.example.example-tool
        RK_IDENTITY="Example Tool Release Signing"
        RK_SIGNING_OP_ACCOUNT_VAR=EXAMPLE_TOOL_OP_ACCOUNT
        RK_SIGNING_OP_ITEM_VAR=EXAMPLE_TOOL_OP_ITEM
        RK_RELEASE_SHA1=""
        [ -z "${RKT_TOOL_HERE:-}" ] || RK_TOOL="$RKT_TOOL_HERE"
        [ -z "${RKT_CALLS:-}" ] || $RKT_CALLS
        [ -z "${RKT_SEEN:-}" ] || echo "$HOME|${RK_SANDBOX:-}" >"$RKT_SEEN"
        if [ -n "${RKT_OWN:-}" ]; then rk_key_source() { return 1; }; rk_key_done() { :; }; fi
        """)
        try put("app/bin/package", """
        #!/usr/bin/env bash
        set -euo pipefail
        root="$(cd "$(dirname "$0")/.." && pwd)"
        . "$root/bin/lib/app.sh"
        RK_PACKAGE_GATES="${RKT_GATES:-}"
        RK_PACKAGE_JOBS="${RKT_JOBS:-}"
        rk_build() { echo "rk_build ran" >>"$RKT_HOOKS"; }
        . "$root/vendor/ReleaseKit/scripts/package-core.sh" "$@"
        """)
        try put("app/bin/release", """
        #!/usr/bin/env bash
        set -euo pipefail
        root="$(cd "$(dirname "$0")/.." && pwd)"
        . "$root/bin/lib/app.sh"
        RK_APPROVAL_OTHER_APPS="example-tool-pro"
        RK_APPROVAL_SOURCE_PATH="${RK_APPROVAL_SOURCE_PATH:-$HOME/.example-approver/approval-source.sh}"
        [ -z "${RKT_ENDS:-}" ] || { echo "bin/release: a stand-in that ends first" >&2; exit 3; }
        source "${RKT_KIT:-$root/vendor/ReleaseKit/scripts}/release-core.sh" "$@"
        """)
        try put("app/Makefile", ".PHONY: syntax smoke-build listed-only\nsyntax:\n\t@echo syntax >>\"$$RKT_HOOKS\"\nsmoke-build: syntax\nplain-build:\n\t@echo plain >>\"$$RKT_HOOKS\"")
        try put("bin/op", "#!/bin/bash\necho op >>\"$RKT_HOOKS\"")
        // Each start of make noted, and one that says nothing where a case asks for it.
        try put("bin/make", "#!/bin/bash\necho make >>\"$RKT_HOOKS.make\"\n[ -z \"${RKT_NO_MAKE:-}\" ] || exit 2\nexec /usr/bin/make \"$@\"")
        for name in ["op", "make"] { chmod("\(folder)/bin/\(name)", 0o755) }
        try FileManager.default.createDirectory(atPath: "\(app)/vendor/ReleaseKit", withIntermediateDirectories: true)
        for name in ["scripts", "bin", "Sources", "Package.swift"] { symlink("\(Self.root)/\(name)", "\(app)/vendor/ReleaseKit/\(name)") }
    }
    private func put(_ path: String, _ text: String) throws { try write("\(folder)/\(path)", text) }

    private func given(_ more: [String: String]) throws -> [String: String] {
        try environment(["HOME": home, "PATH": "\(folder)/bin:\(Repo.path)", "RKT_HOOKS": "\(folder)/hooks"].merging(more) { $1 })
    }
    /// The lines of a run that expects WORDS, and whether its checks passed.
    private func wired(_ words: [String], _ more: [String: String] = [:], root: String? = nil) throws -> [String] {
        var lines: [String] = [], world = World.made(try given(more), folder: folder)
        world.program = World.starting(world.environment)
        let check = WiringCheck(scripts: "\(Self.root)/scripts", expects: try WiringCheck.Expects(words), root: root ?? app, world: world, scratch: try scratch()) { ok, line in lines.append("\(ok ? "ok" : "FAIL") \(line)") }
        try check.run()
        return lines
    }
    private func has(_ lines: [String], _ expected: String..., count: Int? = nil, line: UInt = #line) {
        for one in expected { XCTAssertTrue(lines.contains { $0.hasPrefix(one) }, "\(one)\nnot in\n\(lines.joined(separator: "\n"))", line: line) }
        if let count { XCTAssertEqual(lines.count, count, lines.joined(separator: "\n"), line: line) }
    }
    private let package = ["ok bin/package sources this copy's package-core.sh", "ok bin/package reads the app's settings, releasekit.conf and install.app.sh", "ok bin/package's signing settings load"]
    private let release = ["ok bin/release sources this copy's release-core.sh", "ok bin/release reads the app's settings, releasekit.conf and install.app.sh"]

    func testWiredRight() throws {
        let lines = try wired(["--key-source", "ready", "--approval-source", "ready", "--names", "Example Tool, example-tool", "--other-apps", "example-tool-pro", "--approves", "release Example Tool 1.2", "--refuses", "release example-tool-pro"],
                              ["RK_KEY_SOURCE_PATH": "\(home)/keys/plain.sh", "RK_APPROVAL_SOURCE_PATH": "\(home)/approvers/ready.sh"])
        XCTAssertEqual(lines, package + ["ok the key source: ready"] + release + ["ok the approval source: ready", "ok the app's names: Example Tool, example-tool", "ok the other apps' names: example-tool-pro",
                                                                                 "ok approves: \"release Example Tool 1.2\"", "ok refuses: \"release example-tool-pro\""])
        XCTAssertEqual(read("hooks"), "sourced plain\n", "nothing built")
    }

    func testTheKeySource() throws {
        let writable = ["RK_KEY_SOURCE_PATH": "\(home)/keys/writable.sh"]
        has(try wired(["--key-source", "ready"], writable), "FAIL the key source: writable, where the app expects ready: Signing at this machine: the key source at ~/keys/writable.sh can be changed by users other than its owner", count: 4)
        has(try wired(["--key-source", "writable"], writable), "ok the key source: writable")
        has(try wired(["--key-source", "ready"], ["RK_KEY_SOURCE_PATH": "\(home)/keys/full.sh"]), "FAIL the key source: no-command, where the app expects ready: Signing at this machine: the key source at ~/keys/full.sh needs example-signer")
        XCTAssertEqual(try wired(["--key-source", "none"]), package + ["ok the key source: none"])
        for expected in ["own", "ready"] {
            has(try wired(["--key-source", expected], ["RK_KEY_SOURCE_PATH": "\(home)/keys/plain.sh", "RKT_OWN": "1"]), expected == "own" ? "ok the key source: own" : "FAIL the key source: own, where the app expects ready")
        }
    }

    func testTheApprovalSource() throws {
        has(try wired(["--approval-source", "ready"]), "FAIL the approval source: missing, where the app expects ready: Approving at this machine: there's no approval source at ~/.example-approver/approval-source.sh", count: 3)
        has(try wired(["--approval-source", "ready"], ["RK_APPROVAL_SOURCE_PATH": "\(home)/approvers/writable.sh"]), "FAIL the approval source: writable, where the app expects ready: Approving at this machine: the approval source at ~/approvers/writable.sh can be changed by users other than its owner")
        let old = ["RK_APPROVAL_SOURCE_PATH": "\(home)/approvers/old.sh"]
        has(try wired(["--approval-source", "ready"], old), "FAIL the approval source: old, where the app expects ready: Approving at this machine: the approval source at ~/approvers/old.sh is a different version from what Example Tool's release takes")
        has(try wired(["--approval-source", "old"], old), "ok the approval source: old")
    }

    func testTheNamesAndTheWords() throws {
        func judged(_ words: [String], names: String = "") throws -> [String] {
            var lines: [String] = []
            WiringCheck(scripts: "", expects: try WiringCheck.Expects(words), root: "", world: .made(), scratch: "") { ok, line in lines.append("\(ok ? "ok" : "FAIL") \(line)") }
                .judge(Approval.App(display: "Example Tool", tool: "example-tool", names: names, others: "example-tool-pro"))
            return lines
        }
        let words = try judged(["--approves", "release it now", "--refuses", "release\n\tExample Tool", "--refuses", "release example-tool-pro", "--approves", "release example tool"])
        has(words, "FAIL approves: \"release it now\" is refused: bin/release: the approving message doesn't name Example Tool as a word of its own", "FAIL refuses: \"release  Example Tool\" approves a release of Example Tool",
            "ok refuses: \"release example-tool-pro\"", "ok approves: \"release example tool\"", count: 4)
        XCTAssertEqual(try judged(["--names", "example-tool", "--other-apps", ""]), ["FAIL the app's names: Example Tool, example-tool, where the app expects example-tool", "FAIL the other apps' names: example-tool-pro, where the app expects none"])
        XCTAssertEqual(try judged(["--names", "example-tool, Example Tool"], names: " example-tool ,Example Tool,example-tool"), ["ok the app's names: example-tool, Example Tool"])
        // As bin/release gives them.
        has(try wired(["--names", "example-tool"], ["RK_APPROVAL_NAMES": " example-tool ,example-tool"]), "ok the app's names: example-tool", count: 3)
    }

    func testAnAppThatIsntWired() throws {
        try put("app/releasekit.conf", "colour=blue")
        let both = try wired(["--key-source", "none", "--approval-source", "missing"])
        has(both, "FAIL bin/package refuses the app's settings: bin/package: releasekit.conf: not a setting: colour=blue", "FAIL bin/release refuses the app's settings: bin/release: releasekit.conf: not a setting: colour=blue", count: 4)
        try put("app/releasekit.conf", "")
        has(try wired(["--key-source", "none"], ["RKT_TOOL_HERE": "other-tool"]), "FAIL bin/package refuses the app's settings: bin/package: RK_TOOL is 'other-tool' in the app's settings but 'example-tool' in install.app.sh", count: 2)
        has(try wired(["--approval-source", "none"], ["RKT_ENDS": "1"]), "FAIL bin/release ended, exit 3, before it sourced ReleaseKit's release-core.sh: bin/release: a stand-in that ends first", count: 1)
        try put("other/scripts/release-core.sh", "")
        has(try wired(["--approval-source", "missing"], ["RKT_KIT": "\(folder)/other/scripts"]), "FAIL bin/release sources the release-core.sh in \(folder)/other/scripts, not this copy's", "ok the approval source: missing")
        has(try wired(["--package", "bin/release", "--key-source", "none"]), "FAIL bin/release sources release-core.sh, not package-core.sh", count: 1)
        XCTAssertEqual(try wired(["--release", "bin/nothing", "--approval-source", "none"]), ["FAIL bin/nothing isn't there, in \(app)"])
        // Nothing read while settings load may reach 1Password or a keychain.
        for name in ["op", "security"] {
            XCTAssertEqual(try wired(["--key-source", "none", "--approval-source", "missing"], ["RKT_CALLS": name]), ["bin/package", "bin/release"].map { "FAIL \($0) ran \(name) while the app's settings loaded, which nothing there may do" })
        }
        XCTAssertEqual(read("hooks"), "")
        // Signing settings that don't load: a pin set to another file than the installer's.
        try put("app/install.app.sh", "RK_TOOL=example-tool\nRK_CERTIFICATE=a.cer")
        try put("app/bin/lib/app.sh", "RK_CERTIFICATE=b.cer")
        has(try wired(["--key-source", "none"]), "FAIL bin/package's signing settings don't load, exit 2: bin/package: RK_CERTIFICATE is 'b.cer'", count: 3)
    }

    func testTheTargets() throws {
        let words = ["--key-source", "none", "--names", "Example Tool, example-tool"], each = "each of bin/package's gates and package jobs is a .PHONY target"
        has(try wired(words, ["RKT_GATES": "syntax", "RKT_JOBS": "smoke-build"]), "ok \(each)")
        XCTAssertEqual(read("hooks.make"), "make\n", "one make for them all")
        // One whose words can't be read says so, and the other checks still run.
        let unread = try wired(words, ["RKT_GATES": "syntax", "RKT_NO_MAKE": "1"])
        has(unread, "FAIL what make reads in the Makefile couldn't be read, so no gate or package job was held to it", "ok the key source: none")
        XCTAssertEqual(unread.filter { $0.hasPrefix("FAIL") }.count, 1, "\(unread)")
        // Make prints the environment too, a value that is no UTF-8 in it.
        let bad = try wired(words, ["RKT_GATES": "syntax absent", "RKT_JOBS": "smoke-build plain-build listed-only", "RKT_ODD": "\u{1F511} made-up-secret\n# Files: made-up-secret"])
        has(bad, "FAIL no .PHONY target with a rule in the Makefile, so an earlier build's file could ship: absent, plain-build, listed-only")
        XCTAssertFalse(bad.joined().contains("made-up-secret"))
        XCTAssertEqual(read("hooks"), "", "make ran none of them")
        unlink("\(folder)/hooks.make")
        XCTAssertFalse(try wired(["--key-source", "none"], ["RKT_JOBS": "absent"]).joined().contains(".PHONY"), "without the names, as make wiring-check's second run has none")
        XCTAssertFalse(exists("hooks.make"), "and no make")
        unlink("\(app)/Makefile")
        XCTAssertNil(WiringCheck.unbuilt(["a"], Bytes("make: nothing\n".utf8)))
        XCTAssertNil(WiringCheck.unbuilt(["a"], []))
        XCTAssertEqual(WiringCheck.unbuilt(["a", "b", "c"], [0xFF] + Bytes("x = y\na: z\n# Files\na: z\n#  Phony target (prerequisite of .PHONY).\n\n# Not a target:\nb:\n#  commands to execute\n\nc:\n#  Phony target\n".utf8)), ["b", "c"])
    }

    func testItsWords() {
        for (words, why) in [(["--key-source", "maybe"], "--key-source takes own, none, missing, writable, old, no-command, ready, not 'maybe'"), (["--approval-source", "no-command"], "--approval-source takes own, none, missing, writable, old, ready, not 'no-command'"),
                             ([], "takes what the app expects: --key-source, --approval-source or its names"), (["--sandbox"], "takes what the app expects"), (["--names"], "--names takes a value"), (["--nope"], "unknown option '--nope'")] {
            refuses(why) { try WiringCheck.Expects(words) }
        }
    }

    /// By the kit's own script: a sandboxed HOME, gone after, that keeps the caller's sources, and how it ends.
    func testItsScript() throws {
        func run(_ words: String..., with more: [String: String] = [:]) throws -> Outcome {
            let answer = try XCTUnwrap(Programs.run("\(app)/vendor/ReleaseKit/scripts/wiring-check", words, environment: try given(["RK_PROGRAM_STORE": try store(root: "\(app)/vendor/ReleaseKit")].merging(more) { $1 }), in: folder))
            return Outcome(status: answer.status, out: RawText.decode(answer.out), err: RawText.decode(answer.said))
        }
        // With RKT_CHANGES, the second look finds one keychain more than the first.
        try put("security", "#!/bin/bash\necho \"\\\"$HOME/Library/Keychains/login.keychain-db\\\"\"\n[ -z \"${RKT_CHANGES:-}\" ] || { [ ! -e \"$RKT_CHANGES\" ] || echo other; : >\"$RKT_CHANGES\"; }")
        chmod("\(folder)/security", 0o755)
        let sources = ["RK_KEY_SOURCE_PATH": "\(home)/keys/plain.sh", "RK_APPROVAL_SOURCE_PATH": "\(home)/approvers/old.sh", "RKT_SEEN": "\(folder)/seen", "RK_GUARD_SECURITY": "\(folder)/security"]
        let sandboxed = try run("--sandbox", "--key-source", "ready", "--approval-source", "old", with: sources)
        XCTAssertEqual(sandboxed.status, 0, sandboxed.out + sandboxed.err)
        XCTAssertTrue(sandboxed.out.contains("ok    the key source: ready\n") && sandboxed.out.contains("ok    the approval source: old\n"), sandboxed.out)
        let seen = read("seen").trimmingCharacters(in: .newlines).components(separatedBy: "|")
        XCTAssertTrue(seen[0].hasPrefix("\(folder)/releasekit-wiring-check.") && seen[0].hasSuffix("/home") && seen[1] == "1", "\(seen)")
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder).contains { $0.hasPrefix("releasekit-wiring-check") })
        let changed = try run("--sandbox", "--key-source", "ready", "--approval-source", "old", with: sources.merging(["RKT_CHANGES": "\(folder)/changes"]) { $1 })
        XCTAssertTrue(changed.status == 1 && changed.err.contains("FAIL  this machine's keychain search list changed while the test ran"), changed.out + changed.err)
        let failed = try run("--key-source", "ready")
        XCTAssertTrue(failed.status == 1 && failed.out.contains("FAIL  the key source: none, where the app expects ready\n"), failed.out + failed.err)
        XCTAssertEqual(try run().status, 2)
        XCTAssertTrue(try run("--help").out.hasPrefix("Whether an app is wired to ReleaseKit"))
    }
}
