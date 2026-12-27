import MyKBoardCore
import UIKit

enum Shift { case off, on, caps }

/// Buttons beside the keys and suggestions.
enum Tool: Int {
    case emoji, more, clipboard, oneHanded, settings, hide, fullWidth, otherSide

    var icon: String {
        switch self {
        case .emoji: "face.smiling"
        case .more: "ellipsis"
        case .clipboard: "doc.on.clipboard"
        case .oneHanded: "keyboard.onehanded.right"
        case .settings: "gearshape"
        case .hide: "keyboard.chevron.compact.down"
        case .fullWidth: "arrow.left.and.right"
        case .otherSide: "chevron.left"
        }
    }

    var label: String {
        switch self {
        case .emoji: "Emoji"
        case .more: "More tools"
        case .clipboard: "Clipboard"
        case .oneHanded: "One-handed keyboard"
        case .settings: "Keyboard settings"
        case .hide: "Hide keyboard"
        case .fullWidth: "Full-width keyboard"
        case .otherSide: "Move to the other side"
        }
    }
}

enum EnterKey: String {
    case enter = "return.left", search = "magnifyingglass", done = "checkmark", go = "arrow.right"
    var label: String {
        switch self {
        case .enter: "Return"
        case .search: "Search"
        case .done: "Done"
        case .go: "Go"
        }
    }
}

protocol KeyboardViewDelegate: AnyObject {
    /// `at` is where it was touched, in key units of the plain letters page; nil if unknown.
    func onKey(_ key: Key, at: CGPoint?)
    func onText(_ text: String)
    func onLongPress(_ key: Key)
    func onRepeat(_ key: Key)
    func onMoveCursor(_ steps: Int)
    func onSuggestion(_ index: Int)
    func onSuggestionHeld(_ word: String)
    func onTool(_ tool: Tool)

    /// Words to have deleted since the finger began sliding left from backspace; may go down again.
    func onDeleteWords(_ total: Int)
    func onDeleteWordsEnd()
    func onGlideStart()

    /// Trace in key units. Returns false if it matched no word.
    func onGlide(_ xs: [Float], _ ys: [Float]) -> Bool
    func onGlideProgress(_ xs: [Float], _ ys: [Float])
}

/// Draws the suggestion strip and the keys, and turns touches into key presses and glides.
final class KeyboardView: UIView, UIInputViewAudioFeedback {
    /// Finger travel, in key units, that turns a press into a glide.
    private static let glideStart: CGFloat = 0.65
    private static let oneHandedWidth: CGFloat = 0.8

    weak var delegate: KeyboardViewDelegate?
    var glideEnabled = true
    var haptics = false
    var longPress: TimeInterval = 0.32
    var side = Side.full { didSet { if side != oldValue { arrange() } } }

    /// Rows on the letters page; other pages stretch to the same height.
    var letterRows = 4 { didSet { if letterRows != oldValue { arrange() } } }
    var heightPercent = 100 { didSet { if heightPercent != oldValue { arrange() } } }
    var layout = Layouts.letters(.en) { didSet { cancelTouches(); arrange() } }
    var lang = Lang.en
    var oneLanguage = false

    /// With one language the language key only opens iOS's other keyboards, which iOS's own globe does too.
    var hidesLanguageKey = false { didSet { if hidesLanguageKey != oldValue { arrange() } } }

    /// Whether the language key looks like a globe. It would be a second one where iOS puts its own below the keys.
    var showsGlobe = false { didSet { if showsGlobe != oldValue { contentChanged() } } }
    var shift = Shift.off { didSet { if shift != oldValue { contentChanged() } } }
    var enterKey = EnterKey.enter { didSet { if enterKey != oldValue { contentChanged() } } }

    private var suggestions = [String]()
    private var emphasised = false

    /// `emphasise` marks the first word as the one space will commit.
    func setSuggestions(_ words: [String], emphasise: Bool) {
        if !words.isEmpty { showTools = false }
        if words == suggestions && emphasise == emphasised { return }
        suggestions = words
        emphasised = emphasise
        contentChanged()
    }

    /// A question or remark in place of the suggestions, with buttons that also make it go away.
    struct Notice {
        let text: String
        var buttons: [(String, () -> Void)] = []
    }

