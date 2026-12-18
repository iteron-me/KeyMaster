import Foundation
import OSLog

private let appStateLogger = Logger(subsystem: "app.keymaster.mac", category: "AppState")

@MainActor
final class AppState: ObservableObject {
    @Published private(set) var activeModifiers: Set<ModifierKey> = []
    @Published private(set) var activeModifierKeyCodes: Set<Int> = []
    @Published private(set) var rules: [KeyRule] = [] {
        didSet {
            rebuildRuleIndex()
        }
    }
    @Published private(set) var installedApps: [InstalledApp] = []
    @Published private(set) var actionHistory = KeyActionHistory()
    @Published private(set) var isEngineRunning = false
    @Published private(set) var permissionStatus = PermissionStatus()

    private let permissionService: any PermissionChecking
    private let keyboardEngine: any KeyboardEngineControlling
    private let modifierLayerMonitor: any ModifierMonitoring
    private let ruleStore: KeyRuleStore
    private let appDiscovery: @Sendable () -> [InstalledApp]
    private var rulesByShortcut: [ShortcutKey: KeyRule] = [:]
    private var rulesByKeyCode: [Int: [KeyRule]] = [:]
    private var installedAppsReloadTask: Task<Void, Never>?
    private var isReloadingInstalledApps = false
    private var needsForcedAppsReload = false
    private var lastInstalledAppsLoadAt: Date?
    private var shortcutCaptureTokens: Set<UUID> = []
    private var rulesVersion: UInt64 = 0
    private var syncedRulesVersion: UInt64?

    private static let installedAppsRefreshInterval: TimeInterval = 60

    init(
        ruleStore: KeyRuleStore = FileKeyRuleStore(),
        permissionService: any PermissionChecking = PermissionService(),
        keyboardEngine: any KeyboardEngineControlling = KeyboardEventEngine(),
        modifierLayerMonitor: any ModifierMonitoring = ModifierLayerMonitor(),
        appDiscovery: @escaping @Sendable () -> [InstalledApp] = {
            AppDiscoveryService().installedApps()
        },
        loadsInstalledAppsOnInit: Bool = true
    ) {
        self.ruleStore = ruleStore
        self.permissionService = permissionService
        self.keyboardEngine = keyboardEngine
        self.modifierLayerMonitor = modifierLayerMonitor
        self.appDiscovery = appDiscovery
        loadPersistedRules()
        loadActionHistory()
        refreshPermissions()

        if loadsInstalledAppsOnInit {
            reloadInstalledApps()
        }
    }

    deinit {
        installedAppsReloadTask?.cancel()
        keyboardEngine.stop()
        Task { @MainActor [modifierLayerMonitor] in
            modifierLayerMonitor.stop()
        }
    }

    func setPanelVisible(_ isVisible: Bool) {
        if isVisible {
            guard !modifierLayerMonitor.isRunning else { return }
            modifierLayerMonitor.start { [weak self] snapshot in
                self?.setActiveModifierSnapshot(snapshot)
            }
        } else {
            modifierLayerMonitor.stop()
            setActiveModifierSnapshot(ModifierSnapshot(modifiers: [], keyCodes: []))
        }
    }

    func rule(for key: KeyboardKey, modifiers: Set<ModifierKey>) -> KeyRule? {
        rulesByShortcut[ShortcutKey(modifiers: modifiers, keyCode: key.keyCode)]
    }

    func rule(for trigger: KeyTrigger) -> KeyRule? {
        rulesByShortcut[trigger.shortcutKey]
    }

    func rules(for key: KeyboardKey) -> [KeyRule] {
        rulesByKeyCode[key.keyCode] ?? []
    }

    func hasRules(for key: KeyboardKey) -> Bool {
        !(rulesByKeyCode[key.keyCode] ?? []).isEmpty
    }

    func visibleRules(for key: KeyboardKey) -> [KeyRule] {
        if activeModifiers.isEmpty {
            return rules(for: key)
        }

        return rule(for: key, modifiers: activeModifiers).map { [$0] } ?? []
    }

    func saveRule(for key: KeyboardKey, modifiers: Set<ModifierKey>, action: KeyAction) {
        saveRule(trigger: trigger(for: key, modifiers: modifiers), action: action)
    }

    func saveRule(trigger: KeyTrigger, action: KeyAction) {
        recordHistory(for: action)

        let key = trigger.shortcutKey
        var updatedRules = rules
        if let index = updatedRules.firstIndex(where: { $0.trigger.shortcutKey == key }) {
            updatedRules[index].trigger = trigger
            updatedRules[index].name = trigger.displayTitle
            updatedRules[index].action = action
            updatedRules[index].updatedAt = Date()
            let keptID = updatedRules[index].id
            updatedRules.removeAll { $0.trigger.shortcutKey == key && $0.id != keptID }
        } else {
            updatedRules.append(
                KeyRule(
                    name: trigger.displayTitle,
                    trigger: trigger,
                    action: action
                )
            )
        }

        rules = updatedRules
        rulesVersion &+= 1
        persistRules()
        syncKeyboardEngine()
    }

