import MyKBoardCore
import UIKit

final class KeyboardViewController: UIInputViewController {
    private static let strip = 3

    /// Characters that a word follows without a space.
    private static let opening = Set("([{<«“‘\"'/\\-–—_@#")
    private static let endsWord: Set<String> = [".", ",", "!", "?", ";", ":", "،", "؛", "؟", "…", ")"]

    private let keys = KeyboardView()
    private var panel: PanelView? // only while open, as its emoji take a lot of memory
    private var height: NSLayoutConstraint!
    private let limit = UILayoutGuide()
    private var limitHeight: NSLayoutConstraint!
    private var dictionaries: Dictionaries { .shared }
    private let worker = DispatchQueue(label: "suggestions", qos: .userInteractive)
    private lazy var field = TextField(self)

    private var lang = Lang.en
    private var page = Action.letters

    // What the current text field allows.
    private var composes = true // false for codes and numbers: keys go straight in
    private var corrects = true
    private var spaces = true
    private var learns: Bool { corrects }
    private var traits = [Int]()

    /// The word being entered, not final yet.
    private var word = ""
    private var touches = Touches.Recorder()
    private var glided = false

    /// What came before `word`, see `Engine.context`.
    private var previous: String?
    private var glidePrevious: String?

    /// The last glide, until the user keeps or rejects its word. Only while recording is on.
    private var glideRecord: GlideLog.Entry?

    /// The strip shows likely next words rather than versions of `word`.
    private var predicting = false

    /// Text removed by sliding left from backspace, to put back if the finger returns.
    private var deleted = [String]()

    /// Auto-capitalisation of a glided word, reapplied when another suggestion is picked.
    private var glideShift = Shift.off
    private var suggestions = [String]()
    private var tapResult: Engine.TapResult?

    private struct Correction { let typed: String, committed: String }

    /// Set right after an autocorrection, so that backspace can undo it.
    private var undo: Correction?

    private struct Learned { let word: String, times: Int, previous: String? }

    /// A word made final with a space after it.
    private struct Finished {
        let word: String, previous: String?, suggestions: [String], learned: Learned?
        let glide: GlideLog.Entry? // recorded once the user goes on
    }

    /// Set right after a word and its space, so that backspace can take the word up again.
    private var finished: Finished?

    /// The word as it was when backspace returned to it, and how often it still has to be learned. It was fine
    /// before, so it isn't corrected unless it changes.
    private var resumed: (word: String, times: Int)?

    /// The space before the cursor was added by the keyboard, so punctuation may replace it.
    private var autoSpace = false
    private var lastSpace = Date.distantPast
    private var lastShift = Date.distantPast
    private let generation = Generation()

    private var engine: Engine? { dictionaries.engine(lang) }

