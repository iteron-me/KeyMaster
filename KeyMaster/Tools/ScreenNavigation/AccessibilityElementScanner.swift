import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

final class AccessibilityElementScanner: Sendable {
    private let permissionService: PermissionService
    private let ownProcessID = ProcessInfo.processInfo.processIdentifier

    init(permissionService: PermissionService = PermissionService()) {
        self.permissionService = permissionService
    }

    /// Scans the frontmost inspectable application's accessibility tree off the main thread.
    func scanFrontmostApplication() async -> ScreenNavigationScanResult {
        guard permissionService.currentStatus().isAccessibilityTrusted else {
            return .permissionRequired
        }

        let targetInfo: (pid: pid_t, displayBounds: [CGRect])? = await MainActor.run {
            guard let app = AccessibilityService.frontmostInspectableApplication(
                excludingProcessID: ownProcessID,
                minimumWindowSize: Self.minimumWindowSize
            ) else {
                return nil
            }
            return (app.processIdentifier, DisplayGeometry.allQuartzBounds())
        }

        guard let targetInfo else {
            return .noFrontmostApplication
        }

        let pid = targetInfo.pid
        let displayBounds = targetInfo.displayBounds

        let detached = Task.detached(priority: .userInitiated) {
            Self.scan(processID: pid, displayBounds: displayBounds)
        }
        return await withTaskCancellationHandler {
            await detached.value
        } onCancel: {
            detached.cancel()
        }
    }

    private static func scan(processID: pid_t, displayBounds: [CGRect]) -> ScreenNavigationScanResult {
        let appElement = AXUIElementCreateApplication(processID)
        AccessibilityService.setMessagingTimeout(appElement)

        let roots = rootElements(from: appElement)
        guard !roots.isEmpty else {
            return .noCandidates
        }

        let candidates = scanCandidates(from: roots, displayBounds: displayBounds)
        let filtered = filteredOverlappingCandidates(candidates)
            .sorted(by: visualOrder)
            .prefix(maxCandidates)

        let elements = Array(filtered)
        return elements.isEmpty ? .noCandidates : .success(processID: processID, elements: elements)
    }

    private static func rootElements(from appElement: AXUIElement) -> [AXUIElement] {
        var roots: [AXUIElement] = []
        var seen = Set<AXElementRef>()

        if let focusedWindow = AccessibilityService.element(appElement, kAXFocusedWindowAttribute) {
            seen.insert(AXElementRef(focusedWindow))
            roots.append(focusedWindow)
        }

        for window in AccessibilityService.elements(appElement, kAXWindowsAttribute) {
            if seen.insert(AXElementRef(window)).inserted {
                roots.append(window)
            }
        }

        return roots
    }

    private static func scanCandidates(
        from roots: [AXUIElement],
        displayBounds: [CGRect]
    ) -> [ScreenNavigationElement] {
        var candidates: [ScreenNavigationElement] = []
        var queue = roots.map { root in
            QueuedElement(element: root, depth: 0, windowFrame: AccessibilityService.frame(of: root))
        }
        var queueHead = 0
        var visited = Set<AXElementRef>()
        var visitedCount = 0

        while queueHead < queue.count,
              visitedCount < maxVisitedElements,
              candidates.count < maxRawCandidates,
              !Task.isCancelled {
            let item = queue[queueHead]
            queueHead += 1

            guard visited.insert(AXElementRef(item.element)).inserted else {
                continue
            }
            visitedCount += 1

            let attrs = AccessibilityService.multipleAttributes(item.element, names: scanAttributes)

            // Skip hidden subtrees completely without enqueuing their children.
            if let hidden = (attrs[kAXHiddenAttribute] as? NSNumber)?.boolValue, hidden {
                continue
            }

            if let candidate = candidate(
                from: item.element,
                attributes: attrs,
                windowFrame: item.windowFrame,
                displayBounds: displayBounds
            ) {
                candidates.append(candidate)
            }

            guard item.depth < maxTraversalDepth else {
                continue
            }

            let nextDepth = item.depth + 1
            if let children = attrs[kAXChildrenAttribute] as? [AXUIElement] {
                for child in children {
                    queue.append(QueuedElement(element: child, depth: nextDepth, windowFrame: item.windowFrame))
                }
            }
            if let contents = attrs[kAXContentsAttribute] as? [AXUIElement] {
                for content in contents {
                    queue.append(QueuedElement(element: content, depth: nextDepth, windowFrame: item.windowFrame))
                }
            }
        }

        return candidates
    }

    private static func candidate(
        from element: AXUIElement,
        attributes: [String: AnyObject],
        windowFrame: CGRect?,
        displayBounds: [CGRect]
    ) -> ScreenNavigationElement? {
        guard let role = attributes[kAXRoleAttribute] as? String else {
            return nil
        }

        if let enabled = (attributes[kAXEnabledAttribute] as? NSNumber)?.boolValue, !enabled {
            return nil
        }
        if let hidden = (attributes[kAXHiddenAttribute] as? NSNumber)?.boolValue, hidden {
            return nil
        }

        guard let origin = AccessibilityService.point(from: attributes[kAXPositionAttribute]),
              let size = AccessibilityService.size(from: attributes[kAXSizeAttribute])
        else {
            return nil
        }
        let frame = CGRect(origin: origin, size: size)

        guard isUsable(frame, role: role, windowFrame: windowFrame, displayBounds: displayBounds) else {
            return nil
        }

        guard !structuralContainerRoles.contains(role) else {
            return nil
        }

        let actions = AccessibilityService.actionNames(of: element)
        let supportsPress = actions.contains(kAXPressAction)
        let prefersFocus = focusRoles.contains(role)
        let hasExplicitRole = actionableRoles.contains(role)
        guard hasExplicitRole || supportsPress || prefersFocus else {
            return nil
        }

        return ScreenNavigationElement(
            role: role,
            title: nil,
            frame: frame,
            supportsPress: supportsPress,
            prefersFocus: prefersFocus,
            element: element
        )
    }

