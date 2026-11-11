import Observation
import Synchronization
import XCTest
@testable import KeyMaster

final class LocalizationTests: XCTestCase {
    func testInitialLanguageUsesSavedChoiceThenSystemPreference() throws {
        let suiteName = "KeyMaster.LocalizationTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(AppLanguage.initialLanguage(defaults: defaults, preferredLanguages: ["zh-CN"]), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.initialLanguage(defaults: defaults, preferredLanguages: ["en-US"]), .english)
        XCTAssertEqual(AppLanguage.initialLanguage(defaults: defaults, preferredLanguages: ["fr-FR"]), .english)
        defaults.set("en", forKey: AppLanguage.preferenceKey)
        XCTAssertEqual(AppLanguage.initialLanguage(defaults: defaults, preferredLanguages: ["zh-CN"]), .english)
        defaults.set("unsupported", forKey: AppLanguage.preferenceKey)
        XCTAssertEqual(AppLanguage.initialLanguage(defaults: defaults, preferredLanguages: ["zh-CN"]), .simplifiedChinese)
    }

    func testSwitchingLanguageUpdatesResourcesAndSavedToolTitles() throws {
        let settings = LanguageSettings.shared
        let original = settings.language
        let preference = UserDefaults.standard.object(forKey: AppLanguage.preferenceKey)
        defer {
            settings.language = original
            UserDefaults.standard.set(preference, forKey: AppLanguage.preferenceKey)
        }
        let invocation = ToolInvocation(toolID: PomodoroTool().id, displayName: "Pomodoro Timer")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let stored = try encoder.encode(invocation)
        let changed = Mutex(false)

        settings.language = .english
        XCTAssertEqual(L10n.string("Settings"), "Settings")
        withObservationTracking {
            XCTAssertEqual(invocation.localizedDisplayName, "Pomodoro")
        } onChange: {
            changed.withLock { $0 = true }
        }

        settings.language = .simplifiedChinese
        XCTAssertTrue(changed.withLock { $0 })
        XCTAssertEqual(L10n.string("Settings"), "设置")
        XCTAssertEqual(invocation.localizedDisplayName, "番茄钟")
        XCTAssertEqual(try encoder.encode(invocation), stored)
        XCTAssertEqual(UserDefaults.standard.string(forKey: AppLanguage.preferenceKey), "zh-Hans")
        let count = 12
        let title = "辅助功能"
        XCTAssertEqual(L10n.string("\(count) Todos"), "12 项待办")
        XCTAssertEqual(L10n.string("Grant \(title) permission"), "授予辅助功能权限")
        XCTAssertEqual(
            CalendarTodoLayout.monthTitle(CalendarTodoDay(year: 2026, month: 11, day: 11)),
            "十一月"
        )

        settings.language = .english
        XCTAssertEqual(invocation.localizedDisplayName, "Pomodoro")
        XCTAssertEqual(CalendarTodoLayout.monthTitle(CalendarTodoDay(year: 2026, month: 11, day: 11)), "November")
    }

    func testBothLanguagesShipTheSameKeysAndFormatArguments() throws {
        func strings(_ language: AppLanguage) throws -> [String: String] {
            let url = try XCTUnwrap(L10n.bundle(for: language).url(forResource: "Localizable", withExtension: "strings"))
            let object = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
            return try XCTUnwrap(object as? [String: String])
        }
        let english = try strings(.english)
        let chinese = try strings(.simplifiedChinese)
        XCTAssertEqual(Set(english.keys), Set(chinese.keys))
        let placeholders = try NSRegularExpression(pattern: "%[@a-z]+")
        func arguments(_ value: String) -> [String] {
            placeholders.matches(in: value, range: NSRange(value.startIndex..., in: value)).map {
                String(value[Range($0.range, in: value)!])
            }
        }
        for (key, value) in chinese {
            XCTAssertFalse(value.isEmpty, key)
            XCTAssertEqual(arguments(key), arguments(value), key)
        }
    }
}
