import XCTest

/// A class ScriptsTests' pool runs beside the specs, as a job of its own from
/// the built test bundle, so a run that has the pool do that skips it here.
class BesideThePoolTestCase: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipIf(AskedFor.everything, "runs beside the specs, as a job of ScriptsTests' pool")
    }
}

/// The tests this process was asked for. SwiftPM names them after -XCTest for
/// `--filter` and `--skip` (`Target.Class/test`, commas between), and nothing
/// for all of them.
enum AskedFor {
    static let named: [String]? = {
        let arguments = CommandLine.arguments
        guard let at = arguments.firstIndex(of: "-XCTest"), at + 1 < arguments.count else { return nil }
        return arguments[at + 1].split(separator: ",").map(String.init)
    }()

    static var everything: Bool { named == nil }

    static func includes(_ test: String, in named: [String]? = named) -> Bool {
        guard let named else { return true }
        return named.contains(test) || named.contains(String(test.prefix { $0 != "/" }))
    }
}
