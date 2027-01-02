import XCTest
@testable import ReleaseTools

/// How an app's own shell asks for a key, which stays bash, as a key source and its FETCH are: the 1Password wait
/// (scripts/op-ask.sh), the loader of a key source (key-source-load.sh) and what asks through them both
/// (signing-env.sh). One bash runs many cases, each in a fork of its own, under each bash an app may have.
final class KeyAskingTests: KitTestCase {
    private struct Case { var name: String, lines: String }
    private struct Ran { var status = "", out = "", err = "" }

    /// What each case came to, by its name. SETUP is read before every one; `date` and `sleep` are a clock of its own.
    private func each(_ setup: String, _ cases: [Case], _ more: [String: String] = [:], _ look: (String, [String: Ran]) -> Void) throws {
        for bash in AppHalfTests.shells {
            let place = "\(folder)/cases"
            try? FileManager.default.removeItem(atPath: place)
            try FileManager.default.createDirectory(atPath: "\(place)/tmp", withIntermediateDirectories: true)
            var script = "clock=0 slept=''\ndate() { echo \"$clock\"; }\nsleep() { slept+=\"$1 \"; clock=$((clock + ${1%%.*})); }\n\(setup)\n"
            for (at, each) in cases.enumerated() { script += "( \(each.lines)\n) >\"$C/\(at).out\" 2>\"$C/\(at).err\" </dev/null; echo \"$?\" >\"$C/\(at).status\"\n" }
            try write("\(place)/script", script)
            // The system's own folders alone, where there is no op: a case without its stand-in would reach a real one.
            let path = "/usr/bin:/bin:/usr/sbin:/sbin"
            guard Programs.find("op", path: path) == nil else { return XCTFail("there is an op in \(path), which no test may reach") }
            let answer = try XCTUnwrap(Programs.run(bash, ["\(place)/script"], environment: try environment(["C": place, "PATH": path, "TMPDIR": "\(place)/tmp", "S": "\(Self.root)/scripts"].merging(more) { $1 }), in: folder))
            XCTAssertEqual(answer.status, 0, "\(bash): \(RawText.decode(answer.said))")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "\(place)/tmp"), [], bash)
            func text(_ path: String) -> String { (try? Files.read("\(place)/\(path)")).map { RawText.decode($0) } ?? "none" }
            look(bash, Dictionary(uniqueKeysWithValues: cases.enumerated().map { ($1.name, Ran(status: Files.trimmed(text("\($0).status")), out: text("\($0).out"), err: text("\($0).err"))) }))
        }
    }

    // MARK: - The wait

    private static let notYet = "[ERROR] not yet", approve = "Approve the 1Password prompt to sign sample-tool (op said: [ERROR] not yet)\n"
    private static func waiting(_ words: String = "2 minutes") -> String { "Waiting up to \(words) for it; Ctrl-C stops.\n" }

    func testTheWait() throws {
        struct Row { var name: String, answers: [String], settings = "", stop = "", result: String, asks: Int, slept = "", says = "", stops = 0 }
        let (no, both) = (Self.notYet, Self.approve + Self.waiting())
        var rows = [
            Row(name: "at once", answers: ["ok"], result: "0  ", asks: 1),
            Row(name: "after two", answers: [no, no, "ok"], result: "0  ", asks: 3, slept: "3 3 ", says: both),
            // At 0, 3, … 120, and none cut short.
            Row(name: "never", answers: [no], result: "1 never \(no)", asks: 41, slept: String(repeating: "3 ", count: 40), says: both),
            Row(name: "no op", answers: ["missing"], stop: "no", result: "1 missing ", asks: 1),
            Row(name: "stopped", answers: [no], stop: "yes", result: "1 stopped \(no)", asks: 1, stops: 1),
            Row(name: "not stopped", answers: [no], settings: "RK_OP_TRIES=2", stop: "no", result: "1 never \(no)", asks: 2, slept: "3 ", says: both, stops: 2),
            Row(name: "no clock", answers: [no], settings: "date() { return 1; }", result: "1 never \(no)", asks: 1, says: Self.approve),
            Row(name: "a clock that says nothing", answers: [no], settings: "date() { echo; }", result: "1 never \(no)", asks: 1, says: Self.approve),
            Row(name: "a clock set back", answers: [no], settings: "clock=900; RK_OP_TRIES=3; sleep() { slept+=\"$1 \"; clock=0; }", result: "1 never \(no)", asks: 3, slept: "3 3 ", says: both),
            Row(name: "a long pause", answers: [no], settings: "RK_OP_WAIT=5 RK_OP_PAUSE=30", result: "1 never \(no)", asks: 2, slept: "5 ", says: Self.approve + Self.waiting("5 seconds")),
            Row(name: "a part of a second", answers: [no], settings: "RK_OP_TRIES=3 RK_OP_PAUSE=0.5", result: "1 never \(no)", asks: 3, slept: "0.5 0.5 ", says: both),
            // One that takes its time is never cut short, and the wait is over by the clock and not by a count.
            Row(name: "slow asks", answers: [no], settings: "takes=1 RK_OP_WAIT=3 RK_OP_PAUSE=0", result: "1 never \(no)", asks: 3, slept: "0 0 ", says: Self.approve + Self.waiting("3 seconds")),
            Row(name: "an ask past the wait", answers: [no], settings: "takes=2 RK_OP_WAIT=1", result: "1 never \(no)", asks: 1, says: Self.approve),
            Row(name: "90", answers: [no], settings: "RK_OP_TRIES=2 RK_OP_WAIT=90", result: "1 never \(no)", asks: 2, slept: "3 ", says: Self.approve + Self.waiting("90 seconds")),
            Row(name: "60", answers: [no], settings: "RK_OP_TRIES=2 RK_OP_WAIT=060", result: "1 never \(no)", asks: 2, slept: "3 ", says: Self.approve + Self.waiting("1 minute")),
        ]
        for tries in ["1", "01"] { rows.append(Row(name: "tries \(tries)", answers: [no], settings: "RK_OP_TRIES=\(tries)", result: "1 never \(no)", asks: 1, says: Self.approve)) }
        for tries in ["0", "abc", "''"] { rows.append(Row(name: "tries \(tries)", answers: [no], settings: "RK_OP_TRIES=\(tries) RK_OP_WAIT=6", result: "1 never \(no)", asks: 3, slept: "3 3 ", says: Self.approve + Self.waiting("6 seconds"))) }
        for pause in ["''", "abc", "1.5.2"] { rows.append(Row(name: "pause \(pause)", answers: [no], settings: "RK_OP_WAIT=6 RK_OP_PAUSE=\(pause)", result: "1 never \(no)", asks: 3, slept: "3 3 ", says: Self.approve + Self.waiting("6 seconds"))) }
        for wait in ["", "0", "-5", "abc", "1.5"] {
            let bad = "The signing wait \"\(wait)\" isn't a number of seconds; waiting the default 2 minutes.\n"
            rows.append(Row(name: "wait '\(wait)'", answers: [no], settings: "RK_OP_TRIES=2 RK_OP_WAIT='\(wait)'", result: "1 never \(no)", asks: 2, slept: "3 ", says: bad + both))
            rows.append(Row(name: "wait '\(wait)' at once", answers: ["ok"], settings: "RK_OP_WAIT='\(wait)'", result: "0  ", asks: 1, says: bad))
        }
        // What no approval changes ends it at once, and STOP is never asked of it.
        let out = "[ERROR] 2026/01/02 03:04:05 You are not currently signed in. Please run `op signin --help` for instructions"
        for (ended, said) in [("signedout", out), ("signedout", "[ERROR] You are not currently signed in this account"), ("signedout", "[ERROR] the example.1password.com account is not signed in"),
                              ("noaccount", "[ERROR] no account found for filter example.1password.com"), ("noitem", "[ERROR] could not read secret: \"Item\" isn't an item in the \"Vault\" vault."), ("noitem", "[ERROR] \"Item\" isn't an item in any vault.")] {
            rows.append(Row(name: said, answers: [said], stop: "yes", result: "1 \(ended) \(said)", asks: 1))
        }
        rows.append(Row(name: "signed out on the way", answers: [no, no, out, no], stop: "no", result: "1 signedout \(out)", asks: 3, slept: "3 3 ", says: both, stops: 2))

        let setup = """
            . "$S/op-ask.sh"
            fetch() {
              asked=$((asked + 1)) clock=$((clock + ${takes:-0}))
              case "$asked $(cd "$TMPDIR" && echo *)" in "1 releasekit-op."*) ;; "1 "*) echo "its errors are nowhere" >&3 ;; esac
              echo "its own output"
              [ "$asked" -le "${#answers[@]}" ] || asked_as=1
              local line="${answers[asked_as ? ${#answers[@]} - 1 : asked - 1]}"
              [ "$line" != ok ] || return 0
              if [ "$line" = missing ]; then no-such-op read || return; fi
              printf '%s\\n' "an earlier line" "$line" >&2
              return 1
            }
            stop() { stops=$((stops + 1)); [ "$1" = "${answers[0]}" ] && [ "$stopping" = yes ]; }
            asks() { asked=0 asked_as=0 stops=0 status=0; rk_op_ask sample-tool fetch ${stopping:+stop} || status=$?; echo "$status $RK_OP_ENDED $RK_OP_ERROR|$asked|$slept|$stops"; }
            """
        func quoted(_ text: String) -> String { "'\(text.replacingOccurrences(of: "'", with: "'\\''"))'" }
        let cases = rows.flatMap { row in
            ["", "set -euo pipefail; "].map { strict in
                Case(name: strict + row.name, lines: "\(strict)exec 3>&1; stopping=\(row.stop) answers=(\(row.answers.map(quoted).joined(separator: " "))); \(row.settings)\nasks")
            }
        }
        try each(setup, cases) { bash, ran in
            for row in rows {
                for strict in ["", "set -euo pipefail; "] {
                    let found = ran[strict + row.name]!, name = "\(bash) \(strict)\(row.name)"
                    if row.name == "no op" {
                        XCTAssertTrue(found.out.hasPrefix("1 missing ") && found.out.hasSuffix(": no-such-op: command not found|1||0\n") && found.err.isEmpty, "\(name): \(found)")
                        continue
                    }
                    XCTAssertEqual(found.out, "\(row.result)|\(row.asks)|\(row.slept)|\(row.stops)\n", name)
                    XCTAssertEqual(found.err, row.says, name)
                }
            }
        }
    }

    func testItsLastLinesAndWhatItLeavesAlone() throws {
        let advice = "Check that the 1Password app is running and unlocked, with its command-line integration on, then run it again."
        let nothing = "so no approval can provide what sample-tool needs. op said: [ERROR] out\n"
        let ends = ["signedout": "Nothing was signed: 1Password's CLI isn't signed in at this machine, \(nothing)\(advice)\n", "noaccount": "Nothing was signed: the 1Password account this app names isn't on this machine, \(nothing)",
                    "noitem": "Nothing was signed: the item this app names isn't in 1Password, \(nothing)", "missing": "Nothing was signed: 1Password's CLI (op) isn't installed at this machine, so nothing can provide what sample-tool needs.\n",
                    "never": "1Password never provided what sample-tool needs. Last error from op: [ERROR] out\n", "stopped": "", "''": ""]
        let state = """
            state() { printf '%s|%s' "$-" "$(trap -p)"; }; fetch() { return 1; }; trap 'echo usr1' USR1; before="$(state)"
            for call in rk_op_bound rk_op_now "rk_op_left 0 120" "rk_op_pause 0 1" "rk_op_wait_words 90" "rk_op_say_waiting 120" "rk_op_say_bad_wait x" "rk_op_say_ended x" "rk_op_sleep 0" "rk_op_signed_out x" \\
              "rk_op_ended_by x" "rk_op_ask x fetch"; do $call >/dev/null 2>&1 || true; [ "$(state)" = "$before" ] || echo "changed by $call"; done
            """
        // Names a local of the wait's could hide from FETCH, which runs in its shell.
        let hidden = ["label", "fetch", "stop", "errors", "start", "asks", "cap", "remaining", "bounded", "reading", "count", "unit", "status"]
        var cases = ends.keys.map { Case(name: $0, lines: "set -u; . \"$S/op-ask.sh\"; RK_OP_ENDED=\($0) RK_OP_ERROR='[ERROR] out'; rk_op_say_ended sample-tool") }
        cases += [Case(name: "none asked", lines: "set -u; . \"$S/op-ask.sh\"; rk_op_say_ended sample-tool; echo \"$RK_OP_SIGN_IN_ADVICE\""),
                  Case(name: "plain", lines: ". \"$S/op-ask.sh\"; \(state)"), Case(name: "strict", lines: "set -euo pipefail; . \"$S/op-ask.sh\"; \(state)"),
                  Case(name: "hides", lines: ". \"$S/op-ask.sh\"; \(hidden.map { "\($0)=caller" }.joined(separator: " ")); sees() { echo \"\(hidden.map { "$\($0)" }.joined(separator: " "))\" >&3; }; rk_op_ask x sees 3>&1"),
                  Case(name: "adds", lines: """
                    names='' name='' before="$(declare -F)"; names=" $(compgen -v | tr '\\n' ' ')"; . "$S/op-ask.sh"
                    for name in $(compgen -A function rk_op_); do unset -f "$name"; done; [ "$(declare -F)" = "$before" ] || echo "a function"
                    for name in $(compgen -v); do case "$name" in RK_OP_* | rk_op_* | _ | BASH_* | PIPESTATUS) ;; *) [[ "$names" == *" $name "* ]] || echo "$name" ;; esac; done
                    """),
                  // Every tool a program, by the real clock.
                  Case(name: "real", lines: "unset -f date sleep; . \"$S/op-ask.sh\"; asked=0; fetch() { asked=$((asked + 1)); [ \"$asked\" = 1 ] || return 0; echo '[ERROR] not yet' >&2; return 1; }; RK_OP_WAIT=3600 RK_OP_PAUSE=0; rk_op_ask sample-tool fetch; echo \"$? $asked\"")]
        try each("", cases) { bash, ran in
            for (ended, says) in ends { XCTAssertTrue(ran[ended]!.err == says && ran[ended]!.status == "0", "\(bash) \(ended): \(ran[ended]!)") }
            XCTAssertTrue(ran["none asked"]!.err.isEmpty && ran["none asked"]!.out == "\(advice)\n", bash)
            for name in ["plain", "strict", "adds"] { XCTAssertTrue(ran[name]!.out.isEmpty && ran[name]!.err.isEmpty && ran[name]!.status == "0", "\(bash) \(name): \(ran[name]!)") }
            XCTAssertEqual(ran["hides"]!.out, hidden.map { _ in "caller" }.joined(separator: " ") + "\n", bash)
            XCTAssertTrue(ran["real"]!.out == "0 2\n" && ran["real"]!.err == Self.approve + Self.waiting("60 minutes"), "\(bash): \(ran["real"]!)")
        }
    }

    private static func matches(_ pattern: String, _ text: String) -> [String] {
        let whole = text as NSString
        return try! NSRegularExpression(pattern: pattern, options: .anchorsMatchLines).matches(in: text, range: NSRange(location: 0, length: whole.length)).map { whole.substring(with: $0.range(at: 1)) }
    }
    private func text(_ path: String) throws -> String { RawText.decode(try Files.read("\(Self.root)/\(path)")) }

    /// An app's script sources it, and a key source is built against it, so its names are its own.
    func testItsRulesAsWritten() throws {
        let wait = try text("scripts/op-ask.sh"), code = wait.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }.joined(separator: "\n")
        func own(_ name: String) -> Bool { name.hasPrefix("rk_op_") || name.hasPrefix("RK_OP_") }
        for (what, pattern, text) in [("names", #"(?<![A-Za-z0-9_])((?:rk|RK)_[A-Za-z0-9_]*)"#, wait), ("locals", #"^\s*local\s+([A-Za-z_]\w*)"#, code), ("assigned", #"(?:^|[\s;(])([A-Za-z_]\w*)="#, code)] {
            let found = Self.matches(pattern, text)
            XCTAssertTrue(found.count > 5 && found.allSatisfy(own), "\(what): \(found.filter { !own($0) })")
        }
        XCTAssertEqual(Self.matches(#"([A-Za-z0-9_]+(?:rk_op_|RK_OP_)\w*)"#, wait), [])
        let has = Set(Self.matches(#"\b((?:rk_op_|RK_OP_)\w+)\b"#, wait))
        let scripts = try FileManager.default.contentsOfDirectory(atPath: "\(Self.root)/scripts").map { try text("scripts/\($0)") }.joined(separator: "\n")
        XCTAssertEqual(Set(Self.matches(#"\b((?:rk_op_|RK_OP_)\w+)\b"#, scripts)).subtracting(has), ["RK_OP_WAIT_TRIES"])
        // No script gives a program a password as an argument, which every program on the machine can read.
        let shown = scripts.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") && $0.range(of: #"pass:[$"]|"password=|-(store|key)pass [^ ]"#, options: .regularExpression) != nil }
        XCTAssertEqual(shown, [])
    }

    /// What a key source's own check reads: every name on the list is there, and the README lists the same.
    func testTheListBothSidesHoldTo() throws {
        var names: [String: [String]] = [:]
        for part in try text("scripts/key-source-api.sh").components(separatedBy: "\nRK_KEY_SOURCE_API_").dropFirst() {
            let parts = part.components(separatedBy: "=(")
            names[parts[0]] = Names.words(parts[1].components(separatedBy: ")")[0])
        }
        XCTAssertEqual(names.mapValues(\.count), ["CALLS": 11, "WAIT": 6, "SETTINGS": 3, "SLOTS": 5, "ANSWERS": 4, "HOOKS": 0])
        let shell = try ["op-ask", "signing-env", "key-source-load"].map { "\n" + (try text("scripts/\($0).sh")) }.joined()
        for name in names["CALLS"]! { XCTAssertTrue(shell.contains("\n\(name)() {"), name) }
        for name in names.values.flatMap({ $0 }) { XCTAssertTrue(shell.contains(name), name) }
        XCTAssertTrue(VendoredPaths.all.contains { "scripts/key-source-api.sh".hasPrefix($0) })
        let section = try XCTUnwrap(text("README.md").components(separatedBy: "\n### ").first { $0.hasPrefix("The 1Password wait, for a key source\n") })
        let quoted = section.components(separatedBy: "`").enumerated().filter { $0.offset % 2 == 1 }.flatMap { Self.matches(#"\b((?:rk|RK)_\w+)\b"#, $0.element) }
        XCTAssertEqual(Set(quoted), Set(names.values.flatMap { $0 }))
    }

    // MARK: - An installed key source

    /// One that is ready, as another app's installs, with LINES after its slots.
    @discardableResult
    private func source(_ name: String, guards: String = "", slots: String = "rk_key_source rk_key_done rk_key_source_possible", _ lines: String...) throws -> String {
        let all = ["declare -F rk_op_ask rk_op_say_ended rk_signing_at_machine \(guards) >/dev/null || return 0", "echo sourced >>\"$C/sourced.$BASHPID$$\""] + slots.words.map { "\($0)() { echo \"$FUNCNAME $*\" >&2; }" } + lines
        try write("\(folder)/installed/\(name)", all.joined(separator: "\n"))
        chmod("\(folder)/installed/\(name)", 0o644)
        return "\(folder)/installed/\(name)"
    }
    private let at = "Signing at this machine: the key source at ~/installed/"

    func testTheStatesALoadLeaves() throws {
        let plain = try source("plain.sh"), command = "RK_KEY_SOURCE_COMMAND=example-signer RK_KEY_SOURCE_NAME='the signer'"
        try source("full.sh", command, "rk_key_source_way() { :; }; rk_key_source_help() { :; }")
        try source("here.sh", "RK_KEY_SOURCE_COMMAND=tool-here")
        try source("guarded.sh", guards: "rk_from_a_later_release", command)
        try source("hooked.sh", guards: "rk_op_hook")
        try source("short.sh", slots: "rk_key_source rk_key_done", command)
        try source("fails.sh", command, "rk_key_source_way() { :; }", "return 3")
        try source("odd.sh", ": \"$never_set\"", "echo 'it talks'")
        chmod(try source("writable.sh", command), 0o664)
        try FileManager.default.createSymbolicLink(atPath: "\(folder)/installed/linked.sh", withDestinationPath: "writable.sh")
        try source("open/its.sh")
        chmod("\(folder)/installed/open", 0o777)
        for (place, name) in [(".local/bin", "example-signer"), ("tools", "tool-here"), (".local/bin", "op")] {
            try write("\(folder)/\(place)/\(name)", "#!/bin/sh")
            chmod("\(folder)/\(place)/\(name)", 0o755)
        }
        let lacks = " doesn't define what Example Tool's signing needs; install it again\n"
        let rows: [(name: String, lines: String, state: String, says: String)] = [
            ("none", "unset RK_KEY_SOURCE_PATH", "none 11 command=unset name=unset", ""), ("an empty path", "RK_KEY_SOURCE_PATH=", "none 11 command=unset name=unset", ""),
            ("missing", "RK_KEY_SOURCE_PATH=$I/gone.sh:$I/either.sh", "missing 11 command=unset name=unset", ""),
            ("ready", "RK_KEY_SOURCE_PATH=$I/plain.sh", "ready 00 command=unset name=unset rk_key_source rk_key_done rk_key_source_possible", ""),
            ("the second", "RK_KEY_SOURCE_PATH=$I/gone.sh::$I/plain.sh:$I/full.sh", "ready 00 command=unset name=unset rk_key_source rk_key_done rk_key_source_possible", ""),
            ("the first of two", "RK_KEY_SOURCE_PATH=$I/plain.sh:$I/guarded.sh", "ready 00 command=unset name=unset rk_key_source rk_key_done rk_key_source_possible", ""),
            ("all of it", "RK_KEY_SOURCE_PATH=$I/full.sh", "ready 00 command=example-signer name=the signer rk_key_source rk_key_done rk_key_source_possible rk_key_source_way rk_key_source_help last", ""),
            ("a command on PATH", "PATH=\"$R/tools:$PATH\" RK_KEY_SOURCE_PATH=$I/here.sh", "ready 00 command=tool-here name=unset rk_key_source rk_key_done rk_key_source_possible", ""),
            ("no command", "HOME=/nowhere RK_KEY_SOURCE_COMMAND=theirs RK_KEY_SOURCE_PATH=$I/full.sh", "no-command 11 command=theirs name=unset", "Signing at this machine: the key source at \(folder)/installed/full.sh needs example-signer, which isn't on PATH or in ~/.local/bin\n"),
            ("later", "RK_KEY_SOURCE_PATH=$I/gone.sh:$I/guarded.sh RK_KEY_SOURCE_NAME=theirs", "old 11 command=unset name=theirs", "\(at)guarded.sh\(lacks)"),
            ("one before 0.10", "RK_KEY_SOURCE_PATH=$I/hooked.sh", "old 11 command=unset name=unset", "\(at)hooked.sh\(lacks)"),
            ("short of a slot", "RK_KEY_SOURCE_PATH=$I/short.sh", "old 11 command=unset name=unset", "\(at)short.sh\(lacks)"),
            ("failing", "RK_KEY_SOURCE_PATH=$I/fails.sh RK_KEY_SOURCE_COMMAND=theirs", "old 11 command=theirs name=unset", "\(at)fails.sh\(lacks)"),
            ("odd", "RK_KEY_SOURCE_PATH=$I/odd.sh", "ready 00 command=unset name=unset rk_key_source rk_key_done rk_key_source_possible", "it talks\n"),
            ("writable", "RK_KEY_SOURCE_PATH=$I/writable.sh", "writable 11 command=unset name=unset", "\(at)writable.sh can be changed by users other than its owner, so it wasn't loaded; to load it, run: chmod go-w ~/installed/writable.sh\n"),
            ("a link to one", "RK_KEY_SOURCE_PATH=$I/linked.sh", "writable 11 command=unset name=unset", "\(at)linked.sh can be changed by users other than its owner, so it wasn't loaded; to load it, run: chmod go-w ~/installed/linked.sh\n"),
            ("in such a folder", "RK_KEY_SOURCE_PATH=$I/open/its.sh", "writable 11 command=unset name=unset", "\(at)open/its.sh is in ~/installed/open, which users other than its owner can change, so it wasn't loaded; to load it, run: chmod go-w ~/installed/open\n"),
        ] + ["rk_key_source", "rk_key_done", "rk_key_source_possible", "rk_key_source_way", "rk_key_source_help"].map { ("own \($0)", "\($0)() { :; }; RK_KEY_SOURCE_PATH=$I/plain.sh", "own 11 command=unset name=unset \($0)", "") }
        // As an app's script has them, under its set -euo pipefail. The file is read where it may be, and once.
        let setup = """
            set -euo pipefail
            RK_DISPLAY_NAME='Example Tool' I="$R/installed" rkse_settled=yes; . "$S/signing-env.sh"; rk_program_ask source-file x y /dev/null || true
            loads() {
              local status=0 again=0 name had="$PATH"
              rk_key_source_load || status=$?
              rk_key_source_load || again=$?
              [[ $- == *u* && $- == *e* ]] || echo "the options are gone"
              printf '%s' "$RK_KEY_SOURCE_STATE $status$again command=${RK_KEY_SOURCE_COMMAND-unset} name=${RK_KEY_SOURCE_NAME-unset}"
              for name in rk_key_source rk_key_done rk_key_source_possible rk_key_source_way rk_key_source_help; do ! declare -F "$name" >/dev/null || printf ' %s' "$name"; done
              [ "$PATH" = "$had" ] || { [ "$PATH" = "$had:$HOME/.local/bin" ] && printf ' last'; }
              echo
              cat "$C"/sourced.* 2>/dev/null || true; rm -f "${C:?}"/sourced.*
            }
            """
        XCTAssertFalse(plain.isEmpty)
        try each(setup, rows.map { Case(name: $0.name, lines: "\($0.lines)\nloads") }) { bash, ran in
            for row in rows {
                let found = ran[row.name]!, sourced = ["ready", "old", "no-command"].contains(String(row.state.prefix { $0 != " " })) && !["later", "one before 0.10"].contains(row.name)
                XCTAssertEqual(found.out, "\(row.state)\n\(sourced ? "sourced\n" : "")", "\(bash) \(row.name)")
                XCTAssertEqual(found.err, row.says, "\(bash) \(row.name)")
            }
        }
    }

    /// Each way a key source says something of itself: whether it could, which way, and its help.
    func testWhatAKeySourceSays() throws {
        let setup = """
            rkse_settled=yes; . "$S/signing-env.sh"
            does() { rk_key_source_possible() { eval "$1"; }; }
            takes() { if rk_key_source_can_take "$1"; then echo yes; else echo no; fi; }
            says() { [ -z "${strict:-}" ] || set -e; "$@"; case "$-" in *e*) echo "e on" ;; *) echo "e off" ;; esac; }
            """
        let rows: [(name: String, lines: String, out: String, err: String)] = [
            ("could", "rk_key_source_possible() { [ \"$1\" = a-signing ]; }; takes a-signing; takes another", "yes\nno\n", ""),
            ("could not", "rk_key_source_possible() { return 1; }; takes x", "no\n", ""), ("says something", "rk_key_source_possible() { echo well; }; takes x", "no\n", ""),
            ("says it on stderr", "rk_key_source_possible() { echo well >&2; }; takes x", "no\n", ""), ("no such slot", "rk_key_source() { :; }; takes x", "no\n", ""), ("no source", "takes x", "no\n", ""),
            // A command of it that fails partway ends it, whatever it goes on to say, where its caller asks it bare.
            ("fails partway", "rk_key_source_possible() { false; :; }; rk_key_source_can_take x; echo \"$?\"", "1\n", ""), ("fails partway, strict", "set -e; rk_key_source_possible() { false; :; }; rk_key_source_can_take x; echo went on", "", ""),
            ("gives set -e back", "set -e; rk_key_source_possible() { :; }; rk_key_source_can_take x && echo took; echo \"${-//[!e]/}\"; set +e; rk_key_source_possible() { return 1; }; rk_key_source_can_take x; echo \"$? ${-//[!e]/}\"", "took\ne\n1 \n", ""),
            ("leaves the shell alone", "trap 'echo usr1' USR1; for name in full short; do for strict in + -; do set ${strict}e ${strict}u; was=\"$- $(trap -p)\"; unset RK_KEY_SOURCE_STATE; RK_KEY_SOURCE_PATH=\"$R/installed/$name.sh\"; rk_key_source_load 2>/dev/null || true; rk_key_source_can_take x || true; [ \"$- $(trap -p)\" = \"$was\" ] && echo \"$name as it was\"; unset -f $(compgen -A function rk_key_source_possible) rk_key_source rk_key_done; done; done",
             "full as it was\nfull as it was\nshort as it was\nshort as it was\n", ""),
            ("the way", "rk_key_source_way() { echo \"$2 by $1\"; echo more; }; says rk_key_source_say_way a b", "e off\n", "b by a\n"),
            ("the way, strict", "strict=1; rk_key_source_way() { echo \"$2 by $1\"; }; says rk_key_source_say_way a b", "e on\n", "b by a\n"),
            ("a way that fails", "rk_key_source_way() { echo a line; false; echo b; }; says rk_key_source_say_way a b", "e off\n", ""),
            ("a way that says nothing", "rk_key_source_way() { :; }; says rk_key_source_say_way a b", "e off\n", ""), ("no way", "says rk_key_source_say_way a b", "e off\n", ""),
            ("its help", "rk_key_source_help() { echo 'a line'; echo more; echo noise >&2; }; says rk_key_source_help_line", "a line\ne off\n", ""),
            ("help that fails", "strict=1; rk_key_source_help() { echo a; false; }; says rk_key_source_help_line", "e on\n", ""), ("no help", "says rk_key_source_help_line", "e off\n", ""),
        ]
        try source("full.sh")
        try source("short.sh", slots: "rk_key_source rk_key_done")
        try each(setup, rows.map { Case(name: $0.name, lines: $0.lines) }) { bash, ran in
            for row in rows { XCTAssertTrue(ran[row.name]!.out == row.out && ran[row.name]!.err == row.err, "\(bash) \(row.name): \(ran[row.name]!)") }
        }
    }

    // MARK: - Getting the key

    /// One that stands ready to take a signing, as the README's rule has every key source do, over the kit's wait.
    private let ready = """
        rk_key_source_possible() { [ -n "${able:-}" ]; }
        rk_key_done() { echo "heard: $*" >&2; }
        ready_stop() { return 0; }
        rk_key_source() {
          local RK_OP_WAIT="${RK_SIGNING_WAIT-120}" RK_OP_TRIES="${RK_SIGNING_TRIES-}" RK_OP_PAUSE="${RK_SIGNING_PAUSE-}"
          if [ -z "${able:-}" ]; then
            if rk_op_ask "$2" "$4"; then RK_KEY_VIA=local; return 0; fi
            rk_op_say_ended "$2"; return 3
          fi
          if rk_op_ask "$2" "$4" ready_stop; then RK_KEY_VIA=local; return 0; fi
          echo "$2 goes to the stand-in signer" >&2
          echo "its p12" >"$5"; RK_KEY_VIA=remote RK_KEY_PASSWORD='the far password'
        }
        """

    func testGettingTheKey() throws {
        let both = Self.approve + Self.waiting(), out = "[ERROR] You are not currently signed in."
        let gaveUp = "1Password never provided what sample-tool needs. Last error from op: [ERROR] not yet\n"
        let signedOut = "Nothing was signed: 1Password's CLI isn't signed in at this machine, so no approval can provide what sample-tool needs. op said: \(out)\nCheck that the 1Password app is running and unlocked, with its command-line integration on, then run it again.\n"
        let got = "local|the near password||a p12\n", far = "remote||the far password|its p12\n"
        let op = "read --account example.1password.com --out-file FILE --force op://Vault/Item/signing/p12\nread --account example.1password.com --no-newline op://Vault/Item/password\n"
        let rows: [(name: String, lines: String, status: String, out: String, err: String, asks: String?)] = [
            ("from 1Password", "gives=1", "0", got, "", op),
            ("after two asks", "gives=3", "0", got, both, nil),
            ("giving up", "RK_SIGNING_TRIES=2", "1", "", both + gaveUp, nil),
            ("by the time it says", "RK_SIGNING_WAIT=6 RK_SIGNING_PAUSE=5", "1", "", Self.approve + Self.waiting("6 seconds") + gaveUp, nil),
            ("no advice of the app's", "RK_SIGNING_TRIES=1; rk_fetch_failed() { echo 'a tip' >&2; }; rk_op_hook() { echo 'a tip' >&2; }", "1", "", Self.approve + gaveUp, nil),
            ("signed out", "op_says='\(out)'", "1", "", signedOut, nil),
            ("no op", "unset -f op", "1", "", "Nothing was signed: 1Password's CLI (op) isn't installed at this machine, so nothing can provide what sample-tool needs.\n", nil),
            ("its password alone failing", "RK_SIGNING_TRIES=1 no_password=1", "1", "", Self.approve + gaveUp, nil),
            // The app's own hook.
            ("a remote key", "rk_key_source_way() { echo \"$2's key comes from afar\"; }; rk_key_source() { printf '%s;' \"$@\" >&2; echo >&2; echo 'its p12' >\"$5\"; RK_KEY_VIA=remote RK_KEY_PASSWORD='the far password'; }", "0", far,
             "sample-tool's key comes from afar\na-signing;sample-tool;what it is;rkse_fetch;FILE;\n", ""),
            ("a local key", "gives=1; rk_key_source() { rk_signing_at_machine \"$2\" \"$4\"; RK_KEY_VIA=local; }", "0", got, "", op),
            ("its own status", "rk_key_source() { return 4; }", "4", "", "", ""),
            ("a failing command in it", "rk_key_source() { false; RK_KEY_VIA=remote; }", "1", "", "", ""),
            ("neither word", "rk_key_source() { RK_KEY_VIA=elsewhere; }", "1", "", "the app's key source answered 'elsewhere', not local or remote\n  (rk_key_source sets RK_KEY_VIA to local or remote.)\n", ""),
            // Without set -e, as a script of the app's own may be, each is still its status.
            ("loose, from 1Password", "loose=1 gives=1", "0", got, "", op), ("loose, giving up", "loose=1 RK_SIGNING_TRIES=1", "1", "", Self.approve + gaveUp, nil),
            ("loose, its own status", "loose=1; rk_key_source() { return 4; }", "4", "", "", ""),
            ("loose, a remote key", "loose=1; rk_key_source() { echo 'its p12' >\"$5\"; RK_KEY_VIA=remote RK_KEY_PASSWORD='the far password'; }", "0", far, "", ""),
            // An installed one, by the README's one rule.
            ("one that could", "RK_KEY_SOURCE_PATH=\"$R/installed/ready.sh\" able=1", "0", far, "sample-tool goes to the stand-in signer\n", nil),
            ("one that could, op there", "RK_KEY_SOURCE_PATH=\"$R/installed/ready.sh\" able=1 gives=1", "0", got, "", op),
            ("one that could, no op", "RK_KEY_SOURCE_PATH=\"$R/installed/ready.sh\" able=1; unset -f op", "0", far, "sample-tool goes to the stand-in signer\n", nil),
            ("one that couldn't", "RK_KEY_SOURCE_PATH=\"$R/installed/ready.sh\" RK_SIGNING_TRIES=2 RK_SIGNING_PAUSE=7", "3", "", both + gaveUp, nil),
            ("one that couldn't, then could", "RK_KEY_SOURCE_PATH=\"$R/installed/ready.sh\" gives=2", "0", got, both, nil),
            ("one others could change", "RK_KEY_SOURCE_PATH=\"$R/installed/anyones.sh\" able=1 gives=1", "0", got, "\(at)anyones.sh can be changed by users other than its owner, so it wasn't loaded; to load it, run: chmod go-w ~/installed/anyones.sh\n", op),
            ("one too old", "RK_KEY_SOURCE_PATH=\"$R/installed/old.sh\" gives=1", "0", got, "\(at)old.sh doesn't define what sample-tool's signing needs; install it again\n", op),
        ]
        try source("ready.sh", ready)
        try source("old.sh", slots: "rk_key_source")
        chmod(try source("anyones.sh", ready), 0o666)
        let setup = """
            rkse_settled=yes RK_TOOL=sample-tool; . "$S/signing-env.sh"; rk_program_ask source-file x y /dev/null || true
            op() {
              printf '%s\\n' "${*/"$file"/FILE}" >>"$C/op.$n"
              asked=$(($(grep -c . "$C/op.$n"))); [ -n "${gives:-}" ] && [ "$asked" -ge "$gives" ] || { echo "${op_says:-[ERROR] not yet}" >&2; return 1; }
              case "$*" in *--out-file*) echo 'a p12' >"$file" ;; *) [ -z "${no_password:-}" ] || return 1; echo 'the near password' ;; esac
            }
            obtains() {
              [ -n "${loose:-}" ] || set -euo pipefail
              rkse_obtain a-signing sample-tool "what it is" "$file" example.1password.com op://Vault/Item signing/p12
              status=$?
              [ "$status" = 0 ] || exit "$status"
              printf '%s|' "$RK_KEY_VIA" "$rkse_password" "$RK_KEY_PASSWORD"; cat "$file"
            }
            """
        let cases = rows.enumerated().map { at, row in Case(name: row.name, lines: "n=\(at) file=\"$C/key.\(at)\"; \(row.lines)\n: >\"$C/op.$n\"; obtains") }
        try each(setup, cases) { bash, ran in
            for (at, row) in rows.enumerated() {
                let found = ran[row.name]!, name = "\(bash) \(row.name)"
                XCTAssertEqual(found.status, row.status, name)
                XCTAssertEqual(found.out, row.out, name)
                XCTAssertEqual(found.err.replacingOccurrences(of: "\(folder)/cases/key.\(at)", with: "FILE"), row.err, name)
                if row.name == "from 1Password" || row.asks?.isEmpty == true { XCTAssertEqual(read("cases/op.\(at)"), row.asks, name) }
            }
        }
    }

    /// A trace is off from before a password is first held, and stays off in what that shell starts.
    func testNoTraceShowsAPassword() throws {
        let setup = "rkse_settled=yes; . \"$S/signing-env.sh\"; op() { case \"$*\" in *--out-file*) ;; *) command echo 'the near password' ;; esac; }; file=\"$C/key\"; export SHELLOPTS"
        let ask = "rkse_obtain a b c \"$file\" example.1password.com op://Vault/Item f >/dev/null", after = "held=\"$rkse_password$RK_KEY_PASSWORD\"; : \"$held\"; \"$BASH\" -c ': \"$0\"; echo ended' \"$held\""
        let cases = [Case(name: "1Password", lines: "set -x; : begun; \(ask); \(after)"), Case(name: "a key source", lines: "rk_key_source() { RK_KEY_VIA=remote RK_KEY_PASSWORD='the near password'; }; set -x; : begun; \(ask); \(after)"),
                     Case(name: "an app's own", lines: "fetch() { mine='the near password'; }; set -x; : begun; rk_signing_at_machine x fetch; : \"$mine\"; echo ended"), Case(name: "untraced", lines: "rk_no_trace; echo ended")]
        try each(setup, cases) { bash, ran in
            for (name, found) in ran {
                XCTAssertEqual(found.out, "ended\n", "\(bash) \(name)")
                let parts = found.err.components(separatedBy: "Shell tracing is off from here: what follows holds a password.\n")
                XCTAssertTrue(name == "untraced" ? found.err.isEmpty : parts.count == 2 && parts[0].contains(": begun") && parts[1].isEmpty && !found.err.contains("near"), "\(bash) \(name): \(found.err)")
            }
        }
    }

    // MARK: - For a script of the app's own

    func testWaitingForOp() throws {
        let op = "op() { printf '%s\\n' \"$*\" >&3; asked=$((${asked:-0} + 1)); echo more; printf '%s\\n' an-earlier-line \"${says:-[ERROR] not yet}\" >&2; return 1; }"
        let approve = "Approve the 1Password prompt to continue...\n", ask = "vault list --account example.1password.com\n", never = "new-key: 1Password never approved this shell.\n", missing = "ACCOUNT is not set. Set it in your shell profile to the 1Password account"
        let out = "[ERROR] the example.1password.com account is not signed in", nothing = "Nothing was signed: 1Password's CLI"
        let rows: [(name: String, lines: String, status: String, asks: Int, err: String)] = [
            ("approved", "op() { echo \"$*\" >&3; }", "0", 1, ""), ("never", "RK_SIGNING_WAIT=6", "1", 3, approve + Self.waiting("6 seconds") + never), ("two tries", "RK_OP_WAIT_TRIES=2", "1", 2, approve + Self.waiting() + never),
            ("one try", "RK_OP_WAIT_TRIES=01", "1", 1, approve + never), ("no cap", "RK_OP_WAIT_TRIES=0 RK_SIGNING_WAIT=3", "1", 2, approve + Self.waiting("3 seconds") + never),
            ("a bad wait", "RK_SIGNING_WAIT=soon RK_OP_WAIT_TRIES=1", "1", 1, "The signing wait \"soon\" isn't a number of seconds; waiting the default 2 minutes.\n" + approve + never),
            ("no account", "ACCOUNT=", "1", 0, "new-key: \(missing)"), ("no account named", "unset RK_SIGNING_OP_ACCOUNT_VAR", "1", 0, "new-key: the app sets no RK_SIGNING_OP_ACCOUNT_VAR\n"),
            ("no op", "unset -f op", "1", 0, "\(nothing) (op) isn't installed at this machine, so nothing can provide what new-key needs.\n"),
            ("signed out", "says='\(out)'", "1", 1, "\(nothing) isn't signed in at this machine, so no approval can provide what new-key needs. op said: \(out)\nCheck that"),
            ("no such account", "says='[ERROR] no account found for filter x'", "1", 1, "Nothing was signed: the 1Password account this app names isn't on this machine, so no approval can provide what new-key needs."),
            ("signed out on the way", "sleep() { says='\(out)'; }", "1", 2, approve + Self.waiting() + "\(nothing) isn't signed in at this machine"),
        ]
        let setup = "rkse_settled=yes; . \"$S/signing-env.sh\"; RK_SIGNING_OP_ACCOUNT_VAR=ACCOUNT ACCOUNT=example.1password.com\n\(op)"
        try each(setup, rows.map { Case(name: $0.name, lines: "exec 3>&1; RK_OP_ENDED=mine RK_OP_ERROR=mine; \($0.lines)\nstatus=0; rk_wait_for_op new-key || status=$?; echo \"$status $RK_OP_ENDED $RK_OP_ERROR\"") }) { bash, ran in
            for row in rows {
                let found = ran[row.name]!
                XCTAssertTrue(found.out == String(repeating: ask, count: row.asks) + "\(row.status) mine mine\n", "\(bash) \(row.name): \(found)")
                XCTAssertTrue(found.err.hasPrefix(row.err) && (row.err.hasSuffix("\n") ? found.err == row.err : true), "\(bash) \(row.name): \(found.err)")
            }
        }
        // The README says each line as it is.
        let readme = try text("README.md").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        for line in ["Approve the 1Password prompt to continue...", "Waiting up to 2 minutes for it; Ctrl-C stops.", "WHO: 1Password never approved this shell.",
                     "Nothing was signed: 1Password's CLI (op) isn't installed at this machine, so nothing can provide what WHO needs.",
                     "Nothing was signed: 1Password's CLI isn't signed in at this machine, so no approval can provide what WHO needs. op said: ERROR"] { XCTAssertTrue(readme.contains("\"\(line)\""), line) }
    }

    /// What sourcing signing-env.sh leaves a script with, from the app it is vendored into, and its own asks.
    func testAScriptThatSignsOnItsOwn() throws {
        let app = "\(folder)/app", other = "\(folder)/other", sha1 = String(repeating: "A", count: 40)
        for (root, name) in [(app, "its-app"), (other, "another")] {
            try write("\(root)/install.app.sh", "RK_TOOL=\(name) RK_RELEASE_SHA1=\(sha1) RK_CERTIFICATE=release.der")
            try write("\(root)/release.der", bytes: try Self.certificate(name))
            try write("\(root)/releasekit.conf", "")
        }
        let pin = Checksum.sha1(try Files.read("\(app)/release.der")), theirs = Checksum.sha1(try Files.read("\(other)/release.der"))
        let kit = "\(app)/vendor/ReleaseKit"
        try FileManager.default.createDirectory(atPath: "\(kit)/scripts", withIntermediateDirectories: true)
        for name in try FileManager.default.contentsOfDirectory(atPath: "\(Self.root)/scripts") { try FileManager.default.createSymbolicLink(atPath: "\(kit)/scripts/\(name)", withDestinationPath: "\(Self.root)/scripts/\(name)") }
        let setup = "K=\"$R/app/vendor/ReleaseKit/scripts\"; shows() { echo \"$RK_TOOL|$RK_SIGNING_NAME|${RK_CERTIFICATE-}|$RK_PIN_WHERE\"; }; RK_TOOL='' RK_RELEASE_SHA1=''"
        let rows: [(name: String, lines: String, status: String, out: String, err: String)] = [
            ("its app's", "cd \"$R/other\"; . \"$K/signing-env.sh\"; shows; rk_require_pin x; rk_require_pin x; echo \"$RK_RELEASE_SHA1\"", "0", "its-app|its-app|release.der|the certificate release.der\n\(pin)\n", ""),
            ("RK_ROOT's", "RK_ROOT=\"$R/other\"; . \"$K/signing-env.sh\"; shows; rk_require_pin x; echo \"$RK_RELEASE_SHA1\"", "0", "another|another|release.der|the certificate release.der\n\(theirs)\n", ""),
            ("the kit's own", "cd \"$R/app\"; . \"$S/signing-env.sh\"; shows", "0", "|||RK_RELEASE_SHA1 in the app's settings\n", ""),
            ("two names", "RK_TOOL=mine; . \"$K/signing-env.sh\"; echo went on", "2", "", "bin/script: RK_TOOL is 'mine' in the app's settings but 'its-app' in install.app.sh: set it once, in install.app.sh, which bin/script reads it from.\n"),
            ("no pin", "RK_SIGNING_NAME=a; . \"$S/signing-env.sh\"; rk_require_pin x; echo went on", "2", "", "x: no signing identity is pinned: RK_RELEASE_SHA1 in the app's settings is empty.\n  Run bin/signing-identity show (create, the first time), then pin what it prints, in a commit.\n"),
            ("its place", "RK_SIGNING_OP_ACCOUNT_VAR=A RK_SIGNING_OP_ITEM_VAR=B A=a B='op://Vault/An Item'; . \"$S/signing-env.sh\"; rk_require_signing_env x; echo \"$RK_SIGNING_VAULT|$RK_SIGNING_TITLE\"", "0", "Vault|An Item\n", ""),
            ("nowhere", ". \"$S/signing-env.sh\"; rk_require_signing_env x; echo went on", "2", "", "x: the app sets no RK_SIGNING_OP_ACCOUNT_VAR\nx: the app sets no RK_SIGNING_OP_ITEM_VAR\n"),
            ("a keystore's", "RK_SIGNING_OP_ACCOUNT_VAR=A RK_KEYSTORE_ITEM_VAR=B A=a B=op://Vault/Key RK_KEYSTORE_ALIAS=x RK_KEYSTORE_DNAME=CN=x; . \"$S/signing-env.sh\"; . \"$S/keystore.sh\"; rk_keystore_check_settings x make; echo \"$RK_ITEM_VAULT|$RK_ITEM_TITLE|$(rk_keystore_keytool)\"", "0", "Vault|Key|keytool\n", ""),
            ("a keystore's, short", ". \"$S/signing-env.sh\"; . \"$S/keystore.sh\"; rk_keystore_check_settings x throwaway; echo went on", "2", "", "x: the app sets no RK_KEYSTORE_ALIAS\nx: the app sets no RK_KEYSTORE_FILE_VAR\nx: the app sets no RK_KEYSTORE_PASSWORD_VAR\n"),
            ("a key's print", "JAVA_HOME=\"$R/java\" RK_KEYSTORE_ALIAS=x; export JAVA_HOME; . \"$S/signing-env.sh\"; . \"$S/keystore.sh\"; rk_keystore_fingerprint /k 'a pass'; rk_keystore_sha256 /k 'a pass'; rk_keystore_sha256 /k other || echo \"none $?\"",
             "0", "\(MadeSigning.fingerprint("x"))\n\(Keytool.pinned(MadeSigning.fingerprint("x")))\nnone 1\n", ""),
            // How one that got a key ends its own signing.
            ("its report", ". \"$S/signing-env.sh\"; rk_key_done() { echo \"$*\"; false; echo went on; }; for e in + -; do set ${e}e; rk_signing_done a failed 'a reason'; echo \"$? ${-//[!e]/}\"; done; unset -f rk_key_done; rk_signing_done a signed", "0", "a failed a reason\n0 \na failed a reason\n0 e\n", ""),
        ]
        try write("\(folder)/java/bin/keytool", "#!/bin/bash\n[ \"$RKKS_STOREPASS\" = 'a pass' ] || exit 1\ncase \"$*\" in *'a pass'*) exit 1 ;; esac\necho ' SHA256: \(MadeSigning.fingerprint("x"))'")
        chmod("\(folder)/java/bin/keytool", 0o755)
        let more = ["RK_PROGRAM_STORE": try store(root: kit)]
        _ = try store()
        try each(setup, rows.map { Case(name: $0.name, lines: $0.lines) }, more) { bash, ran in
            for row in rows { XCTAssertTrue(ran[row.name]!.out == row.out && ran[row.name]!.err == row.err && ran[row.name]!.status == row.status, "\(bash) \(row.name): \(ran[row.name]!)") }
        }
    }
}
