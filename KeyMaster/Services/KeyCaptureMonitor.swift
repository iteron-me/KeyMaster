import AppKit

@MainActor
protocol ModifierMonitoring: AnyObject, Sendable {
    var isRunning: Bool { get }
    func start(onChange: @escaping @MainActor (ModifierSnapshot) -> Void)
    func stop()
}

@MainActor
final class ModifierLayerMonitor: ModifierMonitoring {
    private nonisolated(unsafe) var localMonitor: Any?
    private nonisolated(unsafe) var globalMonitor: Any?

    deinit {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
        }
    }

    var isRunning: Bool {
        localMonitor != nil || globalMonitor != nil
    }

    func start(onChange: @escaping @MainActor (ModifierSnapshot) -> Void) {
        stop()

        // Emit current modifier flags immediately so held keys show on panel open.
        onChange(Self.snapshot(from: NSEvent.modifierFlags))

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard self?.isRunning == true else { return event }
            onChange(Self.snapshot(from: event.modifierFlags))
            return event
        }

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let flags = event.modifierFlags
            MainActor.assumeIsolated {
                guard self?.isRunning == true else { return }
                onChange(Self.snapshot(from: flags))
            }
        }
    }

    func stop() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }

        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
    }

    private static func snapshot(from flags: NSEvent.ModifierFlags) -> ModifierSnapshot {
        ModifierSnapshot(
            modifiers: modifiers(from: flags),
            keyCodes: modifierKeyCodes(from: flags)
        )
    }

    nonisolated static func modifiers(from flags: NSEvent.ModifierFlags) -> Set<ModifierKey> {
        var modifiers: Set<ModifierKey> = []

        if flags.contains(.control) {
            modifiers.insert(.control)
        }
        if flags.contains(.option) {
            modifiers.insert(.option)
        }
        if flags.contains(.shift) {
            modifiers.insert(.shift)
        }
        if flags.contains(.command) {
            modifiers.insert(.command)
        }

        return modifiers
    }

    private static func modifierKeyCodes(from flags: NSEvent.ModifierFlags) -> Set<Int> {
        let rawFlags = flags.rawValue
        var keyCodes: Set<Int> = []

        if rawFlags & Self.leftControlMask != 0 { keyCodes.insert(59) }
        if rawFlags & Self.rightControlMask != 0 { keyCodes.insert(62) }
        if rawFlags & Self.leftShiftMask != 0 { keyCodes.insert(56) }
        if rawFlags & Self.rightShiftMask != 0 { keyCodes.insert(60) }
        if rawFlags & Self.leftCommandMask != 0 { keyCodes.insert(55) }
        if rawFlags & Self.rightCommandMask != 0 { keyCodes.insert(54) }
        if rawFlags & Self.leftOptionMask != 0 { keyCodes.insert(58) }
        if rawFlags & Self.rightOptionMask != 0 { keyCodes.insert(61) }

        return keyCodes
    }

    private static let leftControlMask = UInt(0x0000_0001)
    private static let leftShiftMask = UInt(0x0000_0002)
    private static let rightShiftMask = UInt(0x0000_0004)
    private static let leftCommandMask = UInt(0x0000_0008)
    private static let rightCommandMask = UInt(0x0000_0010)
    private static let leftOptionMask = UInt(0x0000_0020)
    private static let rightOptionMask = UInt(0x0000_0040)
    private static let rightControlMask = UInt(0x0000_2000)
}

struct ModifierSnapshot: Equatable {
    var modifiers: Set<ModifierKey>
    var keyCodes: Set<Int>
}
