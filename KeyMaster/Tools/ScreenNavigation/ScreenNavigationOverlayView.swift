import SwiftUI

struct ScreenNavigationOverlayView: View {
    @ObservedObject var state: ScreenNavigationOverlayState
    /// Display bounds in Quartz top-left global coordinates (matching AXUIElement frames).
    let displayBounds: CGRect

    var body: some View {
        ZStack {
            Color.black.opacity(0.08)
                .ignoresSafeArea()

            ForEach(visibleTargets) { target in
                HintBadge(hint: target.hint)
                    .position(anchorPoint(for: target.frame, in: displayBounds))
            }

            if let message = state.message {
                Text(message)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .position(x: displayBounds.width / 2, y: displayBounds.height / 2)
            }
        }
        .frame(width: displayBounds.width, height: displayBounds.height)
    }

    private var visibleTargets: [ScreenNavigationHintTarget] {
        state.targets.filter { target in
            guard !target.frame.intersection(displayBounds).isNull else {
                return false
            }

            guard !state.inputPrefix.isEmpty else {
                return true
            }

            return target.hint.hasPrefix(state.inputPrefix)
        }
    }

    private func anchorPoint(for frame: CGRect, in displayBounds: CGRect) -> CGPoint {
        let x = frame.minX - displayBounds.minX + Self.badgeOffset.width
        let y = frame.minY - displayBounds.minY + Self.badgeOffset.height

        return CGPoint(
            x: min(max(x, Self.edgePadding.width), displayBounds.width - Self.edgePadding.width),
            y: min(max(y, Self.edgePadding.height), displayBounds.height - Self.edgePadding.height)
        )
    }

    private static let edgePadding = CGSize(width: 12, height: 9)
    private static let badgeOffset = CGSize(width: 8, height: 7)
}

private struct HintBadge: View {
    let hint: String

    var body: some View {
        Text(hint)
            .font(.system(size: 9, weight: .bold, design: .monospaced))
            .foregroundStyle(.black.opacity(0.86))
            .padding(.horizontal, 4)
            .frame(height: 14)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.yellow.opacity(0.72))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(.white.opacity(0.24), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.18), radius: 3, x: 0, y: 1)
    }
}
