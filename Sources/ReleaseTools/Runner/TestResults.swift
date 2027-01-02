import Foundation

/// What the test jobs of a run came to, read from what each left, and the lines two-stage says of it.
///
/// A test job says what each of its tests took in one of these, beside its log; the first it has anything in
/// counts, and with none the job is one test:
///
///   NAME.tests   the file $RK_TESTS_FILE names: a line an event, tabs between, RESULT SECONDS NAME.
///                  started                  SECONDS is when, since 1970
///                  passed, failed, skipped  SECONDS is how long it took
///                  marked-pending           the same: skipped, and said to have marked itself pending
///                A test's started line comes before its result, under the same NAME, so one still running
///                can be named; one that gets no result, the run not stopped, is a failed test. Append whole
///                lines: several processes may share the file.
///   NAME.junit/  the folder $RK_JUNIT_DIR names, which the job makes: JUnit XML, in it or in a folder each
///                inside it
///   NAME.log     XCTest's own lines, and Swift Testing's. A start has no time there, so one still running is
///                given what its job ran less its finished tests
///
/// One that ends well but ran no test fails, by what a test tool prints then, by JUnit XML with no test in it,
/// or by that file or folder made and left empty.
///
/// A line of the results, tabs between: T SECONDS NAME (finished), F NAME [WHY] (failed), S NAME (skipped),
/// R SECONDS NAME (running at a stop), C PASSED JOB (a job that said what its tests were, or that some ran).
struct TestResults {
    private var lines: [String] = []
    private var any = false, failed = false, ran = false
    private var passed = 0, some = 0, none = false, spent = 0.0
    private var names: [String] = [], open: [String: Int] = [:], since: [String: Double] = [:]

    private mutating func result(_ word: String, _ seconds: Double, _ name: String) {
        any = true
        if word == "skipped" || word == "pending" { return lines.append("S\t\(name)") }
        if word == "marked-pending" { return lines.append("S\t\(name) (it marked itself pending)") }
        spent += seconds
        lines.append("T\t\(String(format: "%.3f", seconds))\t\(name)")
        if word == "passed" { passed += 1 } else { failed = true; lines.append("F\t\(name)") }
    }
    private mutating func started(_ name: String, at: Double?) {
        any = true
        if open[name] == nil { names.append(name) }
        open[name, default: 0] += 1
        since[name] = at
    }
    private mutating func ended(_ word: String, _ seconds: Double, _ name: String) {
        if open[name, default: 0] > 0 { open[name]! -= 1 }
        result(word, seconds, name)
    }
    private mutating func running(_ seconds: Double, _ name: String) {
        ran = true
        lines.append("R\t\(String(format: "%.1f", max(seconds, 0)))\t\(name)")
    }

    /// What job NAME of the run whose logs are at LOGS came to. BEGAN is when the tests began; STOP when the
    /// run was stopped, or nil when it wasn't. FOLDERS are where the run is, which a test's file is said
    /// from. Nil where something the job left can't be read, which is never a pass.
    static func read(_ logs: String, _ name: String, began: Int, stop: Int?, folders: [String]) -> [String]? {
        let job = "\(logs)/\(name)", manager = FileManager.default
        func text(_ path: String) -> String? { (try? Data(contentsOf: URL(fileURLWithPath: path))).map { RawText.decode(Bytes($0)) } }
        var status: String?, took = 0.0
        if manager.fileExists(atPath: "\(job).status") {
            guard let said = text("\(job).status") else { return nil }
            let words = said.split { $0 == " " || $0 == "\n" }.map(String.init)
            (status, took) = (words.first, words.count > 1 ? Double(words[1]) ?? 0 : 0)
        }
        var results = TestResults()
        let events = text("\(job).tests")
        if manager.fileExists(atPath: "\(job).tests"), events == nil { return nil }
        if let events, !events.isEmpty {
            results.events(events)
        } else {
            var reports: [String] = []
            for entry in ((try? manager.contentsOfDirectory(atPath: "\(job).junit")) ?? []).sorted() {
                let path = "\(job).junit/\(entry)"
                if entry.hasSuffix(".xml") { reports.append(path) }
            }
            for entry in ((try? manager.contentsOfDirectory(atPath: "\(job).junit")) ?? []).sorted() {
                for inner in ((try? manager.contentsOfDirectory(atPath: "\(job).junit/\(entry)")) ?? []).sorted() where inner.hasSuffix(".xml") {
                    reports.append("\(job).junit/\(entry)/\(inner)")
                }
            }
            if reports.isEmpty {
                results.none = manager.fileExists(atPath: "\(job).tests") || manager.fileExists(atPath: "\(job).junit")
                if manager.fileExists(atPath: "\(job).log") {
                    guard let log = text("\(job).log") else { return nil }
                    results.log(log)
                }
            } else {
                results.none = true
                for report in reports {
                    guard let xml = text(report) else { return nil }
                    results.junit(xml, folders: folders)
                }
            }
        }
        results.close(name, status: status, took: took, began: began, stop: stop)
        return results.lines
    }

