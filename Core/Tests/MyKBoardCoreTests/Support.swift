import Foundation
@testable import MyKBoardCore

/// java.util.Random, so that simulated fingers miss in the same way as in the Android project's tests and the
/// numbers can be compared.
final class JavaRandom {
    private var seed: Int64
    private var spare: Double?

    init(_ seed: Int64) { self.seed = (seed ^ 0x5DEECE66D) & ((1 << 48) - 1) }

    private func next(_ bits: Int) -> Int32 {
        seed = (seed &* 0x5DEECE66D &+ 0xB) & ((1 << 48) - 1)
        return Int32(truncatingIfNeeded: seed >> (48 - bits))
    }

    func nextInt(_ bound: Int32) -> Int {
        if bound & -bound == bound { return Int(Int32(truncatingIfNeeded: (Int64(bound) * Int64(next(31))) >> 31)) }
        while true {
            let bits = next(31), value = bits % bound
            if bits &- value &+ (bound - 1) >= 0 { return Int(value) }
        }
    }

    func nextFloat() -> Float { Float(next(24)) / Float(1 << 24) }
    func nextDouble() -> Double { Double(Int64(next(26)) << 27 + Int64(next(27))) * 0x1p-53 }

    func nextGaussian() -> Float {
        if let value = spare { spare = nil; return Float(value) }
        while true {
            let a = 2 * nextDouble() - 1, b = 2 * nextDouble() - 1, s = a * a + b * b
            if s >= 1 || s == 0 { continue }
            let m = (-2 * log(s) / s).squareRoot()
            spare = b * m
            return Float(a * m)
        }
    }
}

enum Support {
    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Dictionaries")

    static func lexicon(_ dict: Lang, layout: Lang? = nil) -> Lexicon {
        try! Lexicon(KeyGeometry(Layouts.letters(layout ?? dict)), file: folder.appendingPathComponent("\(dict.id).txt"))
    }

    static func engine(_ lang: Lang) -> Engine { try! Engine(lang, folder: folder) }

    /// A synthetic finger trace: every key is missed by a random amount, corners are rounded, and the
    /// whole line drifts and wobbles. `noise` is the standard deviation of the misses in key widths.
    static func trace(_ geo: KeyGeometry, _ word: String, _ rnd: JavaRandom, _ noise: Float) -> ([Float], [Float]) {
        let keys = geo.keysOf(word).map(Int.init)
        let driftX = rnd.nextGaussian() * noise * 0.4, driftY = rnd.nextGaussian() * noise * 0.4
        let kx = keys.map { geo.x[$0] + driftX + rnd.nextGaussian() * noise }
        let ky = keys.map { geo.y[$0] + driftY + rnd.nextGaussian() * noise * 0.8 }
        var px = [Float](), py = [Float]()
        for k in 1..<keys.count {
            let steps = max(1, Int((hypot(kx[k] - kx[k - 1], ky[k] - ky[k - 1]) / 0.08).rounded(.up)))
            for s in 0..<steps {
                px.append(kx[k - 1] + (kx[k] - kx[k - 1]) * Float(s) / Float(steps))
                py.append(ky[k - 1] + (ky[k] - ky[k - 1]) * Float(s) / Float(steps))
            }
        }
        px.append(kx.last!); py.append(ky.last!)
        let phase = rnd.nextFloat() * 6
        func smooth(_ p: [Float], _ wobble: Float) -> [Float] {
            p.indices.map { i in
                let half = min(4, i, p.count - 1 - i) // rounds corners over about 0.7 key widths
                let mean = p[(i - half)...(i + half)].reduce(0.0) { $0 + Double($1) } / Double(2 * half + 1)
                return Float(mean) + wobble * sin(phase + Float(i) * 0.08 * Float.pi / 2)
            }
        }
        return (smooth(px, 0.05), smooth(py, 0.05))
    }

    /// Draws words by frequency, flattened by `power` to favour longer ones.
    struct Draw {
        let lex: Lexicon
        private var cumulative = [Float]()

        init(_ lex: Lexicon, power: Float, _ use: (Int) -> Bool) {
            self.lex = lex
            var sum: Float = 0
            for i in 0..<lex.count {
                if use(i) { sum += exp(power * lex.logp[i]) }
                cumulative.append(sum)
            }
        }

        func id(_ rnd: JavaRandom) -> Int {
            let wanted = rnd.nextFloat() * cumulative.last!
            var low = 0, high = cumulative.count - 1
            while low <= high {
                let mid = (low + high) / 2
                if cumulative[mid] < wanted { low = mid + 1 } else if cumulative[mid] > wanted { high = mid - 1 } else { return mid }
            }
            return low
        }
    }
}

/// Types words with a synthetic, imprecise finger.
final class TapTyping {
    struct Typed { let meant: String, text: String, touches: Touches }

    private let lex: Lexicon
    private let rnd: JavaRandom
    private let spread: Float
    private let letters: [Layout.Placed]
    private let draw: Support.Draw

    init(_ lang: Lang, _ rnd: JavaRandom, _ spread: Float) {
        self.rnd = rnd
        self.spread = spread
        let lex = Support.lexicon(lang)
        self.lex = lex
        let letters = Layouts.letters(lang).placed.filter(\.key.isLetter)
        self.letters = letters
        let known = Set(letters.map(\.key.text))
        draw = Support.Draw(lex, power: 0.8) { i in
            let w = lex.word(i)
            return w.unicodeScalars.count >= 2 && !lex.blocked[i] && w.unicodeScalars.allSatisfy { known.contains(String($0)) }
        }
    }

    func word() -> String { lex.word(draw.id(rnd)) }

    /// Besides imprecise touches, one word in fifteen has a letter left out, doubled or swapped.
    func type(_ meant: String) -> Typed {
        var word = Array(meant)
        if word.count > 3 && rnd.nextInt(15) == 0 {
            let i = 1 + rnd.nextInt(Int32(word.count - 2))
            switch rnd.nextInt(3) {
            case 0: word.remove(at: i)
            case 1: word.insert(word[i], at: i)
            default: word.swapAt(i, i + 1)
            }
        }
        let geo = lex.geometry
        let keys = geo.keysOf(String(word)).map(Int.init)
        let xs = keys.map { geo.x[$0] + rnd.nextGaussian() * spread }
        let ys = keys.map { min(max(geo.y[$0] + rnd.nextGaussian() * spread * 0.8, 0.01), 2.99) }
        let text = zip(xs, ys).map { x, y in
            letters.filter { $0.row == Int(y) }.min { abs($0.centerX - x) < abs($1.centerX - x) }!.key.text
        }.joined()
        return Typed(meant: meant, text: text, touches: Touches(xs: xs, ys: ys))
    }
}