    /// Tells work in the background that something newer has made it pointless.
    private final class Generation: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        @discardableResult func next() -> Int { lock.withLock { value += 1; return value } }
        func isCurrent(_ n: Int) -> Bool { lock.withLock { value == n } }
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        keys.delegate = self
        height = view.heightAnchor.constraint(equalToConstant: 270)
        height.priority = UILayoutPriority(999) // iOS sets its own height for a moment while turning
        height.isActive = true
        view.addLayoutGuide(limit)
        limitHeight = limit.heightAnchor.constraint(equalToConstant: 300)
        limitHeight.isActive = true
        fill(keys)
    }

    /// Adds a view over the whole keyboard. iOS first makes the keyboard as tall as the screen, and drawing that
    /// takes a lot of memory, so there is a limit.
    private func fill(_ part: UIView) {
        part.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(part)
        let top = part.topAnchor.constraint(equalTo: view.topAnchor)
        top.priority = UILayoutPriority(998)
        NSLayoutConstraint.activate([
            top, part.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            part.heightAnchor.constraint(lessThanOrEqualTo: limit.heightAnchor),
            part.leadingAnchor.constraint(equalTo: view.leadingAnchor), part.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        dictionaries.fullAccess = hasFullAccess
        if hasFullAccess { Shared.defaults.set(Date().timeIntervalSince1970, forKey: Prefs.fullAccessAt) }
        let theme = Theme(rawValue: Prefs.number(Prefs.theme)) ?? .phone
        overrideUserInterfaceStyle = theme == .light ? .light : theme == .dark ? .dark : .unspecified
        view.backgroundColor = theme == .phone ? .clear : Palette.background
        keys.haptics = hasFullAccess && Prefs.on(Prefs.haptics)
        keys.heightPercent = Prefs.number(Prefs.height)
        keys.longPress = Double(Prefs.number(Prefs.longPress)) / 1000
        keys.side = State.side
        keys.oneLanguage = Prefs.languages.count == 1
        keys.showsGlobe = needsInputModeSwitchKey
        keys.hidesLanguageKey = keys.oneLanguage && !needsInputModeSwitchKey
        keys.shift = .off
        lang = State.lang // may have been turned off in settings
        traits = []
        readTraits()
        loadEngine()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // The system's edge gestures would hold back touches on keys at the edges.
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
        predictNext()
    }

    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { [.left, .right, .bottom] }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        keys.cancelTouches()
        finishWord(correct: false)
        settle()
        dictionaries.save()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let screen = view.window?.windowScene?.screen.bounds ?? view.bounds
        let wanted = keys.height(landscape: screen.width > screen.height)
        if height.constant != wanted {
            height.constant = wanted
            limitHeight.constant = wanted + 40
        }
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        dictionaries.keepOnly(lang)
    }

    private func loadEngine() {
        dictionaries.load(lang) { [weak self] in
            guard let self else { return }
            if word.isEmpty { predictNext() } else if !glided { requestSuggestions() }
        }
    }

    /// Sets up for the text field in use. Its traits are often known only some time after the keyboard appears.
    private func readTraits() {
        let proxy = textDocumentProxy
        let type = proxy.keyboardType ?? .default, enter = proxy.returnKeyType ?? .default
        let correction = proxy.autocorrectionType ?? .default, content = proxy.textContentType ?? nil
        // Declared as never nil, but it can be just after the keyboard appears, and then the property would crash.
        let document = proxy.perform(#selector(getter: UITextDocumentProxy.documentIdentifier))?.takeUnretainedValue() as? UUID
        let now = [type.rawValue, enter.rawValue, correction.rawValue, content.hashValue, document.hashValue]
        if now == traits { return }
        traits = now

        resetWord()
        let numbers: Set<UIKeyboardType> = [.numberPad, .decimalPad, .phonePad, .asciiCapableNumberPad, .numbersAndPunctuation]
        let secrets: [UITextContentType] = [.password, .newPassword, .oneTimeCode, .username]
        composes = !numbers.contains(type) && !(content.map(secrets.contains) ?? false) && proxy.isSecureTextEntry != true
        spaces = composes && type != .emailAddress && type != .URL
        corrects = spaces && correction != .no
        keys.enterKey = switch enter {
        case .search, .google, .yahoo: .search
        case .done: .done
        case .go, .next, .send, .join, .route, .continue: .go
        default: .enter
        }
        closePanel()
        showPage(numbers.contains(type) ? .symbols : .letters)
        updateAutoShift()
        predictNext()
    }

    /// Call `predictNext` after this.
    private func resetWord() {
        word = ""
        glided = false
        resumed = nil
        settle()
        autoSpace = false
        glideRecord = nil
        dropSuggestions()
    }

    /// The user went on, so backspace no longer returns to the last word.
    private func settle() {
        undo = nil
        if let glide = finished?.glide { dictionaries.record(glide) }
        finished = nil
    }

    private static func plain(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "’", with: "'") }

    // MARK: - Changes in the text field

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        readTraits()
        checkFieldSoon()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        checkFieldSoon()
    }

    private var fieldCheck: DispatchWorkItem?

    /// The app reports the keyboard's own edits too, and late, so wait until the user pauses.
    private func checkFieldSoon() {
        fieldCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if field.isSettled { checkField() } else { checkFieldSoon() }
        }
        fieldCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + (field.isSettled ? 0.05 : 0.3), execute: check)
    }

    private func checkField() {
        let before = Self.plain(field.reported)
        // The user moved the cursor away from the word being entered, or the app changed the text.
        if !word.isEmpty && !before.hasSuffix(Self.plain(word)) { resetWord() }
        if let last = undo?.committed ?? finished?.word, !before.hasSuffix(Self.plain(last) + " ") { settle() }
        if autoSpace && !before.hasSuffix(" ") { autoSpace = false }
        if word.isEmpty {
            updateAutoShift()
            predictNext()
        }
    }

    // MARK: - Context

    /// The words before the cursor, for a new word starting there.
    private func contextHere(insideWord: Bool) -> String? {
        let before = field.before
        return !insideWord && before.last.map(Self.isLetterOrDigit) == true ? nil : Engine.context(before)
    }

    private static func isLetterOrDigit(_ c: Character) -> Bool { c.isLetter || c.isNumber }

    /// Offers likely next words when nothing is being typed.
    private func predictNext() {
        guard word.isEmpty else { return }
        let before = field.before
        guard spaces, Prefs.on(Prefs.nextWords), let engine, before.last.map(Self.isLetterOrDigit) != true else { return clearSuggestions() }
        let context = Engine.context(before)
        engine.mixSecondary = Prefs.on(Prefs.mixEnglish)
        let request = generation.next(), generation = generation
        worker.async { [weak self] in
            guard generation.isCurrent(request) else { return }
            let next = engine.next(context, limit: Self.strip)
            DispatchQueue.main.async {
                guard let self, generation.isCurrent(request), self.word.isEmpty else { return }
                self.predicting = !next.isEmpty
                self.suggestions = self.keys.shift == .off ? next : next.map(Engine.capitalised)
                self.keys.setSuggestions(self.suggestions, emphasise: false)
            }
        }
    }

    // MARK: - Typing

    private func type(_ text: String, at: CGPoint?) {
        settle()
        if !composes {
            field.insert(text)
        } else if text.first?.isLetter == true || !word.isEmpty && !glided && Self.isWordPart(text) {
            if glided {
                finishWord(correct: false)
                field.insert(" ")
            }
            autoSpace = false
            glideRecord = nil // no longer the glided word
            if word.isEmpty { previous = contextHere(insideWord: false) }
            touches.add(word.utf16.count, at.map { Float($0.x) } ?? .nan, at.map { Float($0.y) } ?? .nan)
            word += text
            tapResult = nil
            field.insert(text)
            requestSuggestions()
        } else {
            let ends = Self.endsWord.contains(text)
            finishWord(correct: ends)
            if autoSpace && ends && field.before.hasSuffix(" ") {
                field.delete()
                field.insert(text + " ")
            } else {
                autoSpace = false
                field.insert(text)
            }
            dropSuggestions()
        }
        if keys.shift == .on { keys.shift = .off }
        if word.isEmpty {
            updateAutoShift()
            predictNext()
        }
    }

    /// Characters that belong to a word but can't start one.
    private static func isWordPart(_ text: String) -> Bool { text == "'" || text == zwnj || text.first?.isNumber == true }

    private func space() {
        let hadWord = !word.isEmpty
        settle()
        let corrected = finishWord(correct: true, spaceFollows: true)
        let before = hadWord || !spaces || -lastSpace.timeIntervalSinceNow > 0.6 ? "" : field.before.suffix(2)
        if before.count == 2, before.last == " ", Self.isLetterOrDigit(before.first!) {
            field.delete()
            field.insert(". ")
        } else {
            field.insert(" ")
        }
        undo = corrected
        autoSpace = false
        lastSpace = Date()
        dropSuggestions()
        if page != .letters && composes { showPage(.letters) }
        updateAutoShift()
        predictNext()
    }

    private func backspace() {
        let undoing = undo, last = finished
        undo = nil
        finished = nil
        autoSpace = false
        if let undoing {
            field.delete()
            field.replace(undoing.committed, undoing.typed)
            field.insert(" ")
            if learns {
                engine?.rejectCorrection(undoing.typed)
                dictionaries.saveSoon()
            }
        } else if glided {
            field.delete(word)
            resetWord()
        } else if !word.isEmpty {
            glideRecord = nil
            word = word.strokes.dropLast().joined()
            field.delete()
            if word.isEmpty { dropSuggestions() } else { requestSuggestions() }
        } else {
            let selected = textDocumentProxy.selectedText?.isEmpty == false
            field.delete()
            if let last, !selected, panel == nil, Self.plain(field.before).hasSuffix(Self.plain(last.word)) {
                resume(last)
            } else {
                if let glide = last?.glide { dictionaries.record(glide) }
                if !selected, panel == nil { resumeWordBefore() }
            }
        }
        if word.isEmpty {
            updateAutoShift()
            predictNext()
        }
    }

    /// Takes up the word just finished, with the suggestions it had, as if it had not been chosen yet.
    private func resume(_ last: Finished) {
        if let learned = last.learned {
            engine?.unlearn(learned.word, times: learned.times, previous: learned.previous)
            dictionaries.saveSoon()
        }
        resume(last.word, after: last.previous, times: last.learned?.times ?? 1)
        glideRecord = last.glide
        if last.suggestions.isEmpty { return requestSuggestions() }
        dropSuggestions()
        // The word itself first, as that is what space will commit.
        suggestions = Self.distinct([last.word] + last.suggestions.prefix(Self.strip))
        keys.setSuggestions(Array(suggestions.prefix(Self.strip)), emphasise: true)
    }

    /// Takes up an earlier word if the cursor is now right after it.
    private func resumeWordBefore() {
        guard composes else { return }
        let before = field.before
        let joins: Set<Character> = ["'", "’", "\u{200C}"]
        let run = before.reversed().prefix { Self.isLetterOrDigit($0) || joins.contains($0) }.reversed().drop(while: joins.contains)
        guard run.first?.isLetter == true, textDocumentProxy.documentContextAfterInput?.first.map(Self.isLetterOrDigit) != true else { return }
        resume(String(run).replacingOccurrences(of: "’", with: "'"), after: Engine.context(String(before.dropLast(run.count))), times: 0)
        requestSuggestions()
    }

    private func resume(_ text: String, after context: String?, times: Int) {
        word = text
        previous = context
        touches = .init()
        resumed = (text, times)
        updateAutoShift()
    }

    private func enter() {
        finishWord(correct: false)
        settle()
        autoSpace = false
        dropSuggestions()
        field.insert("\n")
        updateAutoShift()
        predictNext()
    }

    // MARK: - Shift, pages, languages

    private func toggleShift() {
        let again = -lastShift.timeIntervalSinceNow < 0.35
        keys.shift = keys.shift == .caps ? .off : again ? .caps : keys.shift == .on ? .off : .on
        lastShift = Date()
    }

    private func updateAutoShift() {
        if keys.shift == .caps || -lastShift.timeIntervalSinceNow < 0.35 { return }
        keys.shift = !lang.rtl && composes && startsWithCapital() ? .on : .off
    }

    private func startsWithCapital() -> Bool {
        let before = field.before
        switch textDocumentProxy.autocapitalizationType ?? .sentences {
        case .none: return false
        case .allCharacters: return true
        case .words: return before.last?.isWhitespace ?? true
        default:
            guard let last = before.last(where: { !"\"“”«([".contains($0) }) else { return true }
            if last.isNewline { return true }
            guard last.isWhitespace else { return false }
            return before.last { !$0.isWhitespace && !"\"“”»)]«([".contains($0) }.map { ".!?…؟".contains($0) } ?? true
        }
    }

    private func showPage(_ target: Action) {
        page = target
        keys.lang = lang
        let digits = Prefs.on(Prefs.numberRow)
        keys.letterRows = digits ? 5 : 4
        keys.layout = switch target {
        case .symbols: Layouts.symbols(lang, second: false)
        case .symbols2: Layouts.symbols(lang, second: true)
        default: digits ? Layouts.lettersWithDigits(lang) : Layouts.letters(lang)
        }
        keys.glideEnabled = composes && target == .letters
        view.setNeedsLayout()
    }

    /// With only one language turned on, the globe key goes to the iPhone's other keyboards instead.
    private func nextLanguage() {
        let next = Lang.after(lang, Prefs.languages)
        if next == lang { return advanceToNextInputMode() }
        finishWord(correct: false)
        settle()
        dropSuggestions()
        lang = next
        State.lang = next
        loadEngine()
        keys.shift = .off
        showPage(.letters)
        updateAutoShift()
        predictNext()
    }

    // MARK: - Words

    /// Makes the current word final. Returns the correction if autocorrect changed it.
    @discardableResult
    private func finishWord(correct: Bool, spaceFollows: Bool = false) -> Correction? {
        if word.isEmpty { return nil }
        let typed = word, unchanged = typed == resumed?.word
        var result = typed
        if correct && !glided && !unchanged && corrects && Prefs.on(Prefs.autocorrect) {
            let tap = tapResult?.typed == typed ? tapResult : engine?.tap(typed, previous: previous, touches: touches.of(typed.utf16.count))
            result = tap?.correction ?? typed
        }
        if result != typed { field.replace(typed, result) }
        let learned = learn(result, times: unchanged ? resumed?.times ?? 1 : 1)
        if spaceFollows && result == typed && (!unchanged || resumed?.times != 0) {
            // Suggestions for fewer letters may still be on show.
            let current = glided || unchanged || tapResult?.typed == typed
            finished = Finished(word: result, previous: previous, suggestions: current ? suggestions : [], learned: learned, glide: chosen(result))
        } else {
            keepRecord(result)
        }
        previous = contextAfter(result)
        word = ""
        glided = false
        resumed = nil
        tapResult = nil
        return result != typed ? Correction(typed: typed, committed: result) : nil
    }

    @discardableResult
    private func learn(_ text: String, times: Int = 1) -> Learned? {
        guard times > 0, learns, let engine, text.contains(where: \.isLetter), !text.contains(where: { $0.isNumber || $0.isWhitespace }),
              text.count > 1 || lang.rtl || engine.isKnown(text) else { return nil }
        let learned = Learned(word: engine.usualForm(text), times: times, previous: previous)
        engine.learn(learned.word, times: times, previous: previous)
        dictionaries.saveSoon()
        return learned
    }

    /// The context once `text` follows `previous`. A correction can be two words, as in «فکر کردم».
    private func contextAfter(_ text: String) -> String {
        Engine.context(previous, text.split(separator: " ").map { engine?.usualForm(String($0)) ?? String($0) }.joined(separator: " "))
    }

    private func keepRecord(_ text: String) {
        if let glide = chosen(text) { dictionaries.record(glide) }
    }

    /// Takes the last glide, with the word the user settled on.
    private func chosen(_ text: String) -> GlideLog.Entry? {
        defer { glideRecord = nil }
        var glide = glideRecord
        glide?.chosen = text
        return glide
    }

    private func applyGlideShift(_ text: String) -> String {
        switch glideShift {
        case .off: text
        case .on: Engine.capitalised(text)
        case .caps: text.uppercased()
        }
    }

    private func requestSuggestions() {
        guard let engine else { return clearSuggestions() }
        engine.mixSecondary = Prefs.on(Prefs.mixEnglish)
        let typed = word, context = previous, touched = touches.of(typed.utf16.count)
        let request = generation.next(), generation = generation
        worker.async { [weak self] in
            guard generation.isCurrent(request) else { return }
            let result = engine.tap(typed, previous: context, touches: touched)
            DispatchQueue.main.async {
                guard let self, generation.isCurrent(request), self.word == typed else { return }
                self.tapResult = result
                self.predicting = false
                self.show(result)
            }
        }
    }

    private func show(_ result: Engine.TapResult) {
        // First what space will commit, then the literal text, then the rest.
        let correction = corrects && Prefs.on(Prefs.autocorrect) && result.typed != resumed?.word ? result.correction : nil
        suggestions = Self.distinct([correction, result.typed].compactMap { $0 } + result.words)
        keys.setSuggestions(Array(suggestions.prefix(Self.strip)), emphasise: true)
    }

    private static func distinct(_ words: [String]) -> [String] {
        words.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Forgets the suggestions, but leaves the old words in the strip until `predictNext` or `requestSuggestions`
    /// has new ones, a moment later. An empty strip shows the tools, which would flash up after every word.
    private func dropSuggestions() {
        generation.next()
        suggestions = []
        predicting = false
        tapResult = nil
    }

    private func clearSuggestions() {
        dropSuggestions()
        keys.setSuggestions([], emphasise: false)
    }
}

