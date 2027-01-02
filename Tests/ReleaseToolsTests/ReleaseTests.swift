import XCTest
@testable import ReleaseTools

/// What a release asks, in which order, what stops it, and what it publishes, over a made-up app. One whole
/// dry run and release of a real one is ReleaseRunTests'.
final class ReleaseTests: ToolsTestCase {
    private var app: MadeRelease!
    private typealias Made = MadeRelease
    private let asset = MadeRelease.asset

    override func setUpWithError() throws { app = try MadeRelease(try scratch()) }

    /// bin/release WORDS, --dry-run unless it is told otherwise, stops so, with nothing tagged or published.
    private func stops(_ words: String, status: Int32 = 1, _ run: [String] = ["--dry-run"], line: UInt = #line, _ change: (Made) throws -> Void = { _ in }) throws {
        let app = try MadeRelease(try scratch())
        try change(app)
        XCTAssertEqual(try self.run(app, run), status, app.said, line: line)
        XCTAssertTrue(app.said.contains(words), app.said, line: line)
        XCTAssertTrue(app.untouched, "\(app.asked)", line: line)
        XCTAssertFalse(app.said.contains(Made.tip), app.said, line: line)
        self.app = app
    }
    private func run(_ app: Made, _ words: [String]) throws -> Int32 {
        switch words.count { case 0: try app.run(); case 1: try app.run(words[0]); case 2: try app.run(words[0], words[1]); default: try app.run(words[0], words[1], words[2]) }
    }
    private func released(_ words: String..., line: UInt = #line) throws { XCTAssertEqual(try run(app, words), 0, app.said, line: line) }

    // MARK: - From a dry run to a release

    func testADryRunThenItsRelease() throws {
        app.hooks["rk_approve"] = { [unowned self] words in
            XCTAssertEqual(Array(words.dropFirst()), ["sample-tool", "0.0.1"])
            app.values["RK_RECORD_LINE"] = "Released on someone's word."
            return (0, "")
        }
        app.hooks["rk_verify"] = { words in
            XCTAssertTrue(Artifact("\(words[0])/Sample Viewer.app").isBundle && words[1] == "0.0.1")
            return (0, "")
        }
        app.hooks["rk_description_preamble"] = { _ in (0, "It installs beside the command.\n\n") }
        try released("--dry-run")
        XCTAssertTrue(app.untouched)
        // The words a person reads name dist/ alone, never the folder it is made in.
        XCTAssertTrue(app.said.contains("==> Wrote \(app.root)/dist/\(asset) (4.0K)\n\(app.root)/dist/\(asset)\n"), app.said)
        XCTAssertFalse(app.said.contains("sample-tool-archive."))
        XCTAssertTrue(app.said.contains("    archive verified: sample-tool 0.0.1, signed by Example Signing (\(Made.pin))\n"))
        XCTAssertTrue(app.said.contains("==> Dry run: stopping before the tag. Archive: \(app.root)/dist/\(asset)\n==> The release description would be:\n\nInstall or update:\n"))
        let description = """
        Install or update:

        ```bash
        gh api -H 'Accept: application/vnd.github.raw' repos/example/sample-tool/contents/install.sh | bash
        ```

        Needs `gh`, signed in with access to example/sample-tool. Apple Silicon, macOS 14 or later.
        Install with the script, not a browser download: sample-tool is self-signed,
        and macOS blocks a browser download of it.

        It installs beside the command.

        ## What's new

        - The first release.

        Released on someone's word.

        """
        XCTAssertTrue(app.said.hasSuffix(description), app.said)
        // The mark names the commit and the very archive.
        let sum = try Checksum.sha256(file: "\(app.root)/dist/\(asset)")
        XCTAssertEqual(try app.text("dist/.checked-commit"), "\(Made.head) \(sum)\n")
        // The approval first, the looks for private details before anything slow, and the archive's before it is unpacked.
        func at(_ words: String) -> Int { app.asked.firstIndex { $0.hasPrefix(words) } ?? -1 }
        let order = ["rk_approve", "git rev-parse --abbrev-ref", "git fetch", "gh auth", "bash /kit/scripts/vendor-check.sh disclosure", "bash scripts/check-disclosure.sh --release", "bash scripts/check-disclosure.sh --release tag-message",
                     "gh release view", "bin/package --preflight", "records", "bin/package --sign op", "bash scripts/check-disclosure.sh --archive", "tar", "rk_verify", "rk_description_preamble",
                     "bash scripts/check-disclosure.sh --release release-description"].map(at)
        XCTAssertTrue(order == order.sorted() && !order.contains(-1), "\(app.asked)")
        XCTAssertTrue(app.did("bin/package --sign op --out") && app.asked.contains { $0.hasSuffix(" run 0 \(Made.head)") })

        // Its release makes nothing again, and looks at the archive as hard.
        try released()
        XCTAssertTrue(app.said.contains("==> Reusing the archive a dry run checked and built for \(Made.head.prefix(12)) (--fresh to redo)"))
        XCTAssertFalse(app.did("records") || app.did("bin/package --sign") || app.did("make check"))
        XCTAssertTrue(app.did("rk_verify") && app.did("bash scripts/check-disclosure.sh --archive"))
        XCTAssertEqual(app.tags["origin"], Made.head)
        XCTAssertEqual(app.message, "sample-tool 0.0.1\n\nReleased on someone's word.\n")
        XCTAssertEqual(app.notes, description)
        XCTAssertTrue(app.asked.contains { $0.hasPrefix("gh release create v0.0.1 --repo example/sample-tool --title sample-tool 0.0.1 --notes-file ") && $0.contains(" --latest ") })
        XCTAssertEqual(app.uploaded.keys.sorted(), [asset, "\(asset).sha256"])
        XCTAssertEqual(app.uploaded[asset].map { Checksum.sha256($0) }, sum)
        XCTAssertTrue(app.said.hasSuffix("==> Tagging v0.0.1\n==> Pushing v0.0.1\n==> Publishing the GitHub release\n==> Released v0.0.1: https://github.com/example/sample-tool/releases/tag/v0.0.1\n"))

        // Once it is whole, it says so and does nothing.
        app.release = (0, "false \(asset) \(asset).sha256\n")
        try released()
        XCTAssertTrue(app.said.hasSuffix("==> sample-tool 0.0.1 is already released from \(Made.head.prefix(12)): https://github.com/example/sample-tool/releases/tag/v0.0.1\n"))
        XCTAssertTrue(app.untouched)
    }

    func testFinishingAnEarlierRun() throws {
        try app.checkedArchive()
        app.tags["here"] = Made.head
        app.pushed = 2
        try released()
        XCTAssertTrue(app.said.contains("==> Finishing an earlier run that left v0.0.1 tagged, not pushed\n"))
        XCTAssertTrue(!app.did("git tag") && app.did("git push") && app.did("gh release create"))
        // A draft that gh left is filled and published, never made again.
        app.pushed = 0
        app.release = (0, "true \(asset)")
        try released()
        XCTAssertTrue(app.said.contains("==> Finishing an earlier run that left v0.0.1 tagged and pushed, with an incomplete GitHub release\n"))
        XCTAssertTrue(!app.did("git push") && !app.did("gh release create"))
        XCTAssertTrue(app.did("gh release upload v0.0.1 --repo example/sample-tool --clobber") && app.did("gh release edit v0.0.1 --repo example/sample-tool --title sample-tool 0.0.1"))
        XCTAssertTrue(app.asked.last?.hasSuffix("--draft=false --latest") ?? false)
        app.tags = [:]
        app.release = (0, "false \(asset)")
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("==> Finishing an earlier run that left an incomplete v0.0.1 GitHub release\n"))
        // What fails on the way out is said, with what is there by then.
        app.release = (1, "release not found")
        app.missing = ["git push"]
        XCTAssertEqual(try app.run(), 1)
        XCTAssertTrue(app.said.contains("git couldn't push v0.0.1, so nothing was published") && !app.did("gh release create"))
        app.missing = ["gh upload"]
        XCTAssertEqual(try app.run(), 1)
        XCTAssertTrue(app.said.contains("gh: no answer") && app.said.contains("gh couldn't publish the release, though v0.0.1 is pushed: release again"))
    }

