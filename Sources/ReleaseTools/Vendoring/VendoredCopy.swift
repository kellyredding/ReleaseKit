/// An app's vendored copy of ReleaseKit as it is on disk, and what in it isn't its release's.
struct VendoredCopy {
    /// Each file SHA256SUMS names, and its checksum there.
    var listed: [(sum: String, file: String)] = []
    /// What each of those that is there comes to now; "" for one that can't be read.
    var sums: [String: String] = [:]
    /// Every file and link in it but SHA256SUMS, by the order of its bytes.
    var files: [String] = []
    /// The paths its release vendors that aren't there.
    var missing: [String] = []
    /// VERSION's two lines: the tag, or the word main, and the commit.
    var tag = "", commit = ""

    static func lines(_ sums: Bytes) -> [(sum: String, file: String)] {
        RawText.decode(sums).split(separator: "\n").compactMap { line in
            let parts = line.split(maxSplits: 1, omittingEmptySubsequences: true) { $0 == " " || $0 == "\t" }
            guard let sum = parts.first else { return nil }
            return (String(sum), parts.count < 2 ? "" : String(parts[1].drop { $0 == " " || $0 == "\t" }))
        }
    }

    /// An untagged commit of main names that commit, as bin/vendor does.
    private var release: (is: String, another: String, at: String) {
        let short = String(commit.prefix(12))
        return tag == "main" ? ("main at \(short)", "another commit", "main's \(short)") : (tag.isEmpty ? "?" : tag, "another tag", tag.isEmpty ? "the tag" : tag)
    }

    var faults: [String] {
        let name = tag.isEmpty ? "?" : tag, release = release
        var faults = listed.compactMap { sum, file -> String? in
            guard let now = sums[file] else { return "vendor/ReleaseKit/\(file) is missing" }
            return now == sum ? nil : "vendor/ReleaseKit/\(file) differs from ReleaseKit \(name)'s"
        }
        faults += missing.map {
            "vendor/ReleaseKit/\($0) is missing, though ReleaseKit \(release.is) vendors it: this copy was vendored from a checkout at \(release.another); vendor again from a checkout at \(release.at)"
        }
        let known = Set(listed.map(\.file))
        return faults + files.filter { !known.contains($0) }.map { "vendor/ReleaseKit/\($0) is not ReleaseKit \(name)'s" }
    }

    /// The copy at FOLDER; nil with no SHA256SUMS to hold it to.
    init?(at folder: String) throws {
        guard let list = try? Files.read("\(folder)/SHA256SUMS") else { return nil }
        listed = Self.lines(list)
        for (_, file) in listed where Files.isFile("\(folder)/\(file)") {
            // A link in a file's place is none of its release's, whatever it leads to now.
            sums[file] = Files.kind("\(folder)/\(file)") == .link ? "" : (try? Checksum.sha256(file: "\(folder)/\(file)")) ?? ""
        }
        do { files = try Files.tree(folder).filter { $0.kind != .folder && $0.path != "SHA256SUMS" }.map(\.path) } catch {
            throw Refusal("vendor/ReleaseKit couldn't all be looked through")
        }
        missing = VendoredPaths.all.filter { !Files.isThere("\(folder)/\($0)") }
        (tag, commit) = Self.version(at: folder)
    }
    init() {}

    static func version(at folder: String) -> (tag: String, commit: String) {
        let lines = (Files.words("\(folder)/VERSION") ?? "").split(separator: "\n", omittingEmptySubsequences: false).map { $0.filter { !$0.isWhitespace } }
        return (lines.first ?? "", lines.count > 1 ? lines[1] : "")
    }
}
