import ApplicationServices
import Foundation

struct ApplicationMenuCommand: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let path: [String]
    let isEnabled: Bool
    let shortcut: String?
    let order: Int
    fileprivate let normalizedTitle: String
    fileprivate let normalizedPath: String

    init(
        id: UUID = UUID(),
        title: String,
        path: [String],
        isEnabled: Bool = true,
        shortcut: String? = nil,
        order: Int
    ) {
        self.id = id
        self.title = title
        self.path = path
        self.isEnabled = isEnabled
        self.shortcut = shortcut
        self.order = order
        self.normalizedTitle = ApplicationMenuSearch.normalize(title)
        self.normalizedPath = ApplicationMenuSearch.normalize(path.joined(separator: " "))
    }

    var pathLabel: String {
        path.joined(separator: " > ")
    }
}

enum ApplicationMenuSearch {
    static func results(
        for query: String,
        in commands: [ApplicationMenuCommand],
        limit: Int = .max
    ) -> [ApplicationMenuCommand] {
        let tokens = query
            .split(whereSeparator: \.isWhitespace)
            .map { normalize(String($0)) }

        guard !tokens.isEmpty, limit > 0 else {
            return []
        }

        let normalizedQuery = tokens.joined(separator: " ")

        return commands
            .compactMap { command -> (ApplicationMenuCommand, Int)? in
                let title = command.normalizedTitle
                let path = command.normalizedPath

                guard tokens.allSatisfy({ title.contains($0) || path.contains($0) }) else {
                    return nil
                }

                let rank: Int
                if title == normalizedQuery {
                    rank = 0
                } else if title.hasPrefix(normalizedQuery) {
                    rank = 1
                } else if tokens.allSatisfy(title.contains) {
                    rank = 2
                } else {
                    rank = 3
                }

                return (command, rank)
            }
            .sorted { lhs, rhs in
                lhs.1 == rhs.1 ? lhs.0.order < rhs.0.order : lhs.1 < rhs.1
            }
            .prefix(limit)
            .map(\.0)
    }

    static func isExecutableLeaf(
        role: String?,
        title: String?,
        hasSubmenu: Bool,
        supportsExecution: Bool
    ) -> Bool {
        role == kAXMenuItemRole
            && !(title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            && !hasSubmenu
            && supportsExecution
    }

    static func preferredExecutionAction(in actions: [String]) -> String? {
        if actions.contains(kAXPickAction) {
            return kAXPickAction
        }
        return actions.contains(kAXPressAction) ? kAXPressAction : nil
    }

    static func isSystemAppleMenu(role: String?, title: String?, identifier: String?) -> Bool {
        role == kAXMenuBarItemRole
            && title == "Apple"
            && (identifier?.isEmpty ?? true)
    }

    static func shortcutCharacterLabel(_ character: String?) -> String? {
        guard let character = character?.trimmingCharacters(in: .whitespacesAndNewlines),
              !character.isEmpty
        else {
            return nil
        }

        switch character {
        case "\u{F700}": return "↑"
        case "\u{F701}": return "↓"
        case "\u{F702}": return "←"
        case "\u{F703}": return "→"
        default:
            if let scalar = character.unicodeScalars.first,
               character.unicodeScalars.count == 1,
               (0xF704...0xF726).contains(scalar.value) {
                return "F\(scalar.value - 0xF703)"
            }
            guard !character.unicodeScalars.contains(where: {
                (0xE000...0xF8FF).contains($0.value)
            }) else {
                return nil
            }
            return character.uppercased()
        }
    }

    fileprivate static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive], locale: nil)
    }
}

