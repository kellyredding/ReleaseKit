import Darwin

/// A pattern of bash's `=~`, by the very matching bash asks: the system's extended regular expressions,
/// the longest of the first. Under UTF-8 a character is one whatever its bytes; else a byte is one.
struct Ere: @unchecked Sendable {
    private final class Compiled {
        var regex = regex_t()
        var made = false
        deinit { if made { regfree(&regex) } }
    }
    private let compiled = Compiled()
    private let locale: locale_t?

    nonisolated(unsafe) private static let utf8Locale = newlocale(LC_COLLATE_MASK | LC_CTYPE_MASK, "en_US.UTF-8", nil)
    nonisolated(unsafe) private static let byteLocale = newlocale(LC_COLLATE_MASK | LC_CTYPE_MASK, "C", nil)

    init(_ pattern: String, utf8: Bool) throws {
        locale = utf8 ? Self.utf8Locale : Self.byteLocale
        let before = uselocale(locale)
        defer { uselocale(before) }
        let bytes = RawText.encode(pattern) + [0]
        let status = bytes.withUnsafeBytes { regcomp(&compiled.regex, $0.baseAddress!.assumingMemoryBound(to: CChar.self), REG_EXTENDED) }
        guard status == 0 else { throw BadPattern() }
        compiled.made = true
    }

    func matches(_ text: Bytes) -> Bool { !groups(text, 1).isEmpty }

    /// The whole of the first match and of each of its groups, COUNT in all; none without a match.
    func groups<Text: Collection>(_ text: Text, _ count: Int) -> [Bytes] where Text.Element == UInt8 {
        let before = uselocale(locale)
        defer { uselocale(before) }
        let bytes = Bytes(text)
        var found = [regmatch_t](repeating: regmatch_t(rm_so: 0, rm_eo: 0), count: count)
        found[0].rm_eo = regoff_t(bytes.count)
        // A text of no bytes still needs somewhere to be.
        let status = (bytes + [0]).withUnsafeBytes {
            regexec(&compiled.regex, $0.baseAddress!.assumingMemoryBound(to: CChar.self), count, &found, REG_STARTEND)
        }
        guard status == 0 else { return [] }
        return found.map { $0.rm_so < 0 ? [] : Bytes(bytes[Int($0.rm_so)..<Int($0.rm_eo)]) }
    }
}
