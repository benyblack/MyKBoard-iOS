import Foundation

/// Letter-key positions of one layout, in key units, plus the mapping from any character to a key.
public final class KeyGeometry: @unchecked Sendable {
    static let none: UInt8 = 255
    public let x: [Float]
    public let y: [Float]
    public var size: Int { x.count }
    private let char: [UInt16]
    private let base: [UInt16]

    /// Key by UTF-16 unit. Every letter on the keys and their variants lies below this size.
    private let table: [UInt8]

    public init(_ layout: Layout) {
        let keys = layout.placed.filter(\.key.isLetter)
        x = keys.map(\.centerX)
        y = keys.map { Float($0.row) + 0.5 }
        char = keys.map { $0.key.text.utf16.first! }
        base = char.map { Self.fold[$0] ?? $0 }
        var index = [UInt16: UInt8]()
        for (i, c) in char.enumerated() { index[c] = UInt8(i) }
        table = (0..<0x700).map { unit in
            let lower = lowercase(UInt16(unit))
            return index[lower] ?? Self.fold[lower].flatMap { index[$0] } ?? Self.none
        }
    }

    /// Key for a UTF-16 unit, or `none` for characters typed without a key (apostrophe, hyphen, half-space).
    @inline(__always) func keyOf(_ unit: UInt16) -> UInt8 { unit < 0x700 ? table[Int(unit)] : Self.none }

    public func keysOf(_ word: String) -> [UInt8] { word.utf16.map(keyOf).filter { $0 != Self.none } }

    @inline(__always) func dist2(_ a: Int, _ b: Int) -> Float {
        let dx = x[a] - x[b], dy = y[a] - y[b]
        return dx * dx + dy * dy
    }

    /// Whether `typed` is what a hurried user types for `meant`, as a for å and ä. Nobody types ä for a.
    func isPlain(_ typed: Int, _ meant: Int) -> Bool { base[typed] == base[meant] && char[typed] == base[typed] }

    private static let fold: [UInt16: UInt16] = {
        var map = [UInt16: UInt16]()
        for (base, variants) in [
            ("a", "àáâäåãæ"), ("e", "éèêë"), ("i", "íìîï"), ("o", "óòôöøõ"), ("u", "úùûü"),
            ("c", "ç"), ("n", "ñ"), ("y", "ýÿ"), ("ا", "آأإٱ"), ("ی", "ئيى"), ("و", "ؤ"), ("ه", "ةۀ"), ("ک", "ك"),
        ] {
            for v in variants.utf16 { map[v] = base.utf16.first! }
        }
        return map
    }()
}

/// Small letter for one UTF-16 unit.
func lowercase(_ u: UInt16) -> UInt16 {
    if u < 0x80 { return u >= 65 && u <= 90 ? u + 32 : u }
    if u >= 0xC0 && u <= 0xDE { return u == 0xD7 ? u : u + 32 }
    if u < 0x100 || u >= 0x600 && u < 0x1E00 || u >= 0x2000 { return u }
    guard let scalar = Unicode.Scalar(u) else { return u }
    let lower = scalar.properties.lowercaseMapping.utf16
    return lower.count == 1 ? lower.first! : u
}

/// Words with log-probabilities, indexed by the keys that type them. Everything is kept in a few flat arrays,
/// which takes about 3 MB for 65 000 words; separate strings and arrays would take many times that.
public final class Lexicon: @unchecked Sendable {
    public let geometry: KeyGeometry
    public let count: Int
    private let text: Bytes
    private let wordStart: UnsafeMutablePointer<UInt32>
    private let wordLength: UnsafeMutablePointer<UInt8>
    let logp: UnsafeMutablePointer<Float>

    /// Swear words: recognised when typed, never suggested unless the user has taught them.
    let blocked: UnsafeMutablePointer<Bool>

    /// Keys pressed for each word, and the same with double letters merged: what a glide traces.
    /// `keyStart` serves both, as a path is never longer than the keys.
    private let keys: UnsafeMutablePointer<UInt8>
    private let paths: UnsafeMutablePointer<UInt8>
    private let keyStart: UnsafeMutablePointer<UInt32>
    private let pathLength: UnsafeMutablePointer<UInt8>

    /// Word ids by first key; ids keep the entries' order (most frequent first).
    private let byKey: UnsafeMutablePointer<UInt32>
    private var bucket: [Int]

    /// Open-addressing hash table of ids + 1, by small letters.
    private let slots: UnsafeMutablePointer<UInt32>
    private let mask: Int

    private struct Entry { let start: Int, length: Int, logp: Float, blocked: Bool }

