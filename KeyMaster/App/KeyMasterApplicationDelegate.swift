import AppKit
import Combine
import SwiftUI

@MainActor
final class KeyMasterApplicationDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private lazy var appState = AppState()
    private lazy var transferCoordinator = ConfigurationTransferCoordinator(appState: appState)
    private lazy var panelController = MainPanelController(
        appState: appState,
        openSettings: { [weak self] in
            self?.showSettings()
        }
    )
    private var statusItem: NSStatusItem?
    private var statusItemCancellables = Set<AnyCancellable>()
    private var lastStatusPresentation: StatusBarPresentation?
    private lazy var menuBarIconImage: NSImage = Self.makeMenuBarIconImage()

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppearanceSettings.shared.apply()
        configureStatusItem()
        observeStatusItemState()
        UpdateController.shared.scheduleAutomaticChecks()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        appState.refreshPermissions()
    }

    func applicationWillTerminate(_ notification: Notification) {
        panelController.close()
    }

    func applicationDidResignActive(_ notification: Notification) {
        panelController.close()
    }

    private func configureStatusItem() {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = statusItem
        panelController.setAnchorButton(statusItem.button)
        updateStatusItemState()

        statusItem.button?.target = self
        statusItem.button?.action = #selector(handleStatusItemClick)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func updateStatusItemState() {
        guard let button = statusItem?.button else {
            return
        }

        let presentation = currentStatusPresentation()
        guard presentation != lastStatusPresentation else {
            return
        }
        lastStatusPresentation = presentation

        button.image = menuBarIconImage
        button.imagePosition = .imageOnly
        button.title = ""
        button.toolTip = presentation.accessibilityDescription
    }

    private func currentStatusPresentation() -> StatusBarPresentation {
        StatusBarPresentation(
            accessibilityDescription: "KeyMaster"
        )
    }

    private static func makeMenuBarIconImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else {
                return false
            }

            context.beginTransparencyLayer(auxiliaryInfo: nil)

            // Sculpted rounded keycap silhouette
            let keycapRect = CGRect(x: 2.4, y: 2.1, width: 13.2, height: 12.6)
            let keycapPath = CGPath(
                roundedRect: keycapRect,
                cornerWidth: 3.1,
                cornerHeight: 3.1,
                transform: nil
            )
            context.setFillColor(NSColor.black.cgColor)
            context.addPath(keycapPath)
            context.fillPath()

            // Subtle keycap base line underneath for physical depth
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            context.setLineWidth(1.25)
            context.setLineCap(.round)
            context.move(to: CGPoint(x: 3.6, y: 15.8))
            context.addLine(to: CGPoint(x: 14.4, y: 15.8))
            context.strokePath()

            // Punch out the exact same crisp architectural uppercase "K" used in AppIcon
            context.setBlendMode(.clear)
            context.setFillColor(NSColor.black.cgColor)
            let kPath = CGMutablePath()
            func pt(_ nx: CGFloat, _ ny: CGFloat) -> CGPoint {
                CGPoint(
                    x: keycapRect.minX + nx * keycapRect.width,
                    y: keycapRect.minY + (1 - ny) * keycapRect.height
                )
            }
            kPath.move(to: pt(0.305, 0.78))
            kPath.addLine(to: pt(0.420, 0.78))
            kPath.addLine(to: pt(0.420, 0.535))
            kPath.addLine(to: pt(0.620, 0.78))
            kPath.addLine(to: pt(0.750, 0.78))
            kPath.addLine(to: pt(0.525, 0.520))
            kPath.addLine(to: pt(0.765, 0.22))
            kPath.addLine(to: pt(0.625, 0.22))
            kPath.addLine(to: pt(0.455, 0.450))
            kPath.addLine(to: pt(0.420, 0.410))
            kPath.addLine(to: pt(0.420, 0.22))
            kPath.addLine(to: pt(0.305, 0.22))
            kPath.closeSubpath()
            context.addPath(kPath)
            context.fillPath()

            context.endTransparencyLayer()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "KeyMaster"
        return image
    }

    private func observeStatusItemState() {
        // Combine @Published fires on willSet; hop to the next main runloop turn so
        // `currentStatusPresentation()` reads the committed state.
        appState.$isEngineRunning
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateStatusItemState()
            }
            .store(in: &statusItemCancellables)
    }

    @objc
    private func handleStatusItemClick() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showConfigurationMenu()
            return
        }

        panelController.toggle()
    }

    private func showConfigurationMenu() {
        guard let statusItem, let button = statusItem.button else {
            return
        }

        panelController.close()

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self

        if let bannerItem = makeTopLevelUpdateMenuItem() {
            menu.addItem(bannerItem)
            menu.addItem(.separator())
        }

        if let permissionsItem = makePermissionsMenuItem() {
            menu.addItem(permissionsItem)
            menu.addItem(.separator())
        }

        let keyboardItem = NSMenuItem(
            title: L10n.string("Open Keyboard Panel"),
            action: #selector(openKeyboardPanel),
            keyEquivalent: ""
        )
        keyboardItem.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: keyboardItem.title)
        keyboardItem.target = self
        menu.addItem(keyboardItem)

        let screenshotTool = ScreenshotAreaTool()
        let screenshotItem = NSMenuItem(
            title: screenshotTool.title,
            action: #selector(runScreenshot),
            keyEquivalent: ""
        )
        screenshotItem.image = NSImage(systemSymbolName: screenshotTool.systemImage, accessibilityDescription: screenshotTool.title)
        screenshotItem.target = self
        menu.addItem(screenshotItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: L10n.string("Settings..."),
            action: #selector(openSettingsFromMenu),
            keyEquivalent: ","
        )
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: settingsItem.title)
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(makeUpdateMenuItem())
        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: L10n.string("Quit KeyMaster"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = NSApp
        menu.addItem(quitItem)

        // Attach temporarily to NSStatusItem so AppKit positions the menu natively
        // flush below the menu bar (no stray scroll arrow at the top).
        statusItem.menu = menu
        button.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem?.menu = nil
    }

    private func makePermissionsMenuItem() -> NSMenuItem? {
        guard !appState.permissionStatus.canRunShortcutEngine else {
            return nil
        }

        let item = NSMenuItem(
            title: L10n.string("Permissions Required..."),
            action: #selector(openSettingsFromMenu),
            keyEquivalent: ""
        )
        item.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: item.title)
        item.target = self
        return item
    }

    private func makeTopLevelUpdateMenuItem() -> NSMenuItem? {
        switch UpdateController.shared.state {
        case .available(let release):
            let item = NSMenuItem(
                title: L10n.string("Update Available: \(release.tag)"),
                action: #selector(handleUpdateMenuItem),
                keyEquivalent: ""
            )
            item.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: item.title)
            item.target = self
            return item
        case .ready(let prepared):
            let item = NSMenuItem(
                title: L10n.string("Restart to Install \(prepared.tag)"),
                action: #selector(handleUpdateMenuItem),
                keyEquivalent: ""
            )
            item.image = NSImage(systemSymbolName: "arrow.clockwise.circle.fill", accessibilityDescription: item.title)
            item.target = self
            return item
        case .idle, .checking, .downloading:
            return nil
        }
    }

    private func makeUpdateMenuItem() -> NSMenuItem {
        let title: String
        let symbol: String
        let enabled: Bool

        switch UpdateController.shared.state {
        case .idle:
            title = L10n.string("Check for Updates...")
            symbol = "arrow.triangle.2.circlepath"
            enabled = true
        case .checking:
            title = L10n.string("Checking for Updates...")
            symbol = "arrow.triangle.2.circlepath"
            enabled = false
        case .available(let release):
            title = L10n.string("Download Update (\(release.tag))...")
            symbol = "arrow.down.circle"
            enabled = true
        case .downloading(let release):
            title = L10n.string("Downloading \(release.tag)...")
            symbol = "arrow.down.circle"
            enabled = false
        case .ready(let prepared):
            title = L10n.string("Restart to Install \(prepared.tag)")
            symbol = "arrow.clockwise.circle"
            enabled = true
        }

        let item = NSMenuItem(
            title: title,
            action: enabled ? #selector(handleUpdateMenuItem) : nil,
            keyEquivalent: ""
        )
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        item.target = self
        item.isEnabled = enabled
        return item
    }

    @objc
    private func openKeyboardPanel() {
        panelController.show()
    }

    @objc
    private func runScreenshot() {
        Task {
            try? await ToolRegistry.shared.run(ScreenshotAreaTool().defaultInvocation)
        }
    }

    @objc
    private func openSettingsFromMenu() {
        showSettings()
    }

    @objc
    private func handleUpdateMenuItem() {
        UpdateController.shared.performMenuAction()
    }

    private func showSettings() {
        panelController.close()
        SettingsWindowController.shared.show(
            appState: appState,
            transferCoordinator: transferCoordinator
        )
    }
}

private struct StatusBarPresentation: Equatable {
    let accessibilityDescription: String
}
