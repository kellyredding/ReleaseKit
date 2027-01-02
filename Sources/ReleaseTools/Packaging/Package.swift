import Foundation

/// Packages an app: once its checks pass, builds its artifacts, signs each, and writes one archive for its
/// install.sh, <out>/RK_ASSET and its .sha256: `releasekit package KIT ROOT PARENT …`, asked by
/// scripts/package-core.sh, whose shell has the app's settings and hooks and runs each hook it is asked for.
///
/// The archive holds one folder, RK_TOOL, with bin/<each binary>, each .app bundle, the paths RK_STAGED_PATHS
/// names, VERSION, manifest.json, and the signed list of these last (FileList).
final class Package {
    private var world: World
    private let half: AppHalf
    private let kit: String, root: String
    private let choices: Choices
    private let settings: PackageSettings
    private let words: PackageWords
    private let caller: PackageCaller
    private let out: String
    /// The app's names as its scripts and its installer's half set them, for what asks by those.
    private let values: [String: String]
    /// This run, in the record each shared build leaves beside what it made.
    private let runID = "\(getpid())-\(Int(Date().timeIntervalSince1970))"

    private var archive: String { "\(out)/\(settings.asset)" }
    private var logs = ""

    static func command(_ words: [String], _ world: World) -> Int32 {
        AppHalf.command("bin/package", world) { half in
            do {
                guard words.count >= 3 else { throw Stop("it is asked by scripts/package-core.sh alone", status: 2) }
                return try Package(half, kit: words[0], root: words[1], parent: words[2], Array(words.dropFirst(3)), world)?.run() ?? 0
            } catch let stop as Stop {
                if !stop.words.isEmpty { complain("bin/package: \(stop.words)") }
                return stop.status
            }
        }
    }

    static func say(_ text: String) { Command.write("==> \(text)\n", to: 1) }
    static func complain(_ text: String) { Command.write("\(text)\n", to: 2) }

    // MARK: - What it was asked, and for which app

    /// Nil for a question, which is answered here.
    private init?(_ half: AppHalf, kit: String, root: String, parent: String, _ given: [String], _ world: World) throws {
        (self.half, self.kit, self.root) = (half, kit, root)
        var values = try half.values(PackageSettings.names + ["RK_RELEASE_RUN", "RK_INSTALL_TEST_RUN", "RK_INSTALL_TEST_GATES_LATER", "RK_RELEASE_BRANCH"])
        let choices = try Self.refusing(2) { try Choices(at: root) }
        // The names an assembled installer's half shares, set once, there, and read before anything else.
        for (name, value) in try Self.refusing(2, { try InstallerHalf.taken(root, here: values, who: "bin/package", home: world.environment["HOME"]) }) {
            values[name] = value
            try half.set(name, value)
        }
        // So nothing the shell sources later reads them again.
        try half.set("rk_settings_shared_root", root)
        (self.choices, self.values) = (choices, values)
        let asked = Result { try PackageWords(given) }
        do { settings = try PackageSettings(values, choices: choices, root: root, sees: half.defines) } catch {
            // As in run(): an archive an earlier run left is gone before this one refuses.
            if let words = try? asked.get(), words.question == nil, !words.preflight, let asset = values["RK_ASSET"], !asset.isEmpty {
                try? Self.clear("\(words.out.map { world.path($0) } ?? "\(root)/dist")/\(asset)")
            }
            throw error
        }
        for (name, value) in [("RK_DISPLAY_NAME", settings.name), ("RK_SIGNING_LABEL", settings.label), ("RK_SIGNING_PROGRESS_LABEL", settings.progressLabel)] { try half.set(name, value) }
        let faults = choices.faults(who: "bin/package")
        faults.forEach(Self.complain)
        guard faults.isEmpty else { throw Stop("", status: 2) }
        words = try asked.get()
        out = words.out.map { world.path($0) } ?? "\(root)/dist"
        caller = PackageCaller(releaseRun: values["RK_RELEASE_RUN"], installTestRun: values["RK_INSTALL_TEST_RUN"], parent: parent, local: words.isLocal)
        self.world = world
        switch words.question {
        case .help: Command.write(PackageWords.usage(name: settings.name, asset: settings.asset, localSign: choices[.local_sign]), to: 1)
        case .toolchain: Command.write("\(Toolchain.lines(tools: settings.tools, world))\n", to: 1)
        case .xcodeComponents: try Self.refusing(1) { try XcodeComponents(world: world, name: settings.name).check(settings.components, trusting: true) }
        case nil: return
        }
        return nil
    }

    /// RUN, its Refusal a stop of STATUS.
    private static func refusing<Result>(_ status: Int32, _ run: () throws -> Result) throws -> Result {
        do { return try run() } catch let refusal as Refusal { throw Stop(refusal.words, status: status) }
    }

    // MARK: - The whole of it