    var notice: Notice? { didSet { cancelTouches(); contentChanged() } }

    /// The strip shows tools instead of suggestions; also whenever there is nothing to suggest.
    private var showTools = false
    private let toolbar: [Tool] = [.clipboard, .oneHanded, .settings, .hide]

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isMultipleTouchEnabled = true
        contentMode = .redraw
        backgroundColor = Palette.clear
        trail.fillColor = nil
        trail.lineWidth = 6
        trail.lineCap = .round
        trail.lineJoin = .round
        trail.opacity = 0.65
        layer.addSublayer(trail)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var enableInputClicksWhenVisible: Bool { true }

    // MARK: - Geometry

    private struct Cell { let key: Key, rect: CGRect, row: Int }
    private struct ToolButton { let tool: Tool, rect: CGRect }

    static let stripHeight: CGFloat = 46
    private var stripHeight: CGFloat { Self.stripHeight }
    private let sidePad: CGFloat = 3
    private let stripEnd: CGFloat = 46
    private var rowHeight: CGFloat = 1
    private var unit: CGFloat = 1
    private var keysLeft: CGFloat = 0
    private var cells = [Cell]()

    /// Shown in the free space of the one-handed keyboard.
    private var sideButtons = [ToolButton]()

    func height(landscape: Bool) -> CGFloat {
        stripHeight + (landscape ? 40 : 56) * CGFloat(heightPercent) / 100 * CGFloat(letterRows) + 4
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        arrange()
    }

    private var area: CGRect { bounds.inset(by: UIEdgeInsets(top: 0, left: safeAreaInsets.left, bottom: 0, right: safeAreaInsets.right)) }

    private func arrange() {
        let area = area, keysHeight = bounds.height - stripHeight - 4
        guard area.width > 0, keysHeight > 0 else { return }
        let width = side == .full ? area.width : area.width * Self.oneHandedWidth
        keysLeft = area.minX + (side == .right ? area.width - width : 0) + sidePad
        unit = (width - 2 * sidePad) / CGFloat(layout.columns)
        rowHeight = keysHeight / CGFloat(layout.rows.count)
        var saved: CGFloat = 0 // the space bar gets the room of a hidden language key
        cells = layout.placed.compactMap {
            var rect = CGRect(x: keysLeft + CGFloat($0.left) * unit, y: stripHeight + CGFloat($0.row) * rowHeight,
                              width: CGFloat($0.key.weight) * unit, height: rowHeight)
            if $0.key.action == .language && hidesLanguageKey { saved = rect.width; return nil }
            rect.origin.x -= saved
            if $0.key.action == .space { rect.size.width += saved; saved = 0 }
            return Cell(key: $0.key, rect: rect, row: $0.row)
        }
        let margin = side == .left ? area.minX + width : area.minX
        sideButtons = side == .full ? [] : [Tool.fullWidth, .otherSide].enumerated().map { i, tool in
            ToolButton(tool: tool, rect: CGRect(x: margin, y: stripHeight + keysHeight * (0.2 + 0.35 * CGFloat(i)),
                                                width: area.width - width, height: keysHeight * 0.25))
        }
        contentChanged()
    }

    /// The room between the buttons at the ends of the strip.
    private var stripMiddle: CGRect { CGRect(x: area.minX + stripEnd, y: 0, width: area.width - 2 * stripEnd, height: stripHeight) }

    private func split(_ rect: CGRect, _ n: Int) -> [CGRect] {
        let w = rect.width / CGFloat(max(n, 1))
        return (0..<n).map { CGRect(x: rect.minX + CGFloat($0) * w, y: rect.minY, width: w, height: rect.height) }
    }

    /// What the strip shows now, left to right.
    private func stripButtons() -> [ToolButton] {
        if notice != nil { return [] }
        let middle = stripMiddle
        let ends = [
            ToolButton(tool: .emoji, rect: CGRect(x: area.minX, y: 0, width: stripEnd, height: stripHeight)),
            ToolButton(tool: .more, rect: CGRect(x: middle.maxX, y: 0, width: stripEnd, height: stripHeight)),
        ]
        if !showTools && !suggestions.isEmpty { return ends }
        return ends + zip(toolbar, split(middle, toolbar.count)).map { ToolButton(tool: $0, rect: $1) }
    }

