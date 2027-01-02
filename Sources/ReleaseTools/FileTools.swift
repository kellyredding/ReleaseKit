import Foundation

/// A file's or a folder's own, asked of the disk and never through a link unless it says so.
extension Files {
    enum Kind { case file, folder, link, other }

    struct Entry: Equatable {
        /// Its path from the folder that was looked through.
        var path: String
        var kind: Kind
    }

    /// What PATH is, a link for a link; nil for nothing there.
    static func kind(_ path: String) -> Kind? {
        var about = stat()
        return lstat(path, &about) == 0 ? kind(about) : nil
    }
    private static func kind(_ about: stat) -> Kind {
        switch about.st_mode & S_IFMT { case S_IFREG: .file; case S_IFDIR: .folder; case S_IFLNK: .link; default: .other }
    }
    /// Whether PATH, a link followed, is a regular file, or a folder.
    static func isFile(_ path: String) -> Bool { reached(path) == .file }
    static func isFolder(_ path: String) -> Bool { reached(path) == .folder }
    static func isThere(_ path: String) -> Bool { reached(path) != nil }
    static func isProgram(_ path: String) -> Bool { isFile(path) && access(path, X_OK) == 0 }
    private static func reached(_ path: String) -> Kind? {
        var about = stat()
        return stat(path, &about) == 0 ? kind(about) : nil
    }

    /// Whether PATH is there, no link, this account's, and no one else's to write.
    static func isPrivate(_ path: String) -> Bool {
        var about = stat()
        return lstat(path, &about) == 0 && about.st_mode & S_IFMT != S_IFLNK && about.st_uid == geteuid() && about.st_mode & 0o022 == 0
    }

    /// All a folder holds, whatever its kind, no link followed, by the order of its bytes; thrown where any of
    /// it can't be looked through.
    static func tree(_ folder: String) throws -> [Entry] {
        var found: [Entry] = []
        func look(_ path: String, _ shown: String) throws {
            for name in try FileManager.default.contentsOfDirectory(atPath: path) {
                guard let kind = kind("\(path)/\(name)") else { throw CocoaError(.fileReadUnknown) }
                found.append(Entry(path: shown + name, kind: kind))
                if kind == .folder { try look("\(path)/\(name)", "\(shown)\(name)/") }
            }
        }
        try look(folder, "")
        return found.sorted { bytesBefore($0.path, $1.path) }
    }
    static func bytesBefore(_ one: String, _ other: String) -> Bool { one.utf8.lexicographicallyPrecedes(other.utf8) }

    /// The text of a file but its last line breaks, as a shell's $(…) gives it; nil where it can't be read.
    static func words(_ path: String) -> String? { (try? read(path)).map { trimmed(RawText.decode($0)) } }
    static func trimmed(_ text: String) -> String {
        var scalars = text.unicodeScalars[...]
        while scalars.last == "\n" { scalars.removeLast() }
        return String(scalars)
    }

    // MARK: - Writing

    static func makeFolder(_ path: String, mode: Int? = nil) throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: mode.map { [.posixPermissions: $0] })
    }
    /// Takes PATH away, a link by itself, and passes where nothing is there. Never the top of a disk, nor "".
    static func remove(_ path: String) throws {
        guard !path.isEmpty, path.contains(where: { $0 != "/" && $0 != "." }) else { throw Refusal("nothing says what to remove") }
        if kind(path) != nil { try FileManager.default.removeItem(atPath: path) }
    }
    /// A file of BYTES and MODE in PATH's place, put there whole by a rename.
    static func put(_ path: String, _ bytes: Bytes, mode: Int) throws {
        let new = "\(path).new"
        try remove(new)
        try Data(bytes).write(to: URL(fileURLWithPath: new))
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: new)
        guard rename(new, path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
    /// A folder of its own under TMPDIR, by NAME.
    static func scratch(_ name: String, _ environment: [String: String]) throws -> String {
        let under = environment["TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
        var template = Array("\(under)/\(name).XXXXXX".utf8CString)
        guard let made = mkdtemp(&template) else { throw Refusal("no folder could be made in \(under)") }
        return String(cString: made)
    }
}
