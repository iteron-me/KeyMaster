import AppKit
import SwiftUI

/// Coordinates editing state, anchor-view lookup, and IME-safe keyboard shortcuts for the main panel.
@MainActor
final class MainPanelInteractionCoordinator: ObservableObject {
    @Published private(set) var editingKey: KeyboardKey?

    let sourceViews = KeySourceViewRegistry()
    private let appState: AppState
    private var menuPresenter: KeyActionMenuPopoverPresenter?

    init(appState: AppState) {
        self.appState = appState
    }

    func toggleEditor(for key: KeyboardKey, from sourceView: NSView) {
        if editingKey == key, menuPresenter?.isPresented == true {
            closeEditor()
            return
        }
        openEditor(for: key, from: sourceView)
    }

    func openEditor(
        for key: KeyboardKey,
        from sourceView: NSView,
        initialModifiers: Set<ModifierKey>? = nil
    ) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        transaction.animation = nil

        withTransaction(transaction) {
            editingKey = key
        }

        if menuPresenter == nil {
            menuPresenter = KeyActionMenuPopoverPresenter()
        }

        menuPresenter?.present(
            key: key,
            appState: appState,
            initialModifiers: initialModifiers,
            from: sourceView,
            close: { [weak self] in
                self?.closeEditor()
            }
        )
    }

    func closeEditor() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        transaction.animation = nil

        withTransaction(transaction) {
            editingKey = nil
        }

        if let presenter = menuPresenter {
            menuPresenter = nil
            presenter.close()
        }
    }

    /// Handles panel-scoped keyDown events delivered by `PanelDismissMonitor` (already IME-filtered).
    func handleKeyDown(_ event: NSEvent, in panelWindow: NSWindow) -> Bool {
        if event.keyCode == 53, menuPresenter?.isPresented == true {
            // Let SwiftUI's `.onExitCommand` handle Escape when a text field / add-card is focused.
            if event.window?.firstResponder is NSTextView {
                return false
            }
            closeEditor()
            return true
        }

        let modifiers = ModifierLayerMonitor.modifiers(from: event.modifierFlags)

        guard menuPresenter?.isPresented != true,
              event.window === panelWindow,
              !event.isARepeat,
              !modifiers.isEmpty,
              let key = KeyCatalog.key(forKeyCode: Int(event.keyCode)),
              appState.rule(for: key, modifiers: modifiers) == nil,
              let sourceView = sourceViews.view(forKeyCode: key.keyCode),
              sourceView.window === panelWindow,
              panelWindow.isVisible
        else {
            return false
        }

        appState.setActiveModifiers(modifiers)
        openEditor(for: key, from: sourceView, initialModifiers: modifiers)
        return true
    }
}

