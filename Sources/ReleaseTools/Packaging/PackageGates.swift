import Foundation

/// The app's package gates held to their records (README.md, "A gate's record"): which passed on this very tree, and
/// which are left to run.
struct PackageGates {
    var trusted: [(commit: String, target: String)] = []
    var left: [String] = []
    /// Whether this machine's toolchain could be read: where it couldn't, no record is trusted or written.
    var hasToolchain = true

    /// NOW is nil on a tree with changes, which trusts none, and only a record written since SINCE counts.
    init(_ gates: [String], now: GateNow?, since: Int, store: GateStore) {
        hasToolchain = now?.toolchain.isEmpty != true
        for gate in gates {
            if let now, let commit = store.trusted(gate, now, since: since) { trusted.append((commit, "make \(gate)")) } else { left.append(gate) }
        }
    }
}

/// A check of the app's own that its build runs, held to a gate's record as a package gate is:
/// `releasekit package-check asks|passed KIT ROOT TOOLS SINCE NAME [HEAD]`, asked by rk_gate_check in
/// scripts/package-core.sh, which runs the check itself. It is trusted by commit, never by the tree alone: the
/// app's Makefile, which names what reads more than the tree (RK_GATE_BY_COMMIT), isn't read here.
///
/// asks prints "trusted", having said so, or the clean tree the check is about to run on, or nothing for one with
/// changes; passed writes the record where the tree is still that one.
enum BuildCheck {
    static func command(_ words: [String], _ world: World) -> Int32 {
        guard words.count >= 6, let since = Int(words[4]) else { return 2 }
        func say(_ text: String) { Command.write("==> \(text)\n", to: 3) }
        let (root, name, store) = (words[2], words[5], GateStore(home: world.environment["HOME"]))
        guard let at = GateTree.clean(world.git(root, [:])) else { return 0 }
        let now = GateNow(at: at, kit: GateNow.kit("\(words[1])/scripts"), toolchain: Toolchain.lines(tools: Names.words(words[3]), world))
        if words[0] == "asks" {
            if let commit = store.trusted(name, now, since: since) {
                GateWords.trusted([(commit, name)]).forEach(say)
                Command.write("trusted\n", to: 1)
            } else { Command.write("\(at.words)\n", to: 1) }
        } else if words.count > 6, words[6] == at.words,
                  (try? store.write(GateRecord(gate: name, at: at, by: .commit, kit: now.kit, passed: Int(time(nil)), toolchain: now.toolchain))) != nil {
            say("\(name) passed on \(at.commit.prefix(12)): recorded")
        }
        return 0
    }
}
