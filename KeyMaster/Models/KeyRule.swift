import Foundation

struct KeyRule: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var trigger: KeyTrigger
    var action: KeyAction
    var isEnabled = true
    var createdAt = Date()
    var updatedAt = Date()
}

struct KeyTrigger: Codable, Equatable, Hashable, Sendable {
    var modifiers: Set<ModifierKey>
    var keyCode: Int
    var keyDisplayName: String

    var shortcutKey: ShortcutKey {
        ShortcutKey(modifiers: modifiers, keyCode: keyCode)
    }

    init(
        modifiers: Set<ModifierKey>,
        keyCode: Int,
        keyDisplayName: String
    ) {
        self.modifiers = modifiers
        self.keyCode = keyCode
        self.keyDisplayName = keyDisplayName
    }

    var keyStroke: KeyStroke {
        KeyStroke(
            modifiers: modifiers,
            keyCode: keyCode,
            keyDisplayName: keyDisplayName
        )
    }

    var displayTitle: String {
        keyStroke.displayTitle
    }

    private enum CodingKeys: String, CodingKey {
        case modifiers
        case keyCode
        case keyDisplayName
        case launcherKeyCode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        keyCode = try container.decode(Int.self, forKey: .keyCode)
        keyDisplayName = try container.decodeIfPresent(String.self, forKey: .keyDisplayName)
            ?? KeyCatalog.displayName(forKeyCode: keyCode)

        if let modifiers = try container.decodeIfPresent([ModifierKey].self, forKey: .modifiers) {
            self.modifiers = Set(modifiers)
            return
        }

        let launcherKeyCode = try container.decode(Int.self, forKey: .launcherKeyCode)
        modifiers = ModifierKey.key(forLegacyKeyCode: launcherKeyCode).map { [$0] } ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(modifiers.sortedForDisplay, forKey: .modifiers)
        try container.encode(keyCode, forKey: .keyCode)
        try container.encode(keyDisplayName, forKey: .keyDisplayName)
    }
}

struct KeyStroke: Codable, Equatable, Hashable, Sendable {
    var modifiers: Set<ModifierKey>
    var keyCode: Int
    var keyDisplayName: String

    init(
        modifiers: Set<ModifierKey>,
        keyCode: Int,
        keyDisplayName: String
    ) {
        self.modifiers = modifiers
        self.keyCode = keyCode
        self.keyDisplayName = keyDisplayName
    }

    var displayTitle: String {
        let keyLabel = KeyCatalog.compactDisplayName(forKeyCode: keyCode, fallback: keyDisplayName)
        let modifierSymbols = modifiers.displaySymbols

        if modifierSymbols.isEmpty {
            return keyLabel
        }

        return "\(modifierSymbols) \(keyLabel)"
    }

    private enum CodingKeys: String, CodingKey {
        case modifiers
        case keyCode
        case keyDisplayName
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        modifiers = Set(try container.decodeIfPresent([ModifierKey].self, forKey: .modifiers) ?? [])
        keyCode = try container.decode(Int.self, forKey: .keyCode)
        keyDisplayName = try container.decodeIfPresent(String.self, forKey: .keyDisplayName)
            ?? KeyCatalog.displayName(forKeyCode: keyCode)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(modifiers.sortedForDisplay, forKey: .modifiers)
        try container.encode(keyCode, forKey: .keyCode)
        try container.encode(keyDisplayName, forKey: .keyDisplayName)
    }
}

enum ModifierKey: String, CaseIterable, Codable, Identifiable, Sendable {
    case control
    case option
    case command
    case shift

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .control: "Control"
        case .option: "Option"
        case .command: "Command"
        case .shift: "Shift"
        }
    }

    var shortSymbol: String {
        switch self {
        case .control: "⌃"
        case .option: "⌥"
        case .command: "⌘"
        case .shift: "⇧"
        }
    }

    fileprivate var displayOrder: Int {
        switch self {
        case .control: 0
        case .option: 1
        case .shift: 2
        case .command: 3
        }
    }

    static func key(forLegacyKeyCode keyCode: Int) -> ModifierKey? {
        switch keyCode {
        case 55, 54:
            .command
        case 59, 62:
            .control
        case 58, 61:
            .option
        case 56, 60:
            .shift
        default:
            nil
        }
    }
}

struct ModifierMask: OptionSet, Hashable, Sendable {
    let rawValue: UInt8

    static let control = ModifierMask(rawValue: 1 << 0)
    static let option = ModifierMask(rawValue: 1 << 1)
    static let shift = ModifierMask(rawValue: 1 << 2)
    static let command = ModifierMask(rawValue: 1 << 3)

    init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    init(modifiers: Set<ModifierKey>) {
        var mask: ModifierMask = []
        if modifiers.contains(.control) { mask.insert(.control) }
        if modifiers.contains(.option) { mask.insert(.option) }
        if modifiers.contains(.shift) { mask.insert(.shift) }
        if modifiers.contains(.command) { mask.insert(.command) }
        self = mask
    }
}

struct ShortcutKey: Hashable, Sendable {
    let rawValue: UInt32

    init(modifierMask: ModifierMask, keyCode: Int) {
        self.rawValue = (UInt32(modifierMask.rawValue) << 16) | UInt32(keyCode & 0xFFFF)
    }

    init(modifiers: Set<ModifierKey>, keyCode: Int) {
        self.init(modifierMask: ModifierMask(modifiers: modifiers), keyCode: keyCode)
    }
}

