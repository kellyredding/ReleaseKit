import XCTest
@testable import ReleaseTools

/// An installed approval source, which one bash loads into itself (scripts/approval-source-load.sh): each
/// state that leaves, with its one line, and the list both sides hold to. Who could change the file is
/// SourceFile's.
final class ApprovalSourceTests: KitTestCase {
    /// Loads the source in a shell as release-core.sh has it, with these settings, and then says what it came to.
    private func loads(_ settings: [String: String], own: Bool = false) throws -> (said: String, err: String) {
        try? FileManager.default.removeItem(atPath: "\(folder)/sourced")
        let script = """
            set -euo pipefail
            rk_say() { :; }; rk_die() { exit 1; }; rk_usage_die() { exit 2; }
            . "$KIT/scripts/approval.sh"; . "$KIT/scripts/approval-source-load.sh"
            [ -z "${OWN:-}" ] || rk_approve() { :; }
            status=0 again=0
            rk_approval_source_load || status=$?
            rk_approval_source_load 2>/dev/null || again=$?
            [[ $- == *u* ]] || echo "set -u is gone"
            has() { declare -F "$1" >/dev/null && printf ' %s' "$1" || true; }
            echo "$RK_APPROVAL_SOURCE_STATE $status$again command=${RK_APPROVAL_SOURCE_COMMAND-unset}$(has rk_approve)$(has rk_app_option)$(has rk_approval_help)"
            echo "$PATH"
            """
        let environment = try environment(["RK_TOOL": "example-tool", "OWN": own ? "1" : ""].merging(settings) { $1 })
        let answer = try XCTUnwrap(Programs.run(try XCTUnwrap(Programs.find("bash", path: Repo.path)), ["-c", script], environment: environment, in: folder))
        XCTAssertEqual(answer.status, 0, RawText.decode(answer.said))
        path = RawText.decode(answer.out).components(separatedBy: "\n").dropFirst().first ?? ""
        return (RawText.decode(answer.out).components(separatedBy: "\n")[0], RawText.decode(answer.said))
    }
    private var path = ""
    private var sourced: Int { read("sourced").split(separator: "\n").count }

    /// One that says it was sourced, with LINES after its guard.
    @discardableResult
    private func source(_ name: String, guards: String = "", _ lines: String...) throws -> String {
        let all = ["declare -F rk_die rk_say rk_usage_die rk_refuse_unless_named rk_refuse_unrelayed rk_relay_help rk_app_name \(guards) >/dev/null || return 0", "echo it >>\"$R/sourced\""] + lines
        try write("\(folder)/\(name)", bytes: Bytes(all.map { $0 + "\n" }.joined().utf8))
        chmod("\(folder)/\(name)", 0o644)
        return "\(folder)/\(name)"
    }
    private let approves = "rk_approve() { :; }", option = "rk_app_option() { return 1; }", help = "rk_approval_help() { :; }"

    func testEachStateItLeaves() throws {
        let plain = try source("plain.sh", approves, option)
        for settings in [[:], ["RK_APPROVAL_SOURCE_PATH": ""]] {
            let none = try loads(settings)
            XCTAssertTrue(none.said == "none 11 command=unset" && none.err.isEmpty, "\(none)")
        }
        // Loaded once, however often it is asked, and the first of a list that is there.
        for path in [plain, "\(folder)/nothing.sh:\(plain)"] {
            let ready = try loads(["RK_APPROVAL_SOURCE_PATH": path])
            XCTAssertTrue(ready.said == "ready 00 command=unset rk_approve rk_app_option" && ready.err.isEmpty, "\(ready)")
            XCTAssertEqual(sourced, 1)
        }
        let missing = try loads(["RK_APPROVAL_SOURCE_PATH": "\(folder)/nothing.sh:\(folder)/either.sh"])
        XCTAssertEqual(missing.said, "missing 11 command=unset")
        XCTAssertEqual(missing.err, "Approving at this machine: there's no approval source at ~/nothing.sh\n")
        let own = try loads(["RK_APPROVAL_SOURCE_PATH": plain], own: true)
        XCTAssertTrue(own.said == "own 11 command=unset rk_approve" && own.err.isEmpty && sourced == 0, "\(own)")

        chmod(plain, 0o664)
        let writable = try loads(["RK_APPROVAL_SOURCE_PATH": plain])
        XCTAssertTrue(writable.said == "writable 11 command=unset" && sourced == 0, "\(writable)")
        XCTAssertEqual(writable.err, "Approving at this machine: the approval source at ~/plain.sh can be changed by users other than its owner, so it wasn't loaded; to load it, run: chmod go-w ~/plain.sh\n")

        // Too old or failing: nothing of it is left, and the app's own declaration is as it was.
        try source("guarded.sh", guards: "rk_from_a_later_release", approves, option)
        try source("fails.sh", "RK_APPROVAL_SOURCE_COMMAND=its-own", approves, option, help, "return 1")
        try source("halfway.sh", approves)
        for name in ["guarded", "fails", "halfway"] {
            let old = try loads(["RK_APPROVAL_SOURCE_PATH": "\(folder)/\(name).sh", "RK_DISPLAY_NAME": "Example Tool", "RK_APPROVAL_SOURCE_COMMAND": "from-the-app"])
            XCTAssertEqual(old.said, "old 11 command=from-the-app", name)
            XCTAssertEqual(old.err, "Approving at this machine: the approval source at ~/\(name).sh is a different version from what Example Tool's release takes; update whichever of the two is older\n")
        }
    }