// MARK: - Keys

extension KeyboardViewController: KeyboardViewDelegate {
    func onKey(_ key: Key, at: CGPoint?) {
        switch key.action {
        case .text: type(keys.shift != .off && key.isLetter ? key.text.uppercased() : key.text, at: at)
        case .space: space()
        case .backspace: backspace()
        case .enter: enter()
        case .shift: toggleShift()
        case .symbols, .symbols2, .letters: showPage(key.action)
        case .language: nextLanguage()
        }
    }

    func onText(_ text: String) { type(text, at: nil) }

    func onLongPress(_ key: Key) { advanceToNextInputMode() }

    func onRepeat(_ key: Key) { if key.action == .backspace { backspace() } }

    func onMoveCursor(_ steps: Int) {
        finishWord(correct: false)
        settle()
        autoSpace = false
        dropSuggestions()
        field.moveCursor(steps)
        checkFieldSoon()
    }

    func onDeleteWords(_ total: Int) {
        if !word.isEmpty { resetWord() }
        settle()
        autoSpace = false
        while deleted.count < total {
            // The last word with the spaces after it, or a run of spaces.
            let before = field.before
            let spaces = before.reversed().prefix { $0.isWhitespace }.count
            let letters = before.dropLast(spaces).reversed().prefix { !$0.isWhitespace }.count
            if spaces + letters == 0 { break }
            let chunk = String(before.suffix(spaces + letters))
            deleted.append(chunk)
            field.delete(chunk)
        }
        while deleted.count > total { field.insert(deleted.removeLast()) }
    }

