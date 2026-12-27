import UIKit

extension String {
    /// What one press of backspace deletes each: characters, but the half-space apart from the letter before it.
    var strokes: [String] {
        flatMap { c in
            let scalars = c.unicodeScalars
            guard scalars.count > 1, scalars.contains("\u{200C}") else { return [String(c)] }
            return scalars.reduce(into: [String]()) { out, scalar in
                if scalar == "\u{200C}" || out.isEmpty || out.last == "\u{200C}" { out.append(String(scalar)) }
                else { out[out.count - 1].unicodeScalars.append(scalar) }
            }
        }
    }
}

/// The app's text field. The app reports its text a little after each edit, so while the user is typing this
/// goes by what the edits must have led to.
struct TextField {
    private static let settles: TimeInterval = 0.25

    unowned let controller: UIInputViewController
    private var proxy: UITextDocumentProxy { controller.textDocumentProxy }
    private var expected = ""
    private(set) var lastEdit = Date.distantPast

    init(_ controller: UIInputViewController) { self.controller = controller }

    var isSettled: Bool { -lastEdit.timeIntervalSinceNow > Self.settles }

    /// What the app says is before the cursor.
    var reported: String { proxy.documentContextBeforeInput ?? "" }

    var before: String { isSettled ? reported : expected }

    private mutating func edit(_ change: (inout String) -> Void) {
        var text = before
        change(&text)
        expected = String(text.suffix(200))
        lastEdit = Date()
    }

    mutating func insert(_ text: String) {
        edit { $0 += text }
        proxy.insertText(text)
    }

    /// Deletes one character, or whatever is selected.
    mutating func delete() {
        edit { $0 = $0.strokes.dropLast().joined() }
        proxy.deleteBackward()
    }

    /// Deletes `text`, which must be right before the cursor.
    mutating func delete(_ text: String) {
        for _ in text.strokes { delete() }
    }

    /// Replaces `old`, which must be right before the cursor, leaving alone what both start with.
    mutating func replace(_ old: String, _ new: String) {
        let from = old.strokes, to = new.strokes
        let same = zip(from, to).prefix { $0 == $1 }.count
        delete(from.dropFirst(same).joined())
        if to.count > same { insert(to.dropFirst(same).joined()) }
    }

    mutating func moveCursor(_ steps: Int) {
        proxy.adjustTextPosition(byCharacterOffset: steps)
        lastEdit = .distantPast
    }
}
