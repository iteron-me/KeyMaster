import AppKit
import SwiftUI

enum MainPanelViewMode {
    case keyboard
    case list
}

/// Coordinates editing state, pinned modifier-layer browsing, anchor-view lookup,
/// and IME-safe keyboard shortcuts for the main panel.
@MainActor
final class MainPanelInteractionCoordinator: ObservableObject {
    @Published private(set) var editingKey: KeyboardKey?
    @Published var viewMode: MainPanelViewMode = .keyboard
    @Published var pinnedModifiers: Set<ModifierKey> = []

    let sourceViews = KeySourceViewRegistry()
    private let appState: AppState
    private let openSettingsHandler: () -> Void
    private var menuPresenter: KeyActionMenuPopoverPresenter?

    init(
        appState: AppState,
        openSettings: @escaping () -> Void = {}
    ) {
        self.appState = appState
        self.openSettingsHandler = openSettings
    }

    /// Physical held modifiers override the pinned layer in real time; otherwise the pinned layer is used.
    var effectiveModifiers: Set<ModifierKey> {
        appState.activeModifiers.isEmpty ? pinnedModifiers : appState.activeModifiers
    }

    func openSettings() {
        openSettingsHandler()
    }

    func togglePinnedModifier(_ modifier: ModifierKey) {
        if pinnedModifiers == [modifier] {
            pinnedModifiers = []
        } else {
            pinnedModifiers = [modifier]
        }
    }

    func clearPinnedModifiers() {
        pinnedModifiers = []
    }

    func toggleEditor(for key: KeyboardKey, from sourceView: NSView) {
        if editingKey == key, menuPresenter?.isPresented == true {
            closeEditor()
            return
        }
        let initial = effectiveModifiers.isEmpty ? nil : effectiveModifiers
        openEditor(for: key, from: sourceView, initialModifiers: initial)
    }

