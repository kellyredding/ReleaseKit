import XCTest
@testable import ReleaseTools

/// What is a build line and what only looks like one, in a script, a Makefile and a CI file; clean-env seen
/// through variables; which files are read; the mark that leaves a line out; and what each refusal says. Every
/// case is text, and nothing here builds.
final class BuildLinesTests: KitTestCase {
    private enum Seen: Equatable { case bare, behind, none, other }

    /// An app of these files, each every one git tracks.
    private func look(_ files: [String: [String]], list: Bool = true) throws -> Outcome {
        let app = try scratch()
        for (path, lines) in files { try write("\(app)/\(path)", bytes: RawText.encode(lines.map { $0 + "\n" }.joined())) }
        return run(app, list, Array(files.keys))
    }
    private func run(_ app: String, _ list: Bool, _ paths: [String]) -> Outcome {
        var world = World.made(folder: app)
        world.program = { _, _ in Answer(out: RawText.encode(paths.map { $0 + "\0" }.joined())) }
        return BuildLines.run((list ? ["--list"] : []) + [app], world)
    }
    /// The places --list names, and how each is seen.
    private func listed(_ files: [String: [String]]) throws -> [String] {
        let found = try look(files)
        XCTAssertEqual(found.status, 0)
        return found.out.split(separator: "\n").map { line in
            let parts = line.components(separatedBy: ": ")
            return parts[0] + (line.hasSuffix(", with no clean-env") ? "" : line.hasSuffix(", behind clean-env") ? "+" : " " + parts[1...].joined(separator: ": "))
        }
    }
    /// Each case a line of one file, from line FIRST on.
    private func each(_ path: String, _ before: [String], _ cases: [(Seen, [String])], after: [String] = [], more: [String: [String]] = [:], line: UInt = #line) throws {
        let all = cases.flatMap { seen, lines in lines.map { (seen, $0) } }
        var got: [Int: Seen] = [:]
        for said in try look([path: before + all.map(\.1) + after].merging(more) { $1 }).out.split(separator: "\n") where said.hasPrefix(path + ":") {
            got[Int(said.dropFirst(path.count + 1).prefix { $0 != ":" })!] = said.hasSuffix(", with no clean-env") ? .bare : said.hasSuffix(", behind clean-env") ? .behind : .other
        }
        for (at, (seen, text)) in all.enumerated() { XCTAssertEqual(got[before.count + 1 + at] ?? Seen.none, seen, text, line: line) }
    }

    // MARK: - A script

