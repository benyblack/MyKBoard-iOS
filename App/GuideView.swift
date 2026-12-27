import SwiftUI

enum Guide: Identifiable {
    case turnOn, fullAccess
    var id: Self { self }

    var title: String { self == .turnOn ? "Turn the keyboard on" : "Allow full access, if you like" }

    var steps: [String] {
        switch self {
        case .turnOn: [
            "Open the **Settings** app from the home screen.",
            "Tap **General**, then **Keyboard**, then **Keyboards** at the top.",
            "Tap **Add New Keyboard…** and choose **MyKBoard** under the third-party keyboards.",
            "Come back here, tap the text field, hold the globe key and pick **MyKBoard**.",
        ]
        case .fullAccess: [
            "Open the **Settings** app from the home screen.",
            "Tap **General**, then **Keyboard**, then **Keyboards** at the top.",
            "Tap **MyKBoard** in that list and turn on **Allow Full Access**.",
            "Type something with MyKBoard, so that this app notices.",
        ]
        }
    }

    var note: String {
        switch self {
        case .turnOn: "MyKBoard isn't in the list? Close Settings completely by swiping it away in the app switcher, then open it again."
        case .fullAccess: "iOS warns that a keyboard with full access could send what you type to its maker. MyKBoard never uses the internet."
        }
    }
}

struct GuideView: View {
    let guide: Guide
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(guide.steps.enumerated()), id: \.offset) { number, text in
                        Label { Text(LocalizedStringKey(text)) } icon: { Image(systemName: "\(number + 1).circle.fill") }
                    }
                } footer: { Text(guide.note) }
            }
            .navigationTitle(guide.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
