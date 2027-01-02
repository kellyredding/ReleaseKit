import Foundation

/// Each source and package a generated Xcode project takes from outside the repository, as a path from the
/// project's folder: a file or folder there, a package there, and a link to either from a source or a
/// package within. Whether a path is within is asked of the disk, folder by folder, so neither a link nor the
/// case of a letter hides one.
struct Outside {
    /// The project's folder.
    let here: String
    private let top: stat
    private var said: Set<String> = [], looked: Set<String> = []
    private(set) var found: [String] = []

    /// TOP is the repository's folder, from HERE where it isn't whole.
    init(top: String, here: String) throws {
        var about = stat()
        guard stat(top.hasPrefix("/") ? top : "\(here)/\(top)", &about) == 0 else { throw Refusal("\(top) can't be read") }
        guard let real = Self.real(here) else { throw Refusal("\(here) can't be read") }
        (self.top, self.here) = (about, real)
    }

    /// What PROJECT takes from there, and, given STATE, the workspace-state.json Xcode keeps of the packages
    /// it resolved, what those take. MEASURED (Xcode 27.3): the project names its own packages alone, and
    /// that file alone those they take in turn.
    static func takes(top: String, here: String, project: String, state: String? = nil) throws -> [String] {
        var outside = try Outside(top: top, here: here)
        try outside.read(project: project)
        if let state { try outside.read(state: state) }
        return outside.found
    }

    private mutating func read(project: String) throws {
        let unread = Refusal("\(project)/project.pbxproj can't be read")
        guard let bytes = try? Files.read(whole("\(project)/project.pbxproj")),
              let list = try? PropertyListSerialization.propertyList(from: Data(bytes), format: nil) as? [String: Any],
              let objects = list["objects"] as? [String: [String: Any]] else { throw unread }
        let ids = objects.keys.sorted()
        for id in ids where objects[id]?["isa"] as? String == "PBXProject" {
            guard let group = objects[id]?["mainGroup"] as? String else { throw unread }
            try walk(group, "", nil, objects, [])
        }
        let packages = ids.compactMap { objects[$0] }.filter { $0["isa"] as? String == "XCLocalSwiftPackageReference" }
        for path in packages.compactMap({ $0["relativePath"] as? String }).sorted(by: Files.bytesBefore) { try look(path, as: path) }
    }

    /// Each file and folder under ID, a group or a file, whose paths start from BASE. OUT is the first group
    /// above it that names a folder outside.
    private mutating func walk(_ id: String, _ base: String, _ out: String?, _ objects: [String: [String: Any]], _ above: Set<String>) throws {
        guard let item = objects[id] else { return }
        guard !above.contains(id) else { throw Refusal("the project has a group inside itself") }
        let path = item["path"] as? String ?? ""
        var base = base, out = out
        switch item["sourceTree"] as? String ?? "<group>" {
        case "<group>": break
        case "SOURCE_ROOT": base = ""
        case "<absolute>": base = "/"
        // The rest are Xcode's own folders, and what it builds.
        default: return
        }
        if !path.isEmpty { base = base.isEmpty || path.hasPrefix("/") ? path : base == "/" ? "/\(path)" : "\(base)/\(path)" }
        guard let children = item["children"] as? [String] else {
            if !base.isEmpty { try look(base, as: out ?? base) }
            return
        }
        // A folder of none but "..", which only leads higher, names none.
        if out == nil, !path.isEmpty, !base.split(separator: "/").allSatisfy({ $0 == ".." }) || base.hasPrefix("/"),
           let real = Self.real(whole(base)), !isWithin(real) { out = base }
        for child in children { try walk(child, base, out, objects, above.union([id])) }
    }

    private mutating func read(state: String) throws {
        guard Files.isFile(whole(state)) else { return }
        let unread = Refusal("\(state) can't be read")
        guard let bytes = try? Files.read(whole(state)), let all = try? JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any],
              let object = all["object"] as? [String: Any] else { throw unread }
        for one in object["dependencies"] as? [[String: Any]] ?? [] {
            guard let state = one["state"] as? [String: Any], state["name"] as? String == "fileSystem" else { continue }
            guard let path = state["path"] as? String else { throw unread }
            if let real = Self.real(path) { try look(real, as: Self.path(to: real, from: here)) }
        }
    }

    /// One source or package at PATH; AS is what to call it when it is outside.
    private mutating func look(_ path: String, as name: String) throws {
        guard let real = Self.real(whole(path)) else { return }
        guard isWithin(real) else {
            if said.insert(name).inserted { found.append(name) }
            return
        }
        guard Files.isFolder(real), looked.insert(real).inserted else { return }
        var links: [String] = []
        func search(_ folder: String, _ shown: String) throws {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { throw Refusal("\(shown) can't be looked through") }
            for name in names.sorted(by: Files.bytesBefore) {
                switch Files.kind("\(folder)/\(name)") {
                case .link: links.append("\(shown)/\(name)")
                case .folder where name != ".build" && name != ".git": try search("\(folder)/\(name)", "\(shown)/\(name)")
                default: break
                }
            }
        }
        try search(real, path)
        for link in links { try look(link, as: link) }
    }

    /// Whether the real path REAL is the repository's folder or within it.
    private func isWithin(_ real: String) -> Bool {
        var at = real
        while true {
            var about = stat()
            guard stat(at, &about) == 0 else { return false }
            if about.st_dev == top.st_dev, about.st_ino == top.st_ino { return true }
            if at == "/" { return false }
            at = (at as NSString).deletingLastPathComponent
        }
    }
    private func whole(_ path: String) -> String { path.hasPrefix("/") ? path : "\(here)/\(path)" }

    static func real(_ path: String) -> String? {
        guard let found = realpath(path, nil) else { return nil }
        defer { free(found) }
        return String(cString: found)
    }
    static func path(to: String, from: String) -> String {
        let (to, from) = (to.split(separator: "/"), from.split(separator: "/"))
        let same = zip(to, from).prefix { $0 == $1 }.count
        let steps = Array(repeating: "..", count: from.count - same) + to[same...].map(String.init)
        return steps.isEmpty ? "." : steps.joined(separator: "/")
    }
}
