import Foundation

/// Words the user has typed and which words followed them, with counts. Used from several threads.
///
/// On disk and in exports a pair is a line like "good morning<TAB>3"; words never contain spaces. What came
/// before can also be two words, as in "see you soon<TAB>2".
public final class UserWords: @unchecked Sendable {
    /// Uses before an unknown word counts as a real one.
    public static let learned = 2
    private static let maxCount = 10_000
    private static let maxPairs = 30_000

    private let geometry: KeyGeometry
    private let lock = NSRecursiveLock()
    private var counts = [String: Int]()
    private var pairs = [String: [String: Int]]()
    private var pairCount = 0
    private var changes = 0
    private var own: Lexicon

    init(_ geometry: KeyGeometry) {
        self.geometry = geometry
        own = Lexicon(geometry, words: [])
    }

    /// Goes up with every change, so that cached results can be dropped.
    public var version: Int { lock.withLock { changes } }

    /// Learned words the dictionary doesn't offer, ready to be suggested.
    var lexicon: Lexicon { lock.withLock { own } }

    public func count(_ word: String) -> Int { lock.withLock { counts[word] ?? 0 } }

    public func isLearned(_ word: String) -> Bool { count(word) >= Self.learned }

    func add(_ word: String, _ times: Int, _ offered: (String) -> Bool) {
        lock.withLock {
            let before = counts[word] ?? 0
            counts[word] = min(before + times, Self.maxCount)
            changes += 1
            if before + times >= Self.learned && !offered(word) { rebuild(offered) }
        }
    }

    func addPair(_ previous: String, _ next: String) {
        lock.withLock {
            let previous = previous.lowercased()
            putPair(previous, next, (pairs[previous]?[next] ?? 0) + 1)
            changes += 1
        }
    }

    /// Takes back `add` and `addPair`.
    func remove(_ word: String, _ times: Int, _ offered: (String) -> Bool) {
        lock.withLock {
            guard let before = counts[word] else { return }
            counts[word] = before > times ? before - times : nil
            changes += 1
            if before >= Self.learned && !offered(word) { rebuild(offered) }
        }
    }

    func removePair(_ previous: String, _ next: String) {
        lock.withLock {
            let previous = previous.lowercased()
            guard let n = pairs[previous]?[next] else { return }
            if n > 1 {
                pairs[previous]?[next] = n - 1
            } else {
                pairs[previous]?[next] = nil
                pairCount -= 1
                if pairs[previous]?.isEmpty == true { pairs[previous] = nil }
            }
            changes += 1
        }
    }

    /// Words that followed `previous`, with counts.
    func followers(_ previous: String) -> [String: Int] { lock.withLock { pairs[previous.lowercased()] ?? [:] } }

    private func putPair(_ previous: String, _ next: String, _ n: Int) {
        if pairCount >= Self.maxPairs {
            pairs = pairs.compactMapValues { followers in
                let kept = followers.filter { $0.value >= 2 }
                return kept.isEmpty ? nil : kept
            }
            recount()
            if pairCount >= Self.maxPairs { return }
        }
        if pairs[previous, default: [:]].updateValue(min(n, Self.maxCount), forKey: next) == nil { pairCount += 1 }
    }

    private func recount() { pairCount = pairs.values.reduce(0) { $0 + $1.count } }

    /// Adds words and pairs from another copy. Keeps the larger count, so importing twice changes nothing.
    public func merge(_ entries: [String: Int], _ offered: (String) -> Bool) {
        lock.withLock {
            for (key, n) in entries {
                if let space = key.lastIndex(of: " ") {
                    let previous = String(key[..<space]), next = String(key[key.index(after: space)...])
                    putPair(previous, next, max(pairs[previous]?[next] ?? 0, n))
                } else {
                    counts[key] = min(max(counts[key] ?? 0, n), Self.maxCount)
                }
            }
            changes += 1
            rebuild(offered)
        }
    }

    public func load(_ text: String, _ offered: (String) -> Bool) {
        var entries = [String: Int]()
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            if parts.count == 2, !parts[0].isEmpty, let n = Int(parts[1]) { entries[String(parts[0])] = n }
        }
        merge(entries, offered)
    }

    /// Words, and pairs as "previous next", where previous is one or two words.
    public func all() -> [String: Int] {
        lock.withLock {
            var all = counts
            for (previous, next) in pairs { for (word, n) in next { all[previous + " " + word] = n } }
            return all
        }
    }

    public func dump() -> String { all().map { "\($0.key)\t\($0.value)\n" }.joined() }

    /// Removes `word` in any capitalisation, and every pair with it. False if there was nothing to remove.
    @discardableResult
    func forget(_ word: String, _ offered: (String) -> Bool) -> Bool {
        lock.withLock {
            guard remembers(word) else { return false }
            let word = word.lowercased()
            counts = counts.filter { $0.key.lowercased() != word }
            pairs = pairs.filter { !$0.key.split(separator: " ").contains { $0.lowercased() == word } }.compactMapValues { next in
                let kept = next.filter { $0.key.lowercased() != word }
                return kept.isEmpty ? nil : kept
            }
            recount()
            changes += 1
            rebuild(offered)
            return true
        }
    }

    /// Whether `forget` would remove anything.
    public func remembers(_ word: String) -> Bool {
        lock.withLock {
            let word = word.lowercased()
            return counts.keys.contains { $0.lowercased() == word } || pairs.contains { previous, next in
                previous.split(separator: " ").contains { $0.lowercased() == word } || next.keys.contains { $0.lowercased() == word }
            }
        }
    }

    public func words() -> [String: Int] { lock.withLock { counts } }

    public func clear() {
        lock.withLock {
            counts = [:]
            pairs = [:]
            pairCount = 0
            changes += 1
            own = Lexicon(geometry, words: [])
        }
    }

    private func rebuild(_ offered: (String) -> Bool) {
        own = Lexicon(geometry, words: counts
            .filter { $0.value >= Self.learned && !offered($0.key) }
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            .map { ($0.key, min(-6, -11 + log(Float($0.value)))) })
    }
}
