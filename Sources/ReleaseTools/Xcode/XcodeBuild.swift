import Foundation

/// Builds a scheme of the Xcode project that project.yml describes, the same in every app (README.md, "An
/// app built with Xcode"): `releasekit xcode-build KIT …`, started by scripts/xcode-build in the folder that
/// holds project.yml.
///
/// What is built is removed first and, unless the build passes, last, so what is at its path is always this
/// build's or nothing. Every path here is from that folder.
final class XcodeBuild {
    private let world: World
    /// The copy of ReleaseKit it runs from, by the app's own name for it.
    private let kit: String
    private let request: XcodeRequest
    /// The app whose copy that is.
    private let root: String
    private let here: String
    private let say: (String) -> Void
    /// bin/package's terminal, where it has one and this can write to it.
    private let terminal: Int32?

    private static let own = "build/.releasekit"
    private var folderLock: Lock?
    private var had: [String] = [], outsideSaid: Set<String> = []
    private var passed = false
    private var tee: Tee?

    init(kit: String, request: XcodeRequest, world: World, terminal: Int32?, say: @escaping (String) -> Void) throws {
        // The app's own files say these, never the environment.
        var world = world
        for name in ["RK_ROOT", "RK_ARCHS"] { world.environment[name] = nil }
        (self.world, self.kit, self.request, self.terminal, self.say) = (world, kit, request, terminal, say)
        guard Files.isFile("\(world.folder)/project.yml") else { throw Stop("there's no project.yml in \(world.folder)") }
        guard let root = AppRoot(scripts: "\(kit)/scripts").around else { throw Stop("it runs from an app's vendor/ReleaseKit, not from \(kit)") }
        guard let here = Outside.real(world.folder) else { throw Stop("\(world.folder) can't be read") }
        (self.root, self.here) = (root, here)
    }
    deinit { folderLock?.letGo() }

    static func command(_ words: [String], _ world: World, terminal: Int32?) -> Int32 {
        func say(_ text: String) { Command.write(text, to: 2) }
        guard let kit = words.first, let request = XcodeRequest(Array(words.dropFirst())) else {
            say("\(XcodeRequest.usage)\n")
            return 2
        }
        let ending = Ending.shared
        // What it started is waited for, or it could write the app after the clean-up.
        ending.patience = 3600
        ending.heed(startedInBackground: false) { number in signal(number, SIG_DFL); raise(number) }
        var status: Int32
        do { status = try XcodeBuild(kit: kit, request: request, world: world, terminal: terminal, say: say).run() } catch {
            let stop = error as? Stop ?? Stop((error as? Refusal)?.words ?? "it ended partway, so this is a failure")
            if !stop.words.isEmpty { say("xcode-build: \(stop.words)\n") }
            status = stop.status
        }
        if let number = ending.settle() { signal(number, SIG_DFL); raise(number) }
        return status
    }

    func run() throws -> Int32 {
        try refuseLinks(["build", Self.own] + request.writes)
        switch request.verb {
        case .generate:
            try claim()
            _ = try generate()
            return 0
        case .clean:
            let apps = apps()
            try refuseRunning(apps)
            try remove(apps)
            try Files.remove(at("build"))
            return 0
        case .run:
            try lockFolder()
            if let check = world.setting("RK_CHECK_RUN"), Files.words(at(checked)) != check {
                throw Stop("what is in \(name)/\(request.folder), \(request.configuration), isn't this check's: another build in this checkout came after it, or none of the check's builds makes it. Nothing was run.")
            }
            return runCommand()
        case .build: return try build()
        }
    }

    // MARK: - The build

