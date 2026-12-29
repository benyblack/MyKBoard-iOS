import Foundation

/// One language's dictionary, what follows what in it, and common misspellings with the right word.
public final class Language: @unchecked Sendable {
    public let lexicon: Lexicon
    let pairs: WordPairs
    let triples: WordTriples
    let fixes: [String: String]
    let rare: RareWords

    /// Reads the files of `dict` in `folder`, for typing on the keys of `layout`.
    public init(_ dict: Lang, layout: Lang, folder: URL) throws {
        func file(_ kind: String) -> URL { folder.appendingPathComponent("\(dict.id).\(kind)") }
        lexicon = try Lexicon(KeyGeometry(Layouts.letters(layout)), file: file("txt"))
        pairs = try WordPairs(file: file("ctx"))
        triples = try WordTriples(file: file("tri"))
        rare = try RareWords(file: file("rare"))
        var fixes = [String: String]()
        for line in try String(contentsOf: file("fix"), encoding: .utf8).split(separator: "\n") {
            let parts = line.split(separator: "\t").map(String.init)
            if parts.count == 2 { fixes[parts[0]] = parts[1] }
        }
        self.fixes = fixes
    }

    /// Calls `use` with the likely words after `previous`, a context as `Engine.context` returns it, and how much
    /// more likely each is there: ln(1 + 1.5 * P(word | previous) / P(word)).
    func followers(_ previous: String, _ use: (Int, Float) -> Void) {
        let words = previous.split(separator: " ").map(String.init)
        guard let last = words.last else { return }
        let b = row(last)
        if b < 0 { return }
        let a = words.count > 1 ? row(words[0]) : -1
        let both = a >= 0 ? triples.find(a, b) : -1
        if both < 0 { return pairs.forEach(b, use) }
        pairs.forEach(b) { id, gain in use(id, triples.others(both, gain)) }
        triples.forEach(both, use) // after the pairs, as it knows better
    }

    private func row(_ word: String) -> Int { word == Engine.sentence ? pairs.sentenceStart : lexicon.find(word) }
}

/// Suggestions for one keyboard language, optionally mixed with a `secondary` one.
public final class Engine: @unchecked Sendable {
    /// How near a guess below the best one must be to be used: about one swapped or missing letter.
    /// Looser values fix more typos but damage more names and rare words.
    private static let close: Float = 0.61

    /// What it takes to replace a rare word: a slip no bigger than one neighbouring key or two swapped ones, and
    /// a guess with this score. Of rare words typed right, two in a hundred are then changed (Persian: ten).
    private static let slip: Float = 0.7
    private static let certain: Float = -11

    /// Stands for the word before the first word of a sentence.
    public static let sentence = "<s>"

    // How often the user must have gone on after some words before that counts as much as the dictionary, for
    // the last two words and for the last one alone. Smaller values make one-off phrases crowd out good guesses.
    private static let habitAfterTwo: Float = 8
    private static let habitAfterOne: Float = 120
    private static let secondaryPenalty: Float = 2.5

    /// Weight of the previous word; the best value on held-out sentences.
    private static let contextWeight: Float = 1.4

    public let lang: Lang
    public let user: UserWords
    private let primary: Language
    private let secondary: Language?
    private var words: Lexicon { primary.lexicon }
    public var geometry: KeyGeometry { words.geometry }

    private let lock = NSLock()
    private var mixed = true
    private var cached: Context?

    public var mixSecondary: Bool {
        get { lock.withLock { mixed } }
        set { lock.withLock { mixed = newValue } }
    }

    public init(_ lang: Lang, _ primary: Language, _ secondary: Language? = nil) {
        self.lang = lang
        self.primary = primary
        self.secondary = secondary
        user = UserWords(primary.lexicon.geometry)
    }

    /// The engine for a keyboard in `lang`; English is mixed into the Swedish one.
    public convenience init(_ lang: Lang, folder: URL) throws {
        try self.init(lang, Language(lang, layout: lang, folder: folder), lang == .sv ? Language(.en, layout: .sv, folder: folder) : nil)
    }

    public func isKnown(_ word: String) -> Bool { words.find(word) >= 0 || (secondary?.lexicon.find(word) ?? -1) >= 0 }

    /// "Hello" at the start of a sentence is "hello"; names and unknown words stay as they are.
    public func usualForm(_ text: String) -> String {
        for lexicon in [words, secondary?.lexicon].compactMap({ $0 }) {
            let id = lexicon.find(text)
            if id >= 0 { return lexicon.word(id) }
        }
        return text
    }

