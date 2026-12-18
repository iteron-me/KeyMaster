import Foundation
import Observation
import SwiftUI
import Synchronization

enum AppLanguage: String, CaseIterable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    static let preferenceKey = "appLanguage"

    var title: String {
        switch self {
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        }
    }

    var locale: Locale { Locale(identifier: rawValue) }

    static func initialLanguage(
        defaults: UserDefaults = .standard,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> Self {
        if let value = defaults.string(forKey: preferenceKey), let language = Self(rawValue: value) {
            return language
        }
        return Bundle.preferredLocalizations(
            from: allCases.map(\.rawValue),
            forPreferences: preferredLanguages
        ).first == simplifiedChinese.rawValue ? .simplifiedChinese : .english
    }
}

// Observation tracks reads from both SwiftUI views and their display models.
// The lock also lets error descriptions safely localize outside the main actor.
final class LanguageSettings: Observable, Sendable {
    static let shared = LanguageSettings()
    static let didChangeNotification = Notification.Name("app.keymaster.languageDidChange")
    private let registrar = ObservationRegistrar()
    private let selection = Mutex(AppLanguage.initialLanguage())

    var language: AppLanguage {
        get {
            registrar.access(self, keyPath: \.language)
            return selection.withLock { $0 }
        }
        set {
            let changed = selection.withLock { current -> Bool in
                guard current != newValue else { return false }
                return true
            }
            guard changed else { return }

            registrar.withMutation(of: self, keyPath: \.language) {
                selection.withLock { $0 = newValue }
                UserDefaults.standard.set(newValue.rawValue, forKey: AppLanguage.preferenceKey)
            }
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }
}

enum L10n {
    private static let cachedBundles: [AppLanguage: Bundle] = {
        var map: [AppLanguage: Bundle] = [:]
        for language in AppLanguage.allCases {
            if let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj"),
               let bundle = Bundle(path: path) {
                map[language] = bundle
            } else {
                map[language] = .main
            }
        }
        return map
    }()

    static func bundle(for language: AppLanguage) -> Bundle {
        cachedBundles[language] ?? .main
    }

    static func string(_ value: String.LocalizationValue) -> String {
        let language = LanguageSettings.shared.language
        return String(localized: value, bundle: bundle(for: language), locale: language.locale)
    }
}

extension View {
    func appLanguage() -> some View {
        modifier(AppLanguageModifier())
    }
}

private struct AppLanguageModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.environment(\.locale, LanguageSettings.shared.language.locale)
    }
}
