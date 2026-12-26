import Foundation

/// Arayüz dili. Seçilmediyse Mac'in dili Türkçeyse Türkçe, değilse İngilizce.
public enum Language: String, CaseIterable, Sendable {
    case system = "", turkish = "tr", english = "en"

    public static let key = "dil"

    public static var isEnglish: Bool {
        switch Language(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system {
        case .turkish: false
        case .english: true
        case .system: Locale.preferredLanguages.first?.hasPrefix("tr") != true
        }
    }
}

/// Aynı cümlenin iki dili yan yana dursun: biri değişince öbürü unutulmaz.
public func say(_ turkish: String, _ english: String) -> String { Language.isEnglish ? english : turkish }
