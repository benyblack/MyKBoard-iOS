import UIKit

/// Recently copied text. iOS tells a keyboard nothing about copying, so text gets in when the clipboard panel is
/// opened. Kept in memory only, for an hour.
final class ClipHistory {
    static let shared = ClipHistory()
    private static let maxItems = 20, maxLength = 20_000, keep: TimeInterval = 3600

    private var items = [(text: String, at: Date)]()
    private var seen = -1

    /// Picks up new text. False if there is some but iOS, or the user when asked by it, doesn't allow reading it.
    func look() -> Bool {
        let board = UIPasteboard.general
        guard board.changeCount != seen, board.hasStrings else { return true }
        guard let text = board.string.map({ String($0.prefix(Self.maxLength)) }) else { return false }
        seen = board.changeCount
        if text.allSatisfy(\.isWhitespace) { return true }
        items.removeAll { $0.text == text }
        items.insert((text, Date()), at: 0)
        if items.count > Self.maxItems { items.removeLast() }
        return true
    }

    func list() -> [String] {
        items.removeAll { $0.at < Date(timeIntervalSinceNow: -Self.keep) }
        return items.map(\.text)
    }

    func clear() { items = [] }
}
