import Darwin
import Foundation

extension World {
    /// What a shell may hold to point git at another repository than the folder it is asked in. Settings it
    /// holds stay, but for one that names another config file.
    private static let elsewhere = ["GIT_DIR", "GIT_WORK_TREE", "GIT_IMPLICIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR", "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES",
                                    "GIT_PREFIX", "GIT_SHALLOW_FILE", "GIT_GRAFT_FILE", "GIT_NO_REPLACE_OBJECTS", "GIT_REPLACE_REF_BASE", "GIT_INTERNAL_SUPER_PREFIX", "GIT_CONFIG",
                                    "GIT_LITERAL_PATHSPECS", "GIT_GLOB_PATHSPECS", "GIT_NOGLOB_PATHSPECS", "GIT_ICASE_PATHSPECS"]

    /// git as the person has it set up, asked in FOLDER; nil where it couldn't be started.
    func git(_ words: [String], in folder: String) -> Answer? {
        program(["/usr/bin/env"] + Self.elsewhere.flatMap { ["-u", $0] } + ["git"] + words, folder)
    }
}

extension Answer {
    /// All it printed, as `$( )` gives it.
    var text: String {
        var text = RawText.decode(out)
        while text.hasSuffix("\n") { text.removeLast() }
        return text
    }
    /// The parts of it each ended by a NUL.
    var parts: [String] { out.split(separator: 0).map { RawText.decode($0) } }
}
