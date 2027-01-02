import Foundation

/// The list an archive holds of its files beside its programs, its bundles and manifest.json: VERSION, and what
/// was staged. It is signed with the programs, into a file beside it, as a plain file's own signature would be
/// in its attributes, which no archive keeps.
///
/// The installer reads it in bash (install-core.sh), so its form never changes: what it is of, then a line for
/// each file as shasum prints it, "<SHA-256>  ./<path>", and for each link, "link  ./<path> -> <target>", in
/// the order of their paths' bytes.
enum FileList {
    static let name = "files.sha256", signature = "files.sha256.signature"

    /// An archive's own files at its top, which nothing staged may take the place of.
    static let reserved: Set<String> = ["VERSION", "manifest.json", name, signature]

    /// The list of what is in FOLDER, an archive's, as it is now. What no line can say, or a link out of it, is
    /// refused.
    static func text(_ folder: String, tool: String, version: String, commit: String) throws -> String {
        guard let all = try? Artifact.walk(folder), let real = resolved(folder) else { throw Stop("the archive's files couldn't all be listed") }
        var lines = ["files of \(tool) \(version) (\(commit))"]
        let files = all.filter { $0.kind != S_IFDIR && isListed($0.path) }.map { (path: spelled($0.path), kind: $0.kind) }
        for (path, kind) in files.sorted(by: { Artifact.byBytes($0.path, $1.path) }) {
            guard isPlain(path) else { throw Stop("\(path.debugDescription) can't be listed in the archive: a name there holds no control character, no \\ and no \" -> \"") }
            switch kind {
            case S_IFREG: lines.append("\(try Checksum.sha256(file: "\(folder)/\(path)"))  ./\(path)")
            case S_IFLNK:
                let target = spelled(try FileManager.default.destinationOfSymbolicLink(atPath: "\(folder)/\(path)"))
                guard isPlain(target), !target.hasPrefix("/"), resolved("\(folder)/\(path)")?.hasPrefix("\(real)/") == true else {
                    throw Stop("\(path) is a link to \(target), which isn't a file or folder of the archive")
                }
                lines.append("link  ./\(path) -> \(target)")
            default: throw Stop("\(path) is no file, folder or link, so it can't be in the archive")
            }
        }
        return lines.map { "\($0)\n" }.joined()
    }

    /// Whether what is at PATH, from the archive's folder, is the list's to name.
    static func isListed(_ path: String) -> Bool {
        let top = path.prefix { $0 != "/" }
        return top != "bin" && !top.hasSuffix(".app") && ![name, signature, "manifest.json"].contains(path)
    }
    /// A name as an archive gives it back. MEASURED (macOS 26.6, bsdtar 3.5.3): a letter with an accent, in a name
    /// or a link's target, comes out as two characters, as Apple's own form has it, whatever went in.
    private static func spelled(_ name: String) -> String { String(cString: (name as NSString).fileSystemRepresentation) }
    private static func isPlain(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("\\") && !name.contains(" -> ") && !name.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }
    private static func resolved(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }
}