    func testAScriptsLines() throws {
        let asks = ["version", "showsdks", "showComponent", "list", "downloadComponent", "downloadPlatform", "showBuildSettings", "showdestinations", "resolvePackageDependencies", "license", "runFirstLaunch",
                    "checkFirstLaunchStatus", "help", "usage"]
        let takes = ["project", "workspace", "target", "scheme", "configuration", "sdk", "arch", "destination", "derivedDataPath", "archivePath", "resultBundlePath", "xcconfig", "testPlan"]
        let actions = ["build", "build-for-testing", "test", "test-without-building", "archive", "analyze", "install", "installsrc", "docbuild"]
        let leads = ["if", "then", "elif", "else", "while", "until", "do", "!", "{", "}", "time", "exec", "env", "nohup", "command", "xcrun"]
        try each("t.sh", ["#!/bin/bash"], [
            (.bare, ["xcodebuild -scheme Example build", "xcodebuild", "xcodebuild test -scheme Example", "xcodebuild clean build", "xcodebuild archive -scheme Example", "xcodebuild \"$@\"", "swift build -c release",
                     "swift test --filter Example", "swift run example", "xcrun swift build", "xcrun --sdk macosx xcodebuild -scheme Example", "/usr/bin/swift build", "\"$toolchain/usr/bin/swift\" test", "swift -v build",
                     "swift --package-path tools build", "if ! swift build; then exit 1; fi", "(cd tools && swift build) || exit 1", "out=\"$(swift test 2>&1)\"", "out=`swift test`", "EXAMPLE=1 swift test",
                     "timeout 60 swift test", "vendor/ReleaseKit/test/saved-env .build -- swift build", "bash -c \"cd tools; swift build\"", "eval \"swift build\"", "echo clean-env; swift build",
                     "bin/clean-env true && swift build", "cat <(swift build)", "swift 2>/dev/null build", "case \"$1\" in build) swift build ;; esac", "true; swift build   ", "swift build & wait", "true |& swift test"]),
            (.behind, ["vendor/ReleaseKit/bin/clean-env swift build", "\"$root/vendor/ReleaseKit/bin/clean-env\" xcodebuild -scheme Example build", "bin/clean-env EXAMPLE=1 swift test",
                       "bin/clean-env timeout 60 swift test", "vendor/ReleaseKit/test/saved-env .build -- bin/clean-env swift build", "bin/clean-env bash -c \"cd tools && swift build\"", "\"$clean_env\" swift test"]),
            (.none, ["xcodebuild -version", "xcodebuild -showComponent MetalToolchain", "xcodebuild -list -project Example.xcodeproj", "xcodebuild -scheme Example -showBuildSettings",
                     "xcodebuild -scheme Example -derivedDataPath build clean", "swift build --show-bin-path", "swift package --package-path tools resolve", "swift package show-dependencies",
                     "swift -v package --scratch-path build resolve", "swift tools/icon.swift build", "swift -O tools/icon.swift build", "swiftc -O -o build main.swift", "# swift build", "true # then swift build",
                     "echo \"swift build\"", "echo swift build", "printf \"%s\\n\" xcodebuild -scheme", "grep -rn xcodebuild -- Makefile", "git grep xcodebuild -- Makefile", "rg xcodebuild -l", ": swift build",
                     "make xcodebuild -j4", "command -v xcodebuild -scheme", "for tool in git xcodebuild -x; do :; done", "select step in swift build; do :; done", "RK_TOOLS=\"xcodebuild -scheme\"", "die \"swift build failed\"",
                     "stand_in xcodebuild 'echo \"$*\" >>calls'", "stand_in xcodebuild \"-version) exit 0\"", "bin/helper SWIFT=/usr/bin/swift test", "need git xcodebuild jq", "swift() { echo \"stand-in\"; }",
                     "xcodebuild () { echo \"stand-in\"; }", "case \"$tool\" in xcodebuild) : ;; swift|xcodebuild) : ;; esac", "[[ \"$said\" =~ (xcodebuild -x|swift build) ]]", "log=xcodebuild", "cat <<<\"swift build\"",
                     "notes=\"${1:-swift build}\""]),
            (.none, asks.map { "xcodebuild -\($0)" } + takes.map { "xcodebuild -\($0) build clean" }), (.bare, actions.map { "xcodebuild clean \($0)" } + leads.map { "\($0) xcodebuild" }),
        ])
    }

    func testAScriptOverLines() throws {
        XCTAssertEqual(try listed(["t.sh": ["#!/bin/bash", "cat >stand-in <<EOF", "it's a stand-in", "swift build", "EOF", "swift build one", "cat <<-'END'", "xcodebuild -scheme Example", "\tEND", "swift build two",
                                            "echo 'a message", "swift build", "over lines'", "swift build three", "echo $((1 << EOF)) \"$((2 << 1))\"; let n=1<<n", "swift build four", "echo it\\'s", "swift build five",
                                            "case \"$1\" in", "  xcodebuild) : ;;", "  swift|xcodebuild|other) : ;;", "esac", "echo a don\"t end", "swift build six"]]),
                       ["t.sh:6", "t.sh:10", "t.sh:14", "t.sh:16", "t.sh:18", "t.sh:24"])
        XCTAssertEqual(try listed(["t.sh": ["#!/bin/bash", "xcodebuild \\", "  -scheme Example \\", "  build", "bin/clean-env \\", "  EXAMPLE=1 \\", "  swift test", "bin/helper --quiet \\", "  swift test", "xcodebuild \\", "  -version"]]),
                       ["t.sh:2", "t.sh:7+", "t.sh:9"])
        XCTAssertEqual(try listed(["t.sh": ["swift \\\r", "  build\r"]]), ["t.sh:1"])
        // Each is named by its tool, and what it is asked to do.
        XCTAssertEqual(try look(["t.sh": ["#!/bin/bash", "xcodebuild \\", "  build", "bin/helper --quiet \\", "  swift test"]]).out, "t.sh:2: xcodebuild, with no clean-env\nt.sh:5: swift test, with no clean-env\n")
    }

