import XCTest
@testable import MyKBoardCore

final class EngineTests: XCTestCase {
    private func assertKept(_ engine: Engine, _ words: [String], line: UInt = #line) {
        for w in words { XCTAssertNil(engine.tap(w).correction, w, line: line) }
    }

    func testEnglish() {
        let en = Support.engine(.en)
        for (typed, right) in [("teh", "the"), ("Teh", "The"), ("dont", "don't"), ("im", "I'm"), ("i", "I"), ("monday", "Monday")] {
            XCTAssertEqual(en.tap(typed).correction, right)
        }
        assertKept(en, ["hello", "its", "well", "were", "iPhone", "h2o", "NASA", "go", "xkcdq"])
    }

    func testSwedishMixedWithEnglish() {
        let sv = Support.engine(.sv)
        XCTAssertEqual(sv.tap("ocksa").correction, "också")
        assertKept(sv, ["har", "här", "for", "för", "yesterday", "i", "sommarstuga", "hans"])
        XCTAssertTrue(sv.tap("yesterd").words.contains("yesterday"))
        sv.mixSecondary = false
        XCTAssertFalse(sv.tap("yesterd").words.contains("yesterday"))
    }

    func testPersian() {
        let fa = Support.engine(.fa)
        XCTAssertEqual(fa.tap("میخوام").correction, "می\(zwnj)خوام")
        XCTAssertEqual(fa.tap("اب").correction, "آب")
        assertKept(fa, ["سلام", "با", "از", "کتاب", "مریم"])
    }

    func testLearnsNewWords() {
        let en = Support.engine(.en)
        XCTAssertFalse(en.tap("quill").words.contains("Quillonix"))
        en.learn("Quillonix")
        en.learn("Quillonix")
        XCTAssertTrue(en.tap("quill").words.contains("Quillonix"))
        assertKept(en, ["Quillonix"])
        let copy = Support.engine(.en)
        copy.user.load(en.user.dump(), copy.isOffered)
        XCTAssertTrue(copy.tap("quill").words.contains("Quillonix"))
    }

    func testAlwaysHasANextWord() {
        for lang in Lang.allCases {
            let engine = Support.engine(lang)
            for previous in [nil, Engine.sentence, "Quillonix", "nerd", "webbref"] {
                XCTAssertEqual(Set(engine.next(previous, limit: 3)).count, 3, "\(lang) \(previous ?? "nil")")
            }
        }
    }

    /// Misspellings listed in LANG.fix must not be dictionary words, and their right words must be.
    func testCorrectsCommonMisspellings() throws {
        for lang in Lang.allCases {
            let engine = Support.engine(lang), words = Support.lexicon(lang)
            let lines = try String(contentsOf: Support.folder.appendingPathComponent("\(lang.id).fix"), encoding: .utf8).split(separator: "\n")
            XCTAssertGreaterThan(lines.count, 40)
            for line in lines {
                let pair = line.split(separator: "\t").map(String.init)
                XCTAssertLessThan(words.find(pair[0]), 0, pair[0])
                for w in pair[1].split(separator: " ") { XCTAssertGreaterThanOrEqual(words.find(String(w)), 0, String(w)) }
                XCTAssertEqual(engine.tap(pair[0], previous: Engine.sentence).correction?.lowercased(), pair[1].lowercased())
            }
        }
        XCTAssertEqual(Support.engine(.en).tap("wierd", previous: Engine.sentence).correction, "weird")
    }

    func testACorrectionMustBeRejectedTwice() {
        let en = Support.engine(.en)
        en.rejectCorrection("teh")
        XCTAssertEqual(en.tap("teh").correction, "the")
        en.rejectCorrection("teh")
        assertKept(en, ["teh"])
    }

