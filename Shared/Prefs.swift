import Foundation
import MyKBoardCore

/// Colours of the keyboard: the same as the phone, or always light or dark.
enum Theme: Int, CaseIterable {
    case phone, light, dark
    var label: String { ["Same as the phone", "Light", "Dark"][rawValue] }
}

/// What the app and the keyboard share. Without full access the keyboard can read it, but not write.
enum Shared {
    static let group = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String ?? ""
    static let defaults = UserDefaults(suiteName: group) ?? .standard
    static let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    static var glides: URL? { folder?.appendingPathComponent("glides.tsv") }

    static func words(_ lang: Lang, in folder: URL) -> URL { folder.appendingPathComponent("learned_\(lang.id).txt") }

    static func forgetMessage(_ word: String, own: Bool) -> String {
        own ? "Forget “\(word)”? The keyboard will stop suggesting it." : "Forget how you use “\(word)”? It stays in the dictionary."
    }
}

/// Settings made in the app.
enum Prefs {
    static let autocorrect = "autocorrect", mixEnglish = "mix_english", haptics = "haptics", height = "height"
    static let languagesOff = "languages_off", numberRow = "number_row", nextWords = "next_words", clipboard = "clipboard"
    static let recordGlides = "record_glides", longPress = "long_press", theme = "theme"

    /// When the user last had everything forgotten, for words the keyboard keeps where the app can't reach.
    static let forgottenAt = "forgotten_at"

    /// When the keyboard was last used with full access.
    static let fullAccessAt = "full_access_at"

    static let initial: [String: Any] = [
        autocorrect: true, mixEnglish: true, haptics: true, height: 100, languagesOff: "", numberRow: false,
        nextWords: true, clipboard: true, recordGlides: false, longPress: 320, theme: 0,
    ]

    static func on(_ key: String) -> Bool { Shared.defaults.object(forKey: key) as? Bool ?? initial[key] as! Bool }
    static func number(_ key: String) -> Int { Shared.defaults.object(forKey: key) as? Int ?? initial[key] as! Int }

    /// The languages the globe key goes through; never empty.
    static var languages: Set<Lang> {
        get { languages(off: Shared.defaults.string(forKey: languagesOff) ?? "") }
        set { Shared.defaults.set(Lang.allCases.filter { !newValue.contains($0) }.map(\.id).joined(separator: " "), forKey: languagesOff) }
    }

    static func languages(off: String) -> Set<Lang> {
        let off = off.split(separator: " ").map(String.init)
        let on = Set(Lang.allCases.filter { !off.contains($0.id) })
        return on.isEmpty ? Set(Lang.allCases) : on
    }
}
