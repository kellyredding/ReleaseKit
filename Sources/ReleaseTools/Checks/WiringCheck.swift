import Foundation

/// Whether an app is wired to ReleaseKit (scripts/wiring-check says all it takes): its bin/package and
/// bin/release source this copy's cores, its settings load as the cores read them, its key source and approval
/// source load in the states the app expects, and the words approving a release are held to its names as
/// bin/release holds them.
struct WiringCheck {
    struct Expects: Equatable {
        enum Wants: String { case approves, refuses }
        var root = "", package = "bin/package", release = "bin/release", sandbox = false
        var key: String?, approval: String?, names: String?, others: String?
        var messages: [Message] = []
        struct Message: Equatable { let wants: Wants, text: String }
        var readsRelease: Bool { approval != nil || names != nil || others != nil || !messages.isEmpty }

        static let keyStates = ["own", "none", "missing", "writable", "old", "no-command", "ready"]
        static let approvalStates = keyStates.filter { $0 != "no-command" }

        init(_ words: [String]) throws {
            var at = 0
            while at < words.count {
                let option = words[at]
                at += 1
                if option == "--sandbox" { sandbox = true; continue }
                guard ["--key-source", "--approval-source", "--names", "--other-apps", "--approves", "--refuses", "--root", "--package", "--release"].contains(option) else { throw Refusal("unknown option '\(option)'") }
                guard at < words.count else { throw Refusal("\(option) takes a value") }
                let value = words[at]
                at += 1
                func state(_ states: [String]) throws -> String {
                    guard states.contains(value) else { throw Refusal("\(option) takes \(states.joined(separator: ", ")), not '\(value)'") }
                    return value
                }
                switch option {
                case "--key-source": key = try state(Self.keyStates)
                case "--approval-source": approval = try state(Self.approvalStates)
                case "--names": names = value
                case "--other-apps": others = value
                case "--root": root = value
                case "--package": package = value
                case "--release": release = value
                default: messages.append(Message(wants: option == "--approves" ? .approves : .refuses, text: value))
                }
            }
            guard key != nil || readsRelease else { throw Refusal("takes what the app expects: --key-source, --approval-source or its names") }
        }
    }

    let scripts: String, expects: Expects, root: String
    /// The environment the app's scripts run in, and a folder of the run's own.
    let world: World, scratch: String
    /// Each check's line, as it is known.
    let say: (Bool, String) -> Void

    private func ok(_ words: String) { say(true, words) }
    private func fail(_ words: String) { say(false, words) }

    func run() throws {
        if let key = expects.key { try read(expects.package, "package-core.sh") { try package($0, key) } }
        if expects.readsRelease { try read(expects.release, "release-core.sh", release) }
    }

