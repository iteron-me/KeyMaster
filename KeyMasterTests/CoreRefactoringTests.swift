import Combine
import CoreGraphics
import Foundation
import XCTest
@testable import KeyMaster

@MainActor
final class CoreRefactoringTests: XCTestCase {
    func testAppStateSurvivesDuplicateShortcutsOnLoadAndUpdatesByShortcutKey() {
        let firstTrigger = KeyTrigger(modifiers: [.control], keyCode: 0, keyDisplayName: "a")
        let duplicateTrigger = KeyTrigger(modifiers: [.control], keyCode: 0, keyDisplayName: "A")
        let store = InMemoryKeyRuleStore(rules: [
            KeyRule(name: "old", trigger: firstTrigger, action: .lockScreen),
            KeyRule(name: "new", trigger: duplicateTrigger, action: .openURL(name: "Docs", url: "https://example.com"))
        ])
        let engine = MockKeyboardEngine()
        let monitor = MockModifierMonitor()

        let appState = AppState(
            ruleStore: store,
            permissionService: MockPermissionService(status: PermissionStatus(isAccessibilityTrusted: true, canListenToEvents: true)),
            keyboardEngine: engine,
            modifierLayerMonitor: monitor,
            appDiscovery: { [] },
            loadsInstalledAppsOnInit: false
        )

        XCTAssertEqual(appState.rule(for: duplicateTrigger)?.action, .openURL(name: "Docs", url: "https://example.com"))
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertFalse(monitor.isRunning, "Modifier monitor must stay stopped while panel is closed")

        // Saving over the same (modifiers, keyCode) hot-swaps rules without restarting the event tap.
        appState.saveRule(trigger: KeyTrigger(modifiers: [.control], keyCode: 0, keyDisplayName: "A"), action: .lockScreen)
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertEqual(engine.updateCount, 1)
        XCTAssertEqual(appState.rule(for: firstTrigger)?.action, .lockScreen)
    }

    func testModifierSnapshotDeduplicatesObjectWillChangeNotifications() {
        let store = InMemoryKeyRuleStore(rules: [])
        let monitor = MockModifierMonitor()
        let appState = AppState(
            ruleStore: store,
            permissionService: MockPermissionService(status: PermissionStatus()),
            keyboardEngine: MockKeyboardEngine(),
            modifierLayerMonitor: monitor,
            appDiscovery: { [] },
            loadsInstalledAppsOnInit: false
        )

        var changeCount = 0
        let cancellable = appState.objectWillChange.sink { _ in
            changeCount += 1
        }
        defer { cancellable.cancel() }

        let emptySnapshot = ModifierSnapshot(modifiers: [], keyCodes: [])
        appState.setActiveModifierSnapshot(emptySnapshot)
        appState.setActiveModifierSnapshot(emptySnapshot)
        XCTAssertEqual(changeCount, 0)

        let controlSnapshot = ModifierSnapshot(modifiers: [.control], keyCodes: [59])
        appState.setActiveModifierSnapshot(controlSnapshot)
        let afterFirstChange = changeCount
        XCTAssertGreaterThan(afterFirstChange, 0)

        appState.setActiveModifierSnapshot(controlSnapshot)
        XCTAssertEqual(changeCount, afterFirstChange, "Identical modifier snapshots must not invalidate views")

        appState.setPanelVisible(true)
        XCTAssertTrue(monitor.isRunning)
        appState.setPanelVisible(false)
        XCTAssertFalse(monitor.isRunning)
    }

    func testPackedShortcutKeyUniqueness() {
        let k1 = ShortcutKey(modifiers: [.control], keyCode: 0)
        let k2 = ShortcutKey(modifiers: [.control, .shift], keyCode: 0)
        let k3 = ShortcutKey(modifiers: [.control], keyCode: 1)
        let k4 = ShortcutKey(modifiers: [.control], keyCode: 0)

        XCTAssertEqual(k1, k4)
        XCTAssertNotEqual(k1, k2)
        XCTAssertNotEqual(k1, k3)
    }

    func testToolRegistryExposesFocusedCoreToolsAndWindowManagement() {
        let registry = ToolRegistry()

        XCTAssertEqual(
            Set(registry.tools.map(\.id)),
            Set([
                ScreenshotAreaTool().id,
                ScreenNavigationTool().id,
                ApplicationCommandPaletteTool().id
            ])
        )
        XCTAssertNotNil(registry.tool(for: WindowManagementOperation.toolID))

        let leftHalf = WindowManagementOperation.leftHalf.invocation
        XCTAssertEqual(leftHalf.localizedDisplayName, WindowManagementOperation.leftHalf.title)
    }