    func testAScriptsVariables() throws {
        try each("t.sh", ["#!/bin/bash", "clean_env=\"$1\" other_clean_env=\"$2/bin/env\" given=\"$2/bin/clean-env\" wrapper=vendor/ReleaseKit/bin/clean-env", "covered=(\"$wrapper\" swift build -c release) plain=(swift", "  build)",
                          "words=\"swift build\"", "program=\"${PROGRAM:-swift}\"", "grown=(swift)", "grown+=(test)", "query=(-version)", "if true; then either=(\"$wrapper\" swift build); else either=(swift build); fi"], [
            (.behind, ["\"${covered[@]}\" --product example", "\"$wrapper\" swift build", "\"$wrapper\" \"${plain[@]}\"", "\"$given\" swift build -c release", "\"$clean_env\" swift build"]),
            (.bare, ["\"${plain[@]}\" --product example", "$words --product example", "eval \"$words\"", "bash -c \"$words\"", "\"$other_clean_env\" swift build", "\"${tool:-swift}\" build", "\"$program\" build",
                     "\"${grown[@]}\"", "\"${either[@]}\"", "$later test"]),
            (.none, ["xcodebuild \"${query[@]}\"", "say \"$words\"", "\"$words\""]),
        ], after: ["later=swift"])
        XCTAssertEqual(try listed(["lib/tools.sh": ["swift_build=(swift build)", "clean=../vendor/ReleaseKit/bin/clean-env"],
                                   "bin/one": ["#!/bin/bash", ". \"$(dirname \"$0\")/../lib/tools.sh\"", "\"${swift_build[@]}\"", "\"$clean\" \"${swift_build[@]}\""], "bin/two": ["#!/bin/bash", "\"${swift_build[@]}\""]]),
                       ["bin/one:3", "bin/one:4+"])
        XCTAssertEqual(try listed(["t.sh": ["#!/bin/bash", "unused=(swift build)", "message=\"swift build\""]]), ["t.sh:2"])
    }

    // MARK: - A Makefile

    func testAMakefilesLines() throws {
        try each("Makefile", ["include vendor/ReleaseKit/releasekit.mk", "GH_GIT = . lend.sh && lend make &&", "XCODE = xcodebuild", "BUILDS = xcodebuild -configuration $(1)", "SWIFT ?= xcrun swift",
                              "EARLY = $(RK_CLEAN_ENV) $(GH_GIT)", "ADDED = swift", "ADDED += test", "WRAPPED = $(RK_CLEAN_ENV) xcodebuild -project Example.xcodeproj \\", "  VERSION=1",
                              "QUIET_BUILDS := ../vendor/ReleaseKit/bin/clean-env", "build:"], [
            (.bare, ["\txcodebuild -scheme Example build", "\t@swift build", "\t-xcodebuild -scheme Example", "\t$(GH_GIT) xcodebuild -scheme Example", "\t$(XCODE) -scheme Example", "\t${XCODE} -scheme Example",
                     "\t$(call BUILDS,Debug)", "\t$(SWIFT) build", "\t$(ADDED)", "\t$(EARLY) swift build", "\t$(MADE_UP) swift build", "\tcp \"$$(swift test)/example\" .", "\tcp $(shell swift test) .",
                     "\t@for c in one; do swift build --product $$c || exit 1; done"]),
            (.behind, ["\t$(RK_CLEAN_ENV) xcodebuild -scheme Example build", "\t$(GH_GIT) $(RK_CLEAN_ENV) swift build", "\t$(GH_GIT) $(WRAPPED) -scheme Example", "\t$(QUIET_BUILDS) $(XCODE) -scheme Example",
                       "\t$(QUIET_BUILDS) EXAMPLE=1 $(SWIFT) test", "\t$(QUIET_BUILDS) $(call BUILDS,Debug)", "\tbin/with-server $(RK_CLEAN_ENV) KEEP=1 swift test",
                       "\t$(if $(CI),$(RK_CLEAN_ENV) CI=1,$(RK_CLEAN_ENV)) swift build"]),
            (.none, ["\t$(XCODE) -version", "\t$(MAKE) xcodebuild -j4", "\t@echo \"$(XCODE) -scheme\"", "\t# swift build", "# swift build", "xcodebuild: swift"]),
            (.bare, ["test: ; swift test", "BIN := $(shell swift test)"]), (.none, ["TOOLS = git xcodebuild swift"]),
        ])
        XCTAssertEqual(try listed(["Makefile": ["define build_app", "\ttrap \"true\" EXIT; \\", "\txcodebuild -scheme Example $(1) build", "endef", "ifdef CI", "TOOL = bin/clean-env swift", "else", "TOOL = swift", "endif", "FLAGS = -c",
                                                "FLAGS += release", "CLEAN = bin/clean-env", "CLEAN += KEEP=1", "build:", "\t$(call build_app,Debug)", "\t$(TOOL) build", "\t$(GH_GIT) \\", "\t  $(CLEAN) \\", "\t  swift test $(FLAGS)",
                                                "release: ARGS = swift build", "release:", "\t$(ARGS)"]]), ["Makefile:3", "Makefile:16", "Makefile:19+", "Makefile:22"])
        XCTAssertEqual(try listed(["Makefile": ["UNUSED = swift build", "USED = swift build", "build:", "\tbin/clean-env $(USED)"]]), ["Makefile:1", "Makefile:4+"])
    }

