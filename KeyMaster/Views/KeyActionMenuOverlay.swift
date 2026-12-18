import AppKit
import SwiftUI

struct KeyActionMenuContent: View {
    let key: KeyboardKey
    let initialModifiers: Set<ModifierKey>?
    let close: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var appState: AppState
    @State private var editingModifiers: Set<ModifierKey> = [.control]
    @State private var selectedTab: KeyActionEditorTab = .apps

    var body: some View {
        VStack(spacing: 9) {
            headerBar

            if existingRulesForKey.count > 1 || (currentRule == nil && !existingRulesForKey.isEmpty) {
                existingBindingsStrip
            }

            tabBar

            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(ActionMenuMetrics.innerPadding)
        .frame(
            width: ActionMenuMetrics.popoverWidth,
            height: ActionMenuMetrics.popoverHeight,
            alignment: .top
        )
        .actionMenuSurface()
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
            selectedTab = KeyActionEditorTab.initialTab(for: currentRule?.action)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach(ModifierKey.allCases) { modifier in
                    let isOn = editingModifiers.contains(modifier)
                    Button {
                        toggleModifier(modifier)
                    } label: {
                        Text(modifier.shortSymbol)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(isOn ? .white : .secondary)
                            .frame(width: 26, height: 24)
                            .background(
                                isOn ? Color.accentColor : Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .overlay {
                                if !isOn {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                                        .allowsHitTesting(false)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .help(modifier.displayName)
                }

                Text("+")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 1)

                Text(KeyCatalog.compactDisplayName(forKeyCode: key.keyCode, fallback: key.label))
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 7)
                    .frame(minWidth: 26)
                    .frame(height: 24)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
            }

            Spacer(minLength: 4)

            if currentRule != nil {
                Button {
                    appState.deleteRule(for: key, modifiers: editingModifiers)
                    close()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.red)
                        .frame(width: 26, height: 24)
                        .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(L10n.string("Remove"))
            }
        }
    }

    private var existingBindingsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(existingRulesForKey) { rule in
                    let isSelected = rule.trigger.modifiers == editingModifiers
                    Button {
                        editingModifiers = rule.trigger.modifiers
                        selectedTab = KeyActionEditorTab.initialTab(for: rule.action)
                    } label: {
                        HStack(spacing: 4) {
                            Text("\(rule.trigger.modifiers.displaySymbols.replacingOccurrences(of: " ", with: ""))\(KeyCatalog.compactDisplayName(forKeyCode: key.keyCode, fallback: key.label))")
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 8.5, weight: .semibold))
                                .opacity(isSelected ? 0.85 : 0.6)
                            Text(rule.action.displayTitle)
                                .font(.system(size: 10.5, weight: .medium))
                                .lineLimit(1)
                                .frame(maxWidth: 96, alignment: .leading)
                        }
                        .foregroundStyle(isSelected ? .white : .secondary)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(
                            isSelected ? Color.accentColor : Color.primary.opacity(0.06),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(height: 22)
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(KeyActionEditorTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    selectedTab = tab
                } label: {
                    Text(tab.title)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(
                                        colorScheme == .dark
                                            ? Color.white.opacity(0.14)
                                            : Color(nsColor: .controlBackgroundColor)
                                    )
                                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.22 : 0.08), radius: 1.5, y: 0.5)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .apps:
            AppActionPicker(
                selectedBundleIdentifier: currentRule?.action.selectedAppBundleIdentifier,
                select: { app in
                    saveAction(.openApp(bundleIdentifier: app.bundleIdentifier, displayName: app.name))
                }
            )
        case .web:
            HistoryActionPicker(
                emptyTitle: L10n.string("No Website History"),
                addTitle: L10n.string("New Website"),
                valuePlaceholder: L10n.string("URL"),
                initialValue: "https://",
                iconName: "globe",
                rows: webRows,
                isValid: { name, value in
                    !name.isEmpty && Self.isValidWebURL(value)
                },
                saveNewItem: { name, value in
                    saveAction(.openURL(name: name, url: value))
                }
            )
        case .actions:
            BuiltInActionsPicker(
                currentAction: currentRule?.action,
                select: saveAction
            )
        case .advanced:
            AdvancedActionPicker(
                selectedKeyStroke: currentRule?.action.selectedKeyStroke,
                commandRows: commandRows,
                saveKeyStroke: { saveAction(.sendKeyStroke($0)) },
                saveNewCommand: { name, command in
                    saveAction(.runCommand(name: name, command: command))
                }
            )
        }
    }

    private func toggleModifier(_ modifier: ModifierKey) {
        var next = editingModifiers
        if next.contains(modifier) {
            guard next.count > 1 else { return }
            next.remove(modifier)
        } else {
            next.insert(modifier)
        }
        editingModifiers = next
        if let action = appState.rule(for: key, modifiers: next)?.action {
            selectedTab = KeyActionEditorTab.initialTab(for: action)
        }
    }

    private var currentRule: KeyRule? {
        appState.rule(for: key, modifiers: editingModifiers)
    }

    private var existingRulesForKey: [KeyRule] {
        appState.rules(for: key)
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

    private func saveAction(_ action: KeyAction) {
        appState.saveRule(for: key, modifiers: editingModifiers, action: action)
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

    var selectedKeyStroke: KeyStroke? {
        guard case .sendKeyStroke(let keyStroke) = self else { return nil }
        return keyStroke
    }
}
