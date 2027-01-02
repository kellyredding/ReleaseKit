import Foundation

/// The app's own shell as a release asks it: its settings, its hooks, and the programs it starts, each with
/// what the app's scripts export. AppHalf is the real one.
protocol AppShell: AnyObject {
    func values(_ names: [String]) throws -> [String: String]
    func set(_ name: String, _ value: String, exported: Bool) throws
    func unset(_ name: String) throws
    func defines(_ hook: String) throws -> Bool
    func run(_ hook: String, _ arguments: [String], _ place: AppHalf.Place, input: AppHalf.Stream, output: AppHalf.Stream, errors: AppHalf.Stream) throws -> Int32
    /// Whether a hook has ended that shell, by an exit or a failure in it.
    var ended: Bool { get }
}
extension AppHalf: AppShell {}

/// Releases the version in VERSION: `releasekit release KIT ROOT …`, asked by scripts/release-core.sh. It runs
/// the app's checks, packages a signed archive, verifies it, installs it in a throwaway home with the app's
/// make install-test, then tags vX.Y.Z and publishes a GitHub release marked latest.
///
/// From its making on, the archive is in a folder of this run's own, held to the checksum it had there: that
/// one is looked at, installed and uploaded, and dist/ gets a copy.
final class Release {
    /// What the checks that are make targets come to (Gates.swift).
    struct Checks {
        /// Why make wouldn't run them as their Makefile says, and what to change, or nil.
        var narrowed: () throws -> String?
        /// The gates a full check holds.
        var listed: () throws -> [String]
        /// The records as they hold for the tree, the kit and the tools as they are now: asked again once
        /// anything has run.
        var records: () throws -> Records
        /// Runs them side by side, whether every one passed.
        var run: (_ gates: [String], _ logs: String) throws -> Bool
        /// Has each gate that begins on this tree from now on noted.
        var watch: () throws -> Void
        /// When make last began a gate here, in seconds since 1970: nil where it hasn't since `watch`, and no end
        /// of time where that can't be told.
        var began: (_ gate: String) throws -> Double?

        /// The commit GATE passed on, by a record no older than SINCE and, where FULL, one a full check wrote.
        typealias Records = (_ gate: String, _ since: Int, _ full: Bool) throws -> String?
    }

    /// Said already, so the run only ends.
    private static func ended(_ status: Int32) -> Stop { Stop("", status: status) }
    private static let nothingDone = "nothing was tagged or published"

    private let shell: AppShell, world: World, checks: Checks
    private let kit: String, root: String
    private let say: (String) -> Void, complain: (String) -> Void
    private let began = Int(Date().timeIntervalSince1970)

    private var settings: [String: String] = [:]
    private var choices = Choices()
    private var gates: [String] = []
    private var archs = ""
    private var dryRun = false, fresh = false
    private var version = "", commit = "", notes = ""
    private var tag: String { "v\(version)" }
    private var dist: String { "\(root)/dist" }
    private var mark: String { "\(dist)/.checked-commit" }

    /// SAY writes to the script's own output, and COMPLAIN to its stderr, as they are.
    init(_ shell: AppShell, kit: String, root: String, world: World, checks: Checks, say: @escaping (String) -> Void, complain: @escaping (String) -> Void) {
        (self.shell, self.kit, self.root, self.world, self.checks, self.say, self.complain) = (shell, kit, root, world, checks, say, complain)
    }

    static func command(_ words: [String], _ world: World) -> Int32 {
        AppHalf.command("bin/release", world) { half in
            guard words.count >= 2 else { throw Refusal("it is asked by scripts/release-core.sh alone") }
            let release = Release(half, kit: words[0], root: words[1], world: world, checks: .real(half, kit: words[0], root: words[1], world),
                                  say: { Command.write($0, to: 1) }, complain: { Command.write($0, to: 2) })
            return try release.run(Array(words.dropFirst(2)))
        }
    }

    func run(_ arguments: [String]) throws -> Int32 {
        do {
            try read()
            guard try take(arguments) else { return 0 }
            if fresh { try unmark() }
            try approve()
            try refuseEarly()
            guard let earlier = try lookBack() else { return 0 }
            try refuseBeforeChecks()
            step("Releasing \(name) \(version)")
            if let left = earlier.left { step("Finishing an earlier run that left \(left)") }
            let archive = try reused() ?? checkedAndPackaged()
            try verify(archive)
            try install(archive)
            let description = try describe()
            try lastLook()
            try leave(archive)
            if dryRun {
                step("Dry run: stopping before the tag. Archive: \(dist)/\(archive.asset)")
                step("The release description would be:")
                say("\n\(description.text)")
                return 0
            }
            try publish(archive, description.file, earlier)
            return 0
        } catch let stop as Stop {
            if !stop.words.isEmpty { complain("bin/release: \(stop.words)\n") }
            return stop.status
        }
    }

    private func step(_ words: String) { say("==> \(words)\n") }

    // MARK: - Asking the app's shell

