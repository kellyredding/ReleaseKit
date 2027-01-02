import Darwin
import Foundation

/// What a make was told that changes what a gate runs, in plain words; nil when nothing was.
enum MakeTold {
    private static let variable = "make was given a variable on its command line"
    static let unfound = "the make that ran it couldn't be found"

    /// One make option's change.
    private static func option(_ name: String) -> String {
        switch name {
        case "i", "ignore-errors": "make was told to ignore failing commands"
        case "e", "environment-overrides": "make was told to let the environment override the Makefile"
        case "o", "W", "old-file", "assume-old", "what-if", "new-file", "assume-new": "make was told to take some targets as up to date or as changed"
        case "f", "file", "makefile": "make was told which makefile to read"
        default: notRunning
        }
    }
    static let notRunning = "make was told not to run its commands"

    private static let long = ["ignore-errors", "environment-overrides", "old-file", "assume-old", "what-if", "new-file", "assume-new", "file", "makefile",
                               "just-print", "dry-run", "recon", "touch", "question"]

    /// WORDS as a command line holds them, or as MAKEFLAGS does, whose first word without its "-" is short
    /// options, as make writes them, or else a variable. -k is let through: MEASURED (GNU Make 3.81), under it
    /// a failing line still ends its recipe, and a target whose prerequisite failed never runs its own.
    static func why(_ words: [String], flags: Bool) -> String? {
        var at = 0
        while at < words.count {
            var word = words[at]
            at += 1
            if at == 1, flags, !word.hasPrefix("-"), !word.contains("=") { word = "-" + word }
            if word == "--" { return words[at...].contains { $0.contains("=") } ? variable : nil }
            if word.hasPrefix("--") {
                let name = String(word.dropFirst(2).prefix { $0 != "=" })
                // Make takes any long option by an unambiguous start of its name.
                if !name.isEmpty, let whole = long.first(where: { $0.hasPrefix(name) }) { return option(whole) }
                if !word.contains("="), ["directory", "include-dir"].contains(where: { $0.hasPrefix(name) }) { at += 1 }
            } else if word.hasPrefix("-"), word != "-" {
                let letters = Array(word.dropFirst())
                letters: for (index, letter) in letters.enumerated() {
                    if "ienqtofW".contains(letter) { return option(String(letter)) }
                    // The rest of the word, or the next word, is the option's own.
                    if "CI".contains(letter) { if index == letters.count - 1 { at += 1 }; break letters }
                    if "jlO".contains(letter) { break letters }
                }
            } else if word.contains("=") { return variable }
        }
        return nil
    }

    /// Why the make that runs PROCESS may not run all of a gate as its Makefile says. Read from MAKEFLAGS,
    /// which holds what every make above it was told but -f, -o and -W, and from the top-level make's own
    /// command line, which holds those: the MAKELEVEL-th make up the chain of parents, as each make below it
    /// counts one. Without that make, its place can't be told. RK_GATE_GIVEN, which releasekit.mk hands on,
    /// names the variables where full-check took MAKEFLAGS off.
    static func why(_ environment: [String: String], process: pid_t, _ system: System) -> String? {
        if let why = why(Names.words(environment["MAKEFLAGS"]), flags: true) { return why }
        if environment["RK_GATE_GIVEN"]?.isEmpty == false { return variable }
        guard let level = Int(environment["MAKELEVEL"] ?? ""), level > 0 else { return unfound }
        var found = 0, at = process, seen: Set<pid_t> = []
        while true {
            guard at > 1, seen.insert(at).inserted, case .there(let this) = system.one(at) else { return unfound }
            if ["make", "gmake", "gnumake"].contains(this.name) { found += 1 }
            if found == level { break }
            at = this.parent
        }
        guard let words = system.arguments(at), !words.isEmpty else { return unfound }
        return why(Array(words.dropFirst()), flags: false)
    }

    /// "A", "A and B", "A, B and C".
    static func named(_ names: [String]) -> String {
        names.count < 2 ? names.joined() : "\(names.dropLast().joined(separator: ", ")) and \(names.last!)"
    }