    private static func isUsable(
        _ frame: CGRect,
        role: String,
        windowFrame: CGRect?,
        displayBounds: [CGRect]
    ) -> Bool {
        guard frame.width >= minimumElementSize,
              frame.height >= minimumElementSize,
              frame.isFinite
        else {
            return false
        }

        if isOversizedTextTarget(frame, role: role, windowFrame: windowFrame) {
            return false
        }

        return displayBounds.contains { !$0.intersection(frame).isNull }
    }

    private static func isOversizedTextTarget(
        _ frame: CGRect,
        role: String,
        windowFrame: CGRect?
    ) -> Bool {
        guard largeTextTargetRoles.contains(role),
              let windowFrame,
              windowFrame.width > 0,
              windowFrame.height > 0
        else {
            return false
        }

        let widthRatio = frame.width / windowFrame.width
        let heightRatio = frame.height / windowFrame.height
        let areaRatio = area(of: frame) / area(of: windowFrame)
        return areaRatio > 0.28 || (widthRatio > 0.55 && heightRatio > 0.35)
    }

    private static func filteredOverlappingCandidates(
        _ candidates: [ScreenNavigationElement]
    ) -> [ScreenNavigationElement] {
        var accepted: [ScreenNavigationElement] = []

        for candidate in candidates.sorted(by: preferredOverlapOrder) {
            if accepted.contains(where: { isNearDuplicate($0.frame, candidate.frame) }) {
                continue
            }
            accepted.append(candidate)
        }

        return accepted
    }

    private static func preferredOverlapOrder(
        _ lhs: ScreenNavigationElement,
        _ rhs: ScreenNavigationElement
    ) -> Bool {
        let lhsBucket = Int((area(of: lhs.frame) / 24).rounded(.down))
        let rhsBucket = Int((area(of: rhs.frame) / 24).rounded(.down))
        if lhsBucket != rhsBucket {
            return lhsBucket < rhsBucket
        }
        return visualOrder(lhs, rhs)
    }

    private static func visualOrder(
        _ lhs: ScreenNavigationElement,
        _ rhs: ScreenNavigationElement
    ) -> Bool {
        let lhsRow = Int((lhs.frame.minY / 12).rounded(.down))
        let rhsRow = Int((rhs.frame.minY / 12).rounded(.down))
        if lhsRow != rhsRow {
            return lhsRow < rhsRow
        }
        if lhs.frame.minX != rhs.frame.minX {
            return lhs.frame.minX < rhs.frame.minX
        }
        if lhs.frame.minY != rhs.frame.minY {
            return lhs.frame.minY < rhs.frame.minY
        }
        return lhs.frame.width < rhs.frame.width
    }

    private static func isNearDuplicate(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        let intersection = lhs.intersection(rhs)
        guard !intersection.isNull else { return false }

        let smallerArea = min(area(of: lhs), area(of: rhs))
        guard smallerArea > 0 else { return false }

        let overlapRatio = area(of: intersection) / smallerArea
        let centerDistance = hypot(lhs.midX - rhs.midX, lhs.midY - rhs.midY)
        return overlapRatio > 0.72 && centerDistance < 14
    }

    private static func area(of rect: CGRect) -> CGFloat {
        rect.width * rect.height
    }

    private struct QueuedElement {
        let element: AXUIElement
        let depth: Int
        let windowFrame: CGRect?
    }

    private static let scanAttributes = [
        kAXRoleAttribute,
        kAXEnabledAttribute,
        kAXHiddenAttribute,
        kAXPositionAttribute,
        kAXSizeAttribute,
        kAXChildrenAttribute,
        kAXContentsAttribute
    ]

    private static let structuralContainerRoles: Set<String> = [
        kAXWindowRole,
        kAXScrollAreaRole,
        kAXSplitGroupRole,
        kAXToolbarRole,
        kAXSheetRole,
        kAXDrawerRole,
        kAXSplitterRole,
        kAXScrollBarRole
    ]

    private static let actionableRoles: Set<String> = [
        kAXButtonRole,
        kAXCheckBoxRole,
        kAXRadioButtonRole,
        kAXPopUpButtonRole,
        kAXMenuButtonRole,
        kAXMenuItemRole,
        kAXDisclosureTriangleRole,
        kAXTabGroupRole,
        "AXLink",
        "AXTab"
    ]

    private static let focusRoles: Set<String> = [
        kAXTextFieldRole,
        kAXTextAreaRole,
        kAXComboBoxRole,
        "AXSearchField"
    ]

    private static let largeTextTargetRoles: Set<String> = [
        kAXTextAreaRole,
        "AXWebArea"
    ]

    private static let minimumElementSize: CGFloat = 10
    private static let minimumWindowSize: CGFloat = 40
    private static let maxVisitedElements = 1_200
    private static let maxRawCandidates = 240
    private static let maxCandidates = 120
    private static let maxTraversalDepth = 14
}

private extension CGRect {
    var isFinite: Bool {
        origin.x.isFinite && origin.y.isFinite && size.width.isFinite && size.height.isFinite
    }
}