    /// A program of the app's or the system's, in a shell of its own.
    private func start(_ words: [String], input: AppHalf.Stream = .nothing, output: AppHalf.Stream = .own, errors: AppHalf.Stream = .own) throws -> Int32 {
        try shell.run(words[0], Array(words.dropFirst()), .aside, input: input, output: output, errors: errors)
    }
    private func passes(_ words: String...) throws -> Bool { try start(words, output: .nothing, errors: .nothing) == 0 }
    /// What it printed, without its last line breaks, and how it ended.
    private func asked(_ words: [String], errors: AppHalf.Stream = .own) throws -> (status: Int32, said: String) {
        questions += 1
        let file = "\(try scratch("questions"))/\(questions)"
        defer { unlink(file) }
        let status = try start(words, output: .file(file), errors: errors)
        guard let said = try? Files.read(file) else { throw Stop("what \(words[0]) said couldn't be read, so \(Self.nothingDone).") }
        return (status, Self.trimmed(RawText.decode(said)))
    }
    private var questions = 0
    /// The same of a git that has to answer, or nil.
    private func git(_ words: String..., errors: AppHalf.Stream = .own) throws -> String? {
        let (status, said) = try asked(["git"] + words, errors: errors)
        return status == 0 ? said : nil
    }
    private static func trimmed(_ text: String) -> String {
        var scalars = text.unicodeScalars[...]
        while scalars.last == "\n" { scalars.removeLast() }
        return String(scalars)
    }
    /// The app's check for private details, all it says on stderr.
    private func search(_ words: String..., in folder: String? = nil) throws -> Bool {
        try start(["/bin/sh", "-c", "cd \"$1\" && shift && exec \"$@\" >&2", "sh", folder ?? root, "bash", "\(root)/scripts/check-disclosure.sh"] + words) == 0
    }

    private var folders: [String: String] = [:]
    /// A folder of this run's own by NAME, gone when it ends.
    private func scratch(_ name: String) throws -> String {
        if let made = folders[name] { return made }
        let made = try Scratch.folder("\(setting("RK_TOOL"))-\(name)", world.environment)
        folders[name] = made
        return made
    }
    /// One that stays where a failure sends whoever reads it there.
    private func logs(_ name: String) throws -> String {
        var template = Array("\(world.setting("TMPDIR") ?? "/tmp")/\(setting("RK_TOOL"))-release-\(name).XXXXXX".utf8CString)
        guard let made = mkdtemp(&template) else { throw Stop("no folder could be made for the logs") }
        return String(cString: made)
    }
    private func write(_ text: String, _ path: String) throws {
        do { try Data(RawText.encode(text)).write(to: URL(fileURLWithPath: path)) } catch { throw Stop("\(path) couldn't be written, so \(Self.nothingDone).") }
    }

    // MARK: - The app's settings

    private static let names = InstallerHalf.shared + [
        "RK_BINARY_ID_PREFIX", "RK_RELEASE_GATES", "RK_DESCRIPTION_NOUN", "RK_VERSION_CHECK", "RK_RELEASE_BRANCH", "RK_RECORD_LINE", "RK_HELP",
        "RK_BINARY_COPIES", "RK_STAGED_PATHS", "RK_ALLOWED_LIBRARY_ROOTS", "RK_ENTITLEMENTS", "RK_RELEASE_SHA1", "RK_PIN_WHERE", "RK_APPROVAL_SOURCE_STATE", "CLAUDECODE"]
    private func setting(_ name: String) -> String { settings[name] ?? "" }
    private func words(_ name: String) -> [String] { Names.words(settings[name]) }
    private var name: String { setting("RK_DISPLAY_NAME") }
    /// Read again after a hook, which may have set any of them.
    private func readAgain() throws { settings = try shell.values(Self.names) }
    private func set(_ name: String, _ value: String) throws {
        try shell.set(name, value, exported: false)
        settings[name] = value
    }
    private func usage<Result>(_ run: () throws -> Result) throws -> Result {
        do { return try run() } catch let refusal as Refusal { throw Stop(refusal.words, status: 2) }
    }

    private func read() throws {
        try readAgain()
        for (name, value) in try usage({ try InstallerHalf.taken(root, here: settings, who: "bin/release", home: world.environment["HOME"]) }) { try set(name, value) }
        // So nothing asked later reads that file for them again.
        try shell.set("rk_settings_shared_root", root, exported: false)
        for name in ["RK_TOOL", "RK_REPO", "RK_ASSET", "RK_IDENTITY", "RK_BINARY_ID_PREFIX", "RK_MIN_MACOS"] where setting(name).isEmpty {
            throw Stop("the app sets no \(name)", status: 2)
        }
        if try shell.defines("rk_release_checks") {
            throw Stop("the release's checks are make targets now, which bin/release runs side by side.\n    name them in RK_RELEASE_GATES and remove rk_release_checks (README.md, \"A gate's record\")", status: 2)
        }
        gates = words("RK_RELEASE_GATES")
        guard !gates.isEmpty else { throw Stop("the app sets no RK_RELEASE_GATES, the make targets every release runs", status: 2) }
        for (index, gate) in gates.enumerated() {
            guard GateRecord.isName(gate) else { throw Stop("RK_RELEASE_GATES takes make targets, not '\(gate)'", status: 2) }
            guard !gates[..<index].contains(gate) else { throw Stop("RK_RELEASE_GATES names \(gate) twice", status: 2) }
        }
        if setting("RK_DISPLAY_NAME").isEmpty { try set("RK_DISPLAY_NAME", setting("RK_TOOL")) }
        if setting("RK_DESCRIPTION_NOUN").isEmpty { try set("RK_DESCRIPTION_NOUN", setting("RK_DISPLAY_NAME")) }
        choices = try usage { try Choices(at: root) }
        let faults = choices.faults(who: "bin/release")
        guard faults.isEmpty else {
            complain(faults.map { $0 + "\n" }.joined())
            throw Self.ended(2)
        }
        archs = try usage { try Names.archs(settings["RK_ARCHS"]) }
        // Its guard wants what release-core.sh defined, and its rk_app_option takes options.
        // What it came to is in its state, but a file that ended the shell as it was read left none that holds.
        let loaded = try shell.run("rk_approval_source_load", [], .answer, input: .own, output: .own, errors: .own)
        if shell.ended { throw Stop("the approval source ended bin/release as it was read, so nothing can approve this release; \(Self.nothingDone).", status: loaded) }
        settings["RK_APPROVAL_SOURCE_STATE"] = try shell.values(["RK_APPROVAL_SOURCE_STATE"])["RK_APPROVAL_SOURCE_STATE"]
    }

