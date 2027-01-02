import CryptoKit
import Foundation

/// Why a package or a release stops, in words for whoever ran it, and the status it stops with. Its
/// command puts its own name in front.
struct Stop: Error, Equatable {
    var words: String, status: Int32
    init(_ words: String, status: Int32 = 1) { (self.words, self.status) = (words, status) }
}

enum Checksum {
    static func sha256(_ bytes: some Sequence<UInt8>) -> String { hex(SHA256.hash(data: Data(bytes))) }
    static func sha1(_ bytes: some Sequence<UInt8>) -> String { hex(Insecure.SHA1.hash(data: Data(bytes))).uppercased() }
    private static func hex(_ sum: some Sequence<UInt8>) -> String { sum.map { String(format: "%02x", $0) }.joined() }
    static func sha256(file path: String) throws -> String {
        guard let bytes = try? Files.read(path) else { throw Stop("\((path as NSString).lastPathComponent) couldn't be read") }
        return sha256(bytes)
    }
}

/// What an archive holds: a program of its bin/, or a .app bundle at its top.
struct Artifact {
    let path: String
    var name: String { (path as NSString).lastPathComponent }
    var isBundle: Bool { Self.isBundle(path) }

    init(_ path: String) { self.path = path }

    static func isBundle(_ path: String) -> Bool { path.hasSuffix(".app") && kind(path) == S_IFDIR }
    static func isFile(_ path: String) -> Bool { kind(path) == S_IFREG }
    /// What is there itself, never what a link leads to, or nil for nothing.
    static func kind(_ path: String) -> mode_t? {
        var about = stat()
        return lstat(path, &about) == 0 ? about.st_mode & S_IFMT : nil
    }

    // MARK: - What is in it

    /// Each thing under FOLDER, by its path from there, with its kind; thrown unless all of it was looked at.
    static func walk(_ folder: String) throws -> [(path: String, kind: mode_t)] {
        var found: [(String, mode_t)] = [], left = [""]
        while let here = left.popLast() {
            for name in try FileManager.default.contentsOfDirectory(atPath: here.isEmpty ? folder : "\(folder)/\(here)") {
                let path = here.isEmpty ? name : "\(here)/\(name)"
                guard let kind = kind("\(folder)/\(path)") else { throw Stop("\(path) couldn't be looked at") }
                found.append((path, kind))
                if kind == S_IFDIR { left.append(path) }
            }
        }
        return found.sorted { Self.byBytes($0.0, $1.0) }
    }
    static func byBytes(_ one: String, _ other: String) -> Bool { one.utf8.lexicographicallyPrecedes(other.utf8) }

    private func contents() throws -> [(path: String, kind: mode_t)] {
        guard Self.kind("\(path)/Contents") == S_IFDIR else { return [] }
        return try Self.walk("\(path)/Contents").map { ("\(path)/Contents/\($0.path)", $0.kind) }
    }

    /// Its programs: a binary itself, or every Mach-O file inside a bundle, its main one too.
    func programs() throws -> [String] {
        guard Self.kind(path) == S_IFDIR else { return [path] }
        do {
            let files = try contents().filter { $0.kind == S_IFREG }.map(\.path)
            // An app holds a file at least.
            guard !files.isEmpty || Self.kind("\(path)/Contents") == nil else { throw MachO.Unreadable() }
            return try files.filter { try MachO.isOne($0) }
        } catch { throw Stop("the programs inside \(name) couldn't all be listed, so they weren't all looked at") }
    }

    /// The code nested in a bundle, deepest first, so each piece is signed before whatever holds it: every
    /// program but the bundle's own, and every nested bundle that holds one.
    func nestedCode() throws -> [String] {
        let main = "\(path)/Contents/MacOS/\(plist("CFBundleExecutable") ?? "")", programs = try programs()
        let kinds = [".app", ".framework", ".xpc", ".appex", ".bundle", ".plugin", ".systemextension"]
        let folders = try contents().filter { $0.kind == S_IFDIR }.map(\.path)
            .filter { folder in kinds.contains { folder.hasSuffix($0) } && programs.contains { $0.hasPrefix("\(folder)/") } }
        func depth(_ path: String) -> Int { path.utf8.filter { $0 == 0x2F }.count }
        return (programs.filter { $0 != main } + folders).sorted {
            depth($0) == depth($1) ? Self.byBytes($0, $1) : depth($0) > depth($1)
        }
    }

    /// A binary's own SHA-256; a folder's, over a line for each file and link in it by path, "<its SHA-256>
    /// ./<path>" or "link ./<path> -> <target>", as the installer works it out.
    func checksum() throws -> String {
        guard Self.kind(path) == S_IFDIR else { return try Checksum.sha256(file: path) }
        var lines = Bytes()
        for (name, kind) in try Self.walk(path) where kind == S_IFREG || kind == S_IFLNK {
            let whole = "\(path)/\(name)"
            lines += RawText.encode(kind == S_IFREG ? "\(try Checksum.sha256(file: whole)) ./\(name)\n"
                : "link ./\(name) -> \(try FileManager.default.destinationOfSymbolicLink(atPath: whole))\n")
        }
        return Checksum.sha256(lines)
    }

    // MARK: - A bundle's Info.plist

    /// A key's value there, or nil.
    func plist(_ key: String) -> String? { Self.plist("\(path)/Contents/Info.plist", key) }
    static func plist(_ path: String, _ key: String) -> String? {
        guard let bytes = try? Files.read(path), let all = property(bytes) as? [String: Any], let value = all[key] else { return nil }
        return value as? String ?? (value as? NSNumber)?.stringValue
    }
    static func property(_ bytes: Bytes) -> Any? { try? PropertyListSerialization.propertyList(from: Data(bytes), format: nil) }

