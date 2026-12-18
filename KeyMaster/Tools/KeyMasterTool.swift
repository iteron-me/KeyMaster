import Foundation

enum ToolMenuPlacement: Equatable, Sendable {
    /// Displayed directly in the top-level menu bar context menu.
    case primary
    /// Displayed inside the "More Tools" submenu.
    case secondary
    /// Not listed as a direct runnable menu item (e.g. tools with dedicated settings windows).
    case hidden
}

protocol KeyMasterTool: Sendable {
    var id: String { get }
    var title: String { get }
    var subtitle: String { get }
    var systemImage: String { get }
    var defaultInvocation: ToolInvocation { get }
    var menuPlacement: ToolMenuPlacement { get }
    var isSelectableInKeyPicker: Bool { get }

    func localizedDisplayName(for invocation: ToolInvocation) -> String

    @MainActor
    func run(_ invocation: ToolInvocation) async throws
}

extension KeyMasterTool {
    var menuPlacement: ToolMenuPlacement { .secondary }
    var isSelectableInKeyPicker: Bool { true }

    func localizedDisplayName(for invocation: ToolInvocation) -> String {
        title
    }
}
