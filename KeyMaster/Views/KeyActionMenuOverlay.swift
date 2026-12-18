import AppKit
import SwiftUI

struct KeyActionMenuContent: View {
    let key: KeyboardKey
    let placementEdge: NSRectEdge
    let initialModifiers: Set<ModifierKey>?
    let close: () -> Void

    @EnvironmentObject private var appState: AppState
    @State private var activeKind: ActionKind?
    @State private var editingModifiers: Set<ModifierKey> = [.control]

    var body: some View {
        HStack(alignment: .top, spacing: ActionMenuMetrics.menuGap) {
            if isLeadingSubmenu {
                submenuSlot
            }

            ActionKindMenu(
                key: key,
                modifiers: $editingModifiers,
                activeKind: $activeKind,
                submenuPlacementEdge: placementEdge,
                close: close
            )

            if !isLeadingSubmenu {
                submenuSlot
            }
        }
        .frame(
            width: ActionMenuMetrics.totalWidth,
            height: ActionMenuMetrics.maxHeight(toolCount: ActionMenuMetrics.totalToolRowCount),
            alignment: .topLeading
        )
        .padding(ActionMenuMetrics.contentPadding)
        .onAppear {
            if let initialModifiers, !initialModifiers.isEmpty {
                editingModifiers = initialModifiers
            } else if !appState.activeModifiers.isEmpty {
                editingModifiers = appState.activeModifiers
            } else {
                let existingRule = appState.rule(for: key, modifiers: [.control])
                    ?? appState.rules(for: key).first
                editingModifiers = existingRule?.trigger.modifiers ?? [.control]
            }
            activeKind = appState.rule(for: key, modifiers: editingModifiers)?.action.kind
        }
    }

    @ViewBuilder
    private var submenuSlot: some View {
        if let activeKind {
            ActionKindSubmenu(
                key: key,
                modifiers: editingModifiers,
                kind: activeKind,
                close: close
            )
        } else {
            Color.clear
                .frame(
                    width: ActionMenuMetrics.submenuOuterWidth,
                    height: ActionMenuMetrics.submenuHeight
                )
                .allowsHitTesting(false)
        }
    }

    private var isLeadingSubmenu: Bool {
        placementEdge == .minX
    }
}

private struct ActionKindMenu: View {
    let key: KeyboardKey
    @Binding var modifiers: Set<ModifierKey>
    @Binding var activeKind: ActionKind?
    let submenuPlacementEdge: NSRectEdge
    let close: () -> Void

    @EnvironmentObject private var appState: AppState
    @State private var isRemoveHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            RuleBindingStrip(
                key: key,
                selectedModifiers: modifiers,
                currentRule: currentRule,
                select: { selectedModifiers in
                    modifiers = selectedModifiers
                    activeKind = appState.rule(for: key, modifiers: selectedModifiers)?.action.kind
                }
            )
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider()

            ForEach(ActionKind.allCases) { kind in
                ActionMenuKindRow(
                    kind: kind,
                    isActive: activeKind == kind,
                    submenuPlacementEdge: submenuPlacementEdge,
                    select: { activeKind = kind }
                )
            }

            if currentRule != nil {
                Divider()

                Button {
                    appState.deleteRule(for: key, modifiers: modifiers)
                    close()
                } label: {
                    Label(L10n.string("Remove"), systemImage: "trash")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .foregroundStyle(isRemoveHovered ? .white : .red)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .background {
                    if isRemoveHovered {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.red)
                    }
                }
                .onHover { isRemoveHovered = $0 }
            }
        }
        .frame(width: ActionMenuMetrics.primaryWidth, alignment: .leading)
        .padding(6)
        .actionMenuSurface()
    }

    private var currentRule: KeyRule? {
        appState.rule(for: key, modifiers: modifiers)
    }
}

private struct ActionKindSubmenu: View {
    let key: KeyboardKey
    let modifiers: Set<ModifierKey>
    let kind: ActionKind
    let close: () -> Void

    @EnvironmentObject private var appState: AppState