    /// The key that holds the commit a bundle was built from.
    static let commitKey = "RKBuildCommit"
    private static let stamped = ["CFBundleShortVersionString", "CFBundleVersion", commitKey]

    /// Writes the build's stamp, before the bundle is signed.
    func stamp(version: String, commit: String) throws {
        let file = "\(path)/Contents/Info.plist"
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard let bytes = try? Files.read(file),
              var all = (try? PropertyListSerialization.propertyList(from: Data(bytes), format: &format)) as? [String: Any] else {
            throw Stop("\(name)'s Info.plist couldn't be stamped with \(Self.stamped[0])")
        }
        for (key, value) in zip(Self.stamped, [version, version, commit]) { all[key] = value }
        do {
            try PropertyListSerialization.data(fromPropertyList: all, format: format == .openStep ? .xml : format, options: 0).write(to: URL(fileURLWithPath: file))
        } catch { throw Stop("\(name)'s Info.plist couldn't be stamped") }
    }
    func checkStamp(version: String, commit: String) throws {
        let have = Self.stamped.map { plist($0) ?? "" }, want = [version, version, commit]
        guard have == want else {
            throw Stop("\(name) is stamped '\(have.joined(separator: " "))' (\(Self.stamped.joined(separator: ", "))), not '\(want.joined(separator: " "))'")
        }
    }
}

/// Versions compared a part at a time as numbers, a missing part 0: 15.0 and 15 are equal, 15.10 is newer
/// than 15.9.
enum Version {
    static func isNewer(_ first: String, than second: String) -> Bool {
        func parts(_ text: String) -> [Int] { text.split(separator: ".").map { Int($0) ?? .max } }
        let (one, other) = (parts(first), parts(second))
        for index in 0..<max(one.count, other.count) {
            let (a, b) = (index < one.count ? one[index] : 0, index < other.count ? other[index] : 0)
            if a != b { return a > b }
        }
        return false
    }
    /// Whether it is three whole numbers, as 1.2.3.
    static func isPlain(_ text: String) -> Bool {
        let parts = text.utf8.split(separator: 0x2E, omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isDigit) }
    }
}

/// What an app's settings let an artifact be, and the looks that hold it to them.
struct ArtifactRules {
    /// RK_ARCHS as it is set, empty where the app sets none, and then neither it nor the oldest macOS is checked.
    var archs: [String] = []
    var minMacOS = ""
    var allowedLibraryRoots: [String] = []

    func checkLibraries(_ artifact: Artifact) throws {
        for program in try artifact.programs() {
            let name = (program as NSString).lastPathComponent
            guard let read = try? MachO(program) else { throw Stop("\(name) couldn't be read, so which libraries it loads isn't known") }
            let foreign = read.slices.flatMap(\.libraries).filter { library in
                ["/opt/homebrew/", "/usr/local/"].contains { library.hasPrefix($0) } && !allowedLibraryRoots.contains { library.hasPrefix($0) }
            }
            guard foreign.isEmpty else {
                throw Stop("\(name) links a library outside the system (RK_ALLOWED_LIBRARY_ROOTS allows none of these):\n\(foreign.joined(separator: "\n"))")
            }
        }
    }

    func checkArchs(_ artifact: Artifact) throws {
        if let other = archs.first(where: { $0 != "arm64" && $0 != "x86_64" }) { throw Stop("RK_ARCHS takes arm64 and x86_64, not \(other)") }
        guard !archs.isEmpty else { return }
        for program in try artifact.programs() {
            let held = (try? MachO(program))?.slices.map(\.arch) ?? []
            if let missing = archs.first(where: { !held.contains($0) }) {
                throw Stop("\((program as NSString).lastPathComponent) has no \(missing) slice, though RK_ARCHS says it runs on \(missing) (it holds: \(held.isEmpty ? "none" : held.joined(separator: " ")))")
            }
        }
    }

    /// An older floor runs, so it is never an exact match.
    func checkMinMacOS(_ artifact: Artifact) throws {
        guard !archs.isEmpty else { return }
        for program in try artifact.programs() {
            let name = (program as NSString).lastPathComponent
            guard let read = try? MachO(program) else { throw Stop("\(name) couldn't be read, so the macOS it is built for isn't known") }
            for slice in read.slices {
                if let newer = slice.minMacOS.first(where: { Version.isNewer($0, than: minMacOS) }) {
                    throw Stop("\(name) (\(slice.arch)) is built for macOS \(newer), newer than RK_MIN_MACOS \(minMacOS)")
                }
            }
        }
        guard artifact.isBundle, let floor = artifact.plist("LSMinimumSystemVersion"), Version.isNewer(floor, than: minMacOS) else { return }
        throw Stop("\(artifact.name)'s LSMinimumSystemVersion is \(floor), newer than RK_MIN_MACOS \(minMacOS)")
    }

    func check(_ artifact: Artifact) throws {
        try checkLibraries(artifact)
        try checkArchs(artifact)
        try checkMinMacOS(artifact)
    }

    /// What is wrong between the programs of a build's bin/ and the ones an assembled installer installs: one
    /// the build made and no install would put in place, or one named that the build didn't make.
    static func programFaults(made: [String], binaries: [String], helpers: [String]) -> [String] {
        made.filter { !binaries.contains($0) && !helpers.contains($0) }
            .map { "the build made bin/\($0), which install.app.sh names in neither RK_BINARIES nor RK_HELPERS, so no install would put it in place." }
            + binaries.filter { !made.contains($0) }
            .map { "install.app.sh names \($0) in RK_BINARIES, but the build made no bin/\($0), so every install would refuse the archive." }
            + helpers.filter { !made.contains($0) }.map { "install.app.sh names \($0) in RK_HELPERS, but the build made no bin/\($0)." }
    }
}