    private func suggestionRects() -> [CGRect] { showTools || notice != nil ? [] : split(stripMiddle, suggestions.count) }

    private func noticeRects() -> [CGRect] {
        guard let n = notice?.buttons.count else { return [] }
        let width = CGFloat(n) * 74
        return split(CGRect(x: area.maxX - width - 6, y: 0, width: width, height: stripHeight), n)
    }

    /// The key at a point, or the nearest one in that row (rows may be indented).
    private func cellAt(_ p: CGPoint) -> Cell? {
        let row = min(max(Int((p.y - stripHeight) / rowHeight), 0), layout.rows.count - 1)
        func distance(_ c: Cell) -> CGFloat { max(c.rect.minX - p.x, p.x - c.rect.maxX, 0) }
        return cells.filter { $0.row == row }.min { distance($0) < distance($1) }
    }

    // MARK: - Touch

    private final class Press {
        let touch: UITouch, cell: Cell, start: CGPoint
        var popup = -1
        var repeating = false, consumed = false
        var cursorX: CGFloat?
        var deleted = -1 // words, once sliding left from backspace
        init(_ touch: UITouch, _ cell: Cell, _ start: CGPoint) { self.touch = touch; self.cell = cell; self.start = start }
    }

    private enum StripTouch: Equatable { case tool(Tool), word(Int), notice(Int) }

    private var press: Press?
    private var stripTouch: StripTouch?
    private var gliding = false
    private var trace = [CGPoint]()
    private var lastProgress: TimeInterval = 0
    private var timer: Timer?
    private let trail = CAShapeLayer()

    private let tapFeedback = UIImpactFeedbackGenerator(style: .light)
    private let stepFeedback = UISelectionFeedbackGenerator()

    private func after(_ seconds: TimeInterval, repeats: Bool = false, _ run: @escaping () -> Void) {
        timer?.invalidate()
        let new = Timer(timeInterval: seconds, repeats: repeats) { _ in run() }
        RunLoop.main.add(new, forMode: .common)
        timer = new
    }

    func cancelTouches() {
        timer?.invalidate()
        press = nil
        stripTouch = nil
        endTrail()
        setNeedsDisplay()
    }

    private func endTrail() {
        gliding = false
        trace = []
        trail.path = nil
    }

    private func feedback() {
        UIDevice.current.playInputClick()
        if haptics { tapFeedback.impactOccurred() }
    }

    private func stripAt(_ p: CGPoint) -> StripTouch? {
        if let b = (stripButtons() + sideButtons).first(where: { $0.rect.contains(p) }) { return .tool(b.tool) }
        if let i = suggestionRects().firstIndex(where: { $0.contains(p) }) { return .word(i) }
        return noticeRects().firstIndex { $0.contains(p) }.map { .notice($0) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) { down(touch) }
    }

    private func down(_ touch: UITouch) {
        if gliding { return }
        let p = touch.location(in: self)
        // Typing with two thumbs: the next key goes down before the previous one is up.
        if let press { finish(press) }
        stripTouch = stripAt(p)
        setNeedsDisplay()
        if stripTouch != nil || p.y < stripHeight {
            if case .word(let i) = stripTouch {
                let word = suggestions[i]
                after(longPress + 0.13) { [weak self] in
                    guard let self, stripTouch == .word(i) else { return }
                    stripTouch = nil
                    if haptics { tapFeedback.impactOccurred() }
                    delegate?.onSuggestionHeld(word)
                }
            }
            return
        }
        if notice != nil { notice = nil } // typing on answers the question
        guard let cell = cellAt(p) else { return }
        let new = Press(touch, cell, p)
        press = new
        trace = [p]
        feedback()
        switch cell.key.action {
        case .backspace:
            after(0.38) { [weak self] in
                self?.after(0.055, repeats: true) { [weak self] in
                    guard let self, let press else { return }
                    press.repeating = true
                    delegate?.onRepeat(press.cell.key)
                }
            }
        case .language: after(longPress + 0.13) { [weak self] in self?.held() }
        default: if !cell.key.alternates.isEmpty { after(longPress) { [weak self] in self?.held() } }
        }
    }

