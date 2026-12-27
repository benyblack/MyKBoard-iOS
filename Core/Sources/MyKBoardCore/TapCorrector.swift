import Foundation

/// Where the finger came down for each UTF-16 unit of a word, in key units; NaN where that isn't known.
public struct Touches: Sendable {
    public var xs: [Float]
    public var ys: [Float]
    public init(xs: [Float], ys: [Float]) { self.xs = xs; self.ys = ys }

    /// Collects touches while a word is typed. The word itself may shrink or restart in the meantime.
    public struct Recorder: Sendable {
        private var xs = [Float]()
        private var ys = [Float]()
        public init() {}

        /// The word had `length` units and gets one more.
        public mutating func add(_ length: Int, _ x: Float, _ y: Float) {
            if xs.count > length { xs.removeLast(xs.count - length); ys.removeLast(ys.count - length) }
            while xs.count < length { xs.append(.nan); ys.append(.nan) }
            xs.append(x)
            ys.append(y)
        }

        /// Touches of a word of `length` units, or nil if they weren't all recorded.
        public func of(_ length: Int) -> Touches? {
            length == 0 || length > xs.count ? nil : Touches(xs: Array(xs[..<length]), ys: Array(ys[..<length]))
        }
    }
}

/// Completions and spelling corrections for a word typed key by key. Stateless.
enum TapCorrector {
    private static let completionCost: Float = 0.12
    private static let gapCost: Float = 0.9
    private static let doubleGap: Float = 0.4
    private static let swap: Float = 0.6
    private static let diacritic: Float = 0.35

    // How much a touch tells about the key that was meant. Checked with TapAccuracyTests, which also
    // watch that names and rare words are left alone.
    private static let edge: Float = 0.15 // cost of the neighbour when the touch is on the border between two keys
    private static let spread: Float = 0.42 // how far touches scatter, in key units
    private static let clearHit: Float = 0.6 // extra cost of another key when the touch is in the middle of one

    static func suggest(_ typed: String, _ sources: [Source], limit: Int = 8, touches: Touches? = nil) -> [Candidate] {
        guard let geo = sources.first?.lexicon.geometry else { return [] }
        let units = Array(typed.utf16)
        let keys = units.map(geo.keyOf).filter { $0 != KeyGeometry.none }
        let n = keys.count
        if n == 0 || n > 30 { return [] }
        let maxCost: Float = n <= 2 ? 0.7 : n <= 4 ? 1.3 : 2.2
        let editWeight: Float = n <= 2 ? 8 : 5
        let size = geo.size

        /// From the typed key to the one meant. Hitting the neighbouring key is a likelier slip than a distant one.
        func slips(_ a: Int) -> [Float] {
            (0..<size).map { b in
                a == b ? 0 : geo.isPlain(a, b) ? diacritic : min(1.2, 0.25 + 0.4 * geo.dist2(a, b).squareRoot())
            }
        }
        // Cost of having meant key b with the j-th touch, by j and then b.
        var meant = keys.map { slips(Int($0)) }
        if let touches, touches.xs.count == units.count {
            var j = 0
            for i in units.indices where geo.keyOf(units[i]) != KeyGeometry.none {
                if !touches.xs[i].isNaN { meant[j] = touchCosts(geo, Int(keys[j]), touches.xs[i], touches.ys[i], meant[j]) }
                j += 1
            }
        }
        let meantFlat = meant.flatMap { $0 }
        let gaps = keys.indices.map { $0 > 0 && keys[$0] == keys[$0 - 1] ? doubleGap : gapCost }
        var top = TopK(limit)
        // Rows of the edit-distance table for word positions i-2, i-1, i, one after another.
        var table = [Float](repeating: 0, count: 3 * (n + 1))

        keys.withUnsafeBufferPointer { keys in meantFlat.withUnsafeBufferPointer { meant in
        gaps.withUnsafeBufferPointer { gaps in table.withUnsafeMutableBufferPointer { table in
            var before = table.baseAddress!
            var previous = before + (n + 1)
            var row = previous + (n + 1)
            for source in sources {
                let lex = source.lexicon
                for first in 0..<size {
                    let near = geo.dist2(first, Int(keys[0])) < 1.7
                    if !near && !(n > 2 && first == Int(keys[1])) { continue }
                    for id in lex.ids(firstKey: first) {
                        let id = Int(id)
                        let word = lex.keys(id)
                        let m = word.count
                        if m < n - 2 || lex.blocked[id] { continue }
                        let prior = source.prior(id)
                        if prior <= top.threshold { continue }

                        row[0] = 0
                        for j in 1...n { row[j] = row[j - 1] + gaps[j - 1] }
                        var bestPrefix = Float.infinity
                        var i = 0
                        while i < m {
                            i += 1
                            (before, previous, row) = (previous, row, before)
                            let key = word[i - 1]
                            let skip = i > 1 && key == word[i - 2] ? doubleGap : gapCost
                            row[0] = previous[0] + skip
                            var least = row[0]
                            for j in 1...n {
                                var c = min(
                                    previous[j - 1] + meant[(j - 1) * size + Int(key)],
                                    min(previous[j] + skip, row[j - 1] + gaps[j - 1])
                                )
                                if i > 1, j > 1, key == keys[j - 2], word[i - 2] == keys[j - 1], key != word[i - 2] {
                                    c = min(c, before[j - 2] + swap)
                                }
                                row[j] = c
                                if c < least { least = c }
                            }
                            if i < m && row[n] <= maxCost { bestPrefix = min(bestPrefix, row[n] + completionCost * Float(m - i)) }
                            if least > maxCost { break }
                        }
                        let full = i == m ? row[n] : .infinity
                        if full <= maxCost && full <= bestPrefix + 0.2 {
                            let score = prior - editWeight * full
                            if score > top.threshold { top.add(Candidate(word: lex.word(id), score: score, editCost: full)) }
                        } else if bestPrefix.isFinite {
                            let score = prior - editWeight * bestPrefix - 1
                            if score > top.threshold { top.add(Candidate(word: lex.word(id), score: score, editCost: bestPrefix, completion: true)) }
                        }
                    }
                }
            }
        }}}}
        return top.items
    }

    /// A touch at the edge of a key says little about which of the two keys was meant; one in the middle, a lot.
    private static func touchCosts(_ geo: KeyGeometry, _ hit: Int, _ x: Float, _ y: Float, _ plain: [Float]) -> [Float] {
        func dist2(_ key: Int) -> Float {
            let dx = x - geo.x[key], dy = y - geo.y[key]
            return dx * dx + dy * dy
        }
        let own = dist2(hit)
        return (0..<geo.size).map { b in
            if b == hit { return 0 }
            let cost = min(max(edge + (dist2(b) - own) / (10 * spread * spread), 0.05), plain[b] + clearHit)
            return geo.isPlain(hit, b) ? min(cost, diacritic) : cost
        }
    }
}