    func onDeleteWordsEnd() {
        deleted = []
        dropSuggestions()
        updateAutoShift()
        predictNext()
    }

    func onGlideStart() {
        glidePrevious = word.isEmpty ? contextHere(insideWord: true) : contextAfter(word)
    }

    func onGlide(_ xs: [Float], _ ys: [Float]) -> Bool {
        generation.next() // drops a progress result that is still on its way
        guard let engine else { return false }
        engine.mixSecondary = Prefs.on(Prefs.mixEnglish)
        let found = engine.glide(xs, ys, previous: glidePrevious)
        if found.isEmpty {
            clearSuggestions()
            return false
        }
        let hadWord = !word.isEmpty
        finishWord(correct: true)
        if spaces, let last = field.before.last, hadWord || Self.isLetterOrDigit(last) || ".,!?;:،؛؟)".contains(last) { field.insert(" ") }
        glideShift = keys.shift
        suggestions = Self.distinct(found.map(applyGlideShift))
        word = suggestions[0]
        glided = true
        previous = glidePrevious
        predicting = false
        glideRecord = Prefs.on(Prefs.recordGlides) && learns
            ? GlideLog.Entry(lang: lang, chosen: word, first: word, previous: previous, xs: xs, ys: ys) : nil
        settle()
        autoSpace = false
        field.insert(word)
        keys.setSuggestions(Array(suggestions.prefix(Self.strip)), emphasise: true)
        if keys.shift == .on { keys.shift = .off }
        return true
    }

