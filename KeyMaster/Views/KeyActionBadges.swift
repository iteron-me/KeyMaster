import AppKit
import SwiftUI

struct PermissionOverlayView: View {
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
                            .fill(Color.black.opacity(0.18))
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

struct ActionBadge: View {
    let action: KeyAction

    var body: some View {
        switch action {
        case .openApp(let bundleIdentifier, _):
            appBadge(bundleIdentifier: bundleIdentifier)
        case .openURL(let name, _):
            labelBadge(
                systemImage: ActionKind.url.systemImage,
                text: name,
                tint: .green
            )
        case .runCommand(let name, _):
            labelBadge(
                systemImage: ActionKind.command.systemImage,
                text: name,
                tint: .orange
            )
        case .runTool(let invocation):
            labelBadge(
                systemImage: ToolRegistry.shared.tool(for: invocation.toolID)?.systemImage ?? "wrench.and.screwdriver.fill",
                text: invocation.localizedDisplayName,
                tint: .orange
            )
        case .lockScreen:
            labelBadge(
                systemImage: "lock.fill",
                text: action.displayTitle,
                tint: .orange
            )
        case .sendKeyStroke(let keyStroke):
            labelBadge(
                systemImage: ActionKind.mapping.systemImage,
                text: keyStroke.displayTitle,
                tint: .purple
            )
        }
    }

    private func appBadge(bundleIdentifier: String) -> some View {
        AppIconView(bundleIdentifier: bundleIdentifier, size: 16)
            .frame(width: 20, height: 20)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.88), in: Circle())
            .overlay(
                Circle()
                    .strokeBorder(Color.white.opacity(0.62), lineWidth: 0.8)
            )
    }

    private func labelBadge(
        systemImage: String,
        text: String,
        tint: Color
    ) -> some View {
        HStack(spacing: 2) {
            Image(systemName: systemImage)
                .font(.system(size: 7, weight: .bold))
                .frame(width: 8)

            Text(text.badgeAbbreviation)
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .foregroundStyle(.white)
        .frame(width: 30, height: 18)
        .background(tint.gradient, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.56), lineWidth: 0.8)
        )
    }
}

struct ActiveModifierWatermark: View {
    let modifiers: Set<ModifierKey>
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            ForEach(Self.outlineOffsets.indices, id: \.self) { index in
                let offset = Self.outlineOffsets[index]

                watermarkText
                    .foregroundStyle(outlineColor)
                    .offset(x: offset.x, y: offset.y)
            }

            watermarkText
                .foregroundStyle(fillColor)
        }
        .compositingGroup()
        .shadow(color: shadowColor, radius: 5, y: 2)
        .opacity(0.92)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(modifiers.displayTitle)
    }

    private var watermarkText: some View {
        Text(modifiers.displaySymbols)
            .font(.system(size: 34, weight: .bold, design: .rounded))
            .accessibilityLabel(modifiers.displayTitle)
    }

    private var fillColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.46) : Color.black.opacity(0.30)
    }

    private var outlineColor: Color {
        colorScheme == .dark ? Color.black.opacity(0.34) : Color.white.opacity(0.64)
    }

    private var shadowColor: Color {
        colorScheme == .dark ? Color.black.opacity(0.24) : Color.black.opacity(0.08)
    }

    private static let outlineOffsets: [CGPoint] = [
        CGPoint(x: -1, y: -1),
        CGPoint(x: 0, y: -1),
        CGPoint(x: 1, y: -1),
        CGPoint(x: -1, y: 0),
        CGPoint(x: 1, y: 0),
        CGPoint(x: -1, y: 1),
        CGPoint(x: 0, y: 1),
        CGPoint(x: 1, y: 1)
    ]
}

struct RuleBadgeStack: View {
    let rules: [KeyRule]

    var body: some View {
        VStack(alignment: .trailing, spacing: -3) {
            ForEach(visibleRules) { rule in
                CompactActionBadge(action: rule.action)
            }

            if overflowCount > 0 {
                OverflowRuleBadge(count: overflowCount)
            }
        }
        .frame(width: 28, alignment: .topTrailing)
        .accessibilityLabel(accessibilityTitle)
    }

    private var visibleRules: [KeyRule] {
        let limit = rules.count > Self.visibleRuleLimit ? Self.overflowVisibleRuleLimit : Self.visibleRuleLimit
        return Array(rules.prefix(limit))
    }

    private var overflowCount: Int {
        max(rules.count - visibleRules.count, 0)
    }

    private var accessibilityTitle: String {
        L10n.string("\(rules.count) assigned actions")
    }

    private static let visibleRuleLimit = 3
    private static let overflowVisibleRuleLimit = 2
}

private struct CompactActionBadge: View {
    let action: KeyAction

    var body: some View {
        Text(action.displayTitle.badgeAbbreviation)
            .font(.system(size: 7, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .frame(width: 28, height: 14)
            .background(action.kind.tint.gradient, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(0.58), lineWidth: 0.8)
            )
            .help(action.displayTitle)
    }
}

private struct OverflowRuleBadge: View {
    let count: Int

    var body: some View {
        Text("+\(count)")
            .font(.system(size: 6.5, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .frame(width: 16, height: 13)
            .background(Color.secondary.gradient, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(0.56), lineWidth: 0.8)
            )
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
