import Foundation

typealias Bytes = [UInt8]

/// Bytes as text that says nothing wrong of them: one that is no UTF-8 is a character of its own, so
/// nothing is lost, a file in another encoding is still searched, and a pattern can name that byte.
enum RawText {
    /// Byte 0x80 is U+F780, and so on. Apple's keyboards use these and nothing else does.
    static let base: UInt32 = 0xF700

    static func decode<Source: RandomAccessCollection>(_ bytes: Source) -> String
    where Source.Element == UInt8, Source.Index == Int {
        if !bytes.contains(where: { $0 >= 0x80 }) { return String(decoding: bytes, as: UTF8.self) }
        var scalars = String.UnicodeScalarView()
        var at = bytes.startIndex
        while at < bytes.endIndex {
            let (scalar, size) = scalar(bytes, at)
            scalars.append(scalar)
            at += size
        }
        return String(scalars)
    }

    static func encode(_ text: String) -> Bytes {
        var bytes = Bytes()
        for scalar in text.unicodeScalars {
            if let raw = raw(scalar) { bytes.append(raw) } else { bytes.append(contentsOf: UTF8.encode(scalar)!) }
        }
        return bytes
    }

    static func raw(_ scalar: Unicode.Scalar) -> UInt8? {
        (base + 0x80...base + 0xFF).contains(scalar.value) ? UInt8(scalar.value - base) : nil
    }

    private static func scalar<Source: RandomAccessCollection>(_ bytes: Source, _ at: Int) -> (Unicode.Scalar, Int)
    where Source.Element == UInt8, Source.Index == Int {
        let first = bytes[at]
        if first < 0x80 { return (Unicode.Scalar(first), 1) }
        let size = first >= 0xF0 ? 4 : first >= 0xE0 ? 3 : 2
        if (0xC2...0xF4).contains(first), at + size <= bytes.endIndex {
            var value = UInt32(first) & (size == 2 ? 0x1F : size == 3 ? 0x0F : 0x07)
            var whole = true
            for next in bytes[(at + 1)..<(at + size)] {
                whole = whole && next & 0xC0 == 0x80
                value = value << 6 | UInt32(next & 0x3F)
            }
            let least: UInt32 = size == 2 ? 0x80 : size == 3 ? 0x800 : 0x10000
            if whole, value >= least, let scalar = Unicode.Scalar(value) { return (scalar, size) }
        }
        return (Unicode.Scalar(base + UInt32(first))!, 1)
    }
}

extension Collection where Element == UInt8, Index == Int {
    /// Each line, without its line break; a last one that has none is a line too.
    func eachLine(_ take: (SubSequence) throws -> Void) rethrows {
        var from = startIndex
        while from < endIndex {
            let end = self[from...].firstIndex(of: 0x0A) ?? endIndex
            try take(self[from..<end])
            from = end == endIndex ? end : end + 1
        }
    }

    func ends(with words: some Collection<UInt8>) -> Bool { suffix(words.count).elementsEqual(words) }

    func begins(_ words: StaticString) -> Bool {
        guard count >= words.utf8CodeUnitCount else { return false }
        for offset in 0..<words.utf8CodeUnitCount where self[startIndex + offset] != words.utf8Start[offset] { return false }
        return true
    }
}

extension UInt8 {
    var isDigit: Bool { self >= 0x30 && self <= 0x39 }
    var isLetter: Bool { (self | 0x20) >= 0x61 && (self | 0x20) <= 0x7A }
    var isWordByte: Bool { isDigit || isLetter || self == 0x5F }
    var folded: UInt8 { self >= 0x41 && self <= 0x5A ? self | 0x20 : self }
}
