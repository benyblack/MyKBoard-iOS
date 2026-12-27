import Foundation

/// Real words too rare for the dictionary, which only need to be recognised. A Bloom filter written by the Android
/// project's tools/build_known_words.py: it knows every word on the list, and takes about one other in 300 for one.
public final class RareWords: @unchecked Sendable {
    private let bytes: Bytes
    private let size: UInt64
    private let hashes: UInt64

    public init(file: URL) throws {
        bytes = try Bytes(file: file)
        guard bytes.raw.count > 12, bytes.int32(0) == 0x4D4B_4233 else { throw TableError.wrongFormat("rare words") }
        size = UInt64(bytes.int32(4))
        hashes = UInt64(bytes.int32(8))
    }

    /// Small letters without the half-space, as in the list.
    public func contains(_ word: String) -> Bool {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325 // FNV-1a
        for unit in word.utf16 where unit != 0x200C { h = (h ^ UInt64(lowercase(unit))) &* 0x100_0000_01B3 }
        h ^= h >> 32
        let a = h & 0xFFFF_FFFF, b = h >> 32 | 1
        return (0..<hashes).allSatisfy { i in
            let at = Int((a + i * b) % size)
            return bytes.uint8(12 + at >> 3) >> (at & 7) & 1 == 1
        }
    }
}

/// Which words tend to follow which. Written by tools/build_language_data.py; ids are `Lexicon` ids.
public final class WordPairs: @unchecked Sendable {
    private let bytes: Bytes
    private let nextAt: Int
    private let gainAt: Int

    /// Row for the beginning of a sentence.
    let sentenceStart: Int

    public init(file: URL) throws {
        bytes = try Bytes(file: file)
        guard bytes.raw.count > 12, bytes.int32(0) == 0x4D4B_4231 else { throw TableError.wrongFormat("word pairs") }
        let size = bytes.int32(4), pairs = bytes.int32(8)
        sentenceStart = size - 1
        nextAt = 12 + 4 * (size + 1)
        gainAt = nextAt + 2 * pairs
    }

    /// Calls `use` with each likely follower and ln(1 + 1.5 * P(next | previous) / P(next)).
    @inline(__always) func forEach(_ previous: Int, _ use: (Int, Float) -> Void) {
        for i in bytes.int32(12 + 4 * previous)..<bytes.int32(16 + 4 * previous) {
            use(bytes.uint16(nextAt + 2 * i), Float(bytes.uint8(gainAt + i)) * 12 / 255)
        }
    }
}

/// Which words tend to follow which two words, where that differs from what `WordPairs` says about the
/// second of them. Written by tools/build_language_data.py.
public final class WordTriples: @unchecked Sendable {
    private static let stride = 64
    private let bytes: Bytes
    private let rows: Int
    private let countAt, restAt, nextAt, gainAt: Int

    /// Where every 64th row starts; the rest is added up when needed.
    private let start: [Int32]

    public init(file: URL) throws {
        bytes = try Bytes(file: file)
        guard bytes.raw.count > 12, bytes.int32(0) == 0x4D4B_4232 else { throw TableError.wrongFormat("word triples") }
        rows = bytes.int32(4)
        countAt = 12 + 4 * rows
        restAt = countAt + rows
        nextAt = restAt + rows
        gainAt = nextAt + 2 * bytes.int32(8)
        var starts = [Int32]()
        var total: Int32 = 0
        for row in 0..<rows {
            if row % Self.stride == 0 { starts.append(total) }
            total += Int32(bytes.uint8(countAt + row))
        }
        start = starts
    }

    /// Row for two words, or -1.
    func find(_ a: Int, _ b: Int) -> Int {
        var low = 0, high = rows - 1
        while low <= high {
            let mid = (low + high) / 2
            let first = bytes.uint16(12 + 2 * mid)
            let order = first != a ? first - a : bytes.uint16(12 + 2 * (rows + mid)) - b
            if order == 0 { return mid }
            if order < 0 { low = mid + 1 } else { high = mid - 1 }
        }
        return -1
    }

    /// Gain of a word that isn't listed in `row`, from its gain after the second word alone.
    func others(_ row: Int, _ gain: Float) -> Float { log(1 + Float(bytes.uint8(restAt + row)) / 255 * (exp(gain) - 1)) }

    /// Calls `use` with each listed follower and its gain, which means the same as in `WordPairs`.
    func forEach(_ row: Int, _ use: (Int, Float) -> Void) {
        let block = row / Self.stride
        var from = Int(start[block])
        for r in block * Self.stride..<row { from += bytes.uint8(countAt + r) }
        for i in from..<from + bytes.uint8(countAt + row) {
            use(bytes.uint16(nextAt + 2 * i), Float(bytes.uint8(gainAt + i)) * 12 / 255)
        }
    }
}