    func testUnlearnsAWordTheUserReturnedTo() {
        let en = Support.engine(.en)
        en.learn("zorbly", previous: "good morning")
        let before = en.user.all()
        en.learn("zorbly", times: 2, previous: "good morning")
        en.learn("hello", previous: "<s>")
        XCTAssertTrue(en.user.isLearned("zorbly"))
        XCTAssertTrue(en.tap("zorbl").words.contains("zorbly"))
        en.unlearn("hello", previous: "<s>")
        en.unlearn("zorbly", times: 2, previous: "good morning")
        XCTAssertEqual(en.user.all(), before)
        XCTAssertFalse(en.tap("zorbl").words.contains("zorbly"))
        en.unlearn("zorbly", times: 2, previous: "good morning")
        en.unlearn("neverseen", previous: "good")
        XCTAssertEqual(en.user.all(), [:])
    }

    func testForgetsOneWord() {
        let en = Support.engine(.en)
        en.learn("teh", times: 2, previous: "don't")
        en.learn("Teh", times: 2)
        en.learn("cat", previous: "teh")
        en.learn("Quillonix", times: 2, previous: "hello")
        XCTAssertTrue(en.user.remembers("TEH"))
        XCTAssertTrue(en.forget("teh"))
        XCTAssertEqual(en.tap("teh").correction, "the")
        XCTAssertFalse(en.user.dump().lowercased().contains("teh"))
        XCTAssertFalse(en.forget("teh"))
        assertKept(en, ["Quillonix"])
        XCTAssertTrue(en.next("hello").contains("Quillonix"))
        XCTAssertEqual(en.user.count("cat"), 1)
    }

    func testLayoutsFillTheirWidth() {
        for lang in Lang.allCases {
            for layout in [Layouts.letters(lang), Layouts.lettersWithDigits(lang), Layouts.symbols(lang, second: false), Layouts.symbols(lang, second: true)] {
                for row in layout.rows {
                    let width = row.reduce(0) { $0 + $1.weight }
                    XCTAssertTrue(width <= layout.columns && width >= layout.columns - 1, "\(lang) row \(width) of \(layout.columns)")
                }
            }
            XCTAssertEqual(Layouts.lettersWithDigits(lang).rows[0].count, 10)
        }
    }

    func testContextDecidesBetweenWords() {
        let en = Support.engine(.en)
        XCTAssertEqual(en.next("thank").first, "you")
        XCTAssertTrue(en.next("going").contains("to"))
        let fa = Support.engine(.fa)
        XCTAssertEqual(fa.next("دوست").first, "دارم")
        // Same path as many shorter words; the previous word settles it.
        let (x, y) = Support.trace(fa.geometry, "دارم", JavaRandom(1), 0.2)
        XCTAssertEqual(fa.glide(x, y, previous: "دوست").first, "دارم")
    }

    func testLearnsPairs() {
        let en = Support.engine(.en)
        for _ in 0..<3 { en.learn("keyboard", previous: "glide") }
        XCTAssertEqual(en.next("glide").first, "keyboard")
        let copy = Support.engine(.en)
        copy.user.load(en.user.dump(), copy.isOffered)
        XCTAssertEqual(copy.next("glide").first, "keyboard")
    }

    func testSwearWordsAreNeverOfferedUnlessTaught() {
        let en = Support.engine(.en)
        XCTAssertFalse(en.tap("shi").words.contains("shit"))
        XCTAssertFalse(en.tap("fuckin").words.dropFirst().contains("fucking"))
        assertKept(en, ["shit"])
        en.learn("shit", times: 2)
        XCTAssertTrue(en.tap("shi").words.contains("shit"))
    }

    func testSwedishCompoundsAndPersianEndings() {
        assertKept(Support.engine(.sv), ["sommarstugedörr", "tangentbordsapp", "köksbordslampa"])
        let fa = Support.engine(.fa)
        XCTAssertEqual(fa.tap("گوشیهاتون").correction, "گوشی\(zwnj)هاتون")
        assertKept(fa, ["گوشیمون"])
    }

