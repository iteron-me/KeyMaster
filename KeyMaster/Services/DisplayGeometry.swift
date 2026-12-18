import AppKit
import CoreGraphics

enum DisplayGeometry {
    static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        guard let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(screenNumber.uint32Value)
    }

    /// Returns the display frame in Quartz global coordinates (top-left origin, matching AXUIElement).
    static func quartzBounds(for screen: NSScreen) -> CGRect {
        if let id = displayID(for: screen) {
            return CGDisplayBounds(id)
        }
        return screen.frame
    }

    /// Returns the display's usable visible frame (excluding menu bar and Dock) in Quartz top-left coordinates.
    static func visibleQuartzBounds(for screen: NSScreen) -> CGRect {
        let fullQuartz = quartzBounds(for: screen)
        let fullAppKit = screen.frame
        let visibleAppKit = screen.visibleFrame

        let leftInset = visibleAppKit.minX - fullAppKit.minX
        let topInset = fullAppKit.maxY - visibleAppKit.maxY

        return CGRect(
            x: fullQuartz.minX + leftInset,
            y: fullQuartz.minY + topInset,
            width: visibleAppKit.width,
            height: visibleAppKit.height
        )
    }

    static func allQuartzBounds(screens: [NSScreen] = NSScreen.screens) -> [CGRect] {
        screens.map(quartzBounds(for:))
    }

    static func screenContaining(quartzRect: CGRect, screens: [NSScreen] = NSScreen.screens) -> NSScreen? {
        guard !screens.isEmpty else { return nil }

        var bestScreen: NSScreen?
        var bestArea: CGFloat = 0

        for screen in screens {
            let intersection = quartzBounds(for: screen).intersection(quartzRect)
            guard !intersection.isNull else { continue }
            let area = intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                bestScreen = screen
            }
        }

        if let bestScreen {
            return bestScreen
        }

        let center = CGPoint(x: quartzRect.midX, y: quartzRect.midY)
        return screens.first { quartzBounds(for: $0).contains(center) }
    }

    /// Converts a Quartz top-left-origin rect to AppKit bottom-left-origin screen coordinates on `screen`.
    static func appKitRect(fromQuartzRect quartzRect: CGRect, on screen: NSScreen) -> NSRect {
        let screenQuartz = quartzBounds(for: screen)
        let localX = quartzRect.minX - screenQuartz.minX
        let localTopY = quartzRect.minY - screenQuartz.minY

        return NSRect(
            x: screen.frame.minX + localX,
            y: screen.frame.maxY - localTopY - quartzRect.height,
            width: quartzRect.width,
            height: quartzRect.height
        )
    }
}