    /// The options; false for --help, which is answered here.
    private func take(_ arguments: [String]) throws -> Bool {
        var left = arguments[...]
        while let option = left.first {
            switch option {
            case "--dry-run": dryRun = true
            case "--fresh": fresh = true
            case "-h", "--help":
                say(ReleaseWords.usage + (setting("RK_HELP").isEmpty ? "" : "\n\(setting("RK_HELP"))\n"))
                if try shell.defines("rk_approval_help") {
                    say("\n")
                    _ = try start(["rk_approval_help"], input: .own)
                }
                return false
            default:
                try shell.set("RK_OPTION_TAKES", "1", exported: false)
                guard try shell.defines("rk_app_option") else { throw Stop("unknown option '\(option)'", status: 2) }
                // Its status is its answer, "not mine", rather than a failure, unless it ended the run itself.
                let status = try shell.run("rk_app_option", Array(left), .answer, input: .own, output: .own, errors: .own)
                if shell.ended { throw Self.ended(status) }
                guard status == 0 else { throw Stop("unknown option '\(option)'", status: 2) }
                if try shell.values(["RK_OPTION_TAKES"])["RK_OPTION_TAKES"] == "2" { left = left.dropFirst() }
            }
            left = left.dropFirst()
        }
        guard try shell.run("cd", [root], .shell, input: .own, output: .own, errors: .own) == 0 else { throw Self.ended(1) }
        guard let held = try? Files.read("\(root)/VERSION") else { throw Stop("VERSION couldn't be read.") }
        version = String(RawText.decode(held).unicodeScalars.filter { !$0.properties.isWhitespace })
        return true
    }

    // MARK: - The app's approval, before anything else

    private func approve() throws {
        // An app that names an approval source has said its releases need one; a dry run needs none.
        if !dryRun, ["missing", "writable", "old"].contains(setting("RK_APPROVAL_SOURCE_STATE")) {
            throw Stop("no approval source could be loaded, so nothing can approve this release; a dry run needs none.")
        }
        if try shell.defines("rk_approve") {
            let status = try shell.run("rk_approve", ["\(dryRun)", setting("RK_TOOL"), version], .shell, input: .own, output: .own, errors: .own)
            guard status == 0, !shell.ended else {
                complain("bin/release: not approved; \(Self.nothingDone).\n")
                throw Self.ended(status == 0 ? 1 : status)
            }
        } else {
            // Nothing else approves it: a person's yes at the terminal, never an agent's.
            let answer = Approval.confirmed(dryRun: dryRun, app: name, version: version, agent: !setting("CLAUDECODE").isEmpty, ask: terminal)
            complain(answer.err)
            guard answer.status == 0 else { throw Self.ended(answer.status) }
        }
        try readAgain()
    }
    /// Shows a line at the terminal and reads what is typed there; nil where there is none.
    var terminal: ((String) -> String)? = Approval.terminal

    // MARK: - Everything that can refuse a release, before the slow parts

    private func refuseEarly() throws {
        guard Version.isPlain(version) else { throw Stop("VERSION holds '\(version)', not a version like 1.2.3.") }
        if !setting("RK_VERSION_CHECK").isEmpty {
            let file = setting("RK_VERSION_CHECK")
            let held = (try? Files.read(file.hasPrefix("/") ? file : "\(root)/\(file)")).flatMap { ReleaseWords.version(in: RawText.decode($0)) }
            guard held == version else { throw Stop("\(file) says \(held ?? "nothing") but VERSION says \(version). Bump both.") }
        }
        let main = setting("RK_RELEASE_BRANCH").isEmpty ? "main" : setting("RK_RELEASE_BRANCH")
        guard let branch = try git("rev-parse", "--abbrev-ref", "HEAD") else { throw Stop("git couldn't say which branch this is, so \(Self.nothingDone).") }
        guard branch == main else { throw Stop("releases are made from \(main) (currently on \(branch)). Merge into \(main), then release from it.") }
        guard try treeChanges().isEmpty else { throw Stop("the working tree has changes. Commit them, then release again.") }
        let committed = try committedFiles()
        guard try start(["git", "fetch", "-q", "origin", main, "--tags"]) == 0 else { throw Stop("git couldn't fetch from origin, so \(Self.nothingDone).") }
        // Two answers lost are as alike as two that agree.
        guard let head = try git("rev-parse", "HEAD"), !head.isEmpty, try git("rev-parse", "origin/\(main)") == head else {
            throw Stop("\(main) is not origin/\(main). Pull, or push what is unpushed, and release again.")
        }
        commit = head
        let file = "release-notes/\(tag).md"
        guard access("\(root)/\(file)", F_OK) == 0, (try? Files.read("\(root)/\(file)"))?.isEmpty != true else {
            throw Stop("\(file) is missing. Write the notes with the version bump, and release once they are on \(main).")
        }
        // A file git ignores is no change, and no one has seen it.
        guard committed.contains(file) else { throw Stop("\(file) isn't committed, and git ignores it. Commit it, and release once it is on \(main).") }
        // What is published, read while the tree is the commit's, and never again.
        guard let held = try? Files.read("\(root)/\(file)") else { throw Stop("\(file) couldn't be read, so \(Self.nothingDone).") }
        notes = RawText.decode(held)
        guard try passes("gh", "auth", "status") else { throw Stop("gh is not signed in. Run: gh auth login") }
        try searchFiles()
    }

