import AppKit
import SwiftUI

/// Borderless panel supporting key focus with configurable main-window participation.
final class FloatingPanel: NSPanel {
    private let allowsMainWindow: Bool

    init(
        contentRect: NSRect,
        styleMask: NSWindow.StyleMask = [.borderless, .nonactivatingPanel],
        allowsMainWindow: Bool = false
    ) {
        self.allowsMainWindow = allowsMainWindow
        super.init(
            contentRect: contentRect,
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        AppearanceSettings.shared.apply(to: self)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { allowsMainWindow }

    @MainActor
    static func makeTransparentHostingController<Content: View>(
        rootView: Content,
        size: NSSize
    ) -> NSHostingController<AnyView> {
        let controller = NSHostingController(rootView: AnyView(rootView.appLanguage()))
        controller.view.frame = NSRect(origin: .zero, size: size)
        controller.view.autoresizingMask = [.width, .height]
        controller.view.wantsLayer = true
        controller.view.layer?.backgroundColor = NSColor.clear.cgColor
        return controller
    }
}

/// Manages outside-click, app-activation, and IME-safe local key monitors for a floating panel.
@MainActor
final class PanelDismissMonitor {
    private nonisolated(unsafe) var localMouseMonitor: Any?
    private nonisolated(unsafe) var globalMouseMonitor: Any?
    private nonisolated(unsafe) var localKeyMonitor: Any?
    private nonisolated(unsafe) var appActivationObserver: NSObjectProtocol?

    deinit {
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
        if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        if let appActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appActivationObserver)
        }
    }

    func start(
        window: NSWindow,
        containsEvent: (@MainActor @Sendable (NSEvent) -> Bool)? = nil,
        onOutsideClick: @escaping @MainActor @Sendable () -> Void,
        onOtherAppActivated: (@MainActor @Sendable (pid_t) -> Void)? = nil,
        onKeyDown: (@MainActor @Sendable (NSEvent) -> Bool)? = nil
    ) {
        stop()

        let hitTest: @MainActor @Sendable (NSEvent) -> Bool = containsEvent ?? { [weak window] event in
            guard let window else { return false }
            return Self.window(window, contains: event)
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { event in
            if !hitTest(event) {
                onOutsideClick()
            }
            return event
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { event in
            MainActor.assumeIsolated {
                if !hitTest(event) {
                    onOutsideClick()
                }
            }
        }

        if let onOtherAppActivated {
            appActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                    return
                }
                let pid = app.processIdentifier
                Task { @MainActor in
                    onOtherAppActivated(pid)
                }
            }
        }

        if let onKeyDown {
            localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
                guard let window, window.isVisible else {
                    return event
                }
                if let eventWindow = event.window {
                    let isSelfOrChild = eventWindow === window
                        || (window.childWindows?.contains(where: { $0 === eventWindow }) == true)
                    guard isSelfOrChild else {
                        return event
                    }
                    // Never intercept keystrokes while an IME (e.g., Chinese/Japanese) has active marked text.
                    if let inputClient = eventWindow.firstResponder as? NSTextInputClient,
                       inputClient.hasMarkedText() {
                        return event
                    }
                }
                return onKeyDown(event) ? nil : event
            }
        }
    }

    func stop() {
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let appActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appActivationObserver)
            self.appActivationObserver = nil
        }
    }

    static func window(_ window: NSWindow, contains event: NSEvent) -> Bool {
        if let eventWindow = event.window, eventWindow === window {
            return true
        }
        let point = if let eventWindow = event.window {
            eventWindow.convertPoint(toScreen: event.locationInWindow)
        } else {
            NSEvent.mouseLocation
        }
        if window.frame.contains(point) {
            return true
        }
        return window.childWindows?.contains { $0.isVisible && $0.frame.contains(point) } ?? false
    }
}

/// Shared factory for multi-display full-screen borderless overlay windows.
@MainActor
enum FullscreenOverlayWindowFactory {
    final class OverlayWindow: NSWindow {
        private let allowsKeyFocus: Bool

        init(screen: NSScreen, allowsKeyFocus: Bool) {
            self.allowsKeyFocus = allowsKeyFocus
            super.init(
                contentRect: screen.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            isReleasedWhenClosed = false
            isOpaque = false
            backgroundColor = .clear
            alphaValue = 0
            animationBehavior = .none
            hasShadow = false
            level = .screenSaver
            collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            setFrame(screen.frame, display: false)
        }

        override var canBecomeKey: Bool { allowsKeyFocus }

        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
            frameRect
        }
    }

    static func makeWindow<Content: View>(
        for screen: NSScreen,
        allowsKeyFocus: Bool,
        ignoresMouseEvents: Bool,
        acceptsMouseMovedEvents: Bool = false,
        rootView: Content
    ) -> OverlayWindow {
        let controller = NSHostingController(rootView: AnyView(rootView.appLanguage()))
        controller.view.frame = NSRect(origin: .zero, size: screen.frame.size)
        controller.view.wantsLayer = true

        let window = OverlayWindow(screen: screen, allowsKeyFocus: allowsKeyFocus)
        window.contentViewController = controller
        window.ignoresMouseEvents = ignoresMouseEvents
        window.acceptsMouseMovedEvents = acceptsMouseMovedEvents
        return window
    }

    static func reveal(_ windows: [NSWindow]) {
        guard !windows.isEmpty else { return }

        for window in windows {
            window.contentView?.layoutSubtreeIfNeeded()
            window.contentView?.displayIfNeeded()
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            for window in windows {
                window.alphaValue = 1
                window.orderFrontRegardless()
            }
        }
    }
}
