/// What the shell read of an app's own half, as scripts/program.sh sets it out: a record for each thing
/// said, its words each ended by \u{1F} and itself by \u{1E}, and last of all the word "end", without
/// which the shell stopped partway and nothing it said counts.
struct ShellHalf {
    private let records: [[String]]

    init?(_ text: String?) {
        guard let text, text.hasSuffix("end\u{1F}\u{1E}") else { return nil }
        var records: [[String]] = []
        for record in text.unicodeScalars.split(separator: "\u{1E}") {
            guard record.last == "\u{1F}" else { return nil }
            records.append(record.dropLast().split(separator: "\u{1F}", omittingEmptySubsequences: false).map { String($0) })
        }
        self.records = Array(records.dropLast())
    }

    init(_ records: [[String]]) { self.records = records }

    /// The words of each record that starts with NAME, in turn.
    func all(_ name: String) -> [[String]] { records.filter { $0.first == name }.map { Array($0.dropFirst()) } }
    func first(_ name: String) -> [String]? { all(name).first }
}