    private func run() throws -> Int32 {
        // An archive an earlier run left is gone before this one can refuse or fail, so whoever installs what is
        // there next finds this run's or none. Never for the preflight, which writes nothing: a release asks
        // for it before it reuses its dry run's archive.
        if !words.preflight {
            do { try clearArchive() } catch { throw Stop("the archive already in \(out) couldn't be removed, so nothing was packaged.") }
        }
        let gatesLater = try tellTheShell()
        // Once a release: skipped in the run bin/release started, which ran it first.
        if words.preflight || caller.release == nil { try preflight() }
        if words.preflight { return 0 }
        guard FileManager.default.changeCurrentDirectoryPath(root), try half.run("cd", [root], .shell) == 0 else { throw Stop("\(root) couldn't be entered") }
        world.folder = root

        // A release has held its commit to origin's already.
        if caller.release == nil, !CheckoutCurrent.check(root, for: .package, who: "bin/package", release: values["RK_RELEASE_BRANCH"], world) { throw Stop("") }
        let began = try Checkout.read(world.git(root, [:]), or: "git couldn't say whether the working tree has changes; nothing was packaged or signed.")
        if let release = caller.release, began.commit != release.commit {
            throw Stop("the checkout is on commit \(began.commit.prefix(12)) now, not \(release.commit.prefix(12)), the one this release checked and was approved for, so nothing was packaged or signed. Release again with nothing else moving it.")
        }
        if !words.isLocal { try began.holdClean() }
        let gates = try gates(began, later: gatesLater)

        let signing = PackageSigning(half: half, scripts: "\(kit)/scripts", root: root, world: world)
        let sign = try signing.settle(words: words, localSign: choices[.local_sign], pinned: installerPins())
        guard let version = (try? Files.read("\(root)/VERSION")).map({ RawText.decode($0).filter { !$0.isWhitespace } }),
              let commit = world.git(root, [:]).lines(["rev-parse", "--short=12", began.commit])?.first, !commit.isEmpty else { throw Stop("the app's VERSION or its commit couldn't be read") }
        let builtAt = ISO8601DateFormatter().string(from: Date())
        // Private packages are fetched with gh's sign-in, lent to this build alone; one without it goes on, and
        // bin/release has refused already.
        let signIn = try Self.refusing(1) { try GitCredentials.lend(world) }
        if let said = signIn.said { Self.complain("bin/package: \(said)") }
        for (name, value) in signIn.lent { try half.set(name, value, exported: true) }
        Self.say("Packaging \(settings.name) \(version) (\(commit)\(began.isClean ? "" : ", uncommitted changes")), signing: \(sign.mode)")

        let built = try build(gates)
        let staged = try stage(built, version: version, commit: commit)
        // Asked here, as nothing after the signing holds them to anything, so what they read is under the look
        // below.
        let fields = try appFields(version), versions = try binaryVersions(staged, app: version)
        let dirty = try lookAgain(began, commit: commit, signing: sign.mode)
        let from = "\(commit)\(dirty ? ", uncommitted changes" : "")"

        Self.say("Signing \(settings.progressLabel) (\(sign.mode))")
        try write(Bytes("\(version)\n".utf8), to: "VERSION", in: staged)
        func list() throws -> String { try FileList.text(staged.folder, tool: settings.tool, version: version, commit: commit) }
        // What no list can hold is refused before anyone is asked to approve.
        _ = try list()
        try signing.sign(staged.artifacts, listIn: staged.folder, sign, what: "\(settings.name) \(version) (\(from))") { [self] in
            // The manifest holds what each program came to once it was signed, and the list what the manifest did.
            try writeManifest(staged, Self.fields(settings, version: version, commit: commit, dirty: dirty, builtAt: builtAt, sign: sign,
                                                  sums: try signedSums(staged), versions: versions) + fields, version: version)
            try write(RawText.encode(list()), to: FileList.name, in: staged)
        }
        try holdSigned(staged, version: version, commit: commit, sign: sign)
        try writeArchive(staged)
        Self.packaged = true
        // A release says where it puts it itself: this folder is its own, and gone when it ends.
        if caller.release != nil { return 0 }
        let size = world.said(["du", "-h", archive])?.split(whereSeparator: \.isWhitespace).first ?? "?"
        Self.say("Wrote \(archive) (\(size))")
        Command.write("\(archive)\n", to: 1)
        return 0
    }
    private static var packaged = false

    private func clearArchive() throws { try Self.clear(archive) }
    private static func clear(_ archive: String) throws {
        for path in [archive, "\(archive).sha256"] { try Files.remove(path) }
    }

