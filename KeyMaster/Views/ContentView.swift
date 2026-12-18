import SwiftUI

struct KeyMasterPanelView: View {
    let interaction: MainPanelInteractionCoordinator

    var body: some View {
        KeyboardLayoutView(interaction: interaction)
            .padding(2)
            .frame(
                width: KeyboardLayoutView.panelSize.width,
                height: KeyboardLayoutView.panelSize.height
            )
            .contentShape(Rectangle())
            .frostedGlassPanel(
                cornerRadius: FrostedGlassStyle.windowRadius,
                tint: .black.opacity(0.06),
                usesMaterial: true,
                showsShadow: false
            )
    }
}
