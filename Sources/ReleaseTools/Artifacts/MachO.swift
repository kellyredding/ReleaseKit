import Foundation

/// What a program's file says of itself, read from its bytes: each slice's architecture, the libraries it
/// loads, the oldest macOS it is built for, and whether the linker left the names of the folders it was
/// built in. Anything cut short or unknown is no program that can be judged, and is thrown.
struct MachO {
    struct Slice: Equatable {
        var arch: String
        /// Its own name first where it is a library, as otool lists them.
        var libraries: [String] = []
        var minMacOS: [String] = []
        var namesFolders = false
    }
    struct Unreadable: Error {}

    let slices: [Slice]

    private enum Magic { case universal(wide: Bool), thin(wide: Bool, big: Bool) }
    private static func magic(_ bytes: ArraySlice<UInt8>) -> Magic? {
        switch Array(bytes.prefix(4)) {
        case [0xCF, 0xFA, 0xED, 0xFE]: .thin(wide: true, big: false)
        case [0xCE, 0xFA, 0xED, 0xFE]: .thin(wide: false, big: false)
        case [0xFE, 0xED, 0xFA, 0xCF]: .thin(wide: true, big: true)
        case [0xFE, 0xED, 0xFA, 0xCE]: .thin(wide: false, big: true)
        case [0xCA, 0xFE, 0xBA, 0xBE]: .universal(wide: false)
        case [0xCA, 0xFE, 0xBA, 0xBF]: .universal(wide: true)
        default: nil
        }
    }

    /// Whether a file is one, by its first four bytes in the file's order, as update-forward.sh takes them.
    /// Never one reached through a link. Thrown where it can't be opened: it may be a program.
    static func isOne(_ path: String) throws -> Bool {
        var about = stat()
        guard lstat(path, &about) == 0 else { throw Unreadable() }
        guard about.st_mode & S_IFMT == S_IFREG else { return false }
        let file = open(path, O_RDONLY)
        guard file >= 0 else { throw Unreadable() }
        defer { close(file) }
        var first = Bytes(repeating: 0, count: 4)
        let count = read(file, &first, 4)
        guard count >= 0 else { throw Unreadable() }
        return count == 4 && magic(first[...]) != nil
    }

    init(_ path: String) throws { try self.init(Files.read(path)) }

    init(_ bytes: Bytes) throws {
        guard let magic = Self.magic(bytes[...]) else { throw Unreadable() }
        guard case .universal(let wide) = magic else {
            slices = [try Self.slice(bytes[...])]
            return
        }
        let whole = Reader(bytes: bytes[...], big: true)
        let count = Int(try whole.word(4)), size = wide ? 32 : 20
        guard count > 0, count <= 64 else { throw Unreadable() }
        slices = try (0..<count).map { index in
            let at = 8 + index * size
            let offset = wide ? try whole.long(at + 8) : UInt64(try whole.word(at + 8))
            let length = wide ? try whole.long(at + 16) : UInt64(try whole.word(at + 12))
            guard offset <= UInt64(bytes.count), length <= UInt64(bytes.count) - offset else { throw Unreadable() }
            return try Self.slice(bytes[Int(offset)..<Int(offset + length)])
        }
    }

    private struct Reader {
        let bytes: ArraySlice<UInt8>, big: Bool
        func word(_ at: Int) throws -> UInt32 {
            guard at >= 0, at + 4 <= bytes.count else { throw Unreadable() }
            let four = bytes[(bytes.startIndex + at)..<(bytes.startIndex + at + 4)]
            return (big ? Array(four) : four.reversed()).reduce(0) { $0 << 8 | UInt32($1) }
        }
        func long(_ at: Int) throws -> UInt64 {
            let (first, second) = (UInt64(try word(at)), UInt64(try word(at + 4)))
            return big ? first << 32 | second : second << 32 | first
        }
        func text(_ from: Int, before end: Int) throws -> String {
            guard from >= 0, from < end, end <= bytes.count else { throw Unreadable() }
            return RawText.decode(Array(bytes[(bytes.startIndex + from)..<(bytes.startIndex + end)].prefix { $0 != 0 }))
        }
    }

    private static func slice(_ bytes: ArraySlice<UInt8>) throws -> Slice {
        guard case .thin(let wide, let big) = magic(bytes) else { throw Unreadable() }
        let reader = Reader(bytes: bytes, big: big)
        var slice = Slice(arch: arch(try reader.word(4), try reader.word(8)))
        var at = wide ? 32 : 28
        for _ in 0..<(try reader.word(16)) {
            let command = try reader.word(at), size = Int(try reader.word(at + 4)), end = at + size
            guard size >= 8, end <= bytes.count else { throw Unreadable() }
            switch command {
            // A library's own name, then each one loaded: plainly, weakly, again, lazily, upward.
            case 0xD, 0xC, 0x8000_0018, 0x8000_001F, 0x20, 0x8000_0023:
                slice.libraries.append(try reader.text(at + Int(try reader.word(at + 8)), before: end))
            case 0x24: slice.minMacOS.append(version(try reader.word(at + 8)))
            case 0x32: if try reader.word(at + 8) == 1 { slice.minMacOS.append(version(try reader.word(at + 12))) }
            case 0x2:
                let symbols = Int(try reader.word(at + 8)), count = Int(try reader.word(at + 12)), entry = wide ? 16 : 12
                guard symbols + count * entry <= bytes.count else { throw Unreadable() }
                // A source folder or file, an object file, an included one.
                slice.namesFolders = (0..<count).contains { [0x64, 0x66, 0x84].contains(bytes[bytes.startIndex + symbols + $0 * entry + 4]) }
            default: break
            }
            at = end
        }
        return slice
    }

    private static func arch(_ type: UInt32, _ subtype: UInt32) -> String {
        switch (type, subtype & 0x00FF_FFFF) {
        case (0x0100_000C, 0), (0x0100_000C, 1): "arm64"
        case (0x0100_000C, 2): "arm64e"
        case (0x0100_0007, 3): "x86_64"
        case (0x0100_0007, 8): "x86_64h"
        case (0x0200_000C, _): "arm64_32"
        case (7, _): "i386"
        default: "unknown(\(type),\(subtype & 0x00FF_FFFF))"
        }
    }
    private static func version(_ packed: UInt32) -> String {
        let last = packed & 0xFF
        return "\(packed >> 16).\(packed >> 8 & 0xFF)" + (last == 0 ? "" : ".\(last)")
    }
}
