import Foundation
import MyKBoardCore

/// A word the user has typed. `own` ones are suggested only because they were learned.
struct LearnedWord: Identifiable {
    let lang: Lang, word: String, count: Int, own: Bool
    var id: String { "\(lang.id) \(word)" }
}

/// Learned words and recorded glides in the shared folder. The keyboard notices when these files change.
actor WordStore {
    static let shared = WordStore()

    // The keyboard inside the app has the dictionaries.
    private let bundled = Bundle.main.builtInPlugInsURL!.appendingPathComponent("Keyboard.appex/Dictionaries")
    private var engines = [Lang: Engine]()

    /// The engine for `lang` with the words that are on disk now.
    private func engine(_ lang: Lang) throws -> Engine {
        let engine = try engines[lang] ?? Engine(lang, folder: bundled)
        engines[lang] = engine
        engine.user.clear()
        if let folder = Shared.folder, let text = try? String(contentsOf: Shared.words(lang, in: folder), encoding: .utf8) {
            engine.user.load(text, engine.isOffered)
        }
        return engine
    }

    private func save(_ engine: Engine) throws {
        guard let folder = Shared.folder else { throw CocoaError(.fileNoSuchFile) }
        try Data(engine.user.dump().utf8).write(to: Shared.words(engine.lang, in: folder), options: .atomic)
    }

    func words() throws -> [LearnedWord] {
        try Lang.allCases.flatMap { lang in
            let engine = try engine(lang)
            return engine.user.words().map { word, n in
                LearnedWord(lang: lang, word: word, count: n, own: n >= UserWords.learned && !engine.isOffered(word))
            }
        }.sorted { $0.word.localizedStandardCompare($1.word) == .orderedAscending }
    }

    func forget(_ word: LearnedWord) throws {
        let engine = try engine(word.lang)
        engine.forget(word.word)
        try save(engine)
    }

    func forgetAll() {
        Shared.defaults.set(Date().timeIntervalSince1970, forKey: Prefs.forgottenAt)
        guard let folder = Shared.folder else { return }
        for lang in Lang.allCases { try? FileManager.default.removeItem(at: Shared.words(lang, in: folder)) }
    }

    func export() throws -> String {
        try WordsFile.write(Lang.allCases.flatMap { lang in
            try engine(lang).user.all().sorted { ($0.value, $1.key) > ($1.value, $0.key) }
                .map { WordsFile.Entry(lang: lang, word: $0.key, count: $0.value) }
        })
    }

    /// Merges an exported file, from Android too, into the learned words. Returns the word count, or nil if it isn't one.
    func `import`(_ text: String) throws -> Int? {
        guard let entries = WordsFile.read(text) else { return nil }
        for (lang, words) in Dictionary(grouping: entries, by: \.lang) {
            let engine = try engine(lang)
            engine.user.merge(Dictionary(words.map { ($0.word, $0.count) }, uniquingKeysWith: max), engine.isOffered)
            try save(engine)
        }
        return entries.filter { !$0.isPair }.count
    }

    // MARK: - Glides

    func glides() -> String { Shared.glides.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "" }
    func countGlides() -> Int { glides().split(separator: "\n").count }
    func deleteGlides() { if let file = Shared.glides { try? FileManager.default.removeItem(at: file) } }
}
