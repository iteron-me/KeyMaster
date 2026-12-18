import AppKit
import OSLog
import SwiftUI

private let screenshotLogger = Logger(subsystem: "app.keymaster.mac", category: "Screenshot")

@MainActor
final class ScreenshotOverlayController {
    static let shared = ScreenshotOverlayController()

    private var windows: [FullscreenOverlayWindowFactory.OverlayWindow] = []
    private var captureSessionID: UUID?

    func beginCapture() {
        guard ScreenshotService.requestScreenCaptureAccessIfNeeded() else {
            return
        }

        closeSelection()

        let sessionID = UUID()
        captureSessionID = sessionID
        let targets = NSScreen.screens.map { screen in
            ScreenshotOverlayTarget(
                screen: screen,
                displayID: DisplayGeometry.displayID(for: screen) ?? CGMainDisplayID(),
                size: screen.frame.size
            )
        }

        Task { @MainActor [weak self] in
            let requests = targets.map { (displayID: $0.displayID, size: $0.size) }
            let previews = await ScreenshotService.previewImages(for: requests)
            guard self?.captureSessionID == sessionID else {
                return
            }

            self?.showSelectionWindows(for: targets, previews: previews)
        }
    }

    private func showSelectionWindows(
        for targets: [ScreenshotOverlayTarget],
        previews: [CGDirectDisplayID: CGImage]
    ) {
        let preparedWindows: [FullscreenOverlayWindowFactory.OverlayWindow] = targets.compactMap { target in
            guard let screenImage = previews[target.displayID] else {
                return nil
            }

            var weakWindowRef: WeakWindowBox?
            let box = WeakWindowBox()
            weakWindowRef = box

            let view = ScreenshotSelectionView(
                screenImage: screenImage,
                activate: {
                    guard let window = weakWindowRef?.window, !window.isKeyWindow else { return }
                    window.makeKey()
                },
                copy: { [weak self] rect, annotations in
                    self?.copySelection(
                        rect,
                        annotations: annotations,
                        from: screenImage,
                        displaySize: target.size
                    )
                },
                pin: { [weak self] rect, annotations in
                    self?.pinSelection(
                        rect,
                        annotations: annotations,
                        from: screenImage,
                        displaySize: target.size,
                        screenFrame: target.screen.frame
                    )
                },
                cancel: { [weak self] in
                    self?.closeSelection()
                }
            )

            let window = FullscreenOverlayWindowFactory.makeWindow(
                for: target.screen,
                allowsKeyFocus: true,
                ignoresMouseEvents: false,
                acceptsMouseMovedEvents: true,
                rootView: view
            )
            box.window = window
            return window
        }

        guard !preparedWindows.isEmpty else {
            closeSelection()
            return
        }

        windows = preparedWindows
        FullscreenOverlayWindowFactory.reveal(windows)

        let mouseLocation = NSEvent.mouseLocation
        let keyWindow = windows.first { $0.screen?.frame.contains(mouseLocation) == true } ?? windows[0]
        DispatchQueue.main.async { [weak keyWindow] in
            guard let keyWindow, keyWindow.isVisible else {
                return
            }

            NSApp.activate(ignoringOtherApps: true)
            keyWindow.makeKey()
        }
    }

    private func copySelection(
        _ rect: CGRect,
        annotations: [ScreenshotAnnotation],
        from screenImage: CGImage,
        displaySize: CGSize
    ) {
        // Dismiss overlay immediately so the UI feels instant and the cursor is restored before any alert.
        closeSelection()

        Task { [weak self] in
            do {
                let payload = try await Task.detached(priority: .userInitiated) {
                    let image = try ScreenshotService.capture(
                        rect: rect,
                        annotations: annotations,
                        from: screenImage,
                        displaySize: displaySize
                    )
                    return try ScreenshotService.encodePasteboardPayload(for: image)
                }.value
                try ScreenshotService.writePasteboardPayload(payload)
            } catch {
                screenshotLogger.error("Failed to capture screenshot: \(error.localizedDescription, privacy: .public)")
                self?.showScreenshotFailureAlert(title: L10n.string("Screenshot Failed"), error: error)
            }
        }
    }

    private func pinSelection(
        _ rect: CGRect,
        annotations: [ScreenshotAnnotation],
        from screenImage: CGImage,
        displaySize: CGSize,
        screenFrame: CGRect
    ) {
        closeSelection()

        Task { [weak self] in
            do {
                let image = try await Task.detached(priority: .userInitiated) {
                    try ScreenshotService.capture(
                        rect: rect,
                        annotations: annotations,
                        from: screenImage,
                        displaySize: displaySize
                    )
                }.value
                ScreenshotPinController.shared.pin(image, sourceRect: rect, screenFrame: screenFrame)
            } catch {
                screenshotLogger.error("Failed to pin screenshot: \(error.localizedDescription, privacy: .public)")
                self?.showScreenshotFailureAlert(title: L10n.string("Unable to Pin Screenshot"), error: error)
            }
        }
    }

    private func showScreenshotFailureAlert(title: String, error: Error) {
        closeSelection()
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: L10n.string("OK"))
        alert.window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        alert.runModal()
    }

    private func closeSelection() {
        captureSessionID = nil
        windows.forEach { $0.close() }
        windows = []
    }
}

private final class WeakWindowBox {
    weak var window: NSWindow?
}

private struct ScreenshotOverlayTarget {
    var screen: NSScreen
    var displayID: CGDirectDisplayID
    var size: CGSize
}