    private func build() throws -> Int32 {
        try claim()
        try lockFolder()
        try refuseRunning(request.made)
        note()
        try Files.makeFolder(at(request.place))
        try Data().write(to: URL(fileURLWithPath: at(checked)))
        Ending.shared.add { [self] in cleanUp() }
        try remove(request.made)

        // The app ships for the architectures install.app.sh lists. Anything else runs here.
        let shipped = try request.app != nil && request.configuration == "Release" ? archs() : nil
        let version = (try? Files.read("\(root)/VERSION")).map { RawText.decode($0).filter { !$0.isWhitespace } }
        if request.app != nil, Files.isProgram("\(root)/bin/package") { try pass(["\(root)/bin/package", "--xcode-components"]) }

        let project = try generate()
        try lookOutside(project)
        if request.app != nil {
            // The app's JavaScript, in this folder and in what the project takes from beside it: a link within
            // this folder to there is read with the folder.
            let beside = try Outside.takes(top: ".", here: here, project: project).filter { $0.hasPrefix("../") || $0.hasPrefix("/") }
            try pass(["\(kit)/scripts/js-check", "."] + beside)
        }
        let status = try xcodebuild(project, archs: shipped, version: version)
        guard status == 0 else { return status }
        // The packages its own packages take are known only now.
        if try takesPackages(project) { try lookOutside(project, state: "\(request.folder)/SourcePackages/workspace-state.json") }

        for path in request.made {
            var program = path
            if path.hasSuffix(".app"), Files.kind(at(path)) != .link {
                forget(path)
                program += "/Contents/MacOS/\(Artifact(at(path)).plist("CFBundleExecutable") ?? "")"
            }
            var about = stat()
            guard Files.kind(at(path)) != .link, Files.isProgram(at(program)), stat(at(program), &about) == 0, about.st_size > 0 else {
                throw Stop("xcodebuild passed but made no \((path as NSString).lastPathComponent). Is that the name of what \(request.scheme) makes?")
            }
        }
        for path in request.made { try BuildRecord.write(at(path), run: world.environment["RK_PACKAGE_RUN"]) }
        try Data("\(world.environment["RK_CHECK_RUN"] ?? "")\n".utf8).write(to: URL(fileURLWithPath: at(checked)))
        passed = true
        return request.command.isEmpty ? 0 : runCommand()
    }

    /// Unless it passed, nothing is left of it: not what was there before it either, which it says.
    private func cleanUp() {
        // xcodebuild last of all: it could write the app, and register it, after this.
        tee?.finish()
        guard !passed else { return }
        try? remove(request.made)
        guard !had.isEmpty else { return }
        say("xcode-build: the last build's \(had.joined(separator: ", ")) was removed before this one began, and this one didn't pass, so there's none in \(name)/\(request.place) until a build passes.\n")
    }

