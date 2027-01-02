import Foundation

/// What bin/package was asked for, by its words.
struct PackageWords: Equatable {
    enum Question: Equatable { case help, toolchain, xcodeComponents }
    /// Something it only answers, in place of packaging.
    var question: Question?
    /// Not "local" alone: after a dot, that reads as a machine's name to an app's check for private details,
    /// and an app vendors this file.
    var isLocal = false, preflight = false
    /// op or adhoc, or nil for what the app's settings choose.
    var sign: String?
    var out: String?

    init(_ words: [String]) throws {
        var at = 0
        func value(_ what: String) throws -> String {
            guard at + 1 < words.count, !words[at + 1].isEmpty else { throw Stop(what) }
            at += 1
            return words[at]
        }
        while at < words.count {
            switch words[at] {
            case "--local": isLocal = true
            case "--preflight": preflight = true
            case "--toolchain": question = .toolchain
            case "--xcode-components": question = question == .toolchain ? question : .xcodeComponents
            case "--sign": sign = try value("--sign needs op or adhoc")
            case "--out": out = try value("--out needs a directory")
            case "-h", "--help": question = .help; return
            default: throw Stop("unknown option '\(words[at])'", status: 2)
            }
            at += 1
        }
        if let sign, sign != "op", sign != "adhoc" { throw Stop("--sign takes op or adhoc, not '\(sign)'", status: 2) }
    }

    static func usage(name: String, asset: String, localSign: String) -> String {
        let signs = localSign == "auto" ? "Signs with the release identity when op is installed or a\n               key source could take the signing, ad-hoc otherwise."
            : "Signs with the release identity or fails, never falling back\n               to ad hoc (local_sign=op)."
        return """
            Builds \(name) optimized, once its checks pass, signs it, and writes
            one archive for install.sh: <out>/\(asset) and its .sha256.

            Usage: bin/package [--local] [--sign op|adhoc] [--out DIR]
                   bin/package --preflight
                   bin/package --toolchain
                   bin/package --xcode-components

              --local      Allow uncommitted changes (for an update from a checkout).
                           \(signs) Pass --sign adhoc to skip 1Password on purpose.
              --sign       Force a signing mode. A release (no --local) always uses op.
              --out        Where to write the archive (default: dist/).
              --preflight  Check only that this machine can build a release (Apple
                           Silicon, macOS, the tools), then stop. bin/release runs it first.
              --toolchain  Print what the checks and build depend on beyond the commit,
                           which a gate's record holds, then stop.
              --xcode-components
                           Check only that Xcode has the components the build needs
                           (RK_XCODE_COMPONENTS), trusting a pass already seen with this
                           Xcode, then stop. make releasekit-xcode-components runs it.

            """
    }
}

/// Who started bin/package, by what it was handed: each names the process that must be its parent, so a value
/// left in a shell, or inherited by a run nested in another, changes nothing.
struct PackageCaller: Equatable {
    /// bin/release's own run, which has run the preflight: when --fresh began, before which no gate's record is
    /// trusted, and the commit it checked and was approved for.
    struct Release: Equatable { var since: Int, commit: String }
    var release: Release?
    var installTest = false

    init(releaseRun: String?, installTestRun: String?, parent: String, local: Bool) {
        let words = Names.words(releaseRun)
        if words.count > 1, words[0] == parent, let since = Int(words[1]), words[1].utf8.allSatisfy(\.isDigit) {
            release = Release(since: since, commit: words.count > 2 ? words[2] : "")
        }
        installTest = installTestRun == parent && local && release == nil
    }
}

/// An app's settings for a package, each held to what it may be before anything is built. README.md,
/// "Settings and hooks", says what each is.
struct PackageSettings {
    struct Copy: Equatable { var name, source: String }
    struct Staged: Equatable { var source, destination: String }
    struct Update: Equatable {
        var command, repository, installs, fetch: String
        var markers: [String]
        /// Those its helper is built for, once each.
        var archs: [String]
    }

    static let names = InstallerHalf.shared + [
        "RK_BINARY_ID_PREFIX", "RK_BUILD_MIN_MACOS", "RK_TOOLS", "RK_XCODE_COMPONENTS", "RK_SIGNING_LABEL", "RK_SIGNING_PROGRESS_LABEL",
        "RK_BINARY_COPIES", "RK_STAGED_PATHS", "RK_ALLOWED_LIBRARY_ROOTS", "RK_ENTITLEMENTS", "RK_UPDATE_INSTALLS", "RK_UPDATE_COMMAND",
        "RK_UPDATE_MARKERS", "RK_PACKAGE_GATES", "RK_PACKAGE_JOBS",
    ]

