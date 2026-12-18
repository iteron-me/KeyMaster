import AppKit
import SwiftUI

enum ActionMenuMetrics {
    static let popoverWidth: CGFloat = 324
    static let popoverHeight: CGFloat = 396
    static let contentPadding: CGFloat = 1
    static let innerPadding: CGFloat = 10
    static let rowHeight: CGFloat = 34
    static let historyRowHeight: CGFloat = 42

    static var windowSize: NSSize {
        NSSize(
            width: popoverWidth + contentPadding * 2,
            height: popoverHeight + contentPadding * 2
        )
    }
}

enum KeyActionEditorTab: String, CaseIterable, Identifiable {
    case apps
    case web
    case actions
    case advanced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .apps: L10n.string("Apps")
        case .web: L10n.string("Web")
        case .actions: L10n.string("Actions")
        case .advanced: L10n.string("More")
        }
    }

    static func initialTab(for action: KeyAction?) -> Self {
        switch action {
        case .openApp, nil: .apps
        case .openURL: .web
        case .runTool, .lockScreen: .actions
        case .sendKeyStroke, .runCommand: .advanced
        }
    }
}

struct ActionMenuRow<Leading: View>: View {
    let title: String
    let subtitle: String?
    let isSelected: Bool
    let select: () -> Void
    var delete: (() -> Void)? = nil
    @ViewBuilder let leading: (Bool) -> Leading

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: select) {
                HStack(spacing: 9) {
                    leading(isHovered)
                        .frame(width: 20, height: 20)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isHovered ? .white : .primary)
                            .lineLimit(1)

                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 10.5))
                                .foregroundStyle(isHovered ? Color.white.opacity(0.80) : .secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(isHovered ? .white : Color.accentColor)
                    }
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: subtitle == nil ? ActionMenuMetrics.rowHeight : ActionMenuMetrics.historyRowHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let delete, isHovered {
                Button(action: delete) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 4)
                .help(L10n.string("Delete from History"))
            }
        }
        .background {
            if isHovered {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.accentColor)
            } else if isSelected {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.accentColor.opacity(0.11))
            }
        }
        .onHover { isHovered = $0 }
    }
}

struct ActionMenuSearchField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

struct ActionMenuEmptyState: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 72)
    }
}

struct ActionMenuSectionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }
}

struct ActionMenuCompactButtonStyle: ButtonStyle {
    enum Role {
        case primary
        case secondary
    }

    var role: Role = .secondary

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(role == .primary ? Color.white : Color.primary)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        role == .primary
                            ? Color.accentColor
                            : Color.primary.opacity(configuration.isPressed ? 0.12 : 0.07)
                    )
            }
            .overlay {
                if role == .secondary {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .opacity(configuration.isPressed ? 0.78 : 1)
    }
}

private struct ActionMenuSurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .background {
                shape
                    .fill(.regularMaterial)
                    .overlay {
                        shape.fill(
                            isDark
                                ? Color.black.opacity(0.18)
                                : Color(nsColor: .windowBackgroundColor).opacity(0.46)
                        )
                    }
            }
            .overlay {
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: isDark
                                ? [.white.opacity(0.22), .white.opacity(0.08), .black.opacity(0.24)]
                                : [.white.opacity(0.65), .white.opacity(0.18), .black.opacity(0.10)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func actionMenuSurface() -> some View {
        modifier(ActionMenuSurfaceModifier())
    }
}