    private func held() {
        guard let press, !gliding else { return }
        if haptics { tapFeedback.impactOccurred(intensity: 1) }
        if press.cell.key.action == .language {
            press.consumed = true
            delegate?.onLongPress(press.cell.key)
        } else {
            press.popup = popupIndex(press, press.start.x)
        }
        setNeedsDisplay()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if let press, press.touch === touch {
                for t in event?.coalescedTouches(for: touch) ?? [touch] { move(press, t.preciseLocation(in: self)) }
                if gliding {
                    drawTrail()
                    if touch.timestamp - lastProgress > 0.09 {
                        lastProgress = touch.timestamp
                        let (xs, ys) = unitTrace()
                        delegate?.onGlideProgress(xs, ys)
                    }
                }
            } else if case .word = stripTouch, stripAt(touch.location(in: self)) != stripTouch {
                timer?.invalidate()
            }
        }
    }

    private func move(_ press: Press, _ p: CGPoint) {
        if press.popup >= 0 {
            let index = popupIndex(press, p.x)
            if index != press.popup { press.popup = index; setNeedsDisplay() }
            return
        }
        if press.repeating || press.consumed && press.cursorX == nil { return }
        switch press.cell.key.action {
        case .space: moveCursor(press, p.x)
        case .backspace: slideDelete(press, p.x)
        default:
            guard glideEnabled, press.cell.key.isLetter else { return }
            trace.append(p)
            if !gliding, hypot((p.x - press.start.x) / unit, (p.y - press.start.y) / rowHeight) > Self.glideStart {
                gliding = true
                timer?.invalidate()
                setNeedsDisplay() // the key is no longer pressed
                delegate?.onGlideStart()
            }
        }
    }

    private func slideDelete(_ press: Press, _ x: CGFloat) {
        let words = max(0, Int((press.start.x - x - 12) / 26))
        if press.deleted < 0 {
            if words == 0 { return }
            timer?.invalidate()
        }
        if words == press.deleted { return }
        press.deleted = words
        if haptics { stepFeedback.selectionChanged() }
        delegate?.onDeleteWords(words)
    }

    private func moveCursor(_ press: Press, _ x: CGFloat) {
        guard let from = press.cursorX else {
            if abs(x - press.start.x) >= 18 {
                press.cursorX = x
                press.consumed = true
            }
            return
        }
        let steps = Int((x - from) / 11)
        if steps == 0 { return }
        press.cursorX = from + CGFloat(steps) * 11
        if haptics { stepFeedback.selectionChanged() }
        delegate?.onMoveCursor(steps)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if let press, press.touch === touch {
                finish(press)
            } else if press == nil, let pressed = stripTouch {
                timer?.invalidate()
                stripTouch = nil
                setNeedsDisplay()
                if stripAt(touch.location(in: self)) == pressed { release(pressed) }
            }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { cancelTouches() }

    private func release(_ pressed: StripTouch) {
        feedback()
        switch pressed {
        case .tool(let tool): use(tool)
        case .word(let i): delegate?.onSuggestion(i)
        case .notice(let i): answer(i)
        }
    }

    private func answer(_ i: Int) {
        let action = notice?.buttons[i].1
        notice = nil
        action?()
    }

    private func use(_ tool: Tool) {
        guard tool == .more else { return delegate?.onTool(tool) ?? () }
        showTools.toggle()
        contentChanged()
    }

    private func finish(_ press: Press) {
        timer?.invalidate()
        self.press = nil
        let glided = gliding
        let (xs, ys) = unitTrace()
        let last = trace.last ?? press.start
        endTrail()
        setNeedsDisplay()
        if press.popup >= 0 { delegate?.onText(shifted(press.cell.key.alternates[press.popup])) }
        else if press.deleted >= 0 { delegate?.onDeleteWordsEnd() }
        else if press.repeating || press.consumed { return }
        else if glided {
            // A sloppy tap can look like the start of a glide.
            let near = hypot((last.x - press.start.x) / unit, (last.y - press.start.y) / rowHeight) < 1
            if delegate?.onGlide(xs, ys) == false, near { tapped(press) }
        } else { tapped(press) }
    }

    private func tapped(_ press: Press) {
        delegate?.onKey(press.cell.key, at: CGPoint(x: unitX(press.start.x), y: unitY(press.start.y)))
    }

    // Key units of the plain letters page, whatever rows are above it.
    private func unitX(_ x: CGFloat) -> CGFloat { (x - keysLeft) / unit }
    private func unitY(_ y: CGFloat) -> CGFloat { (y - stripHeight) / rowHeight - CGFloat(layout.rows.count - 4) }
    private func unitTrace() -> ([Float], [Float]) { (trace.map { Float(unitX($0.x)) }, trace.map { Float(unitY($0.y)) }) }

    private func shifted(_ s: String) -> String { shift == .off ? s : s.uppercased() }

    // MARK: - Popup with alternates

    private func popupRect(_ press: Press) -> CGRect {
        let cell = press.cell.rect, n = CGFloat(press.cell.key.alternates.count)
        let w = max(unit, 38) * n, h = rowHeight * 0.95
        let left = min(max(cell.midX - w / n / 2, area.minX + sidePad), max(area.minX + sidePad, area.maxX - sidePad - w))
        return CGRect(x: left, y: max(0, cell.minY - h), width: w, height: h)
    }

    private func popupIndex(_ press: Press, _ x: CGFloat) -> Int {
        let r = popupRect(press), n = press.cell.key.alternates.count
        return min(max(Int((x - r.minX) / (r.width / CGFloat(n))), 0), n - 1)
    }

    // MARK: - Drawing

    private static var fonts = [String: UIFont]()

    private func font(_ size: CGFloat, bold: Bool = false) -> UIFont {
        if !lang.rtl { return .systemFont(ofSize: size, weight: bold ? .semibold : .regular) }
        let name = bold ? "Vazirmatn-Bold" : "Vazirmatn-Medium", key = "\(name) \(size)"
        if let font = Self.fonts[key] { return font }
        let font = UIFont(name: name, size: size) ?? .systemFont(ofSize: size)
        Self.fonts[key] = font
        return font
    }

    override func draw(_ rect: CGRect) {
        drawStrip()
        for b in stripButtons() + sideButtons { drawTool(b) }
        for cell in cells { drawKey(cell, pressed: press?.cell.rect == cell.rect && !gliding) }
        guard let press, !gliding else { return }
        if press.popup >= 0 { drawPopup(press) } else if press.cell.key.isLetter { drawPreview(press.cell) }
    }

    private func box(_ rect: CGRect, _ radius: CGFloat, _ color: UIColor) {
        color.setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: radius).fill()
    }

    private func text(_ s: String, _ size: CGFloat, _ color: UIColor, at p: CGPoint, bold: Bool = false, room: CGFloat = .infinity, shrink: Bool = false) {
        var attributes: [NSAttributedString.Key: Any] = [.font: font(size, bold: bold), .foregroundColor: color]
        var s = s
        var measured = (s as NSString).size(withAttributes: attributes)
        if measured.width > room {
            if shrink {
                attributes[.font] = font((size * room / measured.width).rounded(.down), bold: bold)
            } else {
                var kept = s.count - 1
                while kept > 2, measured.width > room {
                    kept -= 1
                    let half = kept / 2
                    let short = s.prefix(kept - half) + "…" + s.suffix(half)
                    measured = (short as NSString).size(withAttributes: attributes)
                    if measured.width <= room || kept == 2 { s = String(short); break }
                }
            }
            measured = (s as NSString).size(withAttributes: attributes)
        }
        (s as NSString).draw(at: CGPoint(x: p.x - measured.width / 2, y: p.y - measured.height / 2), withAttributes: attributes)
    }

    private func icon(_ name: String, _ color: UIColor, at p: CGPoint, size: CGFloat = 18) {
        let shape = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .regular))
        guard let image = shape?.withTintColor(color, renderingMode: .alwaysOriginal) else { return }
        image.draw(at: CGPoint(x: p.x - image.size.width / 2, y: p.y - image.size.height / 2))
    }

    private func drawTool(_ b: ToolButton) {
        if stripTouch == .tool(b.tool) { box(b.rect.insetBy(dx: 4, dy: 4), 10, Palette.pressed) }
        let name = b.tool == .otherSide && side == .left ? "chevron.right" : b.tool.icon
        icon(name, b.tool == .more && showTools ? Palette.accent : Palette.hint, at: CGPoint(x: b.rect.midX, y: b.rect.midY), size: 19)
    }

    private func drawStrip() {
        if let notice {
            let rects = noticeRects()
            let left = area.minX + 12, right = (rects.first?.minX ?? area.maxX) - 6
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byWordWrapping
            let words = NSAttributedString(string: notice.text, attributes: [
                .font: UIFont.systemFont(ofSize: 13), .foregroundColor: Palette.text, .paragraphStyle: style])
            let height = words.boundingRect(with: CGSize(width: right - left, height: 40), options: .usesLineFragmentOrigin, context: nil).height
            words.draw(with: CGRect(x: left, y: (stripHeight - height) / 2, width: right - left, height: 40),
                       options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            for (i, r) in rects.enumerated() {
                box(r.insetBy(dx: 3, dy: 7), 10, stripTouch == .notice(i) ? Palette.pressed : i == 0 ? Palette.accent : Palette.key)
                let label = NSAttributedString(string: notice.buttons[i].0, attributes: [
                    .font: UIFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: i == 0 ? Palette.onAccent : Palette.text])
                label.draw(at: CGPoint(x: r.midX - label.size().width / 2, y: r.midY - label.size().height / 2))
            }
            return
        }
        for (i, r) in suggestionRects().enumerated() {
            if stripTouch == .word(i) { box(r.insetBy(dx: 4, dy: 5), 10, Palette.pressed) }
            if i > 0 { box(CGRect(x: r.minX - 0.5, y: r.height * 0.3, width: 1, height: r.height * 0.4), 0, Palette.special) }
            let strong = i == 0 && emphasised
            text(suggestions[i], 17, strong ? Palette.accent : Palette.text, at: CGPoint(x: r.midX, y: r.midY), bold: strong, room: r.width - 12)
        }
    }

    private func drawKey(_ cell: Cell, pressed: Bool) {
        let key = cell.key, r = cell.rect, center = CGPoint(x: r.midX, y: r.midY)
        let plain = key.action == .text && !key.isHalfSpace || key.action == .space
        let gapY = min(4.5, r.height * 0.08)
        box(r.insetBy(dx: 2.75, dy: gapY), 8.5, pressed ? Palette.pressed : key.action == .enter ? Palette.accent : plain ? Palette.key : Palette.special)
        switch key.action {
        case .text where key.isHalfSpace: text("نیم", 13, Palette.text, at: center)
        case .text:
            // Wide Persian letters would touch the digit in the corner.
            let y = lang.rtl && !key.hint.isEmpty ? center.y + 3 : center.y
            text(key.isLetter ? shifted(key.text) : key.text, lang.rtl ? 21 : 23, Palette.text, at: CGPoint(x: center.x, y: y), room: r.width - 9, shrink: true)
            if !key.hint.isEmpty { text(key.hint, 10, Palette.hint, at: CGPoint(x: r.maxX - 9, y: r.minY + gapY + 7)) }
        case .space: text(lang.label, 14, Palette.hint, at: center)
        case .shift: icon(shift == .off ? "shift" : shift == .on ? "shift.fill" : "capslock.fill", Palette.text, at: center)
        case .backspace: icon("delete.left", Palette.text, at: center)
        case .language where showsGlobe: icon("globe", Palette.text, at: center)
        case .language: text(lang == .fa ? "فا" : lang.id.uppercased(), lang.rtl ? 16 : 15, Palette.text, at: center)
        case .enter: icon(enterKey.rawValue, pressed ? Palette.text : Palette.onAccent, at: center)
        case .symbols: text(lang.rtl ? "؟۱۲۳" : "?123", 15, Palette.text, at: center)
        case .symbols2: text("=\\<", 15, Palette.text, at: center)
        case .letters: text(lang.rtl ? "الف" : "ABC", 15, Palette.text, at: center)
        }
    }

    private func raised(_ rect: CGRect, _ color: UIColor) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 1), blur: 5, color: UIColor(white: 0, alpha: 0.35).cgColor)
        box(rect, 12, color)
        context.restoreGState()
    }

    private func drawPreview(_ cell: Cell) {
        let w = max(cell.rect.width, 38) + 8, h = rowHeight * 0.95
        let x = min(max(cell.rect.midX - w / 2, area.minX + 1), area.maxX - w - 1)
        let r = CGRect(x: x, y: max(1, cell.rect.minY - h), width: w, height: h)
        raised(r, Palette.popup)
        text(shifted(cell.key.text), 31, Palette.text, at: CGPoint(x: r.midX, y: r.midY))
    }

    private func drawPopup(_ press: Press) {
        let r = popupRect(press), options = press.cell.key.alternates
        raised(r, Palette.popup)
        for (i, part) in split(r, options.count).enumerated() {
            let chosen = i == press.popup
            if chosen { box(part, 12, Palette.accent) }
            text(shifted(options[i]), 24, chosen ? Palette.onAccent : Palette.text, at: CGPoint(x: part.midX, y: part.midY))
        }
    }

    private func drawTrail() {
        let path = UIBezierPath()
        let points = trace.suffix(60)
        guard points.count > 1 else { return }
        path.move(to: points.first!)
        for p in points.dropFirst() { path.addLine(to: p) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trail.frame = bounds
        trail.strokeColor = Palette.accent.resolvedColor(with: traitCollection).cgColor
        trail.path = path.cgPath
        CATransaction.commit()
    }

    // MARK: - Accessibility: every key and button is a separate element for VoiceOver

    private final class Element: UIAccessibilityElement {
        var press: (() -> Void)?
        override func accessibilityActivate() -> Bool { press?(); return press != nil }
    }

    private var elements: [Element]?

    private func contentChanged() {
        elements = nil
        setNeedsDisplay()
    }

    override var isAccessibilityElement: Bool { get { false } set {} }

    override var accessibilityElements: [Any]? {
        get {
            if elements == nil { elements = makeElements() }
            return elements
        }
        set {}
    }

    private func makeElements() -> [Element] {
        func element(_ rect: CGRect, _ label: String, _ traits: UIAccessibilityTraits, _ press: @escaping () -> Void) -> Element {
            let e = Element(accessibilityContainer: self)
            e.accessibilityFrameInContainerSpace = rect
            e.accessibilityLabel = label
            e.accessibilityTraits = traits
            e.press = press
            return e
        }
        func action(_ name: String, _ run: @escaping () -> Void) -> UIAccessibilityCustomAction {
            UIAccessibilityCustomAction(name: name) { _ in run(); return true }
        }
        var all = stripButtons().map { b in element(b.rect, b.tool.label, .button) { [weak self] in self?.use(b.tool) } }
        if let notice {
            all.append(element(CGRect(x: 0, y: 0, width: bounds.width / 2, height: stripHeight), notice.text, .staticText) {})
            all += noticeRects().enumerated().map { i, r in element(r, notice.buttons[i].0, .button) { [weak self] in self?.answer(i) } }
        }
        all += suggestionRects().enumerated().map { i, r in
            let word = suggestions[i]
            let e = element(r, word, .button) { [weak self] in self?.delegate?.onSuggestion(i) }
            e.accessibilityCustomActions = [action("Forget") { [weak self] in self?.delegate?.onSuggestionHeld(word) }]
            return e
        }
        all += cells.map { cell in
            let key = cell.key
            let e = element(cell.rect, spoken(key), .keyboardKey) { [weak self] in self?.delegate?.onKey(key, at: nil) }
            e.accessibilityLanguage = lang.id
            e.accessibilityCustomActions = key.action == .language
                ? [action("Next iPhone keyboard") { [weak self] in self?.delegate?.onLongPress(key) }]
                : key.alternates.map { other in action(shifted(other)) { [weak self] in self?.delegate?.onText(self?.shifted(other) ?? other) } }
            return e
        }
        return all + sideButtons.map { b in element(b.rect, b.tool.label, .button) { [weak self] in self?.use(b.tool) } }
    }

    private func spoken(_ key: Key) -> String {
        switch key.action {
        case .text: key.isHalfSpace ? "Half-space" : key.isLetter ? shifted(key.text) : key.text
        case .space: "Space, \(lang.label)"
        case .shift: shift == .off ? "Shift" : shift == .on ? "Shift, on" : "Caps lock, on"
        case .backspace: "Delete"
        case .language: oneLanguage ? "Next iPhone keyboard" : "Next language"
        case .enter: enterKey.label
        case .symbols: "Symbols"
        case .symbols2: "More symbols"
        case .letters: "Letters"
        }
    }
}
