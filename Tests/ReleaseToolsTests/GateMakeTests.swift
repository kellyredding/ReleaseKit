import XCTest
@testable import ReleaseTools

/// A small app with the shared make file, its kit links to this one's: each kind of thing make passes on to a
/// gate's record, by one real make each. Every other spelling is GateTests'.
final class GateMakeTests: KitTestCase {
    private var app: Repo!, tree: GateTree!
    private var store: GateStore { GateStore(home: app.environment["HOME"]) }
    private var files: [String] { store.records(tree).map(\.file) }

    /// The app at ROOT/app, with the kit vendored, and LINES under the include.
    static func gateApp(_ folder: String, _ lines: String, more: (Repo) throws -> Void = { _ in }) throws -> Repo {
        let app = try Repo("\(folder)/app", home: "\(folder)/home"), kit = "\(app.root)/vendor/ReleaseKit", manager = FileManager.default
        try manager.createDirectory(atPath: kit, withIntermediateDirectories: true)
        for name in ["bin", "scripts"] {
            try manager.createDirectory(atPath: "\(kit)/\(name)", withIntermediateDirectories: true)
            for file in try manager.contentsOfDirectory(atPath: "\(root)/\(name)") { symlink("\(root)/\(name)/\(file)", "\(kit)/\(name)/\(file)") }
        }
        for name in ["Package.swift", "Sources", "releasekit.mk"] { symlink("\(root)/\(name)", "\(kit)/\(name)") }
        try app.put("vendor/ReleaseKit/VERSION", "v0.0.0", "1234567")
        try app.put("bin/package", "#!/bin/dash", "[ \"$1\" = --toolchain ] && echo 'a stand-in toolchain'")
        chmod("\(app.root)/bin/package", 0o755)
        // dash, or make starts /bin/sh, its own, for a line, which can take seconds.
        try app.put("Makefile", "SHELL := /bin/dash", "include vendor/ReleaseKit/releasekit.mk", lines)
        try more(app)
        try app.git("init", "-q")
        try app.git("add", "-A")
        try app.git("commit", "-qm", "chore: start")
        return app
    }

    private static let lines = """
    .PHONY: gate syntax failing prerequisite-failing broken writing nested inner outer plus listed listed-outer skippable itself historic flaky
    gate: syntax
    \t@$(RK_GATE_PASSED) syntax
    syntax:
    \t@:
    RK_GATE_BY_COMMIT = historic
    historic:
    \t@$(RK_GATE_PASSED)
    RK_GATE_VARIABLES = RKT_LISTED RKT_DEFAULTED RKT_OVERRIDDEN RKT_ASSIGNED RKT_EXPORTED
    RKT_DEFAULTED ?= all
    override RKT_OVERRIDDEN = all
    RKT_ASSIGNED = all
    export RKT_EXPORTED ?= all
    listed:
    \t@echo "listed saw: [$(RKT_LISTED)] $(RKT_DEFAULTED) $(RKT_OVERRIDDEN) $(RKT_ASSIGNED) $$RKT_EXPORTED"
    \t@$(RK_GATE_PASSED)
    listed-outer:
    \t@$(MAKE) --no-print-directory listed
    prerequisite-failing: broken
    \t@$(RK_GATE_PASSED)
    failing:
    \t@false
    \t@$(RK_GATE_PASSED)
    broken:
    \t@false
    writing:
    \t@: >written-by-the-gate
    \t@$(RK_GATE_PASSED)
    nested:
    \t@$(MAKE) --no-print-directory inner
    \t@$(RK_GATE_PASSED) inner
    inner:
    \t@echo "inner start: $$RK_GATE_START"
    outer:
    \t@$(MAKE) --no-print-directory nested
    plus:
    \t+@$(RK_GATE_PASSED)
    skippable:
    \t@$(RK_GATE_HAS) syntax || echo "skippable ran its work"
    itself:
    \t@$(RK_GATE_HAS) itself || { echo "itself ran"; $(RK_GATE_PASSED); }
    flaky: syntax
    \t@[ -z "$$RKT_FAILS" ]
    \t@$(RK_GATE_PASSED)
    .PHONY: asking asked
    asking: asked
    \t@[ -z "$$RKT_FAILS" ]
    \t@$(RK_GATE_PASSED) asked
    asked:
    \t@$(RK_GATE_HAS) asked || echo "asked ran"
    """

