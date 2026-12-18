import Foundation

struct PomodoroTool: KeyMasterTool {
    let id = "pomodoro.timer"
    var title: String { L10n.string("Pomodoro Timer") }
    var subtitle: String { L10n.string("Start or pause a focus timer") }
    let systemImage = "timer"
    let menuPlacement: ToolMenuPlacement = .primary

    var defaultInvocation: ToolInvocation {
        ToolInvocation(toolID: id, displayName: title)
    }

    @MainActor
    func run(_ invocation: ToolInvocation) async throws {
        if PomodoroPanelController.shared.isVisible {
            PomodoroPanelController.shared.close()
            return
        }

        if !PomodoroTimer.shared.isActive {
            PomodoroTimer.shared.startFocus()
        }

        PomodoroPanelController.shared.show()
    }
}
