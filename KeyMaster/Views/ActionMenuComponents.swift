import AppKit
import SwiftUI

enum ActionMenuMetrics {
    static let primaryWidth: CGFloat = 168
    static let bindingStripWidth: CGFloat = primaryWidth - 20
    static let bindingCapsuleHeight: CGFloat = 26
    static let bindingTitleMaxWidth: CGFloat = 54
    static let submenuWidth: CGFloat = 286
    static let contentPadding: CGFloat = 1
    static let primaryMenuOuterWidth: CGFloat = primaryWidth + 12 + contentPadding * 2
    static let submenuOuterWidth: CGFloat = submenuWidth + padding * 2
    static let menuGap: CGFloat = 8
    static let totalWidth: CGFloat = primaryMenuOuterWidth + submenuOuterWidth + menuGap
    static let appListHeight: CGFloat = 176
    static let commandHistoryListHeight: CGFloat = 76
    static let historyListHeight: CGFloat = 172
    static let submenuHeight: CGFloat = 286
    static let rowHeight: CGFloat = 34
    static let historyRowHeight: CGFloat = 42
    static let padding: CGFloat = 8
    static let baseVisibleToolCount = 3

    @MainActor
    static var totalToolRowCount: Int {
        ToolRegistry.shared.tools.count + 1
    }

    static func commandSubmenuHeight(toolCount: Int) -> CGFloat {
        submenuHeight + CGFloat(max(0, toolCount - baseVisibleToolCount)) * historyRowHeight
    }

    static func maxHeight(toolCount: Int) -> CGFloat {
        max(submenuHeight, commandSubmenuHeight(toolCount: toolCount))
    }
}

struct RuleBindingStrip: View {
    let key: KeyboardKey
    let selectedModifiers: Set<ModifierKey>
    let currentRule: KeyRule?
    let select: (Set<ModifierKey>) -> Void

    @EnvironmentObject private var appState: AppState

    var body: some View {
        ScrollView(.vertical) {
            FlowLayout(spacing: 5, rowSpacing: 5) {
                if currentRule == nil {
                    BindingSummaryCapsule(
                        trigger: selectedTrigger,
                        action: nil,
                        tint: .secondary,
                        isSelected: true,
                        select: {}
                    )
                }

                ForEach(appState.rules(for: key)) { rule in
                    BindingSummaryCapsule(
                        trigger: rule.trigger,
                        action: rule.action,
                        tint: rule.action.kind.tint,
                        isSelected: rule.trigger.modifiers == selectedModifiers,
                        select: { select(rule.trigger.modifiers) }
                    )
                }
            }
            .frame(width: ActionMenuMetrics.bindingStripWidth, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .frame(width: ActionMenuMetrics.bindingStripWidth)
        .frame(maxHeight: ActionMenuMetrics.bindingCapsuleHeight * 3 + 12)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var selectedTrigger: KeyTrigger {
        KeyTrigger(
            modifiers: selectedModifiers,
            keyCode: key.keyCode,
            keyDisplayName: key.label
        )
    }
}

private struct BindingSummaryCapsule: View {
    let trigger: KeyTrigger
    let action: KeyAction?
    let tint: Color
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 5) {
                Text(trigger.badgeTitle)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)

                Image(systemName: "arrow.right")
                    .font(.system(size: 9, weight: .bold))
                    .imageScale(.small)
                    .opacity(0.82)

                BindingActionSummary(action: action, tint: tint, isSelected: isSelected)
            }
            .foregroundStyle(isSelected ? .white : tint)
            .padding(.horizontal, 7)
            .frame(height: ActionMenuMetrics.bindingCapsuleHeight)
            .background {
                Capsule()
                    .fill(isSelected ? tint : tint.opacity(0.13))
            }
            .overlay {
                Capsule()
                    .strokeBorder(tint.opacity(isSelected ? 0.20 : 0.26), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .help(helpTitle)
    }

    private var helpTitle: String {
        if let action {
            return "\(trigger.displayTitle) -> \(action.displayTitle)"
        }
        return L10n.string("\(trigger.displayTitle) -> No action")
    }
}

private struct BindingActionSummary: View {
    let action: KeyAction?
    let tint: Color
    let isSelected: Bool

    var body: some View {
        Group {
            switch action {
            case .openApp(let bundleIdentifier, let displayName):
                AppIconView(bundleIdentifier: bundleIdentifier, size: 16)
                    .help(displayName)
            case .openURL(let name, _):
                titledAction(kind: .url, title: name)
            case .runCommand(let name, _):
                titledAction(kind: .command, title: name)
            case .runTool(let invocation):
                toolAction(invocation)
            case .lockScreen:
                titledAction(kind: .command, title: KeyAction.lockScreenDisplayTitle)
            case .sendKeyStroke(let keyStroke):
                Text(keyStroke.compactDisplayTitle)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            case nil:
                Image(systemName: "circle.dashed")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 14, height: 14)
            }
        }
        .foregroundStyle(isSelected ? .white : tint)
    }

    private func titledAction(kind: ActionKind, title: String) -> some View {
        HStack(spacing: 3) {
            ActionKindIcon(
                kind: kind,
                color: isSelected ? .white : kind.tint,
                size: 13
            )

            Text(title)
                .font(.system(size: 11, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .frame(maxWidth: ActionMenuMetrics.bindingTitleMaxWidth, alignment: .leading)
        }
    }

    private func toolAction(_ invocation: ToolInvocation) -> some View {
        HStack(spacing: 3) {
            Image(systemName: ToolRegistry.shared.tool(for: invocation.toolID)?.systemImage ?? "wrench.and.screwdriver.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isSelected ? .white : ActionKind.command.tint)
                .frame(width: 13, height: 13)

            Text(invocation.localizedDisplayName)
                .font(.system(size: 11, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .frame(maxWidth: ActionMenuMetrics.bindingTitleMaxWidth, alignment: .leading)
        }
    }
}

struct ActionKindIcon: View {
    let kind: ActionKind
    let color: Color
    let size: CGFloat
    var systemImage: String? = nil

    var body: some View {
        Image(systemName: systemImage ?? kind.systemImage)
            .font(.system(size: size * 0.82, weight: .semibold))
            .symbolVariant(.fill)
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .imageScale(.medium)
    }
}

struct ActionMenuKindRow: View {
    let kind: ActionKind
    let isActive: Bool
    let submenuPlacementEdge: NSRectEdge
    let select: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 8) {
                if isLeadingSubmenu {
                    submenuChevron
                }

                ActionKindIcon(
                    kind: kind,
                    color: isActive ? .white : kind.tint,
                    size: 18,
                    systemImage: kind == .command ? "wrench.and.screwdriver" : nil
                )

                Text(kind.title)
                    .font(.system(size: 12, weight: .medium))

                Spacer(minLength: 6)

                if !isLeadingSubmenu {
                    submenuChevron
                }
            }
            .foregroundStyle(isActive ? .white : .primary)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 30, maxHeight: 30, alignment: .leading)
            .contentShape(Rectangle())
            .background {
                if isActive {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.accentColor)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                }
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
            if hovering, !isActive {
                select()
            }
        }
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var submenuChevron: some View {
        Image(systemName: isLeadingSubmenu ? "chevron.left" : "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(isActive ? .white.opacity(0.85) : .secondary)
            .frame(width: 10)
    }

    private var isLeadingSubmenu: Bool {
        submenuPlacementEdge == .minX
    }
}

struct ActionMenuRow<LeadingIcon: View>: View {
    let title: String
    let subtitle: String?
    let tint: Color
    let isSelected: Bool
    let select: () -> Void
    var delete: (() -> Void)?
    @ViewBuilder let leadingIcon: (Bool) -> LeadingIcon

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: select) {
                HStack(spacing: 8) {
                    leadingIcon(isHovering)
                        .frame(width: 18, height: 18)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)

                        if let subtitle {
                            Text(subtitle)
                                .font(.system(size: 10))
                                .foregroundStyle(isHovering ? .white.opacity(0.82) : .secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 6)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isHovering, let delete {
                Button(action: delete) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .help(L10n.string("Delete from history"))
            } else if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isHovering ? .white : .secondary)
                    .frame(width: 22, height: 22)
            } else {
                Color.clear
                    .frame(width: 22, height: 22)
            }
        }
        .foregroundStyle(isHovering ? .white : .primary)
        .padding(.horizontal, 8)
        .frame(
            maxWidth: .infinity,
            minHeight: rowHeight,
            maxHeight: rowHeight,
            alignment: .leading
        )
        .background {
            if isHovering {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.accentColor)
            } else if isSelected {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(tint.opacity(0.16))
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
        }
    }

    private var rowHeight: CGFloat {
        subtitle == nil ? ActionMenuMetrics.rowHeight : ActionMenuMetrics.historyRowHeight
    }
}

struct ActionMenuEmptyState: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: ActionMenuMetrics.rowHeight)
    }
}

