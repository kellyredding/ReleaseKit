import Foundation

/// Builds ReleaseKit's update helper from the vendored source, the same in every app, so no app keeps a copy of
/// its own: `releasekit package-helper KIT OUT LOGS MIN-MACOS ARCH…`, a job of bin/package's.
///
/// The build folder is kept under TMPDIR from one packaging to the next, so only the first build after a change is
/// cold. Its name is a checksum of all the build depends on, so nothing else ever builds there.
struct HelperBuild {
    let kit: String, out: String, logs: String, minMacOS: String, archs: [String]
    let world: World

    private var log: String { "\(logs)/releasekit-update.log" }
    private var slices: String { "\(logs)/releasekit-update-slices" }

    static func command(_ words: [String], _ world: World) -> Int32 {
        guard words.count > 4 else { return 2 }
        // bin/package's terminal, since this one's own output is a log.
        if fcntl(3, F_GETFD) >= 0 { Command.write("==> Building ReleaseKit's releasekit-update\n", to: 3) }
        do {
            try HelperBuild(kit: words[0], out: words[1], logs: words[2], minMacOS: words[3], archs: Array(words[4...]), world: world).run()
            return 0
        } catch {
            Command.write("bin/package: \((error as? Stop)?.words ?? "releasekit-update's build ended partway")\n", to: 2)
            return 1
        }
    }

    /// Why a build failed: words of its own, or swift's, which are in the log, for these architectures.
    private struct Failed: Error { var why: String?, archs: [String] = [] }

    func run() throws {
        guard let key = key() else { throw Stop("couldn't read what releasekit-update's build depends on in \(kit)") }
        let own = "\(logs)/releasekit-update"
        let kept = Self.folder("\(world.setting("TMPDIR") ?? "/tmp")/releasekit-update-build.\(key)", or: own)
        var built: [String]
        do { built = try build(in: kept) } catch let failed as Failed where kept != own {
            // Anything in a kept folder may be what failed, so it goes, and the build starts again cold.
            _ = failed
            try Files.remove(kept)
            built = try saying { try build(in: Self.folder(kept, or: own)) }
        } catch let failed as Failed { built = try saying { throw failed } }
        try Files.makeFolder((out as NSString).deletingLastPathComponent)
        // One slice as it is: lipo would wrap it in a universal header.
        let joined = built.count == 1 ? world.start(["cp", built[0], out], errors: .own) : world.start(["lipo", "-create", "-output", out] + built, errors: .own)
        guard joined?.status == 0 else { throw Stop("lipo couldn't join releasekit-update's slices into one binary") }
    }

    private func saying(_ build: () throws -> [String]) throws -> [String] {
        do { return try build() } catch let failed as Failed {
            if let why = failed.why { throw Stop(why) }
            Command.write(RawText.decode((try? Files.read(log)) ?? []), to: 2)
            throw Stop("swift couldn't build releasekit-update\(failed.archs.isEmpty ? "" : " for \(failed.archs.joined(separator: ", "))"); its log: \(log)")
        }
    }

    /// FOLDER, made if need be, when it is this account's alone; otherwise the run's own, where the build starts
    /// cold.
    static func folder(_ folder: String, or own: String) -> String {
        _ = mkdir(folder, 0o700)
        var about = stat()
        let isPrivate = lstat(folder, &about) == 0 && about.st_mode & S_IFMT == S_IFDIR && about.st_uid == geteuid() && about.st_mode & 0o7777 == 0o700
        return isPrivate ? folder : own
    }

    /// All the build depends on, as a name.
    private func key() -> String? {
        func told(_ words: [String]) -> String { world.start(words, errors: .output).map { RawText.decode($0.out) } ?? "none" }
        guard let sources = try? ["Package.swift"] + Files.tree("\(kit)/Sources").filter({ $0.kind == .file }).map({ "Sources/\($0.path)" }),
              let sums = try? sources.map({ "\(try Checksum.sha256(file: "\(kit)/\($0)"))  \($0)\n" }) else { return nil }
        let version = Files.words("\(kit)/VERSION") ?? ""
        let all = [kit, archs.joined(separator: " "), minMacOS, told(["swift", "--version"]), told(["xcrun", "--show-sdk-path"]), told(["xcrun", "--show-sdk-build-version"])] + sums + [version]
        return String(Checksum.sha256(Bytes(all.joined(separator: "\n").utf8)).prefix(16))
    }

    /// swift's words for ARCH's slice under FOLDER. MEASURED (Swift 6.4.4): SwiftPM builds for the package's own
    /// floor unless a triple names another, and a triple holds one architecture, so each is built alone and the
    /// slices joined. Behind clean-env, since a build saves the environment it is given.
    func swift(_ arch: String, in folder: String) -> [String] {
        ["\(kit)/bin/clean-env", "swift", "build", "-c", "release", "--product", "releasekit-update", "--package-path", kit,
         "--scratch-path", "\(folder)/\(arch)", "--triple", "\(arch)-apple-macosx\(minMacOS).0"]
    }

    /// Each slice, built under FOLDER and held to what was asked of it: two side by side, each with a log of its
    /// own.
    private func build(in folder: String) throws -> [String] {
        try Files.remove(slices)
        try Files.makeFolder(slices)
        let file = open(log, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o644)
        guard file >= 0 else { throw Stop("\(log) couldn't be written") }
        defer { close(file) }
        if archs.count == 1 {
            guard world.start(swift(archs[0], in: folder), out: .to(file), errors: .output)?.status == 0 else { throw Failed() }
        } else {
            var run = SideBySide(logs: slices)
            (run.stopOnFailure, run.environment, run.folder) = (true, world.environment, world.folder)
            (run.say, run.warn, run.output) = ({ Command.write($0, to: file) }, { Command.write("\($0)\n", to: file) }, nil)
            let result = run.run(archs.map { .init(name: $0, command: swift($0, in: folder)) })
            if let number = result.interrupted { signal(number, SIG_DFL); raise(number) }
            guard result.status == 0 else { throw Failed(archs: result.failed) }
        }
        return try archs.map { arch in
            guard let place = world.said(swift(arch, in: folder) + ["--show-bin-path"]) else { throw Failed(why: "swift couldn't say where it built releasekit-update for \(arch)") }
            let slice = "\(place)/releasekit-update"
            guard Files.isProgram(slice), let held = try? MachO(slice), held.slices.map(\.arch) == [arch], held.slices[0].minMacOS.first == "\(minMacOS).0" else {
                throw Failed(why: "swift built no releasekit-update for \(arch) and macOS \(minMacOS) at \(slice)")
            }
            return slice
        }
    }
}
