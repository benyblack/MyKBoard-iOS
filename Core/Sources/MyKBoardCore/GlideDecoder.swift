import Foundation

/// Finds the words whose key sequence best explains a finger trace.
///
/// The trace is aligned to a word's keys with dynamic programming: every trace point belongs to the
/// straight line between two consecutive keys, in order. A word pays for how far the trace strays
/// from those lines, how far it passes from each key, and how much its length differs from the
/// ideal path. Word frequency then settles what the trace leaves open ("pit" / "pot" / "put").
///
/// Stateless, so it can run on several threads at once. Coordinates are key units (see `KeyGeometry`).
public enum GlideDecoder {
    public struct Weights: Sendable {
        public var key: Float = 2.4
        public var line: Float = 2.6
        public var length: Float = 7
        public var prior: Float = 0.48
        public init() {}
    }

    private static let step: Float = 0.25
    private static let maxPoints = 160
    private static let maxKeys = 64
    private static let endRadius2: Float = 1.7 * 1.7

    static func decode(_ xs: [Float], _ ys: [Float], _ sources: [Source], limit: Int = 8, _ w: Weights = Weights()) -> [Candidate] {
        guard xs.count >= 2, let geo = sources.first?.lexicon.geometry else { return [] }
        var length: Float = 0
        for i in 1..<xs.count { length += hypot(xs[i] - xs[i - 1], ys[i] - ys[i - 1]) }
        if length < 0.3 { return [] }

        let n = min(max(Int((length / step).rounded(.up)), 16), maxPoints)
        let (gx, gy) = resample(xs, ys, length, n)
        let lineWeight = w.line * length / Float(n)
        let keyCount = geo.size
        let startCost = (0..<keyCount).map { sq(geo.x[$0] - gx[0]) + sq(geo.y[$0] - gy[0]) }
        let endCost = (0..<keyCount).map { sq(geo.x[$0] - gx[n - 1]) + sq(geo.y[$0] - gy[n - 1]) }
        var keyDist = [Float](repeating: 0, count: keyCount * n) // by key, then point
        for k in 0..<keyCount { for i in 0..<n { keyDist[k * n + i] = w.key * (sq(geo.x[k] - gx[i]) + sq(geo.y[k] - gy[i])) } }
        var between = [Float](repeating: 0, count: keyCount * keyCount)
        for a in 0..<keyCount { for b in 0..<keyCount { between[a * keyCount + b] = hypot(geo.x[b] - geo.x[a], geo.y[b] - geo.y[a]) } }
        var cost = [Float](repeating: 0, count: maxKeys)
        var top = TopK(limit)

        gx.withUnsafeBufferPointer { gx in gy.withUnsafeBufferPointer { gy in
        geo.x.withUnsafeBufferPointer { kx in geo.y.withUnsafeBufferPointer { ky in
        keyDist.withUnsafeBufferPointer { keyDist in cost.withUnsafeMutableBufferPointer { cost in
            let trace = Trace(gx: gx, gy: gy, kx: kx, ky: ky, keyDist: keyDist, lineWeight: lineWeight)
            for source in sources {
                let lex = source.lexicon
                for first in 0..<keyCount where startCost[first] <= endRadius2 {
                    for id in lex.ids(firstKey: first) {
                        let id = Int(id)
                        let path = lex.path(id)
                        let m = path.count
                        if m < 2 || m > maxKeys || lex.blocked[id] { continue }
                        let last = Int(path[m - 1])
                        if endCost[last] > endRadius2 { continue }

                        let base = w.prior * source.prior(id)
                        if base - w.key * (startCost[first] + endCost[last]) <= top.threshold { continue }
                        var ideal: Float = 0
                        for k in 1..<m { ideal += between[Int(path[k - 1]) * keyCount + Int(path[k])] }
                        if abs(ideal - length) > 1.5 + 0.5 * max(ideal, length) { continue }
                        let fixed = base - w.length * sq(log((length + 0.5) / (ideal + 0.5)))
                        let budget = fixed - top.threshold
                        if budget <= 0 { continue }

                        let aligned = align(trace, path, cost, budget)
                        if aligned < budget { top.add(Candidate(word: lex.word(id), score: fixed - aligned)) }
                    }
                }
            }
        }}}}}}
        return top.items
    }

    private struct Trace {
        let gx, gy, kx, ky, keyDist: UnsafeBufferPointer<Float>
        let lineWeight: Float
    }

    /// Cheapest in-order assignment of trace points to the lines between keys, or infinity above `budget`.
    private static func align(_ t: Trace, _ path: UnsafeBufferPointer<UInt8>, _ cost: UnsafeMutableBufferPointer<Float>, _ budget: Float) -> Float {
        let segments = path.count - 1
        let n = t.gx.count
        for s in 0..<segments { cost[s] = .infinity }
        for i in 0..<n {
            var best = Float.infinity
            var s = min(segments - 1, i)
            while s >= 0 {
                defer { s -= 1 }
                let from = Int(path[s])
                let enter = s > 0 ? cost[s - 1] + t.keyDist[from * n + i] : i == 0 ? t.keyDist[from * n] : .infinity
                let c = min(cost[s], enter)
                if c >= budget {
                    cost[s] = .infinity
                    continue
                }
                let to = Int(path[s + 1])
                let dx = t.kx[to] - t.kx[from], dy = t.ky[to] - t.ky[from]
                let px = t.gx[i] - t.kx[from], py = t.gy[i] - t.ky[from]
                let along = min(max((px * dx + py * dy) / (dx * dx + dy * dy), 0), 1)
                let new = c + t.lineWeight * (sq(px - along * dx) + sq(py - along * dy))
                cost[s] = new
                if new < best { best = new }
            }
            if best >= budget { return .infinity }
        }
        return cost[segments - 1] + t.keyDist[Int(path[segments]) * n + n - 1]
    }

    /// `n` points at equal distances along the trace.
    private static func resample(_ xs: [Float], _ ys: [Float], _ length: Float, _ n: Int) -> ([Float], [Float]) {
        let step = length / Float(n - 1)
        var gx = [xs[0]], gy = [ys[0]]
        var walked: Float = 0
        for i in 1..<xs.count {
            let segment = hypot(xs[i] - xs[i - 1], ys[i] - ys[i - 1])
            while gx.count < n - 1, segment > 0, walked + segment >= Float(gx.count) * step {
                let t = (Float(gx.count) * step - walked) / segment
                gx.append(xs[i - 1] + t * (xs[i] - xs[i - 1]))
                gy.append(ys[i - 1] + t * (ys[i] - ys[i - 1]))
            }
            walked += segment
        }
        while gx.count < n { gx.append(xs.last!); gy.append(ys.last!) }
        return (gx, gy)
    }

    @inline(__always) private static func sq(_ v: Float) -> Float { v * v }
}
