import AppKit
import SwiftUI

/// Non-observable weak registry mapping keyCode -> anchor NSView without triggering SwiftUI state invalidations.
@MainActor
final class KeySourceViewRegistry {
    private let views = NSMapTable<NSNumber, NSView>.strongToWeakObjects()

    func register(_ view: NSView, forKeyCode keyCode: Int) {
        views.setObject(view, forKey: NSNumber(value: keyCode))
    }

    func view(forKeyCode keyCode: Int) -> NSView? {
        views.object(forKey: NSNumber(value: keyCode))
    }
}

struct KeyButton: View, Equatable {
    let key: KeyboardKey
    let visibleRules: [KeyRule]
    let hasRules: Bool
    let isLayerActive: Bool
    let isModifierActive: Bool
    let isEditing: Bool
    let registry: KeySourceViewRegistry
    let openEditor: (NSView) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @GestureState private var isPressed = false
    @State private var isHovered = false

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.key == rhs.key
            && lhs.visibleRules == rhs.visibleRules
            && lhs.hasRules == rhs.hasRules
            && lhs.isLayerActive == rhs.isLayerActive
            && lhs.isModifierActive == rhs.isModifierActive
            && lhs.isEditing == rhs.isEditing
    }

    private var showsBadge: Bool {
        !visibleRules.isEmpty
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            KeyLegendView(key: key, hasBadge: showsBadge)
                .allowsHitTesting(false)

            if !isLayerActive, visibleRules.count > 1 {
                RuleBadgeStack(rules: visibleRules)
                    .padding(.top, 4)
                    .padding(.trailing, 4)
                    .allowsHitTesting(false)
            } else if let primaryRule = visibleRules.first {
                ActionBadge(action: primaryRule.action)
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .foregroundStyle(.primary)
        .keyboardKeySurface(
            isPressed: isPressed,
            isHovered: isHovered
        )
        .overlay {
            activeModifierHighlight
                .allowsHitTesting(false)
        }
        .overlay {
            ruleBorder
                .allowsHitTesting(false)
        }
        .overlay {
            editingBorder
                .allowsHitTesting(false)
        }
        .background {
            KeyMenuSourceView(keyCode: key.keyCode, registry: registry)
                .allowsHitTesting(false)
        }
        .gesture(pressGesture)
        .onHover { isHovered = $0 }
        .accessibilityElement()
        .accessibilityLabel(key.label)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            openEditorIfPossible()
        }
    }

    @ViewBuilder
    private var ruleBorder: some View {
        if let primaryRule = visibleRules.first {
            keyShape
                .strokeBorder(
                    primaryRule.action.accentTint.opacity(colorScheme == .dark ? 0.62 : 0.52),
                    lineWidth: 1.3
                )
        } else if hasRules {
            keyShape
                .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
        }
    }

    @ViewBuilder
    private var activeModifierHighlight: some View {
        if isModifierActive {
            keyShape
                .fill(Color.accentColor.opacity(0.16))
                .overlay(
                    keyShape
                        .strokeBorder(Color.accentColor.opacity(0.82), lineWidth: 1.6)
                )
        }
    }

    @ViewBuilder
    private var editingBorder: some View {
        if isEditing {
            keyShape
                .strokeBorder(Color.accentColor, lineWidth: 1.8)
        }
    }

    private var keyShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: FrostedGlassStyle.keyRadius, style: .continuous)
    }

    private var pressGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isPressed) { _, state, _ in
                state = true
            }
            .onEnded { value in
                guard value.translation.width.magnitude < 12,
                      value.translation.height.magnitude < 12
                else {
                    return
                }

                openEditorIfPossible()
            }
    }

    private func openEditorIfPossible() {
        guard let sourceView = registry.view(forKeyCode: key.keyCode) else {
            return
        }
        openEditor(sourceView)
    }
}

private struct KeyMenuSourceView: NSViewRepresentable {
    let keyCode: Int
    let registry: KeySourceViewRegistry

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        registry.register(view, forKeyCode: keyCode)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        registry.register(nsView, forKeyCode: keyCode)
    }
}

private struct KeyLegendView: View {
    let key: KeyboardKey
    let hasBadge: Bool

    var body: some View {
        Group {
            if key.usesCornerSymbolLegend {
                cornerSymbolLegend
            } else if hasBadge && key.isCompactCharacterKey {
                // Anchor the key label cleanly in the bottom-left so it never collides with the action badge.
                legendText(key.label, size: 11.5)
                    .foregroundStyle(Color.primary.opacity(0.72))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(.leading, 6)
                    .padding(.bottom, 5)
            } else {
                inlineLegend
                    .frame(
                        maxWidth: .infinity,
                        maxHeight: .infinity,
                        alignment: key.labelAlignment
                    )
                    .padding(.horizontal, key.labelHorizontalPadding)
            }
        }
    }

