import UIKit

protocol PanelViewDelegate: AnyObject {
    func onPanelText(_ text: String)
    func onPanelBackspace()
    func onPanelClose()
    func onClearClips()
}

/// Takes the place of the keys to show emoji or copied text.
final class PanelView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    private struct Group { let name: String, icon: String, emoji: [[String]] }

    weak var delegate: PanelViewDelegate?
    private let grid = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
    private let bar = UIStackView()
    private let message = UILabel()
    private var selected = 0
    private var emoji = [[String]]()
    private var clips: [String]?
    private var repeating: Timer?
    private let emojiFont = EmojiFont()

    /// Each emoji is a list: the plain one, then its skin tones. Loaded when first needed.
    private static let groups: [Group] = {
        let icons = ["😀", "👋", "🐻", "🍔", "🚗", "⚽", "💡", "❤️", "🏁"]
        let text = Bundle.main.url(forResource: "emoji", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 12, nil)
        /// Whether this version of iOS can draw it.
        func known(_ emoji: String) -> Bool {
            let units = Array(String(emoji.unicodeScalars.first!).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: units.count)
            return CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count)
        }
        return text.components(separatedBy: "# ").filter { !$0.isEmpty }.enumerated().map { i, part in
            let lines = part.split(separator: "\n")
            return Group(name: String(lines[0]), icon: i < icons.count ? icons[i] : "•",
                         emoji: lines.dropFirst().map { $0.split(separator: " ").map(String.init) }.filter { known($0[0]) })
        }
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Palette.clear
        semanticContentAttribute = .forceLeftToRight
        bar.semanticContentAttribute = .forceLeftToRight
        bar.distribution = .fill
        grid.backgroundColor = .clear
        if #available(iOS 26, *) { grid.topEdgeEffect.isHidden = true } // blurs the first row
        grid.isPrefetchingEnabled = false // iOS allows keyboards little memory
        grid.dataSource = self
        grid.delegate = self
        grid.register(TextCell.self, forCellWithReuseIdentifier: "cell")
        message.numberOfLines = 0
        message.textAlignment = .center
        message.font = .systemFont(ofSize: 15)
        message.textColor = Palette.hint
        for view in [grid, message, bar] { addSubview(view) }
        grid.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(heldEmoji)))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let area = bounds.inset(by: UIEdgeInsets(top: 4, left: safeAreaInsets.left + 4, bottom: 0, right: safeAreaInsets.right + 4))
        let parts = area.divided(atDistance: 46, from: .maxYEdge)
        bar.frame = parts.slice
        grid.frame = parts.remainder
        message.frame = parts.remainder.insetBy(dx: 24, dy: 0)
        grid.collectionViewLayout.invalidateLayout()
    }

    // MARK: - Emoji

    func showEmoji() {
        clips = nil
        selected = State.recentEmoji.isEmpty ? 1 : 0
        showGroup()
    }

    private func showGroup() {
        emoji = selected == 0 ? State.recentEmoji.map { [$0] } : Self.groups[selected - 1].emoji
        show(emoji.isEmpty ? "Emoji you use appear here." : nil)
        fillBar(["🕘"] + Self.groups.map(\.icon), ["Recent"] + Self.groups.map(\.name), selected) { [weak self] i in
            self?.selected = i
            self?.showGroup()
        }
    }

    private func show(_ text: String?) {
        message.text = text
        grid.reloadData()
        grid.setContentOffset(.zero, animated: false)
    }

    /// Skin tones take the place of the category tabs until one is picked.
    @objc private func heldEmoji(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, clips == nil,
              let forms = grid.indexPathForItem(at: gesture.location(in: grid)).map({ emoji[$0.item] }), forms.count > 1 else { return }
        fillBar(forms, forms, -1) { [weak self] i in
            self?.pick(forms[i])
            self?.showGroup()
        }
    }

    private func pick(_ emoji: String) {
        State.recentEmoji = Array(([emoji] + State.recentEmoji.filter { $0 != emoji }).prefix(40))
        delegate?.onPanelText(emoji)
    }

    // MARK: - Copied text

    /// `advice` is shown instead when there are no clips.
    func showClips(_ clips: [String], advice: String) {
        self.clips = clips
        show(clips.isEmpty ? advice : nil)
        fillBar([clips.isEmpty ? "" : "Clear all"], ["Clear all copied text"], -1) { [weak self] _ in
            if !clips.isEmpty { self?.delegate?.onClearClips() }
        }
    }

    // MARK: - Tabs

    private func fillBar(_ tabs: [String], _ names: [String], _ active: Int, _ onTab: @escaping (Int) -> Void) {
        bar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let letters = button("ABC", 15, "Letters") { [weak self] in self?.delegate?.onPanelClose() }
        letters.widthAnchor.constraint(equalToConstant: 52).isActive = true
        bar.addArrangedSubview(letters)
        var first: UIView?
        for (i, tab) in tabs.enumerated() {
            let view = button(tab, tabs.count > 1 ? 19 : 15, names[i]) { onTab(i) }
            view.backgroundColor = i == active ? Palette.special : nil
            view.alpha = active < 0 || i == active ? 1 : 0.6
            view.layer.cornerRadius = 10
            if i == active { view.accessibilityTraits.insert(.selected) }
            bar.addArrangedSubview(view)
            if let first { view.widthAnchor.constraint(equalTo: first.widthAnchor).isActive = true } else { first = view }
        }
        let delete = button("", 15, "Delete") {}
        delete.setImage(UIImage(systemName: "delete.left"), for: .normal)
        delete.tintColor = Palette.text
        delete.addTarget(self, action: #selector(deleteDown), for: .touchDown)
        delete.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        delete.widthAnchor.constraint(equalToConstant: 52).isActive = true
        bar.addArrangedSubview(delete)
    }

    private func button(_ title: String, _ size: CGFloat, _ name: String, _ run: @escaping () -> Void) -> UIButton {
        let view = UIButton(type: .custom, primaryAction: UIAction { _ in run() })
        view.setTitle(title, for: .normal)
        view.setTitleColor(Palette.text, for: .normal)
        view.titleLabel?.font = .systemFont(ofSize: size)
        view.accessibilityLabel = name
        return view
    }

    @objc private func deleteDown() {
        delegate?.onPanelBackspace()
        repeating = Timer.scheduledTimer(withTimeInterval: 0.38, repeats: false) { [weak self] _ in
            self?.repeating = Timer.scheduledTimer(withTimeInterval: 0.055, repeats: true) { [weak self] _ in self?.delegate?.onPanelBackspace() }
        }
    }

    @objc private func deleteUp() { repeating?.invalidate() }

    override func willMove(toWindow window: UIWindow?) { if window == nil { deleteUp() } }

    // MARK: - Grid

    private final class TextCell: UICollectionViewCell {
        let label = UILabel()
        override init(frame: CGRect) {
            super.init(frame: frame)
            label.frame = contentView.bounds
            label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            contentView.addSubview(label)
            contentView.layer.cornerRadius = 10
            isAccessibilityElement = true
            accessibilityTraits = .button
        }
        required init?(coder: NSCoder) { fatalError("not used") }
    }

    func collectionView(_: UICollectionView, numberOfItemsInSection _: Int) -> Int { clips?.count ?? emoji.count }

    func collectionView(_ view: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        let cell = view.dequeueReusableCell(withReuseIdentifier: "cell", for: path) as! TextCell
        let text = clips?[path.item] ?? emoji[path.item][0]
        cell.label.text = text
        cell.accessibilityLabel = text
        cell.label.textColor = Palette.text
        cell.label.font = clips == nil ? emojiFont.next() : .systemFont(ofSize: 15)
        cell.label.numberOfLines = clips == nil ? 1 : 2
        cell.label.textAlignment = clips == nil ? .center : .natural
        cell.label.frame = clips == nil ? cell.contentView.bounds : cell.contentView.bounds.insetBy(dx: 14, dy: 4)
        cell.contentView.backgroundColor = clips == nil ? nil : Palette.key
        return cell
    }

    func collectionView(_ view: UICollectionView, layout _: UICollectionViewLayout, sizeForItemAt _: IndexPath) -> CGSize {
        if clips != nil { return CGSize(width: view.bounds.width - 8, height: 52) }
        return CGSize(width: (view.bounds.width / (view.bounds.width / 46).rounded(.down)) - 0.01, height: 46)
    }

    func collectionView(_: UICollectionView, layout _: UICollectionViewLayout, minimumLineSpacingForSectionAt _: Int) -> CGFloat { clips == nil ? 0 : 6 }
    func collectionView(_: UICollectionView, layout _: UICollectionViewLayout, minimumInteritemSpacingForSectionAt _: Int) -> CGFloat { 0 }
    func collectionView(_: UICollectionView, layout _: UICollectionViewLayout, insetForSectionAt _: Int) -> UIEdgeInsets {
        clips == nil ? .zero : UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
    }

    func collectionView(_: UICollectionView, didSelectItemAt path: IndexPath) {
        UIDevice.current.playInputClick()
        if let clips { delegate?.onPanelText(clips[path.item]) } else { pick(emoji[path.item][0]) }
    }
}

/// The iPhone's emoji font in short-lived copies. iOS keeps every emoji it has drawn for as long as the font exists,
/// which for the system's own font is forever, and a keyboard that takes too much memory is ended.
private final class EmojiFont {
    private static let size: CGFloat = 27
    private var font: UIFont?
    private var uses = 0

    func next() -> UIFont {
        uses += 1
        if font == nil || uses > 60 {
            uses = 0
            font = Self.copy() ?? .systemFont(ofSize: Self.size)
        }
        return font!
    }

    private static func copy() -> UIFont? {
        let system = CTFontCreateWithName("AppleColorEmoji" as CFString, size, nil)
        guard let file = CTFontCopyAttribute(system, kCTFontURLAttribute) as? URL,
              let data = try? Data(contentsOf: file, options: .alwaysMapped),
              let all = CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor],
              let found = all.first(where: { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String == "AppleColorEmoji" })
        else { return nil }
        return CTFontCreateWithFontDescriptor(found, size, nil) as UIFont
    }
}
