import Foundation

/// The folders a build was made in, taken out of its programs before they are signed: the linker's debug
/// entries whole, and a path a compiler wrote in at its own length, or all after it would move.
enum BuildPaths {
    /// Each of FOLDERS that is one, two deep at least, as it is named and as it is on disk.
    static func named(_ folders: [String]) -> [String] {
        folders.filter { $0.hasPrefix("/") && $0.split(separator: "/").count >= 2 && !$0.contains("\n") }.flatMap { folder -> [String] in
            guard let real = realpath(folder, nil) else { return [] }
            defer { free(real) }
            return [folder.hasSuffix("/") ? String(folder.dropLast()) : folder, String(cString: real)]
        }
    }

    /// BYTES with each of FOLDERS in them written over, or nil where none is there. One that goes on as a
    /// longer name is another folder.
    static func without(_ folders: [String], _ bytes: Bytes) -> Bytes? {
        // The longest first: the app's root is usually in the home folder.
        let sought = Set(folders).map { Bytes($0.utf8) }.sorted { $0.count > $1.count }
        var clean = bytes, found = false, at = 0
        func isThere(_ folder: Bytes) -> Bool {
            let end = at + folder.count
            guard end <= bytes.count, bytes[at..<end].elementsEqual(folder) else { return false }
            guard end < bytes.count else { return true }
            let after = bytes[end]
            return !after.isWordByte && after != 0x2E && after != 0x2D
        }
        while let next = bytes[at...].firstIndex(of: 0x2F) {
            at = next
            guard let hit = sought.first(where: isThere) else { at += 1; continue }
            for index in (at + 1)..<(at + hit.count) { clean[index] = 0x5F }
            (found, at) = (true, at + hit.count)
        }
        return found ? clean : nil
    }

    /// STRIP makes, at its second path, the program at its first without the linker's entries, and says what
    /// went wrong, or nil.
    static func remove(_ folders: [String], from artifact: Artifact, strip: (String, String) -> String?) throws {
        for program in try artifact.programs() {
            let name = (program as NSString).lastPathComponent
            var from = program
            // MEASURED (Xcode 27.3): strip changes a file with no such entry too, and refuses to write over a
            // read-only one, which a library often is.
            if try MachO.isOne(program), (try? MachO(program))?.slices.contains(where: \.namesFolders) ?? true {
                from = "\(program).stripped"
                if let said = strip(program, from) {
                    throw Stop("\(name)'s debug entries, which name the folders it was built in, couldn't be removed:\n\(said)")
                }
            }
            defer { if from != program { unlink(from) } }
            do {
                let bytes = try Files.read(from), clean = without(folders, bytes)
                guard clean != nil || from != program else { continue }
                var about = stat()
                guard stat(program, &about) == 0 else { throw MachO.Unreadable() }
                let new = "\(program).clean"
                try Data(clean ?? bytes).write(to: URL(fileURLWithPath: new))
                guard chmod(new, about.st_mode & 0o7777) == 0, rename(new, program) == 0 else { throw MachO.Unreadable() }
            } catch { throw Stop("the folders \(name) was built in couldn't be taken out of it") }
        }
    }
}