    @discardableResult
    func beginShortcutCapture() -> UUID {
        let token = UUID()
        let wasEmpty = shortcutCaptureTokens.isEmpty
        shortcutCaptureTokens.insert(token)
        if wasEmpty {
            syncKeyboardEngine()
        }
        return token
    }

    func endShortcutCapture(_ token: UUID) {
        guard shortcutCaptureTokens.remove(token) != nil else {
            return
        }
        if shortcutCaptureTokens.isEmpty {
            syncKeyboardEngine()
        }
    }

    func deleteRule(for key: KeyboardKey, modifiers: Set<ModifierKey>) {
        let shortcutKey = ShortcutKey(modifiers: modifiers, keyCode: key.keyCode)
        rules.removeAll { $0.trigger.shortcutKey == shortcutKey }
        rulesVersion &+= 1
        persistRules()
        syncKeyboardEngine()
    }

    func deleteRule(_ rule: KeyRule) {
        rules.removeAll { $0.id == rule.id }
        rulesVersion &+= 1
        persistRules()
        syncKeyboardEngine()
    }

    func deleteWebHistoryItem(_ item: WebActionHistoryItem) {
        var updatedHistory = actionHistory
        guard updatedHistory.delete(item) else {
            return
        }

        actionHistory = updatedHistory
        persistActionHistory()
    }

    func deleteCommandHistoryItem(_ item: CommandActionHistoryItem) {
        var updatedHistory = actionHistory
        guard updatedHistory.delete(item) else {
            return
        }

        actionHistory = updatedHistory
        persistActionHistory()
    }

    func setActiveModifiers(_ modifiers: Set<ModifierKey>) {
        if activeModifiers != modifiers {
            activeModifiers = modifiers
        }
        if !activeModifierKeyCodes.isEmpty {
            activeModifierKeyCodes = []
        }
    }

    func setActiveModifierSnapshot(_ snapshot: ModifierSnapshot) {
        if activeModifiers != snapshot.modifiers {
            activeModifiers = snapshot.modifiers
        }
        if activeModifierKeyCodes != snapshot.keyCodes {
            activeModifierKeyCodes = snapshot.keyCodes
        }
    }

    func reloadInstalledApps(force: Bool = false) {
        let isStale = lastInstalledAppsLoadAt.map {
            Date().timeIntervalSince($0) >= Self.installedAppsRefreshInterval
        } ?? true

        guard force || isStale else {
            return
        }

        if isReloadingInstalledApps {
            if force {
                needsForcedAppsReload = true
            }
            return
        }

        isReloadingInstalledApps = true
        needsForcedAppsReload = false
        let appDiscovery = appDiscovery

        installedAppsReloadTask = Task.detached(priority: .utility) { [weak self] in
            let apps = appDiscovery()
            let wasCancelled = Task.isCancelled

            await MainActor.run {
                guard let self else {
                    return
                }

                self.installedAppsReloadTask = nil
                self.isReloadingInstalledApps = false

                if !wasCancelled {
                    if self.installedApps != apps {
                        self.installedApps = apps
                    }
                    self.lastInstalledAppsLoadAt = Date()
                }

                if self.needsForcedAppsReload {
                    self.needsForcedAppsReload = false
                    self.reloadInstalledApps(force: true)
                }
            }
        }
    }

    func refreshPermissions() {
        let latest = permissionService.currentStatus()
        if permissionStatus != latest {
            permissionStatus = latest
        }
        syncKeyboardEngine()
    }

    func requestAccessibilityPermission() {
        permissionService.requestAccessibilityPermission()
        PermissionService.openAccessibilitySettings()
    }

    func requestInputMonitoringPermission() {
        permissionService.requestListenEventPermission()
        PermissionService.openInputMonitoringSettings()
    }

    func configurationSnapshot() -> KeyMasterConfiguration {
        KeyMasterConfiguration(
            rules: rules,
            actionHistory: actionHistory
        )
    }

    func replaceConfiguration(with configuration: KeyMasterConfiguration) throws {
        let previousRules = rules
        let previousActionHistory = actionHistory
        let (importedRules, _) = Self.normalizeRules(configuration.makeRules())
        let (importedHistory, _) = Self.normalizeActionHistory(configuration.actionHistory, for: importedRules)

        do {
            try ruleStore.saveRules(importedRules)
        } catch {
            let replacementError = ConfigurationReplacementError.persistenceFailed(
                reason: error.localizedDescription
            )
            appStateLogger.error("\(replacementError.localizedDescription, privacy: .public)")
            throw replacementError
        }

        do {
            try ruleStore.saveActionHistory(importedHistory)
        } catch {
            do {
                try ruleStore.saveRules(previousRules)
                try ruleStore.saveActionHistory(previousActionHistory)
            } catch {
                let replacementError = ConfigurationReplacementError.rollbackFailed
                appStateLogger.error("\(replacementError.localizedDescription, privacy: .public)")
                throw replacementError
            }

            let replacementError = ConfigurationReplacementError.persistenceFailed(
                reason: error.localizedDescription
            )
            appStateLogger.error("\(replacementError.localizedDescription, privacy: .public)")
            throw replacementError
        }

        rules = importedRules
        rulesVersion &+= 1
        actionHistory = importedHistory
        syncKeyboardEngine()
    }