    private func xcodebuild(_ project: String, archs: String?, version: String?) throws -> Int32 {
        var about = utsname()
        uname(&about)
        let machine = withUnsafeBytes(of: &about.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let log = at("\(request.folder)/.releasekit.log")
        guard let tee = Tee(log) else { throw Stop("the build's log couldn't be written") }
        self.tee = tee
        var lent = world.environment
        if try takesPackages(project) {
            // gh's sign-in, lent to a build that fetches packages, and to nothing after it.
            guard let sign = GitSignIn.lent(kit: kit, who: "xcode-build", world) else { tee.finish(); return 1 }
            tee.write(sign.said)
            lent.merge(sign.environment) { $1 }
        }
        let words = request.words(project: project, machine: machine, archs: archs, version: version)
        let answer = world.start(["\(kit)/test/saved-env", "\(request.folder)/Build", "\(request.folder)/Logs", "--", "\(kit)/bin/clean-env"] + words,
                                 environment: lent, input: .own, out: .to(tee.input), errors: .output, holding: [folderLock?.descriptor].compactMap { $0 })
        tee.finish()
        guard let answer else { throw Stop("xcodebuild couldn't be started") }
        if answer.status != 0, let moved = MetalMoved.said((try? Files.read(log)) ?? [], folder: here, environment: world.environment) { say(moved) }
        return answer.status
    }

    /// What was built, with the next build in that folder waiting until it has ended; but what it leaves
    /// running isn't handed the lock, or that would hold up every later build.
    private func runCommand() -> Int32 {
        guard let answer = world.start(request.command, input: .own, out: .own, errors: .own, holding: [terminal].compactMap { $0 }) else {
            say("xcode-build: \(request.command[0]): command not found\n")
            return 127
        }
        return answer.status
    }

    private func archs() throws -> String {
        do {
            let taken = try InstallerHalf.taken(root, ["RK_ARCHS"], here: [:], who: "xcode-build", home: world.environment["HOME"])["RK_ARCHS"]
            _ = try Names.archs(taken)
            return taken ?? "arm64"
        } catch let refusal as Refusal { throw Stop(refusal.words, status: 2) }
    }

    // MARK: - The project

    /// Writes the project, unless it is already what project.yml makes: XcodeGen takes the old one away first,
    /// under a build that may be reading it. So it is made in a folder of its own, and what XcodeGen says now
    /// and what is here are each held to what they were when it was last written. The two can't be held to
    /// each other, since a path outside this folder is written from where the project is.
    private func generate() throws -> String {
        let made = "\(Self.own)/project"
        let lock = try lock(Self.own + "/project.lock", "build's project")
        defer { lock.letGo() }
        guard find("xcodegen") != nil else { throw Stop("xcodegen is missing. Run: brew install xcodegen") }
        func xcodegen(_ words: String...) throws { try pass(["\(kit)/bin/clean-env", "xcodegen", "generate"] + words, out: .to(2), holding: [lock.descriptor]) }
        try Files.remove(at(made))
        try Files.makeFolder(at(made))
        try xcodegen("--quiet", "--spec", "project.yml", "--project", made)
        guard let project = (try? FileManager.default.contentsOfDirectory(atPath: at(made)))?.sorted().first(where: { $0.hasSuffix(".xcodeproj") && !$0.hasPrefix(".") }),
              Files.isFile(at("\(made)/\(project)/project.pbxproj")) else { throw Stop("xcodegen made no project from project.yml") }
        let sums = try Self.sums(at(made), project)
        try Files.remove(at(made))
        let kept = at("\(Self.own)/project.sums")
        if try !Files.isFile(at("\(project)/project.pbxproj")) || (try? Files.read(kept)) != Bytes((sums + Self.sums(here, project)).utf8) {
            try xcodegen()
            try Data((sums + Self.sums(here, project)).utf8).write(to: URL(fileURLWithPath: kept))
        }
        return project
    }

    /// What XcodeGen wrote in FOLDER, a checksum a file, less what Xcode keeps there: a person's own state,
    /// the packages' versions.
    static func sums(_ folder: String, _ project: String) throws -> String {
        guard Files.isFolder("\(folder)/\(project)") else { return "-\n" }
        return try Files.tree("\(folder)/\(project)").filter { entry in
            let name = (entry.path as NSString).lastPathComponent
            return entry.kind == .file && (name == "project.pbxproj" || name == "contents.xcworkspacedata" || "/\(entry.path)".contains("/xcshareddata/xcschemes/"))
        }.map { "\(try Checksum.sha256(file: "\(folder)/\(project)/\($0.path)"))  \($0.path)\n" }.joined() + "-\n"
    }

    /// Whether the project takes packages, in whatever file project.yml names them.
    private func takesPackages(_ project: String) throws -> Bool {
        guard let bytes = try? Files.read(at("\(project)/project.pbxproj")) else { throw Stop("\(project)/project.pbxproj can't be read") }
        let text = RawText.decode(bytes)
        return ["Local", "Remote"].contains { text.contains("isa = XC\($0)SwiftPackageReference") }
    }

    /// Says, once each, what the project takes from outside the repository, git's own idea of it where there
    /// is one: git sees no change there, so neither does a check's record, nor a package's mark of an unclean
    /// checkout. Where bin/package says nothing may come from there, refuses.
    private func lookOutside(_ project: String, state: String? = nil) throws {
        let top = world.git(root, [:]).lines(["rev-parse", "--show-toplevel"])?.first ?? root
        let all: [String]
        do { all = try Outside.takes(top: top, here: here, project: project, state: state) } catch {
            throw Stop("what \(project) takes from outside this repository couldn't be told")
        }
        var refused = false
        for path in all where outsideSaid.insert(path).inserted {
            if world.environment["RK_PACKAGE_OUTSIDE"] == "refused" {
                refused = true
                say("xcode-build: this builds from \(path), outside this repository, and a release, or a build signed ahead for one, takes nothing from there: no commit says what was in it. Bring it into the repository, or name a version of it that is published.\n")
                continue
            }
            let line = "xcode-build: this builds from \(path), outside this repository: no check's record and no package's commit says what was in it\n"
            say(line)
            if let terminal { Command.write(line, to: terminal) }
        }
        if refused { throw Stop("") }
    }

    // MARK: - What is in the build folder

    /// Xcode's files here are this checkout's own, or start over: those copied from another checkout hold its
    /// paths, and Xcode would build there. By name, so a folder of the app's own in build/ stays, whatever is
    /// writing in it; and only where Xcode built, since a disk that ignores letter case finds a build folder of
    /// the app's own there for Build.
    private func claim() throws {
        let lock = try lock("\(Self.own)/project.lock", "build's project")
        defer { lock.letGo() }
        guard Files.words(at("\(Self.own)/checkout")) != here else { return }
        let apps = apps()
        try refuseRunning(apps)
        note()
        if !apps.isEmpty {
            say("xcode-build: \(name)/build held no record of this checkout, so Xcode's files there start over, and these went: \(apps.joined(separator: ", "))\n")
            try remove(apps)
        }
        for folder in folders() where Files.kind(at(folder)) != .link && Files.kind(at("\(folder)/Build")) != .link {
            guard Files.isFolder(at("\(folder)/Build/Products")) || Files.isFolder(at("\(folder)/Build/Intermediates.noindex")) else { continue }
            let caches = entries(at(folder)).filter { $0.hasSuffix(".noindex") }
            for gone in ["Build", "Logs", "SourcePackages", "SDKExplicitPrecompiledModules", "TextIndex", "info.plist"] + caches {
                try Files.remove(at("\(folder)/\(gone)"))
            }
        }
        try Data("\(here)\n".utf8).write(to: URL(fileURLWithPath: at("\(Self.own)/checkout")))
    }

    private func entries(_ folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }
    private func folders() -> [String] { ["build"] + entries(at("build")).map { "build/\($0)" } }

    /// Every app built here, in any of its folders, none of them reached through a link.
    private func apps() -> [String] {
        folders().flatMap { folder -> [String] in
            guard [folder, "\(folder)/Build", "\(folder)/Build/Products"].allSatisfy({ Files.kind(at($0)) == .folder }) else { return [] }
            return entries(at("\(folder)/Build/Products")).map { "\(folder)/Build/Products/\($0)" }.filter { Files.kind(at($0)) == .folder }
                .flatMap { place in entries(at(place)).filter { $0.hasSuffix(".app") }.map { "\(place)/\($0)" } }.filter { Files.kind(at($0)) == .folder }
        }
    }

    /// Notes each product that is there now, by name.
    private func note() {
        for path in request.made where Files.isThere(at(path)) {
            let name = (path as NSString).lastPathComponent
            if !had.contains(name) { had.append(name) }
        }
    }

    /// Takes each app and program away, its record first, and an app out of Launch Services: one gone from
    /// disk can't be taken off its list. A link goes by itself, since what it leads to is no build's.
    private func remove(_ paths: [String]) throws {
        for path in paths {
            try BuildRecord.write(at(path), run: nil)
            if path.hasSuffix(".app"), Files.kind(at(path)) != .link { forget(path) }
            try Files.remove(at(path))
        }
    }

    /// The app at PATH out of Launch Services. It is handed no lock, which a process it left running would
    /// hold over this very build.
    private func forget(_ path: String) {
        let tool = find("lsregister") ?? "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        _ = world.start([tool, "-u", "\(here)/\(path)"])
    }

    /// A link at any folder a build writes in, or removes from, would lead it to another checkout's files, or
    /// an installed app's.
    private func refuseLinks(_ paths: [String]) throws {
        if let link = paths.first(where: { Files.kind(at($0)) == .link }) { throw Stop("\(link) is a link, and a build writes only in its own checkout") }
    }

    /// Refuses when a program of one of these very apps is running: it reads its own files as it goes, and
    /// they are about to be removed.
    private func refuseRunning(_ paths: [String]) throws {
        let apps = paths.filter { $0.hasSuffix(".app") && Files.kind(at($0)) == .folder }
        guard !apps.isEmpty else { return }
        guard let listed = world.start(["/usr/sbin/lsof", "-w", "-a", "-d", "txt", "-F", "pDi"]) else { throw Stop("what is running couldn't be told, so nothing was changed") }
        let running = RunningFiles(lsof: RawText.decode(listed.out))
        for app in apps {
            let found = try running.processes(of: at(app))
            guard !found.isEmpty else { continue }
            throw Stop("\((app as NSString).lastPathComponent) is running from \(here)/\(app) (process \(found.map(String.init).joined(separator: ", "))), which this would remove. Quit it, then run this again. Nothing was changed.")
        }
    }

    // MARK: - Small things

    private var name: String { (here as NSString).lastPathComponent }
    /// Which check built last in this folder, or none: emptied as a build begins.
    private var checked: String { "\(request.place)/.releasekit.check" }
    private func at(_ path: String) -> String { path.hasPrefix("/") ? path : "\(here)/\(path)" }
    private func find(_ tool: String) -> String? { Programs.find(tool, path: world.environment["PATH"] ?? "/usr/bin:/bin") }

    private func lockFolder() throws { folderLock = try lock("\(request.folder)/.releasekit.lock", "build into \(name)/\(request.folder)") }
    private func lock(_ path: String, _ what: String) throws -> Lock {
        do { return try Lock(at(path), for: what, say: Lock.say(terminal == nil ? [:] : world.environment)) } catch let refusal as Refusal {
            say("\(refusal.words.replacingOccurrences(of: "\(here)/", with: ""))\n")
            throw Stop("")
        }
    }

    /// A program that has to pass; its own words say why it didn't.
    private func pass(_ words: [String], out: Programs.Output = .own, holding: [Int32] = []) throws {
        guard let answer = world.start(words, input: .own, out: out, errors: .own, holding: holding) else { throw Stop("\(words[0]) couldn't be started") }
        if answer.status != 0 { throw Stop("", status: answer.status) }
    }
}

/// The files that processes run, as `lsof -d txt -F pDi` lists them. MEASURED (macOS 26.6): it lists the one
/// a process runs first, then each it only has mapped. So an installed copy, or another checkout's, is never
/// taken for the one built here.
struct RunningFiles {
    private struct File: Hashable { var device: UInt64, inode: UInt64 }
    private var runs: [File: [Int]] = [:]