    let tool, asset, prefix, name, label, progressLabel: String
    let minMacOS, buildMinMacOS: String
    /// RK_ARCHS as it is set, none where it isn't; `archs` is what that comes to.
    let archsSet: [String], archs: [String]
    let tools, components, gates, jobs, libraryRoots: [String]
    let copies: [Copy], staged: [Staged]
    let entitlements: [String: String]
    let grants: [String]
    /// Nil where an installer of the app's own registers them or doesn't, and the app doesn't say.
    let launchServices: String?
    let helpers: [String]
    let update: Update?

    /// SEES says whether the app defines a function.
    init(_ values: [String: String], choices: Choices, root: String, sees: (String) throws -> Bool) throws {
        func refuse(_ words: String) -> Stop { Stop(words, status: 2) }
        func value(_ name: String) -> String? { values[name].flatMap { $0.isEmpty ? nil : $0 } }
        func needed(_ name: String) throws -> String {
            guard let value = value(name) else { throw refuse("the app sets no \(name)") }
            return value
        }
        (tool, asset, prefix, minMacOS) = (try needed("RK_TOOL"), try needed("RK_ASSET"), try needed("RK_BINARY_ID_PREFIX"), try needed("RK_MIN_MACOS"))
        guard minMacOS.utf8.allSatisfy(\.isDigit), let floor = Int(minMacOS) else {
            throw refuse("RK_MIN_MACOS takes a whole major version, such as 15, not '\(minMacOS)'")
        }
        archsSet = Names.words(value("RK_ARCHS"))
        do { _ = try Names.archs(value("RK_ARCHS")) } catch let refusal as Refusal { throw refuse(refusal.words) }
        archs = archsSet.isEmpty ? ["arm64"] : archsSet
        guard try sees("rk_build") else { throw refuse("the app defines no rk_build") }
        guard try !sees("rk_checks") else {
            throw refuse("the app's checks before signing are make targets now, which bin/package runs beside the build.\n    name them in RK_PACKAGE_GATES and remove rk_checks (README.md, \"A gate's record\")")
        }
        gates = Names.words(value("RK_PACKAGE_GATES"))
        jobs = Names.words(value("RK_PACKAGE_JOBS"))
        var seen: Set<String> = []
        for (setting, words, twice) in [("RK_PACKAGE_GATES", gates, "twice"), ("RK_PACKAGE_JOBS", jobs, "twice, or as one of RK_PACKAGE_GATES too")] {
            for word in words {
                guard GateRecord.isName(word), word != "build", word != "releasekit-update" else {
                    throw refuse("\(setting) takes make targets other than build and releasekit-update, not '\(word)'")
                }
                guard seen.insert(word).inserted else { throw refuse("\(setting) names \(word) \(twice)") }
            }
        }
        name = value("RK_DISPLAY_NAME") ?? tool
        label = value("RK_SIGNING_LABEL") ?? name
        progressLabel = value("RK_SIGNING_PROGRESS_LABEL") ?? label
        buildMinMacOS = value("RK_BUILD_MIN_MACOS") ?? minMacOS
        tools = Names.words(value("RK_TOOLS"))
        libraryRoots = Names.words(value("RK_ALLOWED_LIBRARY_ROOTS"))

        copies = try Names.words(value("RK_BINARY_COPIES")).map { word in
            let parts = word.split(separator: "=", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, !word.contains("/") else { throw refuse("RK_BINARY_COPIES takes COPY=SOURCE words, not '\(word)'") }
            return Copy(name: parts[0], source: parts[1])
        }
        staged = try Names.words(value("RK_STAGED_PATHS")).map { word in
            guard let staged = Self.staged(word) else {
                throw refuse("RK_STAGED_PATHS takes SRC=DEST words, DEST a new path in the archive folder (not bin/, VERSION, manifest.json, \(FileList.name), its signature or a bundle), not '\(word)'")
            }
            return staged
        }
        entitlements = try SignatureRules.entitlements(Names.words(value("RK_ENTITLEMENTS")), root: root)
        do { components = try XcodeComponents.named(value("RK_XCODE_COMPONENTS") ?? "") } catch let refusal as Refusal { throw refuse(refusal.words) }
        grants = Names.words(value("RK_PRIVACY_GRANTS"))
        if let other = grants.first(where: { $0 != "full-disk-access" }) { throw refuse("RK_PRIVACY_GRANTS takes full-disk-access, not '\(other)'") }
        // An assembled installer registers none unless told to, and what one of the app's own does isn't known.
        launchServices = value("RK_LAUNCH_SERVICES") ?? (choices[.installer] == "assembled" ? "false" : nil)
        if let launchServices, launchServices != "true", launchServices != "false" { throw refuse("RK_LAUNCH_SERVICES takes true or false, not '\(launchServices)'") }
        let tool = tool
        helpers = Names.words(value("RK_HELPERS"))
        if let bad = helpers.first(where: { $0 == tool || !$0.utf8.allSatisfy { $0.isLetter || $0.isDigit || [0x2E, 0x5F, 0x2B, 0x2D].contains($0) } }) {
            throw refuse("RK_HELPERS takes the names of binaries in bin/ other than \(tool), not '\(bad)'")
        }

        guard helpers.contains("releasekit-update") else { update = nil; return }
        guard let repository = value("RK_REPO") else { throw refuse("releasekit-update installs from RK_REPO's releases: set it where bin/package sees it") }
        guard let installs = value("RK_UPDATE_INSTALLS") else { throw refuse("releasekit-update's help says what an install replaces: set RK_UPDATE_INSTALLS") }
        let command = value("RK_UPDATE_COMMAND") ?? "\(tool) update", markers = value("RK_UPDATE_MARKERS") ?? "bin/package install.sh"
        func holdsControl(_ text: String, but allowed: String = "") -> Bool { text.unicodeScalars.contains { ($0.value < 0x20 || $0.value == 0x7F) && !allowed.unicodeScalars.contains($0) } }
        for (setting, text) in [("RK_UPDATE_COMMAND", command), ("RK_REPO", repository), ("RK_DISPLAY_NAME", name), ("RK_UPDATE_MARKERS", markers)] where holdsControl(text) {
            throw refuse("\(setting) holds a control character: releasekit-update's settings are one line each")
        }
        guard !holdsControl(installs, but: "\n") else { throw refuse("RK_UPDATE_INSTALLS holds a control character other than a newline") }
        guard floor >= 14 else { throw refuse("releasekit-update runs on macOS 14 or later, but RK_MIN_MACOS is \(minMacOS)") }
        update = Update(command: command, repository: repository, installs: installs, fetch: choices[.fetch], markers: Names.words(markers),
                        archs: archs.reduce(into: []) { if !$0.contains($1) { $0.append($1) } })
    }

    private static func staged(_ word: String) -> Staged? {
        guard let equals = word.firstIndex(of: "=") else { return nil }
        let source = String(word[..<equals]), destination = String(word[word.index(after: equals)...])
        let first = destination.prefix { $0 != "/" }
        guard !source.isEmpty, !destination.isEmpty, !destination.hasPrefix("/"), !"/\(destination)/".contains("/../"), first != "bin",
              !FileList.reserved.contains(String(first)), !first.hasSuffix(".app") else { return nil }
        return Staged(source: source, destination: destination)
    }

    /// The commands its preflight looks for, in turn.
    func commands(local: Bool, kitTools: [String]) -> [String] {
        ["git", "xcrun", "tar", "shasum", "otool", "lipo", "codesign", "ditto"]
            // A local package goes on without a sign-in, so without gh.
            + (local ? [] : ["gh"]) + (update == nil ? [] : ["swift"]) + (components.isEmpty ? [] : ["xcodebuild"]) + (archsSet.isEmpty ? [] : ["vtool"])
            + (gates.isEmpty && jobs.isEmpty ? [] : kitTools) + tools
    }
    static func missing(_ command: String) -> String {
        command == "shellcheck" ? "'shellcheck' is not installed. Run: brew install shellcheck" : "'\(command)' is not installed."
    }
}

/// The app's own manifest fields, as its rk_manifest_fields prints them.
enum AppFields {
    private static let own: Set<String> = [
        "version", "commit", "dirty", "built_at", "signing", "certificate_sha1", "binary_sha256", "binaries_sha256", "archs", "min_macos",
        "binary_versions", "privacy_grants", "launch_services", "bundles", "update",
    ]
    static func read(_ text: String) throws -> [Manifest.Named] {
        try text.components(separatedBy: "\n").filter { !$0.isEmpty }.map { line in
            let named = line.hasPrefix("\"") ? line.range(of: "\": ") : nil
            guard let named, case let name = line[line.index(after: line.startIndex)..<named.lowerBound], !name.isEmpty, named.upperBound < line.endIndex,
                  name.utf8.allSatisfy({ $0.isLetter || $0.isDigit || [0x2E, 0x5F, 0x2D].contains($0) }) else {
                throw Stop("the app's manifest fields hold '\(line)', not \"key\": <one line of JSON>")
            }
            guard !own.contains(String(name)) else { throw Stop("the app's manifest fields hold \"\(name)\", which is the manifest's own field") }
            var value = String(line[named.upperBound...])
            if value.hasSuffix(",") { value.removeLast() }
            return Manifest.Named(name: String(name), value: value)
        }
    }

    /// Whether TEXT is a version an app may give a binary: X.Y.Z, and what may follow.
    static func isVersion(_ text: String) -> Bool {
        let end = text.firstIndex { $0 == "-" || $0 == "+" } ?? text.endIndex, more = text[end...].dropFirst()
        return Version.isPlain(String(text[..<end])) && (end == text.endIndex || !more.isEmpty)
            && more.utf8.allSatisfy { $0.isLetter || $0.isDigit || $0 == 0x2E || $0 == 0x2D }
    }
}
