import AppKit
import KadehCore
import SwiftUI

enum Appearance: String, CaseIterable {
    case system = "", light = "acik", dark = "koyu"

    static let key = "gorunum"

    var name: String {
        switch self {
        case .system: say("Mac ile aynı", "Match Mac")
        case .light: say("Açık", "Light")
        case .dark: say("Koyu", "Dark")
        }
    }

    /// Pencereler, menüler ve uyarılar birlikte değişsin diye SwiftUI yerine uygulamanın tamamına uygulanır.
    @MainActor static func apply() {
        let chosen = Appearance(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system
        NSApp.appearance = switch chosen {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

struct SettingsView: View {
    @AppStorage(Appearance.key) private var appearance = ""
    @AppStorage(Language.key) private var language = ""

    var body: some View {
        Form {
            Picker(say("Görünüm", "Appearance"), selection: $appearance) {
                ForEach(Appearance.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            Picker(say("Dil", "Language"), selection: $language) {
                Text(say("Mac ile aynı", "Match Mac")).tag("")
                Text("Türkçe").tag("tr")
                Text("English").tag("en")
            }
            .pickerStyle(.segmented)
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize()
        .onChange(of: appearance) { Appearance.apply() }
    }
}