    /// What git says isn't the commit's. Untracked files are asked for by name, as a gate's record does: git's
    /// settings may hide them, and no check would then ever be on record.
    private func treeChanges() throws -> String {
        guard let said = try git("status", "--porcelain", "--untracked-files=normal") else {
            throw Stop("git couldn't say whether the working tree has changes, so \(Self.nothingDone).")
        }
        return said
    }

    /// The files git has for the commit, by their paths from here. One it was told to overlook is refused: its
    /// status never says that one was changed, and a build would take it for the commit's.
    private func committedFiles() throws -> Set<String> {
        guard let said = try git("ls-files", "-v", "--", ":/"), !said.isEmpty else { throw Stop("git couldn't list the files of this commit, so \(Self.nothingDone).") }
        let files = said.components(separatedBy: "\n"), overlooked = Git.overlooked(files)
        guard overlooked.isEmpty else {
            throw Stop("git was told to overlook changes in \(overlooked.prefix(3).joined(separator: ", "))\(overlooked.count > 3 ? " and \(overlooked.count - 3) more" : ""), so nothing would say what was changed there, and \(Self.nothingDone). Undo it, then release again:\n    git update-index --no-assume-unchanged FILE, or --no-skip-worktree FILE, or git sparse-checkout disable")
        }
        return Set(files.map { String($0.dropFirst(2)) })
    }

    /// The check for private details, run here by the kit whatever a gate's record says: one that passed with no
    /// list, or with another, still leaves a record. --release heeds neither.
    private func searchFiles() throws {
        // bin/vendor writes bin/assemble for an own installer only beside a half.
        let assemble = access("\(root)/vendor/ReleaseKit/bin/assemble", X_OK) == 0 ? "run vendor/ReleaseKit/bin/assemble"
            : "vendor ReleaseKit again, which assembles scripts/check-disclosure.sh from it"
        guard Choices.isFile("\(root)/scripts/check-disclosure.app.sh") else {
            throw Stop("there's no scripts/check-disclosure.app.sh, so nothing would look for private details in this repository's files, and every release needs that check. Write it (\"Private details\" in ReleaseKit's own README.md), \(assemble), commit both files, then release again. The least it can hold:\n    rk_disclosure_kinds() { rk_disclosure_homes \"home folder\" '(?i)example' 'name' 'Shared'; }")
        }
        guard Choices.isFile("\(root)/scripts/check-disclosure.sh") else {
            throw Stop("scripts/check-disclosure.app.sh was never assembled: there's no scripts/check-disclosure.sh, so nothing would look for private details. To write it, \(assemble), commit it, then release again.")
        }
        // Else a whole that looks for nothing would say the release is clean.
        guard try start(["bash", "\(kit)/scripts/vendor-check.sh", "disclosure", root], input: .own) == 0 else {
            throw Stop("scripts/check-disclosure.sh isn't what scripts/check-disclosure.app.sh and ReleaseKit assemble to, so nothing says what it looks for. Put what is the app's own in scripts/check-disclosure.app.sh, \(assemble), commit both files, then release again.")
        }
        guard try search("--release") else {
            throw Stop("the check for private details didn't pass, so \(Self.nothingDone). Put right what it says above, then release again.")
        }
    }

    // MARK: - What an earlier run of this version already did

    private struct Earlier {
        var tagged = false, pushed = false, published = ReleaseWords.Published.none, message = "", left: String?
    }

    /// Nil where the release is complete, which is said here. The tag's message, whole once the approval has run,
    /// is searched before the slow parts: the one to be made, or an earlier run's, not yet pushed.
    private func lookBack() throws -> Earlier? {
        var earlier = Earlier()
        if let at = try git("rev-parse", "-q", "--verify", "refs/tags/\(tag)^{commit}"), !at.isEmpty {
            guard at == commit else { throw Stop("\(tag) already exists at \(at.prefix(12)), not this commit (\(commit.prefix(12))). Bump VERSION first.") }
            earlier.tagged = true
        }
        // 2 is origin's own "no such tag"; any other failure is no answer.
        let origin = earlier.tagged ? try start(["git", "ls-remote", "--exit-code", "-q", "--tags", "origin", "refs/tags/\(tag)"], output: .nothing) : 2
        earlier.pushed = earlier.tagged && origin == 0
        let what = "the tag's message", file = "\(try scratch("text"))/tag-message"
        earlier.message = file
        if !earlier.tagged {
            try write(ReleaseWords.tagMessage(name: name, version: version, record: setting("RK_RECORD_LINE")), file)
            try searchText(file, what, "\(Self.putRight) RK_DISPLAY_NAME, and RK_RECORD_LINE, which the approval may set")
        } else if !earlier.pushed {
            guard let message = try git("for-each-ref", "--format=%(if:equals=tag)%(objecttype)%(then)%(contents)%(end)", "refs/tags/\(tag)") else {
                throw Stop("git couldn't show \(tag)'s message, so \(Self.nothingDone).")
            }
            try write(message + "\n", file)
            // Never for a tag origin may have: deleted here, it would stay published.
            try searchText(file, what, origin == 2 ? "\(tag) is already made, though not pushed, and keeps the message it has: delete that tag, then release again.\n    git tag -d \(tag)"
                : "\(tag) is already made, and origin didn't say whether it was pushed. Release again once it answers.")
        }

        // Anything less than whole, such as the draft gh leaves when an upload fails, is finished rather than made again.
        let (status, said) = try asked(["gh", "release", "view", tag, "--repo", setting("RK_REPO"), "--json", "isDraft,assets", "--jq", ReleaseWords.publishedQuery], errors: .output)
        earlier.published = try ReleaseWords.published(status: status, said: said, asset: setting("RK_ASSET"), tag: tag)
        if earlier.published == .whole, earlier.tagged {
            step("\(name) \(version) is already released from \(commit.prefix(12)): \(page)")
            return nil
        }
        if earlier.tagged {
            earlier.left = "\(tag) \(earlier.pushed ? "tagged and pushed" : "tagged, not pushed")" + (earlier.published == .none ? "" : ", with an incomplete GitHub release")
        } else if earlier.published != .none { earlier.left = "an incomplete \(tag) GitHub release" }
        return earlier
    }
    private var page: String { "https://github.com/\(setting("RK_REPO"))/releases/tag/\(tag)" }

