import SwiftUI

enum FrostedGlassStyle {
    static let windowRadius: CGFloat = 28
    static let panelRadius: CGFloat = 22
    static let keyRadius: CGFloat = 10
}

struct FrostedGlassPanelModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    let cornerRadius: CGFloat
    let tint: Color?
    let isElevated: Bool
    let usesMaterial: Bool
    let showsShadow: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let resolvedTint = tint ?? (colorScheme == .dark ? .black.opacity(0.10) : .black.opacity(0.055))
        let panel = content
            .background {
                if usesMaterial {
                    shape
                        .fill(.regularMaterial)
                        .allowsHitTesting(false)
                } else {
                    shape
                        .fill(Color(nsColor: .windowBackgroundColor).opacity(0.88))
                        .allowsHitTesting(false)
                }

                shape
                    .fill(resolvedTint)
                    .allowsHitTesting(false)
            }
            .overlay(highlight(for: shape))

        if showsShadow {
            panel
                .shadow(
                    color: .black.opacity(isElevated ? 0.14 : 0.06),
                    radius: isElevated ? 16 : 8,
                    y: isElevated ? 8 : 4
                )
        } else {
            panel
        }
    }

    private func highlight(for shape: RoundedRectangle) -> some View {
        let colors: [Color] = if colorScheme == .dark {
            [
                .white.opacity(0.26),
                .white.opacity(0.10),
                .black.opacity(0.20)
            ]
        } else {
            [
                .white.opacity(0.68),
                .white.opacity(0.22),
                .black.opacity(0.09)
            ]
        }

        return shape
            .strokeBorder(
                LinearGradient(
                    colors: colors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
            .allowsHitTesting(false)
    }
}

struct KeyboardKeySurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    let isPressed: Bool
    let isHovered: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: FrostedGlassStyle.keyRadius, style: .continuous)
        let isDark = colorScheme == .dark

        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(shape)
            .background {
                shape
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .allowsHitTesting(false)
            }
            .overlay {
                if isHovered {
                    shape
                        .fill(Color.primary.opacity(isDark ? 0.06 : 0.04))
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if isDark {
                    shape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    .white.opacity(isPressed || isHovered ? 0.28 : 0.18),
                                    .white.opacity(isPressed || isHovered ? 0.14 : 0.08),
                                    .black.opacity(0.26)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: isHovered ? 1.3 : 1
                        )
                        .allowsHitTesting(false)
                } else {
                    shape
                        .strokeBorder(
                            Color.black.opacity(isPressed || isHovered ? 0.20 : 0.11),
                            lineWidth: isHovered ? 1.3 : 1
                        )
                        .allowsHitTesting(false)
                }
            }
            .shadow(
                color: .black.opacity(
                    isHovered && !isPressed
                        ? (isDark ? 0.36 : 0.12)
                        : (isDark ? 0.24 : 0.07)
                ),
                radius: isHovered && !isPressed ? 5.5 : (isDark ? 2 : 1.5),
                y: isHovered && !isPressed ? 2.5 : 1
            )
            .offset(y: isPressed ? 1 : (isHovered ? -1 : 0))
            .scaleEffect(isPressed ? 0.985 : (isHovered ? 1.012 : 1))
    }
}

extension View {
    func frostedGlassPanel(
        cornerRadius: CGFloat = FrostedGlassStyle.panelRadius,
        tint: Color? = nil,
        isElevated: Bool = false,
        usesMaterial: Bool = false,
        showsShadow: Bool = true
    ) -> some View {
        modifier(
            FrostedGlassPanelModifier(
                cornerRadius: cornerRadius,
                tint: tint,
                isElevated: isElevated,
                usesMaterial: usesMaterial,
                showsShadow: showsShadow
            )
        )
    }

    func keyboardKeySurface(
        isPressed: Bool = false,
        isHovered: Bool = false
    ) -> some View {
        modifier(
            KeyboardKeySurfaceModifier(
                isPressed: isPressed,
                isHovered: isHovered
            )
        )
    }
}