    /// What the app's hooks and jobs, and the builds they start, read of this run; the file an install test
    /// names for the package gates to run with its tests, where it does.
    private func tellTheShell() throws -> String? {
        func export(_ name: String, _ value: String) throws {
            try half.set(name, value, exported: true)
            world.environment[name] = value
        }
        for name in ["RK_RELEASE_RUN", "RK_INSTALL_TEST_RUN", "RK_INSTALL_TEST_GATES_LATER"] {
            try half.unset(name)
            world.environment[name] = nil
        }
        try export("RK_INSTALL_TEST", caller.installTest ? "true" : "false")
        try export("RK_PACKAGE_RUN", runID)
        // Only a package from a checkout may take a source or a package from outside the repository, which no
        // commit holds: one without --local is a release's, or signed ahead for one.
        try export("RK_PACKAGE_OUTSIDE", words.isLocal ? "allowed" : "refused")
        let later = values["RK_INSTALL_TEST_GATES_LATER"].flatMap { $0.isEmpty ? nil : $0 }
        if let later {
            // Heeded for that run alone, as any other package would ship with its gates unrun.
            guard caller.installTest, words.sign == "adhoc" else {
                throw Stop("RK_INSTALL_TEST_GATES_LATER is for the install test's own ad hoc package, and this is another: unset it, and package again.")
            }
            guard later.hasPrefix("/") else { throw Stop("RK_INSTALL_TEST_GATES_LATER takes a file's whole path, not \(later)") }
        }
        // Every build aims at the oldest macOS the app runs on, not the one that builds it, whatever a shell left
        // set. Before the preflight and the gates, so a gate runs, and make is asked why one wouldn't, in the
        // environment the build gets. MEASURED (macOS 26.6, Apple clang 21, GNU Make 3.81, Swift 6.4.4): a
        // build's own setting outranks it, and that one is held to RK_MIN_MACOS with RK_ARCHS.
        try export("MACOSX_DEPLOYMENT_TARGET", "\(settings.minMacOS).0")
        world.program = World.starting(world.environment)
        return later
    }

    // MARK: - Preflight