    func onGlideProgress(_ xs: [Float], _ ys: [Float]) {
        guard let engine else { return }
        engine.mixSecondary = Prefs.on(Prefs.mixEnglish)
        let context = glidePrevious, request = generation.next(), generation = generation
        worker.async { [weak self] in
            guard generation.isCurrent(request) else { return }
            let found = engine.glide(xs, ys, previous: context, limit: Self.strip)
            DispatchQueue.main.async {
                if generation.isCurrent(request), !found.isEmpty { self?.keys.setSuggestions(found, emphasise: true) }
            }
        }
    }

    func onSuggestion(_ index: Int) {
        guard suggestions.indices.contains(index), !word.isEmpty || predicting else { return }
        let picked = suggestions[index]
        let literal = !predicting && !glided && picked == word
        // Choosing the text as typed is a deliberate "this is a word".
        var times = literal ? 2 : 1
        if let resumed, resumed.word == picked, resumed.times > 0 { times = resumed.times }
        if predicting {
            previous = contextHere(insideWord: true)
            if let last = field.before.last, !last.isWhitespace, !Self.opening.contains(last) { field.insert(" ") }
            field.insert(picked)
        } else {
            field.replace(word, picked)
        }
        if spaces { field.insert(" ") }
        let last = Finished(word: picked, previous: previous, suggestions: suggestions, learned: learn(picked, times: times), glide: chosen(picked))
        resetWord()
        finished = last
        autoSpace = spaces
        if keys.shift == .on { keys.shift = .off }
        updateAutoShift()
        predictNext()
    }

