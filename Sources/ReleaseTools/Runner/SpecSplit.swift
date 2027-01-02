import Darwin
import Foundation

/// `bin/spec-split`: a Crystal app's specs as several processes side by side (README.md, "Splitting a Crystal
/// app's specs").
struct SpecSplit {
    struct Asked: Equatable {
        var processes: String?
        var beside: [String] = []
        var together: [String] = []
        var build = "build"
        var tmp: String?
        var half: String?
    }

    static let usage = "usage: spec-split [--processes N] [--beside TARGET]... [--together FILE]... [--build-dir DIR] [--tmpdir DIR] [--build-only | --run-only]"

    // MARK: - What it reads and decides

    static func read(_ words: [String]) -> Asked? {
        var asked = Asked(), at = 0
        while at < words.count {
            if words[at] == "--build-only" || words[at] == "--run-only" {
                if let half = asked.half, half != words[at] { return nil }
                asked.half = words[at]
                at += 1
                continue
            }
            guard at + 1 < words.count else { return nil }
            let value = words[at + 1]
            switch words[at] {
            case "--processes": asked.processes = value
            case "--beside": asked.beside.append(value)
            case "--together": asked.together.append(value.hasPrefix("./") ? String(value.dropFirst(2)) : value)
            case "--build-dir": asked.build = value
            case "--tmpdir": asked.tmp = value
            default: return nil
            }
            at += 2
        }
        return asked
    }

    struct Example: Equatable {
        /// FILE:LINE.
        var place: String
        var time: String
        /// As the report writes it.
        var name: String
    }