    private static let putRight = "Put right what it says above, then release again.\n    The app's words in it:"
    /// The tag's message and the description hold what no file of the repository does.
    private func searchText(_ file: String, _ what: String, _ toDo: String) throws {
        let name = (file as NSString).lastPathComponent
        guard try search("--release", name, in: (file as NSString).deletingLastPathComponent) else {
            throw Stop("the check of \(what) for private details didn't pass, so \(Self.nothingDone). \(toDo)")
        }
    }

    /// The platform, the tools and the signing settings, refused here rather than after the checks have run for
    /// minutes.
    private func refuseBeforeChecks() throws {
        guard try passes("command", "-v", "op") else { throw Stop("the 1Password CLI (op) is not installed.") }
        guard try passes("command", "-v", "make") else { throw Stop("'make' is not installed.") }
        guard try passes("env", "-u", "MAKEFLAGS", "-u", "MFLAGS", "make", "--no-print-directory", "-n", "install-test") else {
            throw Stop("the Makefile has no install-test target, which every release runs on its signed archive before the tag. Include vendor/ReleaseKit/releasekit.mk in it (README.md, \"In every app\"), then release again.")
        }
        guard try start(["\(root)/bin/package", "--preflight"], input: .own) == 0 else { throw Self.ended(1) }
        try readySigning()
        // The installer's pin and the release's, named in two places, held to one certificate.
        guard choices[.installer] == "assembled" else { return }
        let pin = try usage { try Pin(at: root, home: world.environment["HOME"]) }
        if let pinned = pin.sha1, pinned != setting("RK_RELEASE_SHA1") {
            throw Stop("install.sh pins certificate SHA-1 \(pinned), but this release is signed and verified against \(setting("RK_RELEASE_SHA1")) (\(setting("RK_PIN_WHERE"))): point both at one certificate, then run vendor/ReleaseKit/bin/assemble.")
        }
    }

    /// The one place a release asks signing: whether its settings are all there, and its pin, left in
    /// RK_RELEASE_SHA1 with where the app keeps it in RK_PIN_WHERE. bin/package does the signing itself.
    private func readySigning() throws {
        let signing = try SigningSettings.read(shell, root: root, who: "bin/release", home: world.environment["HOME"])
        _ = try signing.place(shell, who: "bin/release")
        let pin = try signing.pin(folder: root)
        try readAgain()
        try set("RK_RELEASE_SHA1", pin)
    }

    // MARK: - The archive, and the mark that one was checked

    /// Both files of it, in a folder of this run's own.
    private struct Archive {
        let folder: String, asset: String, sum: String
        var path: String { "\(folder)/\(asset)" }
        /// Whether they are still what they were.
        var isWhole: Bool {
            (try? Checksum.sha256(file: path)) == sum && (try? Files.read("\(path).sha256")).map { RawText.decode($0) } == ReleaseWords.sumFile(sum, asset)
        }
    }

    /// The archive a dry run of this commit checked, copied here: that very one, by its checksum, or nil, and then
    /// no mark of an earlier run is left.
    private func reused() throws -> Archive? {
        let asset = setting("RK_ASSET"), folder = try scratch("archive")
        if !fresh, let marked = try? Files.read(mark) {
            try? copyBoth(asset, from: dist, to: folder)
            if let sum = try? Checksum.sha256(file: "\(folder)/\(asset)") {
                let archive = Archive(folder: folder, asset: asset, sum: sum)
                if RawText.decode(marked) == ReleaseWords.mark(commit: commit, sum: sum), archive.isWhole, try stillPasses() {
                    step("Reusing the archive a dry run checked and built for \(commit.prefix(12)) (--fresh to redo)")
                    return archive
                }
            }
            for name in [asset, "\(asset).sha256"] { unlink("\(folder)/\(name)") }
        }
        try unmark()
        return nil
    }
    /// Whether the full check is still on record as it was for the dry run. One that has failed on this same tree
    /// since takes its record away, and the archive is no better than the check it was made after. A gate with no
    /// lists may leave no record either way, so one that has run since the mark has to have a pass from after that.
    private func stillPasses() throws -> Bool {
        let listed = try checks.listed()
        if !listed.isEmpty, try !byFullCheck(listed, checks.records()).missing.isEmpty {
            step("Not reusing the archive a dry run built: no full check that passed is on record for this same tree any more")
            return false
        }
        var about = stat()
        let marked = lstat(mark, &about) == 0 ? Double(about.st_mtimespec.tv_sec) + Double(about.st_mtimespec.tv_nsec) / 1e9 : 0
        for gate in alone(listed) {
            guard let began = try checks.began(gate), began > marked else { continue }
            if began.isFinite, try checks.records()(gate, Int(began), false) != nil { continue }
            step("Not reusing the archive a dry run built: make \(gate) \(began.isFinite ? "has run" : "may have run") since, and no pass of it from then is on record")
            return false
        }
        return true
    }
    /// The gates a full check doesn't hold, which are run by themselves.
    private func alone(_ listed: [String]) -> [String] { gates.filter { !listed.contains($0) && ($0 != "full-check" || listed.isEmpty) } }
    /// The bytes themselves, whatever a name there leads to.
    private func copyBoth(_ asset: String, from: String, to: String) throws {
        for name in [asset, "\(asset).sha256"] { try Data(Files.read("\(from)/\(name)")).write(to: URL(fileURLWithPath: "\(to)/\(name)")) }
    }
    private func unmark() throws {
        guard Artifact.kind(mark) == nil || unlink(mark) == 0 else { throw Stop("the mark an earlier dry run left, \(mark), couldn't be taken away, so \(Self.nothingDone).") }
    }

