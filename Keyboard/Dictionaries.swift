import Foundation
import MyKBoardCore

/// Loads engines and keeps learned words on disk. Lives as long as the process, which serves many text fields.
///
/// With full access learned words are in the shared folder, where the app can show and export them.
/// Without it the keyboard keeps them in its own folder, and moves them once it gets access.
final class Dictionaries {
    static let shared = Dictionaries()

    private let queue = DispatchQueue(label: "dictionaries", qos: .userInitiated)
    private let bundled = Bundle.main.bundleURL.appendingPathComponent("Dictionaries")
    private let own = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]

    // Main thread only.
    private var engines = [Lang: Engine]()
    private var loading = Set<Lang>()
    var fullAccess = false
    private var saving = false

    // Queue only: the shared file and the engine as they were when last read or written.
    private var stamps = [Lang: Date]()
    private var versions = [Lang: Int]()

    func engine(_ lang: Lang) -> Engine? { engines[lang] }

    /// Loads `lang` if needed and picks up what the app has changed. `done` runs on the main thread if anything is new.
    func load(_ lang: Lang, _ done: @escaping () -> Void) {
        if let engine = engines[lang] {
            queue.async {
                guard self.changedByApp(lang) else { return }
                engine.user.clear()
                self.read(engine)
                DispatchQueue.main.async(execute: done)
            }
            return
        }
        guard loading.insert(lang).inserted else { return }
        queue.async {
            let engine = try? Engine(lang, folder: self.bundled)
            if let engine { self.read(engine) }
            DispatchQueue.main.async {
                self.loading.remove(lang)
                self.engines[lang] = engine
                done()
            }
        }
    }

    /// Frees the languages not in use when memory is short.
    func keepOnly(_ lang: Lang) {
        save()
        engines = engines.filter { $0.key == lang }
    }

    func save() {
        let engines = Array(engines.values), fullAccess = fullAccess
        queue.async { for engine in engines { self.write(engine, fullAccess) } }
    }

    /// Saves in a moment. iOS may end a keyboard without notice, so waiting until it closes would lose words.
    func saveSoon() {
        if saving { return }
        saving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            self.saving = false
            self.save()
        }
    }

    func forget(_ word: String, _ lang: Lang) {
        engines[lang]?.forget(word)
        save()
    }

    /// Adds a glide to the recording the user has turned on, which needs full access.
    func record(_ glide: GlideLog.Entry) {
        guard fullAccess, let file = Shared.glides else { return }
        queue.async {
            let line = Data((GlideLog.encode(glide) + "\n").utf8)
            guard let handle = try? FileHandle(forWritingTo: file) else { return _ = try? line.write(to: file) }
            defer { try? handle.close() }
            if let size = try? handle.seekToEnd(), size < 5_000_000 { try? handle.write(contentsOf: line) }
        }
    }

    // MARK: - On the queue

    private func stamp(_ lang: Lang) -> Date? {
        Shared.folder.flatMap { try? FileManager.default.attributesOfItem(atPath: Shared.words(lang, in: $0).path)[.modificationDate] as? Date }
    }

    private func changedByApp(_ lang: Lang) -> Bool { stamp(lang) != stamps[lang] || forgetIfAsked() }

    /// "Forget all" in the app also means the words in the keyboard's own folder.
    private func forgetIfAsked() -> Bool {
        let asked = Shared.defaults.double(forKey: Prefs.forgottenAt)
        if asked <= State.forgottenAt { return false }
        State.forgottenAt = asked
        for lang in Lang.allCases { try? FileManager.default.removeItem(at: Shared.words(lang, in: own)) }
        return true
    }

    private func read(_ engine: Engine) {
        _ = forgetIfAsked()
        stamps[engine.lang] = stamp(engine.lang)
        for folder in [Shared.folder, own].compactMap({ $0 }) {
            if let text = try? String(contentsOf: Shared.words(engine.lang, in: folder), encoding: .utf8) {
                engine.user.load(text, engine.isOffered)
            }
        }
        versions[engine.lang] = engine.user.version
    }

    private func write(_ engine: Engine, _ fullAccess: Bool) {
        let lang = engine.lang
        if changedByApp(lang) { // it wins over the few words since
            engine.user.clear()
            return read(engine)
        }
        let version = engine.user.version
        let mine = Shared.words(lang, in: own)
        let moves = fullAccess && FileManager.default.fileExists(atPath: mine.path)
        if version == versions[lang] && !moves { return }
        let text = Data(engine.user.dump().utf8)
        do {
            if fullAccess, let folder = Shared.folder {
                try text.write(to: Shared.words(lang, in: folder), options: .atomic)
                stamps[lang] = stamp(lang)
                try? FileManager.default.removeItem(at: mine)
            } else {
                try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
                try text.write(to: mine, options: .atomic)
            }
            versions[lang] = version
        } catch {
            NSLog("MyKBoard: learned words weren't saved: \(error.localizedDescription)")
        }
    }
}
