import AppKit
import Combine
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class KeyMasterApplicationDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let appState = AppState()
    private let configurationArchiveService = ConfigurationArchiveService()
    private var statusItem: NSStatusItem?
    private var panelWindow: KeyMasterPanelWindow?
    private var hostingController: NSHostingController<AnyView>?
    private var outsideClickLocalMonitor: Any?
    private var outsideClickGlobalMonitor: Any?
    private var statusItemCancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureStatusItem()
        observeStatusItemState()
        appState.refreshPermissions()
        appState.reloadInstalledApps()
    }

    func applicationWillTerminate(_ notification: Notification) {
        removeOutsideClickMonitor()
    }

    func applicationDidResignActive(_ notification: Notification) {
        closePanel()
    }

    func windowWillClose(_ notification: Notification) {
        closePanel()
    }

    private func configureStatusItem() {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = statusItem
        updateStatusItemState()

        statusItem.button?.target = self
        statusItem.button?.action = #selector(handleStatusItemClick)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func updateStatusItemState() {
        guard let button = statusItem?.button else {
            return
        }

        if let statusTitle = PomodoroTimer.shared.statusItemTitle {
            let image = NSImage(
                systemSymbolName: PomodoroTimer.shared.statusItemSystemImage,
                accessibilityDescription: PomodoroTimer.shared.statusItemAccessibilityDescription
            )
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
            button.title = statusTitle
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            button.toolTip = PomodoroTimer.shared.statusItemAccessibilityDescription
            return
        }

        let imageName = appState.isEngineRunning ? "keyboard.badge.eye" : "keyboard"
        let image = NSImage(
            systemSymbolName: imageName,
            accessibilityDescription: "KeyMaster"
        )
        image?.isTemplate = true
        button.image = image
        button.imagePosition = .imageOnly
        button.title = ""
        button.font = .systemFont(ofSize: NSFont.systemFontSize)
        button.toolTip = "KeyMaster"
    }

    private func observeStatusItemState() {
        appState.$isEngineRunning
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

        if panelWindow?.isVisible == true {
            closePanel()
        } else {
            showPanel()
        }
    }

    private func showConfigurationMenu() {
        guard let button = statusItem?.button else {
            return
        }

        closePanel()

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.appearance = NSAppearance(named: .aqua)

        let primaryToolIDs = [CalendarTodoTool().id, PomodoroTool().id]
        for id in primaryToolIDs {
            if let tool = ToolRegistry.shared.tool(for: id) {
                menu.addItem(makeToolMenuItem(for: tool))
            }
        }

        let moreToolsMenu = NSMenu(title: L10n.string("More Tools"))
        moreToolsMenu.autoenablesItems = false
        moreToolsMenu.appearance = menu.appearance
        for tool in ToolRegistry.shared.tools where !primaryToolIDs.contains(tool.id) {
            moreToolsMenu.addItem(makeToolMenuItem(for: tool))
        }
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

        let settingsMenu = NSMenu(title: L10n.string("Settings"))
        settingsMenu.autoenablesItems = false
        settingsMenu.appearance = menu.appearance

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
        languageMenu.appearance = menu.appearance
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
        menu.addItem(settingsItem)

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
              let language = AppLanguage(rawValue: value) else {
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

    private var launchAtLoginMenuItemState: NSControl.StateValue {
        switch SMAppService.mainApp.status {
        case .enabled:
            return .on
        case .requiresApproval:
            return .mixed
        case .notFound, .notRegistered:
            return .off
        @unknown default:
            return .off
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

    @objc
    private func exportConfiguration() {
        NSApp.activate(ignoringOtherApps: true)

        let panel = NSSavePanel()
        panel.title = L10n.string("Export KeyMaster Configuration")
        panel.message = L10n.string("The exported file contains all shortcuts, URLs, commands, and action history.")
        panel.nameFieldStringValue = ConfigurationArchiveService.defaultBaseFileName()
        panel.allowedContentTypes = [Self.configurationContentType]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        do {
            try configurationArchiveService.write(
                appState.configurationSnapshot(),
                to: url
            )
            showInformationAlert(
                title: L10n.string("Configuration Exported"),
                message: L10n.string("Your complete KeyMaster configuration was saved to \(url.lastPathComponent).")
            )
        } catch {
            showErrorAlert(title: L10n.string("Export Failed"), error: error)
        }
    }

    @objc
    private func importConfiguration() {
        NSApp.activate(ignoringOtherApps: true)

        let panel = NSOpenPanel()
        panel.title = L10n.string("Import KeyMaster Configuration")
        panel.message = L10n.string("Choose a KeyMaster configuration file to replace the current configuration.")
        panel.allowedContentTypes = Self.configurationImportContentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        do {
            let configuration = try configurationArchiveService.configuration(from: url)

            guard confirmConfigurationReplacement(configuration) else {
                return
            }

            try appState.replaceConfiguration(with: configuration)
            showInformationAlert(
                title: L10n.string("Configuration Imported"),
                message: L10n.string("Imported \(configuration.rules.count) shortcut rules and \(historyItemCount(in: configuration)) history items.")
            )
        } catch {
            showErrorAlert(title: L10n.string("Import Failed"), error: error)
        }
    }

    private func confirmConfigurationReplacement(_ configuration: KeyMasterConfiguration) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.string("Replace Current Configuration?")
        alert.informativeText = L10n.string("This will replace all current shortcut rules and action history with \(configuration.rules.count) rules and \(historyItemCount(in: configuration)) history items from the selected file.")
        alert.addButton(withTitle: L10n.string("Replace Configuration"))
        alert.addButton(withTitle: L10n.string("Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func historyItemCount(in configuration: KeyMasterConfiguration) -> Int {
        configuration.actionHistory.webItems.count
            + configuration.actionHistory.commandItems.count
    }

    private func showInformationAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L10n.string("OK"))
        alert.runModal()
    }

    private func showErrorAlert(title: String, error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: L10n.string("OK"))
        alert.runModal()
    }

    private func showPanel() {
        appState.refreshPermissions()
        appState.reloadInstalledApps()

        let window = panelWindow ?? makePanelWindow()
        position(window)

        NSApp.activate(ignoringOtherApps: true)
        window.orderFrontRegardless()
        window.makeMain()
        window.makeKey()

        installOutsideClickMonitor()
    }

    private func makePanelWindow() -> KeyMasterPanelWindow {
        let content = KeyMasterPanelView()
            .environmentObject(appState)

        let controller = NSHostingController(rootView: AnyView(content.appLanguage()))
        controller.view.frame = NSRect(origin: .zero, size: Self.panelSize)
        controller.view.autoresizingMask = [.width, .height]
        controller.view.wantsLayer = true
        controller.view.layer?.backgroundColor = NSColor.clear.cgColor

        let window = KeyMasterPanelWindow(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = controller
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.collectionBehavior = [.transient, .ignoresCycle]

        hostingController = controller
        panelWindow = window
        return window
    }

    private func position(_ window: NSWindow) {
        guard let button = statusItem?.button,
              let buttonWindow = button.window
        else {
            window.center()
            return
        }

        let buttonRect = button.convert(button.bounds, to: nil)
        let screenRect = buttonWindow.convertToScreen(buttonRect)
        let visibleFrame = buttonWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let size = window.frame.size
        var origin = NSPoint(
            x: screenRect.midX - size.width / 2,
            y: screenRect.minY - size.height - Self.panelSpacing
        )

        origin.x = min(max(origin.x, visibleFrame.minX + Self.screenPadding), visibleFrame.maxX - size.width - Self.screenPadding)

        if origin.y < visibleFrame.minY + Self.screenPadding {
            origin.y = screenRect.maxY + Self.panelSpacing
        }

        window.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()

        outsideClickLocalMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.closePanelIfNeeded(for: event)
            }

            return event
        }

        outsideClickGlobalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.closePanelIfNeeded(for: event)
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickLocalMonitor {
            NSEvent.removeMonitor(outsideClickLocalMonitor)
            self.outsideClickLocalMonitor = nil
        }

        if let outsideClickGlobalMonitor {
            NSEvent.removeMonitor(outsideClickGlobalMonitor)
            self.outsideClickGlobalMonitor = nil
        }
    }

    private func closePanel() {
        guard panelWindow?.isVisible == true else {
            removeOutsideClickMonitor()
            return
        }

        removeOutsideClickMonitor()
        panelWindow?.childWindows?.forEach { childWindow in
            panelWindow?.removeChildWindow(childWindow)
            childWindow.close()
        }
        panelWindow?.orderOut(nil)
    }

    private func closePanelIfNeeded(for event: NSEvent) {
        guard panelWindow?.isVisible == true, !contains(event) else {
            return
        }

        closePanel()
    }

    private func contains(_ event: NSEvent) -> Bool {
        guard let panelWindow else {
            return false
        }

        if let eventWindow = event.window, eventWindow === panelWindow {
            return true
        }

        let eventPoint: NSPoint

        if let eventWindow = event.window {
            eventPoint = eventWindow.convertPoint(toScreen: event.locationInWindow)
        } else {
            eventPoint = NSEvent.mouseLocation
        }

        if panelWindow.frame.contains(eventPoint) {
            return true
        }

        if statusItemButtonContains(eventPoint) {
            return true
        }

        return panelWindow.childWindows?.contains { childWindow in
            childWindow.frame.contains(eventPoint)
        } ?? false
    }

    private func statusItemButtonContains(_ screenPoint: NSPoint) -> Bool {
        guard let button = statusItem?.button,
              let buttonWindow = button.window
        else {
            return false
        }

        let buttonRect = button.convert(button.bounds, to: nil)
        return buttonWindow.convertToScreen(buttonRect).contains(screenPoint)
    }

    private static let panelSize = NSSize(
        width: KeyboardLayoutView.panelWidth + 4,
        height: KeyboardLayoutView.panelHeight + 4
    )
    private static let panelSpacing: CGFloat = 8
    private static let screenPadding: CGFloat = 8
    private static let configurationContentType = UTType(
        exportedAs: "app.keymaster.mac.configuration",
        conformingTo: .json
    )
    private static let configurationImportContentTypes: [UTType] = {
        guard let filenameContentType = UTType(
            filenameExtension: ConfigurationArchiveService.fileExtension
        ) else {
            return [configurationContentType]
        }

        return [configurationContentType, filenameContentType]
    }()
}

private final class KeyMasterPanelWindow: NSWindow {
    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        true
    }
}