    init(lsof text: String) {
        var process = 0, nth = 0, device: UInt64 = 0
        for line in text.split(separator: "\n") {
            let value = line.dropFirst()
            switch line.first {
            case "p": (process, nth) = (Int(value) ?? 0, 0)
            case "f": nth += 1
            case "D": device = UInt64(value.dropFirst(2), radix: 16) ?? 0
            case "i" where nth == 1: runs[File(device: device, inode: UInt64(value) ?? 0), default: []].append(process)
            default: break
            }
        }
    }

    /// Those that run a file of the app at PATH, lowest first.
    func processes(of app: String) throws -> [Int] {
        try Files.tree(app).filter { $0.kind == .file }.flatMap { entry -> [Int] in
            var about = stat()
            guard lstat("\(app)/\(entry.path)", &about) == 0 else { return [] }
            return runs[File(device: UInt64(UInt32(bitPattern: about.st_dev)), inode: UInt64(about.st_ino))] ?? []
        }.sorted()
    }
}

/// What goes to this program's output and to a log, both as it comes, until no one writes to it.
final class Tee: @unchecked Sendable {
    private(set) var input: Int32 = -1
    private let log: Int32, done = DispatchSemaphore(value: 0), lock = NSLock()
    private var closed = false

    init?(_ path: String) {
        var ends: [Int32] = [-1, -1]
        log = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o666)
        guard log >= 0, pipe(&ends) == 0 else { return nil }
        ends.forEach { _ = fcntl($0, F_SETFD, FD_CLOEXEC) }
        input = ends[1]
        let from = ends[0], log = log, done = done
        Thread.detachNewThread {
            var piece = Bytes(repeating: 0, count: 1 << 16)
            while true {
                let count = read(from, &piece, piece.count)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { break }
                for file in [log, 1] {
                    var at = 0
                    while at < count {
                        let wrote = piece[at..<count].withUnsafeBytes { Darwin.write(file, $0.baseAddress!, $0.count) }
                        if wrote < 0 { if errno == EINTR { continue }; break }
                        at += wrote
                    }
                }
            }
            close(from)
            close(log)
            done.signal()
        }
    }
    func write(_ bytes: Bytes) { _ = bytes.withUnsafeBytes { Darwin.write(input, $0.baseAddress, $0.count) } }
    /// Waits for everyone who writes to it to have ended.
    func finish() {
        lock.withLock { if !closed { close(input); closed = true } }
        done.wait()
        done.signal()
    }
}

/// gh's GitHub sign-in, lent to a build through its environment alone (scripts/git-credentials.sh).
enum GitSignIn {
    /// What to set for the build, and what was said of it; nil where it couldn't be told, which is said.
    static func lent(kit: String, who: String, _ world: World) -> (environment: [String: String], said: Bytes)? {
        let script = #". "$1/scripts/git-credentials.sh" && rk_git_credentials_from_gh "$2" && for name in ${!GIT_CONFIG_KEY_@} ${!GIT_CONFIG_VALUE_@} GIT_CONFIG_COUNT GIT_TERMINAL_PROMPT; do printf '%s=%s\0' "$name" "${!name}"; done && printf 'end\0'"#
        guard let answer = world.start(["/bin/bash", "-c", script, "_", kit, who]) else { return nil }
        let words = answer.out.split(separator: 0, omittingEmptySubsequences: false).map { RawText.decode($0) }
        guard answer.status == 0, words.suffix(2) == ["end", ""] else {
            Command.write(RawText.decode(answer.said), to: 2)
            return nil
        }
        var environment: [String: String] = [:]
        for word in words.dropLast(2) {
            let parts = word.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2 { environment[parts[0]] = parts[1] }
        }
        return (environment, answer.said)
    }
}