actor ApplicationMenuSession {
    private let processID: pid_t
    private var locatorsByID: [UUID: MenuItemLocator] = [:]

    init(processID: pid_t) {
        self.processID = processID
    }

    func scan() async -> [ApplicationMenuCommand] {
        locatorsByID.removeAll()

        let application = AXUIElementCreateApplication(processID)
        AccessibilityService.setMessagingTimeout(application)

        guard let menuBar = AccessibilityService.element(application, kAXMenuBarAttribute) else {
            return []
        }

        var commands: [ApplicationMenuCommand] = []
        var stack = AccessibilityService.elements(menuBar, kAXChildrenAttribute)
            .enumerated()
            .filter { _, element in
                let attrs = AccessibilityService.multipleAttributes(
                    element,
                    names: [kAXRoleAttribute, kAXTitleAttribute, kAXIdentifierAttribute]
                )
                return !ApplicationMenuSearch.isSystemAppleMenu(
                    role: attrs[kAXRoleAttribute] as? String,
                    title: attrs[kAXTitleAttribute] as? String,
                    identifier: attrs[kAXIdentifierAttribute] as? String
                )
            }
            .reversed()
            .map {
                PendingElement(
                    element: $0.element,
                    path: [],
                    childIndexes: [$0.offset],
                    depth: 0
                )
            }
        var visited = Set<AXElementRef>()
        var visitedCount = 0

        while let pending = stack.popLast(),
              visitedCount < Self.maxVisitedElements,
              commands.count < Self.maxCommands {
            guard !Task.isCancelled else { break }

            guard visited.insert(AXElementRef(pending.element)).inserted else {
                continue
            }
            visitedCount += 1
            if visitedCount.isMultiple(of: 32) {
                await Task.yield()
                guard !Task.isCancelled else { break }
            }

            let attrs = AccessibilityService.multipleAttributes(pending.element, names: Self.menuScanAttributes)
            let role = attrs[kAXRoleAttribute] as? String
            let title = attrs[kAXTitleAttribute] as? String
            let children = attrs[kAXChildrenAttribute] as? [AXUIElement] ?? []

            let hasSubmenu = role == kAXMenuItemRole && !children.isEmpty && children.contains { child in
                let childRole = AccessibilityService.string(child, kAXRoleAttribute)
                return childRole == kAXMenuRole || childRole == kAXMenuItemRole
            }

            if role == kAXMenuItemRole,
               !hasSubmenu,
               let title,
               !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let executionAction = ApplicationMenuSearch.preferredExecutionAction(
                    in: AccessibilityService.actionNames(of: pending.element)
                )
                if executionAction != nil {
                    let id = UUID()
                    locatorsByID[id] = MenuItemLocator(
                        childIndexes: pending.childIndexes,
                        path: pending.path,
                        title: title
                    )
                    let enabled = (attrs[kAXEnabledAttribute] as? NSNumber)?.boolValue ?? true
                    commands.append(
                        ApplicationMenuCommand(
                            id: id,
                            title: title,
                            path: pending.path,
                            isEnabled: enabled,
                            shortcut: Self.shortcutLabel(from: attrs),
                            order: commands.count
                        )
                    )
                }
            }

            guard pending.depth < Self.maxTraversalDepth else {
                continue
            }

            var childPath = pending.path
            if let title,
               !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               role == kAXMenuBarItemRole || (role == kAXMenuItemRole && hasSubmenu) {
                childPath.append(title)
            }

            for (index, child) in children.enumerated().reversed() {
                stack.append(
                    PendingElement(
                        element: child,
                        path: childPath,
                        childIndexes: pending.childIndexes + [index],
                        depth: pending.depth + 1
                    )
                )
            }
        }

        return commands
    }

    func perform(commandID: UUID) -> Bool {
        let application = AXUIElementCreateApplication(processID)
        AccessibilityService.setMessagingTimeout(application)

        guard let locator = locatorsByID[commandID],
              let menuBar = AccessibilityService.element(application, kAXMenuBarAttribute)
        else {
            return false
        }

        let targetElement: AXUIElement?
        if let indexed = element(at: locator.childIndexes, from: menuBar),
           AccessibilityService.string(indexed, kAXTitleAttribute) == locator.title {
            targetElement = indexed
        } else {
            // Fallback for dynamic menus (e.g. Recent Files, Tabs) whose indices shifted since scan.
            targetElement = findElement(path: locator.path, title: locator.title, in: menuBar)
        }

        guard let targetElement,
              let action = ApplicationMenuSearch.preferredExecutionAction(
                  in: AccessibilityService.actionNames(of: targetElement)
              )
        else {
            return false
        }

        return AXUIElementPerformAction(targetElement, action as CFString) == .success
    }

    func clear() {
        locatorsByID.removeAll()
    }

    private func element(at childIndexes: [Int], from root: AXUIElement) -> AXUIElement? {
        var element = root
        for index in childIndexes {
            let children = AccessibilityService.elements(element, kAXChildrenAttribute)
            guard children.indices.contains(index) else {
                return nil
            }
            element = children[index]
        }
        return element
    }

    private func findElement(path: [String], title: String, in menuBar: AXUIElement) -> AXUIElement? {
        var currentContainer = menuBar
        for segment in path {
            let children = AccessibilityService.elements(currentContainer, kAXChildrenAttribute)
            guard let matched = children.first(where: {
                AccessibilityService.string($0, kAXTitleAttribute) == segment
            }) else {
                return nil
            }
            // Descend through intermediate AXMenu container if present.
            if let submenu = AccessibilityService.elements(matched, kAXChildrenAttribute).first(where: {
                AccessibilityService.string($0, kAXRoleAttribute) == kAXMenuRole
            }) {
                currentContainer = submenu
            } else {
                currentContainer = matched
            }
        }

        return AccessibilityService.elements(currentContainer, kAXChildrenAttribute).first {
            AccessibilityService.string($0, kAXRoleAttribute) == kAXMenuItemRole
                && AccessibilityService.string($0, kAXTitleAttribute) == title
        }
    }

    private static func shortcutLabel(from attrs: [String: AnyObject]) -> String? {
        let character = attrs[kAXMenuItemCmdCharAttribute] as? String
        let key: String?
        if let charLabel = ApplicationMenuSearch.shortcutCharacterLabel(character) {
            key = charLabel
        } else if let glyph = (attrs[kAXMenuItemCmdGlyphAttribute] as? NSNumber)?.intValue,
                  let glyphLabel = Self.glyphLabel(glyph) {
            key = glyphLabel
        } else if let virtualKey = (attrs[kAXMenuItemCmdVirtualKeyAttribute] as? NSNumber)?.intValue {
            key = KeyCatalog.displayName(forKeyCode: virtualKey)
        } else {
            key = nil
        }

        guard let key else { return nil }

        let modifiers = (attrs[kAXMenuItemCmdModifiersAttribute] as? NSNumber)?.intValue ?? 0
        var label = ""
        if modifiers & 4 != 0 { label += "⌃" }
        if modifiers & 2 != 0 { label += "⌥" }
        if modifiers & 1 != 0 { label += "⇧" }
        if modifiers & 8 == 0 { label += "⌘" }
        return label + key
    }

    private struct PendingElement {
        let element: AXUIElement
        let path: [String]
        let childIndexes: [Int]
        let depth: Int
    }

    private struct MenuItemLocator {
        let childIndexes: [Int]
        let path: [String]
        let title: String
    }

    private static let menuScanAttributes = [
        kAXRoleAttribute,
        kAXTitleAttribute,
        kAXEnabledAttribute,
        kAXChildrenAttribute,
        kAXMenuItemCmdCharAttribute,
        kAXMenuItemCmdGlyphAttribute,
        kAXMenuItemCmdVirtualKeyAttribute,
        kAXMenuItemCmdModifiersAttribute
    ]

    private static func glyphLabel(_ glyph: Int) -> String? {
        switch glyph {
        case 0x04, 0x0B, 0x0C, 0x0D: "↩"
        case 0x09: "Space"
        case 0x0A: "⌦"
        case 0x17: "⌫"
        case 0x1B: "Esc"
        case 0x62: "Page Up"
        case 0x64: "←"
        case 0x65: "→"
        case 0x68: "↑"
        case 0x6A: "↓"
        case 0x6B: "Page Down"
        case 0x6F...0x7A: "F\(glyph - 0x6E)"
        default: nil
        }
    }

    private static let maxVisitedElements = 4_000
    private static let maxTraversalDepth = 16
    private static let maxCommands = 2_000
}
