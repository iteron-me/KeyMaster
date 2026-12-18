import AppKit
import SwiftUI

struct PermissionOverlayView: View {
    @Environment(\.colorScheme) private var colorScheme

    let status: PermissionStatus
    let requestAccessibility: () -> Void
    let requestInputMonitoring: () -> Void

    var body: some View {
        if !status.canRunShortcutEngine {
            ZStack {
                RoundedRectangle(cornerRadius: FrostedGlassStyle.panelRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: FrostedGlassStyle.panelRadius, style: .continuous)
                            .fill(colorScheme == .dark ? Color.black.opacity(0.28) : Color.white.opacity(0.32))
                    )

                VStack(spacing: 18) {
                    VStack(spacing: 6) {
                        Image(systemName: "lock.shield")
                            .font(.system(size: 28, weight: .medium))
                            .symbolRenderingMode(.hierarchical)

                        Text(L10n.string("Permissions Required"))
                            .font(.system(size: 17, weight: .semibold))

                        Text(L10n.string("KeyMaster needs both permissions to handle global shortcuts."))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }

                    VStack(spacing: 10) {
                        PermissionRequirementRow(
                            title: L10n.string("Accessibility"),
                            detail: L10n.string("Allows KeyMaster to intercept configured shortcuts."),
                            systemImage: "accessibility",
                            isGranted: status.isAccessibilityTrusted,
                            grantAction: requestAccessibility
                        )

                        PermissionRequirementRow(
                            title: L10n.string("Input Monitoring"),
                            detail: L10n.string("Allows KeyMaster to detect global keyboard input."),
                            systemImage: "keyboard.badge.eye",
                            isGranted: status.canListenToEvents,
                            grantAction: requestInputMonitoring
                        )
                    }
                }
                .frame(width: 520)
            }
            .contentShape(Rectangle())
        }
    }
}

private struct PermissionRequirementRow: View {
    let title: String
    let detail: String
    let systemImage: String
    let isGranted: Bool
    let grantAction: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 19, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isGranted ? Color.green : Color.accentColor)
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))

                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 12)

            if isGranted {
                Label(L10n.string("Granted"), systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.green)
                    .frame(width: 104, alignment: .center)
                    .accessibilityLabel(L10n.string("\(title) permission granted"))
            } else {
                Button(L10n.string("Grant"), action: grantAction)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 104, height: 32)
                    .buttonStyle(.borderedProminent)
                    .help(L10n.string("Grant \(title) permission"))
                    .accessibilityLabel(L10n.string("Grant \(title) permission"))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 64)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.82))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

extension KeyAction {
    var accentTint: Color {
        switch self {
        case .openApp: .accentColor
        case .openURL: .green
        case .runCommand: .teal
        case .runTool, .lockScreen: .orange
        case .sendKeyStroke: .purple
        }
    }
}

struct ActionBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    let action: KeyAction

    var body: some View {
        switch action {
        case .openApp(let bundleIdentifier, _):
            AppIconView(bundleIdentifier: bundleIdentifier, size: 17)
                .frame(width: 20, height: 20)
                .background(
                    Color(nsColor: .controlBackgroundColor).opacity(0.94),
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                }
        case .openURL(let name, _):
            compactPill(systemImage: "globe", text: name, tint: action.accentTint)
        case .runCommand(let name, _):
            compactPill(systemImage: "terminal", text: name, tint: action.accentTint)
        case .runTool(let invocation):
            compactPill(
                systemImage: ToolRegistry.shared.tool(for: invocation.toolID)?.systemImage ?? "sparkles",
                text: invocation.localizedDisplayName,
                tint: action.accentTint
            )
        case .lockScreen:
            compactPill(systemImage: "lock.fill", text: action.displayTitle, tint: action.accentTint)
        case .sendKeyStroke(let keyStroke):
            compactPill(systemImage: nil, text: keyStroke.displayTitle, tint: action.accentTint)
        }
    }

    private func compactPill(systemImage: String?, text: String, tint: Color) -> some View {
        HStack(spacing: 2) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 7, weight: .bold))
                    .frame(width: 8)
            }

            Text(text.badgeAbbreviation)
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 4.5)
        .frame(minWidth: 22, maxWidth: 32)
        .frame(height: 16.5)
        .background(tint.gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.18 : 0.30), lineWidth: 0.75)
        }
    }
}

struct RuleBadgeStack: View {
    let rules: [KeyRule]

    var body: some View {
        HStack(spacing: 2) {
            if let first = rules.first {
                ActionBadge(action: first.action)
            }
            if rules.count > 1 {
                Text("+\(rules.count - 1)")
                    .font(.system(size: 7.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 3)
                    .frame(height: 15)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .accessibilityLabel(L10n.string("\(rules.count) assigned actions"))
    }
}

private extension String {
    var badgeAbbreviation: String {
        if let shortcutBadgeAbbreviation {
            return shortcutBadgeAbbreviation
        }

        let words = split { !$0.isLetter && !$0.isNumber }
        let abbreviation: String

        if words.count >= 2 {
            abbreviation = words
                .prefix(2)
                .compactMap(\.first)
                .map(String.init)
                .joined()
        } else {
            abbreviation = String(prefix(2))
        }

        let trimmed = String(abbreviation.prefix(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "--" : trimmed.uppercased()
    }

    private var shortcutBadgeAbbreviation: String? {
        let components = split(separator: " ").map(String.init)
        let modifierComponents = components.filter(\.isModifierBadgeSymbol)

        guard let modifier = modifierComponents.last else {
            return nil
        }

        let key = components
            .last { !$0.isModifierBadgeSymbol }?
            .first
            .map(String.init)

        return (modifier + (key ?? "")).badgeNormalized
    }

    private var badgeNormalized: String {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        let badge = String(trimmed.prefix(2))
        return badge.isEmpty ? "--" : badge.uppercased()
    }

    private var isModifierBadgeSymbol: Bool {
        Self.modifierBadgeSymbols.contains(self)
    }

    private static let modifierBadgeSymbols: Set<String> = ["⌃", "⌥", "⌘", "⇧"]
}
