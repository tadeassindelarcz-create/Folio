import Foundation

/// Decompresses raw DEFLATE data (RFC 1951).
///
/// Written out here so that reading an Excel file or the ECB's rate archive needs no
/// third-party code in an app that handles somebody's finances.
enum Inflate {
    enum Failure: Error { case truncated, corrupt }

    static func inflate(_ input: [UInt8], expectedSize: Int = 0) throws -> [UInt8] {
        var reader = BitReader(bytes: input)
        var output: [UInt8] = []
        // The size comes from the file, so it is only trusted as a hint up to a limit.
        output.reserveCapacity(min(max(expectedSize, 0), 64 << 20))
        var isFinal = false
        while !isFinal {
            isFinal = try reader.bits(1) == 1
            switch try reader.bits(2) {
            case 0: try stored(&reader, &output)
            case 1: try compressed(&reader, &output, literals: fixedLiterals, distances: fixedDistances)
            case 2:
                let tables = try dynamicTables(&reader)
                try compressed(&reader, &output, literals: tables.literals, distances: tables.distances)
            default: throw Failure.corrupt
            }
        }
        return output
    }

    private struct BitReader {
        let bytes: [UInt8]
        var position = 0
        var buffer: UInt32 = 0
        var count = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        mutating func bits(_ needed: Int) throws -> Int {
            while count < needed {
                guard position < bytes.count else { throw Failure.truncated }
                buffer |= UInt32(bytes[position]) << UInt32(count)
                position += 1
                count += 8
            }
            let value = Int(buffer & ((1 << UInt32(needed)) - 1))
            buffer >>= UInt32(needed)
            count -= needed
            return value
        }

        mutating func alignToByte() {
            // Whole bytes already in the buffer go back to the input.
            position -= count / 8
            buffer = 0
            count = 0
        }
    }

    /// Canonical Huffman table: how many codes there are of each length, and the symbols in order.
    private struct Huffman {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int]

        init(lengths: some Collection<Int>) throws {
            for length in lengths { counts[length] += 1 }
            counts[0] = 0
            var offsets = [Int](repeating: 0, count: 16)
            var remaining = 1
            for length in 1..<16 {
                remaining = (remaining << 1) - counts[length]
                guard remaining >= 0 else { throw Failure.corrupt }
                offsets[length] = offsets[length - 1] + counts[length - 1]
            }
            symbols = [Int](repeating: 0, count: lengths.count)
            for (symbol, length) in lengths.enumerated() where length != 0 {
                symbols[offsets[length]] = symbol
                offsets[length] += 1
            }
        }

        func decode(_ reader: inout BitReader) throws -> Int {
            var code = 0
            var first = 0
            var index = 0
            for length in 1..<16 {
                code |= try reader.bits(1)
                let count = counts[length]
                if code - count < first { return symbols[index + code - first] }
                index += count
                first = (first + count) << 1
                code <<= 1
            }
            throw Failure.corrupt
        }
    }

    private static let fixedLiterals = try! Huffman(
        lengths: [Int](repeating: 8, count: 144) + [Int](repeating: 9, count: 112)
            + [Int](repeating: 7, count: 24) + [Int](repeating: 8, count: 8))
    private static let fixedDistances = try! Huffman(lengths: [Int](repeating: 5, count: 30))

    private static let lengthBase = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
    ]
    private static let lengthExtra = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
    ]
    private static let distanceBase = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097,
        6145, 8193, 12289, 16385, 24577,
    ]
    private static let distanceExtra = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
    ]

    private static func stored(_ reader: inout BitReader, _ output: inout [UInt8]) throws {
        reader.alignToByte()
        guard reader.position + 4 <= reader.bytes.count else { throw Failure.truncated }
        let length = Int(reader.bytes[reader.position]) | Int(reader.bytes[reader.position + 1]) << 8
        let check = Int(reader.bytes[reader.position + 2]) | Int(reader.bytes[reader.position + 3]) << 8
        guard length == ~check & 0xFFFF else { throw Failure.corrupt }
        reader.position += 4
        guard reader.position + length <= reader.bytes.count else { throw Failure.truncated }
        output.append(contentsOf: reader.bytes[reader.position..<reader.position + length])
        reader.position += length
    }

    private static func compressed(
        _ reader: inout BitReader, _ output: inout [UInt8], literals: Huffman, distances: Huffman
    ) throws {
        while true {
            let symbol = try literals.decode(&reader)
            if symbol < 256 {
                output.append(UInt8(symbol))
            } else if symbol == 256 {
                return
            } else {
                guard symbol - 257 < lengthBase.count else { throw Failure.corrupt }
                let length = lengthBase[symbol - 257] + (try reader.bits(lengthExtra[symbol - 257]))
                let distanceSymbol = try distances.decode(&reader)
                guard distanceSymbol < distanceBase.count else { throw Failure.corrupt }
                let distance = distanceBase[distanceSymbol] + (try reader.bits(distanceExtra[distanceSymbol]))
                guard distance <= output.count else { throw Failure.corrupt }
                // Stops a small malicious file from unpacking into all of memory.
                guard output.count + length <= 512 << 20 else { throw Failure.corrupt }
                var source = output.count - distance
                for _ in 0..<length {
                    output.append(output[source])
                    source += 1
                }
            }
        }
    }

    private static func dynamicTables(_ reader: inout BitReader) throws -> (literals: Huffman, distances: Huffman) {
        let literalCount = try reader.bits(5) + 257
        let distanceCount = try reader.bits(5) + 1
        let codeCount = try reader.bits(4) + 4
        let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
        var codeLengths = [Int](repeating: 0, count: 19)
        for i in 0..<codeCount { codeLengths[order[i]] = try reader.bits(3) }
        let codes = try Huffman(lengths: codeLengths)

        var lengths: [Int] = []
        while lengths.count < literalCount + distanceCount {
            let symbol = try codes.decode(&reader)
            switch symbol {
            case 0..<16: lengths.append(symbol)
            case 16:
                guard let last = lengths.last else { throw Failure.corrupt }
                lengths.append(contentsOf: repeatElement(last, count: 3 + (try reader.bits(2))))
            case 17: lengths.append(contentsOf: repeatElement(0, count: 3 + (try reader.bits(3))))
            default: lengths.append(contentsOf: repeatElement(0, count: 11 + (try reader.bits(7))))
            }
        }
        guard lengths.count == literalCount + distanceCount else { throw Failure.corrupt }
        return (try Huffman(lengths: lengths[..<literalCount]), try Huffman(lengths: Array(lengths[literalCount...])))
    }
}
