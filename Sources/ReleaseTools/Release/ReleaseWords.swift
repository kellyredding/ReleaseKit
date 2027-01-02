import Foundation

/// What a release works out from text alone.
enum ReleaseWords {
    static let usage = """
    Releases the version in VERSION: checks, packages a signed archive, verifies
    it, then tags vX.Y.Z and publishes a GitHub release marked latest with the
    archive and the notes in release-notes/vX.Y.Z.md, which must already be
    committed.

    Usage: bin/release [--dry-run] [--fresh]

      --dry-run   Do everything up to the tag, and stop. Nothing is pushed or
                  published; the verified archive is left in dist/.
      --fresh     Rerun the checks and rebuild, even when dist/ already holds an
                  archive checked and verified for this commit, or a gate's
                  record says a check passed on it.

    A release right after a dry run of the same commit reuses that run's archive
    instead of rerunning every check and rebuilding; it is verified again first.
    In an app whose checks have lists, make full-check is run first when no full
    check is recorded on this same tree, a dry run too, before anything is signed.
    Any other check whose gate passed on this tree, recorded by its make target,
    isn't run again.

    A failing check stops the release. Fix it and release again: a check is never
    rerun until it passes.

    Safe to run again. After a failure it finishes what the earlier run left
    undone (the tag, its push, the GitHub release); once the release is complete
    it says so and exits.

    Run it from a real terminal: signing reads the release identity from
    1Password, whose approval does not reach a shell without one.

    """

    /// The version a file holds. A top-level version: key, as a shard.yml or another YAML file writes it,
    /// quoted or not, is the version alone, an indented one (a dependency's) never; a file without one, a
    /// source file, gives its first "X.Y.Z".
    static func version(in text: String) -> String? {
        let lines = text.components(separatedBy: "\n"), space = CharacterSet.whitespacesAndNewlines
        if let key = lines.first(where: { $0.hasPrefix("version:") }) {
            var value = key.dropFirst("version:".count).trimmingCharacters(in: space)
            if let comment = value.range(of: "\\s+#", options: .regularExpression) { value = String(value[..<comment.lowerBound]) }
            for quote in ["\"", "'"] where value.count > 2 && value.hasPrefix(quote) && value.hasSuffix(quote) { value = String(value.dropFirst().dropLast()) }
            return Version.isPlain(value) ? value : nil
        }
        return text.components(separatedBy: "\"").dropFirst().dropLast().first(where: Version.isPlain)
    }

    /// The mark a run leaves once all of it has passed: the commit, and the checksum of the very archive, as
    /// anyone may package the same commit into dist/ after.
    static func mark(commit: String, sum: String) -> String { "\(commit) \(sum)\n" }
    /// What a checksum file says of one file, and nothing more.
    static func sumFile(_ sum: String, _ asset: String) -> String { "\(sum)  \(asset)\n" }

    static func tagMessage(name: String, version: String, record: String) -> String {
        "\(name) \(version)\n" + (record.isEmpty ? "" : "\n\(record)\n")
    }

    /// The release's description: how to install, the app's own part, how to update, then the notes, which
    /// are written by hand with the version bump and so reviewed before they are published.
    struct Description {
        var repository = "", noun = "", archs = "", minMacOS = "", usesCurl = false
        var preamble = "", update = "", notes = "", record = ""

        var text: String {
            let install = usesCurl ? "curl -fsSL https://raw.githubusercontent.com/\(repository)/HEAD/install.sh | bash"
                : "gh api -H 'Accept: application/vnd.github.raw' repos/\(repository)/contents/install.sh | bash"
            return "Install or update:\n\n```bash\n\(install)\n```\n\n"
                + (usesCurl ? "" : "Needs `gh`, signed in with access to \(repository). ") + "\(archs), macOS \(minMacOS) or later.\n"
                + "Install with the script, not a browser download: \(noun) is self-signed,\nand macOS blocks a browser download of it.\n\n"
                + (preamble.isEmpty ? "" : "\(preamble)\n\n")
                + (update.isEmpty ? "" : "Later updates: `\(update)`.\n\n")
                + "## What's new\n\n\(notes)" + (record.isEmpty ? "" : "\n\(record)\n")
        }
    }

    /// What a full check said last, for one that didn't pass: each line of its own, and what came after the
    /// last of them, as the keychain guard it runs inside may fail it once it has said PASSED. After a line
    /// of its own, make's say only that it failed. With none of its own, the last few of whatever it said.
    static func lastWords(_ said: String) -> [String] {
        var own: [String] = [], after: [String] = []
        for line in said.components(separatedBy: "\n") {
            if line.hasPrefix("full check: ") { own.append(line); after = [] } else if line.hasPrefix("make: ") || line.hasPrefix("make[") {
                if own.isEmpty { after.append(line) }
            } else { after.append(line) }
        }
        if after.last == "" { after.removeLast() }
        return own + (own.isEmpty ? after.suffix(5) : after[...])
    }

    static func makes(_ gates: [String]) -> String { gates.map { "make \($0)" }.joined(separator: ", ") }

    /// What gh says of a release: nothing there, drafted or with a file missing, or whole.
    enum Published: Equatable { case none, partly, whole }
    static let publishedQuery = #""\(.isDraft) \([.assets[] | select(.state == "uploaded") | .name] | sort | join(" "))""#
    static func published(status: Int32, said: String, asset: String, tag: String) throws -> Published {
        if status == 0 {
            if said == "false \(asset) \(asset).sha256" { return .whole }
            if said.hasPrefix("true") || said.hasPrefix("false") { return .partly }
            throw Stop("could not look up the \(tag) release: gh said \(said.isEmpty ? "nothing" : said)")
        }
        guard said == "release not found" else { throw Stop("could not look up the \(tag) release: \(said)") }
        return .none
    }
}
