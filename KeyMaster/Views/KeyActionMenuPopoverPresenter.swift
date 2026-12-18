import AppKit
import SwiftUI

/// Presents the key-action menu in a borderless `FloatingPanel` anchored beside a key button.
@MainActor
final class KeyActionMenuPopoverPresenter: NSObject, NSWindowDelegate {
    private var window: FloatingPanel?
    private weak var sourceView: NSView?
    private weak var parentWindow: NSWindow?
    private nonisolated(unsafe) var parentWindowCloseObserver: NSObjectProtocol?
    private nonisolated(unsafe) var outsideClickMonitor: Any?
    private var closeHandler: (() -> Void)?
    private var isClosing = false

    deinit {
        if let parentWindowCloseObserver {
            NotificationCenter.default.removeObserver(parentWindowCloseObserver)
        }
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
        if let window {
            MainActor.assumeIsolated {
                parentWindow?.removeChildWindow(window)
                window.delegate = nil
                window.orderOut(nil)
                window.close()
            }
        }
    }

    var isPresented: Bool {
        window?.isVisible == true
    }

    func present(
        key: KeyboardKey,
        appState: AppState,
        initialModifiers: Set<ModifierKey>? = nil,
        from sourceView: NSView,
        close: @escaping () -> Void
    ) {
        dismiss(notifying: false)

        guard let parentWindow = sourceView.window else {
            return
        }

        self.sourceView = sourceView
        self.parentWindow = parentWindow
        closeHandler = close
        isClosing = false

        let contentSize = Self.contentSize()
        let placement = Self.placement(for: sourceView, in: parentWindow, contentSize: contentSize)
        let rootView = KeyActionMenuContent(
            key: key,
            placementEdge: placement.edge,
            initialModifiers: initialModifiers,
            close: { [weak self] in
                self?.close()
            }
        )
        .environmentObject(appState)
        .background(Color.clear)

        let controller = FloatingPanel.makeTransparentHostingController(
            rootView: rootView,
            size: contentSize
        )
        controller.sizingOptions = [.preferredContentSize]
        controller.preferredContentSize = contentSize

        let window = FloatingPanel(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: .borderless,
            allowsMainWindow: true
        )
        window.delegate = self
        window.contentViewController = controller
        window.collectionBehavior = [.transient, .ignoresCycle]
        window.acceptsMouseMovedEvents = true
        window.setFrame(placement.frame, display: false)
        self.window = window

        parentWindow.addChildWindow(window, ordered: .above)

        parentWindowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: parentWindow,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.dismiss(notifying: true)
            }
        }

        outsideClickMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            guard let self else { return event }
            if !self.containsOrIsAnchor(event) {
                self.dismiss(notifying: true)
            }
            return event
        }

        NSApp.activate(ignoringOtherApps: true)
        window.orderFrontRegardless()
        window.makeMain()
        window.makeKey()

        DispatchQueue.main.async { [weak window] in
            guard let window, window.isVisible else { return }
            window.makeMain()
            window.makeKey()
        }
    }

    func close() {
        dismiss(notifying: true)
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === window else {
            return
        }
        dismiss(notifying: true)
    }

    private func dismiss(notifying shouldNotify: Bool) {
        guard !isClosing else { return }
        isClosing = true

        let window = window
        let parentWindow = parentWindow
        let closeHandler = closeHandler

        removeObservers()
        self.window = nil
        self.sourceView = nil
        self.parentWindow = nil
        self.closeHandler = nil

        if let window {
            parentWindow?.removeChildWindow(window)
            window.delegate = nil
            window.orderOut(nil)
            window.close()
        }

        if shouldNotify {
            closeHandler?()
        }
    }

    private func removeObservers() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
        if let parentWindowCloseObserver {
            NotificationCenter.default.removeObserver(parentWindowCloseObserver)
            self.parentWindowCloseObserver = nil
        }
    }

    private func containsOrIsAnchor(_ event: NSEvent) -> Bool {
        let point = event.window.map {
            $0.convertPoint(toScreen: event.locationInWindow)
        } ?? NSEvent.mouseLocation

        if let window, window.frame.contains(point) {
            return true
        }

        // Let clicks on the active anchor key reach KeyButton so it can toggle closed cleanly.
        if let sourceView, let parentWindow {
            let anchorRect = parentWindow.convertToScreen(sourceView.convert(sourceView.bounds, to: nil))
            if anchorRect.contains(point) {
                return true
            }
        }

        return false
    }

    private struct Placement {
        let frame: NSRect
        let edge: NSRectEdge
    }

    private static func placement(
        for sourceView: NSView,
        in parentWindow: NSWindow,
        contentSize: NSSize
    ) -> Placement {
        let sourceRect = parentWindow.convertToScreen(sourceView.convert(sourceView.bounds, to: nil))
        let visibleFrame = parentWindow.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(origin: .zero, size: contentSize)

        let rightOrigin = NSPoint(x: sourceRect.maxX + spacing, y: sourceRect.maxY - contentSize.height)
        let leftOrigin = NSPoint(x: sourceRect.minX - contentSize.width - spacing, y: sourceRect.maxY - contentSize.height)

        let edge: NSRectEdge
        let rawOrigin: NSPoint
        if rightOrigin.x + contentSize.width > visibleFrame.maxX,
           leftOrigin.x >= visibleFrame.minX {
            edge = .minX
            rawOrigin = leftOrigin
        } else {
            edge = .maxX
            rawOrigin = rightOrigin
        }

        let maxX = visibleFrame.maxX - contentSize.width
        let maxY = visibleFrame.maxY - contentSize.height
        let clampedOrigin = NSPoint(
            x: maxX >= visibleFrame.minX ? min(max(rawOrigin.x, visibleFrame.minX), maxX) : visibleFrame.minX,
            y: maxY >= visibleFrame.minY ? min(max(rawOrigin.y, visibleFrame.minY), maxY) : visibleFrame.minY
        )

        return Placement(frame: NSRect(origin: clampedOrigin, size: contentSize), edge: edge)
    }

    private static func contentSize() -> NSSize {
        NSSize(
            width: ActionMenuMetrics.totalWidth + ActionMenuMetrics.contentPadding * 2,
            height: ActionMenuMetrics.maxHeight(toolCount: ActionMenuMetrics.totalToolRowCount)
                + ActionMenuMetrics.contentPadding * 2
        )
    }

    private static let spacing: CGFloat = 8
}
