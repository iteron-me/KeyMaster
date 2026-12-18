import AppKit
import SwiftUI

@MainActor
final class MainPanelController: NSObject, NSWindowDelegate {
    private let appState: AppState
    private weak var anchorButton: NSStatusBarButton?
    private var panelWindow: FloatingPanel?
    private let dismissMonitor = PanelDismissMonitor()

    init(appState: AppState) {
        self.appState = appState
        super.init()
    }

    var isVisible: Bool {
        panelWindow?.isVisible == true
    }

    func setAnchorButton(_ button: NSStatusBarButton?) {
        anchorButton = button
    }

    func toggle() {
        isVisible ? close() : show()
    }

    func show() {
        appState.refreshPermissions()
        appState.reloadInstalledApps()
        appState.setPanelVisible(true)

        let window = panelWindow ?? makePanelWindow()
        position(window)

        NSApp.activate(ignoringOtherApps: true)
        window.orderFrontRegardless()
        window.makeMain()
        window.makeKey()

        dismissMonitor.start(
            window: window,
            containsEvent: { [weak self] event in
                self?.contains(event) ?? false
            },
            onOutsideClick: { [weak self] in
                self?.close()
            }
        )
    }

    func close() {
        appState.setPanelVisible(false)
        dismissMonitor.stop()

        guard let panelWindow, panelWindow.isVisible else {
            return
        }

        panelWindow.childWindows?.forEach { childWindow in
            panelWindow.removeChildWindow(childWindow)
            childWindow.close()
        }
        panelWindow.orderOut(nil)
    }

    func windowWillClose(_ notification: Notification) {
        close()
    }

    private func makePanelWindow() -> FloatingPanel {
        let content = KeyMasterPanelView()
            .environmentObject(appState)
        let controller = FloatingPanel.makeTransparentHostingController(
            rootView: content,
            size: Self.panelSize
        )

        let window = FloatingPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: .borderless,
            allowsMainWindow: true
        )
        window.delegate = self
        window.contentViewController = controller
        window.ignoresMouseEvents = false
        window.collectionBehavior = [.transient, .ignoresCycle]

        panelWindow = window
        return window
    }

    private func position(_ window: NSWindow) {
        guard let button = anchorButton,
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

        let minX = visibleFrame.minX + Self.screenPadding
        let maxX = max(minX, visibleFrame.maxX - size.width - Self.screenPadding)
        origin.x = min(max(origin.x, minX), maxX)

        if origin.y < visibleFrame.minY + Self.screenPadding {
            origin.y = screenRect.maxY + Self.panelSpacing
        }

        window.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func contains(_ event: NSEvent) -> Bool {
        guard let panelWindow else { return false }

        if PanelDismissMonitor.window(panelWindow, contains: event) {
            return true
        }

        guard let button = anchorButton,
              let buttonWindow = button.window
        else {
            return false
        }

        let eventPoint = event.window.map {
            $0.convertPoint(toScreen: event.locationInWindow)
        } ?? NSEvent.mouseLocation
        let buttonRect = button.convert(button.bounds, to: nil)
        return buttonWindow.convertToScreen(buttonRect).contains(eventPoint)
    }

    private static let panelSize = NSSize(
        width: KeyboardLayoutView.panelWidth + 4,
        height: KeyboardLayoutView.panelHeight + 4
    )
    private static let panelSpacing: CGFloat = 8
    private static let screenPadding: CGFloat = 8
}
