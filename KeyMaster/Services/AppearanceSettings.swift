import AppKit
import Foundation

enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    static let preferenceKey = "appAppearance"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: L10n.string("System")
        case .light: L10n.string("Light")
        case .dark: L10n.string("Dark")
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    static func initialAppearance(defaults: UserDefaults = .standard) -> Self {
        guard let rawValue = defaults.string(forKey: preferenceKey),
              let appearance = Self(rawValue: rawValue)
        else {
            return .system
        }
        return appearance
    }
}

@MainActor
final class AppearanceSettings: ObservableObject {
    static let shared = AppearanceSettings()

    @Published var appearance: AppAppearance {
        didSet {
            guard oldValue != appearance else { return }
            UserDefaults.standard.set(appearance.rawValue, forKey: AppAppearance.preferenceKey)
            apply()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.appearance = AppAppearance.initialAppearance(defaults: defaults)
    }

    func apply() {
        guard let app = NSApp else { return }
        // Never override NSApp.appearance so the menu bar status item always matches
        // the system menu bar (e.g. white icon on a dark menu bar even in Light mode).
        app.appearance = nil
        for window in app.windows where Self.isThemeableWindow(window) {
            window.appearance = appearance.nsAppearance
        }
    }

    func apply(to window: NSWindow) {
        guard Self.isThemeableWindow(window) else { return }
        window.appearance = appearance.nsAppearance
    }

    private static func isThemeableWindow(_ window: NSWindow) -> Bool {
        let className = NSStringFromClass(type(of: window))
        return !className.contains("StatusBar")
    }
}
