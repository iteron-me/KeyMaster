import AppKit
import CoreGraphics
import CoreServices
import Foundation
import OSLog

private let actionLogger = Logger(subsystem: "app.keymaster.mac", category: "ActionDispatcher")

@MainActor
final class ActionDispatcher {
    static let shared = ActionDispatcher()
    nonisolated private static let fastActionQueue = DispatchQueue(
        label: "app.keymaster.FastActionDispatch",
        qos: .userInteractive
    )

    private let toolRegistry: ToolRegistry

    init(toolRegistry: ToolRegistry = .shared) {
        self.toolRegistry = toolRegistry
    }

    nonisolated static func dispatch(_ rule: KeyRule) {
        switch rule.action {
        case .sendKeyStroke(let keyStroke):
            let sourceModifiers = rule.trigger.modifiers
            fastActionQueue.async {
                KeyStrokeSender.send(keyStroke, sourceModifiers: sourceModifiers)
            }
        case .lockScreen:
            let sourceModifiers = rule.trigger.modifiers
            fastActionQueue.async {
                KeyStrokeSender.send(
                    .systemLockScreen,
                    sourceModifiers: sourceModifiers,
                    restoresSourceModifiers: false
                )
            }
        case .runCommand(_, let command):
            CommandRunner.run(command)
        case .openApp, .openURL, .runTool:
            Task { @MainActor in
                ActionDispatcher.shared.perform(rule)
            }
        }
    }

    func perform(_ rule: KeyRule) {
        switch rule.action {
        case .openApp(let bundleIdentifier, _):
            AppLauncher.open(bundleIdentifier: bundleIdentifier)
        case .openURL(_, let value):
            AppLauncher.openURL(value)
        case .runCommand(_, let command):
            CommandRunner.run(command)
        case .runTool(let invocation):
            Task {
                do {
                    try await toolRegistry.run(invocation)
                } catch {
                    actionLogger.error("Failed to run tool \(invocation.toolID, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
        case .sendKeyStroke(let keyStroke):
            KeyStrokeSender.send(keyStroke, sourceModifiers: rule.trigger.modifiers)
        case .lockScreen:
            KeyStrokeSender.send(.systemLockScreen, sourceModifiers: rule.trigger.modifiers, restoresSourceModifiers: false)
        }
    }
}

extension KeyStroke {
    static let systemLockScreen = KeyStroke(
        modifiers: [.control, .command],
        keyCode: 12,
        keyDisplayName: "Q"
    )
}

enum KeyStrokeSender {
    static func send(
        _ keyStroke: KeyStroke,
        sourceModifiers: Set<ModifierKey>,
        restoresSourceModifiers: Bool = true
    ) {
        let source = CGEventSource(stateID: .privateState)
        let physicalBefore = liveModifiers()
        let activeSourceModifiers = sourceModifiers.intersection(physicalBefore)
        let releasedSourceModifiers = activeSourceModifiers.subtracting(keyStroke.modifiers)
        let pressedTargetModifiers = keyStroke.modifiers.subtracting(activeSourceModifiers)
        var currentModifiers = activeSourceModifiers

        for modifier in releasedSourceModifiers.sortedForDisplay.reversed() {
            currentModifiers.remove(modifier)
            postFlagsChanged(
                keyCode: keyCode(for: modifier),
                flags: cgFlags(for: currentModifiers),
                source: source
            )
        }

        for modifier in pressedTargetModifiers.sortedForDisplay {
            currentModifiers.insert(modifier)
            postFlagsChanged(
                keyCode: keyCode(for: modifier),
                flags: cgFlags(for: currentModifiers),
                source: source
            )
        }

        let targetFlags = cgFlags(for: currentModifiers)
        postKey(keyCode: keyStroke.keyCode, keyDown: true, flags: targetFlags, source: source)
        postKey(keyCode: keyStroke.keyCode, keyDown: false, flags: targetFlags, source: source)

        for modifier in pressedTargetModifiers.sortedForDisplay.reversed() {
            currentModifiers.remove(modifier)
            postFlagsChanged(
                keyCode: keyCode(for: modifier),
                flags: cgFlags(for: currentModifiers),
                source: source
            )
        }

        guard restoresSourceModifiers, !releasedSourceModifiers.isEmpty else {
            return
        }

        // Only restore modifiers that are still physically held to prevent stuck modifier state.
        let stillHeld = liveModifiers()
        for modifier in releasedSourceModifiers.sortedForDisplay where stillHeld.contains(modifier) {
            currentModifiers.insert(modifier)
            postFlagsChanged(
                keyCode: keyCode(for: modifier),
                flags: cgFlags(for: currentModifiers),
                source: source
            )
        }
    }

    private static func postKey(
        keyCode: Int,
        keyDown: Bool,
        flags: CGEventFlags,
        source: CGEventSource?
    ) {
        guard let event = CGEvent(
            keyboardEventSource: source,
            virtualKey: CGKeyCode(keyCode),
            keyDown: keyDown
        ) else {
            return
        }

        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: KeyboardEventEngine.syntheticEventMarker)
        event.post(tap: .cghidEventTap)
    }

    private static func postFlagsChanged(
        keyCode: Int,
        flags: CGEventFlags,
        source: CGEventSource?
    ) {
        guard let event = CGEvent(
            keyboardEventSource: source,
            virtualKey: CGKeyCode(keyCode),
            keyDown: true
        ) else {
            return
        }

        event.type = .flagsChanged
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: KeyboardEventEngine.syntheticEventMarker)
        event.post(tap: .cghidEventTap)
    }

    private static func liveModifiers() -> Set<ModifierKey> {
        let flags = CGEventSource.flagsState(.hidSystemState)
        var modifiers: Set<ModifierKey> = []
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        return modifiers
    }

    private static func keyCode(for modifier: ModifierKey) -> Int {
        switch modifier {
        case .control: 59
        case .option: 58
        case .shift: 56
        case .command: 55
        }
    }

    private static func cgFlags(for modifiers: Set<ModifierKey>) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        return flags
    }
}

