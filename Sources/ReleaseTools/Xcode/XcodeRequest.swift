/// What scripts/xcode-build was asked for, by its words.
struct XcodeRequest: Equatable {
    enum Verb: String { case build, run, generate, clean }
    var verb: Verb
    var scheme = "", configuration = ""
    /// The app it makes, its name with .app, or nil for programs.
    var app: String?
    /// The folder under this one that holds all it builds.
    var folder = "build"
    /// The names of what it makes.
    var products: [String] = []
    /// What to run once that is built.
    var command: [String] = []

    static let usage = "usage: xcode-build build --scheme SCHEME --configuration Debug|Release [--folder FOLDER] --app NAME | PRODUCT... [--run COMMAND...], or run [--folder FOLDER] [--configuration Debug|Release] --run COMMAND..., or generate, or clean"

    /// Nil for words it doesn't take.
    init?(_ words: [String]) {
        guard let verb = Verb(rawValue: words.first ?? "") else { return nil }
        self.verb = verb
        if verb == .generate || verb == .clean { if words.count > 1 { return nil }; return }
        var at = 1
        while at < words.count {
            let word = words[at]
            switch word {
            case "--run":
                command = Array(words[(at + 1)...])
                if command.isEmpty { return nil }
                at = words.count
                continue
            case "--scheme", "--configuration", "--folder", "--app":
                guard at + 1 < words.count, !words[at + 1].isEmpty else { return nil }
                let value = words[at + 1]
                switch word {
                case "--scheme": scheme = value
                case "--configuration": configuration = value
                case "--folder":
                    guard Self.isFolder(value) else { return nil }
                    folder = "build/\(value)"
                default: app = "\(value).app"
                }
                at += 1
            default: products.append(word)
            }
            at += 1
        }
        if verb == .run {
            if configuration.isEmpty { configuration = "Debug" }
            guard !command.isEmpty, scheme.isEmpty, app == nil, products.isEmpty else { return nil }
        } else {
            guard !scheme.isEmpty, app == nil || products.isEmpty else { return nil }
            if let app { products = [app] }
            // Each is removed, so a name that is none would take the whole folder.
            guard !products.isEmpty, products.allSatisfy({ !$0.isEmpty && !$0.contains("/") && $0 != "." && $0 != ".." }) else { return nil }
        }
        guard ["Debug", "Release"].contains(configuration) else { return nil }
    }

    private static func isFolder(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        func plain(_ byte: UInt8) -> Bool { byte.isDigit || byte.isLetter }
        return bytes.first.map(plain) == true && bytes.allSatisfy { plain($0) || [0x2E, 0x5F, 0x2D].contains($0) }
    }

    /// Where its configuration's products are, and each one of its own.
    var place: String { "\(folder)/Build/Products/\(configuration)" }
    var made: [String] { products.map { "\(place)/\($0)" } }

    /// The folders and files it writes in, or removes from: a link at one would lead it to another checkout's
    /// files, or an installed app's.
    var writes: [String] {
        switch verb {
        case .run: [folder, "\(folder)/.releasekit.lock"]
        case .build:
            [folder] + [".releasekit.lock", ".releasekit.log", "Build", "Logs", "SourcePackages", "Build/Intermediates.noindex", "Build/Products"]
                .map { "\(folder)/\($0)" } + [place]
        default: []
        }
    }

    /// xcodebuild's own words. ARCHS is the app's, which a Release app alone is built for.
    func words(project: String, machine: String, archs: String?, version: String?) -> [String] {
        ["xcodebuild", "-project", project, "-scheme", scheme, "-configuration", configuration, "-derivedDataPath", folder,
         "-destination", "platform=macOS,arch=\(machine)", "SDK_STAT_CACHE_ENABLE=NO"]
            + (archs.map { ["ARCHS=\($0)", "ONLY_ACTIVE_ARCH=NO"] } ?? ["ONLY_ACTIVE_ARCH=YES"])
            + (version.map { ["MARKETING_VERSION=\($0)"] } ?? []) + ["build"]
    }
}