    private func checkedAndPackaged() throws -> Archive {
        try check()
        // A clean tree with a full check's record can be another commit's.
        try sameCommit("nothing was packaged or signed")
        step("Packaging")
        let asset = setting("RK_ASSET"), folder = try scratch("archive")
        do { if Artifact.kind(dist) != nil { try FileManager.default.removeItem(atPath: dist) } } catch { throw Stop("dist/ couldn't be emptied, so nothing was packaged or signed.") }
        // bin/package takes this for a release's own run by its parent's number, which is this sh's. It holds itself
        // to the commit too, as it begins and again right before it signs.
        let status = try start(["/bin/sh", "-c", "RK_RELEASE_RUN=\"$$ $1 $2\" \"$3\" --sign op --out \"$4\"; exit $?", "sh", "\(since)", commit, "\(root)/bin/package", folder], input: .own)
        guard status == 0 else { throw Self.ended(status) }
        guard let sum = try? Checksum.sha256(file: "\(folder)/\(asset)") else { throw Stop("the package left no archive, so \(Self.nothingDone).") }
        let archive = Archive(folder: folder, asset: asset, sum: sum)
        do {
            try FileManager.default.createDirectory(atPath: dist, withIntermediateDirectories: true)
            try copyBoth(asset, from: folder, to: dist)
        } catch { throw Stop("the archive couldn't be copied to dist/, so \(Self.nothingDone).") }
        step("Wrote \(dist)/\(asset) (\(try asked(["du", "-h", archive.path]).said.split(whereSeparator: \.isWhitespace).first ?? "?"))")
        say("\(dist)/\(asset)\n")
        return archive
    }
    /// After --fresh, no record from before this run began is trusted, here or by bin/package.
    private var since: Int { fresh ? began : 0 }

    /// Refuses a checkout that has moved since.
    private func sameCommit(_ undone: String) throws {
        guard let now = try git("rev-parse", "HEAD"), !now.isEmpty else { throw Stop("git couldn't say which commit the checkout is on, so \(undone).") }
        guard now == commit else {
            throw Stop("the checkout is on commit \(now.prefix(12)) now, not \(commit.prefix(12)), the one this release checked and was approved for, so \(undone). Release again with nothing else moving it.")
        }
    }

    // MARK: - The checks

    private static let noShellcheck = Stop("shellcheck is missing, and the app's checks need it. Run: brew install shellcheck")

    private func check() throws {
        // Asked every time, a gate to run or none: a variable the Makefile names may be read by the package's build
        // too, which a record trusted for its gate never covers.
        if let why = try checks.narrowed() { throw Stop("the checks wouldn't run as their Makefile says: \(why), then release again.") }
        let listed = try checks.listed()
        var records = try checks.records()
        var spared: [(name: String, commit: String)] = [], others = "every check"
        // Each gate alone has 300 seconds of its own, so only a full check, which holds them all to one clock,
        // clears a release, and only one that ended well. Here, before bin/package: nothing has been signed, nor
        // 1Password asked. Alone, as its tests are timed, and what it builds goes where the package's builds do.
        if !listed.isEmpty {
            let before = try byFullCheck(listed, records)
            spared = before.passed
            if !before.missing.isEmpty {
                records = try runFullCheck(listed, for: before.missing)
                spared = []
                others = "every other check"
            }
        }
        // Any other gate that passed on this tree, by its record, isn't run again.
        var left: [String] = []
        for gate in alone(listed) {
            if let commit = try records(gate, since, false) { spared.append((gate, commit)) } else { left.append(gate) }
        }
        GateWords.trusted(spared.map { ($0.commit, "make \($0.name)") }).forEach(step)
        guard !left.isEmpty else { return }
        // releasekit.mk stops such a check at once, but not those started beside it.
        if left.contains(where: ["check", "full-check", "scripts-lint"].contains), try !passes("command", "-v", "shellcheck") { throw Self.noShellcheck }
        step("Running \(spared.isEmpty ? others : "every other check") side by side: \(ReleaseWords.makes(left))")
        // Passing checks can print a great deal, so each one's output is kept in a log shown only on failure. A
        // failing check is fixed, never rerun past.
        let logs = try logs("checks")
        guard try checks.run(left, logs) else { throw Stop("a check failed; nothing was packaged. Fix it, then release again.") }
        try? FileManager.default.removeItem(atPath: logs)
        let changes = try treeChanges()
        guard changes.isEmpty else { throw Stop("the checks modified the working tree:\n\(changes)") }
    }