    /// Known, and not a word that is kept out of suggestions.
    public func isOffered(_ word: String) -> Bool {
        for lexicon in [words, secondary?.lexicon].compactMap({ $0 }) {
            let id = lexicon.find(word)
            if id >= 0 { return !lexicon.blocked[id] }
        }
        return false
    }

    /// `previous` is what `context` returns: the last word or two, or nil when unknown.
    public func learn(_ word: String, times: Int = 1, previous: String? = nil) {
        user.add(word, times, isOffered)
        guard let previous else { return }
        user.addPair(Self.lastWord(previous), word)
        if previous.contains(" ") { user.addPair(previous, word) }
    }

    /// Takes back `learn` with the same arguments, for a word the user returned to.
    public func unlearn(_ word: String, times: Int = 1, previous: String? = nil) {
        user.remove(word, times, isOffered)
        guard let previous else { return }
        user.removePair(Self.lastWord(previous), word)
        if previous.contains(" ") { user.removePair(previous, word) }
    }

    /// The user rejected a correction. Once may be a slip of the finger, so it takes two to learn the word.
    public func rejectCorrection(_ typed: String) { learn(typed) }

    /// Drops what was learned about `word`; dictionary words stay available.
    @discardableResult
    public func forget(_ word: String) -> Bool { user.forget(word, isOffered) }

    // MARK: - Context

    private struct Context { let previous: String?, version: Int, mixed: Bool, sources: [Source] }

    /// How often the user went on with each of `words`; one of them follows with probability count / `total`.
    private struct Habit { let words: [String: Int], total: Float }

    /// What the user does after `previous`, and after the last word of it alone. It outweighs the dictionary
    /// little by little, and soonest where all of `previous` is the same.
    private func habits(_ previous: String) -> [Habit] {
        let last = Self.lastWord(previous)
        return (last == previous ? [previous] : [last, previous]).compactMap { context in
            let words = user.followers(context)
            if words.isEmpty { return nil }
            let sum = Float(words.values.reduce(0, +))
            return Habit(words: words, total: sum + (context == previous ? Self.habitAfterTwo : Self.habitAfterOne))
        }
    }

    private func sources(_ previous: String?) -> [Source] {
        let version = user.version
        let (mixed, cached) = lock.withLock { (self.mixed, self.cached) }
        if let cached, cached.previous == previous, cached.version == version, cached.mixed == mixed { return cached.sources }
        let habits = previous.map(habits) ?? []

        func source(_ lexicon: Lexicon, _ language: Language?, _ penalty: Float) -> Source {
            guard let previous else { return Source(lexicon, penalty: penalty) }
            let source = Source(lexicon, penalty: penalty, withGain: true)
            let gain = source.gain!
            language?.followers(previous) { id, g in gain[id] = Self.contextWeight * g }
            var likely = [Int: Float]()
            for habit in habits { for (next, n) in habit.words {
                let id = lexicon.find(next)
                if id >= 0 { likely[id, default: 0] += Float(n) / habit.total }
            } }
            // The same scale as the gains from the dictionary, see `Language.followers`.
            for (id, p) in likely {
                gain[id] = Self.contextWeight * log(exp(gain[id] / Self.contextWeight) + 1.5 * p / exp(lexicon.logp[id]))
            }
            return source
        }
        var sources = [source(words, primary, 0)]
        if mixed, let secondary { sources.append(source(secondary.lexicon, secondary, Self.secondaryPenalty)) }
        let own = user.lexicon
        if own.count > 0 { sources.append(source(own, nil, 0)) }
        lock.withLock { self.cached = Context(previous: previous, version: version, mixed: mixed, sources: sources) }
        return sources
    }

    // MARK: - Suggestions

    /// Words for a finger trace in key units, best first.
    public func glide(_ xs: [Float], _ ys: [Float], previous: String? = nil, limit: Int = 5, weights: GlideDecoder.Weights = .init()) -> [String] {
        GlideDecoder.decode(xs, ys, sources(previous), limit: limit + 5, weights).prefix(limit).map(\.word)
    }

    /// Likely words after `previous`, best first; common words where that says too little, or is nil.
    public func next(_ previous: String?, limit: Int = 5) -> [String] {
        var found = previous.map { followers($0, limit) } ?? []
        let last = previous.map(Self.lastWord)?.lowercased()
        var id = 0 // the dictionary is sorted by frequency
        while found.count < limit, id < words.count {
            defer { id += 1 }
            if words.blocked[id] { continue }
            let word = words.word(id)
            if word.lowercased() != last, !found.contains(word) { found.append(word) }
        }
        return found
    }