    /// The variables the app's gates read that were set in the first make's environment. releasekit.mk works
    /// it out from make's own $(origin) of each, so one the Makefile sets itself isn't named.
    static func outside(_ environment: [String: String]) -> [String] { Names.words(environment["RK_GATE_ENVIRONMENT"]) }

    /// Why the gate that just ran is recorded for no one.
    static func unrecorded(_ environment: [String: String], process: pid_t, _ system: System) -> String? {
        if let why = why(environment, process: process, system) { return why }
        let names = outside(environment)
        return names.isEmpty ? nil : "\(named(names)) \(names.count == 1 ? "was" : "were") set in its environment"
    }

    /// Why a gate make runs here and now wouldn't run as its Makefile says, for a core about to run one, and
    /// what to change, by the same reasons.
    static func core(_ environment: [String: String], process: pid_t, _ system: System) -> (why: String, change: String)? {
        if let why = why(Names.words(environment["MAKEFLAGS"]), flags: true) { return (why, "Unset MAKEFLAGS") }
        if let why = why(environment, process: process, system) { return (why, "Run it from a shell rather than from inside a make") }
        let names = named(outside(environment))
        return names.isEmpty ? nil : ("\(names) \(outside(environment).count == 1 ? "is" : "are") set in the environment", "Unset \(names)")
    }
}

/// What a core asks the app's make about its gates, in the app's root, through releasekit.mk.
struct GateQuestions {
    let root: String, world: World

    /// A file make writes its answer in, holding BEFORE until it does: whether make passed, and what is there.
    private func ask(_ target: String, as name: String, without: [String], before: String) throws -> (passed: Bool, text: String, said: String) {
        var template = Array("\(world.setting("TMPDIR") ?? "/tmp")/releasekit-gate.XXXXXX".utf8CString)
        let file = mkstemp(&template), path = String(cString: template)
        guard file >= 0 else { throw Refusal("make couldn't be asked") }
        close(file)
        defer { unlink(path) }
        guard (try? before.write(toFile: path, atomically: false, encoding: .utf8)) != nil,
              let answer = world.program(["/usr/bin/env"] + without.flatMap { ["-u", $0] } + ["\(name)=\(path)", "make", "--no-print-directory", "-s", target], root),
              let text = try? Files.read(path) else { throw Refusal("make couldn't be asked") }
        return (answer.status == 0, RawText.decode(text), RawText.decode(answer.out + answer.said))
    }

    /// Why a gate make ran here and now wouldn't run as the Makefile says, and what to change, as "WHY.
    /// CHANGE"; nil when it would. Asks releasekit-gate-why, which reads make's options and RK_GATE_VARIABLES
    /// as a gate's last line does. What it says stands whatever make exits with: under -q, always 1. A make
    /// that ends well without running that target would pass every gate unrun too (v in MAKEFLAGS prints its
    /// version and stops), so that is a why; one that fails without running it is a Makefile that has none,
    /// while one that fails having emptied the file ran it, and it couldn't answer.
    func why() throws -> String? {
        let unrun = "make ran nothing when asked how it would run them"
        let asked = try ask("releasekit-gate-why", as: "RK_GATE_WHY", without: [], before: "\(unrun)\nUnset MAKEFLAGS\n")
        let lines = asked.text.components(separatedBy: "\n")
        if lines[0].isEmpty { return asked.passed ? nil : "make couldn't say how it would run them. Run make releasekit-gate-why to see why" }
        if lines[0] == unrun, !asked.passed { return nil }
        return "\(lines[0]). \(lines.count > 1 ? lines[1] : "")"
    }

    /// The gates the app's Makefile gives lists, which a full check holds; none is an answer too, once make
    /// has given it to its end. Asked with none of the shell's options to make, as make full-check is run
    /// after it. What can't be had is a Refusal with what make said.
    func lists() throws -> [String] {
        let asked = try ask("releasekit-gate-lists", as: "RK_GATE_LISTS", without: ["MAKEFLAGS", "MFLAGS"], before: "")
        let lines = asked.text.components(separatedBy: "\n"), gates = Names.words(lines[0])
        guard asked.passed, lines.count > 1, lines[1] == "that is all", gates.allSatisfy(GateRecord.isName) else { throw Refusal(asked.said) }
        return gates
    }
}