    /// Every gate a full check holds, as its records have it. Without the whole run's own none counts: each gate is
    /// recorded in a run that failed elsewhere, at its install test or the keychain guard.
    private func byFullCheck(_ listed: [String], _ records: Checks.Records) throws -> (passed: [(name: String, commit: String)], missing: [String]) {
        let whole = try records("full-check", since, false) != nil
        var passed: [(name: String, commit: String)] = [], missing: [String] = []
        for gate in listed {
            if whole, let commit = try records(gate, since, true) { passed.append((gate, commit)) } else { missing.append(gate) }
        }
        return (passed, missing)
    }

    /// The records there are once it has passed.
    private func runFullCheck(_ listed: [String], for missing: [String]) throws -> Checks.Records {
        guard try passes("command", "-v", "shellcheck") else { throw Self.noShellcheck }
        step("Running make full-check, before anything is signed: \(fresh ? "--fresh trusts no record from before" : "no full check is recorded on this same tree"), for \(ReleaseWords.makes(missing)). This takes minutes.")
        // Its own lines are kept too, and are the last thing said when it doesn't pass.
        let file = "\(try scratch("full-check"))/said"
        // Ctrl-C reaches tee as well, which with -i stays for what the check says as it stops.
        let status = try start(["/bin/sh", "-c", "set -o pipefail; file=\"$1\"; shift; \"$@\" 2>&1 | tee -i \"$file\"", "sh", file,
                                "env", "-u", "MAKEFLAGS", "-u", "MFLAGS", "RK_FULL_CHECK_SINCE=\(since)", "make", "--no-print-directory", "full-check"])
        guard status == 0 else {
            complain("bin/release: the full check didn't pass, so nothing was packaged or signed. Fix it, then release again. Its own last words:\n")
            complain(ReleaseWords.lastWords(RawText.decode((try? Files.read(file)) ?? [])).map { $0 + "\n" }.joined())
            throw Self.ended(1)
        }
        let changes = try treeChanges()
        guard changes.isEmpty else { throw Stop("the full check modified the working tree, or something did while it ran:\n\(changes)") }
        // By its records, not by its status: a pass may be of a part, or of another tree.
        let records = try checks.records(), after = try byFullCheck(listed, records)
        guard after.missing.isEmpty else {
            throw Stop("make full-check passed, but no full check is recorded on this same tree for \(ReleaseWords.makes(after.missing)), so nothing was packaged or signed. If the checkout moved to another commit while it ran, release again.")
        }
        return records
    }

    // MARK: - Verifying it, always: a reused archive is looked at as hard as a new one

    private var unpacked: String { "\(folders["verify"] ?? "")/\(setting("RK_TOOL"))" }
    private var updateCommand = ""

    private func verify(_ archive: Archive) throws {
        step("Verifying the archive")
        guard archive.isWhole else { throw Stop("checksum does not match") }
        // Before it is unpacked, and for a dry run's and a reused archive too.
        guard try search("--archive", archive.path) else {
            throw Stop("the check of the archive for private details didn't pass, so \(Self.nothingDone). Put right what it says above, then release again.")
        }
        guard try start(["tar", "-xzf", archive.path, "-C", try scratch("verify")]) == 0 else { throw Stop("the archive couldn't be unpacked, so \(Self.nothingDone).") }
        let installs: (binaries: [String], helpers: [String])?
        if choices[.installer] == "assembled", InstallerHalf.isThere(root) {
            guard let values = InstallerHalf.values(root, ["RK_TOOL", "RK_BINARIES", "RK_HELPERS"], home: world.environment["HOME"]) else { throw Stop("install.app.sh couldn't be read whole, so what it installs isn't known.") }
            installs = (Names.words(values[1].isEmpty ? values[0] : values[1]), Names.words(values[2]))
        } else { installs = nil }
        let copies = words("RK_BINARY_COPIES").map { $0.split(separator: "=", maxSplits: 1).map(String.init) }.filter { $0.count == 2 }
        let look = ArchiveLook(
            folder: unpacked, tool: setting("RK_TOOL"), version: version, commit: String(commit.prefix(12)), pin: setting("RK_RELEASE_SHA1"), prefix: setting("RK_BINARY_ID_PREFIX"),
            installs: installs, copies: Dictionary(copies.map { ($0[0], $0[1]) }) { first, _ in first }, staged: words("RK_STAGED_PATHS").map { $0.split(separator: "=", maxSplits: 1).last.map(String.init) ?? $0 },
            rules: ArtifactRules(archs: words("RK_ARCHS"), minMacOS: setting("RK_MIN_MACOS"), allowedLibraryRoots: words("RK_ALLOWED_LIBRARY_ROOTS")),
            signature: SignatureRules(how: .pinned(name: setting("RK_IDENTITY"), sha1: setting("RK_RELEASE_SHA1")), hardenedRuntime: choices[.hardened_runtime],
                                      entitlements: try SignatureRules.entitlements(words("RK_ENTITLEMENTS"), root: root), prefix: setting("RK_BINARY_ID_PREFIX"), world: world),
            says: { [unowned self] program, quietly in try asked([program, "--version"], errors: quietly ? .nothing : .own).said })
        switch try look.faults() {
        case let faults where !faults.isEmpty:
            faults.forEach { complain("bin/release: \($0)\n") }
            throw Self.ended(1)
        default: break
        }
        updateCommand = try look.check()
        say("    archive verified: \(name) \(version), signed by \(setting("RK_IDENTITY")) (\(setting("RK_RELEASE_SHA1")))\n")

        // The app's own, which says itself why it stops a release.
        guard try shell.defines("rk_verify") else { return }
        step("Running the app's own verification")
        guard try start(["rk_verify", unpacked, version], input: .own) == 0 else { throw Stop("the app's own checks of the archive stopped the release; \(Self.nothingDone).") }
    }