    override func setUpWithError() throws {
        try super.setUpWithError()
        app = try startingRepo { repo in
            let made = try Self.gateApp((repo.root as NSString).deletingLastPathComponent + "/made", Self.lines)
            try FileManager.default.removeItem(atPath: repo.root)
            try FileManager.default.moveItem(atPath: made.root, toPath: repo.root)
        }
        folder = (app.root as NSString).deletingLastPathComponent
        try write("\(folder)/tools/shellcheck", "#!/bin/dash")
        chmod("\(folder)/tools/shellcheck", 0o755)
        app.environment.merge(["RK_SANDBOX": "1", "RK_PROGRAM_STORE": try store(root: "\(app.root)/vendor/ReleaseKit"), "PATH": "\(folder)/tools:\(Repo.path)"]) { $1 }
        tree = try XCTUnwrap(GateTree.clean(app.world().git(app.root, [:])))
    }

    private func make(_ words: String..., with more: [String: String] = [:]) throws -> Outcome {
        let answer = try XCTUnwrap(Programs.run("/usr/bin/make", words, environment: app.environment.merging(more) { $1 }, in: app.root))
        return Outcome(status: answer.status, out: RawText.decode(answer.out), err: RawText.decode(answer.said))
    }

    func testAGateThatPasses() throws {
        XCTAssertEqual(try make("skippable").out, "skippable ran its work\n")
        let passed = try make("gate", "historic")
        XCTAssertEqual(passed.out, ["gate", "historic"].map { "\($0) passed on \(tree.commit.prefix(12)): recorded, so a package of it won't run it again\n" }.joined(), passed.err)
        let records = store.records(tree).map(\.record)
        XCTAssertEqual(records.map { [$0.gate, $0.at.words, $0.by.rawValue, $0.kit, $0.covers.joined(), $0.toolchain] },
                       [["gate", tree.words, "tree", "v0.0.0 1234567", "syntax", "a stand-in toolchain"], ["historic", tree.words, "commit", "v0.0.0 1234567", "", "a stand-in toolchain"]])
        XCTAssertEqual(try make("skippable"), Outcome(status: 0))
        // An amend that changes no file keeps the tree's, and not the commit's.
        let amended = GateTree(commit: try app.git("commit-tree", "-m", "fix: again", "\(tree.commit)^{tree}"), tree: tree.tree)
        let now = GateNow(at: amended, kit: "v0.0.0 1234567", toolchain: "a stand-in toolchain")
        XCTAssertEqual([store.trusted("gate", now), store.trusted("historic", now)], [tree.commit, nil])
        XCTAssertEqual(try app.git("status", "--porcelain"), "")
    }

    /// An earlier pass never stays on record after a failure, and a check that isn't run keeps its own.
    func testAGateThatRunsAgain() throws {
        for gate in ["flaky", "itself", "gate"] { XCTAssertEqual(try make(gate).status, 0) }
        XCTAssertEqual(files, ["flaky", "gate", "itself"])
        XCTAssertEqual(try make("itself"), Outcome(status: 0))
        XCTAssertEqual(try make("-n", "flaky", with: ["RKT_FAILS": "1"]).status, 0)
        XCTAssertEqual(files, ["flaky", "gate", "itself"])
        XCTAssertEqual(try make("flaky", with: ["RKT_FAILS": "1"]).status, 2)
        XCTAssertEqual(files, ["gate", "itself"])
        XCTAssertEqual(try make("flaky").status, 0)
        XCTAssertEqual(files, ["flaky", "gate", "itself"])
        // A part of it that asks of a target it covers, or of it, is no answer for the whole: it may yet fail.
        XCTAssertEqual(try make("asking").status, 0)
        XCTAssertTrue(files.contains("asking"))
        let failed = try make("asking", with: ["RKT_FAILS": "1"])
        XCTAssertEqual(failed.status, 2)
        XCTAssertTrue(failed.out.hasPrefix("asked ran\n"), failed.out)
        XCTAssertEqual(files, ["flaky", "gate", "itself"])
        XCTAssertEqual(try make("asked"), Outcome(status: 0, out: "asked ran\n"), "nor does a later run have it back")
    }

    func testAGateThatDidntPassAsWritten() throws {
        try app.put("untracked", "x")
        XCTAssertEqual(try make("gate"), Outcome(status: 0))
        unlink("\(app.root)/untracked")
        XCTAssertEqual(try make("writing"), Outcome(status: 0, err: "writing passed, but the tree changed while it ran, so it wasn't recorded for the tree it started on (commit \(tree.commit.prefix(12)))\n"))
        unlink("\(app.root)/written-by-the-gate")
        let failed = try make("-k", "failing", "prerequisite-failing")
        XCTAssertEqual(failed.status, 2)
        XCTAssertFalse((failed.out + failed.err).contains("recorded"))
        XCTAssertEqual(files, [])
        // An edit git was told to overlook, which is no part of the commit.
        try app.git("update-index", "--assume-unchanged", "bin/package")
        try app.put("bin/package", "#!/bin/dash", "[ \"$1\" = --toolchain ] && echo 'a stand-in toolchain' # edited")
        XCTAssertEqual(try app.git("status", "--porcelain"), "")
        XCTAssertEqual(try make("gate"), Outcome(status: 0))
        XCTAssertEqual(files, [])
    }