    /// Runs the app's SCRIPT, as itself, in a shell of its own with no input, and TAKES on from where it
    /// sources CORE, this copy's, with the app's settings loaded.
    private func read(_ script: String, _ core: String, _ takes: (AppHalf) throws -> String?) throws {
        let path = script.hasPrefix("/") ? script : "\(root)/\(script)"
        guard Choices.isFile(path) else { return fail("\(script) isn't there, in \(root)") }
        let folder = "\(scratch)/\(core)", called = "\(folder)/called"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let bash = world.setting("BASH") ?? Programs.find("bash", path: world.environment["PATH"] ?? "") ?? "/bin/bash"
        let shell = AppHalf.Started([bash, "-c", ". \"$RKW_DIR/wiring-core.sh\"; builtin . \"$0\"", path], environment: world.environment.merging(["RKW_DIR": scripts, "RKW_CALLED": called]) { $1 },
                                    in: world.folder, named: "RKW_ASKS", holding: folder)
        // What is still to be said once the shell has ended, as its own last words may say why.
        var reading: String?, reached = false
        func last(_ answer: Answer?) -> String {
            let line = RawText.decode(answer?.out ?? []).components(separatedBy: "\n").last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            return line.map { ": \($0)" } ?? ""
        }
        if let half = shell.half {
            do {
                let named = try half.value("rkw_named") ?? "", name = (named as NSString).lastPathComponent
                reached = true
                if name != core, !Choices.isFile(called) { fail("\(script) sources \(name), not \(core)") }
                if name == core {
                    func real(_ path: String) -> String? { realpath(path, nil).map { found -> String in defer { free(found) }; return String(cString: found) } }
                    let place = real((named as NSString).deletingLastPathComponent.nonEmpty ?? ".")
                    if let place, place == real(scripts) { ok("\(script) sources this copy's \(core)") } else { fail("\(script) sources the \(core) in \(place ?? "a folder that doesn't exist"), not this copy's, in \(scripts)") }
                    if try settings(half, script, core) { reading = try takes(half) }
                }
            } catch let refusal as Refusal { fail("\(script) refuses the app's settings: \(refusal.words)") } catch { reading = "\(script) ended, exit STATUS, reading the app's settings" }
        }
        let answer = shell.end()
        if let what = try? Files.read(called) { return fail("\(script) ran \(RawText.decode(what)) while the app's settings loaded, which nothing there may do") }
        let status = answer.map { "\($0.status)" } ?? "unknown"
        if !reached { fail("\(script) ended, exit \(status), before it sourced ReleaseKit's \(core)\(last(answer))") }
        if let reading { fail(reading.replacingOccurrences(of: "STATUS", with: status) + last(answer)) }
    }

    /// The names install.app.sh shares and releasekit.conf, as the core reads them first.
    private func settings(_ half: AppHalf, _ script: String, _ core: String) throws -> Bool {
        let who = core == "package-core.sh" ? "bin/package" : "bin/release"
        guard try half.run("rkw_speaks", [who], .shell) == 0 else { throw AppHalf.Gone() }
        do {
            _ = try half.share(who: who, scripts: scripts, home: world.environment["HOME"])
            let named = try half.values(["RK_DISPLAY_NAME", "RK_TOOL", "RK_ROOT"])
            if (named["RK_DISPLAY_NAME"] ?? "").isEmpty { try half.set("RK_DISPLAY_NAME", named["RK_TOOL"] ?? "") }
            if let fault = try Choices(at: named["RK_ROOT"]).faults(who: who).first { fail("\(script) refuses the app's settings: \(fault)"); return false }
        } catch let refusal as Refusal { fail("\(script) refuses the app's settings: \(who): \(refusal.words)"); return false }
        ok("\(script) reads the app's settings, releasekit.conf and install.app.sh")
        return true
    }

    private func state(_ what: String, _ got: String?, _ want: String, _ said: String) {
        if got == want { ok("the \(what): \(want)") } else { fail("the \(what): \(got?.nonEmpty ?? "not loaded"), where the app expects \(want)\(said.isEmpty ? "" : ": \(said)")") }
    }
    private func firstLine(_ path: String) -> String { ((try? Files.read(path)).map { RawText.decode($0) } ?? "").components(separatedBy: "\n")[0].replacingOccurrences(of: "\t", with: " ") }

    /// bin/package's part: its targets, its signing settings, as a signing with op reads them, and the key
    /// source, loaded as it is before the checks and the build.
    private func package(_ half: AppHalf, _ key: String) throws -> String? {
        let jobs = try half.values(["RK_PACKAGE_GATES", "RK_PACKAGE_JOBS"]), words = ["RK_PACKAGE_GATES", "RK_PACKAGE_JOBS"].flatMap { Names.words(jobs[$0]) }
        // With the names only, so make wiring-check's two runs start one make.
        if expects.names != nil, !words.isEmpty { targets(words) }
        let errors = "\(scratch)/signing.err", said = "\(scratch)/key-source.err"
        let status = try half.run("rkw_load", ["\(scripts)/signing-env.sh"], .shell, errors: .file(errors))
        guard status == 0 else {
            let line = ((try? Files.read(errors)).map { RawText.decode($0) } ?? "").components(separatedBy: "\n").last { !$0.isEmpty }
            fail("\(expects.package)'s signing settings don't load, exit \(status)\(line.map { ": \($0)" } ?? "")")
            return nil
        }
        ok("\(expects.package)'s signing settings load")
        _ = try half.run("rk_key_source_load", [], .answer, errors: .file(said))
        state("key source", try half.value("RK_KEY_SOURCE_STATE"), key, firstLine(said))
        return nil
    }

    /// A gate or package job that is no .PHONY target with a rule is passed over once a file has its name, and
    /// an old program ships. The database make prints holds the whole environment, so none of it is ever shown.
    private func targets(_ words: [String]) {
        let answer = world.program(["/usr/bin/env", "MAKEFLAGS=", "make", "-C", root, "-pq", ".DEFAULT"], nil)
        guard let answer, let bad = Self.unbuilt(words, answer.out) else { return fail("what make reads in the Makefile couldn't be read, so no gate or package job was held to it") }
        if bad.isEmpty { ok("each of \(expects.package)'s gates and package jobs is a .PHONY target") } else {
            fail("no .PHONY target with a rule in the Makefile, so an earlier build's file could ship: \(bad.joined(separator: ", "))")
        }
    }

    /// Which of WORDS the database of make -p has no .PHONY target with a rule for; nil where it has no files.
    static func unbuilt(_ words: [String], _ database: Bytes) -> [String]? {
        var files = false, skip = false, name = "", rules: Set<String> = [], phony: Set<String> = []
        database.eachLine { bytes in
            let line = RawText.decode(bytes)
            if line == "# Files" { files = true }
            guard files else { return }
            if line == "# Not a target:" { skip = true; return }
            if let first = bytes.first, first != 0x23, first != 0x09, let colon = line.firstIndex(of: ":"), colon != line.startIndex, !line[..<colon].contains("=") {
                name = skip ? "" : String(line[..<colon])
                skip = false
                if line[colon...].dropFirst().contains(where: { $0 != " " && $0 != ":" }) { rules.insert(name) }
            }
            if line.hasPrefix("#  Phony target") { phony.insert(name) }
            if line.hasPrefix("#  commands to execute") { rules.insert(name) }
        }
        return files ? words.filter { !rules.contains($0) || !phony.contains($0) } : nil
    }

    /// bin/release's part: the approval source, loaded as it is before the options, the names words approving
    /// a release must hold, and each message held to them as an answered question is, as both texts.
    private func release(_ half: AppHalf) throws -> String? {
        let said = "\(scratch)/approval-source.err"
        for file in ["approval.sh", "approval-source-load.sh"] {
            guard try half.run("rkw_load", ["\(scripts)/\(file)"], .shell) == 0 else { return "\(expects.release) ended, exit STATUS, reading ReleaseKit's \(file)" }
        }
        _ = try half.run("rk_approval_source_load", [], .answer, errors: .file(said))
        let values = try half.values(["RK_APPROVAL_SOURCE_STATE", "RK_DISPLAY_NAME", "RK_TOOL", "RK_APPROVAL_NAMES", "RK_APPROVAL_OTHER_APPS"])
        if let approval = expects.approval { state("approval source", values["RK_APPROVAL_SOURCE_STATE"], approval, firstLine(said)) }
        judge(Approval.App(display: values["RK_DISPLAY_NAME"] ?? "", tool: values["RK_TOOL"] ?? "", names: values["RK_APPROVAL_NAMES"] ?? "", others: values["RK_APPROVAL_OTHER_APPS"] ?? ""))
        return nil
    }

    func judge(_ app: Approval.App) {
        func joined(_ names: [String]) -> String { names.isEmpty ? "none" : names.joined(separator: ", ") }
        func names(_ what: String, _ got: [String], _ want: String?) {
            guard let want = want.map({ joined(AppWords.names(list: $0)) }), case let got = joined(got) else { return }
            if got == want { ok("\(what): \(got)") } else { fail("\(what): \(got), where the app expects \(want)") }
        }
        names("the app's names", app.all, expects.names)
        names("the other apps' names", AppWords.names(list: app.others), expects.others)
        for message in expects.messages {
            let shown = "\"\(message.text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " "))\""
            let held = Approval.named(app, message: message.text, quoted: message.text, what: "the approving message"), said = held.err.components(separatedBy: "\n")[0]
            switch (message.wants, held.status) {
            case (.approves, 0), (.refuses, 1): ok("\(message.wants): \(shown)")
            case (.approves, 1): fail("approves: \(shown) is refused: \(said)")
            case (.refuses, 0): fail("refuses: \(shown) approves a release of \(app.first)")
            default: fail("\(message.wants): \(shown) can't be held to the app's names: \(said)")
            }
        }
    }

    // MARK: - The command

    private static let usage = """
    usage: wiring-check [--sandbox] [--key-source STATE] [--approval-source STATE]
             [--names NAMES] [--other-apps NAMES] [--approves MESSAGE]... [--refuses MESSAGE]...
             [--root DIR] [--package PATH] [--release PATH]

    """

    static func command(_ words: [String], _ world: World) -> Int32 {
        let scripts = words.first ?? "", words = Array(words.dropFirst())
        if words.contains(where: { ["-h", "--help"].contains($0) }) {
            let lines = ((try? String(contentsOfFile: "\(scripts)/wiring-check", encoding: .utf8)) ?? "").components(separatedBy: "\n")
            return Command.say(Outcome(status: 0, out: lines.dropFirst().prefix { !$0.isEmpty }.map { ($0.hasPrefix("# ") ? String($0.dropFirst(2)) : String($0.dropFirst())) + "\n" }.joined()))
        }
        let expects: Expects
        do { expects = try Expects(words) } catch { return Command.say(Outcome(status: 2, err: "wiring-check: \((error as? Refusal)?.words ?? "")\n" + usage)) }
        return Ending.shared.command {
            var failed = false
            do {
                let scratch = try Scratch.folder("releasekit-wiring-check", world.environment)
                let root = expects.root.nonEmpty ?? AppRoot(scripts: scripts).root(told: world.environment["RK_ROOT"]) ?? world.folder
                var world = world, list: KeychainList?
                if expects.sandbox {
                    list = try KeychainList(world)
                    let given = world.environment
                    world.environment = try Sandbox.environment(given, home: "\(scratch)/home")
                    // The caller's installed key and approval sources count here, as at a release: the check loads
                    // a source, never asks it for anything.
                    for name in Sandbox.machineSettings { world.environment[name] = given[name] }
                    world.program = World.starting(world.environment)
                }
                try WiringCheck(scripts: scripts, expects: expects, root: root, world: world, scratch: scratch) { ok, line in
                    failed = failed || !ok
                    Command.write("\(ok ? "ok   " : "FAIL ") \(line)\n", to: 1)
                }.run()
                if list?.isSame == false {
                    Command.write("  FAIL  this machine's keychain search list changed while the test ran, or lost its login keychain\n", to: 2)
                    failed = true
                }
            } catch {
                Command.write("wiring-check: \((error as? Refusal)?.words ?? (error as? Stop)?.words ?? "it ended partway, so this is a failure")\n", to: 2)
                failed = true
            }
            return failed ? 1 : 0
        }
    }
}
