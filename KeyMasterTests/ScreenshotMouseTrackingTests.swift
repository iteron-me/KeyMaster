import AppKit
import XCTest
@testable import KeyMaster

final class ScreenshotMouseTrackingTests: XCTestCase {
    @MainActor
    func testMouseMovementUsesTopLeftSelectionCoordinatesAndExitClearsHover() throws {
        let window = NSWindow(
            contentRect: NSRect(x: -500, y: 100, width: 300, height: 200),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let trackingView = ScreenshotMouseTrackingNSView(frame: NSRect(x: 20, y: 30, width: 100, height: 80))
        window.contentView = container
        container.addSubview(trackingView)

        var locations: [CGPoint] = []
        var didExit = false
        trackingView.onHover = { phase in
            switch phase {
            case .active(let location): locations.append(location)
            case .ended: didExit = true
            }
        }

        let first = try XCTUnwrap(NSEvent.mouseEvent(
            with: .mouseMoved, location: NSPoint(x: 35, y: 90), modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 0, pressure: 0
        ))
        let second = try XCTUnwrap(NSEvent.mouseEvent(
            with: .mouseMoved, location: NSPoint(x: 70, y: 50), modifierFlags: [],
            timestamp: 1, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 0, pressure: 0
        ))
        trackingView.mouseEntered(with: first)
        trackingView.mouseMoved(with: second)
        trackingView.mouseExited(with: second)

        XCTAssertEqual(locations, [CGPoint(x: 15, y: 20), CGPoint(x: 50, y: 60)])
        XCTAssertTrue(didExit)
        XCTAssertNil(trackingView.hitTest(NSPoint(x: 10, y: 10)), "Tracking must not intercept selection gestures")
    }

    @MainActor
    func testTrackingSurvivesLayoutUpdatesAndInactiveWindows() throws {
        let view = ScreenshotMouseTrackingNSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.updateTrackingAreas()
        view.frame.size = NSSize(width: 500, height: 400)
        view.updateTrackingAreas()

        XCTAssertEqual(view.trackingAreas.count, 1)
        let area = try XCTUnwrap(view.trackingAreas.first)
        XCTAssertTrue(area.options.contains(.mouseMoved))
        XCTAssertTrue(area.options.contains(.mouseEnteredAndExited))
        XCTAssertTrue(area.options.contains(.activeAlways))
        XCTAssertTrue(area.options.contains(.inVisibleRect))
        XCTAssertTrue(area.options.contains(.enabledDuringMouseDrag))
    }
}