    func testFindsThePreviousWord() {
        for (text, word) in [("", Engine.sentence), ("Hello. ", Engine.sentence), ("سلام؟ ", Engine.sentence), ("I don’t ", "don't"),
                             ("well, ", "well"), ("من می\(zwnj)خوام ", "می\(zwnj)خوام"), ("One.\n", Engine.sentence)] {
            XCTAssertEqual(Engine.previousWord(text), word, text)
        }
        XCTAssertNil(Engine.previousWord("room 42 "))
    }

    func testGlobeSkipsLanguagesThatAreOff() {
        let all = Set(Lang.allCases)
        XCTAssertEqual(Lang.after(.en, all), .sv)
        XCTAssertEqual(Lang.after(.fa, all), .en)
        XCTAssertEqual(Lang.after(.en, [.en, .fa]), .fa)
        XCTAssertEqual(Lang.after(.sv, [.en, .fa]), .fa) // the one in use was turned off
        XCTAssertEqual(Lang.after(.fa, [.fa]), .fa)
    }

    func testDictionariesHoldRealWords() {
        let en = Support.engine(.en)
        XCTAssertEqual(en.tap("amd").correction, "and")
        XCTAssertEqual(en.tap("yoi").correction, "you")
        XCTAssertEqual(en.tap("Ofcourse").correction, "Of course")
        let sv = Support.engine(.sv)
        for w in ["bära", "saga", "täck", "rått", "hälla"] { XCTAssertTrue(sv.isOffered(w), w) }
        for w in ["halsa", "ocksa", "frän"] { XCTAssertFalse(sv.isOffered(w), w) }
    }

    func testRareWordsAreLeftAlone() {
        let en = Support.engine(.en)
        assertKept(en, ["taxidermist", "croupier", "seashells", "exude", "Porcupines", "dog's", "taxidermist's"])
        XCTAssertFalse(en.tap("seashel").words.contains("seashells")) // recognised, never suggested
        assertKept(Support.engine(.sv), ["bära", "humorlös", "lejontämjare", "Haralds"])
        assertKept(Support.engine(.fa), ["لذیذترین", "قتلگاه"])
        // Slips that happen to be rare words, and short forms without their apostrophe.
        XCTAssertEqual(en.tap("jame").correction, "name")
        XCTAssertEqual(en.tap("cant").correction, "can't")
        XCTAssertEqual(en.tap("tomorow").correction, "tomorrow")
    }

    func testContextIsTwoWords() {
        let s = Engine.sentence
        for (text, context) in [("Say good morning ", "good morning"), ("Yes. well, ", "\(s) well"), ("hi ", "\(s) hi"),
                                ("20 people ", "people"), ("See you. ", s)] {
            XCTAssertEqual(Engine.context(text), context)
        }
        XCTAssertNil(Engine.context("room 42 "))
        XCTAssertEqual(Engine.context("see you", "soon"), "you soon")
        XCTAssertEqual(Engine.context("من", "فکر کردم"), "فکر کردم")
        XCTAssertEqual(Engine.context(nil, "hi"), "hi")
    }

    func testTwoWordsPredictBetterThanOne() {
        let en = Support.engine(.en)
        XCTAssertEqual(en.next("want you").first, "to")
        XCTAssertFalse(en.next("the look", limit: 3).contains("forward"))
        XCTAssertTrue(en.next("nice to").contains("meet") || en.next("nice to").contains("you"))
    }

    func testHabitsGuideTypingAndGlidingGradually() {
        let en = Support.engine(.en)
        let (x, y) = Support.trace(en.geometry, "our", JavaRandom(2), 0.1)
        let before = en.glide(x, y, previous: "this or").first
        en.learn("out", previous: "that or") // once, and after another word
        XCTAssertEqual(en.glide(x, y, previous: "this or").first, before)
        XCTAssertNotEqual(en.tap("sk", previous: "we love").words.first, "skiing")
        for _ in 0..<3 { en.learn("skiing", previous: "we love") }
        XCTAssertEqual(en.tap("sk", previous: "we love").words.first, "skiing")
    }

