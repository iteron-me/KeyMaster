import AppKit
import ApplicationServices
import Foundation

enum WindowManagementOperation: String, CaseIterable, Identifiable {
    case leftHalf
    case rightHalf
    case fill
    case center
    case nextDisplay
    case restore

    static let toolID = "window.management"
    static let configurationKey = "operation"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .leftHalf: L10n.string("Left Half")
        case .rightHalf: L10n.string("Right Half")
        case .fill: L10n.string("Fill")
        case .center: L10n.string("Center")
        case .nextDisplay: L10n.string("Next Display")
        case .restore: L10n.string("Restore")
        }
    }

    var systemImage: String {
        switch self {
        case .leftHalf: "rectangle.lefthalf.filled"
        case .rightHalf: "rectangle.righthalf.filled"
        case .fill: "rectangle.inset.filled"
        case .center: "rectangle.center.inset.filled"
        case .nextDisplay: "rectangle.on.rectangle"
        case .restore: "arrow.uturn.backward"
        }
    }

    var invocation: ToolInvocation {
        ToolInvocation(
            toolID: Self.toolID,
            displayName: title,
            configuration: ToolConfigurationPayload(
                values: [Self.configurationKey: .string(rawValue)]
            )
        )
    }

    init?(invocation: ToolInvocation) {
        guard invocation.toolID == Self.toolID,
              case .string(let rawValue) = invocation.configuration.values[Self.configurationKey]
        else {
            return nil
        }
        self.init(rawValue: rawValue)
    }
}

struct WindowManagementTool: KeyMasterTool {
    let id = WindowManagementOperation.toolID
    var title: String { L10n.string("Window Management") }
    var subtitle: String { L10n.string("Move and resize the focused window") }
    let systemImage = "rectangle.split.2x1"
    let menuPlacement: ToolMenuPlacement = .hidden
    let isSelectableInKeyPicker = false

    var defaultInvocation: ToolInvocation {
        WindowManagementOperation.leftHalf.invocation
    }

    func localizedDisplayName(for invocation: ToolInvocation) -> String {
        WindowManagementOperation(invocation: invocation)?.title ?? title
    }

    @MainActor
    func run(_ invocation: ToolInvocation) async throws {
        guard let operation = WindowManagementOperation(invocation: invocation) else {
            return
        }
        WindowManagementExecutor.shared.perform(operation)
    }
}

enum WindowManagementGeometry {
    static func frame(
        for operation: WindowManagementOperation,
        windowFrame: CGRect,
        visibleFrame: CGRect
    ) -> CGRect? {
        switch operation {
        case .leftHalf:
            CGRect(
                x: visibleFrame.minX,
                y: visibleFrame.minY,
                width: visibleFrame.width / 2,
                height: visibleFrame.height
            )
        case .rightHalf:
            CGRect(
                x: visibleFrame.midX,
                y: visibleFrame.minY,
                width: visibleFrame.width / 2,
                height: visibleFrame.height
            )
        case .fill:
            visibleFrame
        case .center:
            clamped(
                CGRect(
                    x: visibleFrame.midX - min(windowFrame.width, visibleFrame.width) / 2,
                    y: visibleFrame.midY - min(windowFrame.height, visibleFrame.height) / 2,
                    width: min(windowFrame.width, visibleFrame.width),
                    height: min(windowFrame.height, visibleFrame.height)
                ),
                inside: visibleFrame
            )
        case .nextDisplay, .restore:
            nil
        }
    }

    static func movedFrame(
        _ windowFrame: CGRect,
        from sourceFrame: CGRect,
        to destinationFrame: CGRect
    ) -> CGRect {
        let width = min(windowFrame.width, destinationFrame.width)
        let height = min(windowFrame.height, destinationFrame.height)
        let sourceTravelX = max(sourceFrame.width - windowFrame.width, 0)
        let sourceTravelY = max(sourceFrame.height - windowFrame.height, 0)
        let xRatio = sourceTravelX > 0 ? (windowFrame.minX - sourceFrame.minX) / sourceTravelX : 0.5
        let yRatio = sourceTravelY > 0 ? (windowFrame.minY - sourceFrame.minY) / sourceTravelY : 0.5
        let destinationTravelX = max(destinationFrame.width - width, 0)
        let destinationTravelY = max(destinationFrame.height - height, 0)

        return clamped(
            CGRect(
                x: destinationFrame.minX + destinationTravelX * xRatio,
                y: destinationFrame.minY + destinationTravelY * yRatio,
                width: width,
                height: height
            ),
            inside: destinationFrame
        )
    }

    private static func clamped(_ frame: CGRect, inside bounds: CGRect) -> CGRect {
        CGRect(
            x: min(max(frame.minX, bounds.minX), bounds.maxX - frame.width),
            y: min(max(frame.minY, bounds.minY), bounds.maxY - frame.height),
            width: frame.width,
            height: frame.height
        )
    }
}

@MainActor
final class WindowManagementExecutor {
    static let shared = WindowManagementExecutor()

    private var restoreFrames: [WindowIdentity: CGRect] = [:]
    private var restoreOrder: [WindowIdentity] = []
    private static let maxRestoreEntries = 64

