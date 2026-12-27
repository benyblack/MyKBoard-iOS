import SwiftUI

/// Who made what MyKBoard is built on, and the licences they chose.
struct LicencesView: View {
    private static let folder = Bundle.main.bundleURL.appendingPathComponent("Licenses")
    private static let credits = "CREDITS.txt"

    private static func read(_ file: String) -> String {
        (try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)) ?? ""
    }

    private var files: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) ?? []).filter { $0 != Self.credits }.sorted()
    }

    private var linked: AttributedString {
        let text = Self.read(Self.credits)
        var out = AttributedString(text)
        let links = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for match in links?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? [] {
            if let range = Range(match.range, in: text), let part = Range(range, in: out) { out[part].link = match.url }
        }
        return out
    }

    var body: some View {
        List {
            Section { Text(linked).font(.callout) }
            Section("Full texts") {
                ForEach(files, id: \.self) { file in
                    let name = file.replacingOccurrences(of: ".txt", with: "").replacingOccurrences(of: "-", with: " ")
                    NavigationLink(name) {
                        ScrollView { Text(Self.read(file)).font(.footnote).textSelection(.enabled).padding() }
                            .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
                    }
                }
            }
        }
        .navigationTitle("Licences and credits")
        .navigationBarTitleDisplayMode(.inline)
    }
}
