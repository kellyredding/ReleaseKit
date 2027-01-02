import Foundation

/// macOS's security as signing uses it. Each call goes through the one path it was found at: found again by
/// name, a later call could reach another security than the one that read the list.
struct SecurityTool {
    let path: String, world: World

    /// A command whose words hold nothing private.
    func run(_ words: [String]) -> Answer? { world.start([path] + words) }

    /// A command that is given a password, which reaches security on its standard input, never as an argument,
    /// which every program on the machine can read in the process list meanwhile. What it says on stderr is as
    /// it would be with its words as arguments.
    func whisper(_ words: [String]) -> Answer? {
        guard let line = Self.line(words) else { return nil }
        guard var answer = world.start([path, "-i"], input: .bytes(line + [0x0A])) else { return nil }
        answer.said = Self.withoutReturned(answer.said, words[0])
        return answer
    }

    /// One command's words as `security -i` reads them, or nil for what one line can't carry. MEASURED (macOS
    /// 26.6): a line holds 4,094 bytes, and what comes after them, or after a line break, is taken for another
    /// command: printed as unknown, or run, since a name may be cut short.
    static func line(_ words: [String]) -> Bytes? {
        var line = Bytes()
        for word in words {
            line.append(0x22)
            for byte in RawText.encode(word) {
                if byte == 0x22 || byte == 0x5C { line.append(0x5C) }
                line.append(byte)
            }
            line += [0x22, 0x20]
        }
        return line.contains(0x0A) || line.contains(0) || line.count > 4094 ? nil : line
    }

    /// What it said but the line `security -i` adds to a failure, "COMMAND: returned N".
    static func withoutReturned(_ said: Bytes, _ command: String) -> Bytes {
        var kept = Bytes()
        said.eachLine { line in
            let text = RawText.decode(Bytes(line))
            if text.hasPrefix("\(command): returned "), Int(text.dropFirst(command.count + 11)) != nil { return }
            kept += line + [0x0A]
        }
        return kept
    }

    // MARK: - The search list

    /// The user's keychain search list as it is now, or nil where security doesn't say.
    func searchList() -> [String]? { run(["list-keychains", "-d", "user"]).flatMap { $0.status == 0 ? Self.paths($0.out) : nil } }
    static func paths(_ said: Bytes) -> [String] {
        var paths: [String] = []
        said.eachLine { line in
            var text = Substring(RawText.decode(Bytes(line))).drop { $0 == " " || $0 == "\t" }
            if text.hasSuffix("\"") { text = text.dropLast() }
            if text.hasPrefix("\"") { text = text.dropFirst() }
            if !text.isEmpty { paths.append(String(text)) }
        }
        return paths
    }

    /// How to take one signing's keychain off the list as it is now, so that a signing beside it keeps its own.
    enum Restore: Equatable {
        /// It isn't on it.
        case nothing
        /// Nothing else on it exists, and an empty list would drop the login keychain for good.
        case left
        /// Without the keychains that are GONE too: one that doesn't exist is never set.
        case set([String], gone: [String])
    }
    static func restore(_ list: [String], without own: [String], exists: (String) -> Bool) -> Restore {
        guard list.contains(where: own.contains) else { return .nothing }
        let others = list.filter { !own.contains($0) }, kept = others.filter(exists)
        return kept.isEmpty ? .left : .set(kept, gone: others.filter { !exists($0) })
    }

    /// Whether the identity whose certificate has the SHA-1 PIN is among those `find-identity` SAID. Without -v:
    /// MEASURED (macOS 26), that lists no self-signed identity.
    static func holds(_ pin: String, _ said: Bytes) -> Bool {
        var held = false
        said.eachLine { line in
            let words = Names.words(RawText.decode(Bytes(line)))
            guard words.count >= 2, words[0].hasSuffix(")"), words[0].count > 1, words[0].dropLast().utf8.allSatisfy(\.isDigit) else { return }
            held = held || words[1].uppercased() == pin
        }
        return held && SigningSettings.isSHA1(pin)
    }
}

/// A password made here.
enum NewPassword {
    /// COUNT random bytes in hexadecimal.
    static func hex(_ count: Int) -> String {
        var random = SystemRandomNumberGenerator()
        return (0..<count).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &random)) }.joined()
    }
}