    func testWhatItMayDoAndTheCommandItNeeds() throws {
        // A variable no one set, under the caller's set -u, and words of its own, which stay off stdout.
        let odd = try source("odd.sh", ": \"$never_set\"", "echo \"it talks\"", approves, option, help)
        let ready = try loads(["RK_APPROVAL_SOURCE_PATH": odd])
        XCTAssertTrue(ready.said == "ready 00 command=unset rk_approve rk_app_option rk_approval_help" && ready.err == "it talks\n", "\(ready)")

        // Only its own declaration counts, and it is ready without its command, which it checks itself.
        let full = try source("full.sh", "RK_APPROVAL_SOURCE_COMMAND=example-approver", approves, option)
        let given = ["RK_APPROVAL_SOURCE_PATH": full, "RK_APPROVAL_SOURCE_COMMAND": "from-the-app"]
        let alone = try loads(given)
        XCTAssertEqual(alone.said, "ready 00 command=example-approver rk_approve rk_app_option")
        XCTAssertEqual(alone.err, "Approving at this machine: the approval source at ~/full.sh needs example-approver, which isn't on PATH or in ~/.local/bin\n")
        for (place, more, after) in [(".local/bin", [:], "\(Repo.path):\(folder)/.local/bin"), ("tools", ["PATH": "\(folder)/tools:\(Repo.path)"], "\(folder)/tools:\(Repo.path)")] as [(String, [String: String], String)] {
            try write("\(folder)/\(place)/example-approver", "#!/bin/bash")
            chmod("\(folder)/\(place)/example-approver", 0o755)
            let found = try loads(given.merging(more) { $1 })
            XCTAssertTrue(found.err.isEmpty && path == after, "\(found) \(path)")
            try FileManager.default.removeItem(atPath: "\(folder)/\(place)")
        }
    }