    /// A JUnit report's examples. Crystal writes each file in full, from the folder's real path, and it is
    /// said from the folder here, as the processes' --location takes it.
    static func examples(_ report: String, folders: [String]) -> [Example] {
        var found: [Example] = []
        for line in report.split(separator: "\n") where line.contains("<testcase ") || line.contains("<testcase>") {
            func attribute(_ key: String) -> String {
                guard let match = line.range(of: " \(key)=\"[^\"]*\"", options: .regularExpression) else { return "" }
                return String(line[match].dropFirst(key.count + 3).dropLast())
            }
            var file = attribute("file")
            for (entity, meant) in [("&quot;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] { file = file.replacingOccurrences(of: entity, with: meant) }
            if let folder = folders.first(where: { file.hasPrefix($0) }) { file = String(file.dropFirst(folder.count)) }
            found.append(Example(place: "\(file):\(attribute("line"))", time: attribute("time"), name: attribute("name")))
        }
        return found
    }

    /// A number as awk writes one.
    static func figure(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(format: "%.6g", value)
    }

    private static func rows(_ kept: String) -> [(place: String, runs: [String])] {
        kept.split(separator: "\n").map { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            return (fields[0], fields.dropFirst().filter { !$0.isEmpty })
        }
    }

    /// Each timed place's figure from the kept times: the lower median of its runs, so a run on a loaded
    /// machine moves it little.
    static func figures(_ kept: String) -> [String: Double] {
        var figures: [String: Double] = [:]
        for row in rows(kept) where !row.runs.isEmpty {
            let runs = row.runs.map { Double($0) ?? 0 }.sorted()
            figures[row.place] = runs[(runs.count + 1) / 2 - 1]
        }
        return figures
    }

    /// The next kept times: for each place PLACES lists, this run's seconds first (a place's lines summed, as
    /// a loop makes several examples at one line), then its older runs, 5 in all. A place this run lacks
    /// keeps its older ones; one PLACES lacks is dropped.
    static func keep(_ kept: String, new: [(place: String, time: String)], places: [String]) -> String {
        let listed = Set(places)
        var now: [String: Double] = [:], old: [String: [String]] = [:], order: [String] = []
        for run in new where listed.contains(run.place) && !run.time.isEmpty {
            if now[run.place] == nil { order.append(run.place) }
            now[run.place, default: 0] += Double(run.time) ?? 0
        }
        for row in rows(kept) where listed.contains(row.place) && old[row.place] == nil {
            old[row.place] = row.runs
            if now[row.place] == nil { order.append(row.place) }
        }
        return order.compactMap { place in
            let runs = Array(((now[place].map { [figure($0)] } ?? []) + (old[place] ?? [])).prefix(5))
            return runs.isEmpty ? nil : ([place] + runs).joined(separator: "\t") + "\n"
        }.joined()
    }

    /// The places each of COUNT processes runs. A unit is a place, or a --together file kept whole. Timed
    /// units go longest first, each to the process with least so far; each untimed one to the next round.
    static func deal(_ places: [String], figures: [String: Double], together: [String], processes count: Int) -> [[String]] {
        var order: [String] = [], members: [String: [String]] = [:], time: [String: Double] = [:]
        let whole = Set(together)
        for place in places {
            let file = place.range(of: ":[0-9]+$", options: .regularExpression).map { String(place[..<$0.lowerBound]) } ?? place
            let unit = whole.contains(file) ? file : place
            if members[unit] == nil { order.append(unit) }
            if members[unit]?.contains(place) == true { continue }
            members[unit, default: []].append(place)
            if let figure = figures[place] { time[unit, default: 0] += figure }
        }
        let timed = order.enumerated().filter { time[$0.element] != nil }
            .sorted { time[$0.element]! == time[$1.element]! ? $0.offset < $1.offset : time[$0.element]! > time[$1.element]! }.map(\.element)
        var dealt = [[String]](repeating: [], count: count), load = [Double](repeating: 0, count: count), turn = 0
        for unit in timed {
            let to = load.indices.min { load[$0] < load[$1] }!
            load[to] += time[unit]!
            dealt[to] += members[unit]!
        }
        for unit in order where time[unit] == nil {
            dealt[turn] += members[unit]!
            turn = (turn + 1) % count
        }
        return dealt
    }

    /// Each place and name the processes ran too few times, or more than listed.
    static func mismatch(listed: [Example], ran: [Example]) -> (missing: [String], extra: [String]) {
        var want: [String: Int] = [:], got: [String: Int] = [:]
        for example in listed { want["\(example.place)  \(example.name)", default: 0] += 1 }
        for example in ran { got["\(example.place)  \(example.name)", default: 0] += 1 }
        func over(_ a: [String: Int], _ b: [String: Int]) -> [String] {
            a.keys.sorted().flatMap { key in Array(repeating: key, count: max(a[key]! - (b[key] ?? 0), 0)) }
        }
        return (over(want, got), over(got, want))
    }

    /// Every spec file under FOLDER/spec, by its path from FOLDER, in the order of its bytes.
    static func files(_ folder: String) -> [String] {
        var found: [String] = []
        func look(_ path: String) {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: "\(folder)/\(path)")) ?? [] {
                let inner = "\(path)/\(name)"
                var stats = stat()
                guard lstat("\(folder)/\(inner)", &stats) == 0 else { continue }
                if stats.st_mode & S_IFMT == S_IFDIR { look(inner) } else if name.hasSuffix("_spec.cr") { found.append(inner) }
            }
        }
        look("spec")
        return found.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    // MARK: - The run's folder

    /// The lock file held, whatever is at its path by now; "" where the system doesn't say.
    static func number(of lock: Lock) -> String { Processes.file(lock.descriptor).map { "\($0.device):\($0.inode)" } ?? "" }

    /// What a folder's OWNER file, a token and a lock's number, proves of it: that a run under the LOCK held now
    /// made it, and that it is the one a record's TOKEN is of. A number that isn't known proves neither.
    static func proved(_ owner: String, token: String, lock: String) -> (lock: Bool, its: Bool) {
        let lines = owner.split(separator: "\n", omittingEmptySubsequences: false)
        let held = !lock.isEmpty && lines.count > 1 && lines[1] == lock
        return (held, held && !token.isEmpty && lines[0] == token)
    }

    /// What is in it but its owner file goes first, so a removal cut short can be finished. What can't be
    /// removed stays, and stops nothing.
    static func remove(folder: String) {
        func gone(_ path: String) {
            var stats = stat()
            guard lstat(path, &stats) == 0 else { return }
            if stats.st_mode & S_IFMT == S_IFDIR {
                for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] { gone("\(path)/\(name)") }
                rmdir(path)
            } else {
                unlink(path)
            }
        }
        guard folder.hasPrefix("/"), folder.count > 1 else { return }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name != "owner" { gone("\(folder)/\(name)") }
        gone(folder)
    }