    private func preflight() throws {
        var about = utsname()
        uname(&about)
        let machine = withUnsafeBytes(of: &about.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let macOS = world.said(["sw_vers", "-productVersion"]) ?? ""
        try Self.holdMachine(machine, macOS: macOS, settings)
        for command in settings.commands(local: words.isLocal, kitTools: Toolchain.kits) where Programs.find(command, path: world.environment["PATH"] ?? "") == nil {
            throw Stop(PackageSettings.missing(command))
        }
        // Asked every time, never trusting a stamp, though a pass is stamped for the build targets that run
        // --xcode-components.
        try Self.refusing(1) { try XcodeComponents(world: world, name: settings.name).check(settings.components, trusting: false) }
        guard try half.defines("rk_preflight") else { return }
        // The last line it prints, on stdout or stderr, is its reason when it refuses.
        let (status, said) = try half.said(by: "rkp_preflight", [root], .aside, errors: .output)
        let lines = Files.trimmed(RawText.decode(said)).components(separatedBy: "\n")
        for line in status == 0 ? lines : lines.dropLast() where !(lines.count == 1 && line.isEmpty) { Self.complain(line) }
        if status != 0 {
            let reason = lines.last!.hasSuffix(".") ? String(lines.last!.dropLast()) : lines.last!
            throw Stop("this machine can't build \(settings.name)\(reason.isEmpty ? "" : ": \(reason)").")
        }
    }
    static func holdMachine(_ machine: String, macOS: String, _ settings: PackageSettings) throws {
        guard machine == "arm64" else { throw Stop("\(settings.name) releases are built on Apple Silicon (arm64) only.") }
        guard let major = Int(macOS.prefix { $0 != "." }), let needed = Int(settings.buildMinMacOS), major >= needed else {
            throw Stop("macOS \(settings.buildMinMacOS) or later is required (this machine runs \(macOS)).")
        }
    }

    // MARK: - The checks

    /// Which package gates are to be run: those no record says passed on this very tree, all of them where it
    /// has changes.
    private func gates(_ began: Checkout, later: String?) throws -> [String] {
        let since = caller.release?.since ?? 0
        // What rk_gate_check, in the app's build, asks by.
        try half.set("rkp_since", "\(since)")
        let now = began.isClean ? GateTree.clean(world.git(root, [:])).map {
            GateNow(at: $0, kit: GateNow.kit("\(kit)/scripts"), toolchain: Toolchain.lines(tools: settings.tools, world))
        } : nil
        let held = PackageGates(settings.gates, now: now, since: since, store: GateStore(home: world.environment["HOME"]))
        trustedGates = GateWords.trusted(held.trusted)
        var left = held.left
        if let later {
            // No record is written here for a gate that didn't run.
            do { try Data(left.map { "\($0)\n" }.joined().utf8).write(to: URL(fileURLWithPath: later)) } catch { throw Stop("the checks' names couldn't be written to \(later)") }
            left.forEach { Self.say("Left for the tests to check: make \($0)") }
            left = []
        }
        // A gate the environment or make's options would narrow is refused before anything is built, as its last
        // line would refuse to record it. Asked every time, a gate to run or none: a variable the Makefile names
        // may be read by a build's make too, which a record trusted for its gate never covers.
        let why: String?
        do { why = try GateQuestions(root: root, world: world).why() } catch {
            throw Stop("make couldn't be asked whether the checks would run as their Makefile says; nothing was packaged or signed.")
        }
        if let why { throw Stop("the checks wouldn't run as their Makefile says: \(why), then package again.") }
        return left
    }
    private var trustedGates: [String] = []

    /// Whether the app's assembled installer holds an archive to a pin, which an ad hoc build fails.
    private func installerPins() -> Bool {
        choices[.installer] == "assembled" && (try? Pin(at: root, home: world.environment["HOME"]))?.sha1 != nil
    }

    // MARK: - The builds

    private struct Built {
        var binaries: [String] = [], bundles: [String] = []
        var helper: String?
        var all: [String] = []
    }

    /// The gates, the app's builds and releasekit-update, side by side, and then the app's own step. Nothing is
    /// staged or signed unless every one passed.
    private func build(_ gates: [String]) throws -> Built {
        logs = try Files.scratch("\(settings.tool)-package", world.environment)
        try half.set("RK_LOG_DIR", logs)
        trustedGates.forEach(Self.say)
        if !gates.isEmpty { Self.say("Checking beside the build: \(gates.map { "make \($0)" }.joined(separator: ", "))") }
        if !settings.jobs.isEmpty { Self.say("Building: \(settings.jobs.map { "make \($0)" }.joined(separator: ", "))") }
        let jobs = "\(logs)/jobs", printed = "\(logs)/built", helper = "\(logs)/helper/releasekit-update"
        try Files.makeFolder(jobs)
        var commands = (gates + settings.jobs).map { ($0, ["make", "--no-print-directory", $0]) } + [("build", ["rkp_build", printed])]
        if let update = settings.update {
            commands.append(("releasekit-update", [CommandLine.arguments[0], "package-helper", kit, helper, logs, settings.minMacOS] + update.archs))
        }
        let result = try AppJobs.run(commands, logs: jobs, half, world)
        guard result.status == 0 else {
            throw Stop(result.failed.isEmpty ? "the checks and the build couldn't run; nothing was packaged or signed."
                : "\(result.failed.joined(separator: ", ")) failed; nothing was packaged or signed.")
        }

        // What rk_build printed is read only now, so it may name what a job was still making.
        var built = Built()
        let prints = "\n  (rk_build prints each artifact's path, one a line, and nothing else on stdout.)"
        guard let lines = try? Files.read(printed) else { throw Stop("what the app's build named couldn't be read") }
        for path in RawText.decode(lines).components(separatedBy: "\n") where !path.isEmpty {
            try hold(path)
            built.all.append(path)
            if Artifact.isBundle(path) { built.bundles.append(path) } else if Files.isProgram(path) { built.binaries.append(path) } else {
                throw Stop("the app's build named \(path), which is no built binary or .app bundle.\(prints)")
            }
        }
        guard !built.all.isEmpty else { throw Stop("the app's build named no binary or .app bundle.\(prints)") }
        if settings.update != nil {
            guard !built.binaries.contains(where: { ($0 as NSString).lastPathComponent == "releasekit-update" }) else {
                throw Stop("the app's build made a releasekit-update, which bin/package builds itself from ReleaseKit's source")
            }
            built.helper = helper
            built.binaries.append(helper)
        }
        try afterBuild(built)
        for path in built.bundles {
            try hold(path)
            try Self.holdBundle(Artifact(path), prefix: settings.prefix)
        }
        return built
    }

    /// The app's own step once every job has ended, on a machine the run no longer loads: its failure stops the
    /// packaging with its own status before anything is signed.
    private func afterBuild(_ built: Built) throws {
        guard try half.defines("rk_after_build") else { return }
        Self.say("Running the app's own step after the build")
        let log = "\(logs)/after-build.log"
        let status = try half.run("rkp_after_build", [built.helper ?? ""] + built.all, .aside, input: .nothing, output: .file(log), errors: .output)
        guard status != 0 else { return }
        let bytes = (try? Files.read(log)) ?? []
        Command.write(Self.tail(bytes), to: 2)
        if let moved = MetalMoved.said(bytes, folder: root, environment: world.environment) { Command.write(moved, to: 2) }
        throw Stop("the app's own step after the build failed; nothing was packaged or signed. Its log: \(log)", status: status)
    }
    static func tail(_ bytes: Bytes, _ count: Int = 40) -> String {
        var lines: [String] = []
        bytes.eachLine { lines.append(RawText.decode($0)) }
        return lines.suffix(count).map { "\($0)\n" }.joined()
    }

    /// Those whose record named this run when it was first looked at.
    private var recorded: Set<String> = []
    /// Refuses what a shared build made at PATH unless it was this run's: an app another build has taken since,
    /// or is writing, or an earlier one's, when no job built it. Asked as soon as the builds end and again once
    /// PATH is copied: a build empties the record before it touches PATH, so one that names this run even then
    /// says the copy is whole. One that had a record and has none is being cleaned away. With none at all, no
    /// shared build made it, and it is taken as it is.
    private func hold(_ path: String) throws {
        let run = BuildRecord.run(path)
        if run == runID { recorded.insert(path); return }
        if run == nil, !recorded.contains(path) { return }
        throw Stop("\((path as NSString).lastPathComponent) isn't the one this package built: another build in this checkout took it, so package again.\n  If nothing else was building here, none of RK_PACKAGE_JOBS built it: name its target there, and in .PHONY.")
    }

    /// A bundle's name, program and identifier, refused before anything is staged.
    static func holdBundle(_ bundle: Artifact, prefix: String) throws {
        let name = bundle.name
        guard !name.contains("\""), !name.contains("\\") else { throw Stop("the bundle \(name) has a quote or a backslash in its name") }
        guard Files.isFile("\(bundle.path)/Contents/Info.plist") else { throw Stop("\(name) has no Contents/Info.plist") }
        let program = bundle.plist("CFBundleExecutable") ?? "", identifier = bundle.plist("CFBundleIdentifier") ?? ""
        guard (try? MachO.isOne("\(bundle.path)/Contents/MacOS/\(program)")) == true else {
            throw Stop("\(name)'s CFBundleExecutable, '\(program)', is no Mach-O file in Contents/MacOS")
        }
        guard identifier == prefix || identifier.hasPrefix("\(prefix).") else { throw Stop("\(name)'s CFBundleIdentifier, '\(identifier)', is not \(prefix) or under it") }
    }

    // MARK: - Staging

    private struct Stage {
        /// The archive's folder, and the one it is in.
        var folder: String, work: String
        /// What is signed: each binary, then each bundle.
        var artifacts: [String] = []
        var bundles: [Artifact] = []
    }

    private func stage(_ built: Built, version: String, commit: String) throws -> Stage {
        let work = try Files.scratch("\(settings.tool)-stage", world.environment)
        Self.packaged = false
        Ending.shared.add { [self] in
            try? Files.remove(work)
            // Logs survive a failure, so the path in the error message still exists. Nor does half an archive, or
            // one with no checksum.
            if Self.packaged { try? Files.remove(logs) } else { try? clearArchive() }
        }
        var stage = Stage(folder: "\(work)/\(settings.tool)", work: work)
        try Files.makeFolder("\(stage.folder)/bin")
        /// A copy by TOOL, and the record held to again once it is whole.
        func copy(_ path: String, to: String, by tool: String) throws {
            let passed = world.start([tool, path, to], errors: .own)?.status == 0
            try hold(path)
            if !passed { throw Stop("\((path as NSString).lastPathComponent) couldn't be copied for the archive") }
        }
        for path in built.binaries {
            let name = (path as NSString).lastPathComponent, to = "\(stage.folder)/bin/\(name)"
            guard Files.kind(to) == nil else { throw Stop("the app's build made two binaries named \(name)") }
            try copy(path, to: to, by: "cp")
            stage.artifacts.append(to)
        }
        for path in built.bundles {
            let name = (path as NSString).lastPathComponent, to = "\(stage.folder)/\(name)"
            guard Files.kind(to) == nil else { throw Stop("the app's build made two bundles named \(name)") }
            try copy(path, to: to, by: "ditto")
            // The staged copy is stamped, never the build's own, before it is signed.
            try Artifact(to).stamp(version: version, commit: commit)
            stage.artifacts.append(to)
            stage.bundles.append(Artifact(to))
        }
        for copy in settings.copies {
            guard Files.isFile("\(stage.folder)/bin/\(copy.source)") else { throw Stop("RK_BINARY_COPIES copies \(copy.source), which the app's build made no binary of") }
            guard Files.kind("\(stage.folder)/bin/\(copy.name)") == nil else { throw Stop("RK_BINARY_COPIES makes \(copy.name), which the app's build already made") }
        }
        for helper in settings.helpers where !Files.isFile("\(stage.folder)/bin/\(helper)") && !settings.copies.contains(where: { $0.name == helper }) {
            throw Stop("RK_HELPERS names \(helper), which the app's build made no binary of")
        }
        for path in settings.staged {
            guard Files.isThere("\(root)/\(path.source)") else { throw Stop("RK_STAGED_PATHS stages \(path.source), which isn't there") }
            guard Files.kind("\(stage.folder)/\(path.destination)") == nil else { throw Stop("RK_STAGED_PATHS stages two things as \(path.destination)") }
            guard world.start(["ditto", "\(root)/\(path.source)", "\(stage.folder)/\(path.destination)"], errors: .own)?.status == 0 else {
                throw Stop("RK_STAGED_PATHS' \(path.source) couldn't be copied for the archive")
            }
        }
        try holdPrograms(stage)

        guard let home = Home.account(world) else { throw Stop("this account's home folder couldn't be looked up, so it can't be taken out of what was built") }
        let folders = BuildPaths.named([root, home, world.environment["HOME"] ?? ""])
        let rules = ArtifactRules(archs: settings.archsSet, minMacOS: settings.minMacOS, allowedLibraryRoots: settings.libraryRoots)
        for artifact in stage.artifacts.map({ Artifact($0) }) {
            try BuildPaths.remove(folders, from: artifact) { from, to in
                guard let answer = world.start(["xcrun", "strip", "-S", "-o", to, from]) else { return "strip couldn't be started" }
                return answer.status == 0 ? nil : Files.trimmed(RawText.decode(answer.out + answer.said))
            }
            try rules.check(artifact)
        }
        return stage
    }

    /// The build's programs and the installer's, held to each other before anything is signed: one alone in
    /// either would never install.
    private func holdPrograms(_ stage: Stage) throws {
        guard choices[.installer] == "assembled", InstallerHalf.isThere(root) else { return }
        guard let named = InstallerHalf.values(root, ["RK_TOOL", "RK_BINARIES", "RK_HELPERS"], home: world.environment["HOME"]) else {
            throw Stop("install.app.sh couldn't be read whole, so which programs it installs isn't known")
        }
        let faults = ArtifactRules.programFaults(made: try programs(stage) + settings.copies.map(\.name),
                                                 binaries: Names.words(named[1].isEmpty ? named[0] : named[1]), helpers: Names.words(named[2]))
        faults.forEach { Self.complain("bin/package: \($0)") }
        if !faults.isEmpty { throw Stop("") }
    }
    private func programs(_ stage: Stage) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: "\(stage.folder)/bin").sorted(by: Files.bytesBefore)
    }

    private func appFields(_ version: String) throws -> [Manifest.Named] {
        guard try half.defines("rk_manifest_fields") else { return [] }
        let (status, said) = try half.said(by: "rk_manifest_fields", [version])
        guard status == 0 else { throw Stop("the app's own manifest fields failed; nothing was packaged.") }
        return try AppFields.read(RawText.decode(said))
    }

    // MARK: - The checkout again

    /// Whether what was built is to be marked as one of a checkout with changes.
    ///
    /// Every artifact is stamped with the commit read before minutes of building, and the manifest says whether
    /// the files were its own, so both are held to the checkout once everything that builds has ended and
    /// everything staged is copied, and before anything is signed. A package to be signed with the release
    /// identity is refused, a local one too: its builder began clean and means to ship that commit, and an
    /// approval given for a build marked otherwise is spent for nothing. Any other local package is marked, on
    /// the commit it began on. One that began with changes is marked so already, since its builder knew.
    private func lookAgain(_ began: Checkout, commit: String, signing: String) throws -> Bool {
        guard began.isClean else { return true }
        let now = try Checkout.read(world.git(root, [:]), or: "git couldn't read the checkout again after the build; nothing was packaged or signed.")
        let changes = now.changes(since: began)
        guard !changes.isEmpty else { return false }
        if !words.isLocal || signing == "op" {
            throw Stop("the checkout changed while it was being built, so what was built isn't commit \(commit); nothing was packaged or signed. Since it began:\n\(changes)\n  Package again with nothing else writing in the checkout. If nothing else was, the app's own build or checks did: have git ignore a new file they write, and commit a tracked one as they write it.")
        }
        Self.say("The checkout changed while it was being built, so this is marked as \(commit) with uncommitted changes. Since it began:\n\(changes)")
        return true
    }

    // MARK: - As it is signed, and once it is

    private func write(_ bytes: Bytes, to name: String, in stage: Stage) throws { try Data(bytes).write(to: URL(fileURLWithPath: "\(stage.folder)/\(name)")) }

    /// What each program comes to, its signature in it, each copy made first: a copy carries its source's
    /// signature, byte for byte.
    private func signedSums(_ stage: Stage) throws -> [Manifest.Named] {
        for copy in settings.copies {
            guard world.start(["cp", "-p", "\(stage.folder)/bin/\(copy.source)", "\(stage.folder)/bin/\(copy.name)"], errors: .own)?.status == 0 else { throw Stop("\(copy.name) couldn't be copied from \(copy.source)") }
        }
        return try programs(stage).filter { Files.isFile("\(stage.folder)/bin/\($0)") }.map { .init(name: $0, value: try Artifact("\(stage.folder)/bin/\($0)").checksum()) }
    }

    private func writeManifest(_ stage: Stage, _ fields: [Manifest.Named], version: String) throws {
        let bundles = try stage.bundles.map {
            Manifest.Bundle(name: $0.name, identifier: $0.plist("CFBundleIdentifier") ?? "", version: version, sha256: try $0.checksum())
        }
        let text = Manifest(fields: fields, bundles: bundles).text
        try write(RawText.encode(text), to: "manifest.json", in: stage)
        // A field of the app's that isn't JSON would reach every install record.
        guard world.start(["plutil", "-convert", "xml1", "-o", "/dev/null", "--", "\(stage.folder)/manifest.json"])?.status == 0 else {
            throw Stop("manifest.json is not JSON a property list can hold; check the app's manifest fields:\n\(text)")
        }
    }

    /// Every signature as the app's settings ask for it: each program's, each bundle's, and the list's.
    private func holdSigned(_ stage: Stage, version: String, commit: String, sign: PackageSigning.Settled) throws {
        let rules = SignatureRules(how: sign.mode == "op" ? .identity : .adhoc, hardenedRuntime: choices[.hardened_runtime], entitlements: settings.entitlements,
                                   prefix: settings.prefix, world: world)
        for name in try programs(stage) where Files.isFile("\(stage.folder)/bin/\(name)") {
            let signedAs = settings.copies.first { $0.name == name }?.source ?? name
            try rules.check("\(stage.folder)/bin/\(name)", bundle: false, identifier: "\(settings.prefix).\(signedAs)", label: name)
        }
        for bundle in stage.bundles {
            try rules.check(bundle: bundle, identifier: bundle.plist("CFBundleIdentifier") ?? "")
            try bundle.checkStamp(version: version, commit: commit)
        }
        try rules.check("\(stage.folder)/\(FileList.name)", bundle: false, identifier: "\(settings.prefix).\(FileList.name)", label: FileList.name, detached: "\(stage.folder)/\(FileList.signature)")
    }

    /// Each binary's version, as the manifest gives them; nil for an archive with no RK_TOOL. They are asked for
    /// before the signing, which stops for nothing of the app's.
    private func binaryVersions(_ stage: Stage, app: String) throws -> [Manifest.Named]? {
        let names = try (programs(stage) + settings.copies.map(\.name)).sorted(by: Files.bytesBefore)
        let versions = try names.compactMap { name in try binaryVersion(name, app: app).map { Manifest.Named(name: name, value: $0) } }
        return names.contains(settings.tool) ? versions : nil
    }

    /// A binary's version: RK_TOOL's is VERSION's, a helper has none, and another's is what the app says.
    private func binaryVersion(_ name: String, app: String) throws -> String? {
        if name == settings.tool { return app }
        guard !settings.helpers.contains(name), try half.defines("rk_binary_version") else { return nil }
        let (status, said) = try half.said(by: "rk_binary_version", [name])
        guard status == 0 else { throw Stop("the app's version for bin/\(name) couldn't be read; nothing was packaged.") }
        let version = Files.trimmed(RawText.decode(said))
        guard !version.isEmpty else { return nil }
        guard AppFields.isVersion(version) else { throw Stop("the app's version for bin/\(name) is '\(version)', not a version like 1.2.3.") }
        return version
    }

    /// The manifest's own fields, a line each, in the order they are read.
    static func fields(_ settings: PackageSettings, version: String, commit: String, dirty: Bool, builtAt: String, sign: PackageSigning.Settled,
                       sums: [Manifest.Named], versions: [Manifest.Named]?) -> [Manifest.Named] {
        func text(_ name: String, _ value: String) -> Manifest.Named { Manifest.text(name, value) }
        var fields = [text("version", version), text("commit", commit), .init(name: "dirty", value: "\(dirty)"), text("built_at", builtAt), text("signing", sign.mode)]
        // The release certificate's pin, which signing held the identity to, so an install's doctor holds each
        // signer to it; an ad hoc build records none.
        if let pin = sign.pin { fields.append(text("certificate_sha1", pin)) }
        fields += Manifest.sums(sums) + [text("archs", settings.archs.joined(separator: " ")), text("min_macos", settings.minMacOS)]
        if let versions { fields.append(Manifest.versions(versions)) }
        if !settings.grants.isEmpty { fields.append(text("privacy_grants", settings.grants.joined(separator: " "))) }
        if let registers = settings.launchServices { fields.append(.init(name: "launch_services", value: registers)) }
        // releasekit-update's settings, read back from the install record, which is this manifest's copy.
        if let update = settings.update {
            let named = [("command", Manifest.json(update.command)), ("repository", Manifest.json(update.repository)), ("asset", Manifest.json(settings.asset)),
                         ("checkout_markers", Manifest.json(update.markers)), ("installs", Manifest.json(update.installs)), ("fetch", Manifest.json(update.fetch)),
                         ("display_name", Manifest.json(settings.name))]
            fields.append(.init(name: "update", value: "{\(named.map { "\"\($0.0)\": \($0.1)" }.joined(separator: ", "))}"))
        }
        return fields
    }

    private func writeArchive(_ stage: Stage) throws {
        try Files.makeFolder(out)
        // tar records this account's name and number, and each file's attributes and flags as ._ entries or extra
        // records, unless told not to. macOS's own by its path: another on PATH may not take these options.
        var given = world.environment
        given["COPYFILE_DISABLE"] = "1"
        guard world.start(["/usr/bin/tar", "--uid", "0", "--gid", "0", "--uname", "root", "--gname", "wheel", "--no-xattrs", "--no-fflags",
                           "-czf", archive, "-C", stage.work, settings.tool], environment: given, errors: .own)?.status == 0 else { throw Stop("the archive couldn't be written") }
        let sum = try Checksum.sha256(file: archive)
        try Data("\(sum)  \(settings.asset)\n".utf8).write(to: URL(fileURLWithPath: "\(archive).sha256"))
    }
}

