import XCTest
@testable import MyKBoardCore

/// Simulated typing and gliding, the same as in the Android project. Slow without optimisation, so run
/// `swift test -c release -Xswiftc -enable-testing --parallel`.
class AccuracyTests: XCTestCase {
    /// Nil in this class itself, whose tests are skipped; there is a subclass per language.
    var lang: Lang? { nil }

    override func setUpWithError() throws { try XCTSkipIf(lang == nil) }

    func testGliding() {
        let lex = Support.lexicon(lang!)
        let draw = Support.Draw(lex, power: 0.7) { lex.path($0).count >= 2 }
        for (noise, needed) in [(Float(0.15), 0.9), (0.25, 0.85), (0.35, 0.7)] {
            let rnd = JavaRandom(42)
            var first = 0, four = 0, worst = 0.0
            let n = 600, start = Date()
            for _ in 0..<n {
                let word = lex.word(draw.id(rnd))
                let (x, y) = Support.trace(lex.geometry, word, rnd, noise)
                let began = Date()
                let found = GlideDecoder.decode(x, y, [Source(lex)]).map(\.word)
                worst = max(worst, -began.timeIntervalSinceNow)
                if found.first == word { first += 1 }
                if found.prefix(4).contains(word) { four += 1 }
            }
            print(String(format: "GLIDE %@ noise %.2f: top1 %.1f%%  top4 %.1f%%  avg %.2f ms  worst %.1f ms", lang!.id, noise,
                         100 * Double(first) / Double(n), 100 * Double(four) / Double(n), -start.timeIntervalSinceNow * 1000 / Double(n), worst * 1000))
            XCTAssertGreaterThan(Double(four) / Double(n), needed)
        }
    }

    /// Share of `words` that end up as meant after space, in percent.
    private func right(_ engine: Engine, _ words: [TapTyping.Typed], _ touches: Bool) -> Double {
        100 / Double(words.count) * Double(words.filter {
            (engine.tap($0.text, touches: touches ? $0.touches : nil).correction ?? $0.text).lowercased() == $0.meant.lowercased()
        }.count)
    }

    func testTouchesHelp() {
        let engine = Support.engine(lang!)
        for spread: Float in [0.18, 0.25, 0.32] {
            let typing = TapTyping(lang!, JavaRandom(11), spread)
            let words = (0..<1000).map { _ in typing.type(typing.word()) }
            let plain = right(engine, words, false), touched = right(engine, words, true)
            print(String(format: "TAP %@ spread %.2f: %.1f%% right without touches, %.1f%% with", lang!.id, spread, plain, touched))
            XCTAssertGreaterThanOrEqual(touched, plain)
        }
    }

    /// Made-up words typed cleanly: knowing the touches must not make autocorrect more eager.
    func testUnknownWordsAreLeftAlone() {
        let engine = Support.engine(lang!)
        let typing = TapTyping(lang!, JavaRandom(12), 0.12), rnd = JavaRandom(13)
        var words = [TapTyping.Typed](), made = 0
        while made < 600 {
            let word = typing.word() + typing.word()
            guard (5...10).contains(word.count), !engine.isKnown(word) else { continue }
            made += 1
            let typed = typing.type(word)
            if typed.text == typed.meant && rnd.nextInt(2) == 0 { words.append(typed) }
        }
        let plain = right(engine, words, false), touched = right(engine, words, true)
        print(String(format: "TAP %@ unknown words kept: %.1f%% without touches, %.1f%% with", lang!.id, plain, touched))
        XCTAssertGreaterThanOrEqual(touched, plain - 1) // one or two words touched at the edge of a key
    }
}

final class AccuracyEnTests: AccuracyTests { override var lang: Lang? { .en } }
final class AccuracySvTests: AccuracyTests { override var lang: Lang? { .sv } }
final class AccuracyFaTests: AccuracyTests { override var lang: Lang? { .fa } }