    @ViewBuilder
    private var inlineLegend: some View {
        if let systemImage = key.systemImage {
            Image(systemName: systemImage)
                .font(.system(size: key.legendFontSize, weight: .medium))
                .symbolRenderingMode(.hierarchical)
        } else if let symbol = key.modifierSymbol {
            HStack(spacing: 4) {
                if key.isRightAligned {
                    legendText(key.label)
                    legendText(symbol, size: key.symbolFontSize)
                } else {
                    legendText(symbol, size: key.symbolFontSize)
                    legendText(key.label)
                }
            }
        } else {
            legendText(key.label)
        }
    }

    private var cornerSymbolLegend: some View {
        ZStack(alignment: .topTrailing) {
            legendText(key.label)
                .frame(
                    maxWidth: .infinity,
                    maxHeight: .infinity,
                    alignment: key.bottomLabelAlignment
                )
                .padding(.horizontal, key.labelHorizontalPadding)
                .padding(.bottom, 6)

            if let symbol = key.modifierSymbol {
                legendText(symbol, size: key.symbolFontSize)
                    .foregroundStyle(.secondary)
                    .padding(.top, 5)
                    .padding(.trailing, 7)
            }
        }
    }

    private func legendText(_ text: String, size: CGFloat? = nil) -> some View {
        Text(text)
            .font(.system(size: size ?? key.legendFontSize, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.82)
    }
}

extension KeyboardKey {
    var activeModifier: ModifierKey? {
        switch id {
        case "control": .control
        case "option", "optionRight": .option
        case "commandLeft", "commandRight": .command
        case "shiftLeft", "shiftRight": .shift
        default: nil
        }
    }

    fileprivate var isCompactCharacterKey: Bool {
        systemImage == nil && modifierSymbol == nil && !isLeftAligned && !isRightAligned && id != "space"
    }

    fileprivate var systemImage: String? {
        switch id {
        case "left": "chevron.left"
        case "down": "chevron.down"
        case "up": "chevron.up"
        case "right": "chevron.right"
        default: nil
        }
    }

    fileprivate var legendFontSize: CGFloat {
        if systemImage != nil { return 12 }
        if modifierSymbol != nil && !usesCornerSymbolLegend { return 11 }
        if Self.longLegendKeyIDs.contains(id) { return 12 }
        return 13.5
    }

    fileprivate var labelAlignment: Alignment {
        if isLeftAligned { return .leading }
        if isRightAligned { return .trailing }
        return .center
    }

    fileprivate var bottomLabelAlignment: Alignment {
        isRightAligned ? .bottomTrailing : .bottomLeading
    }

    fileprivate var labelHorizontalPadding: CGFloat {
        isLeftAligned || isRightAligned ? 10 : 0
    }

    fileprivate var modifierSymbol: String? {
        switch id {
        case "tab": "⇥"
        case "caps": "⇪"
        case "shiftLeft", "shiftRight": "⇧"
        case "control": "⌃"
        case "option", "optionRight": "⌥"
        case "commandLeft", "commandRight": "⌘"
        case "delete": "⌫"
        case "return": "↩"
        default: nil
        }
    }

    fileprivate var symbolFontSize: CGFloat {
        switch id {
        case "commandLeft", "commandRight": 13
        default: 12
        }
    }

    fileprivate var isLeftAligned: Bool {
        Self.leftAlignedKeyIDs.contains(id)
    }

    fileprivate var isRightAligned: Bool {
        Self.rightAlignedKeyIDs.contains(id)
    }

    fileprivate var usesCornerSymbolLegend: Bool {
        Self.cornerSymbolKeyIDs.contains(id)
    }

    private static let leftAlignedKeyIDs: Set<String> = [
        "tab", "caps", "shiftLeft", "fn", "control", "option", "commandLeft"
    ]

    private static let rightAlignedKeyIDs: Set<String> = [
        "delete", "backslash", "return", "shiftRight", "commandRight", "optionRight"
    ]

    private static let cornerSymbolKeyIDs: Set<String> = [
        "control", "option", "commandLeft", "commandRight", "optionRight"
    ]

    private static let longLegendKeyIDs = leftAlignedKeyIDs
        .union(rightAlignedKeyIDs)
        .union(["space"])
}