    var body: some View {
        Group {
            switch kind {
            case .app:
                AppActionPicker(
                    selectedBundleIdentifier: currentRule?.action.selectedAppBundleIdentifier,
                    select: { app in
                        saveAction(.openApp(bundleIdentifier: app.bundleIdentifier, displayName: app.name))
                    }
                )
            case .url:
                HistoryActionPicker(
                    emptyTitle: L10n.string("No Website History"),
                    addTitle: L10n.string("New Website"),
                    valuePlaceholder: L10n.string("URL"),
                    initialValue: "https://",
                    iconName: ActionKind.url.systemImage,
                    tint: .green,
                    rows: webRows,
                    isValid: { name, value in
                        !name.isEmpty && Self.isValidWebURL(value)
                    },
                    saveNewItem: { name, value in
                        saveAction(.openURL(name: name, url: value))
                    }
                )
            case .command:
                CommandActionPicker(
                    toolRows: toolRows,
                    commandRows: commandRows,
                    saveNewCommand: { name, value in
                        saveAction(.runCommand(name: name, command: value))
                    }
                )
            case .mapping:
                KeyMappingPicker(
                    selectedKeyStroke: currentRule?.action.selectedKeyStroke,
                    select: { saveAction(.sendKeyStroke($0)) }
                )
            }
        }
        .id(kind)
    }

    private var currentRule: KeyRule? {
        appState.rule(for: key, modifiers: modifiers)
    }

    private var webRows: [HistoryActionMenuRow] {
        let selectedItem = currentRule?.action.selectedWebItem
        return appState.actionHistory.webItems.map { item in
            HistoryActionMenuRow(
                id: item.id,
                title: item.name,
                subtitle: item.url,
                isSelected: item == selectedItem,
                select: { saveAction(.openURL(name: item.name, url: item.url)) },
                delete: { appState.deleteWebHistoryItem(item) }
            )
        }
    }

    private var commandRows: [HistoryActionMenuRow] {
        let selectedItem = currentRule?.action.selectedCommandItem
        return appState.actionHistory.commandItems.map { item in
            HistoryActionMenuRow(
                id: "history|\(item.id)",
                title: item.name,
                subtitle: item.command,
                isSelected: item == selectedItem,
                select: { saveAction(.runCommand(name: item.name, command: item.command)) },
                delete: { appState.deleteCommandHistoryItem(item) }
            )
        }
    }

    private var toolRows: [BuiltInToolMenuRow] {
        let selectedToolID = currentRule?.action.selectedToolID
        let rows = ToolRegistry.shared.tools.map { tool in
            BuiltInToolMenuRow(
                id: tool.id,
                title: tool.title,
                subtitle: tool.subtitle,
                systemImage: tool.systemImage,
                isSelected: selectedToolID == tool.id,
                select: { saveAction(.runTool(tool.defaultInvocation)) }
            )
        }
        let lockScreenRow = BuiltInToolMenuRow(
            id: "preset|lockScreen",
            title: KeyAction.lockScreenDisplayTitle,
            subtitle: nil,
            systemImage: "lock.fill",
            isSelected: currentRule?.action == .lockScreen
                || currentRule?.action.selectedCommandItem?.isLegacyLockScreenPreset == true,
            select: { saveAction(.lockScreen) }
        )
        return rows + [lockScreenRow]
    }

    private func saveAction(_ action: KeyAction) {
        appState.saveRule(for: key, modifiers: modifiers, action: action)
        close()
    }

    private static func isValidWebURL(_ value: String) -> Bool {
        guard let url = URL(string: value),
              let scheme = url.scheme?.lowercased(),
              !scheme.isEmpty
        else {
            return false
        }
        if scheme == "http" || scheme == "https" {
            return !(url.host?.isEmpty ?? true)
        }
        return !url.absoluteString.dropFirst(scheme.count + 1).isEmpty
    }
}

private extension KeyAction {
    var selectedAppBundleIdentifier: String? {
        guard case .openApp(let bundleIdentifier, _) = self else { return nil }
        return bundleIdentifier
    }

    var selectedWebItem: WebActionHistoryItem? {
        guard case .openURL(let name, let url) = self else { return nil }
        return WebActionHistoryItem(name: name, url: url)
    }

    var selectedCommandItem: CommandActionHistoryItem? {
        guard case .runCommand(let name, let command) = self else { return nil }
        return CommandActionHistoryItem(name: name, command: command)
    }

    var selectedToolID: String? {
        guard case .runTool(let invocation) = self else { return nil }
        return invocation.toolID
    }

    var selectedKeyStroke: KeyStroke? {
        guard case .sendKeyStroke(let keyStroke) = self else { return nil }
        return keyStroke
    }
}
