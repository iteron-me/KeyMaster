import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Proper `CFEqual` + `CFHash` hashable wrapper around `AXUIElement`.
struct AXElementRef: Hashable, @unchecked Sendable {
    let element: AXUIElement

    init(_ element: AXUIElement) {
        self.element = element
    }

    static func == (lhs: AXElementRef, rhs: AXElementRef) -> Bool {
        CFEqual(lhs.element, rhs.element)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(CFHash(element))
    }
}

enum AccessibilityService {
    static let defaultMessagingTimeout: Float = 0.75

    private static let systemWideTimeoutConfigured: Void = {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), defaultMessagingTimeout)
    }()

    /// Ensures the process-wide default AX IPC timeout is set once on the system-wide element
    /// so child `AXUIElement` instances never fall back to the 6-second macOS default.
    static func ensureSystemWideTimeout() {
        _ = systemWideTimeoutConfigured
    }

    static func setMessagingTimeout(_ element: AXUIElement, seconds: Float = defaultMessagingTimeout) {
        ensureSystemWideTimeout()
        AXUIElementSetMessagingTimeout(element, seconds)
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        ensureSystemWideTimeout()
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        guard status == .success else { return nil }
        return value
    }

    /// Fetches multiple AX attributes in a single Mach IPC round-trip.
    static func multipleAttributes(
        _ element: AXUIElement,
        names: [String]
    ) -> [String: AnyObject] {
        ensureSystemWideTimeout()
        guard !names.isEmpty else { return [:] }
        var values: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(
            element,
            names as CFArray,
            [],
            &values
        )
        guard status == .success, let array = values as? [AnyObject] else {
            return [:]
        }

        var result: [String: AnyObject] = [:]
        result.reserveCapacity(names.count)
        let count = min(names.count, array.count)
        for index in 0..<count {
            let value = array[index]
            // AXValue with type .axError indicates a missing/unsupported attribute slot.
            if CFGetTypeID(value) == AXValueGetTypeID() {
                let axValue = value as! AXValue
                if AXValueGetType(axValue) == .axError {
                    continue
                }
            }
            if !(value is NSNull) {
                result[names[index]] = value
            }
        }
        return result
    }

    static func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(element, name),
              CFGetTypeID(value) == AXUIElementGetTypeID()
        else {
            return nil
        }
        return (value as! AXUIElement)
    }

    static func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        attribute(element, name) as? [AXUIElement] ?? []
    }

    static func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    static func bool(_ element: AXUIElement, _ name: String) -> Bool? {
        guard let raw = attribute(element, name) else { return nil }
        if let value = raw as? Bool {
            return value
        }
        if let number = raw as? NSNumber {
            return number.boolValue
        }
        return nil
    }

    static func int(_ element: AXUIElement, _ name: String) -> Int? {
        (attribute(element, name) as? NSNumber)?.intValue
    }

    static func point(from value: AnyObject?) -> CGPoint? {
        guard let value,
              CFGetTypeID(value) == AXValueGetTypeID()
        else {
            return nil
        }
        let axValue = value as! AXValue
        guard AXValueGetType(axValue) == .cgPoint else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(axValue, .cgPoint, &point) else { return nil }
        return point
    }

    static func size(from value: AnyObject?) -> CGSize? {
        guard let value,
              CFGetTypeID(value) == AXValueGetTypeID()
        else {
            return nil
        }
        let axValue = value as! AXValue
        guard AXValueGetType(axValue) == .cgSize else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(axValue, .cgSize, &size) else { return nil }
        return size
    }

    static func point(_ element: AXUIElement, _ name: String) -> CGPoint? {
        point(from: attribute(element, name))
    }

    static func size(_ element: AXUIElement, _ name: String) -> CGSize? {
        size(from: attribute(element, name))
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        let attrs = multipleAttributes(element, names: [kAXPositionAttribute, kAXSizeAttribute])
        guard let origin = point(from: attrs[kAXPositionAttribute]),
              let size = size(from: attrs[kAXSizeAttribute])
        else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    static func actionNames(of element: AXUIElement) -> [String] {
        ensureSystemWideTimeout()
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success,
              let actions = names as? [String]
        else {
            return []
        }
        return actions
    }

    /// Moves and resizes a window safely across displays:
    /// sets position -> size -> position so macOS doesn't clamp size to the source display,
    /// and tolerates fixed-size windows where setting position succeeds even if size is rejected.
    @discardableResult
    static func setFrame(_ element: AXUIElement, to frame: CGRect) -> Bool {
        ensureSystemWideTimeout()
        var origin = frame.origin
        var size = frame.size

        guard let positionValue = AXValueCreate(.cgPoint, &origin),
              let sizeValue = AXValueCreate(.cgSize, &size)
        else {
            return false
        }

        let initialMove = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, positionValue)
        let resizeStatus = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
        let finalMove = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, positionValue)

        return initialMove == .success || finalMove == .success || resizeStatus == .success
    }

    static func focusedWindowFrame(for processID: pid_t) -> CGRect? {
        let appElement = AXUIElementCreateApplication(processID)
        setMessagingTimeout(appElement)
        if let focused = element(appElement, kAXFocusedWindowAttribute),
           let rect = frame(of: focused) {
            return rect
        }
        if let main = element(appElement, kAXMainWindowAttribute),
           let rect = frame(of: main) {
            return rect
        }
        return nil
    }

    /// Finds the topmost on-screen non-desktop window owned by an inspectable application.
    @MainActor
    static func frontmostInspectableApplication(
        excludingProcessID ownProcessID: pid_t = ProcessInfo.processInfo.processIdentifier,
        minimumWindowSize: CGFloat = 40
    ) -> NSRunningApplication? {
        if let app = NSWorkspace.shared.frontmostApplication,
           isInspectable(app, excludingProcessID: ownProcessID) {
            return app
        }

        if let app = topmostWindowOwner(excludingProcessID: ownProcessID, minimumWindowSize: minimumWindowSize) {
            return app
        }

        return NSWorkspace.shared.runningApplications.first {
            $0.isActive && isInspectable($0, excludingProcessID: ownProcessID)
        }
    }

    @MainActor
    static func topmostWindowOwner(
        excludingProcessID ownProcessID: pid_t = ProcessInfo.processInfo.processIdentifier,
        minimumWindowSize: CGFloat = 40
    ) -> NSRunningApplication? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windowInfoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        for windowInfo in windowInfoList {
            guard let ownerPID = windowInfo[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID != ownProcessID,
                  let layer = windowInfo[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let alpha = windowInfo[kCGWindowAlpha as String] as? Double,
                  alpha > 0,
                  let bounds = windowInfo[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = bounds["Width"],
                  let height = bounds["Height"],
                  width >= minimumWindowSize,
                  height >= minimumWindowSize,
                  let app = NSRunningApplication(processIdentifier: ownerPID),
                  isInspectable(app, excludingProcessID: ownProcessID)
            else {
                continue
            }

            return app
        }

        return nil
    }

    static func topmostWindowBounds(for processID: pid_t) -> CGRect? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windowInfoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        for windowInfo in windowInfoList {
            guard let ownerPID = windowInfo[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == processID,
                  let layer = windowInfo[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let alpha = windowInfo[kCGWindowAlpha as String] as? Double,
                  alpha > 0,
                  let bounds = windowInfo[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = bounds["X"],
                  let y = bounds["Y"],
                  let width = bounds["Width"],
                  let height = bounds["Height"],
                  width > 0,
                  height > 0
            else {
                continue
            }
            return CGRect(x: x, y: y, width: width, height: height)
        }
        return nil
    }

    @MainActor
    private static func isInspectable(_ app: NSRunningApplication, excludingProcessID ownProcessID: pid_t) -> Bool {
        app.processIdentifier != ownProcessID
            && !app.isTerminated
            && app.activationPolicy != .prohibited
    }
}