@MainActor
private enum AppLauncher {
    static func open(bundleIdentifier: String) {
        guard !bundleIdentifier.isEmpty else {
            return
        }

        if let foregroundApplication = foregroundApplication(bundleIdentifier: bundleIdentifier) {
            _ = foregroundApplication.hide()
            return
        }

        let runningApplication = preferredRunningApplication(bundleIdentifier: bundleIdentifier)
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
            ?? runningApplication?.bundleURL
        else {
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.promptsUserIfNeeded = true
        configuration.allowsRunningApplicationSubstitution = true

        if runningApplication != nil {
            configuration.appleEvent = reopenAppleEvent(bundleIdentifier: bundleIdentifier)
        }

        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { launchedApplication, _ in
            Task { @MainActor in
                let application = launchedApplication
                    ?? preferredRunningApplication(bundleIdentifier: bundleIdentifier)

                if let application {
                    bringToFront(application)
                }
            }
        }
    }

    static func openURL(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return
        }

        let url: URL?
        if let direct = URL(string: trimmed), direct.scheme != nil {
            url = direct
        } else if let withScheme = URL(string: "https://\(trimmed)"), withScheme.host != nil {
            url = withScheme
        } else {
            url = nil
        }

        guard let url else {
            actionLogger.warning("Invalid URL ignored: \(trimmed, privacy: .private)")
            return
        }

        NSWorkspace.shared.open(url)
    }

    private static func foregroundApplication(bundleIdentifier: String) -> NSRunningApplication? {
        if let frontmostApplication = NSWorkspace.shared.frontmostApplication,
           frontmostApplication.bundleIdentifier == bundleIdentifier {
            return frontmostApplication
        }

        return NSRunningApplication.runningApplications(
            withBundleIdentifier: bundleIdentifier
        )
        .first(where: \.isActive)
    }

    private static func preferredRunningApplication(bundleIdentifier: String) -> NSRunningApplication? {
        let runningApplications = NSRunningApplication.runningApplications(
            withBundleIdentifier: bundleIdentifier
        )

        return runningApplications.first(where: \.isActive)
            ?? runningApplications.first(where: { $0.activationPolicy == .regular })
            ?? runningApplications.first
    }

    private static func bringToFront(_ application: NSRunningApplication) {
        _ = application.unhide()
        _ = application.activate(options: [.activateAllWindows])
    }

    private static func reopenAppleEvent(bundleIdentifier: String) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor.appleEvent(
            withEventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEReopenApplication),
            targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundleIdentifier),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        event.setParam(
            NSAppleEventDescriptor(boolean: true),
            forKeyword: AEKeyword(kAEApplicationActivationExpected)
        )
        return event
    }
}

private enum CommandRunner {
    static func run(_ command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return
        }

        Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", trimmed]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { finishedProcess in
                if finishedProcess.terminationStatus != 0 {
                    actionLogger.warning("Command exited with status \(finishedProcess.terminationStatus)")
                }
            }

            do {
                try process.run()
            } catch {
                actionLogger.error("Failed to run command: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
