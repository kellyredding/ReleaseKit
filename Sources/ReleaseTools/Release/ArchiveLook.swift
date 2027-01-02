import Foundation

/// Holds an unpacked archive to its manifest, and both to the release: every program and bundle, its checksum,
/// its version, what it runs on and who signed it; and its other files, the manifest too, to their signed list.
struct ArchiveLook {
    /// The folder of the tool's name that it was unpacked to.
    var folder: String
    var tool: String, version: String, commit: String, pin: String, prefix: String
    /// What an assembled installer installs, or nil for an app with its own.
    var installs: (binaries: [String], helpers: [String])?
    /// Each copy's name, and its source's.
    var copies: [String: String] = [:]
    /// The paths RK_STAGED_PATHS stages, in the archive.
    var staged: [String] = []
    var rules = ArtifactRules()
    var signature: SignatureRules
    /// What a program prints when it is asked its version, and whether its errors are dropped.
    var says: (_ program: String, _ quietly: Bool) throws -> String

    private func bin(_ name: String) -> String { "\(folder)/bin/\(name)" }
    private func runs(_ name: String) -> Bool { !name.contains("/") && Artifact.isFile(bin(name)) && access(bin(name), X_OK) == 0 }
    private func names(in path: String) throws -> [String] {
        do { return try FileManager.default.contentsOfDirectory(atPath: path).filter { !$0.hasPrefix(".") }.sorted(by: Artifact.byBytes) } catch { throw Stop("the archive's files couldn't be listed") }
    }

    private func manifest() throws -> Manifest {
        guard let text = try? Files.read("\(folder)/manifest.json") else { throw Stop("the archive holds no \(tool)/manifest.json") }
        guard let manifest = Manifest(RawText.decode(text)) else { throw Stop("the archive's manifest.json isn't set out as an installer reads it") }
        guard manifest["version"] == version else { throw Stop("manifest is not version \(version)") }
        guard manifest[raw: "dirty"] == "false" else { throw Stop("the archive was built from a dirty tree") }
        guard manifest["commit"] == commit else { throw Stop("the archive was not built from \(commit); run with --fresh") }
        guard runs(tool) else { throw Stop("the archive holds no bin/\(tool)") }
        return manifest
    }

    /// What is wrong between its programs and the ones an installer installs.
    func faults() throws -> [String] {
        _ = try manifest()
        return try installs.map { ArtifactRules.programFaults(made: try names(in: "\(folder)/bin"), binaries: $0.binaries, helpers: $0.helpers) } ?? []
    }

    /// The command its releasekit-update gives for an update, or "" for an archive without one.
    func check() throws -> String {
        let manifest = try manifest(), reported = try says(bin(tool), false)
        guard reported == "\(tool) \(version)" else { throw Stop("\(tool) reports '\(reported)', not '\(tool) \(version)'") }
        try checkPrograms(manifest)
        try checkFields(manifest)
        try checkVersions(manifest)
        try checkBundles(manifest)
        for path in staged where access("\(folder)/\(path)", F_OK) != 0 { throw Stop("the archive holds no \(path), which RK_STAGED_PATHS stages") }
        try checkList()
        return try update(manifest)
    }

    /// Every other file, the manifest among them, held to the list, and the list to its signature, by the pinned
    /// identity.
    private func checkList() throws {
        let list = "\(folder)/\(FileList.name)", signature = "\(folder)/\(FileList.signature)"
        guard Artifact.isFile(list), Artifact.isFile(signature), let bytes = try? Files.read(list) else { throw Stop("the archive holds no \(FileList.name), the signed list of its files") }
        try self.signature.check(list, bundle: false, identifier: "\(prefix).\(FileList.name)", label: FileList.name, detached: signature)
        guard try RawText.encode(FileList.text(folder, tool: tool, version: version, commit: commit)) == bytes else { throw Stop("the archive's files aren't those its \(FileList.name) lists") }
    }

