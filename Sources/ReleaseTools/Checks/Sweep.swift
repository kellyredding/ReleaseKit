import Foundation

/// `make releasekit-sweep`: refuses the two shapes Swift miscompiles at -O (Lint/rules) in every Swift file
/// git keeps, or would, under each folder, the kit's own canaries aside. It passes only when it has looked:
/// ast-grep finds both shapes in a sample of each, the rules pass their own tests, and it reads every such
/// file of every folder with both rules.
struct Sweep {
    /// The kit, whose Lint/ the rules are in, and WORLD's folder, which the folders are named from.
    let kit: String, world: World

    /// The two by name, so one that has gone is never a shorter sweep; each with a shape it refuses.
    private static let samples = [
        ("task-closure-reassigned-var", ["let r = await Task { () async -> String in", "    var value = await fetch()", "    if value.isEmpty { value = \"x\" }", "    return value", "}.value"]),
        ("task-closure-tuple-await", ["let r = await Task { () async -> (Int, Bool) in", "    do { return (42, try await probe()) } catch { return (42, false) }", "}.value"]),
    ]
    private struct Stopped: Error { let words: String, shown: String }

    func run(_ folders: [String], scratch: () throws -> String) -> Outcome {
        do { return try swept(folders, scratch) } catch {
            let stopped = error as? Stopped
            return Outcome(status: 1, err: (stopped?.shown ?? "") + "sweep: \(stopped?.words ?? (error as? Refusal)?.words ?? "it couldn't be finished. Nothing was swept.")\n")
        }
    }

    private func die(_ words: String, showing: String = "") -> Stopped { Stopped(words: words, shown: showing) }
    private static func indented(_ text: String) -> String { text.split(separator: "\n").map { "    \($0)\n" }.joined() }
    private static func lines(_ answer: Answer?) -> [String] { RawText.decode((answer?.out ?? []) + (answer?.said ?? [])).components(separatedBy: "\n") }

    private func swept(_ folders: [String], _ scratch: () throws -> String) throws -> Outcome {
        guard !folders.isEmpty else { throw die("no folder to look in: name the app's Swift folders in RK_SWEEP_FOLDERS, in its Makefile. Nothing was swept.") }
        guard Programs.find("ast-grep", path: world.environment["PATH"] ?? "") != nil else { throw die("ast-grep is missing. Run: brew install ast-grep") }
        var rules: [String] = []
        for (rule, _) in Self.samples {
            guard let text = try? Files.read("\(kit)/Lint/rules/\(rule).yml") else { throw die("the rule \(kit)/Lint/rules/\(rule).yml is missing. Nothing was swept.") }
            guard Choices.isFile("\(kit)/Lint/rule-tests/\(rule)-test.yml") else { throw die("the rule's test \(kit)/Lint/rule-tests/\(rule)-test.yml is missing. Nothing was swept.") }
            rules.append(RawText.decode(text).trimmingCharacters(in: .newlines))
        }
        let inline = rules.joined(separator: "\n---\n")
        try heldByARecord()
        try proved(inline, scratch)
        let files = try listed(folders)

        // ast-grep passes over a file it can't read, or finds too big, in silence: what it says it applied both
        // rules to is held to the list.
        guard let answer = world.program(["ast-grep", "scan", "--inline-rules", inline, "--inspect", "entity", "--"] + files, nil) else { throw die("ast-grep couldn't be started. Nothing was swept.") }
        let said = RawText.decode(answer.said).components(separatedBy: "\n"), start = "sg: entity|file|", end = ": language=Swift,appliedRuleCount=2"
        let read = Set(said.filter { $0.hasPrefix(start) && $0.hasSuffix(end) }.map { String($0.dropFirst(start.count).dropLast(end.count)) })
        let out = RawText.decode(answer.out), shown = said.filter { !$0.hasPrefix("sg: ") && !$0.isEmpty }.map { $0 + "\n" }.joined()
        guard answer.status <= 1 else { throw die("ast-grep ended with \(answer.status), so the sweep didn't finish.", showing: shown) }
        let missed = files.filter { !read.contains($0) }
        guard missed.isEmpty else {
            return Outcome(status: 1, out: out, err: shown + "sweep: ast-grep didn't read these with both rules (a file it can't open, one too big for it, or one in a folder named Canary, which the rules leave alone):\n"
                + missed.map { "    \($0)\n" }.joined())
        }
        guard answer.status == 0 else { return Outcome(status: 1, out: out, err: shown + "sweep: the lines above hold a shape Swift miscompiles at -O.\n") }
        return Outcome(status: 0, out: out + "sweep: \(files.count) Swift files hold neither shape Swift miscompiles at -O\n", err: shown)
    }

    /// A gate's record holds each of RK_TOOLS: without ast-grep among them a pass outlives the ast-grep that
    /// gave it. Only a vendored copy is in an app to ask.
    private func heldByARecord() throws {
        guard Choices.isFile("\(kit)/VERSION") else { return }
        let app = ((kit as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        let answer = world.program(["\(app)/bin/package", "--toolchain"], nil)
        guard let answer, answer.status == 0 else {
            throw die("bin/package --toolchain failed, so whether a gate's record would hold ast-grep isn't known: \(RawText.decode(answer?.said ?? []).components(separatedBy: "\n")[0]). Nothing was swept.")
        }
        guard Self.lines(answer).contains(where: { $0.hasPrefix("tool ast-grep /") }) else {
            throw die("add ast-grep to RK_TOOLS in bin/package: without it a gate's record outlives a change of ast-grep. Nothing was swept.")
        }
    }

    /// An ast-grep whose reading of Swift has moved finds nothing, and says so by passing: so each rule is
    /// first shown a shape it refuses. That proves the sweep's own way of scanning, not every shape a rule
    /// refuses: its tests do that. Copied by name, so no other rule or test counts.
    private func proved(_ rules: String, _ scratch: () throws -> String) throws {
        let folder = try scratch(), manager = FileManager.default
        func copy(_ path: String, _ place: String) throws { try manager.copyItem(atPath: "\(kit)/Lint/\(path)", toPath: "\(folder)/\(place)") }
        do {
            for name in ["samples", "rules", "rule-tests"] { try manager.createDirectory(atPath: "\(folder)/\(name)", withIntermediateDirectories: false) }
            for (rule, shape) in Self.samples {
                try (shape.joined(separator: "\n") + "\n").write(toFile: "\(folder)/samples/\(rule).swift", atomically: false, encoding: .utf8)
                try copy("rules/\(rule).yml", "rules/\(rule).yml")
                try copy("rule-tests/\(rule)-test.yml", "rule-tests/\(rule)-test.yml")
            }
            try "ruleDirs: [rules]\ntestConfigs: [{testDir: rule-tests}]\n".write(toFile: "\(folder)/sgconfig.yml", atomically: false, encoding: .utf8)
        } catch { throw die("its samples couldn't be written in \(folder). Nothing was swept.") }
        let found = Self.lines(world.program(["ast-grep", "scan", "--inline-rules", rules, "--report-style", "short", "--color", "never", "--"] + Self.samples.map { "\($0.0).swift" }, "\(folder)/samples"))
        for (rule, _) in Self.samples where !found.contains(where: { $0.hasPrefix("\(rule).swift:") && $0.contains(": error[\(rule)]") }) {
            throw die("this ast-grep doesn't find the shape \(rule) refuses, so a pass would mean nothing. Nothing was swept.", showing: Self.indented(found.joined(separator: "\n")))
        }
        let tested = world.program(["ast-grep", "test", "--config", "\(folder)/sgconfig.yml", "--skip-snapshot-tests", "--color", "never"], nil)
        guard tested?.status == 0, Self.lines(tested).contains(where: { $0.hasPrefix("test result: ok. 2 passed; 0 failed;") }) else {
            throw die("the rules don't pass their own tests under this ast-grep, so a pass would mean nothing. Nothing was swept.", showing: Self.indented(Self.lines(tested).joined(separator: "\n")))
        }
    }

    /// Each Swift file git keeps, or would, under the folders, once.
    private func listed(_ folders: [String]) throws -> [String] {
        var files: Set<String> = []
        let canaries = ["task-tuple", "task-var"].map { "\(kit)/Lint/Canary/\($0).swift" }
        for folder in folders {
            let whole = world.path(folder)
            var about = stat()
            guard stat(whole, &about) == 0, about.st_mode & S_IFMT == S_IFDIR else { throw die("no such folder: \(folder) (RK_SWEEP_FOLDERS). Nothing was swept.") }
            func git(_ words: String...) throws -> [String] {
                let answer = world.git(["ls-files", "-z"] + words, in: whole)
                guard let answer, answer.status == 0 else { throw die("git can't list \(folder): \(RawText.decode(answer?.said ?? []).components(separatedBy: "\n")[0])") }
                return answer.parts
            }
            var prefix = folder
            while prefix.hasSuffix("/") { prefix.removeLast() }
            prefix += "/"
            while prefix.hasPrefix("./") { prefix.removeFirst(2) }
            func isLinkedFolder(_ name: String) -> Bool {
                var link = stat(), about = stat()
                return lstat("\(whole)/\(name)", &link) == 0 && link.st_mode & S_IFMT == S_IFLNK && stat("\(whole)/\(name)", &about) == 0 && about.st_mode & S_IFMT == S_IFDIR
            }
            // Git names a submodule (mode 160000), a nested repository ("name/") or a link to a folder, and lists
            // none of the files in it.
            let names = try git("-co", "--exclude-standard", "--", "*.swift")
            let kept = try git("-s").map { entry in (module: entry.hasPrefix("160000 "), name: String(entry[(entry.firstIndex(of: "\t").map(entry.index(after:)) ?? entry.startIndex)...])) }
            let new = try git("-o", "--exclude-standard")
            if let nested = new.last(where: { $0.hasSuffix("/") }).map({ String($0.dropLast()) }) ?? kept.last(where: \.module)?.name {
                throw die("\(prefix)\(nested) is a repository of its own (a submodule, or one nested), whose files the sweep of \(folder) can't list. Nothing was swept.")
            }
            if let linked = (kept.map(\.name) + new).last(where: isLinkedFolder) {
                throw die("\(prefix)\(linked) is a link to a folder, whose files the sweep of \(folder) can't list. Nothing was swept.")
            }
            var count = 0
            for name in names where stat("\(whole)/\(name)", &about) == 0 && about.st_mode & S_IFMT == S_IFREG && about.st_size > 0 {
                // The kit's own canaries write the shapes on purpose.
                if canaries.contains(where: { Repository.same("\(whole)/\(name)", $0) }) { continue }
                files.insert("\(prefix)\(name)")
                count += 1
            }
            guard count > 0 else { throw die("no Swift file to look at in \(folder) (an empty file, what git ignores and the kit's own canaries aren't read). Nothing was swept.") }
        }
        return files.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }
}