    /// A release that holds an archive to what ran has each gate noted as its make begins, recorded or not.
    func testAGateThatLeavesNoRecordIsNotedWhereAReleaseWatches() throws {
        XCTAssertEqual(try make("broken").status, 2)
        XCTAssertEqual(store.began("broken", tree), .infinity)
        try store.watch(tree)
        XCTAssertNil(store.began("broken", tree))
        XCTAssertEqual(try make("-n", "broken").status, 0)
        XCTAssertNil(store.began("broken", tree))
        XCTAssertEqual(try make("broken").status, 2)
        XCTAssertLessThan(try XCTUnwrap(store.began("broken", tree)), Date().timeIntervalSince1970 + 1)
        XCTAssertEqual(files, [])
    }

    /// Each kind: what it puts in MAKEFLAGS, in the environment and on its own command line, and, for some,
    /// past a make between.
    func testAMakeToldSomething() throws {
        let variable = "make was given a variable on its command line", assuming = "make was told to take some targets as up to date or as changed"
        for (gate, why, status, words, more) in [
            ("failing", "make was told to ignore failing commands", 0, ["failing"], ["MAKEFLAGS": "i"]),
            ("gate", "make was told to let the environment override the Makefile", 0, ["-e", "gate"], ["RKT_LISTED": "one"]),
            ("gate", assuming, 0, ["-o", "syntax", "gate"], [:]), ("gate", "make was told which makefile to read", 0, ["-f", "Makefile", "gate"], [:]),
            ("plus", "make was told not to run its commands", 0, ["-n", "plus"], [:]), ("plus", "make was told not to run its commands", 1, ["-q", "plus"], [:]),
            ("gate", variable, 0, ["TOOLS=one", "gate"], [:]), ("nested", variable, 0, ["outer"], ["MAKEFLAGS": "k TOOLS=one"]), ("nested", assuming, 0, ["-W", "inner", "outer"], [:]),
            ("nested", "MAKE was set in its environment", 0, ["nested"], ["MAKE": "true"]), ("nested", "MAKE_COMMAND was set in its environment", 0, ["nested"], ["MAKE_COMMAND": "true"]),
        ] as [(String, String, Int32, [String], [String: String])] {
            let answer = try XCTUnwrap(Programs.run("/usr/bin/make", words, environment: app.environment.merging(more) { $1 }, in: app.root)), said = RawText.decode(answer.said)
            XCTAssertEqual(answer.status, status, "\(words) \(said)")
            XCTAssertEqual(said.components(separatedBy: "wasn't recorded").count, 2, "\(words) \(said)")
            XCTAssertTrue(said.contains("\(gate) ran, but \(why), so it wasn't recorded\n"), "\(words) \(said)")
        }
        XCTAssertEqual(files, [])
        XCTAssertEqual(try make("-k", "-s", "-j2", "--no-print-directory", "-C", app.root, "gate", "plus").status, 0)
        XCTAssertEqual(files, ["gate", "plus"])
        // A start inherited from another folder's make: read again here, once, and handed to the makes below.
        let zeros = String(repeating: "0", count: 40), outer = try make("outer", with: ["RK_GATE_ROOT": "/elsewhere", "RK_GATE_START": "\(zeros) \(zeros)"])
        XCTAssertTrue(outer.out.hasPrefix("inner start: \(tree.words)\nnested passed on "), outer.out + outer.err)
        XCTAssertEqual(store.records(tree).first { $0.file == "nested" }?.record.covers, ["inner"])
    }

    func testAnEnvironmentThatNarrowsAGate() throws {
        // Every way a variable can be set at once, and the kit's own name for them given empty, as from a shell.
        let kept = ["RKT_OVERRIDDEN": "one", "RKT_ASSIGNED": "one", "RKT_UNLISTED": "one"], narrowed = ["RKT_LISTED": "", "RKT_DEFAULTED": "one", "RKT_EXPORTED": "one", "RK_GATE_ENVIRONMENT": ""]
        let bad = try make("listed-outer", with: kept.merging(narrowed) { $1 }.merging(["RK_GATE_ROOT": app.root, "RK_GATE_START": tree.words]) { $1 })
        XCTAssertTrue(bad.err.contains("listed ran, but RKT_DEFAULTED, RKT_EXPORTED and RKT_LISTED were set in its environment, so it wasn't recorded\n"), bad.err)
        let good = try make("listed-outer", with: kept)
        XCTAssertTrue(good.out.hasPrefix("listed saw: [] all all all all\nlisted passed on "), good.out + good.err)
        XCTAssertEqual(files, ["listed"])
    }