    /// Each program: its checksum as the manifest records it, its libraries, and its signature, by the pinned
    /// identity, as the prefix and its name (a copy: its source's name, and its source's bytes).
    private func checkPrograms(_ manifest: Manifest) throws {
        let programs = try names(in: "\(folder)/bin").filter { Artifact.isFile(bin($0)) }
        if manifest["binary_sha256"] != nil, programs.count != 1 { throw Stop("the manifest records one binary, but the archive's bin/ holds \(programs.count)") }
        let recorded = manifest.sums(only: programs.first ?? "")
        for entry in recorded where access(bin(entry.name), F_OK) != 0 { throw Stop("the manifest records bin/\(entry.name), which the archive doesn't hold") }
        for name in programs {
            guard let want = recorded.last(where: { $0.name == name })?.value, !want.isEmpty else { throw Stop("bin/\(name) is in the archive, but not in its manifest") }
            guard try Checksum.sha256(file: bin(name)) == want else { throw Stop("bin/\(name)'s checksum is not the manifest's") }
            let source = copies[name] ?? name
            if source != name {
                guard let bytes = try? Files.read(bin(source)), try Files.read(bin(name)) == bytes else { throw Stop("bin/\(name) is not a copy of bin/\(source)") }
            }
            try rules.check(Artifact(bin(name)))
            try signature.check(bin(name), bundle: false, identifier: "\(prefix).\(source)", label: name)
        }
    }

    /// What the archive runs on, and the pin an install's doctor holds each signer to.
    private func checkFields(_ manifest: Manifest) throws {
        let archs = (rules.archs.isEmpty ? ["arm64"] : rules.archs).joined(separator: " ")
        func field(_ name: String) -> String { manifest[name] ?? "" }
        guard field("archs") == archs else { throw Stop("the manifest says the archive runs on '\(field("archs"))', but RK_ARCHS says '\(archs)'") }
        guard field("min_macos") == rules.minMacOS else { throw Stop("the manifest says the archive needs macOS '\(field("min_macos"))', but RK_MIN_MACOS says \(rules.minMacOS)") }
        guard field("certificate_sha1") == pin else { throw Stop("the manifest records the certificate '\(field("certificate_sha1"))', but this release is pinned to \(pin)") }
    }

    /// Each program its manifest gives a version, asked for it.
    private func checkVersions(_ manifest: Manifest) throws {
        guard manifest[raw: "binary_versions"] != nil else { throw Stop("the manifest holds no binary_versions") }
        guard let versions = manifest.versions else { throw Stop("the manifest's binary_versions isn't one \"NAME\": \"X.Y.Z\" a binary") }
        for listed in versions {
            guard runs(listed.name) else { throw Stop("the manifest gives bin/\(listed.name) a version, but the archive holds no bin/\(listed.name)") }
            if listed.name == tool {
                guard listed.value == version else { throw Stop("the manifest says \(tool) is \(listed.value), but VERSION says \(version)") }
                continue
            }
            let first = try says(bin(listed.name), true).components(separatedBy: "\n")[0]
            let reported = first.split(separator: " ", omittingEmptySubsequences: false).last.map(String.init) ?? ""
            guard reported == listed.value else { throw Stop("bin/\(listed.name) reports \(reported.isEmpty ? "nothing" : reported), but the manifest says \(listed.value)") }
        }
    }

    /// Each bundle: as the manifest records it, at VERSION, its libraries, and its whole signature, nested code and all.
    private func checkBundles(_ manifest: Manifest) throws {
        for recorded in manifest.bundles {
            let bundle = Artifact("\(folder)/\(recorded.name)"), name = recorded.name, id = recorded.identifier
            guard !name.contains("/"), bundle.isBundle else { throw Stop("the manifest records \(name), which the archive doesn't hold") }
            guard (try? bundle.checksum()) == recorded.sha256 else { throw Stop("\(name)'s checksum is not the manifest's") }
            guard recorded.version == version else { throw Stop("\(name) is not version \(version)") }
            try bundle.checkStamp(version: version, commit: commit)
            guard bundle.plist("CFBundleIdentifier") == id else { throw Stop("\(name)'s CFBundleIdentifier is not the manifest's \(id)") }
            guard id == prefix || id.hasPrefix("\(prefix).") else { throw Stop("\(name)'s identifier, \(id), is not \(prefix) or under it") }
            try rules.check(bundle)
            try signature.check(bundle: bundle, identifier: id)
        }
        for name in try names(in: folder) where name.hasSuffix(".app") && !manifest.bundles.contains(where: { $0.name == name }) {
            throw Stop("\(name) is in the archive, but not in its manifest")
        }
    }

    /// As the archive tells its releasekit-update: an app may set it where only bin/package sees it.
    private func update(_ manifest: Manifest) throws -> String {
        guard let value = manifest[raw: "update"] else { return "" }
        let update = try? JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String: Any]
        guard let command = update?["command"] as? String else { throw Stop("the manifest's update names no command; nothing was tagged or published.") }
        return command
    }
}
