import SwiftUI

struct RuleListView: View {
    @EnvironmentObject private var appState: AppState
    let filterModifiers: Set<ModifierKey>
    let editRule: (KeyRule) -> Void

    @State private var query = ""

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField(L10n.string("Search shortcuts, apps, URLs, or commands"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                    .allowsHitTesting(false)
            }

            if filteredRules.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: appState.rules.isEmpty ? "keyboard" : "magnifyingglass")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(.tertiary)

                    Text(
                        appState.rules.isEmpty
                            ? L10n.string("No shortcuts configured yet")
                            : L10n.string("No matching shortcuts")
                    )
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)

                    if appState.rules.isEmpty {
                        Text(L10n.string("Switch to the keyboard view and click any key to bind an action."))
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(filteredRules) { rule in
                            RuleListRow(
                                rule: rule,
                                edit: { editRule(rule) },
                                delete: { appState.deleteRule(rule) }
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var filteredRules: [KeyRule] {
        let base = appState.rules.filter { rule in
            filterModifiers.isEmpty || rule.trigger.modifiers == filterModifiers
        }
        .sorted { lhs, rhs in
            if lhs.trigger.modifiers.count != rhs.trigger.modifiers.count {
                return lhs.trigger.modifiers.count < rhs.trigger.modifiers.count
            }
            if lhs.trigger.displayTitle != rhs.trigger.displayTitle {
                return lhs.trigger.displayTitle < rhs.trigger.displayTitle
            }
            return lhs.updatedAt > rhs.updatedAt
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return base }

        return base.filter { rule in
            rule.trigger.displayTitle.localizedCaseInsensitiveContains(trimmed)
                || rule.action.displayTitle.localizedCaseInsensitiveContains(trimmed)
                || rule.action.listSubtitle.localizedCaseInsensitiveContains(trimmed)
        }
    }
}

private struct RuleListRow: View {
    let rule: KeyRule
    let edit: () -> Void
    let delete: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            Text(rule.trigger.displayTitle)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
                .padding(.horizontal, 8)
                .frame(minWidth: 64, minHeight: 24)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                        .allowsHitTesting(false)
                }

            RuleActionIcon(action: rule.action)
                .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 1) {
                Text(rule.action.displayTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)

                if !rule.action.listSubtitle.isEmpty {
                    Text(rule.action.listSubtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if isHovered {
                Button(action: delete) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.string("Remove"))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .background {
            if isHovered {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onTapGesture(perform: edit)
        .onHover { isHovered = $0 }
    }
}

private struct RuleActionIcon: View {
    let action: KeyAction

    var body: some View {
        switch action {
        case .openApp(let bundleIdentifier, _):
            AppIconView(bundleIdentifier: bundleIdentifier, size: 18)
        case .openURL:
            symbol("globe")
        case .runCommand:
            symbol("terminal")
        case .runTool(let invocation):
            symbol(ToolRegistry.shared.tool(for: invocation.toolID)?.systemImage ?? "sparkles")
        case .lockScreen:
            symbol("lock.fill")
        case .sendKeyStroke:
            symbol("keyboard")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(action.accentTint)
    }
}

@MainActor
private extension KeyAction {
    var listSubtitle: String {
        switch self {
        case .openApp(let bundleIdentifier, _):
            bundleIdentifier
        case .openURL(_, let url):
            url
        case .runCommand(_, let command):
            command
        case .runTool(let invocation):
            if WindowManagementOperation(invocation: invocation) != nil {
                L10n.string("Window Management")
            } else {
                ToolRegistry.shared.tool(for: invocation.toolID)?.subtitle ?? ""
            }
        case .lockScreen:
            ""
        case .sendKeyStroke:
            L10n.string("Send Keystroke")
        }
    }
}
