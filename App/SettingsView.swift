import MyKBoardCore
import SwiftUI
import UniformTypeIdentifiers

struct TextFile: FileDocument {
    static let readableContentTypes = [UTType.plainText]
    let text: String
    init(_ text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self) }
    func fileWrapper(configuration _: WriteConfiguration) -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}

struct SettingsView: View {
    private enum Setting {
        static func toggle(_ key: String) -> AppStorage<Bool> { AppStorage(wrappedValue: Prefs.initial[key] as! Bool, key, store: Shared.defaults) }
        static func number(_ key: String) -> AppStorage<Int> { AppStorage(wrappedValue: Prefs.initial[key] as! Int, key, store: Shared.defaults) }
    }

    private var autocorrect = Setting.toggle(Prefs.autocorrect)
    private var nextWords = Setting.toggle(Prefs.nextWords)
    private var mixEnglish = Setting.toggle(Prefs.mixEnglish)
    private var clipboard = Setting.toggle(Prefs.clipboard)
    private var numberRow = Setting.toggle(Prefs.numberRow)
    private var haptics = Setting.toggle(Prefs.haptics)
    private var recordGlides = Setting.toggle(Prefs.recordGlides)
    private var height = Setting.number(Prefs.height)
    private var longPress = Setting.number(Prefs.longPress)
    private var theme = Setting.number(Prefs.theme)
    @AppStorage(Prefs.languagesOff, store: Shared.defaults) private var languagesOff = ""
    @AppStorage(Prefs.fullAccessAt, store: Shared.defaults) private var fullAccessAt = 0.0

    @Environment(\.scenePhase) private var phase
    @State private var turnedOn = false
    @State private var glides = 0
    @State private var sample = ""
    @FocusState private var typing: Bool

    @State private var saving: (file: TextFile, name: String)?
    @State private var importing = false
    @State private var asking: Question?
    @State private var remark: String?
    @State private var showing: Guide?

    private enum Question: Identifiable {
        case words, glides
        var id: Self { self }
        var text: String { self == .words ? "Delete every word the keyboard has learned from you?" : "Delete all recorded glides from this phone?" }
    }

    init() {}