    /// Offers to forget a learned word.
    func onSuggestionHeld(_ word: String) {
        guard let engine else { return }
        if engine.user.remembers(word) {
            keys.notice = .init(text: Shared.forgetMessage(word, own: !engine.isOffered(word)), buttons: [
                ("Forget", { [weak self] in
                    guard let self else { return }
                    dictionaries.forget(word, lang)
                    tapResult = nil
                    if self.word.isEmpty { predictNext() } else if !glided { requestSuggestions() }
                }),
                ("Cancel", {}),
            ])
        } else {
            say(engine.isOffered(word) ? "“\(word)” comes from the dictionary." : "“\(word)” hasn't been learned.")
        }
    }

    private func say(_ text: String) {
        keys.notice = .init(text: text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            if self?.keys.notice?.text == text { self?.keys.notice = nil }
        }
    }

    func onTool(_ tool: Tool) {
        switch tool {
        case .emoji:
            dictionaries.keepOnly(lang) // emoji need a lot of memory
            openPanel().showEmoji()
        case .clipboard:
            showClips()
        case .oneHanded: moveKeys(keys.side == .full ? .right : .full)
        case .fullWidth: moveKeys(.full)
        case .otherSide: moveKeys(keys.side == .left ? .right : .left)
        case .settings: openSettings()
        case .hide: dismissKeyboard()
        case .more: break
        }
    }

