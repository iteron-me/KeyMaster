import AppKit
import ApplicationServices
import Foundation

struct ActionPaletteCapture {
    let processID: pid_t?
    let text: String?
    let selectionFrame: CGRect?
    let screen: NSScreen
    let errorMessage: String?
}

@MainActor
enum ActionPaletteSelectionReader {
    static func capture() async -> ActionPaletteCapture? {
        guard let fallbackScreen = NSScreen.main ?? NSScreen.screens.first else {
            return nil
        }

        guard let application = AccessibilityService.frontmostInspectableApplication() else {
            return failure(L10n.string("No active app"), on: fallbackScreen)
        }

        let processID = application.processIdentifier
        guard PermissionService().currentStatus().isAccessibilityTrusted else {
            return ActionPaletteCapture(
                processID: processID,
                text: nil,
                selectionFrame: nil,
                screen: fallbackScreen,
                errorMessage: L10n.string("Accessibility required")
            )
        }

        let axResult = await Task.detached(priority: .userInitiated) {
            Self.readAccessibilitySelection(processID: processID)
        }.value

        let screen = axResult.selectionBounds.flatMap { DisplayGeometry.screenContaining(quartzRect: $0) }
            ?? axResult.windowFrame.flatMap { DisplayGeometry.screenContaining(quartzRect: $0) }
            ?? fallbackScreen
        let appKitSelectionFrame = axResult.selectionBounds.map {
            DisplayGeometry.appKitRect(fromQuartzRect: $0, on: screen)
        }

        guard let rawText = axResult.rawText,
              let text = ActionPaletteSupport.selectedText(from: rawText)
        else {
            return ActionPaletteCapture(
                processID: processID,
                text: nil,
                selectionFrame: appKitSelectionFrame,
                screen: screen,
                errorMessage: L10n.string("No selected text")
            )
        }

        return ActionPaletteCapture(
            processID: processID,
            text: text,
            selectionFrame: appKitSelectionFrame,
            screen: screen,
            errorMessage: nil
        )
    }

    private struct AXSelectionResult: Sendable {
        let rawText: String?
        let selectionBounds: CGRect?
        let windowFrame: CGRect?
    }

    private nonisolated static func readAccessibilitySelection(processID: pid_t) -> AXSelectionResult {
        let applicationElement = AXUIElementCreateApplication(processID)
        AccessibilityService.setMessagingTimeout(applicationElement)

        let focusedElement = AccessibilityService.element(applicationElement, kAXFocusedUIElementAttribute)
        let bounds = focusedElement.flatMap(selectionBounds)
        let rawText = focusedElement.flatMap { AccessibilityService.string($0, kAXSelectedTextAttribute) }
        let windowFrame = bounds == nil ? AccessibilityService.focusedWindowFrame(for: processID) : nil

        return AXSelectionResult(
            rawText: rawText,
            selectionBounds: bounds,
            windowFrame: windowFrame
        )
    }

    private static func failure(_ message: String, on screen: NSScreen) -> ActionPaletteCapture {
        ActionPaletteCapture(
            processID: nil,
            text: nil,
            selectionFrame: nil,
            screen: screen,
            errorMessage: message
        )
    }

    private nonisolated static func selectionBounds(of element: AXUIElement) -> CGRect? {
        guard let rangeValue = AccessibilityService.attribute(element, kAXSelectedTextRangeAttribute),
              CFGetTypeID(rangeValue) == AXValueGetTypeID()
        else {
            return nil
        }

        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue,
            &value
        ) == .success,
        let value,
        CFGetTypeID(value) == AXValueGetTypeID()
        else {
            return nil
        }

        var rect = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &rect),
              rect.width.isFinite,
              rect.height.isFinite,
              !rect.isEmpty
        else {
            return nil
        }
        return rect
    }
}

enum ActionPaletteSupport {
    static func selectedText(from value: String) -> String? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    static func googleSearchURL(for text: String) -> URL? {
        guard let text = selectedText(from: text) else {
            return nil
        }

        var components = URLComponents(string: "https://www.google.com/search")
        components?.queryItems = [URLQueryItem(name: "q", value: text)]
        return components?.url
    }
}

enum ActionPaletteGeometry {
    static func appKitRect(
        fromAccessibilityRect rect: CGRect,
        displayBounds: CGRect,
        screenFrame: CGRect
    ) -> CGRect {
        CGRect(
            x: screenFrame.minX + rect.minX - displayBounds.minX,
            y: screenFrame.maxY - (rect.maxY - displayBounds.minY),
            width: rect.width,
            height: rect.height
        )
    }

    static func chooserFrame(
        selectionFrame: CGRect?,
        visibleFrame: CGRect,
        size: CGSize
    ) -> CGRect {
        let minX = visibleFrame.minX + edgePadding
        let maxX = max(minX, visibleFrame.maxX - size.width - edgePadding)
        let minY = visibleFrame.minY + edgePadding
        let maxY = max(minY, visibleFrame.maxY - size.height - edgePadding)
        let fallbackY = maxY - min(72, visibleFrame.height * 0.12)

        guard let selectionFrame,
              selectionFrame.intersects(visibleFrame)
        else {
            return CGRect(
                x: clamp(visibleFrame.midX - size.width / 2, min: minX, max: maxX),
                y: clamp(fallbackY, min: minY, max: maxY),
                width: size.width,
                height: size.height
            )
        }

        let belowY = selectionFrame.minY - gap - size.height
        let aboveY = selectionFrame.maxY + gap
        let y: CGFloat
        if belowY >= minY {
            y = belowY
        } else if aboveY <= maxY {
            y = aboveY
        } else {
            y = fallbackY
        }

        return CGRect(
            x: clamp(selectionFrame.midX - size.width / 2, min: minX, max: maxX),
            y: clamp(y, min: minY, max: maxY),
            width: size.width,
            height: size.height
        )
    }

    static func previewFrame(visibleFrame: CGRect, preferredSize: CGSize) -> CGRect {
        let width = min(preferredSize.width, visibleFrame.width - edgePadding * 2)
        let height = min(preferredSize.height, visibleFrame.height - edgePadding * 2)
        return CGRect(
            x: visibleFrame.midX - width / 2,
            y: visibleFrame.midY - height / 2,
            width: width,
            height: height
        )
    }

    private static func clamp(_ value: CGFloat, min minimum: CGFloat, max maximum: CGFloat) -> CGFloat {
        Swift.min(Swift.max(value, minimum), maximum)
    }

    private static let edgePadding: CGFloat = 12
    private static let gap: CGFloat = 8
}

enum ActionPaletteKeyCommand: Equatable {
    case execute
    case moveSelection(Int)
    case close

    init?(keyCode: UInt16) {
        switch keyCode {
        case 36, 76:
            self = .execute
        case 123:
            self = .moveSelection(-1)
        case 124:
            self = .moveSelection(1)
        case 53:
            self = .close
        default:
            return nil
        }
    }
}