    func testAppAppearanceDefaultsPersistsAndMapsNSAppearance() throws {
        let suiteName = "app.keymaster.tests.appearance.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(AppAppearance.initialAppearance(defaults: defaults), .system)
        XCTAssertNil(AppAppearance.system.nsAppearance)

        defaults.set(AppAppearance.light.rawValue, forKey: AppAppearance.preferenceKey)
        XCTAssertEqual(AppAppearance.initialAppearance(defaults: defaults), .light)
        XCTAssertEqual(AppAppearance.light.nsAppearance?.name, .aqua)

        defaults.set(AppAppearance.dark.rawValue, forKey: AppAppearance.preferenceKey)
        XCTAssertEqual(AppAppearance.initialAppearance(defaults: defaults), .dark)
        XCTAssertEqual(AppAppearance.dark.nsAppearance?.name, .darkAqua)

        defaults.set("invalid", forKey: AppAppearance.preferenceKey)
        XCTAssertEqual(AppAppearance.initialAppearance(defaults: defaults), .system)
    }

    func testKeyStrokeDisplayTitleUsesArrowSymbols() {
        let cmdLeft = KeyStroke(modifiers: [.command], keyCode: 123, keyDisplayName: "left")
        let shiftCmdRight = KeyStroke(modifiers: [.shift, .command], keyCode: 124, keyDisplayName: "right")
        XCTAssertEqual(cmdLeft.displayTitle, "⌘ ←")
        XCTAssertEqual(shiftCmdRight.displayTitle, "⇧ ⌘ →")
    }

