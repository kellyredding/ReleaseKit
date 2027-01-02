import XCTest
@testable import ReleaseTools

/// The scripts that sign and make keys as an app runs them: a real bash, the real program, and made-up op, security,
/// codesign and keytool, whose search list is a file. Each way out of one leaves nothing behind. Signing ad hoc is
/// real, and so is a throwaway keychain, under a home of its own, that no list is ever set to.
final class SigningRunTests: KitTestCase {
    private let path = "/usr/bin:/bin:/usr/sbin:/sbin", pin = MadeSigning.pin
    private var tool: String { "\(folder)/app/sample-tool" }
    private var list: String { read("list") }

    override func setUpWithError() throws {
        try super.setUpWithError()
        XCTAssertNil(Programs.find("op", path: path))
        for name in ["tmp", "app/bin"] { try FileManager.default.createDirectory(atPath: "\(folder)/\(name)", withIntermediateDirectories: true) }
        try write(tool, "a program")
        try write("\(folder)/login", "")
        try write("\(folder)/list", "\(folder)/login")
        // Where one is told to wait, it says it is there and waits for a file, or to be ended.
        try write("\(folder)/holds", "holds() { [ \"${HOLDS:-}\" = \"$1\" ] || return 0; echo \"$$\" >>\"$R/pids\"; echo \"$1\" >>\"$R/reached\"; for i in {1..600}; do [ ! -e \"$R/go\" ] || return 0; sleep 0.05; done; }")
        func made(_ name: String, _ lines: String) throws {
            try write("\(folder)/tools/\(name)", "#!/bin/bash\n. \"$R/holds\"\n\(lines)")
            chmod("\(folder)/tools/\(name)", 0o755)
        }
        try made("op", "holds op; [ -n \"${GIVES:-}\" ] || { echo \"${OP_SAYS:-[ERROR] not yet}\" >&2; exit 1; }; while [ $# -gt 0 ]; do [ \"$1\" != --out-file ] || { printf '%s' \"${KEY:-p12}\" >\"$2\"; exit; }; shift; done; echo 'the password'")
        try made("security", """
            words=("$@"); if [ "$1" = -i ]; then read -r line; eval "words=($line)"; fi
            echo "${words[*]}" >>"$R/security"
            case "${words[0]}" in
              list-keychains)
                if [ "${words[3]:-}" = -s ]; then
                  case "${words[*]}" in *release-signing*) ;; *) holds restore ;; esac
                  printf '%s\\n' "${words[@]:4}" >"$R/list"
                else while read -r line; do echo "    \\"$line\\""; done <"$R/list"; fi ;;
              create-keychain) : >"${words[3]}" ;;
              delete-keychain) rm "${words[1]:?}" ;;
              find-identity) echo "  1) \(pin) \\"Example\\"" ;;
            esac
            """)
        try made("codesign", "case \"$*\" in *--extract*) holds extract; printf \"the release's\" >cert0 ;; *) [ -z \"${GONE:-}\" ] || echo /nowhere/gone >>\"$R/list\"; holds codesign; echo signed >>\"$R/signed\" ;; esac")
        try made("keytool", """
            echo "$*" >>"$R/keytool"; file="" ; while [ $# -gt 0 ]; do case "$1" in -genkeypair) makes=1 ;; -keystore) file="$2" ;; esac; shift; done
            if [ -n "${makes:-}" ]; then echo "$RKKS_STOREPASS" >"$file"; else [ "$(cat "$file")" = "$RKKS_STOREPASS" ] && echo ' SHA256: \(MadeSigning.fingerprint("x"))'; fi
            """)
    }