    /// What scripts/approval.sh's own functions hand on, as a hook calls them: the app's names and the other apps',
    /// the key source's line, and a person's terminal or an agent's shell. What is answered is ApprovalTests'.
    func testWhatTheHooksCall() throws {
        try write("\(folder)/key-source.sh", "rk_key_source() { :; }; rk_key_done() { :; }; rk_key_source_possible() { :; }", "rk_key_source_help() { echo 'Signing asks the stand-in vault.'; echo 'never shown'; ${FAILS:-true}; }")
        chmod("\(folder)/key-source.sh", 0o644)
        func says(_ call: String, _ settings: [String: String] = [:]) throws -> (status: Int32, said: String) {
            let script = "set -euo pipefail; . \"$KIT/scripts/approval.sh\"; \(call); echo 'went on'"
            let run = try XCTUnwrap(Programs.run(try XCTUnwrap(Programs.find("bash", path: Repo.path)), ["-c", script], environment: try environment(["RK_TOOL": "ab"].merging(settings) { $1 }), in: folder))
            return (run.status, RawText.decode(run.out + run.said))
        }
        let other = ["RK_APPROVAL_OTHER_APPS": "ab-cd"], named = ["RK_APPROVAL_NAMES": "Q+, Sample Viewer", "RK_DISPLAY_NAME": "Example"]
        for (words, settings, holds) in [
            ("release ab", [:], "went on\n"), ("release ab cd", [:], "went on\n"), ("release ab cd", other, "the approving message names ab-cd, another app, not ab"),
            ("release q plus", named, "went on\n"), ("release Example", named, "doesn't name Q+ as a word"), ("release Example", ["RK_DISPLAY_NAME": "Example"], "went on\n"),
        ] as [(String, [String: String], String)] {
            let (status, said) = try says("rk_refuse_unless_named '\(words)' '\(words)'", settings)
            XCTAssertTrue(said.contains(holds) && status == (holds == "went on\n" ? 0 : 1), "\(words) \(settings) \(said)")
        }
        XCTAssertTrue(try says("rk_refuse_unless_named 'release ab' 'release it' 'message m-0001'").said.hasPrefix("bin/release: the quoted words don't name ab as a word of its own, though message m-0001 does"))

        // No yes is taken from an agent's shell, nor where no terminal is; a dry run asks for none.
        let agent = ["CLAUDECODE": "1"], source = ["RK_KEY_SOURCE_PATH": "\(folder)/key-source.sh"]
        XCTAssertTrue(try says("rk_confirm_at_terminal false 'An App' 1.2.3", agent) == (1, Approval.confirmed(dryRun: false, app: "An App", version: "1.2.3", agent: true, ask: nil).err))
        XCTAssertTrue(try says("rk_confirm_at_terminal false 'An App' 1.2.3 <<<yes") == (1, Approval.confirmed(dryRun: false, app: "An App", version: "1.2.3", agent: false, ask: nil).err))
        XCTAssertTrue(try says("rk_confirm_at_terminal true 'An App' 1.2.3", agent) == (0, "went on\n"))

        // The key source's own line, its first alone, after the kit's; none where it has none, or fails.
        let refusal = Approval.unrelayed(dryRun: false, app: "An App", forms: "--word W", agent: true, keySource: "").err, help = Approval.help(app: "An App", forms: "--word W", keySource: "")
        let line = "\nSigning asks the stand-in vault.\n"
        for (settings, after) in [(source, line), ([:], ""), (["RK_KEY_SOURCE_PATH": "\(folder)/nothing.sh"], ""), (source.merging(["FAILS": "false"]) { $1 }, "")] as [([String: String], String)] {
            XCTAssertTrue(try says("rk_refuse_unrelayed false 'An App' '--word W'", settings.merging(agent) { $1 }) == (1, refusal + after.dropFirst()), "\(settings)")
            XCTAssertTrue(try says("rk_relay_help 'An App' '--word W'", settings) == (0, help + after + "went on\n"), "\(settings)")
        }
        let own = "rk_key_source() { :; }; rk_key_source_help() { echo 'The app signs.'; }; "
        XCTAssertTrue(try says(own + "rk_relay_help 'An App' '--word W'") == (0, help + "\nThe app signs.\nwent on\n"))
        for (dryRun, settings) in [("true", agent), ("false", [:])] { XCTAssertTrue(try says("rk_refuse_unrelayed \(dryRun) 'An App' '--word W'", settings) == (0, "went on\n")) }
    }

    /// The list an approval source's own check reads, held to what there is and to the README.
    func testTheListBothSidesHoldTo() throws {
        func text(_ path: String) throws -> String { RawText.decode(try Files.read("\(Self.root)/\(path)")) }
        var names: [String: [String]] = [:]
        for line in try text("scripts/approval-source-api.sh").components(separatedBy: "\n") where line.hasPrefix("RK_APPROVAL_SOURCE_API_") {
            let parts = line.dropFirst("RK_APPROVAL_SOURCE_API_".count).dropLast().components(separatedBy: "=(")
            names[parts[0]] = parts[1].components(separatedBy: " ")
        }
        XCTAssertEqual(names.mapValues(\.count), ["CALLS": 7, "SLOTS": 3, "INPUTS": 3, "OUTPUTS": 2, "DECLARATIONS": 1])
        XCTAssertFalse(names["CALLS"]!.contains("rk_words_name_app") || names["CALLS"]!.contains("rk_refuse_unnamed"))
        let shell = try ["release-core", "approval", "settings"].map { "\n" + (try text("scripts/\($0).sh")) }.joined()
        for name in names["CALLS"]! { XCTAssertTrue(shell.contains("\n\(name)() {"), name) }
        let loader = try text("scripts/approval-source-load.sh"), release = try text("Sources/ReleaseTools/Release/Release.swift") + shell
        for name in names["SLOTS"]! + names["DECLARATIONS"]! { XCTAssertTrue(loader.contains(name), name) }
        for name in names["SLOTS"]! + names["INPUTS"]! + names["OUTPUTS"]! { XCTAssertTrue(release.contains(name), name) }

        let section = try XCTUnwrap(text("README.md").components(separatedBy: "\n### ").first { $0.hasPrefix("What an approval source and ReleaseKit hold each other to\n") })
        let quoted = section.components(separatedBy: "`").enumerated().filter { $0.offset % 2 == 1 }.compactMap { $0.element.split(whereSeparator: { !($0.isLetter || $0 == "_") }).first.map(String.init) }
        XCTAssertEqual(Set(quoted.filter { $0.hasPrefix("rk_") || $0.hasPrefix("RK_") }), Set(names.values.flatMap { $0 }))
    }
}
