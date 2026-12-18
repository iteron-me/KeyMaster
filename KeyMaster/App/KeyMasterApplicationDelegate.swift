import AppKit
import Combine
import ServiceManagement
import SwiftUI

@MainActor
final class KeyMasterApplicationDelegate: NSObject, NSApplicationDelegate {
    private lazy var appState = AppState()
    private lazy var panelController = MainPanelController(appState: appState)
    private lazy var transferCoordinator = ConfigurationTransferCoordinator(appState: appState)
    private var statusItem: NSStatusItem?
    private var statusItemCancellables = Set<AnyCancellable>()
    private var lastStatusPresentation: StatusBarPresentation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureStatusItem()
        observeStatusItemState()
        appState.refreshPermissions()
        appState.reloadInstalledApps()
        UpdateController.shared.scheduleAutomaticChecks()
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

        let image = NSImage(
            systemSymbolName: presentation.symbolName,
            accessibilityDescription: presentation.accessibilityDescription
        )
        image?.isTemplate = true
        button.image = image
        button.imagePosition = presentation.title.isEmpty ? .imageOnly : .imageLeading
        button.title = presentation.title
        button.font = presentation.title.isEmpty
            ? .systemFont(ofSize: NSFont.systemFontSize)
            : .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        button.toolTip = presentation.accessibilityDescription
    }

    private func currentStatusPresentation() -> StatusBarPresentation {
        if let statusTitle = PomodoroTimer.shared.statusItemTitle {
            return StatusBarPresentation(
                symbolName: PomodoroTimer.shared.statusItemSystemImage,
                title: statusTitle,
                accessibilityDescription: PomodoroTimer.shared.statusItemAccessibilityDescription
            )
        }

        return StatusBarPresentation(
            symbolName: appState.isEngineRunning ? "keyboard.badge.eye" : "keyboard",
            title: "",
            accessibilityDescription: "KeyMaster"
        )
    }

    private func observeStatusItemState() {
        appState.$isEngineRunning
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.updateStatusItemState()
            }
            .store(in: &statusItemCancellables)

        Publishers.CombineLatest3(
            PomodoroTimer.shared.$mode,
            PomodoroTimer.shared.$phase,
            PomodoroTimer.shared.$remainingSeconds
        )
        .sink { [weak self] _, _, _ in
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
        guard let button = statusItem?.button else {
            return
        }

        panelController.close()

        let menu = NSMenu()
        menu.autoenablesItems = false

        if let bannerItem = makeTopLevelUpdateMenuItem() {
            menu.addItem(bannerItem)
            menu.addItem(.separator())
        }

        for tool in ToolRegistry.shared.primaryMenuTools {
            menu.addItem(makeToolMenuItem(for: tool))
        }

        let moreToolsMenu = NSMenu(title: L10n.string("More Tools"))
        moreToolsMenu.autoenablesItems = false
        for tool in ToolRegistry.shared.secondaryMenuTools {
            moreToolsMenu.addItem(makeToolMenuItem(for: tool))
        }

        let windowManagementItem = NSMenuItem(
            title: L10n.string("Window Management..."),
            action: #selector(showWindowManagement),
            keyEquivalent: ""
        )
        windowManagementItem.image = NSImage(
            systemSymbolName: "rectangle.split.2x1",
            accessibilityDescription: L10n.string("Window Management")
        )
        windowManagementItem.target = self
        windowManagementItem.isEnabled = true
        moreToolsMenu.addItem(windowManagementItem)

        let moreToolsItem = NSMenuItem(
            title: moreToolsMenu.title,
            action: nil,
            keyEquivalent: ""
        )
        moreToolsItem.image = NSImage(
            systemSymbolName: "wrench.and.screwdriver",
            accessibilityDescription: moreToolsMenu.title
        )
        moreToolsItem.submenu = moreToolsMenu
        menu.addItem(moreToolsItem)
        menu.addItem(.separator())

        menu.addItem(makeSettingsMenuItem())
        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: L10n.string("Quit KeyMaster"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = NSApp
        menu.addItem(quitItem)

        let menuOrigin = NSPoint(
            x: button.bounds.minX,
            y: button.isFlipped ? button.bounds.maxY + 6 : button.bounds.minY - 6
        )
        menu.popUp(positioning: nil, at: menuOrigin, in: button)
    }

    private func makeSettingsMenuItem() -> NSMenuItem {
        let settingsMenu = NSMenu(title: L10n.string("Settings"))
        settingsMenu.autoenablesItems = false

        let launchAtLoginItem = NSMenuItem(
            title: L10n.string("Launch at Login"),
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchAtLoginItem.target = self
        launchAtLoginItem.state = launchAtLoginMenuItemState
        settingsMenu.addItem(launchAtLoginItem)
        settingsMenu.addItem(.separator())

        let languageMenu = NSMenu(title: L10n.string("Language"))
        for language in AppLanguage.allCases {
            let item = NSMenuItem(
                title: language.title,
                action: #selector(selectLanguage(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = language.rawValue
            item.state = LanguageSettings.shared.language == language ? .on : .off
            languageMenu.addItem(item)
        }
        let languageItem = NSMenuItem(title: languageMenu.title, action: nil, keyEquivalent: "")
        languageItem.submenu = languageMenu
        settingsMenu.addItem(languageItem)
        settingsMenu.addItem(.separator())

        let importItem = NSMenuItem(
            title: L10n.string("Import Configuration..."),
            action: #selector(importConfiguration),
            keyEquivalent: ""
        )
        importItem.image = NSImage(
            systemSymbolName: "square.and.arrow.down",
            accessibilityDescription: L10n.string("Import Configuration")
        )
        importItem.target = self
        importItem.isEnabled = true
        settingsMenu.addItem(importItem)

        let exportItem = NSMenuItem(
            title: L10n.string("Export Configuration..."),
            action: #selector(exportConfiguration),
            keyEquivalent: ""
        )
        exportItem.image = NSImage(
            systemSymbolName: "square.and.arrow.up",
            accessibilityDescription: L10n.string("Export Configuration")
        )
        exportItem.target = self
        exportItem.isEnabled = true
        settingsMenu.addItem(exportItem)
        settingsMenu.addItem(.separator())

        settingsMenu.addItem(makeSettingsUpdateMenuItem())

        let versionItem = NSMenuItem(
            title: L10n.string("Version \(AppUpdater.currentVersion)"),
            action: nil,
            keyEquivalent: ""
        )
        versionItem.isEnabled = false
        settingsMenu.addItem(versionItem)

        let settingsItem = NSMenuItem(
            title: settingsMenu.title,
            action: nil,
            keyEquivalent: ""
        )
        settingsItem.image = NSImage(
            systemSymbolName: "gearshape",
            accessibilityDescription: settingsMenu.title
        )
        settingsItem.submenu = settingsMenu
        return settingsItem
    }

    private func makeToolMenuItem(for tool: any KeyMasterTool) -> NSMenuItem {
        let shortcuts = Set(appState.rules.compactMap { rule -> String? in
            guard rule.isEnabled,
                  case .runTool(let invocation) = rule.action,
                  invocation.toolID == tool.id
            else {
                return nil
            }
            return rule.trigger.displayTitle
        }).sorted()

        let item = NSMenuItem(
            title: tool.title,
            action: #selector(runToolFromMenu(_:)),
            keyEquivalent: ""
        )
        item.image = NSImage(
            systemSymbolName: tool.systemImage,
            accessibilityDescription: tool.title
        )
        item.toolTip = shortcuts.isEmpty
            ? tool.subtitle
            : tool.subtitle + "\n" + L10n.string("Shortcuts: \(shortcuts.joined(separator: ", "))")
        item.representedObject = tool.defaultInvocation
        item.target = self
        return item
    }

    @objc
    private func selectLanguage(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String,
              let language = AppLanguage(rawValue: value)
        else {
            return
        }

        let previousBundle = L10n.bundle(for: LanguageSettings.shared.language)
        LanguageSettings.shared.language = language
        for window in NSApp.windows {
            if window.title == previousBundle.localizedString(forKey: "Calendar Todo", value: nil, table: nil) {
                window.title = L10n.string("Calendar Todo")
            } else if window.title == previousBundle.localizedString(forKey: "Window Management", value: nil, table: nil) {
                window.title = L10n.string("Window Management")
            }
        }
        lastStatusPresentation = nil
        updateStatusItemState()
    }

    @objc
    private func runToolFromMenu(_ sender: NSMenuItem) {
        guard let invocation = sender.representedObject as? ToolInvocation else {
            return
        }

        Task {
            do {
                try await ToolRegistry.shared.run(invocation)
            } catch {
                showErrorAlert(title: L10n.string("Unable to Run Tool"), error: error)
            }
        }
    }

    @objc
    private func showWindowManagement() {
        WindowManagementWindowController.shared.show(appState: appState)
    }

    @objc
    private func exportConfiguration() {
        transferCoordinator.exportConfiguration()
    }

    @objc
    private func importConfiguration() {
        transferCoordinator.importConfiguration()
    }

    @objc
    private func handleUpdateMenuItem() {
        UpdateController.shared.performMenuAction()
    }

    private func makeTopLevelUpdateMenuItem() -> NSMenuItem? {
        switch UpdateController.shared.state {
        case .available(let release):
            let item = NSMenuItem(
                title: L10n.string("Update Available: \(release.tag)"),
                action: #selector(handleUpdateMenuItem),
                keyEquivalent: ""
            )
            item.image = NSImage(
                systemSymbolName: "arrow.down.circle.fill",
                accessibilityDescription: item.title
            )
            item.target = self
            item.isEnabled = true
            return item
        case .ready(let prepared):
            let item = NSMenuItem(
                title: L10n.string("Restart to Install \(prepared.tag)"),
                action: #selector(handleUpdateMenuItem),
                keyEquivalent: ""
            )
            item.image = NSImage(
                systemSymbolName: "arrow.clockwise.circle.fill",
                accessibilityDescription: item.title
            )
            item.target = self
            item.isEnabled = true
            return item
        case .idle, .checking, .downloading:
            return nil
        }
    }

    private func makeSettingsUpdateMenuItem() -> NSMenuItem {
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

    private var launchAtLoginMenuItemState: NSControl.StateValue {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .mixed
        case .notFound, .notRegistered: .off
        @unknown default: .off
        }
    }

    @objc
    private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            case .notFound, .notRegistered:
                try service.register()
            @unknown default:
                try service.register()
            }
        } catch {
            showErrorAlert(title: L10n.string("Unable to Update Launch at Login"), error: error)
        }
    }

    private func showErrorAlert(title: String, error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: L10n.string("OK"))
        alert.runModal()
    }
}

private struct StatusBarPresentation: Equatable {
    let symbolName: String
    let title: String
    let accessibilityDescription: String
}
