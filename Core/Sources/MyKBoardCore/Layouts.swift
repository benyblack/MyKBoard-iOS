public enum Lang: String, CaseIterable, Sendable {
    case en, sv, fa

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .en: "English"
        case .sv: "Svenska"
        case .fa: "فارسی"
        }
    }

    public var rtl: Bool { self == .fa }

    /// The first of the languages `on` that comes after `current`, going round; `current` if it is the only one.
    public static func after(_ current: Lang, _ on: Set<Lang>) -> Lang {
        let at = allCases.firstIndex(of: current)!
        return (1...allCases.count).map { allCases[(at + $0) % allCases.count] }.first { on.contains($0) } ?? current
    }
}

/// The Persian half-space.
public let zwnj = "\u{200C}"

public enum Action: Sendable { case text, shift, backspace, space, enter, symbols, symbols2, letters, language }

/// `weight` is the key's width measured in letter-key widths.
public struct Key: Sendable {
    public let action: Action
    public var text = ""
    public var weight: Float = 1
    public var alternates: [String] = []
    public var hint = ""

    /// True for keys a glide may start on.
    public var isLetter: Bool {
        guard action == .text, text.unicodeScalars.count == 1 else { return false }
        return text.unicodeScalars.first!.properties.isAlphabetic
    }

    public var isHalfSpace: Bool { action == .text && text == zwnj }
}

/// `columns` is the row width in letter-key widths; narrower rows are centred.
public struct Layout: Sendable {
    public struct Placed: Sendable {
        public let key: Key
        public let left: Float
        public let row: Int
        public var centerX: Float { left + key.weight / 2 }
    }

    public let rows: [[Key]]
    public let columns: Float

    /// Keys in "key units": x in letter-key widths, y in rows.
    public let placed: [Placed]

    init(_ rows: [[Key]], _ columns: Float) {
        self.rows = rows
        self.columns = columns
        placed = rows.enumerated().flatMap { r, row in
            var x = (columns - row.reduce(0) { $0 + $1.weight }) / 2
            return row.map { key in
                defer { x += key.weight }
                return Placed(key: key, left: x, row: r)
            }
        }
    }
}

public enum Layouts {
    private static func alternates(_ pairs: String...) -> [String: [String]] {
        Dictionary(uniqueKeysWithValues: pairs.map { (String($0.first!), $0.dropFirst().map(String.init)) })
    }

    private static let latin = alternates("eéèêë", "aáàâäåæ", "oóòôöøœ", "uúùûü", "iíìîï", "cç", "nñ", "sßš", "yýÿ", "zž")
    private static let persian = alternates("اآأإء", "یئيى", "هةۀ", "وؤ", "کك", "زژ", "جچ")
    private static let latinDigits = "1234567890"
    private static let persianDigits = "۱۲۳۴۵۶۷۸۹۰"

    private static func letters(_ row: String, _ alts: [String: [String]], digits: String = "") -> [Key] {
        let digits = digits.map(String.init)
        return row.enumerated().map { i, c in
            let digit = i < digits.count ? digits[i] : nil
            return Key(action: .text, text: String(c), alternates: (digit.map { [$0] } ?? []) + (alts[String(c)] ?? []), hint: digit ?? "")
        }
    }

    private static func bottom(_ columns: Float, _ left: Key, _ persian: Bool) -> [Key] {
        var keys = [
            left,
            Key(action: .text, text: persian ? "،" : ",", alternates: persian ? ["؛", ","] : [";", "'"]),
            Key(action: .language),
        ]
        if persian { keys.append(Key(action: .text, text: zwnj)) }
        let used = keys.reduce(0) { $0 + $1.weight } + 1 + 1.5
        keys.append(Key(action: .space, text: " ", weight: columns - used))
        keys.append(Key(action: .text, text: ".", alternates: persian
            ? ["؟", "!", "؛", ":", "…", "«", "»"] : ["?", "!", ";", ":", "…", "'", "\"", "-", "@"]))
        keys.append(Key(action: .enter, weight: 1.5))
        return keys
    }

    private static func build(_ columns: Float, _ rows: [String], _ alts: [String: [String]], _ digits: String, _ persian: Bool) -> Layout {
        let third = letters(rows[2], alts)
        let free = columns - Float(third.count)
        return Layout([
            letters(rows[0], alts, digits: digits),
            letters(rows[1], alts),
            persian ? third + [Key(action: .backspace, weight: free)]
                : [Key(action: .shift, weight: free / 2)] + third + [Key(action: .backspace, weight: free / 2)],
            bottom(columns, Key(action: .symbols, weight: 1.5), persian),
        ], columns)
    }

    private static let main: [Lang: Layout] = [
        .en: build(10, ["qwertyuiop", "asdfghjkl", "zxcvbnm"], latin, latinDigits, false),
        .sv: build(11, ["qwertyuiopå", "asdfghjklöä", "zxcvbnm"], latin, latinDigits, false),
        .fa: build(11, ["ضصثقفغعهخحج", "شسیبلاتنمکگ", "ظطژزرذدپوچ"], persian, persianDigits, true),
    ]

    private static let tall: [Lang: Layout] = main.mapValues { plain in
        let first = plain.rows[0].map { key in
            var key = key
            key.alternates.removeAll { $0 == key.hint }
            key.hint = ""
            return key
        }
        let digits = plain.rows[0].map(\.hint).filter { !$0.isEmpty }.map { Key(action: .text, text: $0) }
        return Layout([digits, first] + plain.rows.dropFirst(), plain.columns)
    }

    public static func letters(_ lang: Lang) -> Layout { main[lang]! }

    /// `letters` under a row of digits.
    public static func lettersWithDigits(_ lang: Lang) -> Layout { tall[lang]! }

    private static func chars(_ s: String, _ alts: [String: [String]] = [:]) -> [Key] {
        s.map { Key(action: .text, text: String($0), alternates: alts[String($0)] ?? []) }
    }

    public static func symbols(_ lang: Lang, second: Bool) -> Layout {
        let fa = lang == .fa
        let digits = fa ? persianDigits : latinDigits
        let alts = fa ? Dictionary(uniqueKeysWithValues: zip(persianDigits.map(String.init), latinDigits.map { [String($0)] }))
            : alternates("$€£¥", "-–—", "1½¼¹", "2²", "3³", "0°")
        let rows = second ? ["~`|•√π÷×§∆", "£¥€¢^°={}\\", "%©®™[]<>"]
            : fa ? [digits, "@#﷼_&-+()/", "*\"«»:؛!؟"]
            : lang == .sv ? [digits, "@#€_&-+()/", "*\"':;!?="]
            : [digits, "@#$_&-+()/", "*\"':;!?="]
        return Layout([
            chars(rows[0], alts), chars(rows[1], alts),
            [Key(action: second ? .symbols : .symbols2)] + chars(rows[2]) + [Key(action: .backspace)],
            bottom(10, Key(action: .letters, weight: 1.5), fa),
        ], 10)
    }
}
