import Foundation

/// What approves a release, in ReleaseKit's words (README.md, "Words that name the app"): whether the
/// words a person gave name the app, who may release with none, and what bin/release says of both.
enum Approval {
    /// The app's names, as its settings give them.
    struct App {
        var display = "", tool = "", names = "", others = ""
        /// RK_APPROVAL_NAMES, or without it RK_DISPLAY_NAME and RK_TOOL, in that order.
        var all: [String] { names.isEmpty ? AppWords.names([display, tool]) : AppWords.names(list: names) }
        /// Of them, the one messages give.
        var first: String { all.first.flatMap { $0.split(separator: "\n").first }.map(String.init) ?? "the app" }
        func reads(_ words: String) -> AppWords {
            AppWords(words, names: all.flatMap { $0.split(separator: "\n").map(String.init) }, others: AppWords.names(list: others))
        }
    }

    private static func refused(_ words: String, status: Int32 = 1) -> Outcome { Outcome(status: status, err: "bin/release: \(words)\n") }

    /// Whether the whole message approving a release and the words quoted from it both name the app.
    static func named(_ app: App, message: String, quoted: String, what: String) -> Outcome {
        let name = app.first
        guard !app.all.isEmpty else {
            return refused("couldn't tell whether \(what) and the quoted words name \(name): RK_APPROVAL_NAMES, or RK_DISPLAY_NAME and RK_TOOL without it, name nothing for words to name.", status: 2)
        }
        let whole = app.reads(message)
        let again = "so it approves no release of \(name): ask again for approval in words that name \(name)"
        let alone = "\(again) alone, such as \"release \(name)\", from whoever approves it."
        switch whole.answer {
        case .names: break
        case .no: return refused("\(what) doesn't name \(name) as a word of its own, \(again).")
        case .other(let other): return refused("\(what) names \(other), another app, not \(name), \(again).")
        case .maybe(let other): return refused("\(what) may mean \(other), another app, and not \(name), \(alone)")
        case .denied: return refused("\(what) says no to \(name), \(alone)")
        }
        let example = whole.example
        let quote = ": quote the words that name \(name)\(example.isEmpty ? "" : ", e.g. \"\(example)\""), with no need to ask again."
        switch app.reads(quoted).answer {
        case .names: return Outcome(status: 0)
        case .no: return refused("the quoted words don't name \(name) as a word of its own, though \(what) does\(quote)")
        case .other(let other): return refused("the quoted words name \(other), another app, not \(name), though \(what) names \(name)\(quote)")
        case .maybe(let other): return refused("the quoted words may mean \(other), another app, and not \(name), though \(what) names \(name)\(quote)")
        case .denied: return refused("the quoted words say no to \(name), though \(what) names \(name)\(quote)")
        }
    }

    /// One text alone, or the form that took one: which texts to hold was then left to the app.
    static func oneText(_ app: App) -> Outcome {
        refused("the approval check gave one text to hold to naming \(app.first), where it takes two: the whole message and the words quoted from it.\n  rk_approve: call rk_refuse_unless_named MESSAGE QUOTED [WHAT], with an answered question as both.", status: 2)
    }
    static func oldForm(_ app: App) -> Outcome {
        refused("the approval check holds a single text to naming \(app.first), which this ReleaseKit refuses: the whole message and the words quoted from it must both name it.\n  rk_approve: call rk_refuse_unless_named MESSAGE QUOTED [WHAT] in place of rk_words_name_app and rk_refuse_unnamed.", status: 2)
    }

    /// Whether a release that no option relays an approval for goes on: never one in an agent's shell.
    static func unrelayed(dryRun: Bool, app: String, forms: String, agent: Bool, keySource: String) -> Outcome {
        guard !dryRun, agent else { return Outcome(status: 0) }
        return refused("a release of \(app) goes only on its approver's word, and no agent runs it without that word. Run bin/release --dry-run, which needs none, and show what it prints.\nOn that word, an agent runs it relayed: bin/release \(forms) (bin/release --help)."
            + (keySource.isEmpty ? "" : "\n\(keySource)"))
    }

    /// A release nothing else approves: on a yes typed at the terminal it runs in, which ASK shows a line
    /// on and reads one from, and never in an agent's shell.
    static func confirmed(dryRun: Bool, app: String, version: String, agent: Bool, ask: ((String) -> String)?) -> Outcome {
        if dryRun { return Outcome(status: 0) }
        if agent {
            return refused("a release of \(app) goes only on its approver's word, and with no approval source nothing can take that word from an agent. Run bin/release --dry-run, which needs none, and show what it prints.")
        }
        guard let ask else {
            return refused("with no approval source, a release of \(app) goes on only on a yes typed at a terminal, and there's none here. Run it from a terminal, or run bin/release --dry-run, which needs none.")
        }
        let answer = ask("Release \(app) \(version)? With no approval source, it goes on your word alone. Type yes to release it: ")
        if answer.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "yes" { return Outcome(status: 0) }
        return refused("not approved, as only yes releases \(app); nothing was tagged or published.")
    }

    /// What bin/release --help says of who releases.
    static func help(app: String, forms: String, keySource: String) -> String {
        """
        A release of \(app) goes only on its approver's word, which must name \(app):
        the whole message and the words quoted from it. An agent runs bin/release
        only relayed, saying how that word reached it:

        \(lines(forms))

        bin/release can't tell who runs it, so that word, as the approval check
        reads it, is the gate. A dry run needs no word.

        """ + (keySource.isEmpty ? "" : "\n\(keySource)\n")
    }
    /// "  bin/release FORMS", wrapped between words within 80 bytes, each further line under the first word.
    static func lines(_ forms: String) -> String {
        let lead = "  bin/release", pad = String(repeating: " ", count: lead.count)
        var lines = [lead]
        for word in forms.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }) {
            let line = lines[lines.count - 1]
            if line != lead, line != pad, line.utf8.count + 1 + word.utf8.count > 80 { lines.append(pad) }
            lines[lines.count - 1] += " \(word)"
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Its subcommand

    /// What scripts/approval.sh asks. The words approving a release come on its input, each ended by a NUL,
    /// the last of them "end": an argument can be read by any program here.
    static func run(_ arguments: [String], _ world: World, terminal: ((String) -> String)?) -> Outcome {
        let agent = world.setting("CLAUDECODE") != nil, rest = Array(arguments.dropFirst())
        switch (arguments.first, rest.count) {
        case ("words", 0):
            guard var given = world.input()?.split(separator: 0, omittingEmptySubsequences: false).map({ String(decoding: $0, as: UTF8.self) }),
                  given.count >= 6, given.removeLast().isEmpty, given.removeLast() == "end" else {
                return refused("the approval check's words couldn't be read, so they approve nothing.", status: 2)
            }
            let app = App(display: given[0], tool: given[1], names: given[2], others: given[3])
            let texts = given.dropFirst(4)
            func lines(_ names: [String]) -> Outcome { Outcome(status: 0, out: names.map { $0 + "\n" }.joined()) }
            switch texts.first {
            case "names": return lines(app.all)
            case "others": return lines(AppWords.names(list: app.others))
            case "lines": return lines(AppWords.names(Array(texts.dropFirst())))
            case "old form": return oldForm(app)
            case "texts": break
            default: return refused("the approval check couldn't be asked, so nothing is approved.", status: 2)
            }
            guard texts.count >= 3 else { return oneText(app) }
            let what = texts.count > 3 ? texts[7] : ""
            return named(app, message: texts[5], quoted: texts[6], what: what.isEmpty ? "the approving message" : what)
        case ("unrelayed", 4): return unrelayed(dryRun: rest[0] == "true", app: rest[1], forms: rest[2], agent: agent, keySource: rest[3])
        case ("confirm", 3): return confirmed(dryRun: rest[0] == "true", app: rest[1], version: rest[2], agent: agent, ask: terminal)
        case ("help", 3): return Outcome(status: 0, out: help(app: rest[0], forms: rest[1], keySource: rest[2]))
        default: return refused("the approval check couldn't be asked, so nothing is approved.", status: 2)
        }
    }

    /// The terminal the program is started at, if it is at one: shows a line and reads what is typed, which is
    /// nothing until Return ends it.
    static var terminal: ((String) -> String)? {
        guard isatty(0) == 1 else { return nil }
        return { prompt in
            _ = RawText.encode(prompt).withUnsafeBytes { write(2, $0.baseAddress!, $0.count) }
            let typed = readLine(strippingNewline: false) ?? ""
            return typed.unicodeScalars.last == "\n" ? typed : ""
        }
    }
}
