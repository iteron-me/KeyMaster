import Foundation

struct ScreenshotAreaTool: KeyMasterTool {
    let id = "screenshot.area"
    var title: String { L10n.string("Screenshot Area") }
    var subtitle: String { L10n.string("Drag to capture a rectangle") }
    let systemImage = "camera.viewfinder"

    var defaultInvocation: ToolInvocation {
        ToolInvocation(toolID: id, displayName: title)
    }

    @MainActor
    func run(_ invocation: ToolInvocation) async throws {
        ScreenshotOverlayController.shared.beginCapture()
    }
}

