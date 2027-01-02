import Foundation

/// A file another app installs, a key source or an approval source: finding it on its path list, refusing
/// one another user could change, showing it with ~, and finding the command it declares.
enum SourceFile {
    /// Why one must never be read into a shell that reads the release key, as ssh refuses such a file.
    enum Unsafe: Equatable {
        /// Its group or anyone may write the file, or what a link names.
        case writable
        /// It isn't this user's, and whose it is.
        case owner(String)
        /// Its group or anyone may write this folder above it, or above what a link names.
        case folder(String)
        /// That folder belongs to neither this user nor root, who could put another file there.
        case folderOwner(String, String)
    }

    /// What is known of a file or folder; nil where there is none.
    struct About { var mode: mode_t, owner: uid_t; var link: String? }

    /// The first file on LIST, its entries parted by : as in PATH, that is there.
    static func first(_ list: String) -> String? { list.split(separator: ":").map(String.init).first(where: Choices.isFile) }

    private static func folder(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "." }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }

    /// LOOK gives what is there, following no link; REACHES the same through them; REAL a folder's own path.
    static func unsafe(_ file: String, me: uid_t, look: (String) -> About?, reaches: (String) -> About?, real: (String) -> String?, name: (uid_t) -> String) -> Unsafe? {
        let others = mode_t(S_IWGRP | S_IWOTH)
        guard let about = reaches(file) else { return nil }
        if about.mode & others != 0 { return .writable }
        if about.owner != me { return .owner(name(about.owner)) }
        // Each name that leads there: the file's, every link's on the way to it, and what each of those names.
        var names = [file], seen: Set<String> = []
        while let path = names.popLast() {
            guard seen.insert(path).inserted, seen.count <= 100 else { continue }
            if var above = real(folder(of: path)) {
                while true {
                    if let about = look(above) {
                        // As /tmp is: root's, and only a file's own owner may move it.
                        if about.mode & others != 0, !(about.mode & S_ISVTX != 0 && about.owner == 0) { return .folder(above) }
                        if about.owner != 0, about.owner != me { return .folderOwner(above, name(about.owner)) }
                    }
                    if above == "/" { break }
                    above = folder(of: above)
                }
            }
            if let link = look(path)?.link { names.append(link.hasPrefix("/") ? link : "\(folder(of: path))/\(link)") }
            var way = folder(of: path)
            while way != "/", way != "." {
                if look(way)?.link != nil { names.append(way) }
                way = folder(of: way)
            }
        }
        return nil
    }

    /// The same of a real one.
    static func unsafe(_ file: String) -> Unsafe? {
        func about(_ path: String, _ ask: (UnsafePointer<CChar>, UnsafeMutablePointer<stat>) -> Int32) -> About? {
            var found = stat()
            guard ask(path, &found) == 0 else { return nil }
            let link = found.st_mode & S_IFMT == S_IFLNK ? try? FileManager.default.destinationOfSymbolicLink(atPath: path) : nil
            return About(mode: found.st_mode, owner: found.st_uid, link: link)
        }
        return unsafe(file, me: getuid(), look: { about($0, { lstat($0, $1) }) }, reaches: { about($0, { stat($0, $1) }) }, real: real, name: user)
    }
    private static func real(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }
    private static func user(_ number: uid_t) -> String { getpwuid(number).map { String(cString: $0.pointee.pw_name) } ?? "\(number)" }

    /// PATH with a leading HOME as ~, HOME's own path or the one its links lead to.
    static func shown(_ path: String, home: String?) -> String {
        for home in [home, real(home ?? "/nonexistent")] {
            guard let home, !home.isEmpty, home != "/", path == home || path.hasPrefix("\(home)/") else { continue }
            return "~\(path.dropFirst(home.count))"
        }
        return path
    }

    /// The one line saying why the WHAT at FILE wasn't loaded. CONTEXT is what was being done.
    static func says(_ why: Unsafe, _ context: String, _ what: String, _ file: String, home: String?, me: String) -> String {
        let at = shown(file, home: home)
        switch why {
        case .writable: return "\(context): the \(what) at \(at) can be changed by users other than its owner, so it wasn't loaded; to load it, run: chmod go-w \(at)"
        case .owner(let who): return "\(context): the \(what) at \(at) belongs to \(who), not \(me), so it wasn't loaded; install it again as \(me)"
        case .folder(let folder):
            let folder = shown(folder, home: home)
            return "\(context): the \(what) at \(at) is in \(folder), which users other than its owner can change, so it wasn't loaded; to load it, run: chmod go-w \(folder)"
        case .folderOwner(let folder, let who):
            return "\(context): the \(what) at \(at) is in \(shown(folder, home: home)), which belongs to \(who), not \(me), so it wasn't loaded; install it again in a folder of \(me)'s own"
        }
    }

    /// The PATH that has COMMAND: as it is, or with ~/.local/bin last, never first, where a tool there would
    /// shadow the one already on PATH. Nil where neither has it.
    static func path(having command: String, path: String, home: String?) -> String? {
        if Programs.find(command, path: path) != nil { return path }
        guard let home, !home.isEmpty, access("\(home)/.local/bin/\(command)", X_OK) == 0 else { return nil }
        return "\(path.isEmpty ? "" : "\(path):")\(home)/.local/bin"
    }

    /// `releasekit source-file CONTEXT WHAT FILE`, for the loaders that are still shell
    /// (scripts/source-file.sh): 0 for a file that may be loaded, or 1 having said why not.
    static func command(_ words: [String], _ world: World) -> Int32 {
        guard words.count == 3 else { return 2 }
        guard let why = unsafe(words[2]) else { return 0 }
        Command.write(says(why, words[0], words[1], words[2], home: world.environment["HOME"], me: user(getuid())) + "\n", to: 2)
        return 1
    }
}
