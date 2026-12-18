import AppKit
import CoreGraphics
import Foundation
import Synchronization

enum ScreenNavigationKeyInput {
    case escape
    case backspace
    case letter(String)
    case upArrow
    case downArrow
}

final class ScreenNavigationKeyboardMonitor: @unchecked Sendable {
    enum Mode {
        case full
        case escapeOnly
    }

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var suppressedKeyCodes: Set<Int> = []
    private var mode: Mode = .full
    private var handleKeyInput: (@MainActor (ScreenNavigationKeyInput) -> Void)?
    private let sessionToken = Mutex<UInt64>(0)

    deinit {
        stop()
    }

    var isRunning: Bool {
        eventTap != nil
    }

    func start(
        mode: Mode = .full,
        handleKeyInput: @escaping @MainActor (ScreenNavigationKeyInput) -> Void
    ) {
        stop()
        sessionToken.withLock { $0 &+= 1 }
        self.mode = mode
        self.handleKeyInput = handleKeyInput

        let eventMask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)

        eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(eventMask),
            callback: ScreenNavigationKeyboardMonitor.eventCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )

        guard let eventTap else {
            self.handleKeyInput = nil
            return
        }

        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)

        if let runLoopSource {
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            CGEvent.tapEnable(tap: eventTap, enable: true)
        }
    }

    func stop() {
        sessionToken.withLock { $0 &+= 1 }

        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            CFMachPortInvalidate(eventTap)
        }

        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }

        eventTap = nil
        runLoopSource = nil
        suppressedKeyCodes = []
        handleKeyInput = nil
    }

    private static let eventCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else {
            return Unmanaged.passUnretained(event)
        }

        let monitor = Unmanaged<ScreenNavigationKeyboardMonitor>.fromOpaque(userInfo).takeUnretainedValue()
        return monitor.handle(type: type, event: event)
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if event.getIntegerValueField(.eventSourceUserData) == KeyboardEventEngine.syntheticEventMarker {
            return Unmanaged.passUnretained(event)
        }

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            suppressedKeyCodes.removeAll()
            if let eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }

            return Unmanaged.passUnretained(event)
        }

        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))

        if type == .keyUp {
            if suppressedKeyCodes.remove(keyCode) != nil {
                return nil
            }

            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown,
              let input = input(from: event, keyCode: keyCode)
        else {
            return Unmanaged.passUnretained(event)
        }

        let token = sessionToken.withLock { $0 }
        Task { @MainActor [weak self, handleKeyInput] in
            guard let self, self.sessionToken.withLock({ $0 }) == token else {
                return
            }
            handleKeyInput?(input)
        }

        if input.allowsForegroundDelivery {
            return Unmanaged.passUnretained(event)
        }

        suppressedKeyCodes.insert(keyCode)
        return nil
    }

    private func input(from event: CGEvent, keyCode: Int) -> ScreenNavigationKeyInput? {
        if keyCode == Self.escapeKeyCode {
            return .escape
        }

        guard mode == .full, hasOnlyShiftOrNoModifier(event.flags) else {
            return nil
        }

        if keyCode == Self.backspaceKeyCode {
            return .backspace
        }

        if keyCode == Self.upArrowKeyCode {
            return .upArrow
        }

        if keyCode == Self.downArrowKeyCode {
            return .downArrow
        }

        if let nsEvent = NSEvent(cgEvent: event),
           let character = nsEvent.charactersIgnoringModifiers?.uppercased().first,
           character >= "A",
           character <= "Z" {
            return .letter(String(character))
        }

        // Fallback to physical ANSI letter keyCode so hint selection works on non-Latin layouts.
        if let letter = Self.ansiLetterByKeyCode[keyCode] {
            return .letter(letter)
        }

        return nil
    }

    private func hasOnlyShiftOrNoModifier(_ flags: CGEventFlags) -> Bool {
        flags.intersection([.maskControl, .maskAlternate, .maskCommand]).isEmpty
    }

    private static let ansiLetterByKeyCode: [Int: String] = [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H",
        34: "I", 38: "J", 40: "K", 37: "L", 46: "M", 45: "N", 31: "O", 35: "P",
        12: "Q", 15: "R", 1: "S", 17: "T", 32: "U", 9: "V", 13: "W", 7: "X",
        16: "Y", 6: "Z"
    ]

    private static let escapeKeyCode = 53
    private static let backspaceKeyCode = 51
    private static let upArrowKeyCode = 126
    private static let downArrowKeyCode = 125
}

private extension ScreenNavigationKeyInput {
    var allowsForegroundDelivery: Bool {
        switch self {
        case .upArrow, .downArrow:
            true
        case .escape, .backspace, .letter:
            false
        }
    }
}
