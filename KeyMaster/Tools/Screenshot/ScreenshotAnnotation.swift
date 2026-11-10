import CoreGraphics
import Foundation

struct ScreenshotAnnotation: Equatable, Identifiable, Sendable {
    enum Content: Equatable, Sendable {
        case rectangle(CGRect)
        case text(ScreenshotTextAnnotation)
    }

    let id: UUID
    var content: Content

    init(id: UUID = UUID(), content: Content) {
        self.id = id
        self.content = content
    }

    /// Change the selection-relative origin without moving the annotation on the screenshot.
    func rebased(from oldOrigin: CGPoint, to newOrigin: CGPoint) -> Self {
        let dx = oldOrigin.x - newOrigin.x
        let dy = oldOrigin.y - newOrigin.y
        let rebasedContent: Content
        switch content {
        case .rectangle(let rect):
            rebasedContent = .rectangle(rect.offsetBy(dx: dx, dy: dy))
        case .text(var text):
            text.origin.x += dx
            text.origin.y += dy
            rebasedContent = .text(text)
        }
        return Self(id: id, content: rebasedContent)
    }
}

struct ScreenshotTextAnnotation: Equatable, Sendable {
    var text: String
    var origin: CGPoint
}