    func testScreenshotPixelSamplerReadsExactPixels() throws {
        var pixels: [UInt8] = [
            255, 0, 0, 255,    // (0, 0) red
            0, 255, 0, 255,    // (1, 0) green
            0, 0, 255, 255,    // (0, 1) blue
            16, 32, 48, 255    // (1, 1) custom
        ]
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(
            CGContext(
                data: &pixels,
                width: 2,
                height: 2,
                bitsPerComponent: 8,
                bytesPerRow: 8,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        let image = try XCTUnwrap(context.makeImage())
        let sampler = ScreenshotPixelSampler(image: image)

        XCTAssertEqual(sampler.pixelColor(at: CGPoint(x: 0, y: 0))?.hexString, "#FF0000")
        XCTAssertEqual(sampler.pixelColor(at: CGPoint(x: 1, y: 0))?.hexString, "#00FF00")
        XCTAssertEqual(sampler.pixelColor(at: CGPoint(x: 0, y: 1))?.hexString, "#0000FF")
        XCTAssertEqual(sampler.pixelColor(at: CGPoint(x: 1, y: 1))?.hexString, "#102030")
        // Out-of-bounds clamps safely rather than crashing.
        XCTAssertEqual(sampler.pixelColor(at: CGPoint(x: 99, y: 99))?.hexString, "#102030")
    }

    func testFloatingPanelDisablesHidesOnDeactivateForMenuBarPresentation() {
        let panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
            styleMask: .borderless,
            allowsMainWindow: true
        )

        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertTrue(panel.canBecomeMain)
    }

    func testFullscreenOverlayWindowInitializesWithoutConvenienceInitTrap() throws {
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let window = FullscreenOverlayWindowFactory.OverlayWindow(
            screen: screen,
            allowsKeyFocus: true
        )
        defer { window.close() }

        XCTAssertTrue(window.canBecomeKey)
        XCTAssertEqual(window.frame, screen.frame)
        XCTAssertEqual(window.level, .screenSaver)
    }

    func testOverlappingShortcutCaptureTokensKeepEnginePausedUntilAllEnd() {
        let store = InMemoryKeyRuleStore(rules: [
            KeyRule(
                name: "⌃ A",
                trigger: KeyTrigger(modifiers: [.control], keyCode: 0, keyDisplayName: "A"),
                action: .lockScreen
            )
        ])
        let engine = MockKeyboardEngine()
        let appState = AppState(
            ruleStore: store,
            permissionService: MockPermissionService(status: PermissionStatus(isAccessibilityTrusted: true, canListenToEvents: true)),
            keyboardEngine: engine,
            modifierLayerMonitor: MockModifierMonitor(),
            appDiscovery: { [] },
            loadsInstalledAppsOnInit: false
        )

        XCTAssertTrue(engine.isRunning)

        let firstToken = appState.beginShortcutCapture()
        let secondToken = appState.beginShortcutCapture()
        XCTAssertFalse(engine.isRunning)

        appState.endShortcutCapture(firstToken)
        XCTAssertFalse(engine.isRunning, "Engine must remain paused while another capture session is active")

        appState.endShortcutCapture(secondToken)
        XCTAssertTrue(engine.isRunning, "Engine must resume once all capture tokens are released")
    }

    func testSaveRuleUpdatesInSinglePublishAndSkipsRedundantEngineSyncOnPermissionRefresh() {
        let trigger = KeyTrigger(modifiers: [.control], keyCode: 0, keyDisplayName: "A")
        let store = InMemoryKeyRuleStore(rules: [
            KeyRule(name: "⌃ A", trigger: trigger, action: .lockScreen)
        ])
        let engine = MockKeyboardEngine()
        let appState = AppState(
            ruleStore: store,
            permissionService: MockPermissionService(status: PermissionStatus(isAccessibilityTrusted: true, canListenToEvents: true)),
            keyboardEngine: engine,
            modifierLayerMonitor: MockModifierMonitor(),
            appDiscovery: { [] },
            loadsInstalledAppsOnInit: false
        )

        var ruleChanges = 0
        let cancellable = appState.$rules.dropFirst().sink { _ in
            ruleChanges += 1
        }
        defer { cancellable.cancel() }

        appState.saveRule(trigger: trigger, action: .openApp(bundleIdentifier: "com.apple.Safari", displayName: "Safari"))
        XCTAssertEqual(ruleChanges, 1, "Updating an existing rule should publish rules once, not per mutated field")
        XCTAssertEqual(engine.updateCount, 1)

        // Calling refreshPermissions with unchanged status/rules must not recompile rules in the engine.
        appState.refreshPermissions()
        XCTAssertEqual(engine.updateCount, 1)
    }

    func testKeyCatalogLookupByKeyCodeMatchesDefaultKeys() {
        let keyA = KeyCatalog.key(forKeyCode: 0)
        XCTAssertEqual(keyA?.id, "a")
        XCTAssertEqual(keyA?.label, "A")
        XCTAssertNil(KeyCatalog.key(forKeyCode: 999))
    }

    func testScreenshotPixelSamplerHandles16BitImageViaSafeFallback() throws {
        // 16-bit per component RGBA (8 bytes/pixel) — must not index raw bytes as 8-bit.
        var pixels: [UInt16] = [65535, 0, 32768, 65535]
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmapInfo = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let context = try XCTUnwrap(
            CGContext(
                data: &pixels,
                width: 1,
                height: 1,
                bitsPerComponent: 16,
                bytesPerRow: 8,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        )
        let image = try XCTUnwrap(context.makeImage())
        let sampler = ScreenshotPixelSampler(image: image)
        let color = try XCTUnwrap(sampler.pixelColor(at: .zero))

        XCTAssertEqual(color.red, 255)
        XCTAssertEqual(color.green, 0)
        XCTAssertGreaterThan(color.blue, 120)
        XCTAssertLessThan(color.blue, 140)
    }
}

private final class InMemoryKeyRuleStore: KeyRuleStore {
    var rules: [KeyRule]
    var history: KeyActionHistory

    init(rules: [KeyRule], history: KeyActionHistory = KeyActionHistory()) {
        self.rules = rules
        self.history = history
    }

    func loadRules() throws -> [KeyRule] { rules }
    func saveRules(_ rules: [KeyRule]) throws { self.rules = rules }
    func loadActionHistory() throws -> KeyActionHistory { history }
    func saveActionHistory(_ history: KeyActionHistory) throws { self.history = history }
}

private struct MockPermissionService: PermissionChecking {
    let status: PermissionStatus
    func currentStatus() -> PermissionStatus { status }
    func requestAccessibilityPermission() {}
    func requestListenEventPermission() {}
}

private final class MockKeyboardEngine: KeyboardEngineControlling, @unchecked Sendable {
    var isRunning = false
    var startCount = 0
    var updateCount = 0
    var stopCount = 0

    func start(rules: [KeyRule]) {
        isRunning = true
        startCount += 1
    }

    func updateRules(_ rules: [KeyRule]) {
        updateCount += 1
    }

    func stop() {
        isRunning = false
        stopCount += 1
    }
}

@MainActor
private final class MockModifierMonitor: ModifierMonitoring {
    var isRunning = false

    func start(onChange: @escaping @MainActor (ModifierSnapshot) -> Void) {
        isRunning = true
    }

    func stop() {
        isRunning = false
    }
}