    private mutating func close(_ job: String, status: String?, took: Double, began: Int, stop: Int?) {
        let cut = status == nil && stop != nil
        for name in names {
            while open[name, default: 0] > 0 {
                if cut { running(since[name].map { Double(stop!) - $0 } ?? Double(stop! - began) - spent, name) }
                else { failed = true; lines.append("F\t\(name)") }
                open[name]! -= 1
            }
        }
        if any { lines.append("C\t\(passed)\t\(job)") }
        else if status == "0", some > 0 || none { lines.append("C\t\(some)\t\(job)") }
        if !any, some == 0, none, status == "0" { lines.append("F\t\(job)\tno test ran") }
        else if !any, let status { result(status == "0" ? "passed" : "failed", took, job) }
        else if cut { if !ran { running(Double(stop! - began), job) } }
        else if !failed, status != "0" { lines.append("F\t\(job)") }
    }

    private static func number(_ text: some StringProtocol) -> Double { Double(text.prefix { $0.isNumber || $0 == "." || $0 == "-" }) ?? 0 }

    private mutating func events(_ text: String) {
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 3 else { continue }
            let name = fields[2].replacingOccurrences(of: "\t", with: " ")
            if fields[0] == "started" { started(name, at: Self.number(fields[1])) }
            else { ended(fields[0], Self.number(fields[1]), name) }
        }
    }

    // MARK: JUnit XML

    private static func attribute(_ tag: Substring, _ key: String) -> String {
        guard let found = tag.range(of: "[ \t\r\n]\(key)=\"[^\"]*\"", options: .regularExpression) else { return "" }
        var value = String(tag[found].dropFirst(key.count + 3).dropLast())
        for (entity, meant) in [("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&#9;", " "), ("&#10;", " "), ("&#13;", " ")] {
            value = value.replacingOccurrences(of: entity, with: meant)
        }
        return String(value.map { $0 == "\t" || $0.isNewline ? " " : $0 }).replacingOccurrences(of: "&amp;", with: "&")
    }

    private mutating func junit(_ xml: String, folders: [String]) {
        var word = "passed", name = "", time = 0.0, inside = false, cdata = false
        func close(_ results: inout TestResults) {
            if inside { results.result(word, time, name) }
            inside = false
        }
        // A piece for each tag, so one is read however the report breaks its lines.
        for piece in xml.split(separator: "<", omittingEmptySubsequences: true) {
            if cdata || piece.hasPrefix("![CDATA[") { cdata = !piece.contains("]]>"); continue }
            func begins(_ tag: String, _ after: String) -> Bool { piece.hasPrefix(tag) && piece.dropFirst(tag.count).first.map { after.contains($0) } == true }
            if begins("testcase", " \t\r\n") {
                let tag = piece.range(of: "^testcase([ \t\r\n]+[^ \t\r\n=/>]+=\"[^\"]*\")*[ \t\r\n]*/?>", options: .regularExpression).map { piece[$0] } ?? ""
                var file = Self.attribute(tag, "file")
                let line = Self.attribute(tag, "line"), given = Self.attribute(tag, "name"), type = Self.attribute(tag, "classname")
                if let folder = folders.first(where: { file.hasPrefix($0) }) { file = String(file.dropFirst(folder.count)) }
                if !file.isEmpty, !line.isEmpty {
                    name = "\(file):\(line) \(given)"
                } else {
                    let plain = given.hasSuffix("()") ? String(given.dropLast(2)) : given
                    name = type.isEmpty ? plain : "\(type).\(plain)"
                }
                time = Double(Self.attribute(tag, "time").replacingOccurrences(of: ",", with: "")) ?? 0
                word = "passed"
                inside = true
                if tag.hasSuffix("/>") { close(&self) }
            } else if begins("failure", " \t\r\n/>") || begins("error", " \t\r\n/>") {
                word = "failed"
            } else if begins("skipped", " \t\r\n/>") {
                word = "skipped"
            } else if begins("/testcase", " \t\r\n>") {
                close(&self)
            }
        }
    }

    // MARK: A log

    private static func pattern(_ text: String) -> NSRegularExpression { try! NSRegularExpression(pattern: text) }
    private static func matches(_ pattern: NSRegularExpression, _ line: String) -> NSTextCheckingResult? {
        pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line))
    }
    // What `swift test`, Swift Testing (Swift 6.4.4) and Crystal (1.18) say of a whole run. A job may hold
    // several, and XCTest counts 0 beside tests of Swift Testing. Anywhere in a line: SwiftPM says it waits
    // for another job with no line break.
    private static let ranNone = pattern("Executed 0 tests, with |warning: No matching test cases were run|Test run with 0 tests |^0 examples, ")
    private static let ranSome = pattern("Executed [1-9][0-9]* tests?, with |\\[[0-9]+/[0-9]+\\] Testing |Test run with [1-9][0-9]* tests? |^[1-9][0-9]* examples?(,| in) ")
    /// Gradle (9.7.1), of its test tasks.
    private static let gradle = pattern("^> Task (:[^ :]+)*:(test([^ :]*UnitTest)?|connected[^ :]*AndroidTest)( |$)")
    private static let testingEnds: [(NSRegularExpression, String?)] = [
        (pattern(" started\\.$"), "started"), (pattern(" (skipped(\\.$|: )|was cancelled after )"), "skipped"),
        (pattern(" (passed|failed) after [0-9.]+ seconds"), nil),
    ]

    private mutating func log(_ text: String) {
        var variants: Set<String> = [], unsourced = false, sourced = false
        for piece in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(piece)
            if line.contains("Executed ") || line.contains("No matching") || line.contains("Test run with") || line.contains("example") || line.contains("] Testing ") {
                if Self.matches(Self.ranNone, line) != nil { none = true }
                if Self.matches(Self.ranSome, line) != nil { some += 1 }
            }
            // NO-SOURCE ran none; nothing after the name only cancels that, and adds to no count.
            // connectedAndroidTest, and test in a module with a test…UnitTest line, just gather.
            if line.hasPrefix("> Task "), Self.matches(Self.gradle, line) != nil {
                let fields = line.split(separator: " ").map(String.init)
                let path = fields[2], task = String(path.split(separator: ":").last ?? "")
                let module = String(path.dropLast(task.count))
                if task.hasSuffix("UnitTest") { variants.insert(module) }
                if fields.count > 3, fields[3] == "NO-SOURCE" { unsourced = true }
                else if fields.count == 3, task != "connectedAndroidTest", !(task == "test" && variants.contains(module)) { sourced = true }
            }
            // After a symbol, never an ASCII one, and after what a test printed with no line break.
            var from = line.startIndex
            while let found = line.range(of: " Test ", range: from..<line.endIndex) {
                if found.lowerBound > line.startIndex, !line.unicodeScalars[line.unicodeScalars.index(before: found.lowerBound)].isASCII {
                    testing(String(line[found.upperBound...]))
                    break
                }
                from = line.index(after: found.lowerBound)
            }
            if let start = line.range(of: "Test Case '-[") { xctest(line[start.upperBound...]) }
        }
        if unsourced, !sourced { none = true }
    }

    /// A line of Swift Testing (read from Swift 6.4.4), from its "Test " on: the name, then what came of it.
    /// Any other line, one it words anew too, counts for nothing.
    private mutating func testing(_ line: String) {
        if line.range(of: "^(run|case passing) | recorded an? (known )?(issue|warning) ", options: .regularExpression) != nil { return }
        for (pattern, word) in Self.testingEnds {
            guard let found = Self.matches(pattern, line), let range = Range(found.range, in: line) else { continue }
            var name = String(line[..<range.lowerBound])
            if word == "started" { started(name, at: nil) }
            else if word == "skipped" { ended("skipped", 0, name) }
            else {
                let words = line[range].split(separator: " ")
                if let cases = name.range(of: " with [0-9]+ test cases?$", options: .regularExpression) { name.removeSubrange(cases) }
                ended(String(words[0]), Self.number(words[2]), name)
            }
            return
        }
    }

    private mutating func xctest(_ line: Substring) {
        guard let close = line.range(of: "]' ") else { return }
        let parts = line[..<close.lowerBound].split(separator: " ")
        guard parts.count > 1, let type = parts[0].split(separator: ".").last else { return }
        let name = "\(type).\(parts[1])", rest = line[close.upperBound...]
        if rest.hasPrefix("started") { started(name, at: nil) }
        else if rest.range(of: "^(passed|failed|skipped) \\([0-9.]+ seconds\\)", options: .regularExpression) != nil {
            let words = rest.split { $0 == " " || $0 == "(" }
            ended(String(words[0]), Self.number(words[1]), name)
        }
    }

    // MARK: - What must show up

    /// Adds a failed test for each NAME of --counted whose tests the test jobs JOBS didn't show, each said
    /// why. False when one didn't, or it can't be told, and then which job should have can't be.
    static func mustShow(_ logs: String, _ names: [String], jobs: [String], results: inout [String], warn: (String) -> Void) -> Bool {
        var passed: [String: Int] = [:], failed: Set<String> = []
        for line in results {
            let fields = line.components(separatedBy: "\t")
            if fields[0] == "C", fields.count > 2 { passed[fields[2]] = Int(fields[1]) ?? 0 }
            else if fields[0] == "F", fields.count > 1 { failed.insert(fields[1]) }
        }
        var shown: Set<String> = [], empty: [String: String] = [:], hidden: [String: String] = [:]
        for job in jobs {
            let log = "\(logs)/\(job).log"
            guard FileManager.default.fileExists(atPath: log) else { continue }
            guard let bytes = try? Data(contentsOf: URL(fileURLWithPath: log)) else {
                warn("two-stage: whether \(names.joined(separator: " ")) showed their tests couldn't be read, so each counts as failed")
                results += names.map { "F\t\($0)" }
                return false
            }
            let status = (try? String(contentsOfFile: "\(logs)/\(job).status", encoding: .utf8))?.split(separator: " ").first.map(String.init)
            for line in RawText.decode(Bytes(bytes)).split(separator: "\n") {
                for name in names where line.hasPrefix("\(name): ") {
                    let said = line.dropFirst(name.count + 2)
                    guard said.range(of: "^[0-9]+ passed, [0-9]+ failed$", options: .regularExpression) != nil else { continue }
                    let count = said.split(separator: " ")
                    shown.insert(name)
                    if Int(count[0]) == 0 { empty[name] = job }
                    if Int(count[2]) ?? 1 > 0, status == "0" { hidden[name] = job }
                }
            }
        }
        var all = true
        for name in names {
            var why = ""
            if let job = empty[name] { why = "a line of it in \(job) says 0 passed" }
            else if let job = hidden[name] { why = "it says it failed, and its job \(job) passed" }
            else if !shown.contains(name) {
                if passed[name] == nil { why = "no line \"\(name): N passed, M failed\" and no result file" }
                else if passed[name] == 0 { why = "no test passed in its result files" }
            }
            if why.isEmpty { continue }
            warn("two-stage: \(name) must show a test that passed: \(why)")
            all = false
            if !failed.contains(name) {
                failed.insert(name)
                results.append("F\t\(name)")
            }
        }
        return all
    }

    /// The lines for the tests: their sum, the ten slowest, all still running, failed and skipped.
    static func summary(_ results: [String]) -> [String] {
        var sum = 0.0, tests: [(Double, String)] = [], running: [(Double, String)] = [], failures: [String] = [], skips: [String] = []
        for line in results {
            let fields = line.components(separatedBy: "\t")
            switch fields[0] {
            case "T": sum += Double(fields[1]) ?? 0; tests.append((Double(fields[1]) ?? 0, fields[2]))
            case "R": running.append((Double(fields[1]) ?? 0, fields[2]))
            case "F": failures.append(fields.count > 2 && !fields[2].isEmpty ? "\(fields[1]), \(fields[2])" : fields[1])
            case "S": skips.append(fields[1])
            default: break
            }
        }
        var said = ["full check: all tests added up \(String(format: "%.0f", sum)) s, \(tests.count) tests"]
        if tests.isEmpty { said.append("full check: slowest test none") }
        func longest(_ from: [(Double, String)], _ most: Int, _ what: String) {
            // Those of one length stay in the order they came.
            let ordered = from.enumerated().sorted { $0.element.0 == $1.element.0 ? $0.offset < $1.offset : $0.element.0 > $1.element.0 }
            said += ordered.prefix(most).map { "full check: \(what) \(String(format: "%.1f", $0.element.0)) s, \($0.element.1)" }
        }
        longest(tests, 10, "slowest test")
        longest(running, running.count, "still running")
        said += failures.map { "full check: failed test \($0)" }
        said += skips.map { "full check: skipped test \($0)" }
        return said
    }
}