struct ActionMenuPlainButtonStyle: ButtonStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(configuration.isPressed ? .white : .primary)
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(configuration.isPressed ? tint : tint.opacity(0.12))
            }
    }
}

struct ActionMenuFormButtonStyle: ButtonStyle {
    enum Role {
        case primary
        case secondary
    }

    let tint: Color
    let role: Role

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(foregroundColor(isPressed: configuration.isPressed))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(backgroundColor(isPressed: configuration.isPressed))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }

    private func foregroundColor(isPressed: Bool) -> Color {
        switch role {
        case .primary: isEnabled ? .white : .secondary
        case .secondary: isPressed ? .primary : .secondary
        }
    }

    private func backgroundColor(isPressed: Bool) -> Color {
        switch role {
        case .primary:
            if !isEnabled { return Color.primary.opacity(0.07) }
            return isPressed ? tint.opacity(0.82) : tint
        case .secondary:
            return isPressed ? Color.primary.opacity(0.12) : Color.primary.opacity(0.06)
        }
    }

    private var borderColor: Color {
        switch role {
        case .primary: isEnabled ? tint.opacity(0.34) : Color.primary.opacity(0.08)
        case .secondary: Color.primary.opacity(0.10)
        }
    }
}

struct ActionMenuSurfaceModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.regularMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .windowBackgroundColor).opacity(0.26))
                    }
                    .allowsHitTesting(false)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func actionMenuSurface() -> some View {
        modifier(ActionMenuSurfaceModifier())
    }
}

extension ActionKind {
    var tint: Color {
        switch self {
        case .app: .blue
        case .url: .green
        case .command: .orange
        case .mapping: .purple
        }
    }
}

extension KeyTrigger {
    var badgeTitle: String {
        KeyStroke(
            modifiers: modifiers,
            keyCode: keyCode,
            keyDisplayName: keyDisplayName
        )
        .compactDisplayTitle
    }
}

extension KeyStroke {
    var compactDisplayTitle: String {
        let modifierSymbols = modifiers.displaySymbols.replacingOccurrences(of: " ", with: "")
        return modifierSymbols.isEmpty ? keyDisplayName : "\(modifierSymbols)\(keyDisplayName)"
    }
}