    func testAVariableOfAnotherFile() throws {
        XCTAssertEqual(try listed([
            "Makefile": ["include common.mk", "build:", "\t$(TOOL)", "\t$(WRAPPER) $(TOOL)", "\t$(RK_CLEAN_ENV) $(TOOL)"],
            "common.mk": ["include vendor/ReleaseKit/releasekit.mk", "TOOL = swift build", "WRAPPER = bin/clean-env", "other:", "\t$(WRAPPER) $(TOOL)"],
            // What this one never gets is empty, RK_CLEAN_ENV included, so its line is bare.
            "sub/Makefile": ["build:", "\t$(RK_CLEAN_ENV) swift build", "\t$(WRAPPER) swift build", "\t$(LENT) swift build", "\t$(LATER) swift build"],
            "other/Makefile": ["export LENT = ../bin/clean-env", "LATER = ../bin/clean-env", "export LATER"],
        ]), ["Makefile:3", "Makefile:4+", "Makefile:5+", "common.mk:5+", "sub/Makefile:2", "sub/Makefile:3", "sub/Makefile:4+", "sub/Makefile:5+"])
    }

    // MARK: - The files

    func testACIFile() throws {
        XCTAssertEqual(try listed([
            ".github/workflows/check.yml": ["jobs:", "  check:", "    steps:", "      - name: swift build", "      - run: swift build", "      - name: tests", "        run: |", "          echo \"swift test\"", "          swift test", "",
                                            "          bin/clean-env \\", "            swift test", "        env:", "          NOTE: swift run", "      - run: \"xcodebuild -scheme Example\"", "      # swift build",
                                            "      - run: xcodebuild -version", "      - uses: example/swift build"],
            ".gitlab-ci.yml": ["before_script:", "  - swift build", "after_script: swift test", "check:", "  script:", "    - swift build", "    - bin/clean-env swift test", "  tags:", "    - swift build"],
            ".circleci/config.yml": ["steps:", "  - run:", "      command: swift test"], "docs/check.yml": ["run: swift build"],
        ]), [".circleci/config.yml:3", ".github/workflows/check.yml:5", ".github/workflows/check.yml:9", ".github/workflows/check.yml:12+", ".github/workflows/check.yml:15", ".gitlab-ci.yml:2", ".gitlab-ci.yml:3",
             ".gitlab-ci.yml:6", ".gitlab-ci.yml:7+"])
    }

