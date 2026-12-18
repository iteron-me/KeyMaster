import AppKit
import SwiftUI

@MainActor
final class KeyActionMenuPopoverPresenter {
    private var windowPresenter: AnchoredFloatingWindowPresenter?
    private var closeHandler: (() -> Void)?
    private var isClosing = false

    func present(
        key: KeyboardKey,
        appState: AppState,
        initialModifiers: Set<ModifierKey>? = nil,
        from sourceView: NSView,
        close: @escaping () -> Void
    ) {
        dismiss(notifying: false)

        closeHandler = close
        isClosing = false

        let presenter = AnchoredFloatingWindowPresenter()
        windowPresenter = presenter
        presenter.present(
            from: sourceView,
            configuration: AnchoredFloatingWindowConfiguration(contentSize: Self.contentSize()),
            onClose: { [weak self] in
                self?.dismiss(notifying: true)
            }
        ) { edge in
            KeyActionMenuContent(
                key: key,
                placementEdge: edge,
                initialModifiers: initialModifiers,
                close: { [weak self] in
                    self?.close()
                }
            )
            .environmentObject(appState)
            .background(Color.clear)
        }
    }

    func close() {
        dismiss(notifying: true)
    }

    private func dismiss(notifying shouldNotify: Bool) {
        guard !isClosing else { return }
        isClosing = true

        let presenter = windowPresenter
        let closeHandler = closeHandler
        self.windowPresenter = nil
        self.closeHandler = nil

        presenter?.close(notifying: false)

        if shouldNotify {
            closeHandler?()
        }
    }

    private static func contentSize() -> NSSize {
        NSSize(
            width: ActionMenuMetrics.totalWidth + ActionMenuMetrics.contentPadding * 2,
            height: ActionMenuMetrics.maxHeight(toolCount: ActionMenuMetrics.totalToolRowCount)
                + ActionMenuMetrics.contentPadding * 2
        )
    }
}
