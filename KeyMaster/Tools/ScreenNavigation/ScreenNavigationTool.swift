import Foundation

struct ScreenNavigationTool: KeyMasterTool {
    let id = "screen.navigation"
    var title: String { L10n.string("Screen Navigation") }
    var subtitle: String { L10n.string("Keyboard hints for visible UI elements") }
    let systemImage = "keyboard.badge.eye"

    var defaultInvocation: ToolInvocation {
        ToolInvocation(toolID: id, displayName: title)
    }

    @MainActor
    func run(_ invocation: ToolInvocation) async throws {
        ScreenNavigationController.shared.beginNavigation()
    }
}