    // MARK: - Only the very archive it checked

    func testOnlyTheVeryArchiveTheDryRunChecked() throws {
        let packaged = { [unowned self] in app.did("bin/package --sign op") }
        // Another of the same commit in its place, by hand, with a checksum of its own.
        try app.checkedArchive()
        try app.archive(into: "\(app.root)/dist")
        try released("--dry-run")
        XCTAssertTrue(packaged(), app.said)
        // A mark of the commit alone, of another commit, with more in it, or cut short; a checksum file that says more.
        for (path, text) in [("dist/.checked-commit", "\(Made.head)\n"), ("dist/.checked-commit", "\(Made.head) "), ("dist/.checked-commit", "")] {
            try app.checkedArchive()
            try app.put(path, text)
            try released("--dry-run")
            XCTAssertTrue(packaged(), text)
        }
        try app.checkedArchive()
        try app.put("dist/.checked-commit", try app.text("dist/.checked-commit").replacingOccurrences(of: Made.head, with: Made.other))
        try released("--dry-run")
        XCTAssertTrue(packaged())
        for more in [" ", "x\n"] {
            try app.checkedArchive()
            try app.put("dist/\(asset).sha256", try app.text("dist/\(asset).sha256") + more)
            try released("--dry-run")
            XCTAssertTrue(packaged())
        }
        for gone in [asset, "\(asset).sha256"] {
            try app.checkedArchive()
            app.drop("dist/\(gone)")
            try released("--dry-run")
            XCTAssertTrue(packaged())
        }
        // And that very one.
        try app.checkedArchive()
        try released("--dry-run")
        XCTAssertFalse(packaged())
    }

    func testWhatIsPutInDistMeanwhileIsNeverPublished() throws {
        // As it packages, and a dry run's, at each step from there to the upload.
        for reuse in [false, true] {
            for step in ["bash scripts/check-disclosure.sh --archive", "tar", "bash scripts/check-disclosure.sh --release release-description", "git tag", "git push", "gh release create"] {
                app = try MadeRelease(try scratch())
                if reuse { try app.checkedArchive() }
                app.before = [(step, { [unowned self] in try app.put("dist/\(asset)", "another") })]
                try released()
                XCTAssertEqual(try app.text("dist/\(asset)"), "another", step)
                let sent = try XCTUnwrap(app.uploaded[asset])
                XCTAssertNotEqual(sent, Bytes("another".utf8), step)
                XCTAssertEqual(app.uploaded["\(asset).sha256"].map { RawText.decode($0) }, ReleaseWords.sumFile(Checksum.sha256(sent), asset), step)
                // Nor does the mark name what is there now.
                XCTAssertEqual(try app.text("dist/.checked-commit"), ReleaseWords.mark(commit: Made.head, sum: Checksum.sha256(sent)))
            }
        }
        // The run's own copy changed after it was looked at: by a hook that was given its folder's neighbour, say.
        app = try MadeRelease(try scratch())
        app.hooks["rk_verify"] = { [unowned self] _ in
            let folder = try XCTUnwrap(app.asked.first { $0.hasPrefix("bin/package --sign") }).components(separatedBy: " ")[4]
            try Data("another".utf8).write(to: URL(fileURLWithPath: "\(folder)/\(asset)"))
            return (0, "")
        }
        XCTAssertEqual(try app.run(), 1)
        XCTAssertTrue(app.said.contains("bin/release: the archive changed after this release checked it, so nothing was tagged or published.") && app.untouched)
        XCTAssertFalse(app.holds("dist/.checked-commit"))
    }

    func testAnEarlierApprovalIsTakenAwayFirst() throws {
        // A --fresh that fails, however early, leaves no dry run's mark for the next release.
        for (fails, status) in [({ (app: Made) in app.hooks["rk_approve"] = { _ in (1, "") } }, Int32(1)), ({ $0.branch = "elsewhere" }, 1), ({ $0.records = [:]; $0.make["check"] = { 1 } }, 1), ({ $0.packages = 4 }, 4)] {
            app = try MadeRelease(try scratch())
            try app.checkedArchive()
            app.records = [:]
            fails(app)
            XCTAssertEqual(try app.run("--fresh"), status, app.said)
            XCTAssertFalse(app.holds("dist/.checked-commit"))
        }
        // Nor does one that only doesn't reuse it: gone before a check runs.
        app = try MadeRelease(try scratch())
        try app.checkedArchive()
        try app.archive(into: "\(app.root)/dist")
        app.records = [:]
        app.make["check"] = { [unowned self] in app.holds("dist/.checked-commit") ? 0 : 1 }
        XCTAssertEqual(try app.run(), 1)
        XCTAssertTrue(app.said.hasSuffix("bin/release: a check failed; nothing was packaged. Fix it, then release again.\n"))
        // One refused before it comes to the archive leaves it, as it says nothing against it.
        try app.checkedArchive()
        app.signedIn = false
        XCTAssertEqual(try app.run(), 1)
        XCTAssertTrue(app.holds("dist/.checked-commit"))
    }

    func testACheckThatFailedAfterTheDryRun() throws {
        let gone = "==> Not reusing the archive a dry run built: no full check that passed is on record for this same tree any more\n"
        let whole = ["full-check": false, "check": true]
        // Each gate's own record stays where a run failed elsewhere, and clears nothing.
        for records in [["check": true], ["check": false], [:]] {
            app = try MadeRelease(try scratch())
            app.listed = ["check"]
            try app.checkedArchive()
            app.records = records
            app.make["full-check"] = { 2 }
            XCTAssertEqual(try app.run(), 1, app.said)
            XCTAssertTrue(app.said.contains(gone) && app.said.contains("the full check didn't pass, so nothing was packaged or signed") && app.untouched, app.said)
            XCTAssertFalse(app.holds("dist/.checked-commit"))
        }
        // Once it passes, the archive is made anew; and one still on record has the dry run's reused.
        try app.checkedArchive()
        app.make["full-check"] = { [unowned self] in app.records = whole; return 0 }
        try released()
        XCTAssertTrue(app.did("bin/package --sign op") && app.did("git push"))
        app = try MadeRelease(try scratch())
        app.listed = ["check"]
        app.records = whole
        try app.checkedArchive()
        try released()
        XCTAssertTrue(app.said.contains("Reusing the archive") && !app.said.contains(gone) && !app.did("make full-check"))
    }