    func perform(_ operation: WindowManagementOperation) {
        guard PermissionService().currentStatus().isAccessibilityTrusted,
              let app = AccessibilityService.frontmostInspectableApplication(minimumWindowSize: 1)
        else {
            return
        }

        let processID = app.processIdentifier
        let screens = Self.screenDescriptors()

        Task { [weak self] in
            let target = await Task.detached(priority: .userInitiated) {
                Self.readFocusedWindow(processID: processID)
            }.value
            guard let self, let target else { return }
            await self.apply(operation, to: target, screens: screens)
        }
    }

    private func apply(
        _ operation: WindowManagementOperation,
        to target: FocusedWindow,
        screens: [ScreenDescriptor]
    ) async {
        let identity = WindowIdentity(processID: target.processID, element: target.element)
        if operation == .restore {
            guard let frame = restoreFrames[identity] else { return }
            let element = target.element.element
            let applied = await Task.detached(priority: .userInitiated) {
                AccessibilityService.setFrame(element, to: frame)
            }.value
            if applied {
                restoreFrames.removeValue(forKey: identity)
                restoreOrder.removeAll { $0 == identity }
            }
            return
        }

        guard let sourceScreen = Self.screenContaining(quartzRect: target.frame, in: screens) else {
            return
        }

        let destinationFrame: CGRect?
        if operation == .nextDisplay {
            guard let destinationScreen = Self.nextScreen(after: sourceScreen, in: screens) else {
                return
            }
            destinationFrame = WindowManagementGeometry.movedFrame(
                target.frame,
                from: sourceScreen.visibleQuartzBounds,
                to: destinationScreen.visibleQuartzBounds
            )
        } else {
            destinationFrame = WindowManagementGeometry.frame(
                for: operation,
                windowFrame: target.frame,
                visibleFrame: sourceScreen.visibleQuartzBounds
            )
        }

        guard let destinationFrame else {
            return
        }

        let element = target.element.element
        let applied = await Task.detached(priority: .userInitiated) {
            AccessibilityService.setFrame(element, to: destinationFrame)
        }.value

        if applied, restoreFrames[identity] == nil {
            if restoreOrder.count >= Self.maxRestoreEntries {
                let oldest = restoreOrder.removeFirst()
                restoreFrames.removeValue(forKey: oldest)
            }
            restoreFrames[identity] = target.frame
            restoreOrder.append(identity)
        }
    }

    private nonisolated static func readFocusedWindow(processID: pid_t) -> FocusedWindow? {
        let appElement = AXUIElementCreateApplication(processID)
        AccessibilityService.setMessagingTimeout(appElement)
        let window = AccessibilityService.element(appElement, kAXFocusedWindowAttribute)
            ?? AccessibilityService.element(appElement, kAXMainWindowAttribute)
        guard let window,
              let frame = AccessibilityService.frame(of: window),
              frame.width > 0,
              frame.height > 0
        else {
            return nil
        }
        return FocusedWindow(processID: processID, element: AXElementRef(window), frame: frame)
    }

    private static func screenDescriptors() -> [ScreenDescriptor] {
        NSScreen.screens.enumerated().map { index, screen in
            ScreenDescriptor(
                index: index,
                quartzBounds: DisplayGeometry.quartzBounds(for: screen),
                visibleQuartzBounds: DisplayGeometry.visibleQuartzBounds(for: screen)
            )
        }
    }

    private static func screenContaining(
        quartzRect: CGRect,
        in screens: [ScreenDescriptor]
    ) -> ScreenDescriptor? {
        let center = CGPoint(x: quartzRect.midX, y: quartzRect.midY)
        if let containing = screens.first(where: { $0.quartzBounds.contains(center) }) {
            return containing
        }
        return screens.max { lhs, rhs in
            let lhsInter = lhs.quartzBounds.intersection(quartzRect)
            let rhsInter = rhs.quartzBounds.intersection(quartzRect)
            let lhsArea = lhsInter.isNull ? 0 : lhsInter.width * lhsInter.height
            let rhsArea = rhsInter.isNull ? 0 : rhsInter.width * rhsInter.height
            return lhsArea < rhsArea
        } ?? screens.first
    }

    private static func nextScreen(
        after current: ScreenDescriptor,
        in screens: [ScreenDescriptor]
    ) -> ScreenDescriptor? {
        let sorted = screens.sorted { lhs, rhs in
            if lhs.quartzBounds.minX == rhs.quartzBounds.minX {
                return lhs.quartzBounds.minY < rhs.quartzBounds.minY
            }
            return lhs.quartzBounds.minX < rhs.quartzBounds.minX
        }

        guard sorted.count > 1,
              let index = sorted.firstIndex(where: { $0.index == current.index })
        else {
            return nil
        }
        return sorted[(index + 1) % sorted.count]
    }
}

private struct ScreenDescriptor: Sendable {
    let index: Int
    let quartzBounds: CGRect
    let visibleQuartzBounds: CGRect
}

private struct FocusedWindow: Sendable {
    let processID: pid_t
    let element: AXElementRef
    let frame: CGRect
}

private struct WindowIdentity: Hashable {
    let processID: pid_t
    let element: AXElementRef
}