    func testWhichFilesItReads() throws {
        var files: [String: [String]] = ["bin/env-bash": ["#!/usr/bin/env bash", "swift build"], "bin/plain-sh": ["#!/bin/sh -e", "swift build"], "bin/zsh": ["#!/bin/zsh", "swift build"],
                                         "bin/python": ["#!/usr/bin/env python3", "swift build"], "bin/none": ["swift build"], "README.md": ["swift build"], "Sources/main.swift": ["// swift build"]]
        for make in ["Makefile", "lower/makefile", "gnu/GNUmakefile", "build/rules.mk"] { files[make] = ["build:", "\tswift build"] }
        for name in ["a.sh", "a.bash", "a.zsh", "a.command"] { files["bin/\(name)"] = ["swift build"] }
        for folder in ["vendor/ReleaseKit/bin", "tools/vendor/other", "vendored"] { files["\(folder)/build.sh"] = ["swift build"] }
        XCTAssertEqual(try listed(files), ["Makefile:2", "bin/a.bash:1", "bin/a.command:1", "bin/a.sh:1", "bin/a.zsh:1", "bin/env-bash:2", "bin/plain-sh:2", "bin/zsh:2", "build/rules.mk:2", "gnu/GNUmakefile:2", "lower/makefile:2", "vendored/build.sh:1"])
    }

    /// As a real git lists them, in an app whose path has an accent.
    func testTheFilesGitTracks() throws {
        let app = try Repo("\(folder)/caffè/app", home: "\(folder)/home"), odd = "bin/a 'b\" $(c)\n*.sh"
        for name in [odd, "-n.sh", "unread.sh", "gone.sh"] { try app.put(name, "swift build") }
        try write("\(folder)/elsewhere.sh", "swift build")
        symlink("\(folder)/elsewhere.sh", "\(app.root)/link.sh")
        try app.git("add", "-A", ".")
        chmod("\(app.root)/unread.sh", 0)
        unlink("\(app.root)/gone.sh")
        try app.put("untracked.sh", "swift build")
        var world = app.world()
        world.program = World.starting(app.environment)
        let found = BuildLines.run([app.root], world)
        XCTAssertEqual(found.status, 1)
        XCTAssertEqual(found.out.components(separatedBy: "\n").map { String($0.components(separatedBy: " starts")[0]) },
                       ["-n.sh:1: swift build", "bin/a 'b\" $(c)?*.sh:1: swift build", "unread.sh:1: can't be read, so its build lines weren't looked at",
                        "a build line that must go without clean-env says why, at its end or in a comment right above: # RK_NO_CLEAN_ENV: REASON", ""])
        try FileManager.default.createDirectory(atPath: "\(folder)/none", withIntermediateDirectories: true)
        XCTAssertEqual(BuildLines.run(["\(folder)/none"], world), Outcome(status: 3))
        for words in [[], ["\(folder)/not-there"], [app.root, "x"]] { XCTAssertEqual(BuildLines.run(words, world), Outcome(status: 2, err: "usage: build-lines [--list] APP\n")) }
    }

    // MARK: - A line left out

    func testAReason() throws {
        let files = [
            "t.sh": ["#!/bin/bash", "swift build # RK_NO_CLEAN_ENV: the runner has no credentials", "", "# RK_NO_CLEAN_ENV: a reason", "# over two lines", "xcodebuild \\", "  -scheme Example", "xcodebuild \\",
                     "  -scheme Example # RK_NO_CLEAN_ENV: at its end", "stand_in=(swift build) # RK_NO_CLEAN_ENV: a stand-in on PATH", "\"${stand_in[@]}\"", "\"${stand_in[@]}\" --again"],
            "Makefile": ["# RK_NO_CLEAN_ENV: a stand-in", "SWIFT_BUILD = swift build", "build:", "\t$(SWIFT_BUILD)", "# RK_NO_CLEAN_ENV: another", "\t@swift test", "\t# RK_NO_CLEAN_ENV: in the recipe", "\t@swift run x"],
            ".github/workflows/c.yml": ["steps:", "  # RK_NO_CLEAN_ENV: a runner made for the run", "  - run: swift build", "  - run: |", "      # RK_NO_CLEAN_ENV: the same", "      swift test"],
        ]
        XCTAssertEqual(try look(files, list: false), Outcome(status: 0))
        XCTAssertEqual(try listed(files), [
            ".github/workflows/c.yml:3 swift build, left out: a runner made for the run", ".github/workflows/c.yml:6 swift test, left out: the same", "Makefile:4 swift build, left out: a stand-in",
            "Makefile:6 swift test, left out: another", "Makefile:8 swift run, left out: in the recipe", "t.sh:2 swift build, left out: the runner has no credentials", "t.sh:6 xcodebuild, left out: a reason",
            "t.sh:8 xcodebuild, left out: at its end", "t.sh:11 swift build, left out: a stand-in on PATH", "t.sh:12 swift build, left out: a stand-in on PATH"])
    }