/// The commit a checkout is on, and each file git says isn't that commit's, untracked ones too, by name, or a
/// person's status.showUntrackedFiles=no would hide them. One git was told to overlook may be changed, and no
/// status says so: a checkout with one is never clean.
struct Checkout: Equatable {
    var commit: String, files: [String], overlooked: [String] = []
    var isClean: Bool { files.isEmpty && overlooked.isEmpty }

    static func read(_ git: Git, or unread: String) throws -> Checkout {
        guard let commit = git.lines(["rev-parse", "HEAD"])?.first, commit.utf8.count >= 40,
              let files = git.lines(["status", "--porcelain", "--untracked-files=normal"]), let all = git.lines(Git.everyFile) else { throw Stop(unread) }
        return Checkout(commit: commit, files: files, overlooked: Git.overlooked(all))
    }

    /// What is no longer as it was in BEFORE, a clean one: a line each, or "".
    func changes(since before: Checkout) -> String {
        ((commit == before.commit ? [] : ["now on commit \(commit.prefix(12))"]) + files + overlooked.map { "git was told to overlook \($0)" })
            .map { "    \($0)" }.joined(separator: "\n")
    }

    /// Refuses one that isn't its commit's alone, for a package that is to be.
    func holdClean() throws {
        guard files.isEmpty else { throw Stop("the working tree has changes. Commit them, or use --local.") }
        guard overlooked.isEmpty else {
            throw Stop("git was told to overlook changes in \(overlooked.prefix(3).joined(separator: ", "))\(overlooked.count > 3 ? " and \(overlooked.count - 3) more" : ""), so nothing would say what was changed there, and nothing was packaged or signed. Undo it, then package again, or use --local:\n    git update-index --no-assume-unchanged FILE, or --no-skip-worktree FILE, or git sparse-checkout disable")
        }
    }
}

