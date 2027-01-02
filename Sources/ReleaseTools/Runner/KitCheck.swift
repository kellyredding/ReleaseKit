import Darwin

/// `bin/kit-check [NAME=VALUE]...`: ReleaseKit's own whole check, on the clock every app's is
/// (MAINTAINING.md, "Running the checks"): two-stage over one build, `swift build --build-tests`, then the
/// tests, `swift test --skip-build`. Each swift runs behind bin/clean-env, which is given the settings named.
enum KitCheck {
    static let settings = "RKKC_SETTINGS"

    /// The run asked for, or why there is none.
    static func plan(_ words: [String], _ environment: [String: String]) -> Swift.Result<TwoStage.Asked, Refusal> {
        // Asking every kept answer again is run by hand, with no clock, wherever it was set: dropped in
        // silence, a release would take it for done.
        let noClock = Refusal("kit-check: RKT_ANSWERS_AGAIN has no place on a clock. Run, by hand: bin/clean-env RKT_ANSWERS_AGAIN=1 RKT_ONLY_SPEC=SPEC,... swift test --filter ScriptsTests/testEveryScriptSpecAndCheckRunsSideBySide")
        if environment["RKT_ANSWERS_AGAIN"]?.isEmpty == false { return .failure(noClock) }
        // One set before the script never reaches swift, so the run would be another than the one asked for.
        for name in ["RKT_ONLY_SPEC", "RKT_QUICK"] where environment[name]?.isEmpty == false {
            return .failure(Refusal("kit-check: give \(name) after the script, as bin/kit-check \(name)=..."))
        }
        var asked = TwoStage.Asked(with: ["bin/kit-check", "--job"], builds: ["build"], tests: ["tests"])
        for word in words {
            guard word.range(of: "^[A-Za-z_][A-Za-z0-9_]*=", options: .regularExpression) != nil else { return .failure(Refusal("usage: kit-check [NAME=VALUE]...")) }
            let value = word.drop { $0 != "=" }.dropFirst()
            if word.hasPrefix("RKT_ANSWERS_AGAIN="), !value.isEmpty { return .failure(noClock) }
            if word.hasPrefix("RKT_ONLY_SPEC="), !value.isEmpty { asked.left.append("the other specs|RKT_ONLY_SPEC names only some") }
            if word == "RKT_QUICK=1" { asked.left.append("unchanged specs|RKT_QUICK leaves out what passed on the same inputs") }
        }
        return .success(asked)
    }

    /// The command of one of the two jobs. The build is held by test-limit too, with no limit: SwiftPM starts
    /// compilers in process groups of their own, which a stop of the job's group alone would leave running.
    static func job(_ name: String, _ environment: [String: String]) -> [String]? {
        let given = (environment[settings] ?? "").split(separator: "\n").map(String.init)
        switch name {
        case "build": return ["bin/test-limit", "--", "bin/clean-env"] + given + ["swift", "build", "--build-tests"]
        // RK_TESTS_FILE is two-stage's: ScriptsTests writes each job's seconds there.
        case "tests": return ["bin/clean-env"] + given + ["RK_TESTS_FILE=\(environment["RK_TESTS_FILE"] ?? "")", "swift", "test", "--skip-build"]
        default: return nil
        }
    }

    /// WORDS are the kit's folder, then the script's.
    static func command(_ words: [String], _ world: World) -> Int32 {
        guard let kit = words.first, chdir(kit) == 0 else { return 2 }
        let words = Array(words.dropFirst())
        if words.first == "--job" {
            let name = words.count > 1 ? words[1] : ""
            guard let command = job(name, world.environment) else {
                put("kit-check: no job of this name: \(name)\n", to: 2)
                return 2
            }
            let arguments = command.map { strdup($0) } + [nil]
            execv(command[0], arguments)
            put("kit-check: \(command[0]) couldn't be started: \(String(cString: strerror(errno)))\n", to: 2)
            return 2
        }
        switch plan(words, world.environment) {
        case .failure(let refusal):
            put(refusal.words + "\n", to: 2)
            return 2
        case .success(let asked):
            var world = world
            world.folder = kit
            world.environment[settings] = words.joined(separator: "\n")
            return TwoStage(asked: asked, world: world).run()
        }
    }
}