    private init(_ geometry: KeyGeometry, _ text: Bytes, _ entries: [Entry]) {
        self.geometry = geometry
        self.text = text
        let n = entries.count
        count = n
        wordStart = .allocate(capacity: n + 1)
        wordLength = .allocate(capacity: n + 1)
        logp = .allocate(capacity: n + 1)
        blocked = .allocate(capacity: n + 1)
        keyStart = .allocate(capacity: n + 1)
        pathLength = .allocate(capacity: n + 1)
        byKey = .allocate(capacity: n + 1)
        let letters = entries.reduce(0) { $0 + $1.length } + 1
        keys = .allocate(capacity: letters)
        paths = .allocate(capacity: letters)
        var size = 16
        while size < n * 2 { size *= 2 }
        mask = size - 1
        slots = .allocate(capacity: size)
        slots.initialize(repeating: 0, count: size)
        bucket = [0]

        var sizes = [Int](repeating: 0, count: geometry.size + 1)
        var at = 0
        for (i, e) in entries.enumerated() {
            wordStart[i] = UInt32(e.start)
            wordLength[i] = UInt8(e.length)
            logp[i] = e.logp
            blocked[i] = e.blocked
            keyStart[i] = UInt32(at)
            let from = at
            var path = at
            var hash = Self.seed
            Self.units(text.raw, e.start, e.length) { unit in
                hash = Self.mix(hash, lowercase(unit))
                let key = geometry.keyOf(unit)
                guard key != KeyGeometry.none else { return }
                if path == from || paths[path - 1] != key { paths[path] = key; path += 1 }
                keys[at] = key
                at += 1
            }
            pathLength[i] = UInt8(path - from)
            if at > from { sizes[Int(keys[from])] += 1 }
            var slot = Int(hash) & mask
            while slots[slot] != 0, !same(Int(slots[slot]) - 1, i) { slot = (slot + 1) & mask }
            if slots[slot] == 0 { slots[slot] = UInt32(i + 1) }
        }
        keyStart[n] = UInt32(at)

        for k in 0..<geometry.size { bucket.append(bucket[k] + sizes[k]) }
        var next = bucket
        for i in 0..<n where keyStart[i + 1] > keyStart[i] {
            let k = Int(keys[Int(keyStart[i])])
            byKey[next[k]] = UInt32(i)
            next[k] += 1
        }
    }

    deinit {
        for p in [wordStart, keyStart, byKey, slots] { p.deallocate() }
        for p in [wordLength, keys, paths, pathLength] { p.deallocate() }
        logp.deallocate()
        blocked.deallocate()
    }

    /// Words with their log-probabilities, most frequent first.
    convenience init(_ geometry: KeyGeometry, words: [(String, Float)]) {
        var bytes = [UInt8]()
        var entries = [Entry]()
        for (word, logp) in words {
            let utf8 = Array(word.utf8)
            guard utf8.count < 256 else { continue }
            entries.append(Entry(start: bytes.count, length: utf8.count, logp: logp, blocked: false))
            bytes += utf8
        }
        self.init(geometry, Bytes(copying: bytes), entries)
    }

    /// Reads LANG.txt: word, tab, frequency and, for words never to suggest, another tab and x.
    public convenience init(_ geometry: KeyGeometry, file: URL) throws {
        let text = try Bytes(file: file)
        let raw = text.raw
        var entries = [Entry]()
        entries.reserveCapacity(66_000)
        var counts = [Double]()
        counts.reserveCapacity(66_000)
        var at = 0
        while at < raw.count {
            let start = at
            while at < raw.count, raw[at] != 9, raw[at] != 10 { at += 1 }
            let length = at - start
            var n = 0
            var unwanted = false
            if at < raw.count, raw[at] == 9 {
                at += 1
                while at < raw.count, raw[at] != 10 {
                    if raw[at] >= 48 && raw[at] <= 57 { n = n * 10 + Int(raw[at] - 48) } else if raw[at] == 120 { unwanted = true }
                    at += 1
                }
            }
            at += 1
            guard length > 0, length < 256, n > 0 else { continue }
            entries.append(Entry(start: start, length: length, logp: 0, blocked: unwanted))
            counts.append(Double(n))
        }
        let total = log(counts.reduce(0, +))
        self.init(geometry, text, zip(entries, counts).map { e, n in
            Entry(start: e.start, length: e.length, logp: Float(log(n) - total), blocked: e.blocked)
        })
    }

    public func word(_ id: Int) -> String {
        let start = Int(wordStart[id])
        return String(decoding: UnsafeRawBufferPointer(rebasing: text.raw[start..<start + Int(wordLength[id])]), as: UTF8.self)
    }