/// Jobs that the app's own shell runs, as some are functions only it has, each in a process group of its own and
/// watched from here.
enum AppJobs {
    static func run(_ jobs: [(name: String, command: [String])], logs: String, stopOnFailure: Bool = true, _ half: AppHalf, _ world: World) throws -> SideBySide.Result {
        let state = State()
        var run = SideBySide(logs: logs)
        // A signal is Ending's to hear, and its clean-up, which stops them, ends only once every job has.
        (run.stopOnFailure, run.signals, run.caller) = (stopOnFailure, [], nil)
        (run.environment, run.folder) = (world.environment, world.folder)
        run.asked = { state.lock.withLock { state.isStopping ? SIGTERM : nil } }
        run.grace = SideBySide.grace(world.environment["RK_SIDE_BY_SIDE_GRACE"]).seconds
        let watch = run.watch
        func stop() {
            let isWatched = state.lock.withLock { state.isStopping = true; return state.isWatched }
            if isWatched { state.ended.wait() } else if !state.started.isEmpty { _ = watch(state.started) }
        }
        let id = Ending.shared.add(stop)
        defer { Ending.shared.drop(id, run: false) }
        run.clear(jobs.map(\.name))
        let groups = "RK_SIDE_BY_SIDE_GROUPS", around = world.environment[groups]
        do {
            for job in jobs {
                try half.set(groups, (around.map { "\($0)\n" } ?? "") + "\(logs)/\(job.name).groups", exported: true)
                let process = try half.start(job.command[0], Array(job.command.dropFirst()), output: .file("\(logs)/\(job.name).log"), statusFile: "\(logs)/\(job.name).status")
                state.started.append((job.name, process.process))
            }
            if let around { try half.set(groups, around, exported: true) } else { try half.unset(groups) }
        } catch { stop(); throw error }
        guard state.lock.withLock({ state.isWatched = !state.isStopping; return state.isWatched }) else { Ending.shared.park(); throw Stop("") }
        let result = watch(state.started)
        state.ended.signal()
        // Stopped by a signal, only the clean-up goes on.
        if result.interrupted != nil { Ending.shared.park() }
        return result
    }

    private final class State: @unchecked Sendable {
        let lock = NSLock(), ended = DispatchSemaphore(value: 0)
        var started: [(name: String, pid: pid_t)] = [], isStopping = false, isWatched = false
    }
}
