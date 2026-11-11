import Foundation

struct ActionPaletteTool: KeyMasterTool {
    let id = "action.palette"
    var title: String { L10n.string("Action Palette") }
    var subtitle: String { L10n.string("Actions for the current selection") }
    let systemImage = "sparkles"

    var defaultInvocation: ToolInvocation {
        ToolInvocation(toolID: id, displayName: title)
    }

    @MainActor
    func run(_ invocation: ToolInvocation) async throws {
        ActionPaletteController.shared.toggle()
    }
}