    private func syncKeyboardEngine() {
        let shouldRun = permissionStatus.canRunShortcutEngine
            && shortcutCaptureTokens.isEmpty
            && rules.contains(where: \.isEnabled)

        guard shouldRun else {
            if keyboardEngine.isRunning {
                keyboardEngine.stop()
            }
            syncedRulesVersion = nil
            if isEngineRunning {
                isEngineRunning = false
            }
            return
        }

        if keyboardEngine.isRunning {
            if syncedRulesVersion != rulesVersion {
                keyboardEngine.updateRules(rules)
                syncedRulesVersion = rulesVersion
            }
        } else {
            keyboardEngine.start(rules: rules)
            syncedRulesVersion = keyboardEngine.isRunning ? rulesVersion : nil
        }

        let running = keyboardEngine.isRunning
        if isEngineRunning != running {
            isEngineRunning = running
        }
    }

    private func loadPersistedRules() {
        do {
            let (normalized, didMigrateRules) = Self.normalizeRules(try ruleStore.loadRules())
            rules = normalized
            rulesVersion &+= 1
            if didMigrateRules {
                persistRules()
            }
        } catch {
            rules = []
            appStateLogger.error("Failed to load persisted rules: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func loadActionHistory() {
        do {
            let (normalizedHistory, didChange) = Self.normalizeActionHistory(
                try ruleStore.loadActionHistory(),
                for: rules
            )
            actionHistory = normalizedHistory

            if didChange {
                try ruleStore.saveActionHistory(normalizedHistory)
            }
        } catch {
            actionHistory = KeyActionHistory()
            appStateLogger.error("Failed to load action history: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func normalizeRules(_ rawRules: [KeyRule]) -> (rules: [KeyRule], didMigrate: Bool) {
        var didMigrate = false
        var deduplicated: [KeyRule] = []
        var indexByShortcut: [ShortcutKey: Int] = [:]

        for var rule in rawRules {
            rule.name = rule.trigger.displayTitle
            if rule.action.isLegacyLockScreenCommand {
                rule.action = .lockScreen
                rule.updatedAt = Date()
                didMigrate = true
            }

            let key = rule.trigger.shortcutKey
            if let existingIndex = indexByShortcut[key] {
                deduplicated[existingIndex] = rule
                didMigrate = true
            } else {
                indexByShortcut[key] = deduplicated.count
                deduplicated.append(rule)
            }
        }

        return (deduplicated, didMigrate)
    }

    private static func normalizeActionHistory(
        _ history: KeyActionHistory,
        for rules: [KeyRule]
    ) -> (history: KeyActionHistory, didChange: Bool) {
        var normalized = history
        var didChange = false

        for rule in rules {
            if normalized.ensureRecorded(rule.action) {
                didChange = true
            }
        }

        if normalized.removeLegacyCommandPresets() {
            didChange = true
        }

        return (normalized, didChange)
    }

    private func persistRules() {
        do {
            try ruleStore.saveRules(rules)
        } catch {
            appStateLogger.error("Failed to persist rules: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func recordHistory(for action: KeyAction) {
        var updatedHistory = actionHistory
        guard updatedHistory.record(action) else {
            return
        }

        actionHistory = updatedHistory
        persistActionHistory()
    }

    private func persistActionHistory() {
        do {
            try ruleStore.saveActionHistory(actionHistory)
        } catch {
            appStateLogger.error("Failed to persist action history: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func trigger(for key: KeyboardKey, modifiers: Set<ModifierKey>) -> KeyTrigger {
        KeyTrigger(
            modifiers: modifiers,
            keyCode: key.keyCode,
            keyDisplayName: key.label
        )
    }

    private func rebuildRuleIndex() {
        rulesByShortcut = Dictionary(
            rules.map { ($0.trigger.shortcutKey, $0) },
            uniquingKeysWith: { _, newValue in newValue }
        )
        rulesByKeyCode = Dictionary(grouping: rules.sorted { lhs, rhs in
            if lhs.trigger.modifiers.count != rhs.trigger.modifiers.count {
                return lhs.trigger.modifiers.count < rhs.trigger.modifiers.count
            }

            return lhs.updatedAt > rhs.updatedAt
        }) { rule in
            rule.trigger.keyCode
        }
    }
}

private enum ConfigurationReplacementError: LocalizedError {
    case persistenceFailed(reason: String)
    case rollbackFailed

    var errorDescription: String? {
        switch self {
        case .persistenceFailed(let reason):
            L10n.string("The imported configuration could not be saved. Your current configuration was kept. \(reason)")
        case .rollbackFailed:
            L10n.string("The import failed and KeyMaster could not restore the previous configuration on disk. Reopen KeyMaster and review your saved rules.")
        }
    }
}

private extension KeyAction {
    var isLegacyLockScreenCommand: Bool {
        guard case .runCommand(let name, let command) = self else {
            return false
        }

        return CommandActionHistoryItem(name: name, command: command).isLegacyLockScreenPreset
    }
}
