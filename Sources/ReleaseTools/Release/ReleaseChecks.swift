import Foundation

extension Release.Checks {
    /// The app's own make, in the environment its gates get, and the records they left.
    static func real(_ shell: AppHalf, kit: String, root: String, _ world: World) -> Release.Checks {
        var asking = world
        asking.program = { words, _ in try? shell.answer(words, world) }
        let questions = GateQuestions(root: root, world: asking), store = GateStore(home: world.environment["HOME"])
        func clean() -> GateTree? { GateTree.clean(world.git(root, [:])) }
        return Release.Checks(
            narrowed: {
                do { return try questions.why() } catch is Refusal {
                    throw Stop("make couldn't be asked whether the checks would run as their Makefile says; nothing was packaged.")
                }
            },
            listed: {
                do { return try questions.lists() } catch let refusal as Refusal {
                    throw Stop("make couldn't say which gates a full check holds, so nothing was packaged or signed. make releasekit-gate-lists says why, and is ReleaseKit's (vendor/ReleaseKit/releasekit.mk):\n\(refusal.words)")
                }
            },
            records: {
                let toolchain = try shell.answer(["\(root)/bin/package", "--toolchain"], world)
                let said = toolchain.status == 0 ? RawText.decode(toolchain.out).trimmingCharacters(in: .newlines) : ""
                guard let tree = clean(), !said.isEmpty else { return { _, _, _ in nil } }
                let now = GateNow(at: tree, kit: GateNow.kit("\(kit)/scripts"), toolchain: said)
                return { gate, since, full in store.trusted(gate, now, since: since, full: full) }
            },
            // Each to its end, so one run says all that is wrong.
            run: { gates, logs in
                try AppJobs.run(gates.map { ($0, ["make", "--no-print-directory", $0]) }, logs: logs, stopOnFailure: false, shell, world).status == 0
            },
            // A store that can't be written only has the next release check again.
            watch: { if let tree = clean() { try? store.watch(tree) } },
            began: { gate in clean().map { store.began(gate, $0) } ?? .infinity })
    }
}

extension AppShell {
    /// A program run in a shell of its own, as the app's scripts would: how it ended and all it said.
    func answer(_ words: [String], _ world: World) throws -> Answer {
        let folder = try Scratch.folder("releasekit-answer", world.environment)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let status = try run(words[0], Array(words.dropFirst()), .aside, input: .nothing, output: .file("\(folder)/out"), errors: .file("\(folder)/said"))
        guard let out = try? Files.read("\(folder)/out"), let said = try? Files.read("\(folder)/said") else { throw Stop("what \(words[0]) said couldn't be read, so nothing was tagged or published.") }
        return Answer(status: status, out: out, said: said)
    }
}