    func editRuleFromList(_ rule: KeyRule) {
        pinnedModifiers = rule.trigger.modifiers
        viewMode = .keyboard
        guard let key = KeyCatalog.key(forKeyCode: rule.trigger.keyCode) else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self, let sourceView = self.sourceViews.view(forKeyCode: key.keyCode) else {
                return
            }
            self.openEditor(for: key, from: sourceView, initialModifiers: rule.trigger.modifiers)
        }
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
            if event.window?.firstResponder is NSTextView {
                return false
            }
            closeEditor()
            return true
        }

        guard viewMode == .keyboard else {
            return false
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
        VStack(alignment: .leading, spacing: Self.topBarSpacing) {
            panelTopBar

            Group {
                if interaction.viewMode == .keyboard {
                    keyboardGrid
                } else {
                    RuleListView(
                        filterModifiers: interaction.effectiveModifiers,
                        editRule: interaction.editRuleFromList
                    )
                }
            }
            .frame(width: Self.contentWidth, height: Self.keyboardHeight, alignment: .topLeading)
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

    private var panelTopBar: some View {
        let activeLayer = interaction.effectiveModifiers

        return HStack(spacing: 8) {
            HStack(spacing: 2) {
                layerChip(
                    title: L10n.string("All"),
                    isActive: activeLayer.isEmpty
                ) {
                    interaction.clearPinnedModifiers()
                }

                ForEach(ModifierKey.allCases) { modifier in
                    layerChip(
                        title: "\(modifier.shortSymbol) \(modifier.shortName)",
                        isActive: activeLayer == [modifier]
                    ) {
                        interaction.togglePinnedModifier(modifier)
                    }
                }

                if activeLayer.count > 1 {
                    Text(activeLayer.displaySymbols)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
            .padding(2)
            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    .allowsHitTesting(false)
            }

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 6.5, height: 6.5)

                Text(statusLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    .allowsHitTesting(false)
            }

            topBarIconButton(
                systemImage: interaction.viewMode == .keyboard ? "list.bullet" : "keyboard",
                help: interaction.viewMode == .keyboard ? L10n.string("All Shortcuts") : L10n.string("Keyboard View"),
                isActive: interaction.viewMode == .list
            ) {
                interaction.closeEditor()
                interaction.viewMode = interaction.viewMode == .keyboard ? .list : .keyboard
            }

            topBarIconButton(
                systemImage: "gearshape",
                help: L10n.string("Settings...")
            ) {
                interaction.openSettings()
            }
        }
        .frame(height: Self.topBarHeight)
    }

    private func layerChip(
        title: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: isActive ? .semibold : .medium, design: .rounded))
                .foregroundStyle(isActive ? .white : .secondary)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background {
                    if isActive {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.accentColor)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func topBarIconButton(
        systemImage: String,
        help: String,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isActive ? .white : .secondary)
                .frame(width: 26, height: 26)
                .background(
                    isActive ? Color.accentColor : Color.primary.opacity(0.055),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .overlay {
                    if !isActive {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var statusDotColor: Color {
        appState.permissionStatus.canRunShortcutEngine ? .green : .red
    }

    private var statusLabel: String {
        let count = appState.rules.count
        return count == 1 ? L10n.string("1 Rule") : L10n.string("\(count) Rules")
    }

    private var keyboardGrid: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            keyRow(Self.precomputedRows[0])
            keyRow(Self.precomputedRows[1])
            keyRow(Self.precomputedRows[2])
            keyRow(Self.precomputedRows[3])
            bottomRow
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
        let activeLayer = interaction.effectiveModifiers
        let visibleRules: [KeyRule] = if activeLayer.isEmpty {
            appState.rules(for: key)
        } else {
            appState.rule(for: key, modifiers: activeLayer).map { [$0] } ?? []
        }

        return KeyButton(
            key: key,
            visibleRules: visibleRules,
            hasRules: appState.hasRules(for: key),
            isLayerActive: !activeLayer.isEmpty,
            isModifierActive: isModifierKeyActive(key, activeLayer: activeLayer),
            isEditing: interaction.editingKey == key,
            registry: interaction.sourceViews,
            openEditor: { sourceView in
                interaction.toggleEditor(for: key, from: sourceView)
            }
        )
        .equatable()
        .frame(width: width, height: height)
    }

    private func isModifierKeyActive(_ key: KeyboardKey, activeLayer: Set<ModifierKey>) -> Bool {
        guard let modifier = key.activeModifier else {
            return false
        }

        if !appState.activeModifierKeyCodes.isEmpty {
            return appState.activeModifierKeyCodes.contains(key.keyCode)
        }

        return activeLayer.contains(modifier)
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

    static let topBarHeight: CGFloat = 28
    static let topBarSpacing: CGFloat = 10
    static let keyUnitWidth: CGFloat = 46
    static let keyHeight: CGFloat = 46
    static let spacing: CGFloat = 6
    static let horizontalPadding: CGFloat = 14
    static let arrowStackSpacing: CGFloat = 2
    static let arrowHalfHeight: CGFloat = (keyHeight - arrowStackSpacing) / 2
    static let keyboardHeight: CGFloat = keyHeight * 5 + spacing * 4
    static let contentWidth: CGFloat = [
        rowWidth(for: KeyCatalog.defaultRows[0]),
        rowWidth(for: KeyCatalog.defaultRows[1]),
        rowWidth(for: KeyCatalog.defaultRows[2]),
        rowWidth(for: KeyCatalog.defaultRows[3])
    ].max() ?? 0
    static let panelWidth: CGFloat = contentWidth + horizontalPadding * 2
    static let panelHeight: CGFloat = topBarHeight + topBarSpacing + keyboardHeight + horizontalPadding * 2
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

private extension ModifierKey {
    var shortName: String {
        switch self {
        case .control: "Ctrl"
        case .option: "Opt"
        case .command: "Cmd"
        case .shift: "Shift"
        }
    }
}