    var body: some View {
        NavigationStack {
            Form {
                setup
                languages
                typingSection
                look
                words
                tuning
                Section { NavigationLink("Licences and credits") { LicencesView() } }
            }
            .navigationTitle("MyKBoard")
            .scrollDismissesKeyboard(.immediately)
        }
        .onChange(of: phase, initial: true) { refresh() }
        .fileExporter(isPresented: Binding { saving != nil } set: { if !$0 { saving = nil } }, document: saving?.file,
                      contentType: .plainText, defaultFilename: saving?.name) { result in
            if case .failure = result { remark = "Couldn't write that file." }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.text, .data]) { result in
            if case .success(let url) = result { Task { remark = await read(url) } }
        }
        .confirmationDialog(asking?.text ?? "", isPresented: Binding { asking != nil } set: { if !$0 { asking = nil } },
                            titleVisibility: .visible, presenting: asking) { question in
            Button("Delete", role: .destructive) {
                Task {
                    if question == .words { await WordStore.shared.forgetAll() } else { await WordStore.shared.deleteGlides() }
                    refresh()
                }
            }
        }
        .sheet(item: $showing) { GuideView(guide: $0) }
        .alert(remark ?? "", isPresented: Binding { remark != nil } set: { if !$0 { remark = nil } }) {}
    }

    private func refresh() {
        let keyboards = UserDefaults.standard.stringArray(forKey: "AppleKeyboards") ?? []
        turnedOn = keyboards.contains("\(Bundle.main.bundleIdentifier!).keyboard")
        Task { glides = await WordStore.shared.countGlides() }
    }

    // MARK: - Sections

    private var setup: some View {
        Section {
            step(turnedOn, "Keyboard is turned on", .turnOn)
            step(fullAccessAt > 0, "Full access has been used", .fullAccess)
            TextField("Try it here: hold the globe to switch to MyKBoard", text: $sample, axis: .vertical)
                .lineLimit(3...6)
                .focused($typing)
                .accessibilityIdentifier("try")
        } footer: {
            Text("""
            The keyboard works without full access. With it, keys can vibrate, copied text can be pasted from the keyboard, \
            and learned words can be seen, exported and imported here. MyKBoard never uses the internet, with or without it.
            """)
        }
    }

    /// iOS offers no link to its keyboard list, and the app's own page in Settings has no way to add the keyboard, so a tap shows the steps.
    @ViewBuilder private func step(_ done: Bool, _ after: String, _ guide: Guide) -> some View {
        if done {
            Label(after, systemImage: "checkmark.circle.fill")
        } else {
            Button { typing = false; showing = guide } label: {
                Label {
                    VStack(alignment: .leading) {
                        Text(guide.title)
                        Text("Tap to see how").font(.footnote).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "circle") }
            }
        }
    }

    private var languages: some View {
        Section {
            let on = Prefs.languages(off: languagesOff)
            ForEach(Lang.allCases, id: \.self) { lang in
                Toggle(lang.label, isOn: Binding { on.contains(lang) } set: { Prefs.languages = $0 ? on.union([lang]) : on.subtracting([lang]) })
                    .disabled(on == [lang])
            }
        } header: { Text("Languages") } footer: {
            Text("The language key left of the space bar goes through the languages that are on. One always stays on. Words learned in the others are kept.")
        }
    }

    private var typingSection: some View {
        Section("Typing") {
            Toggle("Autocorrect", isOn: autocorrect.projectedValue)
            Toggle("Suggest the next word", isOn: nextWords.projectedValue)
            Toggle("Suggest English words on the Swedish keyboard", isOn: mixEnglish.projectedValue)
            Toggle("Clipboard history (one hour, never saved to disk)", isOn: clipboard.projectedValue)
        }
    }

    private var look: some View {
        Section {
            Picker("Theme", selection: theme.projectedValue) { ForEach(Theme.allCases, id: \.rawValue) { Text($0.label) } }
            Toggle("Number row", isOn: numberRow.projectedValue)
            Toggle("Vibrate on key press", isOn: haptics.projectedValue)
            slider("Keyboard height", "%", height.projectedValue, 80...130, 5)
            slider("Hold a key for", " ms", longPress.projectedValue, 200...600, 20)
        } header: { Text("Look and feel") } footer: {
            Text("Vibration needs full access. The click of the keys follows the iPhone's Settings, under Sounds & Haptics. The bar with the globe and the microphone belongs to iOS and keeps the phone's own colour.")
        }
    }

    private func slider(_ label: String, _ unit: String, _ value: Binding<Int>, _ range: ClosedRange<Double>, _ step: Double) -> some View {
        VStack(alignment: .leading) {
            Text("\(label): \(value.wrappedValue)\(unit)")
            Slider(value: Binding { Double(value.wrappedValue) } set: { value.wrappedValue = Int($0) }, in: range, step: step) { Text(label) }
        }
    }

    private var words: some View {
        Section {
            NavigationLink("See or forget single words") { WordsView() }
            Button("Export learned words") { save("words") { try await WordStore.shared.export() } }
            Button("Import learned words") { importing = true }
            Button("Forget all learned words", role: .destructive) { asking = .words }
        } header: { Text("Learned words") } footer: {
            Text("""
            Learned words exist only on this phone. Export them to keep a copy; the file is plain text and lists words you have typed. \
            Importing adds to the words already here, also from MyKBoard for Android. All but the last need full access for the keyboard.
            """)
        }
    }

    private var tuning: some View {
        Section {
            Toggle("Record my glides", isOn: recordGlides.projectedValue)
            Button("Export recorded glides (\(glides))") { save("glides") { await WordStore.shared.glides() } }.disabled(glides == 0)
            Button("Delete recorded glides", role: .destructive) { asking = .glides }.disabled(glides == 0)
        } header: { Text("Glide tuning") } footer: {
            Text("""
            While this is on, your glides and the words you settle on are saved on this phone, except in password fields and fields \
            without autocorrect. Export them to tune the keyboard to your finger. The file shows what you wrote, so share it with care. \
            Needs full access.
            """)
        }
    }

    // MARK: - Files

    private func save(_ kind: String, _ text: @escaping () async throws -> String) {
        Task {
            do { saving = (TextFile(try await text()), "mykboard-\(kind)-\(Date.now.formatted(.iso8601.year().month().day())).txt") }
            catch { remark = "Couldn't read the learned words." }
        }
    }

    private func read(_ url: URL) async -> String {
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let n = try? await WordStore.shared.import(String(decoding: data, as: UTF8.self)) else {
            return "That isn't a MyKBoard words file."
        }
        return "Imported \(n) words."
    }
}
