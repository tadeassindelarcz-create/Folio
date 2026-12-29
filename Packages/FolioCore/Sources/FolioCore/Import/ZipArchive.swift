import Foundation

/// Reads files out of a zip archive held in memory. Excel workbooks are zip archives.
struct ZipArchive {
    enum Failure: Error { case notAnArchive, unsupported, corrupt }

    private struct Entry {
        var method: Int
        var compressedSize: Int
        var size: Int
        var checksum: UInt32
        var headerOffset: Int
    }

    private let bytes: [UInt8]
    private var entries: [String: Entry] = [:]

    var names: [String] { entries.keys.sorted() }

    static func looksLikeZip(_ data: Data) -> Bool { [UInt8](data.prefix(4)) == [0x50, 0x4B, 0x03, 0x04] }

    init(_ data: Data) throws {
        bytes = [UInt8](data)
        guard let end = Self.findEndRecord(bytes) else { throw Failure.notAnArchive }
        let count = Self.int16(bytes, end + 10)
        var offset = Self.int32(bytes, end + 16)
        for _ in 0..<count {
            guard offset + 46 <= bytes.count, Self.int32(bytes, offset) == 0x0201_4B50 else { throw Failure.corrupt }
            let nameLength = Self.int16(bytes, offset + 28)
            let extraLength = Self.int16(bytes, offset + 30)
            let commentLength = Self.int16(bytes, offset + 32)
            guard offset + 46 + nameLength <= bytes.count else { throw Failure.corrupt }
            let name = String(decoding: bytes[offset + 46..<offset + 46 + nameLength], as: UTF8.self)
            entries[name] = Entry(
                method: Self.int16(bytes, offset + 10),
                compressedSize: Self.int32(bytes, offset + 20),
                size: Self.int32(bytes, offset + 24),
                checksum: UInt32(truncatingIfNeeded: Self.int32(bytes, offset + 16)),
                headerOffset: Self.int32(bytes, offset + 42))
            offset += 46 + nameLength + extraLength + commentLength
        }
    }

    func contents(of name: String) throws -> Data? {
        guard let entry = entries[name] else { return nil }
        let header = entry.headerOffset
        guard header + 30 <= bytes.count, Self.int32(bytes, header) == 0x0403_4B50 else { throw Failure.corrupt }
        let start = header + 30 + Self.int16(bytes, header + 26) + Self.int16(bytes, header + 28)
        guard start + entry.compressedSize <= bytes.count else { throw Failure.corrupt }
        let packed = Array(bytes[start..<start + entry.compressedSize])
        let result: [UInt8]
        switch entry.method {
        case 0: result = packed
        case 8: result = try Inflate.inflate(packed, expectedSize: entry.size)
        default: throw Failure.unsupported
        }
        guard Self.crc32(result) == entry.checksum else { throw Failure.corrupt }
        return Data(result)
    }

    private static func findEndRecord(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= 22 else { return nil }
        let lowest = max(0, bytes.count - 22 - 65_535)
        var index = bytes.count - 22
        while index >= lowest {
            if int32(bytes, index) == 0x0605_4B50 { return index }
            index -= 1
        }
        return nil
    }

    private static func int16(_ bytes: [UInt8], _ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
    private static func int32(_ bytes: [UInt8], _ at: Int) -> Int { int16(bytes, at) | int16(bytes, at + 2) << 16 }

    private static let crcTable: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes { crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }
}