    /// The app's installer test on the very archive that ships, a dry run's and a reused one's too: it builds nothing
    /// of its own, in a throwaway HOME under the keychain guard (bin/install-test). ReleaseKit's own tests skip it
    /// with RKT_SKIP_INSTALL_TEST, honoured only under their marker, RK_SANDBOX, so a real release always runs it.
    private func install(_ archive: Archive) throws {
        if world.setting("RKT_SKIP_INSTALL_TEST") != nil, world.environment["RK_SANDBOX"] == "1" { return }
        step("Installing the archive in a throwaway home: make install-test")
        let folder = try logs("install-test"), log = "\(folder)/install-test.log", began = Date()
        // A reused archive comes here with make's options unasked about, and a shell's own MAKEFLAGS could have the
        // test pass unrun (n, t) or failing (i).
        let status = try start(["env", "-u", "MAKEFLAGS", "-u", "MFLAGS", "RK_INSTALL_TEST_ARCHIVE=\(archive.path)", "make", "--no-print-directory", "install-test"], output: .file(log), errors: .output)
        guard status == 0 else {
            complain("\n--- make install-test failed on the signed archive; its log, \(log):\n\(RawText.decode((try? Files.read(log)) ?? []))")
            throw Stop("the app's installer test failed on the signed archive; \(Self.nothingDone). Fix it, then release again.")
        }
        say("    install-test passed in \(Int(Date().timeIntervalSince(began))) s\n")
        try? FileManager.default.removeItem(atPath: folder)
    }

    // MARK: - Its description, and the last look

    private func describe() throws -> (text: String, file: String) {
        var preamble = ""
        if try shell.defines("rk_description_preamble") {
            let (status, said) = try asked(["rk_description_preamble", version])
            guard status == 0 else { throw Stop("the app's part of the release description failed; \(Self.nothingDone).") }
            preamble = said
        }
        let text = ReleaseWords.Description(
            repository: setting("RK_REPO"), noun: setting("RK_DESCRIPTION_NOUN"), archs: archs, minMacOS: setting("RK_MIN_MACOS"), usesCurl: choices[.fetch] == "curl",
            preamble: preamble, update: updateCommand, notes: notes, record: setting("RK_RECORD_LINE")).text
        let file = "\(try scratch("text"))/release-description"
        try write(text, file)
        try searchText(file, "the release's description", "\(Self.putRight) rk_description_preamble's, release-notes/\(tag).md, and RK_RECORD_LINE, which the approval may set")
        return (text, file)
    }

    /// What the signing read, what looked at the archive and the app's part of the description came from the checkout
    /// after the package's own last look at it. Only once it is still the commit's, file for file, is the archive one
    /// to publish, or to reuse.
    private func lastLook() throws {
        try sameCommit(Self.nothingDone)
        let changes = try treeChanges()
        guard changes.isEmpty else {
            throw Stop("the checkout changed while this release was made, so \(Self.nothingDone):\n\(changes)\n  Put it back, or commit it, then release again. If nothing else was writing in the checkout, the release was: have git ignore dist/, and whatever the app's own checks and hooks write.")
        }
    }

    /// Marks the archive as checked, for the next release.
    private func leave(_ archive: Archive) throws {
        try same(archive, Self.nothingDone)
        try checks.watch()
        try write(ReleaseWords.mark(commit: commit, sum: archive.sum), mark)
    }
    private func same(_ archive: Archive, _ undone: String) throws {
        guard archive.isWhole else { throw Stop("the archive changed after this release checked it, so \(undone). Release again with --fresh, which packages it anew.") }
    }

    // MARK: - Tagging and publishing it

    private func publish(_ archive: Archive, _ notes: String, _ earlier: Earlier) throws {
        // A Ctrl-C leaves no one else to say it.
        let stopped = Ending.shared.add { [complain, tag] in
            complain("bin/release: \(tag) isn't finished: its tag may be pushed, and its GitHub release missing or a draft. Release again, which finishes it.\n")
        }
        defer { Ending.shared.drop(stopped, run: false) }
        if !earlier.tagged {
            step("Tagging \(tag)")
            guard try start(["git", "tag", "-a", tag, "-F", earlier.message, commit]) == 0 else { throw Stop("git couldn't make the tag, so nothing was pushed or published.") }
        }
        if !earlier.pushed {
            step("Pushing \(tag)")
            guard try start(["git", "push", "-q", "origin", tag]) == 0 else { throw Stop("git couldn't push \(tag), so nothing was published. The tag is made here: release again, which finishes it.") }
        }
        // gh reads the files for as long as the upload takes, and these are no one else's.
        try same(archive, "it wasn't published, though \(tag) is pushed")
        let repository = ["--repo", setting("RK_REPO")], files = [archive.path, "\(archive.path).sha256"]
        let title = ["--title", "\(name) \(version)", "--notes-file", notes]
        // Marked latest explicitly, both ways: install.sh installs whatever is latest.
        let calls: [[String]]
        if earlier.published == .none {
            step("Publishing the GitHub release")
            calls = [["create", tag] + repository + title + ["--latest"] + files]
        } else {
            step("Finishing the GitHub release")
            calls = [["upload", tag] + repository + ["--clobber"] + files, ["edit", tag] + repository + title + ["--draft=false", "--latest"]]
        }
        for call in calls where try start(["gh", "release"] + call) != 0 {
            throw Stop("gh couldn't publish the release, though \(tag) is pushed: release again, which finishes it.")
        }
        step("Released \(tag): \(page)")
    }
}
