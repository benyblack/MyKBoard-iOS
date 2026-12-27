import Foundation

/// The file learned words are exported to, the same as on Android: a header, then one
/// `language<TAB>word<TAB>count` per line. "previous next" in place of a word is a pair, where previous can be
/// two words, see `UserWords`.
public enum WordsFile {
    private static let header = "# MyKBoard learned words 1"
    private static let maxWord = 60

    public struct Entry: Equatable, Sendable {
        public let lang: Lang
        public let word: String
        public let count: Int
        public var isPair: Bool { word.contains(" ") }
        public init(lang: Lang, word: String, count: Int) { self.lang = lang; self.word = word; self.count = count }
    }

    public static func write(_ entries: [Entry]) -> String {
        header + "\n" + entries.map { "\($0.lang.id)\t\($0.word)\t\($0.count)\n" }.joined()
    }

    /// Entries of an exported file, or nil if it isn't one. Damaged lines are skipped.
    public static func read(_ text: String) -> [Entry]? {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard let first = lines.first,
              String(first).trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF} \t")) == header else { return nil }
        return lines.dropFirst().compactMap(parse)
    }

    private static func parse(_ line: Substring) -> Entry? {
        let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let lang = Lang(rawValue: parts[0]), let count = Int(parts[2]), count >= 1 else { return nil }
        let words = parts[1].split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let valid = words.count == 1 && isWord(words[0]) ||
            (2...3).contains(words.count) && (words[0] == Engine.sentence || isWord(words[0])) && words.dropFirst().allSatisfy(isWord)
        return valid ? Entry(lang: lang, word: parts[1], count: count) : nil
    }

    private static func isWord(_ s: String) -> Bool {
        (1...maxWord).contains(s.utf16.count) && s.contains(where: \.isLetter) && !s.contains { $0.isWhitespace || $0 == "<" }
    }
}

/// Real glides recorded on the phone, with the word the user settled on. One per line:
/// language, chosen word, word the decoder put first, previous word, trace in 1/100 key units.
public enum GlideLog {
    public struct Entry: Equatable, Sendable {
        public var lang: Lang
        public var chosen: String
        public var first: String
        public var previous: String?
        public var xs: [Float]
        public var ys: [Float]
        public init(lang: Lang, chosen: String, first: String, previous: String?, xs: [Float], ys: [Float]) {
            self.lang = lang; self.chosen = chosen; self.first = first; self.previous = previous; self.xs = xs; self.ys = ys
        }
    }

    public static func encode(_ e: Entry) -> String {
        var points = [String]()
        for (x, y) in zip(e.xs, e.ys) {
            let point = "\(Int((x * 100).rounded())),\(Int((y * 100).rounded()))"
            if point != points.last { points.append(point) }
        }
        return [e.lang.id, e.chosen, e.first, e.previous ?? "", points.joined(separator: " ")].joined(separator: "\t")
    }

    public static func decode(_ line: String) -> Entry? {
        let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard f.count == 5, let lang = Lang(rawValue: f[0]) else { return nil }
        let points = f[4].split(separator: " ").map { $0.split(separator: ",").compactMap { Int($0) } }
        guard points.count >= 2, points.allSatisfy({ $0.count == 2 }) else { return nil }
        return Entry(lang: lang, chosen: f[1], first: f[2], previous: f[3].isEmpty ? nil : f[3],
                     xs: points.map { Float($0[0]) / 100 }, ys: points.map { Float($0[1]) / 100 })
    }
}