    func testAMarkThatIsntRight() throws {
        let reasonless = try look(["t.sh": ["swift build # RK_NO_CLEAN_ENV", "# RK_NO_CLEAN_ENV:", "swift test", "# RK_NO_CLEAN_ENV because", "swift run x"]], list: false)
        XCTAssertEqual(reasonless, Outcome(status: 1, out: [1, 2, 4].map { "t.sh:\($0): RK_NO_CLEAN_ENV gives no reason: say after it why the line goes without clean-env, # RK_NO_CLEAN_ENV: REASON\n" }.joined()))
        let needless = try look(["t.sh": ["# RK_NO_CLEAN_ENV: not right above", "", "swift build", "bin/clean-env swift build # RK_NO_CLEAN_ENV: needless", "xcodebuild -version # RK_NO_CLEAN_ENV: a query",
                                          "echo \"# RK_NO_CLEAN_ENV: a message\"", "# As RK_NO_CLEAN_ENV: says", "true"]], list: false).out.components(separatedBy: "\n")
        XCTAssertEqual(needless.filter { $0.contains("leaves out no build line, on this one or right below: take it away") }.map { $0.components(separatedBy: ":")[1] }, ["1", "4", "5"])
        XCTAssertTrue(needless.contains { $0.hasPrefix("t.sh:3: swift build starts") } && needless.count == 6, "\(needless)")
    }

    func testWhatItSays() throws {
        let cost = "starts with no clean-env in front, so its build folder keeps the environment it is given, credentials included: put"
        XCTAssertEqual(try look([
            "Makefile": ["include vendor/ReleaseKit/releasekit.mk", "TOOL = swift", "build:", "\tswift build", "\t$(TOOL) build"], "App/Makefile": ["build:", "\txcodebuild -scheme Example"],
            "Sub/Makefile": ["build:", "\t$(RK_CLEAN_ENV) swift build"], "bin/build": ["#!/bin/bash", "swift build"],
        ], list: false), Outcome(status: 1, out: """
        App/Makefile:2: xcodebuild \(cost) ../vendor/ReleaseKit/bin/clean-env right in front of it
        Makefile:4: swift build \(cost) $(RK_CLEAN_ENV) right in front of it
        Makefile:5: swift build \(cost) $(RK_CLEAN_ENV) right in front of it, or of what TOOL holds, set on line 2
        Sub/Makefile:2: swift build starts with no clean-env in front, since nothing this Makefile holds or includes sets RK_CLEAN_ENV: set it to ../vendor/ReleaseKit/bin/clean-env, or include ../vendor/ReleaseKit/releasekit.mk for RK_CLEAN_ENV
        bin/build:2: swift build \(cost) vendor/ReleaseKit/bin/clean-env right in front of it
        a build line that must go without clean-env says why, at its end or in a comment right above: # RK_NO_CLEAN_ENV: REASON

        """))
    }

    /// This repository held to it, by its script.
    func testThisRepository() throws {
        func run(_ words: String...) throws -> Outcome {
            let answer = try XCTUnwrap(Programs.run("\(Self.root)/scripts/build-lines", words, environment: try environment(), in: Self.root))
            return Outcome(status: answer.status, out: RawText.decode(answer.out), err: RawText.decode(answer.said))
        }
        XCTAssertEqual(try run("."), Outcome(status: 0))
        XCTAssertTrue(try run("--list", ".").out.contains("scripts/program-build:"))
    }
}