struct KeyboardLayoutView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var interaction: MainPanelInteractionCoordinator

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: Self.spacing) {
                keyRow(Self.precomputedRows[0])
                keyRow(Self.precomputedRows[1])
                keyRow(Self.precomputedRows[2])
                keyRow(Self.precomputedRows[3])
                bottomRow
            }

            activeModifierOverlay
        }
        .frame(width: Self.contentWidth, alignment: .leading)
        .padding(Self.horizontalPadding)
        .overlay {
            PermissionOverlayView(
                status: appState.permissionStatus,
                requestAccessibility: appState.requestAccessibilityPermission,
                requestInputMonitoring: appState.requestInputMonitoringPermission
            )
        }
        .transaction { transaction in
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
    }

    @ViewBuilder
    private var activeModifierOverlay: some View {
        if !appState.activeModifiers.isEmpty {
            ActiveModifierWatermark(modifiers: appState.activeModifiers)
                .padding(.leading, 12)
                .padding(.bottom, 8)
                .allowsHitTesting(false)
        }
    }

    private func keyRow(_ items: [KeyLayoutItem]) -> some View {
        HStack(spacing: Self.spacing) {
            ForEach(items) { item in
                keyButton(item.key, width: item.width)
            }
        }
    }

    private var bottomRow: some View {
        HStack(alignment: .bottom, spacing: Self.spacing) {
            ForEach(Self.bottomLeftItems) { item in
                keyButton(item.key, width: item.width)
            }

            keyButton(Self.spaceKey, width: Self.spaceKeyWidth)

            ForEach(Self.bottomRightItems) { item in
                keyButton(item.key, width: item.width)
            }

            arrowCluster
        }
    }

    private var arrowCluster: some View {
        HStack(spacing: Self.spacing) {
            keyButton(Self.leftKey, width: Self.keyHeight)

            VStack(spacing: Self.arrowStackSpacing) {
                keyButton(Self.upKey, width: Self.keyHeight, height: Self.arrowHalfHeight)
                keyButton(Self.downKey, width: Self.keyHeight, height: Self.arrowHalfHeight)
            }

            keyButton(Self.rightKey, width: Self.keyHeight)
        }
    }

    private func keyButton(
        _ key: KeyboardKey,
        width: CGFloat,
        height: CGFloat = Self.keyHeight
    ) -> some View {
        KeyButton(
            key: key,
            visibleRules: appState.visibleRules(for: key),
            hasRules: appState.hasRules(for: key),
            isLayerActive: !appState.activeModifiers.isEmpty,
            isModifierActive: isModifierKeyActive(key),
            isEditing: interaction.editingKey == key,
            registry: interaction.sourceViews,
            openEditor: { sourceView in
                interaction.toggleEditor(for: key, from: sourceView)
            }
        )
        .equatable()
        .frame(width: width, height: height)
    }

    private func isModifierKeyActive(_ key: KeyboardKey) -> Bool {
        guard let modifier = key.activeModifier else {
            return false
        }

        if !appState.activeModifierKeyCodes.isEmpty {
            return appState.activeModifierKeyCodes.contains(key.keyCode)
        }

        return appState.activeModifiers.contains(modifier)
    }

    private struct KeyLayoutItem: Identifiable {
        let key: KeyboardKey
        let width: CGFloat
        var id: String { key.id }
    }

    private static func keyWidth(for key: KeyboardKey) -> CGFloat {
        max(keyHeight, CGFloat(key.width) * keyUnitWidth)
    }

    private static func rowWidth(for keys: [KeyboardKey]) -> CGFloat {
        guard !keys.isEmpty else { return 0 }
        let keysWidth = keys.reduce(CGFloat.zero) { $0 + keyWidth(for: $1) }
        return keysWidth + CGFloat(keys.count - 1) * spacing
    }

    static let keyUnitWidth: CGFloat = 46
    static let keyHeight: CGFloat = 46
    static let spacing: CGFloat = 6
    static let horizontalPadding: CGFloat = 14
    static let arrowStackSpacing: CGFloat = 2
    static let arrowHalfHeight: CGFloat = (keyHeight - arrowStackSpacing) / 2
    static let contentWidth: CGFloat = [
        rowWidth(for: KeyCatalog.defaultRows[0]),
        rowWidth(for: KeyCatalog.defaultRows[1]),
        rowWidth(for: KeyCatalog.defaultRows[2]),
        rowWidth(for: KeyCatalog.defaultRows[3])
    ].max() ?? 0
    static let panelWidth: CGFloat = contentWidth + horizontalPadding * 2
    static let panelHeight: CGFloat = keyHeight * 5 + spacing * 4 + horizontalPadding * 2
    static let panelSize = NSSize(width: panelWidth + 4, height: panelHeight + 4)

    private static let precomputedRows: [[KeyLayoutItem]] = (0..<4).map { rowIndex in
        let keys = KeyCatalog.defaultRows[rowIndex]
        let extra = max(0, contentWidth - rowWidth(for: keys))
        return keys.enumerated().map { index, key in
            let width = keyWidth(for: key) + (index == keys.indices.last ? extra : 0)
            return KeyLayoutItem(key: key, width: width)
        }
    }

    private static let bottomRowKeys = KeyCatalog.defaultRows[4]
    private static let bottomLeftKeys = Array(bottomRowKeys.prefix(4))
    private static let bottomLeftItems = bottomLeftKeys.map { KeyLayoutItem(key: $0, width: keyWidth(for: $0)) }
    private static let spaceKey = bottomRowKeys[4]
    private static let bottomRightKeys = Array(bottomRowKeys[5...6])
    private static let bottomRightItems = bottomRightKeys.map { KeyLayoutItem(key: $0, width: keyWidth(for: $0)) }
    private static let leftKey = bottomRowKeys[7]
    private static let downKey = bottomRowKeys[8]
    private static let upKey = bottomRowKeys[9]
    private static let rightKey = bottomRowKeys[10]

    private static let spaceKeyWidth: CGFloat = {
        let arrowClusterWidth = keyHeight * 3 + spacing * 2
        let fixedWidth = rowWidth(for: bottomLeftKeys)
            + rowWidth(for: bottomRightKeys)
            + arrowClusterWidth
            + spacing * 3
        return contentWidth - fixedWidth
    }()
}