    /// What is swept is the Makefile's to say, never the environment's, which then narrows every gate too.
    func testTheFoldersSwept() throws {
        let none = "sweep: no folder to look in: name the app's Swift folders in RK_SWEEP_FOLDERS"
        for more in [[:], ["RK_SWEEP_FOLDERS": "Sources"]] { XCTAssertTrue(try make("releasekit-sweep", with: more).err.contains(none)) }
        let narrowed = try make("gate", with: ["RK_SWEEP_FOLDERS": "Sources"])
        XCTAssertTrue(narrowed.err.contains("gate ran, but RK_SWEEP_FOLDERS was set in its environment, so it wasn't recorded\n"), narrowed.err)
        try app.put("more.mk", "include Makefile", "RK_SWEEP_FOLDERS = Sources")
        XCTAssertFalse(try make("-f", "more.mk", "releasekit-sweep", with: ["RK_SWEEP_FOLDERS": "Other"]).err.contains(none))
        // Nor is it swept by a make inside a make, where none names it.
        try app.put("nested.mk", "include Makefile", "nested-sweep: ; @$(MAKE) releasekit-sweep")
        XCTAssertTrue(try make("-f", "nested.mk", "nested-sweep", with: ["RK_SWEEP_FOLDERS": "Sources"]).err.contains(none))
        // Named among RK_GATE_VARIABLES too, it is said once; and one the Makefile exports reaches a make inside.
        let makefile = try String(contentsOfFile: "\(app.root)/Makefile", encoding: .utf8)
        try app.put("Makefile", makefile, "RK_GATE_VARIABLES += RK_SWEEP_FOLDERS", "export RK_SWEEP_FOLDERS ?= Sources", "nested-sweep: ; @$(MAKE) releasekit-sweep")
        try app.git("add", "-A")
        try app.git("commit", "-qm", "chore: names it and sets it")
        let named = try make("gate", with: ["RK_SWEEP_FOLDERS": "Sources"])
        XCTAssertTrue(named.err.contains("gate ran, but RK_SWEEP_FOLDERS was set in its environment, so it wasn't recorded\n"), named.err)
        let inside = try make("nested-sweep")
        XCTAssertTrue(inside.err.contains("sweep: ") && !inside.err.contains(none), inside.err)
    }

    /// An app's landing script's one line, and the script going on after it.
    func testWhatALandingSays() throws {
        for (given, targets) in [("check", "make check"), ("check app-check", "make check and make app-check"), ("'' check '' app-check x", "make check and make app-check and make x"), ("", nil), ("''", nil)] as [(String, String?)] {
            for bash in AppHalfTests.shells {
                let answer = try XCTUnwrap(Programs.run(bash, ["-c", "set -euo pipefail; . \"$0/scripts/gates.sh\"; rk_gate_say_land_trusted \(given); echo on", Self.root], environment: app.environment))
                XCTAssertEqual(RawText.decode(answer.out), "on\n")
                XCTAssertEqual(RawText.decode(answer.said), targets.map { "land: already passed on this same tree (ReleaseKit's record), so not run again: \($0)\n" } ?? "")
            }
        }
    }

    /// The question a core asks before it runs a gate, by a real make.
    func testWhatACoreIsTold() throws {
        func why(_ more: [String: String] = [:], in folder: String? = nil) throws -> String? {
            var world = app.world(more)
            world.program = World.starting(world.environment)
            return try GateQuestions(root: folder ?? app.root, world: world).why()
        }
        XCTAssertNil(try why(["RKT_UNLISTED": "one", "RKT_ASSIGNED": "one"]))
        XCTAssertEqual(try why(["RKT_LISTED": "one"]), "RKT_LISTED is set in the environment. Unset RKT_LISTED")
        for flag in ["n", "t", "q"] { XCTAssertEqual(try why(["MAKEFLAGS": flag]), "make was told not to run its commands. Unset MAKEFLAGS", flag) }
        XCTAssertEqual(try why(["MAKEFLAGS": "v"]), "make ran nothing when asked how it would run them. Unset MAKEFLAGS")
        try write("\(folder)/bare/Makefile", "check:;@:")
        XCTAssertNil(try why(in: "\(folder)/bare"))
        XCTAssertEqual(try make("-s", "-W", "Makefile", "releasekit-gate-why").out, "make was told to take some targets as up to date or as changed\nRun it from a shell rather than from inside a make\n")
    }
}
