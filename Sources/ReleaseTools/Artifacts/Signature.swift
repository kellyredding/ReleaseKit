import Foundation

/// Holds an artifact's signature to what an app's settings ask of it, as codesign reads it. It signs
/// nothing, and asks for no key.
struct SignatureRules {
    enum How: Equatable {
        /// Any signature; one by some identity; and one by this identity, whose certificate this is. The
        /// name alone can be forged by any identity; the pin can't.
        case adhoc, identity, pinned(name: String, sha1: String)
    }
    var how: How
    /// The hardened_runtime setting: none, bundles or all. Anything else couldn't be read, and is refused.
    var hardenedRuntime = "none"
    /// RK_ENTITLEMENTS' plists by identifier, each whole path as it is to be read.
    var entitlements: [String: String] = [:]
    /// The identifier a program is signed as, but for its name.
    var prefix = ""
    let world: World

    private func codesign(_ words: String..., in folder: String? = nil) -> Answer? { codesign(words, in: folder) }
    private func codesign(_ words: [String], in folder: String? = nil) -> Answer? { world.program(["codesign"] + words, folder) }

    func wantsRuntime(bundle: Bool) throws -> Bool {
        switch hardenedRuntime {
        case "all": true
        case "bundles": bundle
        case "none": false
        default: throw Stop("the app's hardened_runtime setting couldn't be read, so nothing more was signed or checked")
        }
    }

    /// What the signature at PATH is, as LABEL in any words, signed as IDENTIFIER where one is given. DETACHED is
    /// the file that holds it, for a plain file, which no setting for code is asked of.
    func check(_ path: String, bundle: Bool, identifier: String?, label: String, detached: String? = nil) throws {
        let of = Self.words(path, detached: detached)
        let verified = codesign(["--verify"] + (bundle && Artifact.kind(path) == S_IFDIR ? ["--deep"] : []) + ["--strict"] + of)
        guard verified?.status == 0 else { throw Stop("\(label) does not verify") }
        guard let shown = codesign(["-dv", "--verbose=2"] + of), shown.status == 0 else { throw Stop("\(label)'s signature couldn't be read") }
        let lines = RawText.decode(shown.out + shown.said).components(separatedBy: "\n")
        switch how {
        case .adhoc: break
        case .identity: guard lines.contains(where: { $0.hasPrefix("Authority=") }) else { throw Stop("\(label) is not signed by an identity") }
        case .pinned(let name, _): guard lines.contains("Authority=\(name)") else { throw Stop("\(label) is not signed by \(name)") }
        }
        if let identifier, !lines.contains("Identifier=\(identifier)") { throw Stop("\(label) is not signed as \(identifier)") }

        if detached == nil { try checkRuntime(path, bundle: bundle, identifier: identifier, label: label, lines) }
        if case .pinned(_, let pin) = how {
            let sha1 = try certificate(of: path, label: label, detached: detached)
            guard sha1 == pin else { throw Stop("\(label) is signed by certificate \(sha1), not the pinned \(pin)") }
        }
    }
    private static func words(_ path: String, detached: String?) -> [String] { (detached.map { ["--detached", $0] } ?? []) + [path] }

    private func checkRuntime(_ path: String, bundle: Bool, identifier: String?, label: String, _ lines: [String]) throws {
        let has = lines.contains { Self.flags($0).contains("runtime") }, wants = try wantsRuntime(bundle: bundle)
        if wants, !has { throw Stop("\(label) is signed without the hardened runtime, which hardened_runtime=\(hardenedRuntime) asks for") }
        if has, !wants { throw Stop("\(label) is signed with the hardened runtime, which hardened_runtime=\(hardenedRuntime) leaves off") }
        if has, !entitlements.isEmpty, let file = entitlements[identifier ?? self.identifier(of: path)] {
            let signed = codesign("-d", "--entitlements", "-", "--xml", path).flatMap { Artifact.property($0.out) } as? NSDictionary
            let wanted = (try? Files.read(file)).flatMap { Artifact.property($0) } as? NSDictionary
            guard let wanted, signed == wanted else { throw Stop("\(label) is not signed with the entitlements in \(file)") }
        }
    }

    /// A whole bundle: itself, and each piece of its nested code.
    func check(bundle: Artifact, identifier: String) throws {
        try check(bundle.path, bundle: true, identifier: identifier, label: bundle.name)
        guard let code = try? bundle.nestedCode() else {
            throw Stop("the code inside \(bundle.name) couldn't all be listed, so its signatures weren't all checked")
        }
        for nested in code { try check(nested, bundle: true, identifier: nil, label: "\(bundle.name)/\(nested.dropFirst(bundle.path.count + 1))") }
    }

    /// The identifier what is at PATH is signed as: a bundle's own (a framework's is under Resources), or a
    /// file's by its name.
    func identifier(of path: String) -> String {
        guard Artifact.kind(path) == S_IFDIR else { return "\(prefix).\((path as NSString).lastPathComponent)" }
        return ["Contents", "Resources"].lazy.compactMap { Artifact.plist("\(path)/\($0)/Info.plist", "CFBundleIdentifier") }.first ?? ""
    }

    /// The names in a CodeDirectory line's flags=0x…(…).
    static func flags(_ line: String) -> [String] {
        guard line.hasPrefix("CodeDirectory "), let flags = line.range(of: " flags=0x", options: .backwards) else { return [] }
        let rest = line[flags.upperBound...].drop { $0.isHexDigit }
        guard rest.first == "(", let end = rest.firstIndex(of: ")") else { return [] }
        return rest[rest.index(after: rest.startIndex)..<end].split(separator: ",").map(String.init)
    }

    /// The SHA-1 of the certificate the signature at PATH, or the one DETACHED holds for it, is by.
    func certificate(of path: String, label: String, detached: String? = nil) throws -> String {
        var template = Array("\(world.setting("TMPDIR") ?? "/tmp")/releasekit-certs.XXXXXX".utf8CString)
        guard let made = mkdtemp(&template) else { throw Stop("no folder could be made under TMPDIR") }
        let folder = String(cString: made)
        // A signal as codesign runs ends this program from here, so the folder is the clean-up's too.
        let gone = Ending.shared.add { try? FileManager.default.removeItem(atPath: folder) }
        defer { Ending.shared.drop(gone) }
        // It is asked from that folder, where a path that isn't whole would name nothing.
        _ = codesign(["-d", "--extract-certificates=cert"] + Self.words(world.path(path), detached: detached.map { world.path($0) }), in: folder)
        guard let bytes = try? Files.read("\(folder)/cert0") else { throw Stop("no certificate could be read from \(label)'s signature") }
        return Checksum.sha1(bytes)
    }

    /// RK_ENTITLEMENTS' words, each IDENTIFIER=PLIST, as they are to be read from under ROOT.
    static func entitlements(_ words: [String], root: String) throws -> [String: String] {
        var found: [String: String] = [:]
        for word in words {
            let parts = word.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2, !parts[0].isEmpty, !parts[0].contains("/"), !parts[1].isEmpty else {
                throw Stop("RK_ENTITLEMENTS takes IDENTIFIER=PLIST words, not '\(word)'", status: 2)
            }
            let file = parts[1].hasPrefix("/") ? parts[1] : "\(root)/\(parts[1])"
            guard let bytes = try? Files.read(file), Artifact.property(bytes) is [String: Any] else {
                throw Stop("RK_ENTITLEMENTS gives \(parts[0]) \(file), which is no property list", status: 2)
            }
            if found[parts[0]] == nil { found[parts[0]] = file }
        }
        return found
    }
}