    private var settings: [String: String] {
        ["PATH": "\(folder)/tools:\(path)", "TMPDIR": "\(folder)/tmp", "RK_TOOL": "sample-tool", "RK_BINARY_ID_PREFIX": "com.example.sample-tool", "RK_RELEASE_SHA1": pin, "RK_IDENTITY": "Example Signing", "RK_SIGNING_OP_ACCOUNT_VAR": "ACCOUNT",
         "RK_SIGNING_OP_ITEM_VAR": "ITEM", "ACCOUNT": "example.1password.com", "ITEM": "op://Vault/Item", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"]
    }
    /// A key source that gives a remote key, and says what it hears.
    private let source = "rk_key_source() { . \"$R/holds\"; holds source; echo p12 >\"$5\"; RK_KEY_VIA=remote RK_KEY_PASSWORD='the password'; }\n"
        + "rk_key_done() { echo \"heard $* $(ls \"$R/tmp\" | grep -v '^releasekit-app-half[.]') $(cat \"$R/list\")\" >>\"$R/heard\"; . \"$R/holds\"; holds report; echo \"went on\" >>\"$R/heard\"; }\n"

    private func begins(_ script: String, _ more: [String: String] = [:], shell: String = "/bin/bash") throws -> pid_t {
        for name in ["pids", "reached", "go", "heard", "security", "signed", "ended", "keytool"] { unlink("\(folder)/\(name)") }
        try write("\(folder)/list", "\(folder)/login")
        try write("\(folder)/app/bin/it", script)
        return try start([shell, "\(folder)/app/bin/it"], settings.merging(more) { $1 })
    }
    private var said: String { read("run.out") + read("run.err") }
    /// A TERM ends an app's own script at once, and the signing it called goes on to its clean-up's end.
    private func nothingLeft(_ line: UInt = #line) {
        for _ in 0..<250 {
            if (try? FileManager.default.contentsOfDirectory(atPath: "\(folder)/tmp")) == [] { break }
            usleep(20_000)
        }
        XCTAssertEqual(list, "\(folder)/login\n", line: line)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "\(folder)/tmp"), [], line: line)
        XCTAssertFalse(said.contains("the password"), said, line: line)
        noneAlive()
    }

    // MARK: - Signing

    func testASigningThroughTheScripts() throws {
        let signs = ". \"$KIT/scripts/sign.sh\"\n"
        for shell in AppHalfTests.shells {
            // Run as it is, 1Password giving the key.
            unlink("\(folder)/signed")
            XCTAssertEqual(wait(try start([shell, "\(Self.root)/scripts/sign.sh", "op", tool], settings.merging(["GIVES": "1"]) { $1 })), 0, said)
            XCTAssertEqual(said, "")
            XCTAssertEqual(read("signed"), "signed\n")
            nothingLeft()
            // Sourced, in an app's own script, which goes on with all of its own as it was.
            let after = "echo \"$? ${TMPDIR#\"$R\"} ${RK_KEY_PASSWORD-unset} ${PATH##*:}\"\n"
            XCTAssertEqual(wait(try begins("trap 'echo \"its own end\" >>\"$R/ended\"' EXIT\n\(source)\(signs)rk_sign op \"$R/app/sample-tool\"\n\(after)rk_sign op \"$R/nothing\"\n\(after)", shell: shell)), 0, said)
            XCTAssertEqual(read("run.out"), "0 /tmp unset /sbin\n2 /tmp unset /sbin\n")
            XCTAssertEqual(read("run.err"), "sign.sh: not a binary or a .app bundle: \(folder)/nothing\n")
            XCTAssertEqual(read("heard"), "heard sample-tool signed  \(folder)/login\nwent on\n")
            XCTAssertEqual(read("ended"), "its own end\n")
            nothingLeft()
            // Its password is no argument of security's, whose every word is here but for what came by its input.
            XCTAssertEqual(read("security").components(separatedBy: "the password").count, 2)
            XCTAssertFalse(exists("op"))
        }
        // Its own status, and a command of it that fails partway.
        for (body, status) in [("return 4", Int32(4)), ("false; RK_KEY_VIA=remote", 1), ("exit 0", 1)] {
            XCTAssertEqual(wait(try begins("rk_key_source() { \(body); }\n\(signs)set -e\nrk_sign op \"$R/app/sample-tool\"")), status, body)
            XCTAssertTrue(read("run.err").hasSuffix("To build without it: bin/package --local --sign adhoc\n") && !exists("signed") && !exists("heard"), said)
            nothingLeft()
        }
        // One that gave the key and then reads a name no one set, which ends its shell, by 0 in macOS's own bash.
        for shell in AppHalfTests.shells {
            XCTAssertEqual(wait(try begins("\(source)rk_key_source() { echo p12 >\"$5\"; RK_KEY_VIA=remote RK_KEY_PASSWORD='the password'; : \"$no_one_set\"; }\n\(signs)rk_sign op \"$R/app/sample-tool\"", shell: shell)), 1, said)
            XCTAssertEqual(read("heard"), "heard sample-tool failed signing sample-tool failed at this machine  \(folder)/login\nwent on\n")
            XCTAssertFalse(exists("signed"))
            nothingLeft()
        }
        // An installed one, whose command is in ~/.local/bin alone, which is on PATH inside the signing and not after it.
        let installed = try write("\(folder)/installed.sh", "declare -F rk_op_ask >/dev/null || return 0", "RK_KEY_SOURCE_COMMAND=its-signer RK_KEY_SOURCE_NAME='the signer'", "rk_key_source_possible() { :; }", source, "rk_key_source() { its-signer \"$5\"; RK_KEY_VIA=remote RK_KEY_PASSWORD='the password'; }")
        chmod(installed, 0o644)
        try write("\(folder)/.local/bin/its-signer", "#!/bin/sh\necho p12 >\"$1\"")
        chmod("\(folder)/.local/bin/its-signer", 0o755)
        XCTAssertEqual(wait(try begins("\(signs)had=\"$PATH\"; rk_sign op \"$R/app/sample-tool\"; echo \"$?\"; [ \"$PATH\" = \"$had\" ] && echo same", ["RK_KEY_SOURCE_PATH": installed])), 0, said)
        XCTAssertEqual(said, "0\nsame\n")
        XCTAssertTrue(read("heard").hasPrefix("heard sample-tool signed "))
        nothingLeft()
        // One whose report fails partway has still signed.
        XCTAssertEqual(wait(try begins("\(source)rk_key_done() { false; echo 'went on' >>\"$R/heard\"; }\n\(signs)rk_sign op \"$R/app/sample-tool\"")), 0, said)
        XCTAssertFalse(exists("heard"))
        // A terminal that is gone as the clean-up speaks: signed, put back, and told.
        XCTAssertEqual(wait(try begins("\(source)\(signs)exec 2> >(exec true)\nsleep 0.2\nrk_sign op \"$R/app/sample-tool\"", ["GONE": "1"])), 0, said)
        XCTAssertTrue(read("heard").hasPrefix("heard sample-tool signed "))
        nothingLeft()
    }

    /// Traced by whoever runs it, no password is in what it prints.
    func testATracedSigning() throws {
        for (lines, more) in [("", ["GIVES": "1"]), (source, [:])] {
            XCTAssertEqual(wait(try begins("\(lines)set -x\n. \"$KIT/scripts/sign.sh\"\nrk_sign op \"$R/app/sample-tool\"", more)), 0, said)
            XCTAssertTrue(read("run.err").contains("+ rk_sign op") && read("run.err").contains("Shell tracing is off from here"))
            nothingLeft()
        }
    }

    func testASignalAtEachStep() throws {
        let signs = "\(source). \"$KIT/scripts/sign.sh\"\n", failed = "heard sample-tool failed signing sample-tool failed at this machine  \(folder)/login\nwent on\n"
        for (step, signal, toAll) in [("source", SIGINT, true), ("codesign", SIGINT, true), ("codesign", SIGTERM, true), ("codesign", SIGHUP, true), ("codesign", SIGTERM, false)] {
            for direct in [true, false] where direct || toAll {
                // As bin/package has it, in the script's own shell, and as an app's script calls it.
                let pid = try begins(signs + (direct ? "rk_app_half sign.sh \"$KIT\" sign \"$KIT/scripts\" op \"$R/app/sample-tool\"" : "rk_sign op \"$R/app/sample-tool\""), ["HOLDS": step])
                waitFor("reached")
                XCTAssertEqual(kill(toAll ? -pid : pid, signal), 0)
                XCTAssertEqual(wait(pid), 128 + signal, "\(step) \(signal) \(said)")
                nothingLeft()
                XCTAssertEqual(read("heard"), step == "source" ? "" : failed, "\(step) \(signal)")
                XCTAssertEqual(read("run.err"), step == "source" ? "To build without it: bin/package --local --sign adhoc\n" : "")
                XCTAssertFalse(exists("signed"))
            }
        }
        // As what was signed is read back, and with the app's own shell killed, which can't say so or be asked for more.
        let direct = signs + "rk_app_half sign.sh \"$KIT\" sign \"$KIT/scripts\" op \"$R/app/sample-tool\""
        for (step, signal) in [("extract", SIGINT), ("extract", SIGTERM), ("codesign", SIGKILL)] {
            let pid = try begins(direct, ["HOLDS": step])
            waitFor("reached")
            kill(signal == SIGKILL ? pid : -pid, signal)
            if signal == SIGKILL { try write("\(folder)/go", "") }
            XCTAssertEqual(wait(pid), 128 + signal, said)
            nothingLeft()
            XCTAssertEqual(read("heard"), signal == SIGKILL ? "" : failed)
        }
        // 1Password's prompt, still unanswered.
        let pid = try begins(". \"$KIT/scripts/sign.sh\"\nrk_sign op \"$R/app/sample-tool\"", ["HOLDS": "op"])
        waitFor("reached")
        kill(-pid, SIGINT)
        XCTAssertEqual(wait(pid), 130, said)
        nothingLeft()
    }

    /// Nothing cuts the clean-up short, whether a signal began it or it came at the signing's own end; the report after
    /// it, one that hangs say, a Ctrl-C still stops.
    func testASecondSignal() throws {
        let script = "\(source). \"$KIT/scripts/sign.sh\"\nrk_app_half sign.sh \"$KIT\" sign \"$KIT/scripts\" op \"$R/app/sample-tool\""
        for (first, second) in [(SIGINT, SIGINT), (SIGTERM, SIGHUP)] {
            for begun in [true, false] {
                if begun {
                    // Stopped as it signs, and again as the list is put back.
                    try write("\(folder)/holds", read("holds").replacingOccurrences(of: "\"${HOLDS:-}\" = \"$1\"", with: "-n \"${HOLDS:-}\" ] && [[ \"$HOLDS\" == *\"$1\"* ]] && [ 1"))
                }
                let pid = try begins(script, ["HOLDS": begun ? "codesign restore" : "restore"])
                waitFor("reached")
                if begun {
                    kill(-pid, first)
                    waitFor("reached", 2)
                }
                for number in [second, second] { kill(-pid, number); usleep(100_000) }
                XCTAssertTrue(list.contains("release-signing"))
                try write("\(folder)/go", "")
                XCTAssertEqual(wait(pid), 128 + (begun ? first : second), said)
                XCTAssertEqual(read("heard"), "heard sample-tool \(begun ? "failed signing sample-tool failed at this machine" : "signed")  \(folder)/login\nwent on\n", "\(first) \(second) \(begun) \(said)")
                nothingLeft()
            }
        }
        for stopped in [false, true] {
            let pid = try begins(script, ["HOLDS": stopped ? "codesign report" : "report"])
            waitFor("reached")
            if stopped { kill(-pid, SIGINT); waitFor("reached", 2) }
            // The key and its keychain are gone by then.
            XCTAssertEqual(list, "\(folder)/login\n")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "\(folder)/tmp").filter { $0.hasPrefix("releasekit-sign") }, [])
            kill(-pid, SIGINT)
            XCTAssertEqual(wait(pid), 130, said)
            XCTAssertFalse(read("heard").contains("went on"))
            nothingLeft()
        }
        // Here the shell alone has it, and sends the program none: its answer is enough.
        let pid = try begins("kill() { :; }\n\(script)", ["HOLDS": "report"])
        waitFor("reached")
        kill(pid, SIGINT)
        try write("\(folder)/go", "")
        XCTAssertEqual(wait(pid), 130, said)
        nothingLeft()
    }

    /// Two at once, each taking away only its own.
    func testTwoAtOnce() throws {
        let first = try begins("\(source). \"$KIT/scripts/sign.sh\"\nrk_sign op \"$R/app/sample-tool\"", ["HOLDS": "codesign"])
        waitFor("reached")
        let one = list
        XCTAssertEqual(wait(try start(["/bin/bash", "\(Self.root)/scripts/sign.sh", "op", tool], name: "other", settings.merging(["GIVES": "1"]) { $1 })), 0, read("other.err"))
        XCTAssertEqual(list, one)
        XCTAssertTrue(one.contains("release-signing"))
        try write("\(folder)/go", "")
        XCTAssertEqual(wait(first), 0, said)
        nothingLeft()
    }

    /// An app's own test that signs, in a shell that exports the machine's installed sources: neither is loaded, and one
    /// the test sets after its sandbox is. The guard, last in it, fails it where the machine's list has changed.
    func testAnAppsOwnTestThatSigns() throws {
        func installed(_ name: String) throws -> String {
            let path = try write("\(folder)/\(name).sh", "echo \(name) >>\"$R/sourced\"", "declare -F rk_op_ask >/dev/null || return 0", "rk_key_source_possible() { :; }", source)
            chmod(path, 0o644)
            return path
        }
        let machines = ["RK_KEY_SOURCE_PATH": try installed("machine"), "RK_APPROVAL_SOURCE_PATH": try installed("approval"), "OWN": try installed("own"), "RK_SIGNING_TRIES": "1", "LIST": "a \"\(folder)/Library/Keychains/login.keychain-db\""]
        let test = """
            set -euo pipefail
            . "$KIT/scripts/ended.sh"; . "$KIT/scripts/sandbox-home.sh"
            rk_sandbox_real_list() { cat "$R/machine list"; }
            printf '%s\\n' "$LIST" >"$R/machine list"
            rk_on_exit rk_sandbox_guard
            rk_sandbox_home "$R/sandbox"
            echo "${RK_APPROVAL_SOURCE_PATH-unset} ${HOME#"$R"} $RK_SANDBOX"
            [ -z "${SETS:-}" ] || export RK_KEY_SOURCE_PATH="$OWN"
            status=0; bash "$KIT/scripts/sign.sh" op "$R/app/sample-tool" || status=$?
            [ -z "${CHANGES:-}" ] || echo "$CHANGES" >"$R/machine list"
            rk_done "${ENDS:-$status}"
            """
        XCTAssertEqual(wait(try begins(test, machines)), 1)
        XCTAssertEqual(read("run.out"), "unset /sandbox 1\n")
        XCTAssertEqual(read("run.err"), "Approve the 1Password prompt to sign sample-tool (op said: [ERROR] not yet)\n1Password never provided what sample-tool needs. Last error from op: [ERROR] not yet\nTo build without it: bin/package --local --sign adhoc\n")
        XCTAssertFalse(exists("sourced"))
        nothingLeft()
        XCTAssertEqual(wait(try begins(test, machines.merging(["SETS": "1"]) { $1 })), 0, said)
        XCTAssertTrue(read("sourced") == "own\n" && read("heard").hasPrefix("heard sample-tool signed "), read("sourced"))
        let changed = "  FAIL  this machine's keychain search list changed while the test ran, or lost its login keychain\n"
        for (more, line) in [(["CHANGES": "another"], machines["LIST"]!), ([:], "no login keychain")] as [([String: String], String)] {
            XCTAssertEqual(wait(try begins(test, machines.merging(["SETS": "1", "LIST": line]) { $1 }.merging(more) { $1 })), 1)
            XCTAssertTrue(read("run.err").hasSuffix(changed), said)
        }
        // The test's own status stands while the list does, and never in place of the guard's.
        XCTAssertEqual(wait(try begins(test, machines.merging(["SETS": "1", "ENDS": "3"]) { $1 })), 3)
        XCTAssertFalse(said.contains("FAIL"), said)
        XCTAssertEqual(wait(try begins(test, machines.merging(["SETS": "1", "ENDS": "3", "CHANGES": "another"]) { $1 })), 1)
    }

    // MARK: - The system's own

    func testRealAdHocSignatures() throws {
        let bundle = "\(folder)/app/Sample Viewer.app", contents = "\(bundle)/Contents", sample = "\(Self.root)/test/sample-app/src"
        // A line break in a folder's name, which a list by lines would part in two.
        let broken = "\(contents)/Helpers/a\nfolder/other-helper"
        for name in ["MacOS", "Helpers/a\nfolder"] { try FileManager.default.createDirectory(atPath: "\(contents)/\(name)", withIntermediateDirectories: true) }
        try FileManager.default.copyItem(atPath: "\(sample)/viewer/Info.plist", toPath: "\(contents)/Info.plist")
        unlink(tool)
        for (from, to) in [("sample-tool.c", tool), ("viewer/helper.c", "\(contents)/Helpers/sample-helper"), ("viewer/helper.c", broken), ("viewer/helper.c", "\(contents)/MacOS/Sample Viewer")] {
            let made = try XCTUnwrap(Programs.run("/usr/bin/xcrun", ["clang", "-o", to, "\(sample)/\(from)"]))
            XCTAssertEqual(made.status, 0, RawText.decode(made.said))
        }
        // From the app's own vendored copy, run from elsewhere, by its own choices and nothing else's.
        let kit = "\(folder)/app/vendor/ReleaseKit"
        try FileManager.default.createDirectory(atPath: "\(folder)/app/vendor", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: kit, withIntermediateDirectories: true)
        for name in ["scripts", "Sources", "bin", "Package.swift"] { try FileManager.default.createSymbolicLink(atPath: "\(kit)/\(name)", withDestinationPath: "\(Self.root)/\(name)") }
        try write("\(folder)/app/releasekit.conf", "hardened_runtime=bundles")
        try write("\(folder)/releasekit.conf", "hardened_runtime=all")
        let entitled = ["RK_ENTITLEMENTS": "com.example.sample-tool.viewer=its.entitlements"]
        try FileManager.default.copyItem(atPath: "\(sample)/viewer/viewer.entitlements", toPath: "\(folder)/app/its.entitlements")
        let alone = ["PATH": path, "TMPDIR": "\(folder)/tmp", "RK_BINARY_ID_PREFIX": "com.example.sample-tool", "RK_PROGRAM_STORE": try store(root: kit)].merging(entitled) { $1 }
        XCTAssertEqual(wait(try start(["/bin/bash", "\(kit)/scripts/sign.sh", "adhoc", bundle, tool], alone)), 0, said)
        XCTAssertEqual(said, "")
        for (path, identifier, flags) in [(tool, "com.example.sample-tool.sample-tool", "(adhoc)"), (bundle, "com.example.sample-tool.viewer", "(adhoc,runtime)"), ("\(contents)/Helpers/sample-helper", "com.example.sample-tool.sample-helper", "(adhoc,runtime)"), (broken, "com.example.sample-tool.other-helper", "(adhoc,runtime)")] {
            let shown = RawText.decode(try XCTUnwrap(Programs.run("/usr/bin/codesign", ["-dv", path])).said)
            XCTAssertTrue(shown.contains("\nIdentifier=\(identifier)\n") && shown.contains(flags), shown)
        }
        XCTAssertEqual(Programs.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", bundle])?.status, 0)
        let carried = RawText.decode(Programs.run("/usr/bin/codesign", ["-d", "--entitlements", "-", "--xml", bundle])?.out ?? [])
        XCTAssertTrue(carried.contains("com.apple.security"), carried)
        // One made ad hoc has no certificate, so it never passes for the release's.
        let rules = SignatureRules(how: .identity, world: { var world = World.made(["TMPDIR": "\(folder)/tmp"]); world.program = World.starting(["PATH": path]); return world }())
        XCTAssertThrowsError(try rules.certificate(of: tool, label: "it")) { XCTAssertEqual(($0 as? Stop)?.words, "no certificate could be read from it's signature") }
        // macOS's own has one, the first of those codesign writes, and by a path from where this was started too.
        var beside = rules.world
        beside.folder = "/bin"
        let apples = try rules.certificate(of: "/bin/ls", label: "ls")
        XCTAssertTrue(SigningSettings.isSHA1(apples))
        XCTAssertEqual(try SignatureRules(how: .identity, world: beside).certificate(of: "ls", label: "ls"), apples)
        let shown = RawText.decode(try XCTUnwrap(Programs.run("/usr/bin/codesign", ["-dv", "--verbose=2", "/bin/ls"])).said)
        let by = try XCTUnwrap(shown.components(separatedBy: "\n").first { $0.hasPrefix("Authority=") }).dropFirst(10)
        func held(_ sha1: String) throws { try SignatureRules(how: .pinned(name: String(by), sha1: sha1), world: rules.world).check("/bin/ls", bundle: false, identifier: nil, label: "ls") }
        XCTAssertNoThrow(try held(apples))
        XCTAssertThrowsError(try held(pin)) { XCTAssertEqual(($0 as? Stop)?.words, "ls is signed by certificate \(apples), not the pinned \(pin)") }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "\(folder)/tmp"), [])
    }

    /// The real security, on a keychain of this test's own under a home of its own. It is asked for no search list.
    func testARealThrowawayKeychain() throws {
        let home = "\(folder)/an account", keychain = "\(folder)/a \"new\" one.keychain-db", password = "a \"b\" c\\\"d' $HOME #é€\\"
        for name in ["Preferences", "Keychains"] { try FileManager.default.createDirectory(atPath: "\(home)/Library/\(name)", withIntermediateDirectories: true) }
        var world = World.made(["HOME": home, "PATH": path, "TMPDIR": "\(folder)/tmp"], folder: folder)
        world.launch = { $0.run() }
        let security = SecurityTool(path: "/usr/bin/security", world: world), file = "\(folder)/signing.p12"
        let made = try SigningIdentity.make("Throwaway", password: password, file: file, days: 2, world)
        func passes(_ answer: Answer?, _ what: String, line: UInt = #line) {
            XCTAssertEqual(answer?.status, 0, "\(what): \(RawText.decode(answer?.said ?? []))", line: line)
        }
        let own = "its \\ own \" password"
        passes(security.whisper(["create-keychain", "-p", own, keychain]), "create")
        defer { _ = security.run(["delete-keychain", keychain]) }
        passes(security.run(["set-keychain-settings", keychain]), "settings")
        passes(security.whisper(["unlock-keychain", "-p", own, keychain]), "unlock")
        func importing(_ password: String) -> Answer? { security.whisper(["import", file, "-k", keychain, "-P", password, "-T", "/usr/bin/codesign"]) }
        let refused = try XCTUnwrap(importing("another"))
        XCTAssertNotEqual(refused.status, 0)
        XCTAssertTrue(RawText.decode(refused.said).hasPrefix("security: SecKeychainItemImport: ") && !RawText.decode(refused.said).contains("returned"), RawText.decode(refused.said))
        // A file that came damaged, whose right password opens nothing.
        let whole = try Files.read(file)
        try write(file, bytes: Bytes(whole.prefix(whole.count / 2)))
        let damaged = try XCTUnwrap(importing(password))
        XCTAssertTrue(damaged.status != 0 && !damaged.said.isEmpty && !RawText.decode(damaged.said).contains("returned"), RawText.decode(damaged.said))
        try write(file, bytes: whole)
        func identities() throws -> Bytes { try XCTUnwrap(security.run(["find-identity", "-p", "codesigning", keychain])).out }
        XCTAssertFalse(SecurityTool.holds(made.sha1, try identities()))
        passes(importing(password), "import")
        passes(security.whisper(["set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", own, keychain]), "partition list")
        XCTAssertTrue(SecurityTool.holds(made.sha1, try identities()))
        XCTAssertFalse(SecurityTool.holds(pin, try identities()))
        // One line of the longest it is given is one command, by a name that is none of its own.
        let long = try XCTUnwrap(security.whisper(["rk-no-such-command", String(repeating: "x", count: 4094 - 24)]))
        XCTAssertEqual(RawText.decode(long.said + long.out).components(separatedBy: "rk-no-such-command").count, 2, RawText.decode(long.said + long.out))
        passes(security.run(["delete-keychain", keychain]), "delete")
        XCTAssertFalse(FileManager.default.fileExists(atPath: keychain))
    }

    // MARK: - A build with a keystore, and making an identity

    private var keystore: [String: String] {
        ["JAVA_HOME": "", "GIVES": "1", "KEY": "the password", "ITEM_OF_KEY": "op://Vault/Key", "RK_KEYSTORE_ITEM_VAR": "ITEM_OF_KEY", "RK_KEYSTORE_ALIAS": "x", "RK_KEYSTORE_SIGNING_NAME": "sample-other", "RK_KEYSTORE_LABEL": "the other",
         "RK_KEYSTORE_FILE_VAR": "KEY_FILE", "RK_KEYSTORE_PASSWORD_VAR": "KEY_PASSWORD", "RK_KEYSTORE_CERT_SHA256": Keytool.pinned(MadeSigning.fingerprint("x")), "OP_SESSION_example": "a session", "RK_ROOT": "\(folder)/app"]
    }
    private let builds = """
        rk_keystore_build() {
          . "$R/holds"
          bash -c 'echo "$KEY_PASSWORD|$(cat "$KEY_FILE")|$(compgen -e | grep -c "^OP_")|${TMPDIR#"$R"}|$(ls "$R/app/out")"' >"$R/built"; echo "$RK_KEYSTORE_THROWAWAY" >>"$R/built"
          echo half >"$RK_ROOT/out/an app.apk"; holds build; echo "the build's own line"; \(#"${ENDS:-:}"#); echo whole >"$RK_ROOT/out/an app.apk"
        }
        RK_KEYSTORE_ARTIFACTS=("out/an app.apk")
        . "$KIT/scripts/keystore-core.sh"
        """
    private var apk: String { read("app/out/an app.apk") }

    func testAKeystoresBuild() throws {
        func old() throws { try write("\(folder)/app/out/an app.apk", "old") }
        for shell in AppHalfTests.shells {
            for (lines, heard) in [("", ""), (source.replacingOccurrences(of: "echo p12", with: "echo 'the password'"), "heard sample-other signed  \(folder)/login\nwent on\n")] {
                try old()
                XCTAssertEqual(wait(try begins(lines + builds, keystore, shell: shell)), 0, said)
                XCTAssertEqual(read("built"), "the password|the password|0|/tmp|\nfalse\n")
                XCTAssertTrue(apk == "whole\n" && read("run.out") == "the build's own line\n" && read("run.err").isEmpty && read("heard") == heard, said)
                XCTAssertFalse(read("keytool").contains("the password"))
                nothingLeft()
            }
            for (ends, status, left) in [("false", Int32(1), ""), ("return 5", 5, ""), ("exit 0", 0, "half\n")] {
                try old()
                XCTAssertEqual(wait(try begins(source.replacingOccurrences(of: "echo p12", with: "echo 'the password'") + builds, keystore.merging(["ENDS": ends]) { $1 }, shell: shell)), status, said)
                XCTAssertEqual(apk, left, ends)
                XCTAssertTrue(read("heard").hasPrefix("heard sample-other \(status == 0 ? "signed" : "failed the build failed") "), read("heard"))
                nothingLeft()
            }
        }
        // The key it is made with is the run's own, and no one is asked for another.
        XCTAssertEqual(wait(try begins(builds + " --throwaway", keystore.merging(["GIVES": ""]) { $1 })), 0, said)
        XCTAssertTrue(read("built").hasSuffix("\ntrue\n") && read("keytool").contains("CN=throwaway") && !read("keytool").contains("-list"), read("built"))
        nothingLeft()
        // Traced by whoever runs it, no key's password is in what it prints, its own nor one made for the run.
        for (lines, words, more) in [("", "", [:]), (source.replacingOccurrences(of: "echo p12", with: "echo 'the password'"), "", [:]), ("", " --throwaway", ["GIVES": ""])] as [(String, String, [String: String])] {
            XCTAssertEqual(wait(try begins("\(lines)set -x\n\(builds)\(words)", keystore.merging(more) { $1 })), 0, said)
            let password = String(read("built").prefix { $0 != "|" })
            XCTAssertTrue(password.utf8.count > 10 && !said.contains(password), said)
            XCTAssertEqual(read("run.err").components(separatedBy: "Shell tracing is off from here").count, 2)
            nothingLeft()
        }
        // One that gave the key and then died: never built, never 0, and told once.
        XCTAssertEqual(wait(try begins("\(source)rk_key_source() { echo 'the password' >\"$5\"; RK_KEY_VIA=remote RK_KEY_PASSWORD='the password'; : \"$no_one_set\"; }\n\(builds)", keystore)), 1, said)
        XCTAssertTrue(apk.isEmpty && read("heard") == "heard sample-other failed the build failed  \(folder)/login\nwent on\n", read("heard"))
        nothingLeft()
        // Stopped as it builds: nothing of it is left to install, nor the key, by a second signal either.
        for signal in [SIGINT, SIGTERM, SIGHUP] {
            try old()
            let pid = try begins(source.replacingOccurrences(of: "echo p12", with: "echo 'the password'") + builds, keystore.merging(["HOLDS": "build"]) { $1 })
            waitFor("reached")
            kill(-pid, signal)
            kill(-pid, SIGINT)
            XCTAssertEqual(wait(pid), 128 + signal, said)
            XCTAssertTrue(apk.isEmpty && read("heard") == "heard sample-other failed the build failed  \(folder)/login\nwent on\n", read("heard"))
            nothingLeft()
        }
    }

    /// A new key is on disk until it is stored. Neither a signal, a second one, nor a terminal that is gone leaves it.
    func testANewKeyThatIsNeverStored() throws {
        try write("\(folder)/tools/op", """
            #!/bin/bash
            . "$R/holds"
            case "$1 $2" in
              "vault list") ;;
              "item get") echo "[ERROR] \\"$3\\" isn't an item." >&2; exit 1 ;;
              "item list") echo '[]' ;;
              "item template") echo '{"fields": [{"id": "password", "purpose": "PASSWORD"}]}' ;;
              *) ls "$R/tmp"/*-*/*.p12 >>"$R/keys"; holds create; exit 1 ;;
            esac
            """)
        for (script, name, says) in [(". \"$KIT/scripts/signing-identity\" create", "releasekit-identity", "bin/signing-identity: op couldn't create \"Item\".\n"), (". \"$KIT/scripts/keystore-new.sh\"", "sample-tool-new-key", "it: op couldn't create 'Key'\n")] {
            let more = keystore.merging(["RK_KEYSTORE_DNAME": "CN=x"]) { $1 }
            func wasThere(_ line: UInt = #line) {
                XCTAssertTrue(read("keys").hasPrefix("\(folder)/tmp/\(name)."), read("keys"), line: line)
                unlink("\(folder)/keys")
            }
            XCTAssertEqual(wait(try begins(script, more)), 1)
            XCTAssertEqual(said, says)
            wasThere()
            nothingLeft()
            XCTAssertEqual(wait(try begins("exec 2> >(exec true)\nsleep 0.2\n\(script)", more)), 1, said)
            wasThere()
            nothingLeft()
            for shell in AppHalfTests.shells {
                for (signal, second) in [(SIGINT, SIGINT), (SIGTERM, SIGTERM), (SIGTERM, SIGINT), (SIGHUP, SIGTERM), (SIGHUP, SIGINT)] {
                    let pid = try begins(script, more.merging(["HOLDS": "create"]) { $1 }, shell: shell)
                    waitFor("reached")
                    kill(-pid, signal)
                    kill(-pid, second)
                    let status = wait(pid)
                    // MEASURED (/bin/bash 3.2): two of them within a fifth of a millisecond end that shell by a fault of its
                    // own, one time in fourteen. Any other ends by either, as it takes two that wait by their numbers.
                    if signal == second || shell != "/bin/bash" { XCTAssertTrue([128 + signal, 128 + second].contains(status) && !said.contains("trap"), "\(shell) \(status) \(said)") }
                    XCTAssertNotEqual(status, 0)
                    wasThere()
                    nothingLeft()
                }
            }
        }
    }

    func testTheScriptsThatMakeKeys() throws {
        // By the app its script is in, from wherever it is run, with neither op nor the two variables.
        let identity = ". \"$KIT/scripts/signing-identity\" \"$@\"", bare = ["RK_TOOL": "", "RK_IDENTITY": "", "RK_RELEASE_SHA1": "", "ACCOUNT": "", "ITEM": "", "PATH": path]
        try write("\(folder)/app/install.app.sh", "RK_TOOL=sample-tool RK_IDENTITY='Example Signing' RK_CERTIFICATE=release.der")
        let certificate = try Self.certificate("one")
        try write("\(folder)/app/release.der", bytes: certificate)
        try write("\(folder)/app/bin/it", identity)
        XCTAssertEqual(wait(try start(["/bin/bash", "\(folder)/app/bin/it", "pin"], in: "/", settings.merging(bare) { $1 })), 0, said)
        XCTAssertEqual(said, "\(Checksum.sha1(certificate))\n")
        XCTAssertEqual(wait(try start(["/bin/bash", "\(folder)/app/bin/it", "show"], settings.merging(bare) { $1 })), 2)
        XCTAssertTrue(read("run.err").hasPrefix("bin/signing-identity: ACCOUNT is not set."), said)
        unlink("\(folder)/app/release.der")
        // Each waits for 1Password in the shell, and makes nothing where it never comes.
        let waits = ["RK_SIGNING_TRIES": "2", "RK_OP_WAIT_TRIES": "2", "RK_SIGNING_PAUSE": "0", "RK_RELEASE_SHA1": "", "RK_KEYSTORE_DNAME": "CN=x"]
        for (script, who) in [(identity.replacingOccurrences(of: "\"$@\"", with: "create"), "bin/signing-identity"), (". \"$KIT/scripts/keystore-new.sh\"", "it")] {
            XCTAssertEqual(wait(try begins(script, keystore.merging(waits) { $1 }.merging(["GIVES": ""]) { $1 })), 1)
            XCTAssertEqual(read("run.err"), "Approve the 1Password prompt to continue...\nWaiting up to 2 minutes for it; Ctrl-C stops.\n\(who): 1Password never approved this shell.\n")
            XCTAssertFalse(exists("keytool"))
            nothingLeft()
        }
    }
}
