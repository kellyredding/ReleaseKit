import Foundation
import SystemConfiguration

/// Everything outside the program that a command may ask, so that a test gives a command its answers in
/// one process and no command reaches past them.
struct World {
    var environment: [String: String]
    /// The folder it was started in.
    var folder: String
    /// All of its input, read once it is asked for.
    var input: () -> Bytes?
    /// git, for the repository at a folder, with settings of that call's own.
    var git: (_ root: String, _ more: [String: String]) -> Git
    /// This machine's names, each nil where it can't be read.
    var machineNames: Kinds.MachineNames
    /// A program by its name on PATH, or its path, and its words, in a folder where one is given: how it
    /// ended and what it said, or nil where it couldn't be started.
    var program: (_ words: [String], _ folder: String?) -> Answer? = { _, _ in nil }

    /// The same with all a program may be given (`start`).
    var launch: (Start) -> Answer? = { $0.run() }

    static func starting(_ environment: [String: String]) -> (_ words: [String], _ folder: String?) -> Answer? {
        { words, folder in
            guard let path = words[0].contains("/") ? words[0] : Programs.find(words[0], path: environment["PATH"] ?? "/usr/bin:/bin") else { return nil }
            return Programs.run(path, Array(words.dropFirst()), environment: environment, in: folder)
        }
    }

    static var real: World {
        let environment = ProcessInfo.processInfo.environment
        return World(
            environment: environment, folder: FileManager.default.currentDirectoryPath,
            input: { try? Files.rest(of: 0) },
            git: { root, more in Git(in: root, environment: environment.merging(more) { _, new in new }) },
            machineNames: { [SCDynamicStoreCopyComputerName(nil, nil), SCDynamicStoreCopyLocalHostName(nil)].map { $0 as String? } },
            program: starting(environment))
    }

    func setting(_ name: String) -> String? { environment[name].flatMap { $0.isEmpty ? nil : $0 } }
    func path(_ given: String) -> String { given.hasPrefix("/") ? given : "\(folder)/\(given)" }
}

/// What a command says, and its exit status.
struct Outcome: Equatable {
    var status: Int32
    var out = ""
    var err = ""
}
