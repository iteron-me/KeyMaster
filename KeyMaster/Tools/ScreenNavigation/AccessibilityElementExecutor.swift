import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

enum AccessibilityElementExecutor {
    private static let executionQueue = DispatchQueue(
        label: "app.keymaster.ScreenNavigationExecutor",
        qos: .userInteractive
    )

    static func execute(_ element: ScreenNavigationElement) {
        executionQueue.async {
            AccessibilityService.ensureSystemWideTimeout()
            AccessibilityService.setMessagingTimeout(element.element)

            if element.supportsPress,
               AXUIElementPerformAction(element.element, kAXPressAction as CFString) == .success {
                return
            }

            if element.prefersFocus,
               AXUIElementSetAttributeValue(
                   element.element,
                   kAXFocusedAttribute as CFString,
                   kCFBooleanTrue
               ) == .success {
                return
            }

            clickCenter(of: element.frame)
        }
    }

    private static func clickCenter(of frame: CGRect) {
        let point = CGPoint(x: frame.midX, y: frame.midY)
        let source = CGEventSource(stateID: .privateState)

        postMouseEvent(.leftMouseDown, at: point, source: source)
        postMouseEvent(.leftMouseUp, at: point, source: source)
    }

    private static func postMouseEvent(
        _ type: CGEventType,
        at point: CGPoint,
        source: CGEventSource?
    ) {
        guard let event = CGEvent(
            mouseEventSource: source,
            mouseType: type,
            mouseCursorPosition: point,
            mouseButton: .left
        ) else {
            return
        }

        event.setIntegerValueField(.eventSourceUserData, value: KeyboardEventEngine.syntheticEventMarker)
        event.post(tap: .cghidEventTap)
    }
}
