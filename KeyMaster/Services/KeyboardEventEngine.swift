import CoreGraphics
import Foundation
import Synchronization

protocol KeyboardEngineControlling: AnyObject, Sendable {
    var isRunning: Bool { get }
    func start(rules: [KeyRule])
    func updateRules(_ rules: [KeyRule])
    func stop()
}

final class KeyboardEventEngine: KeyboardEngineControlling, @unchecked Sendable {
    static let syntheticEventMarker: Int64 = 0x4B46_4D50

    private struct RuntimeState {
        var compiledRules: [ShortcutKey: KeyRule] = [:]
        var suppressedKeyCodes: Set<Int> = []
        var isRunning = false
    }

    private struct TapHandle: @unchecked Sendable {
        let tap: CFMachPort
        let runLoop: CFRunLoop
        let source: CFRunLoopSource
    }

    private let onTrigger: @Sendable (KeyRule) -> Void
    private let state = Mutex(RuntimeState())
    private let lifecycleLock = NSLock()
    private var tapHandle: TapHandle?

    init(
        onTrigger: @escaping @Sendable (KeyRule) -> Void = { rule in
            Task { @MainActor in
                ActionDispatcher.shared.perform(rule)
            }
        }
    ) {
        self.onTrigger = onTrigger
    }

    deinit {
        stop()
    }

    var isRunning: Bool {
        state.withLock { $0.isRunning }
    }

    func start(rules: [KeyRule]) {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }

        let compiled = Self.compile(rules)
        if tapHandle != nil {
            state.withLock { $0.compiledRules = compiled }
            return
        }

        state.withLock {
            $0.compiledRules = compiled
            $0.suppressedKeyCodes.removeAll()
        }

        let ready = DispatchSemaphore(value: 0)
        var createdHandle: TapHandle?

        let thread = Thread { [weak self] in
            guard let self else {
                ready.signal()
                return
            }

            let eventMask = (1 << CGEventType.keyDown.rawValue)
                | (1 << CGEventType.keyUp.rawValue)

            guard let eventTap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: CGEventMask(eventMask),
                callback: KeyboardEventEngine.eventCallback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            ) else {
                ready.signal()
                return
            }

            guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0) else {
                CFMachPortInvalidate(eventTap)
                ready.signal()
                return
            }

            let runLoop = CFRunLoopGetCurrent()!
            CFRunLoopAddSource(runLoop, source, .commonModes)
            CGEvent.tapEnable(tap: eventTap, enable: true)

            createdHandle = TapHandle(tap: eventTap, runLoop: runLoop, source: source)
            ready.signal()

            CFRunLoopRun()

            CGEvent.tapEnable(tap: eventTap, enable: false)
            CFRunLoopRemoveSource(runLoop, source, .commonModes)
            CFMachPortInvalidate(eventTap)
        }
        thread.name = "app.keymaster.KeyboardEventEngine"
        thread.qualityOfService = .userInteractive
        thread.start()

        ready.wait()

        tapHandle = createdHandle
        state.withLock { $0.isRunning = createdHandle != nil }
    }

    func updateRules(_ rules: [KeyRule]) {
        let compiled = Self.compile(rules)
        state.withLock { $0.compiledRules = compiled }
    }

    func stop() {
        lifecycleLock.lock()
        let handle = tapHandle
        tapHandle = nil
        lifecycleLock.unlock()

        if let handle {
            CGEvent.tapEnable(tap: handle.tap, enable: false)
            CFMachPortInvalidate(handle.tap)
            CFRunLoopStop(handle.runLoop)
        }

        state.withLock {
            $0.compiledRules.removeAll()
            $0.suppressedKeyCodes.removeAll()
            $0.isRunning = false
        }
    }

    private static func compile(_ rules: [KeyRule]) -> [ShortcutKey: KeyRule] {
        Dictionary(
            rules
                .filter(\.isEnabled)
                .map { ($0.trigger.shortcutKey, $0) },
            uniquingKeysWith: { _, newValue in newValue }
        )
    }

    private static let eventCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else {
            return Unmanaged.passUnretained(event)
        }

        let engine = Unmanaged<KeyboardEventEngine>.fromOpaque(userInfo).takeUnretainedValue()
        return engine.handle(type: type, event: event)
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticEventMarker {
            return Unmanaged.passUnretained(event)
        }

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            state.withLock { $0.suppressedKeyCodes.removeAll() }
            lifecycleLock.lock()
            let tap = tapHandle?.tap
            lifecycleLock.unlock()
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))

        if type == .keyUp {
            let wasSuppressed = state.withLock { $0.suppressedKeyCodes.remove(keyCode) != nil }
            return wasSuppressed ? nil : Unmanaged.passUnretained(event)
        }

        guard type == .keyDown else {
            return Unmanaged.passUnretained(event)
        }

        let shortcutKey = ShortcutKey(
            modifierMask: Self.modifierMask(from: event.flags),
            keyCode: keyCode
        )
        let isAutoRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        let matchedRule: KeyRule? = state.withLock { runtime in
            guard let rule = runtime.compiledRules[shortcutKey] else {
                return nil
            }
            runtime.suppressedKeyCodes.insert(keyCode)
            return rule
        }

        guard let rule = matchedRule else {
            return Unmanaged.passUnretained(event)
        }

        guard !isAutoRepeat || rule.action.allowsRepeat else {
            return nil
        }

        onTrigger(rule)
        return nil
    }

    private static func modifierMask(from flags: CGEventFlags) -> ModifierMask {
        var mask: ModifierMask = []
        if flags.contains(.maskControl) { mask.insert(.control) }
        if flags.contains(.maskAlternate) { mask.insert(.option) }
        if flags.contains(.maskShift) { mask.insert(.shift) }
        if flags.contains(.maskCommand) { mask.insert(.command) }
        return mask
    }
}