    /// A gate with no lists, which may leave no record: its failure since is known by its having run.
    func testAGateWithNoListsThatRanAfterTheDryRun() throws {
        let now = Date().timeIntervalSince1970
        // A whole dry run watches the tree, before it leaves its mark, and its own run of the gate is no other.
        (app.watched, app.records) = (false, [:])
        app.make["check"] = { [unowned self] in app.began["check"] = Date().timeIntervalSince1970; return 0 }
        try released("--dry-run")
        XCTAssertTrue(app.watched && !app.markedFirst)
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("Reusing the archive") && !app.did("make check"), app.said)
        // It ran again and failed, leaving nothing.
        app.began["check"] = now + 60
        app.make["check"] = { 1 }
        XCTAssertEqual(try app.run(), 1)
        XCTAssertTrue(app.said.contains("==> Not reusing the archive a dry run built: make check has run since, and no pass of it from then is on record\n"), app.said)
        XCTAssertTrue(app.said.contains("a check failed; nothing was packaged") && app.untouched && !app.holds("dist/.checked-commit"), app.said)
        // A record from before it began again says nothing of how that ended; one from after does.
        for (recorded, reused) in [(Int(now) + 30, false), (Int(now) + 61, true)] {
            app = try MadeRelease(try scratch())
            try app.checkedArchive()
            app.began["check"] = now + 60.5
            app.recordedAt["check"] = recorded
            try released("--dry-run")
            XCTAssertEqual(app.said.contains("Reusing the archive"), reused, app.said)
        }
        // No one watched: a mark of an earlier kit's, or a store that is gone.
        app = try MadeRelease(try scratch())
        try app.checkedArchive()
        app.watched = false
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("make check may have run since, and no pass of it from then is on record") && app.did("bin/package --sign op"), app.said)
        // One a full check holds is the full check's to say.
        app = try MadeRelease(try scratch())
        (app.listed, app.records, app.began) = (["check"], ["full-check": false, "check": true], ["check": now + 60])
        try app.checkedArchive()
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("Reusing the archive"), app.said)
    }

    func testOneStoppedAsItPublishes() throws {
        try app.checkedArchive()
        // As a Ctrl-C has it, all there is to clean up is done while gh runs.
        app.before = [("gh release create", { _ = Ending.shared.settle() })]
        _ = try app.run()
        let left = "bin/release: v0.0.1 isn't finished: its tag may be pushed, and its GitHub release missing or a draft. Release again, which finishes it.\n"
        XCTAssertTrue(app.said.contains("==> Publishing the GitHub release\n\(left)"), app.said)
        // Not where it hasn't begun to, nor once it is done.
        for words in [["--dry-run"], []] {
            app = try MadeRelease(try scratch())
            XCTAssertEqual(try run(app, words), 0, app.said)
            _ = Ending.shared.settle()
            XCTAssertFalse(app.said.contains("isn't finished"), app.said)
        }
    }

    // MARK: - The settings and the options

    func testTheSettings() throws {
        for name in ["RK_TOOL", "RK_REPO", "RK_ASSET", "RK_IDENTITY", "RK_BINARY_ID_PREFIX", "RK_MIN_MACOS"] { try stops("bin/release: the app sets no \(name)\n", status: 2) { $0.values[name] = "" } }
        try stops("bin/release: the app sets no RK_RELEASE_GATES, the make targets every release runs\n", status: 2) { $0.values["RK_RELEASE_GATES"] = nil }
        try stops("bin/release: RK_RELEASE_GATES takes make targets, not 'a/b'\n", status: 2) { $0.values["RK_RELEASE_GATES"] = "check a/b" }
        try stops("bin/release: RK_RELEASE_GATES names check twice\n", status: 2) { $0.values["RK_RELEASE_GATES"] = "check check" }
        try stops("bin/release: the release's checks are make targets now, which bin/release runs side by side.\n    name them in RK_RELEASE_GATES and remove rk_release_checks (README.md, \"A gate's record\")\n", status: 2) { $0.hooks["rk_release_checks"] = { _ in (0, "") } }
        try stops("bin/release: RK_ARCHS takes arm64 and x86_64, not ppc\n", status: 2) { $0.values["RK_ARCHS"] = "arm64 ppc" }
        try stops("bin/release: releasekit.conf: not a setting: fetch=ftp\n", status: 2) { try $0.put("releasekit.conf", "fetch=ftp\n") }
        XCTAssertFalse(app.did("rk_approve"))

        // An assembled installer's names, set once, there.
        try app.put("releasekit.conf", "fetch=curl\n")
        try app.put("install.app.sh", "RK_DISPLAY_NAME='Sample Tool' RK_BINARIES='sample-tool' RK_RELEASE_SHA1=\(Made.pin)\n")
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("==> Releasing Sample Tool 0.0.1\n") && app.said.contains("archive verified: Sample Tool 0.0.1,") && app.said.contains("Sample Tool is self-signed"))
        XCTAssertTrue(app.said.contains("curl -fsSL https://raw.githubusercontent.com/example/sample-tool/HEAD/install.sh | bash\n```\n\nApple Silicon, macOS 14 or later.\n"))
        app.values["RK_DESCRIPTION_NOUN"] = "the app"
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("browser download: the app is self-signed,") && app.said.contains("Releasing Sample Tool 0.0.1"))
        app.values["RK_DISPLAY_NAME"] = "Other Tool"
        XCTAssertEqual(try app.run("--dry-run"), 2)
        XCTAssertTrue(app.said.contains("bin/release: RK_DISPLAY_NAME is 'Other Tool' in the app's settings but 'Sample Tool' in install.app.sh: set it once, in install.app.sh, which bin/release reads it from.\n"))
        app.values["RK_DISPLAY_NAME"] = nil
        // The installer's pin and the release's, one certificate; and one that can't be read is never taken for none.
        let another = String(repeating: "0123456789ABCDEF", count: 3).prefix(40)
        try app.put("install.app.sh", "RK_RELEASE_SHA1=\(another)\n")
        XCTAssertEqual(try app.run("--dry-run"), 1)
        XCTAssertTrue(app.said.contains("bin/release: install.sh pins certificate SHA-1 \(another), but this release is signed and verified against \(Made.pin) (RK_RELEASE_SHA1 in bin/lib/app.sh): point both at one certificate, then run vendor/ReleaseKit/bin/assemble.\n"))
        try app.put("install.app.sh", "[ \"${2:-}\" != RK_CERTIFICATE ] || exit 0\n")
        XCTAssertEqual(try app.run("--dry-run"), 2)
        XCTAssertTrue(app.said.contains("bin/release: install.app.sh couldn't be read whole, so whether it pins a certificate isn't known.") && !app.did("records"))
    }

    func testTheOptions() throws {
        try stops("bin/release: unknown option '--nope'\n", status: 2, ["--dry-run", "--nope"])
        // One of the app's own, alone or with a value, and one that ends the run itself.
        app.hooks["rk_app_option"] = { [unowned self] words in
            switch words[0] {
            case "--approver":
                guard words.count > 1 else { return app.ends(2, "bin/release: --approver needs a value\n") }
                app.values["RK_OPTION_TAKES"] = "2"
                return (0, "")
            case "--loud": return (0, "")
            default: return (1, "")
            }
        }
        app.signedIn = false
        XCTAssertEqual(try app.run("--approver", "--dry-run", "--loud"), 1)
        XCTAssertTrue(app.did("rk_approve false sample-tool 0.0.1") && app.said.contains("gh is not signed in"))
        XCTAssertEqual(try app.run("--approver", "--nope", "--nope"), 2)
        XCTAssertTrue(app.said.contains("unknown option '--nope'"))
        XCTAssertEqual(try app.run("--approver"), 2)
        XCTAssertEqual(app.said, "bin/release: --approver needs a value\n")

        // The help, with the app's own after it and the approval source's last, whatever that ends with.
        app.values["RK_HELP"] = "The app's own help."
        app.hooks["rk_approval_help"] = { _ in (1, "The source's own help.\n") }
        for option in ["--help", "-h"] {
            XCTAssertEqual(try app.run(option), 0)
            XCTAssertEqual(app.said, ReleaseWords.usage + "\nThe app's own help.\n\nThe source's own help.\n")
            XCTAssertFalse(app.did("rk_approve "))
        }
        XCTAssertTrue(ReleaseWords.usage.hasSuffix("1Password, whose approval does not reach a shell without one.\n"))
    }

    // MARK: - Its approval

    func testItsApproval() throws {
        try stops("bin/release: not approved; nothing was tagged or published.\n", ["--dry-run"]) { $0.hooks["rk_approve"] = { _ in (1, "") } }
        XCTAssertTrue(app.did("rk_approve true sample-tool 0.0.1") && !app.did("git") && !app.did("gh"))
        XCTAssertTrue(app.said.hasSuffix("bin/release: not approved; nothing was tagged or published.\n"))
        // One that ends the run with 0 has approved nothing, and one with words of its own keeps its status.
        try stops("not approved; nothing was tagged or published", []) { app in app.hooks["rk_approve"] = { [unowned app] _ in app.ends(0) } }
        try stops("bin/release: the app says no\nbin/release: not approved;", status: 2, []) { app in app.hooks["rk_approve"] = { [unowned app] _ in app.ends(2, "bin/release: the app says no\n") } }

        // Nothing that approves: a person's yes typed at the terminal, never an agent's, and a dry run needs none.
        func alone(_ app: Made) { app.hooks["rk_approve"] = nil; app.signedIn = false }
        try stops("nothing can take that word from an agent", []) { alone($0); $0.values["CLAUDECODE"] = "1"; $0.typed = "yes" }
        XCTAssertFalse(app.said.contains("Type yes") || app.did("git"))
        try stops("there's none here. Run it from a terminal", []) { alone($0) }
        XCTAssertFalse(app.said.contains("Type yes") || app.did("git"))
        try stops("bin/release: not approved, as only yes releases sample-tool; nothing was tagged or published.\n", []) { alone($0); $0.typed = "no" }
        XCTAssertFalse(app.did("git"))
        try stops("gh is not signed in", []) { alone($0); $0.typed = "yes"; $0.values["RK_DISPLAY_NAME"] = "Sample Tool" }
        XCTAssertTrue(app.said.contains("Release Sample Tool 0.0.1? With no approval source, it goes on your word alone."))
        try stops("gh is not signed in") { alone($0); $0.values["CLAUDECODE"] = "1" }
        XCTAssertFalse(app.said.contains("Type yes"))

        // An approval source an app names and that couldn't be loaded approves nothing.
        for state in ["missing", "writable", "old"] {
            try stops("bin/release: no approval source could be loaded, so nothing can approve this release; a dry run needs none.\n", []) { alone($0); $0.values["RK_APPROVAL_SOURCE_STATE"] = state; $0.typed = "yes" }
            XCTAssertFalse(app.did("git"))
            try stops("gh is not signed in") { alone($0); $0.values["RK_APPROVAL_SOURCE_STATE"] = state }
        }
        // Nor one that ended the shell as it was read, whatever is typed then.
        try stops("bin/release: the approval source ended bin/release as it was read, so nothing can approve this release; nothing was tagged or published.\n", status: 3, []) { app in
            alone(app)
            app.typed = "yes"
            app.hooks["rk_approval_source_load"] = { [unowned app] _ in app.ends(3) }
        }
        XCTAssertFalse(app.said.contains("Type yes") || app.did("git"))
    }

    // MARK: - What refuses it before the checks

    func testWhatIsRefusedFirst() throws {
        try stops("bin/release: VERSION holds 'nope', not a version like 1.2.3.\n") { try $0.put("VERSION", "nope\n") }
        try stops("bin/release: src/version.h says 0.0.1 but VERSION says 9.9.9. Bump both.\n") {
            $0.values["RK_VERSION_CHECK"] = "src/version.h"
            try $0.put("src/version.h", "#define VERSION \"0.0.1\"\n")
            try $0.put("VERSION", "9.9.9\n")
        }
        try stops("bin/release: src/none says nothing but VERSION says 0.0.1. Bump both.\n") { $0.values["RK_VERSION_CHECK"] = "src/none" }
        try stops("bin/release: releases are made from main (currently on elsewhere). Merge into main, then release from it.\n") { $0.branch = "elsewhere" }
        try stops("releases are made from trunk (currently on main).") { $0.values["RK_RELEASE_BRANCH"] = "trunk" }
        try stops("bin/release: the working tree has changes. Commit them, then release again.\n") { $0.changes = "?? untracked\n" }
        try stops("bin/release: git couldn't say whether the working tree has changes, so nothing was tagged or published.\n") { $0.missing = ["git status"] }
        try stops("bin/release: git couldn't fetch from origin, so nothing was tagged or published.\n") { $0.missing = ["git fetch"] }
        try stops("bin/release: main is not origin/main. Pull, or push what is unpushed, and release again.\n") { $0.origin = Made.other }
        try stops("bin/release: main is not origin/main.") { $0.missing = ["git rev-parse"] }
        for text in [nil, ""] {
            try stops("bin/release: release-notes/v0.0.1.md is missing. Write the notes with the version bump, and release once they are on main.\n") { app in
                app.drop("release-notes/v0.0.1.md")
                if let text { try app.put("release-notes/v0.0.1.md", text) }
            }
        }
        // Notes git ignores are no change to it, and a file it was told to overlook is none either.
        try stops("bin/release: release-notes/v0.0.1.md isn't committed, and git ignores it. Commit it, and release once it is on main.\n") { $0.files = ["H VERSION"] }
        for (files, named) in [(["S src/a.c"], "src/a.c"), (["h src/a.c", "h src/b c", "H d", "S e", "s f", "h g"], "src/a.c, src/b c, e and 2 more")] {
            try stops("bin/release: git was told to overlook changes in \(named), so nothing would say what was changed there, and nothing was tagged or published. Undo it, then release again:\n    git update-index --no-assume-unchanged FILE,") { $0.files += files }
        }
        for lost in [true, false] { try stops("bin/release: git couldn't list the files of this commit, so nothing was tagged or published.\n") { if lost { $0.missing = ["git ls-files"] } else { $0.files = [] } } }
        try stops("bin/release: gh is not signed in. Run: gh auth login\n") { $0.signedIn = false }
        try stops("bin/release: v0.0.1 already exists at \(Made.other.prefix(12)), not this commit (\(Made.head.prefix(12))). Bump VERSION first.\n") { $0.tags["here"] = Made.other }
        try stops("bin/release: could not look up the v0.0.1 release: gh said nothing\n") { $0.release = (0, "") }
        try stops("bin/release: could not look up the v0.0.1 release: no network\n") { $0.release = (1, "no network\n") }
        try stops("bin/release: the 1Password CLI (op) is not installed.\n") { $0.missing = ["op"] }
        try stops("bin/release: 'make' is not installed.\n") { $0.missing = ["make"] }
        try stops("bin/release: the Makefile has no install-test target, which every release runs on its signed archive before the tag.") { $0.missing = ["install-test"] }
        // What signing needs, with its own status: where the identity is, and the pin.
        try stops("bin/release: SAMPLE_ACCOUNT is not set. Set it in your shell profile", status: 2) { $0.values["SAMPLE_ACCOUNT"] = nil }
        try stops("bin/release: SAMPLE_ITEM must be a 1Password item, op://VAULT/ITEM, with no field:\n", status: 2) { $0.values["SAMPLE_ITEM"] = "Item" }
        try stops("bin/release: no signing identity is pinned: RK_RELEASE_SHA1 in bin/lib/app.sh is empty.\n", status: 2) { $0.values["RK_RELEASE_SHA1"] = "" }
        XCTAssertFalse(app.did("records") || app.did("bin/package --sign"))
    }

    func testTheVersionAFileHolds() {
        for (text, version) in [
            ("name: sample-tool\nversion: \"0.0.1\"\n", "0.0.1"), ("version: '0.0.1'", "0.0.1"), ("version: 0.0.1\n", "0.0.1"), ("version: 0.0.1   # bumped with VERSION  \n", "0.0.1"),
            ("dependencies:\n  helper:\n    version: \"9.9.9\"\n  other:\n    version: 9.9.9\nversion: 0.0.1\n", "0.0.1"), ("dependencies:\n  helper:\n    version: \"0.0.1\"\nversion: 0.0.2\n", "0.0.2"),
            ("let name = \"x\"\nlet version = \"1.2.3\"\nlet other = \"4.5.6\"", "1.2.3"), ("version: next\nother: \"1.2.3\"", nil), ("let version = 1.2.3", nil), ("", nil),
        ] as [(String, String?)] { XCTAssertEqual(ReleaseWords.version(in: text), version, text) }
    }

    func testTheLooksForPrivateDetails() throws {
        let none = "bin/release: there's no scripts/check-disclosure.app.sh, so nothing would look for private details in this repository's files, and every release needs that check. Write it (\"Private details\" in ReleaseKit's own README.md),"
        for run in [["--dry-run"], []] {
            try stops("\(none) run vendor/ReleaseKit/bin/assemble, commit both files, then release again. The least it can hold:\n    rk_disclosure_kinds() { rk_disclosure_homes \"home folder\" '(?i)example' 'name' 'Shared'; }\n", run) { $0.drop("scripts/check-disclosure.app.sh") }
            XCTAssertFalse(app.did("bin/package") || app.did("bash"))
        }
        // An app with its own installer and no half has no bin/assemble to run.
        try stops("\(none) vendor ReleaseKit again, which assembles scripts/check-disclosure.sh from it, commit both files") { $0.drop("scripts/check-disclosure.app.sh"); $0.drop("vendor/ReleaseKit/bin/assemble") }
        try stops("bin/release: scripts/check-disclosure.app.sh was never assembled: there's no scripts/check-disclosure.sh, so nothing would look for private details. To write it, run vendor/ReleaseKit/bin/assemble, commit it, then release again.\n") { $0.drop("scripts/check-disclosure.sh") }
        try stops("bin/release: scripts/check-disclosure.sh isn't what scripts/check-disclosure.app.sh and ReleaseKit assemble to, so nothing says what it looks for.") { $0.disclosure = 1 }
        XCTAssertFalse(app.did("bash scripts/check-disclosure.sh"))
        try stops("FAILED: files looks private.\nbin/release: the check for private details didn't pass, so nothing was tagged or published. Put right what it says above, then release again.\n") { $0.finds = ["files"] }

        for run in [["--dry-run"], []] {
            try stops("bin/release: the check of the tag's message for private details didn't pass, so nothing was tagged or published. Put right what it says above, then release again.\n    The app's words in it: RK_DISPLAY_NAME, and RK_RECORD_LINE, which the approval may set\n", run) { $0.finds = ["tag-message"] }
            XCTAssertFalse(app.did("gh release view") || app.did("bin/package"))
            try stops("bin/release: the check of the release's description for private details didn't pass, so nothing was tagged or published.", run) { $0.finds = ["release-description"] }
            XCTAssertFalse(app.holds("dist/.checked-commit"))
            try stops("bin/release: the check of the archive for private details didn't pass, so nothing was tagged or published.", run) { try $0.checkedArchive(); $0.finds = [self.asset] }
            XCTAssertFalse(app.did("tar") || app.said.contains("archive verified"))
        }
        // The message of a tag an earlier run left: never said to be deleted where origin may have it.
        try stops("v0.0.1 is already made, though not pushed, and keeps the message it has: delete that tag, then release again.\n    git tag -d v0.0.1\n", []) { $0.tags["here"] = Made.head; $0.pushed = 2; $0.finds = ["tag-message"] }
        XCTAssertFalse(app.said.contains("RK_RECORD_LINE"))
        try stops("v0.0.1 is already made, and origin didn't say whether it was pushed. Release again once it answers.\n", []) { $0.tags["here"] = Made.head; $0.pushed = 128; $0.finds = ["tag-message"] }
        XCTAssertFalse(app.said.contains("delete"))
        app.pushed = 0
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("left v0.0.1 tagged and pushed") && !app.said.contains("delete"))
    }

    // MARK: - Its checks

    func testAGateThatWouldNotRunAsItSays() throws {
        for records in [["check": false], [:]] {
            try stops("bin/release: the checks wouldn't run as their Makefile says: make was told to ignore failing commands. Unset MAKEFLAGS, then release again.\n") { $0.records = records; $0.narrowed = "make was told to ignore failing commands. Unset MAKEFLAGS" }
            XCTAssertFalse(app.did("make check") || app.did("bin/package --sign"))
        }
        try stops("bin/release: make couldn't be asked") { $0.narrowFails = true }
        try stops("bin/release: make couldn't say which gates") { $0.listsFail = "make couldn't say which gates" }
        XCTAssertFalse(app.did("records") || app.did("bin/package --sign"))
    }

    func testTheGatesAndTheirRecords() throws {
        app.values["RK_RELEASE_GATES"] = "check spec-check"
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("==> Passed before, on this same tree (commit \(Made.passed.prefix(12))), so not run again: make check\n==> Running every other check side by side: make spec-check\n"), app.said)
        XCTAssertTrue(app.did("make spec-check") && !app.did("make check"))
        app.records = [:]
        try released("--dry-run", "--fresh")
        XCTAssertTrue(app.said.contains("==> Running every check side by side: make check, make spec-check\n"))

        // --fresh trusts no record from before it began, and has the package trust none either.
        let began = Int(Date().timeIntervalSince1970)
        app.records = ["check": false, "spec-check": false]
        try released("--dry-run", "--fresh")
        XCTAssertTrue(app.did("make check") && app.did("make spec-check") && !app.said.contains("so not run again"))
        let since = try XCTUnwrap(app.asked.first { $0.hasPrefix("bin/package --sign") }?.components(separatedBy: " ").dropLast().last.flatMap(Int.init))
        XCTAssertTrue(since >= began && since <= Int(Date().timeIntervalSince1970))

        try stops("bin/release: a check failed; nothing was packaged. Fix it, then release again.\n") { $0.records = [:]; $0.make["check"] = { 2 } }
        XCTAssertFalse(app.did("bin/package --sign") || app.holds("dist/\(asset)"))
        try stops("bin/release: the checks modified the working tree:\n?? untracked\n") { app in app.records = [:]; app.make["check"] = { [unowned app] in app.changes = "?? untracked\n"; return 0 } }
        try stops("bin/release: shellcheck is missing, and the app's checks need it. Run: brew install shellcheck\n") { $0.records = [:]; $0.missing = ["shellcheck"] }
        XCTAssertFalse(app.did("make check"))
        // No gate that needs it, no shellcheck.
        app.values["RK_RELEASE_GATES"] = "spec-check"
        try released("--dry-run")
    }

    func testTheFullCheckItAsksFor() throws {
        func lists(_ app: Made) { app.listed = ["check", "server-check"]; app.values["RK_RELEASE_GATES"] = "check spec-check full-check"; app.records = [:] }
        let whole = ["full-check": false, "check": true, "server-check": true], running = "==> Running make full-check, before anything is signed: no full check is recorded on this same tree, for make"
        lists(app)
        app.make["full-check"] = { [unowned self] in app.records = whole; return 0 }
        app.makeSays = "full check: PASSED\n"
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("\(running) check, make server-check. This takes minutes.\nfull check: PASSED\n==> Running every other check side by side: make spec-check\n"), app.said)
        XCTAssertFalse(app.said.contains("so not run again") || app.did("make check"))
        let order = ["rk_approve", "make full-check", "make spec-check", "bin/package --sign"].map { words in app.asked.firstIndex { $0.hasPrefix(words) } ?? -1 }
        XCTAssertTrue(order == order.sorted() && order[0] >= 0)
        // On record, it isn't run again, nor is any gate it holds.
        app.drop("dist")
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("so not run again: make check, make server-check\n") && !app.did("make full-check"))
        // --fresh runs it all the same, and says so.
        try released("--dry-run", "--fresh")
        XCTAssertTrue(app.said.contains("before anything is signed: --fresh trusts no record from before, for make check, make server-check."))
        // Nor does the full check then, which is told since when, and none of a shell's options to make.
        let full = try XCTUnwrap(app.started.first { $0.hasSuffix(" full-check") }), since = try XCTUnwrap(full.components(separatedBy: "RK_FULL_CHECK_SINCE=").last?.prefix { $0 != " " })
        XCTAssertTrue(full.contains(" env -u MAKEFLAGS -u MFLAGS RK_FULL_CHECK_SINCE=") && Int(since) ?? 0 >= Int(Date().timeIntervalSince1970) - 60, full)

        // Each gate's record, without the whole run's or by the gate alone, clears nothing.
        for (records, missing) in [(["check": true, "server-check": true], "check, make server-check"), (["full-check": false, "check": true, "server-check": false], "server-check")] {
            lists(app)
            app.drop("dist")
            app.records = records
            try released("--dry-run")
            XCTAssertTrue(app.said.contains("\(running) \(missing). This takes minutes."), app.said)
        }
        // An app whose gates have no lists asks for none, but may name it as a gate of its own.
        app.listed = []
        app.drop("dist")
        app.records = [:]
        app.make["full-check"] = nil
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("==> Running every check side by side: make check, make spec-check, make full-check\n"))

        let ended = "bin/release: the full check didn't pass, so nothing was packaged or signed. Fix it, then release again. Its own last words:\n"
        try stops("\(ended)full check: failed test lint\nfull check: FAILED\n") { lists($0); $0.make["full-check"] = { 2 }; $0.makeSays = "noise\nfull check: failed test lint\nfull check: FAILED\nmake: *** [full-check] Error 1\n" }
        XCTAssertFalse(app.did("bin/package --sign") || app.did("make spec-check"))
        try stops("bin/release: the full check modified the working tree, or something did while it ran:\n M src/a.c\n") { app in lists(app); app.make["full-check"] = { [unowned app] in app.changes = " M src/a.c\n"; return 0 } }
        try stops("bin/release: make full-check passed, but no full check is recorded on this same tree for make check, make server-check, so nothing was packaged or signed. If the checkout moved to another commit while it ran, release again.\n") { lists($0) }
        // One that ends well on another commit, with all of that one's records.
        try stops("the checkout is on commit \(Made.other.prefix(12)) now, not \(Made.head.prefix(12)),", []) { app in
            lists(app)
            app.make["full-check"] = { [unowned app] in (app.records, app.commit) = (whole, Made.other); return 0 }
        }
        XCTAssertFalse(app.did("bin/package --sign"))
        try stops("shellcheck is missing") { lists($0); $0.missing = ["shellcheck"] }
        XCTAssertFalse(app.did("make full-check"))
    }

    func testTheLastWordsOfAFullCheck() {
        for (said, last) in [
            ("noise\nfull check: one\nmore\nfull check: FAILED\n", ["full check: one", "full check: FAILED"]),
            // The guard it runs inside fails it after it has said PASSED, and that comes last, never PASSED.
            ("full check: PASSED\nThe list changed.\nmake: *** [full-check] Error 1\nPut it right by hand.\n", ["full check: PASSED", "The list changed.", "Put it right by hand."]),
            ("its noise\nit broke\nmake: *** [full-check] Error 1\n", ["its noise", "it broke", "make: *** [full-check] Error 1"]),
            ("1\n2\n3\n4\n5\n6\nmake[1]: *** Error 2\n", ["3", "4", "5", "6", "make[1]: *** Error 2"]), ("", []),
        ] { XCTAssertEqual(ReleaseWords.lastWords(said), last, said) }
    }

    // MARK: - A checkout that moves

    func testACheckoutThatMoves() throws {
        let moved = "bin/release: the checkout is on commit \(Made.other.prefix(12)) now, not \(Made.head.prefix(12)), the one this release checked and was approved for, so "
        try stops("\(moved)nothing was packaged or signed. Release again with nothing else moving it.\n", []) { app in app.records = [:]; app.make["check"] = { [unowned app] in app.commit = Made.other; return 0 } }
        XCTAssertFalse(app.did("bin/package --sign"))
        try stops("bin/release: git couldn't say which commit the checkout is on, so nothing was packaged or signed.\n", []) { app in app.records = [:]; app.make["check"] = { [unowned app] in app.missing = ["git rev-parse"]; return 0 } }
        // Once it is signed: nothing is tagged, and the archive isn't marked.
        for reuse in [false, true] {
            try stops("\(moved)nothing was tagged or published.", []) { app in
                if reuse { try app.checkedArchive() }
                app.hooks["rk_verify"] = { [unowned app] _ in app.commit = Made.other; return (0, "") }
            }
            try stops("bin/release: the checkout changed while this release was made, so nothing was tagged or published:\n M releasekit.conf\n  Put it back, or commit it, then release again.", []) { app in
                if reuse { try app.checkedArchive() }
                app.hooks["rk_description_preamble"] = { [unowned app] _ in app.changes = " M releasekit.conf\n"; return (0, "") }
            }
            XCTAssertEqual(app.holds("dist/.checked-commit"), reuse)
        }
        // As git makes the tag, it is the released commit's all the same.
        app = try MadeRelease(try scratch())
        app.before = [("git tag", { [unowned self] in app.commit = Made.other })]
        try released()
        XCTAssertEqual(app.tags["origin"], Made.head)
        // The notes are read once, as it begins.
        app = try MadeRelease(try scratch())
        app.hooks["rk_verify"] = { [unowned self] _ in try app.put("release-notes/v0.0.1.md", "Never looked at.\n"); return (0, "") }
        try released()
        XCTAssertTrue(app.notes.contains("- The first release.") && !app.notes.contains("Never looked at."))
    }

    // MARK: - The archive itself

    func testTheArchiveIsHeldToItsManifest() throws {
        /// Each refuses a release's own package and a reused one alike, before the app's own look at it.
        func refused(_ words: String, line: UInt = #line, more: (Made) throws -> Void = { _ in }, _ change: @escaping (String) throws -> Void) throws {
            for reuse in [false, true] {
                try stops(words, [], line: line) { app in
                    app.hooks["rk_verify"] = { _ in XCTFail("asked"); return (0, "") }
                    try more(app)
                    if reuse { try app.checkedArchive(change) } else { app.build = change }
                }
                XCTAssertEqual(app.said.contains("Reusing the archive"), reuse, line: line)
            }
        }
        func edit(_ old: String, _ new: String) -> (String) throws -> Void { { try Made.edit($0, old, new) } }
        func put(_ name: String, _ bytes: Bytes) -> (String) throws -> Void { { try Data(bytes).write(to: URL(fileURLWithPath: "\($0)/\(name)")) } }
        let head = String(Made.head.prefix(12))
        try refused("bin/release: the archive holds no sample-tool/manifest.json\n") { try FileManager.default.removeItem(atPath: "\($0)/manifest.json") }
        try refused("bin/release: manifest is not version 0.0.1\n", edit("\"version\": \"0.0.1\",\n  \"commit\"", "\"version\": \"0.0.2\",\n  \"commit\""))
        try refused("bin/release: the archive was built from a dirty tree\n", edit("\"dirty\": false", "\"dirty\": true"))
        try refused("bin/release: the archive was not built from \(head); run with --fresh\n", edit("\"commit\": \"\(head)\"", "\"commit\": \"0123456789ab\""))
        try refused("bin/release: the archive holds no bin/sample-tool\n") { try FileManager.default.removeItem(atPath: "\($0)/bin/sample-tool") }
        for (says, shown) in [("sample-tool 9.9.9", "sample-tool 9.9.9"), ("0.0.1", "0.0.1")] {
            try refused("bin/release: sample-tool reports '\(shown)', not 'sample-tool 0.0.1'\n", put("bin/sample-tool.says", Bytes(says.utf8)))
        }
        try refused("bin/release: bin/sample-tool's checksum is not the manifest's\n", put("bin/sample-tool", MadeProgram.slice(minMacOS: "13.0")))
        try refused("bin/release: the manifest records one binary, but the archive's bin/ holds 2\n", put("bin/sample-extra", MadeProgram.slice()))
        try refused("bin/release: the manifest records bin/sample-copy, which the archive doesn't hold\n", edit("\"binary_sha256\": \"", "\"binaries_sha256\": \"sample-copy:00 sample-tool:"))
        try refused("bin/release: the manifest says the archive runs on 'x86_64', but RK_ARCHS says 'arm64'\n", edit("\"archs\": \"arm64\"", "\"archs\": \"x86_64\""))
        try refused("bin/release: the manifest says the archive needs macOS '15', but RK_MIN_MACOS says 14\n", edit("\"min_macos\": \"14\"", "\"min_macos\": \"15\""))
        try refused("bin/release: the manifest records the certificate '00', but this release is pinned to \(Made.pin)\n", edit(Made.pin, "00"))
        try refused("bin/release: the manifest says sample-tool is 9.9.9, but VERSION says 0.0.1\n", edit("{\"sample-tool\": \"0.0.1\"}", "{\"sample-tool\": \"9.9.9\"}"))
        try refused("bin/release: the manifest gives bin/sample-nothing a version, but the archive holds no bin/sample-nothing\n", edit("{\"sample-tool\"", "{\"sample-nothing\": \"1.0.0\", \"sample-tool\""))
        try refused("bin/release: the manifest's binary_versions isn't one \"NAME\": \"X.Y.Z\" a binary\n", edit("{\"sample-tool\": \"0.0.1\"}", "{\"sample-tool\": 1}"))
        try refused("bin/release: the manifest holds no binary_versions\n", edit("binary_versions", "versions"))
        try refused("bin/release: the manifest's update names no command; nothing was tagged or published.\n", edit("\"dirty\": false,", "\"dirty\": false,\n  \"update\": {\"command\": 7},"))

        try refused("bin/release: Sample Viewer.app's checksum is not the manifest's\n", put("Sample Viewer.app/Contents/changed", Bytes("x".utf8)))
        try refused("bin/release: the manifest records Sample Other.app, which the archive doesn't hold\n", edit("\"name\": \"Sample Viewer.app\"", "\"name\": \"Sample Other.app\""))
        try refused("bin/release: Sample Viewer.app is not version 0.0.1\n", edit("viewer\", \"version\": \"0.0.1\"", "viewer\", \"version\": \"0.0.2\""))
        try refused("bin/release: Sample Viewer.app's CFBundleIdentifier is not the manifest's com.example.sample-tool.other\n", edit("sample-tool.viewer", "sample-tool.other"))
        try refused("bin/release: Sample Viewer.app's identifier, com.another, is not com.example.sample-tool or under it\n") { tree in
            let viewer = Artifact("\(tree)/Sample Viewer.app"), was = try viewer.checksum(), plist = "\(viewer.path)/Contents/Info.plist"
            try Data(RawText.decode(try Files.read(plist)).replacingOccurrences(of: "com.example.sample-tool.viewer", with: "com.another").utf8).write(to: URL(fileURLWithPath: plist))
            try Made.edit(tree, was, try viewer.checksum())
            try Made.edit(tree, "com.example.sample-tool.viewer", "com.another")
        }
        try refused("bin/release: Sample Other.app is in the archive, but not in its manifest\n") { try FileManager.default.createDirectory(atPath: "\($0)/Sample Other.app", withIntermediateDirectories: false) }
        try refused("bin/release: the archive holds no lib/version.h, which RK_STAGED_PATHS stages\n", more: { $0.values["RK_STAGED_PATHS"] = "src/version.h=lib/version.h" }) { _ in }

        // Its other files, held to the list of them.
        for name in ["files.sha256", "files.sha256.signature"] {
            try refused("bin/release: the archive holds no files.sha256, the signed list of its files\n") { try FileManager.default.removeItem(atPath: "\($0)/\(name)") }
        }
        let unlike = "bin/release: the archive's files aren't those its files.sha256 lists\n"
        try refused(unlike, put("VERSION", Bytes("0.0.2\n".utf8)))
        try refused(unlike, put("notes.txt", Bytes("notes\n".utf8)))
        try refused(unlike) { try FileManager.default.removeItem(atPath: "\($0)/VERSION") }
        // The manifest among them, whose every field is as the release's settings have it here.
        try refused(unlike) { try Made.edit($0, "\"dirty\": false,", "\"dirty\": false,\n  \"update\": {\"command\": \"sample-tool update\"},", listed: false) }
        try refused(unlike) { tree in
            let list = RawText.decode(try Files.read("\(tree)/files.sha256")).components(separatedBy: "\n")
            XCTAssertEqual(list.filter { $0.hasSuffix("  ./manifest.json") }.count, 1)
            try Data(list.filter { !$0.hasSuffix("  ./manifest.json") }.joined(separator: "\n").utf8).write(to: URL(fileURLWithPath: "\(tree)/files.sha256"))
        }

        // Its programs' rules and its signature, as ArtifactTests holds each: asked of all it holds, here.
        try refused("bin/release: sample-tool has no x86_64 slice, though RK_ARCHS says it runs on x86_64 (it holds: arm64)\n", more: { $0.values["RK_ARCHS"] = "arm64 x86_64" }) { _ in }
        for (path, words) in [("sample-tool", "sample-tool"), ("Sample Viewer.app", "Sample Viewer.app"), ("files.sha256", "files.sha256")] {
            try refused("bin/release: \(words) does not verify\n", more: { $0.signature = { ($0 as NSString).lastPathComponent == path ? "broken" : nil } }) { _ in }
            try refused("bin/release: \(words) is signed by certificate \(Checksum.sha1(Bytes("another".utf8))), not the pinned \(Made.pin)\n", more: { $0.signature = { ($0 as NSString).lastPathComponent == path ? "another" : nil } }) { _ in }
        }
    }

    func testAnArchiveWithACopyAndWhatAnInstallerInstalls() throws {
        func copied(_ tree: String) throws {
            let sum = try Checksum.sha256(file: "\(tree)/bin/sample-tool")
            try FileManager.default.copyItem(atPath: "\(tree)/bin/sample-tool", toPath: "\(tree)/bin/sample-copy")
            try Made.edit(tree, "\"binary_sha256\": \"\(sum)\"", "\"binaries_sha256\": \"sample-copy:\(sum) sample-tool:\(sum)\"")
            try Made.edit(tree, "{\"sample-tool\"", "{\"sample-copy\": \"0.0.1\", \"sample-tool\"")
        }
        func copying(_ app: Made, _ change: @escaping (String) throws -> Void = { _ in }) {
            app.values["RK_BINARY_COPIES"] = "sample-copy=sample-tool"
            app.build = { try copied($0); try change($0) }
        }
        copying(app)
        try released("--dry-run")
        try stops("bin/release: bin/sample-copy reports 0.0.1, but the manifest says 0.0.2\n") { copying($0) { try Made.edit($0, "\"sample-copy\": \"0.0.1\"", "\"sample-copy\": \"0.0.2\"") } }
        try stops("bin/release: bin/sample-copy is not a copy of bin/sample-tool\n") {
            copying($0) { tree in
                let was = try Checksum.sha256(file: "\(tree)/bin/sample-copy")
                try Data(MadeProgram.slice(minMacOS: "13.0")).write(to: URL(fileURLWithPath: "\(tree)/bin/sample-copy"))
                try Made.edit(tree, "sample-copy:\(was)", "sample-copy:\(try Checksum.sha256(file: "\(tree)/bin/sample-copy"))")
            }
        }
        try stops("bin/release: bin/sample-extra is in the archive, but not in its manifest\n") { copying($0) { try FileManager.default.copyItem(atPath: "\($0)/bin/sample-tool", toPath: "\($0)/bin/sample-extra") } }
        try stops("bin/release: the build made bin/sample-copy, which install.app.sh names in neither RK_BINARIES nor RK_HELPERS, so no install would put it in place.\n") {
            copying($0)
            try $0.put("releasekit.conf", "")
            try $0.put("install.app.sh", "RK_RELEASE_SHA1=\(Made.pin)\n")
        }
    }

    func testAnArchiveForBothArchitectures() throws {
        app.values["RK_ARCHS"] = "arm64 x86_64"
        app.build = { tree in
            let program = "\(tree)/bin/sample-tool", viewer = Artifact("\(tree)/Sample Viewer.app"), sums = (try Checksum.sha256(file: program), try viewer.checksum())
            for path in [program, "\(viewer.path)/Contents/MacOS/Sample Viewer"] { try Data(MadeProgram.universal([MadeProgram.slice("x86_64"), MadeProgram.slice()])).write(to: URL(fileURLWithPath: path)) }
            try Made.edit(tree, sums.0, try Checksum.sha256(file: program))
            try Made.edit(tree, sums.1, try viewer.checksum())
            try Made.edit(tree, "\"archs\": \"arm64\"", "\"archs\": \"arm64 x86_64\"")
        }
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("archive verified") && app.said.contains("access to example/sample-tool. Apple Silicon or Intel, macOS 14 or later.\n"), app.said)
    }

    func testItsOwnLookAndItsDescription() throws {
        try stops("==> Running the app's own verification\nthe viewer says 0.0.0\nbin/release: the app's own checks of the archive stopped the release; nothing was tagged or published.\n") { $0.hooks["rk_verify"] = { _ in (3, "the viewer says 0.0.0\n") } }
        XCTAssertFalse(app.holds("dist/.checked-commit"))
        XCTAssertLessThan(try XCTUnwrap(app.line("archive verified")), try XCTUnwrap(app.line("the viewer says")))
        try stops("bin/release: the app's part of the release description failed; nothing was tagged or published.\n") { $0.hooks["rk_description_preamble"] = { _ in (4, "half") } }
        XCTAssertFalse(app.said.contains("rk_description_preamble"))
        // With no part of the app's own, and how to update as the archive tells its helper.
        app.hooks["rk_description_preamble"] = nil
        app.build = { try Made.edit($0, "\"dirty\": false,", "\"dirty\": false,\n  \"update\": {\"command\": \"sample-tool --update\"},") }
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("browser download of it.\n\nLater updates: `sample-tool --update`.\n\n## What's new\n\n- The first release.\n"), app.said)
        app.hooks["rk_description_preamble"] = { _ in (0, "Its own words.\n") }
        app.drop("dist")
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("of it.\n\nIts own words.\n\nLater updates: "))
        // An app with no look of its own has none spoken of, and one that still says how to update says it twice.
        XCTAssertFalse(app.said.contains("Running the app's own verification"))
        app.hooks["rk_description_preamble"] = { _ in (0, "Later updates: `sample-tool --update`.\n") }
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("of it.\n\nLater updates: `sample-tool --update`.\n\nLater updates: `sample-tool --update`.\n\n## What's new\n"))
        let both = ReleaseWords.Description(repository: "a/b", noun: "It", archs: "Apple Silicon or Intel", minMacOS: "14", usesCurl: true, notes: "x\n").text
        XCTAssertTrue(both.contains("\nApple Silicon or Intel, macOS 14 or later.\n") && !both.contains("gh") && both.hasSuffix("of it.\n\n## What's new\n\nx\n"))
    }

    func testWhatPackagingAndSigningEndWith() throws {
        // The key source's own status, and signing's words the last.
        for status: Int32 in [1, 3, 4, 5, 6] {
            try stops("bin/package: signing failed\n", status: status) { $0.packages = status }
            XCTAssertTrue(app.said.hasSuffix("bin/package: signing failed\n"))
        }
        try stops("bin/release: checksum does not match\n") { app in app.before = [("du", { [unowned app] in
            let folder = app.asked.first { $0.hasPrefix("bin/package --sign") }!.components(separatedBy: " ")[4]
            try Data("odd".utf8).write(to: URL(fileURLWithPath: "\(folder)/\(Made.asset).sha256"))
        })] }
        // What an earlier run left in dist/ is gone by then.
        try stops("signing failed", status: 4) { try $0.put("dist/old", "x"); $0.packages = 4 }
        XCTAssertFalse(app.holds("dist/old"))
    }

    func testTheInstallTestOfTheVeryArchive() throws {
        app.environment["RK_SANDBOX"] = nil
        app.hooks["rk_verify"] = { _ in (0, "") }
        try released("--dry-run")
        XCTAssertTrue(app.said.contains("==> Installing the archive in a throwaway home: make install-test\n    install-test passed in 0 s\n"))
        func at(_ words: String) -> Int { app.asked.lastIndex { $0.hasPrefix(words) } ?? -1 }
        XCTAssertTrue(at("rk_verify") < at("make install-test") && at("make install-test") < at("bash scripts/check-disclosure.sh --release release-description"))
        // The skip counts only under the tests' own marker, and a reused archive is installed again.
        try released()
        XCTAssertTrue(app.said.contains("Reusing the archive") && app.said.contains("install-test passed in"))
        // The very one it publishes, by a make no option of a shell's can have run nothing, or pass what failed.
        let tested = try XCTUnwrap(app.started.first { $0.hasSuffix(" install-test") && !$0.contains(" -n ") })
        let sent = try XCTUnwrap(app.asked.first { $0.hasPrefix("gh release create") }).components(separatedBy: " ").first { $0.hasSuffix(".tar.gz") }
        XCTAssertEqual(tested, "env -u MAKEFLAGS -u MFLAGS RK_INSTALL_TEST_ARCHIVE=\(try XCTUnwrap(sent)) make --no-print-directory install-test")
        XCTAssertTrue(app.started.contains("env -u MAKEFLAGS -u MFLAGS make --no-print-directory -n install-test"))
        try stops("bin/release: the app's installer test failed on the signed archive; nothing was tagged or published. Fix it, then release again.\n", []) {
            $0.environment["RK_SANDBOX"] = nil
            $0.make["install-test"] = { 2 }
            $0.makeSays = "FAIL  it isn't there\n"
        }
        XCTAssertTrue(app.said.contains("\n--- make install-test failed on the signed archive; its log, ") && app.said.contains("install-test.log:\nFAIL  it isn't there\n"))
        XCTAssertFalse(app.holds("dist/.checked-commit"))
        app.environment["RK_SANDBOX"] = "1"
        try released()
        XCTAssertFalse(app.did("make install-test"))
    }
}
