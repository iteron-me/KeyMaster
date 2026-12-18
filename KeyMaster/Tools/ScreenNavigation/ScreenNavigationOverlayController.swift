import AppKit
import SwiftUI

@MainActor
final class ScreenNavigationOverlayController {
    private let state = ScreenNavigationOverlayState()
    private var windows: [FullscreenOverlayWindowFactory.OverlayWindow] = []

    func show(targets: [ScreenNavigationHintTarget]) {
        close()
        state.targets = targets
        state.message = nil
        state.inputPrefix = ""
        showWindows()
    }

    func showMessage(_ message: String) {
        close()
        state.targets = []
        state.message = message
        state.inputPrefix = ""
        showWindows()
    }

    func updatePrefix(_ prefix: String) {
        state.inputPrefix = prefix
    }

    func close() {
        windows.forEach { $0.close() }
        windows = []
        state.targets = []
        state.message = nil
        state.inputPrefix = ""
    }

    private func showWindows() {
        let preparedWindows = NSScreen.screens.map { screen in
            let view = ScreenNavigationOverlayView(
                state: state,
                displayBounds: DisplayGeometry.quartzBounds(for: screen)
            )
            return FullscreenOverlayWindowFactory.makeWindow(
                for: screen,
                allowsKeyFocus: false,
                ignoresMouseEvents: true,
                rootView: view
            )
        }

        guard !preparedWindows.isEmpty else { return }

        windows = preparedWindows
        FullscreenOverlayWindowFactory.reveal(windows)
    }
}

@MainActor
final class ScreenNavigationOverlayState: ObservableObject {
    @Published var targets: [ScreenNavigationHintTarget] = []
    @Published var inputPrefix = ""
    @Published var message: String?
}
