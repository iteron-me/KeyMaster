import Foundation

@MainActor
final class ToolRegistry {
    nonisolated static let defaultTools: [any KeyMasterTool] = [
        CalendarTodoTool(),
        PomodoroTool(),
        ScreenshotAreaTool(),
        ScreenNavigationTool(),
        ApplicationCommandPaletteTool(),
        ActionPaletteTool(),
        WindowManagementTool()
    ]

    nonisolated private static let defaultToolsByID: [String: any KeyMasterTool] = Dictionary(
        uniqueKeysWithValues: defaultTools.map { ($0.id, $0) }
    )

    static let shared = ToolRegistry()

    let allTools: [any KeyMasterTool]
    /// Tools shown as direct entries in the keyboard shortcut action picker.
    let tools: [any KeyMasterTool]
    let primaryMenuTools: [any KeyMasterTool]
    let secondaryMenuTools: [any KeyMasterTool]
    private let toolsByID: [String: any KeyMasterTool]

    init(tools: [any KeyMasterTool] = ToolRegistry.defaultTools) {
        self.allTools = tools
        self.tools = tools.filter(\.isSelectableInKeyPicker)
        self.primaryMenuTools = tools.filter { $0.menuPlacement == .primary }
        self.secondaryMenuTools = tools.filter { $0.menuPlacement == .secondary }
        self.toolsByID = Dictionary(uniqueKeysWithValues: tools.map { ($0.id, $0) })
    }

    func tool(for id: String) -> (any KeyMasterTool)? {
        toolsByID[id]
    }

    nonisolated static func localizedDisplayName(for invocation: ToolInvocation) -> String {
        defaultToolsByID[invocation.toolID]?.localizedDisplayName(for: invocation) ?? invocation.displayName
    }

    func run(_ invocation: ToolInvocation) async throws {
        guard let tool = tool(for: invocation.toolID) else {
            throw ToolRegistryError.toolNotFound(invocation.toolID)
        }

        try await tool.run(invocation)
    }
}

enum ToolRegistryError: LocalizedError {
    case toolNotFound(String)

    var errorDescription: String? {
        switch self {
        case .toolNotFound(let id):
            L10n.string("Tool not found: \(id)")
        }
    }
}