    private func followers(_ previous: String, _ limit: Int) -> [String] {
        var scores = [String: Float]()
        func add(_ language: Language, _ weight: Float) {
            var found = [Int: Float]()
            language.followers(previous) { id, gain in found[id] = gain }
            let lexicon = language.lexicon
            for (id, gain) in found where !lexicon.blocked[id] {
                let score = weight * (exp(gain) - 1) / 1.5 * exp(lexicon.logp[id])
                scores[lexicon.word(id)] = max(scores[lexicon.word(id)] ?? 0, score)
            }
        }
        add(primary, 1)
        if mixSecondary, let secondary { add(secondary, words.find(Self.lastWord(previous)) >= 0 ? 0.05 : 1) }
        for habit in habits(previous) {
            let share = 1 - Float(habit.words.values.reduce(0, +)) / habit.total
            for word in scores.keys { scores[word]! *= share }
            for (word, n) in habit.words where isOffered(word) || user.isLearned(word) {
                let id = words.find(word)
                scores[id >= 0 ? words.word(id) : word, default: 0] += Float(n) / habit.total
            }
        }
        return scores.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(limit).map(\.key)
    }

    public struct TapResult: Sendable {
        public let typed: String
        public let correction: String?
        public let words: [String]
    }

    /// `touches`, if known, tell near misses from clear hits.
    public func tap(_ typed: String, previous: String? = nil, limit: Int = 5, touches: Touches? = nil) -> TapResult {
        let found = TapCorrector.suggest(typed, sources(previous), limit: limit + 5, touches: touches)
        let right = correction(typed, found).map { Self.matchCase(typed, $0) }
        var words = [String]()
        for word in found.map({ Self.matchCase(typed, $0.word) }) where !words.contains(word) { words.append(word) }
        return TapResult(typed: typed, correction: right == typed ? nil : right, words: Array(words.prefix(limit)))
    }

    /// What to commit instead of `typed` when the word ends, or nil to keep it.
    private func correction(_ typed: String, _ found: [Candidate]) -> String? {
        if user.isLearned(typed) || typed.contains(where: \.isNumber) { return nil }
        if typed.dropFirst().contains(where: \.isUppercase) && typed.contains(where: \.isLowercase) { return nil }
        let lower = typed.lowercased()
        if let fix = primary.fixes[lower] { return fix }
        let exact = found.first { $0.editCost == 0 && !$0.completion }?.word

        let id = words.find(typed)
        if id >= 0 {
            // «اب» is in the corpus, but only as a sloppy «آب».
            if lang.rtl, let exact, exact != typed {
                let other = words.find(exact)
                if other >= 0 && words.logp[other] > words.logp[id] + 2 { return exact }
            }
            return words.word(id)
        }
        let secondary = mixSecondary ? secondary : nil
        if let secondary {
            let id = secondary.lexicon.find(typed)
            if id >= 0 { return secondary.lexicon.word(id) }
            if let fix = secondary.fixes[lower] { return fix }
        }
        if isPossessive(typed, secondary) { return nil }
        if let exact { return exact }
        if lang == .fa, let form = persianForm(typed) { return form }
        if lang == .sv, isCompound(lower) { return nil }

        let keys = geometry.keysOf(typed).count
        let limit: Float = lang.rtl ? 0.7 : keys <= 4 ? 0.95 : 1.35
        if keys < 3 { return nil }
        let whole = found.filter { !$0.completion }
        guard let best = whole.first else { return nil }
        // A slip can hit a rare word too, but only a very likely word is worth the risk of spoiling a right one.
        if isRare(typed, secondary) { return best.editCost <= min(limit, Self.slip) && best.score > Self.certain ? best.word : nil }
        if best.editCost <= limit { return best.word }
        // Context can favour a word that is too different to use, such as "we're" for "wierd".
        return whole.prefix(3).first { $0.editCost <= Self.close }?.word
    }

    /// Whether `word` is right although the dictionary lacks it.
    private func isRare(_ word: String, _ secondary: Language?) -> Bool {
        if primary.rare.contains(word) || secondary?.rare.contains(word) == true { return true }
        // «Haralds»
        return lang == .sv && word.count > 3 && word.hasSuffix("s") && words.find(String(word.dropLast())) >= 0
    }

    /// "dog's": someone who types the apostrophe means it.
    private func isPossessive(_ typed: String, _ secondary: Language?) -> Bool {
        guard typed.hasSuffix("'s") else { return false }
        let owner = String(typed.dropLast(2))
        return owner.count > 1 && (isKnown(owner) || isRare(owner, secondary))
    }