enum KeyAction: Codable, Equatable, Sendable {
    case openApp(bundleIdentifier: String, displayName: String)
    case openURL(name: String, url: String)
    case runCommand(name: String, command: String)
    case runTool(ToolInvocation)
    case sendKeyStroke(KeyStroke)
    case lockScreen

    static var lockScreenDisplayTitle: String { L10n.string("Lock Screen") }

    var displayTitle: String {
        switch self {
        case .openApp(_, let displayName):
            displayName
        case .openURL(let name, _):
            name
        case .runCommand(let name, _):
            name
        case .runTool(let invocation):
            invocation.localizedDisplayName
        case .sendKeyStroke(let keyStroke):
            keyStroke.displayTitle
        case .lockScreen:
            Self.lockScreenDisplayTitle
        }
    }

    var kind: ActionKind {
        switch self {
        case .openApp:
            .app
        case .openURL:
            .url
        case .runCommand, .runTool:
            .command
        case .sendKeyStroke:
            .mapping
        case .lockScreen:
            .command
        }
    }

    var allowsRepeat: Bool {
        switch self {
        case .sendKeyStroke:
            true
        case .openApp, .openURL, .runCommand, .runTool, .lockScreen:
            false
        }
    }
}

enum ActionKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case app
    case url
    case command
    case mapping

    var id: String { rawValue }

    var title: String {
        switch self {
        case .app: L10n.string("App")
        case .url: L10n.string("Web")
        case .command: L10n.string("Tools")
        case .mapping: L10n.string("Key Mapping")
        }
    }

    var systemImage: String {
        switch self {
        case .app: "macwindow"
        case .url: "globe"
        case .command: "terminal.fill"
        case .mapping: "keyboard"
        }
    }
}

struct KeyActionHistory: Codable, Equatable, Sendable {
    var webItems: [WebActionHistoryItem] = []
    var commandItems: [CommandActionHistoryItem] = []

    mutating func record(_ action: KeyAction) -> Bool {
        let previous = self

        switch action {
        case .openApp, .runTool, .sendKeyStroke, .lockScreen:
            break
        case .openURL(let name, let url):
            let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedURL.isEmpty else { break }
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let item = WebActionHistoryItem(
                name: trimmedName.isEmpty ? trimmedURL : trimmedName,
                url: trimmedURL
            )
            upsert(item, in: &webItems)
        case .runCommand(let name, let command):
            let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedCommand.isEmpty else { break }
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let item = CommandActionHistoryItem(
                name: trimmedName.isEmpty ? trimmedCommand : trimmedName,
                command: trimmedCommand
            )
            upsert(item, in: &commandItems)
        }

        return self != previous
    }

    /// Appends missing rule actions to the end without scrambling existing recency order.
    mutating func ensureRecorded(_ action: KeyAction) -> Bool {
        switch action {
        case .openApp, .runTool, .sendKeyStroke, .lockScreen:
            return false
        case .openURL(let name, let url):
            let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedURL.isEmpty else { return false }
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let item = WebActionHistoryItem(
                name: trimmedName.isEmpty ? trimmedURL : trimmedName,
                url: trimmedURL
            )
            guard !webItems.contains(item), webItems.count < Self.maximumItemsPerKind else {
                return false
            }
            webItems.append(item)
            return true
        case .runCommand(let name, let command):
            let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedCommand.isEmpty else { return false }
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let item = CommandActionHistoryItem(
                name: trimmedName.isEmpty ? trimmedCommand : trimmedName,
                command: trimmedCommand
            )
            guard !commandItems.contains(item), commandItems.count < Self.maximumItemsPerKind else {
                return false
            }
            commandItems.append(item)
            return true
        }
    }

    mutating func delete(_ item: WebActionHistoryItem) -> Bool {
        delete(item, from: &webItems)
    }

    mutating func delete(_ item: CommandActionHistoryItem) -> Bool {
        delete(item, from: &commandItems)
    }

    mutating func removeLegacyCommandPresets() -> Bool {
        let previousCount = commandItems.count
        commandItems.removeAll(where: \.isLegacyLockScreenPreset)
        return commandItems.count != previousCount
    }

    private func upsert<Item: Equatable>(_ item: Item, in items: inout [Item]) {
        items.removeAll { $0 == item }
        items.insert(item, at: 0)

        if items.count > Self.maximumItemsPerKind {
            items.removeLast(items.count - Self.maximumItemsPerKind)
        }
    }

    private func delete<Item: Equatable>(_ item: Item, from items: inout [Item]) -> Bool {
        let previousCount = items.count
        items.removeAll { $0 == item }
        return items.count != previousCount
    }

    private static let maximumItemsPerKind = 30
}

struct WebActionHistoryItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    var name: String
    var url: String

    var id: String {
        "\(name)|\(url)"
    }
}

struct CommandActionHistoryItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    var name: String
    var command: String

    var id: String {
        "\(name)|\(command)"
    }

    var isLegacyLockScreenPreset: Bool {
        name == Self.lockScreenName && command == Self.legacyLockScreenCommand
    }

    static let lockScreenName = "Lock Screen"
    static let legacyLockScreenCommand = "'/System/Library/CoreServices/Menu Extras/User.menu/Contents/Resources/CGSession' -suspend"
}

extension Set where Element == ModifierKey {
    var sortedForDisplay: [ModifierKey] {
        sorted { lhs, rhs in
            lhs.displayOrder < rhs.displayOrder
        }
    }

    var displayTitle: String {
        sortedForDisplay.map(\.displayName).joined(separator: " + ")
    }

    var displaySymbols: String {
        sortedForDisplay.map(\.shortSymbol).joined(separator: " ")
    }
}
