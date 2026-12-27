import Foundation
import MyKBoardCore

/// Where the keys sit: across the screen, or narrowed towards one thumb.
enum Side: Int { case full, left, right }

/// What the keyboard remembers by itself, in its own storage as it can't write to the shared one without full access.
enum State {
    private static let store = UserDefaults.standard

    static var side: Side {
        get { Side(rawValue: store.integer(forKey: "side")) ?? .full }
        set { store.set(newValue.rawValue, forKey: "side") }
    }

    static var recentEmoji: [String] {
        get { store.stringArray(forKey: "recent_emoji") ?? [] }
        set { store.set(newValue, forKey: "recent_emoji") }
    }

    /// The language in use, always one that is turned on.
    static var lang: Lang {
        get {
            let last = Lang(rawValue: store.string(forKey: "lang") ?? "") ?? .en
            return Prefs.languages.contains(last) ? last : Lang.after(last, Prefs.languages)
        }
        set { store.set(newValue.id, forKey: "lang") }
    }

    static var forgottenAt: Double {
        get { store.double(forKey: Prefs.forgottenAt) }
        set { store.set(newValue, forKey: Prefs.forgottenAt) }
    }
}
