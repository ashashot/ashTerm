import Foundation

enum InterfaceLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case russian = "ru"

    static let preferenceKey = "interfaceLanguage"

    static var current: Self {
        UserDefaults.standard.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .english
    }

    var id: String { rawValue }

    var name: String {
        switch self {
        case .english: "English"
        case .russian: "Русский"
        }
    }

    var locale: Locale {
        Locale(identifier: self == .russian ? "ru_RU" : "en_US")
    }

    func text(_ resource: LocalizedStringResource) -> String {
        var resource = resource
        resource.locale = locale
        return String(localized: resource)
    }
}