    // MARK: - Running

    var asked: Asked
    var kit: String
    var world: World
    var program = Limit.program

    private struct Stop: Error { let status: Int32 }
    private struct Interrupted: Error { let signal: Int32 }

    private func say(_ line: String) { ReleaseTools.put(line + "\n", to: 1) }
    private func warn(_ line: String) { ReleaseTools.put(line + "\n", to: 2) }
    private func refuse(_ why: String) -> Stop {
        warn("spec-split: \(why)")
        return Stop(status: 2)
    }
    private var folder: String { world.folder }
    private func text(_ path: String) -> String { (try? Data(contentsOf: URL(fileURLWithPath: world.path(path)))).map { RawText.decode(Bytes($0)) } ?? "" }
    private func put(_ text: String, _ path: String) { try? Data(RawText.encode(text)).write(to: URL(fileURLWithPath: world.path(path))) }

    func run() -> Int32 {
        do { return try split() }
        catch let stop as Stop { return stop.status }
        catch let interrupted as Interrupted { return end(by: interrupted.signal) }
        catch { return 2 }
    }

    private func split() throws -> Int32 {
        // Everything is checked before anything is built.
        let processes = asked.processes ?? String(ProcessInfo.processInfo.processorCount)
        guard !processes.isEmpty, processes.allSatisfy({ $0.isASCII && $0.isNumber }), processes.first != "0", let count = Int(processes), count < 10_000 else {
            throw refuse("the number of processes must be a whole number above 0, not '\(processes)'")
        }
        for target in asked.beside {
            if target.isEmpty || target.hasPrefix("-") || target.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) == nil {
                throw refuse("\"\(target)\" can't name a make target to build beside the specs")
            }
            if target == "spec-binary" { throw refuse("spec-binary names the build of the specs itself; build beside them under another target") }
        }
        let build = asked.build.hasSuffix("/") ? String(asked.build.dropLast()) : asked.build
        if build.isEmpty { throw refuse("the build folder can't be empty or /") }
        let check = world.environment["RK_CHECK_RUN"] ?? ""
        if asked.half == "--run-only" {
            // Never passed over: a caller who names one expects it built.
            if !asked.beside.isEmpty { throw refuse("--beside builds, and --run-only builds nothing: give it to --build-only") }
            if check.isEmpty { throw refuse("--run-only runs what this check's --build-only built, and RK_CHECK_RUN, which names the check, isn't set") }
        } else if Programs.find("crystal", path: world.environment["PATH"] ?? "/usr/bin:/bin") == nil {
            throw refuse("crystal isn't on PATH, so the specs can't be built")
        }
        var directory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: world.path("spec"), isDirectory: &directory) || !directory.boolValue {
            throw refuse("there's no spec folder in \(folder): run it from the folder that holds spec/")
        }
        func specs() throws -> [String] {
            let files = Self.files(folder)
            if files.isEmpty { throw refuse("spec/ in \(folder) holds no *_spec.cr file") }
            return files
        }
        var files = try specs()
        for file in asked.together where !files.contains(file) { throw refuse("--together names \(file), which isn't one of the spec files under spec/") }
        var root = ""
        if count != 1 {
            // Resolved, since specs compare paths as written: each process's TMPDIR is then its own real path.
            let tmp = asked.tmp ?? world.setting("TMPDIR") ?? "/tmp"
            guard let real = realpath(world.path(tmp), nil), FileManager.default.fileExists(atPath: String(cString: real), isDirectory: &directory), directory.boolValue else {
                throw refuse("the folder for each process's TMPDIR, \(tmp), isn't there")
            }
            root = String(cString: real)
            free(real)
            if root.hasSuffix("/") { root.removeLast() }
            // Crystal refuses a socket's path past 103 bytes, and a spec makes its socket in a folder of its
            // own under its TMPDIR, the longest seen 54 bytes past it. 64 leaves it some more.
            let longest = "\(root)/rks.XXXX/\(count - 1)/".utf8.count
            if longest + 64 > 103 {
                throw refuse("each process's TMPDIR under \(root) would be \(longest) bytes long, and a Unix socket's path is capped at 103, which leaves less than the 64 a spec is given for the folder and socket it makes there; give a shorter --tmpdir, such as /tmp")
            }
        }

        let binary = "\(build)/spec-all", logs = "\(build)/spec-split", durations = "\(logs)/durations.tsv"
        // The run's folder and its token, noted while the folder may be there.
        let record = "\(logs)/run-folder"
        try? FileManager.default.createDirectory(atPath: world.path(logs), withIntermediateDirectories: true)
        let lock: Lock
        // Named as it was given, from the folder this runs in.
        do { lock = try Lock("\(build)/.spec-split.lock", for: "spec run", say: Lock.say(world.environment)) }
        catch {
            warn((error as? Refusal)?.words ?? "couldn't lock \(build)/.spec-split.lock")
            throw Stop(status: 2)
        }
        defer { lock.letGo() }
        // The lock this run holds, by its own file: a copy, or one made since, is another.
        let here = Self.number(of: lock)
        // What a KILLed run left: its token proves the folder, and the number that it held this very lock.
        if FileManager.default.fileExists(atPath: world.path(record)) {
            let words = text(record).split(separator: "\n").first?.split(separator: " ", maxSplits: 1).map(String.init) ?? []
            if words.count == 2 {
                let proved = Self.proved(text("\(words[1])/owner"), token: words[0], lock: here)
                if proved.its { Self.remove(folder: words[1]) }
                // One that couldn't all be removed is proved by the number all the same: asked of no more.
                if proved.lock { unlink(world.path("\(words[1])/owner")) }
            }
        }
        // Again, since the files may have changed while it waited.
        files = try specs()
        // The check whose --build-only made the spec program, beside it.
        let stamp = "\(binary).run"
        var old = ((try? FileManager.default.contentsOfDirectory(atPath: world.path(logs))) ?? [])
            .filter { $0.hasPrefix("shard") || $0.hasPrefix("dry-run.") || $0 == "examples.xml" || $0 == "runner.out" }.map { "\(logs)/\($0)" } + [record]
        if asked.half == "--run-only" {
            // Asked under the lock: any build since would have taken the stamp with it.
            var stats = stat()
            guard stat(world.path(binary), &stats) == 0, stats.st_size > 0, text(stamp).split(separator: "\n").first.map(String.init) == check else {
                throw refuse("\(binary) isn't what this check's --build-only built, so no spec runs")
            }
        } else {
            // Gone first, so no spec runs on an older one.
            old += [binary, stamp]
        }
        old.forEach { unlink(world.path($0)) }

        // From here a signal is heard, so the run's folder goes however the run ends.
        let events = Events()
        events.listen([SIGINT, SIGTERM, SIGHUP])
        var made: String?
        /// The folder and then its record removed, by a program in a group of its own: a runner above KILLs
        /// this one's group soon after its TERM, and removing can take longer.
        func clean() {
            guard let folder = made else { return }
            made = nil
            if case .success(let pid) = Spawn.start([program, "spec-clean", folder, world.path(record)], environment: world.environment, place: .group) {
                _ = Spawn.ended(pid, wait: true)
            } else {
                Self.remove(folder: folder)
                unlink(world.path(record))
            }
        }
        defer { clean() }
        func heard() throws {
            if let signal = events.wait(0).signals.first {
                clean()
                throw Interrupted(signal: signal)
            }
        }
        var environment = world.environment

        func runner(_ environment: [String: String], quiet: String?) -> SideBySide {
            var run = SideBySide(logs: logs)
            (run.environment, run.folder) = (environment, folder)
            run.grace = SideBySide.grace(environment["RK_SIDE_BY_SIDE_GRACE"]).seconds
            if let quiet {
                // As another runner's job, this is KILLed that one's grace after its TERM, so these get none.
                if environment["RK_SIDE_BY_SIDE_GROUPS"]?.isEmpty == false { run.grace = 0 }
                let file = world.path(quiet)
                FileManager.default.createFile(atPath: file, contents: nil)
                run.say = { line in
                    guard let out = FileHandle(forWritingAtPath: file) else { return true }
                    out.seekToEndOfFile()
                    out.write(Data(RawText.encode(line)))
                    try? out.close()
                    return true
                }
            }
            return run
        }
        /// The jobs through the runner, its own lines in a file rather than shown, since what follows reports
        /// on each job; an interrupt's line is shown all the same.
        func quietly(_ jobs: [SideBySide.Job], _ environment: [String: String]) throws -> Int32 {
            let result = runner(environment, quiet: "\(logs)/runner.out").run(jobs)
            if let signal = result.interrupted {
                text("\(logs)/runner.out").split(separator: "\n").filter { $0.hasPrefix("Interrupted") }.forEach { warn(String($0)) }
                clean()
                throw Interrupted(signal: signal)
            }
            if result.status > 1 {
                ReleaseTools.put(text("\(logs)/runner.out"), to: 1)
                throw Stop(status: result.status)
            }
            return result.status
        }

        // The builds, side by side. Crystal gets clean-env's short list: with --no-codegen in CRYSTAL_OPTS it
        // passes and writes nothing. PWD too, since it names each spec by the folder PWD gives. The kit's
        // spec-times.cr goes last: first, its require of "spec" would have what the app's files do at exit run
        // before the specs rather than after.
        if asked.half != "--run-only" {
            var line = "==> Building the specs (\(files.count) files) into \(binary)"
            if !asked.beside.isEmpty { line += ", beside make \(asked.beside.joined(separator: " "))" }
            say(line)
            var building = environment
            building["CRYSTAL_OPTS"] = nil
            let cache = world.setting("CRYSTAL_CACHE_DIR").map { ["CRYSTAL_CACHE_DIR=\($0)"] } ?? []
            let crystal = [program, "spec-build", world.path(binary), "\(kit)/bin/clean-env", "PWD=\(folder)"] + cache
                + ["crystal", "build", "-o", binary] + files + ["\(kit)/scripts/spec-times.cr"]
            let jobs = [SideBySide.Job(name: "spec-binary", command: crystal, holding: [(lock.descriptor, 8)])]
                + asked.beside.map { SideBySide.Job(name: $0, command: [program, "spec-held", "make", "--no-print-directory", $0], holding: [(lock.descriptor, 8)]) }
            var run = runner(building, quiet: nil)
            run.stopOnFailure = true
            let result = run.run(jobs)
            if let signal = result.interrupted { throw Interrupted(signal: signal) }
            if result.status != 0 { return result.status }
        }
        if asked.half == "--build-only" {
            put("\(check)\n", stamp)
            return 0
        }
        try heard()

        // Every example, without running one: a dry run, through the runner, so an interrupt stops it. Split,
        // it runs with the run's shared folder, and SPEC_SPLIT, Crystal's own slicing, is no process's. One
        // process lists with the caller's own environment, as its plain run then runs.
        var dry = SideBySide.Job(name: "dry-run", command: [program, "spec-held", world.path(binary), "--dry-run", "--junit_output", "\(logs)/examples.xml"],
                                 holding: [(lock.descriptor, 8)])
        if count != 1 {
            var template = Array("\(root)/rks.XXXX".utf8CString)
            guard let folder = mkdtemp(&template) else { throw refuse("a folder couldn't be made under \(root)") }
            made = String(cString: folder)
            let token = "\(getpid())-\(UInt32.random(in: 0...UInt32.max))"
            put("\(token)\n\(here)\n", "\(made!)/owner")
            put("\(token) \(made!)\n", record)
            for name in ["list", "shared"] { mkdir("\(made!)/\(name)", 0o700) }
            environment["RK_SPEC_SHARED_DIR"] = "\(made!)/shared"
            environment["SPEC_SPLIT"] = nil
            dry.environment = ["TMPDIR": "\(made!)/list/"]
        }
        if try quietly([dry], environment) != 0 {
            let code = text("\(logs)/dry-run.status").split(separator: " ").first.map(String.init) ?? "?"
            warn("spec-split: the dry run listing the examples exited \(code); the end of its output (\(logs)/dry-run.log):")
            text("\(logs)/dry-run.log").split(separator: "\n", omittingEmptySubsequences: false).dropLast().suffix(40).forEach { warn(String($0)) }
            return 1
        }
        var folders = [folder + "/"]
        if let real = realpath(folder, nil) {
            folders.insert(String(cString: real) + "/", at: 0)
            free(real)
        }
        let listed = Self.examples(text("\(logs)/examples.xml"), folders: folders)
        if listed.isEmpty {
            warn("spec-split: the dry run listed no examples (\(logs)/examples.xml)")
            return 1
        }
        try heard()

        if count == 1 {
            say("==> Running the specs as one process: \(binary)")
            // The specs run in this process, which gives the lock up, so that nothing they leave running holds
            // it: a program beside it keeps it until this one ends.
            let null = open("/dev/null", O_WRONLY | O_CLOEXEC)
            defer { close(null) }
            if case .failure(let failure) = Spawn.start([program, "lock-holder", "\(getpid())"], environment: world.environment, place: .here,
                                                        out: null, also: [(lock.descriptor, 8)]) {
                throw refuse("the lock couldn't be held for the specs: \(failure.words)")
            }
            for number in [SIGINT, SIGTERM, SIGHUP] { signal(number, SIG_DFL) }
            let words = [strdup(binary), nil]
            execv(world.path(binary), words)
            warn("spec-split: \(binary): \(String(cString: strerror(errno)))")
            return 126
        }

        let places = listed.map(\.place)
        let dealt = Self.deal(places, figures: Self.figures(text(durations)), together: asked.together, processes: count)
        let names = (0..<count).map { "shard\($0)" }
        var jobs: [SideBySide.Job] = []
        for (index, shard) in dealt.enumerated() {
            mkdir("\(made!)/\(index)", 0o700)
            put(shard.map { $0 + "\n" }.joined(), "\(made!)/\(index).places")
            jobs.append(.init(name: names[index], command: [program, "spec-shard", "\(made!)/\(index).places", world.path(binary), "\(logs)/shard\(index).xml"],
                              environment: ["TMPDIR": "\(made!)/\(index)/"], holding: [(lock.descriptor, 8)]))
        }
        say("==> Running \(listed.count) examples as \(count) processes side by side")
        let started = Int(time(nil))
        _ = try quietly(jobs, environment)

        let ran = (0..<count).flatMap { Self.examples(text("\(logs)/shard\($0).xml"), folders: folders) }
        let mismatch = Self.mismatch(listed: listed, ran: ran)
        // A line for each process, then, for each that failed, its failures.
        var failed = false, codes: [String] = []
        for index in 0..<count {
            let status = text("\(logs)/shard\(index).status").split { $0 == " " || $0 == "\n" }.map(String.init)
            let code = status.first ?? "?", seconds = status.count > 1 ? status[1] : "?"
            codes.append(code)
            // The last line that counts examples, a last one with no line break too.
            var summary = text("\(logs)/shard\(index).log").split(separator: "\n")
                .last { $0.range(of: "^[0-9]+ examples, ", options: .regularExpression) != nil }.map(String.init) ?? ""
            if !summary.isEmpty {
                if summary.hasSuffix(", 0 pending") { summary.removeLast(11) }
                if let none = summary.range(of: ", 0 errors") { summary.removeSubrange(none) }
                say("shard \(index): \(summary), \(seconds) s")
            } else {
                say("shard \(index): no summary (exit \(code)), \(seconds) s")
            }
            if code != "0" || summary.isEmpty { failed = true }
        }
        for index in 0..<count where codes[index] != "0" {
            say("")
            say("== shard \(index) failed (exit \(codes[index])); \(logs)/shard\(index).log has its whole output")
            let lines = text("\(logs)/shard\(index).log").split(separator: "\n", omittingEmptySubsequences: false).dropLast().map(String.init)
            if let first = lines.firstIndex(where: { $0.hasPrefix("Failures:") }) { lines[first...].forEach(say) }
            else { lines.suffix(40).forEach(say) }
        }
        say("\(ran.count) examples in \(count) processes, \(Int(time(nil)) - started) s")

        // Only a clean run's times join the kept ones: a failed example, or a process that died or was
        // stopped, timed the failure, and a run that missed an example would drop its times.
        if !failed, mismatch.missing.isEmpty, mismatch.extra.isEmpty {
            put(Self.keep(text(durations), new: ran.map { ($0.place, $0.time) }, places: places), "\(durations).new")
            rename(world.path("\(durations).new"), world.path(durations))
        } else {
            say("spec-split: this run's times aren't kept; the next run deals by the last clean runs'")
        }
        try heard()
        if ran.isEmpty {
            warn("spec-split: no process ran an example")
            return 1
        }
        if !mismatch.missing.isEmpty || !mismatch.extra.isEmpty {
            warn("spec-split: the processes didn't run every listed example exactly once: \(mismatch.missing.count) of the \(listed.count) listed didn't run, and \(mismatch.extra.count) ran more than once or weren't listed")
            mismatch.missing.prefix(10).forEach { warn("    didn't run: \($0)") }
            mismatch.extra.prefix(10).forEach { warn("    ran again: \($0)") }
            if mismatch.missing.count > 10 { warn("    ... and \(mismatch.missing.count - 10) more that didn't run") }
            if mismatch.extra.count > 10 { warn("    ... and \(mismatch.extra.count - 10) more that ran again") }
            return 1
        }
        clean()
        try heard()
        return failed ? 1 : 0
    }

    // MARK: - Its jobs

    /// `BINARY COMMAND...`: the build of the spec program, which has to have written one.
    static func build(_ words: [String], _ world: World) -> Int32 {
        // Its compiler stays in this job's group, which a stop of the run reaches.
        guard words.count > 1, case .success(let pid) = Spawn.start(Array(words.dropFirst()), environment: world.environment, place: .here) else { return 127 }
        let status = Spawn.ended(pid, wait: true) ?? 1
        if status != 0 { return status }
        var stats = stat()
        guard stat(words[0], &stats) == 0, stats.st_size > 0 else {
            ReleaseTools.put("crystal passed but wrote no spec program\n", to: 1)
            return 1
        }
        return 0
    }

    /// A command run while this holds the lock, which the command itself isn't given: so the lock stands while
    /// a run that was killed still has jobs going, and nothing a spec leaves running holds it.
    static func held(_ words: [String], _ world: World) -> Int32 {
        Descriptors.mine(8)
        switch Spawn.start(words, environment: world.environment, place: .here) {
        case .failure(let failure):
            ReleaseTools.put(failure.words + "\n", to: 1)
            return 126
        case .success(let pid): return Spawn.ended(pid, wait: true) ?? 1
        }
    }

    /// `PLACES BINARY REPORT`: one process, its places each a --location. One dealt nothing says so and passes.
    static func shard(_ words: [String], _ world: World) -> Int32 {
        guard words.count == 3, let text = try? String(contentsOfFile: words[0], encoding: .utf8) else { return 2 }
        let places = text.split(separator: "\n").map(String.init)
        if places.isEmpty {
            ReleaseTools.put("0 examples, 0 failures, 0 errors, 0 pending (none dealt)\n", to: 1)
            return 0
        }
        return held([words[1], "--junit_output", words[2]] + places.flatMap { ["--location", $0] }, world)
    }

    /// `PID`: holds what it was started with, the lock, until PID has ended.
    static func hold(_ words: [String]) -> Int32 {
        guard let pid = words.first.flatMap({ pid_t($0) }) else { return 2 }
        let events = Events()
        if events.watch(process: pid) {
            while !events.wait(60).ended.keys.contains(pid) {}
        }
        return 0
    }
}