    private func isCommon<S: StringProtocol>(_ word: S, _ atLeast: Float) -> Bool {
        let id = words.find(String(word))
        return id >= 0 && words.logp[id] > atLeast
    }

    /// Swedish builds words like "sommarstugedörr" freely, so two known halves make a known word.
    private func isCompound(_ word: String) -> Bool {
        guard word.count >= 7 else { return false }
        for i in 3...word.count - 4 {
            if !isCommon(word.dropFirst(i), -12.5) { continue }
            let left = word.prefix(i)
            if isCommon(left, -12.5) { return true }
            // "arbetsplats", "gatukök": a linking s or a changed last vowel
            if i > 4, left.last == "s", isCommon(left.dropLast(), -12.5) { return true }
            if i > 4, "eou".contains(left.last!), isCommon(left.dropLast() + "a", -12.5) { return true }
        }
        return false
    }

    private static let plurals = Set("ها های هایی هام هات هاش هامون هاتون هاشون هایم هایت هایش هایمان هایتان هایشان".split(separator: " ").map(String.init))
    private static let endings = ["مون", "تون", "شون", "مان", "تان", "شان", "ام", "م", "ت", "ش", "ی", "و"]

    /// «گوشیهامون» is «گوشی‌هامون»; «گوشیمون» is right as it is. Nil if `typed` is neither.
    private func persianForm(_ typed: String) -> String? {
        let letters = Array(typed.unicodeScalars)
        func text(_ part: ArraySlice<Unicode.Scalar>) -> String { String(String.UnicodeScalarView(part)) }
        if letters.count > 3 {
            for i in 3..<letters.count {
                let ending = text(letters[(letters[i] == "\u{200C}" ? i + 1 : i)...])
                guard Self.plurals.contains(ending) else { continue }
                let stem = text(letters[..<i])
                if words.find(stem) >= 0 { return stem + zwnj + ending }
                break
            }
        }
        for ending in Self.endings {
            let left = letters.count - ending.unicodeScalars.count
            if left >= 3, typed.hasSuffix(ending), isCommon(text(letters[..<left]), -12) { return typed }
        }
        return nil
    }

    // MARK: - Text

    static func matchCase(_ typed: String, _ word: String) -> String {
        if typed.count > 1, !typed.contains(where: \.isLowercase), typed.contains(where: \.isUppercase) { return word.uppercased() }
        return typed.first?.isUppercase == true ? capitalised(word) : word
    }

    public static func capitalised(_ word: String) -> String { word.prefix(1).uppercased() + word.dropFirst() }

    static func lastWord(_ context: String) -> String { context.split(separator: " ").last.map(String.init) ?? context }

    /// What text ending in `before` says about the next word: the last two words, as "good morning" or
    /// "<s> hello", or one word or `sentence` where that is all there is, or nil.
    public static func context(_ before: String) -> String? {
        let text = trimmed(before)
        guard let last = previousWord(before) else { return nil }
        if last == sentence { return last }
        let rest = String.UnicodeScalarView(text.dropLast(wordLength(text)))
        return [previousWord(String(rest)), last].compactMap { $0 }.joined(separator: " ")
    }

    /// The context after `text`, one or more words, is added to `previous`.
    public static func context(_ previous: String?, _ text: String) -> String {
        ((previous?.split(separator: " ") ?? []) + text.split(separator: " ")).suffix(2).joined(separator: " ")
    }

    private static let ignored = Set(" \t,،;؛:\"»)".unicodeScalars)
    private static let sentenceEnds = Set(".!?؟…\n".unicodeScalars)

    private static func trimmed(_ before: String) -> [Unicode.Scalar] {
        var text = Array(before.unicodeScalars)
        while let last = text.last, ignored.contains(last) { text.removeLast() }
        return text
    }

    /// Units of the word that ends `text`.
    private static func wordLength(_ text: [Unicode.Scalar]) -> Int {
        text.reversed().prefix { c in
            switch c.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .nonspacingMark, .spacingMark, .enclosingMark: true
            default: c == "'" || c == "’" || c == "-" || c == "\u{200C}"
            }
        }.count
    }

    static func previousWord(_ before: String) -> String? {
        let text = trimmed(before)
        guard let last = text.last else { return before.allSatisfy(\.isWhitespace) ? sentence : nil }
        if sentenceEnds.contains(last) { return sentence }
        let word = String(String.UnicodeScalarView(text.suffix(wordLength(text))))
            .trimmingCharacters(in: CharacterSet(charactersIn: "'-")).replacingOccurrences(of: "’", with: "'")
        return word.isEmpty ? nil : word
    }
}