    private func moveKeys(_ side: Side) {
        State.side = side
        keys.side = side
    }

    /// iOS has no official way for a keyboard to open its app, but the application is reachable from here.
    private func openSettings() {
        var responder: UIResponder? = self
        while let next = responder, !(next is UIApplication) { responder = next.next }
        guard let responder, let url = URL(string: "mykboard://settings") else { return say("Open the MyKBoard app to change settings.") }
        let open = #selector(UIApplicationOpening.open(_:options:completionHandler:))
        guard responder.responds(to: open) else { return say("Open the MyKBoard app to change settings.") }
        typealias Open = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
        unsafeBitCast(responder.method(for: open), to: Open.self)(responder, open, url as NSURL, [:], nil)
    }
}

/// The name of a method that extensions may not mention directly.
@objc private protocol UIApplicationOpening {
    @objc(openURL:options:completionHandler:) func open(_ url: NSURL, options: NSDictionary, completionHandler: AnyObject?)
}

// MARK: - Panels

extension KeyboardViewController: PanelViewDelegate {
    private func openPanel() -> PanelView {
        closePanel()
        finishWord(correct: false)
        settle()
        dropSuggestions()
        keys.isHidden = true
        let panel = PanelView()
        panel.delegate = self
        fill(panel)
        self.panel = panel
        return panel
    }

    private func closePanel() {
        panel?.removeFromSuperview()
        panel = nil
        keys.isHidden = false
    }

    private func showClips() {
        let panel = openPanel()
        guard hasFullAccess else {
            return panel.showClips([], advice: "To paste from here, allow full access for MyKBoard in the iPhone's Settings, under General → Keyboard → Keyboards.")
        }
        guard Prefs.on(Prefs.clipboard) else {
            ClipHistory.shared.clear()
            return panel.showClips([], advice: "Clipboard history is turned off in MyKBoard's settings.")
        }
        let allowed = ClipHistory.shared.look()
        panel.showClips(ClipHistory.shared.list(), advice: allowed
            ? "Text you have copied appears here when you open this page, and stays for up to an hour. It is never saved to disk."
            : "iOS didn't let MyKBoard read what you copied. To allow it for good, look for MyKBoard under Apps in the iPhone's Settings, then Paste from Other Apps.")
    }

    func onPanelText(_ text: String) {
        settle()
        autoSpace = false
        field.insert(text)
    }

    func onPanelBackspace() { backspace() }

    func onPanelClose() {
        closePanel()
        updateAutoShift()
        predictNext()
    }

    func onClearClips() {
        ClipHistory.shared.clear()
        showClips()
    }
}
