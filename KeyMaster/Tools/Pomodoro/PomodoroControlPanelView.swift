import SwiftUI

struct PomodoroControlPanelView: View {
    @ObservedObject var timer: PomodoroTimer
    let close: () -> Void

    var body: some View {
        ZStack {
            panelContent
        }
        .frame(width: 236, height: 156)
        .background(Color.clear)
    }

    private var panelContent: some View {
        VStack(spacing: 11) {
            header

            Text(timer.formattedRemaining)
                .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)

            progressBar

            controls
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(width: 220, height: 140)
        .frostedGlassPanel(
            cornerRadius: 18,
            tint: phaseTint.opacity(0.12),
            isElevated: false,
            usesMaterial: true,
            showsShadow: false
        )
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: headerSymbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(phaseTint)
                .frame(width: 16, height: 16)

            Text(timer.mode == .paused ? L10n.string("Paused") : timer.phaseTitle)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 8)

            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 22, height: 22)
            }
            .keyboardShortcut(.cancelAction)
            .buttonStyle(PomodoroIconButtonStyle(tint: .secondary, isProminent: false))
            .help(L10n.string("Close (Esc)"))
        }
    }

    private var headerSymbolName: String {
        switch timer.phase {
        case .shortBreak, .longBreak:
            "cup.and.saucer.fill"
        case .focus, nil:
            "timer"
        }
    }

    private var progressBar: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.10))

                Capsule()
                    .fill(phaseTint)
                    .frame(width: max(proxy.size.width * timer.progressFraction, 4))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }

    private var controls: some View {
        HStack(spacing: 9) {
            Button {
                timer.togglePrimaryAction()
            } label: {
                Image(systemName: timer.primaryActionSystemImage)
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 32, height: 28)
            }
            .keyboardShortcut(.space, modifiers: [])
            .buttonStyle(PomodoroIconButtonStyle(tint: phaseTint, isProminent: true))
            .help("\(timer.primaryActionTitle) (Space)")

            if timer.mode != .idle {
                Button {
                    timer.skip()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 32, height: 28)
                }
                .keyboardShortcut("n", modifiers: [])
                .buttonStyle(PomodoroIconButtonStyle(tint: .blue, isProminent: false))
                .help(L10n.string("Skip (N)"))

                Button {
                    timer.stop()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 32, height: 28)
                }
                .keyboardShortcut("s", modifiers: [])
                .buttonStyle(PomodoroIconButtonStyle(tint: .red, isProminent: false))
                .help(L10n.string("Stop (S)"))
            }
        }
        .frame(height: 28)
    }

    private var phaseTint: Color {
        switch timer.phase {
        case .focus, nil: .red
        case .shortBreak: .green
        case .longBreak: .blue
        }
    }
}

private struct PomodoroIconButtonStyle: ButtonStyle {
    let tint: Color
    let isProminent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isProminent ? .white : tint)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isProminent ? tint : Color.primary.opacity(configuration.isPressed ? 0.14 : 0.07))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(isProminent ? 0 : 0.12), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .opacity(configuration.isPressed ? 0.78 : 1)
    }
}
