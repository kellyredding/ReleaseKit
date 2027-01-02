import Foundation

/// An archive's manifest.json: one field a line, two spaces in, as the installer reads it, and its bundles
/// a line each of a last list.
struct Manifest: Equatable {
    struct Bundle: Equatable { var name, identifier, version, sha256: String }
    struct Named: Equatable { var name, value: String }

    /// Its lines but the bundles', each `"key": VALUE`, in order.
    var fields: [Named]
    var bundles: [Bundle] = []

    // MARK: - Writing one

    init(fields: [Named], bundles: [Bundle] = []) { (self.fields, self.bundles) = (fields, bundles) }

    static func json(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n") + "\""
    }
    static func json(_ words: [String]) -> String { "[\(words.map { json($0) }.joined(separator: ", "))]" }
    static func text(_ name: String, _ value: String) -> Named { Named(name: name, value: json(value)) }

    /// Each program's checksum: one alone as binary_sha256, several as "name:sum" words.
    static func sums(_ programs: [Named]) -> [Named] {
        if programs.count == 1 { return [text("binary_sha256", programs[0].value)] }
        return programs.isEmpty ? [] : [text("binaries_sha256", programs.map { "\($0.name):\($0.value)" }.joined(separator: " "))]
    }
    static func versions(_ programs: [Named]) -> Named {
        Named(name: "binary_versions", value: "{\(programs.map { "\"\($0.name)\": \"\($0.value)\"" }.joined(separator: ", "))}")
    }

    var text: String {
        var lines = fields.map { "  \"\($0.name)\": \($0.value)" }
        if !bundles.isEmpty {
            lines.append("  \"bundles\": [\n" + bundles.map {
                "    {\"name\": \"\($0.name)\", \"identifier\": \"\($0.identifier)\", \"version\": \"\($0.version)\", \"sha256\": \"\($0.sha256)\"}"
            }.joined(separator: ",\n") + "\n  ]")
        }
        return "{\n\(lines.joined(separator: ",\n"))\n}\n"
    }

    // MARK: - Reading one

    /// Nil for what is no JSON, or isn't set out so: an installer would read it otherwise than a release did.
    init?(_ text: String) {
        guard (try? JSONSerialization.jsonObject(with: Data(text.utf8))) is [String: Any] else { return nil }
        var lines = text.components(separatedBy: "\n")
        guard lines.count >= 3, lines.removeFirst() == "{", lines.removeLast().isEmpty, lines.removeLast() == "}" else { return nil }
        fields = []
        while !lines.isEmpty {
            var line = lines.removeFirst()
            if line == "  \"bundles\": [" {
                while let entry = lines.first, entry != "  ]" {
                    guard let bundle = Self.bundle(entry) else { return nil }
                    bundles.append(bundle)
                    lines.removeFirst()
                }
                guard lines == ["  ]"] else { return nil }
                return
            }
            if line.hasSuffix(",") { line.removeLast() }
            guard line.hasPrefix("  \""), let end = line.range(of: "\": ") else { return nil }
            fields.append(Named(name: String(line[line.index(line.startIndex, offsetBy: 3)..<end.lowerBound]), value: String(line[end.upperBound...])))
        }
    }
    private static func bundle(_ line: String) -> Bundle? {
        var values: [String] = [], rest = Substring(line)
        for before in ["    {\"name\": \"", ", \"identifier\": \"", ", \"version\": \"", ", \"sha256\": \""] {
            guard rest.hasPrefix(before) else { return nil }
            rest = rest.dropFirst(before.count)
            guard let end = rest.firstIndex(of: "\""), end > rest.startIndex else { return nil }
            values.append(String(rest[..<end]))
            rest = rest[rest.index(after: end)...]
        }
        guard rest == "}" || rest == "}," else { return nil }
        return Bundle(name: values[0], identifier: values[1], version: values[2], sha256: values[3])
    }

    /// A field's value as it is written, and one of plain text, without its quotes.
    subscript(raw name: String) -> String? { fields.first { $0.name == name }?.value }
    subscript(_ name: String) -> String? {
        guard let value = self[raw: name], value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") else { return nil }
        let text = value.dropFirst().dropLast()
        return text.contains("\"") || text.contains("\\") ? nil : String(text)
    }

    /// Each program's checksum it records, by name; ONLY is the name of the one there is, where it has one.
    func sums(only: String) -> [Named] {
        if let one = self["binary_sha256"] { return [Named(name: only, value: one)] }
        return (self["binaries_sha256"] ?? "").split(separator: " ").map { word in
            let parts = word.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            return Named(name: String(parts[0]), value: parts.count > 1 ? String(parts[1]) : "")
        }
    }
    /// Each program's version, or nil where there are none to read, or they aren't one "NAME": "X.Y.Z" each.
    var versions: [Named]? {
        guard let value = self[raw: "binary_versions"], value.hasPrefix("{"), value.hasSuffix("}") else { return nil }
        var found: [Named] = [], rest = value.dropFirst().dropLast()
        while !rest.isEmpty {
            let parts = rest.split(separator: "\"", maxSplits: 4, omittingEmptySubsequences: false)
            guard parts.count == 5, parts[0].isEmpty, parts[2] == ": ", !parts[1].isEmpty, !parts[3].isEmpty else { return nil }
            found.append(Named(name: String(parts[1]), value: String(parts[3])))
            guard parts[4].isEmpty || (parts[4].hasPrefix(", ") && parts[4].count > 2) else { return nil }
            rest = parts[4].dropFirst(2)
        }
        return found
    }
}