    @inline(__always) func keys(_ id: Int) -> UnsafeBufferPointer<UInt8> {
        let start = Int(keyStart[id])
        return UnsafeBufferPointer(start: keys + start, count: Int(keyStart[id + 1]) - start)
    }

    @inline(__always) func path(_ id: Int) -> UnsafeBufferPointer<UInt8> {
        UnsafeBufferPointer(start: paths + Int(keyStart[id]), count: Int(pathLength[id]))
    }

    func ids(firstKey k: Int) -> UnsafeBufferPointer<UInt32> { UnsafeBufferPointer(start: byKey + bucket[k], count: bucket[k + 1] - bucket[k]) }

    /// Id of `word` ignoring case, or -1.
    public func find(_ word: String) -> Int {
        guard count > 0 else { return -1 }
        let wanted = word.utf16.map(lowercase)
        var slot = Int(wanted.reduce(Self.seed, Self.mix)) & mask
        while slots[slot] != 0 {
            let id = Int(slots[slot]) - 1
            if matches(id, wanted) { return id }
            slot = (slot + 1) & mask
        }
        return -1
    }

    // --- Text -----------------------------------------------------------------------------------------

    private static let seed: UInt32 = 2_166_136_261
    @inline(__always) private static func mix(_ h: UInt32, _ u: UInt16) -> UInt32 {
        var h = (h ^ UInt32(u)) &* 16_777_619
        h ^= h >> 15
        return h
    }

    /// Calls `use` with the UTF-16 units of UTF-8 text; the dictionaries have nothing beyond three bytes.
    @inline(__always) private static func units(_ raw: UnsafeRawBufferPointer, _ start: Int, _ length: Int, _ use: (UInt16) -> Void) {
        var i = start
        let end = start + length
        while i < end {
            let b = UInt16(raw[i])
            if b < 0x80 { use(b); i += 1 }
            else if b < 0xE0, i + 1 < end { use((b & 0x1F) << 6 | UInt16(raw[i + 1]) & 0x3F); i += 2 }
            else if b < 0xF0, i + 2 < end { use((b & 0x0F) << 12 | (UInt16(raw[i + 1]) & 0x3F) << 6 | UInt16(raw[i + 2]) & 0x3F); i += 3 }
            else { use(0xFFFD); i += 4 }
        }
    }

    private func matches(_ id: Int, _ wanted: [UInt16]) -> Bool {
        var i = 0
        var equal = true
        Self.units(text.raw, Int(wordStart[id]), Int(wordLength[id])) { unit in
            if i >= wanted.count || lowercase(unit) != wanted[i] { equal = false }
            i += 1
        }
        return equal && i == wanted.count
    }

    private func same(_ a: Int, _ b: Int) -> Bool {
        var units = [UInt16]()
        Self.units(text.raw, Int(wordStart[b]), Int(wordLength[b])) { units.append(lowercase($0)) }
        return matches(a, units)
    }
}

/// A lexicon used with a log-probability `penalty` (0 for the keyboard's own language) and, when the
/// previous word is known, a `gain` per word for how well it follows.
final class Source: @unchecked Sendable {
    let lexicon: Lexicon
    let penalty: Float
    let gain: UnsafeMutablePointer<Float>?

    init(_ lexicon: Lexicon, penalty: Float = 0, withGain: Bool = false) {
        self.lexicon = lexicon
        self.penalty = penalty
        gain = withGain ? .allocate(capacity: lexicon.count + 1) : nil
        gain?.initialize(repeating: 0, count: lexicon.count + 1)
    }

    deinit { gain?.deallocate() }

    @inline(__always) func prior(_ id: Int) -> Float { lexicon.logp[id] - penalty + (gain?[id] ?? 0) }
}

struct Candidate {
    let word: String
    let score: Float
    var editCost: Float = 0
    var completion = false
}

/// Keeps the best `limit` distinct words.
struct TopK {
    let limit: Int
    private(set) var items = [Candidate]()
    private(set) var threshold = -Float.infinity

    init(_ limit: Int) { self.limit = limit }

    mutating func add(_ c: Candidate) {
        if c.score <= threshold { return }
        if let same = items.firstIndex(where: { $0.word == c.word }) {
            if items[same].score >= c.score { return }
            items.remove(at: same)
        }
        items.insert(c, at: items.firstIndex { $0.score < c.score } ?? items.count)
        if items.count > limit { items.removeLast() }
        threshold = items.count < limit ? -.infinity : items.last!.score
    }
}