    func testOneUseDoesNotCrowdOutGoodGuesses() {
        let en = Support.engine(.en)
        let before = en.next("see you", limit: 2)
        en.learn("know", previous: "do you")
        XCTAssertEqual(en.next("see you", limit: 2), before)
    }

    func testLearnsWhatFollowsTwoWords() {
        let en = Support.engine(.en)
        for _ in 0..<3 { en.learn("skiing", previous: "we love"); en.learn("chess", previous: "they love") }
        XCTAssertTrue(en.next("we love", limit: 3).contains("skiing") && !en.next("we love", limit: 3).contains("chess"))
        XCTAssertTrue(en.next("they love", limit: 3).contains("chess") && !en.next("they love", limit: 3).contains("skiing"))
        for _ in 0..<20 { en.learn("skiing", previous: "we love") }
        XCTAssertEqual(en.next("we love").first, "skiing")
        en.forget("love")
        XCTAssertFalse(en.user.all().keys.contains { $0.contains("love") })
    }

    func testFiles() {
        let glide = GlideLog.Entry(lang: .fa, chosen: "سلام", first: "سلامت", previous: nil, xs: [1, 1.25, 3], ys: [0.5, 0.5, 2.5])
        XCTAssertEqual(GlideLog.decode(GlideLog.encode(glide)), glide)
        XCTAssertNil(GlideLog.decode("nonsense"))

        let entries = [WordsFile.Entry(lang: .en, word: "Quillonix", count: 2), .init(lang: .sv, word: "god morgon", count: 4),
                       .init(lang: .sv, word: "<s> hej", count: 4), .init(lang: .fa, word: "می\(zwnj)خوام", count: 9)]
        XCTAssertEqual(WordsFile.read(WordsFile.write(entries)), entries)
        XCTAssertEqual(WordsFile.read("\u{FEFF}" + WordsFile.write(entries).replacingOccurrences(of: "\n", with: "\r\n")), entries)
        XCTAssertNil(WordsFile.read(""))
        XCTAssertNil(WordsFile.read("hello\nen\tword\t3"))
        let damaged = WordsFile.write([]) + "en\tgood\t3\nxx\tbad\t3\nen\tfour words are wrong\t3\nen\tbad\t-1\nen\tbad\nen\t123\t4\n"
        XCTAssertEqual(WordsFile.read(damaged)?.map(\.word), ["good"])
    }

    func testMergeKeepsLargerCounts() {
        let en = Support.engine(.en)
        en.learn("Quillonix", times: 5)
        for _ in 0..<2 { en.user.merge(["Quillonix": 3, "Kboardy": 2], en.isOffered) }
        XCTAssertEqual(en.user.all(), ["Quillonix": 5, "Kboardy": 2])
        XCTAssertTrue(en.tap("kboard").words.contains("Kboardy"))
    }

    func testCleanGlides() {
        for (lang, words) in [(Lang.en, ["hello", "keyboard", "the", "because", "tomorrow", "don't"]),
                              (.sv, ["också", "människor", "behöver", "språk", "för", "yesterday", "fortfarande"]),
                              (.fa, ["سلام", "می\(zwnj)کنم", "خیلی", "دوست"])] {
            let engine = Support.engine(lang)
            for w in words {
                let (x, y) = Support.trace(engine.geometry, w, JavaRandom(1), 0)
                XCTAssertEqual(engine.glide(x, y).first, w)
            }
            XCTAssertEqual(engine.glide([1, 1.01], [1, 1]), []) // too short to be a glide
        }
    }

    func testTouchesFollowTheWord() {
        var r = Touches.Recorder()
        r.add(0, 1, 1); r.add(1, 2, 1); r.add(2, 3, 1)
        r.add(1, 9, 1) // two letters deleted, one typed
        XCTAssertEqual(r.of(2)?.xs, [1, 9])
        XCTAssertNil(r.of(3))
        r.add(0, 5, 1) // a new word
        XCTAssertEqual(r.of(1)?.xs, [5])
    }
}
