import AppKit
import CoreGraphics
import Foundation
import OSLog
import ScreenCaptureKit

private let screenshotServiceLogger = Logger(subsystem: "app.keymaster.mac", category: "ScreenshotService")

private struct SendableDisplayBox: @unchecked Sendable {
    let display: SCDisplay
}

enum ScreenshotService {
    static func requestScreenCaptureAccessIfNeeded() -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }

        return CGRequestScreenCaptureAccess()
    }

    static func capture(
        rect requestedRect: CGRect,
        annotations: [ScreenshotAnnotation] = [],
        from screenImage: CGImage,
        displaySize: CGSize
    ) throws -> NSImage {
        guard displaySize.width > 0, displaySize.height > 0 else {
            throw ScreenshotError.emptyCapture
        }

        let scaleX = CGFloat(screenImage.width) / displaySize.width
        let scaleY = CGFloat(screenImage.height) / displaySize.height
        let clampedRect = clamped(requestedRect, to: displaySize)
        let pixelRect = CGRect(
            x: floor(clampedRect.minX * scaleX),
            y: floor(clampedRect.minY * scaleY),
            width: ceil(clampedRect.maxX * scaleX) - floor(clampedRect.minX * scaleX),
            height: ceil(clampedRect.maxY * scaleY) - floor(clampedRect.minY * scaleY)
        )
        guard pixelRect.width > 0, pixelRect.height > 0 else {
            throw ScreenshotError.emptySelection
        }
        guard let cgImage = screenImage.cropping(to: pixelRect) else {
            throw ScreenshotError.emptyCapture
        }

        let captureRect = CGRect(
            x: pixelRect.minX / scaleX,
            y: pixelRect.minY / scaleY,
            width: pixelRect.width / scaleX,
            height: pixelRect.height / scaleY
        )
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        guard !annotations.isEmpty else {
            return image
        }

        return try annotatedImage(
            image,
            annotations: annotations,
            requestedRect: requestedRect,
            captureRect: captureRect
        )
    }

    static func previewImages(
        for requests: [(displayID: CGDirectDisplayID, size: CGSize)]
    ) async -> [CGDirectDisplayID: CGImage] {
        guard !requests.isEmpty else { return [:] }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.current
        } catch {
            screenshotServiceLogger.error("Failed to fetch shareable content: \(error.localizedDescription, privacy: .public)")
            return [:]
        }

        let displaysByID = Dictionary(uniqueKeysWithValues: content.displays.map { ($0.displayID, SendableDisplayBox(display: $0)) })

        return await withTaskGroup(of: (CGDirectDisplayID, CGImage?).self) { group in
            for request in requests {
                guard let box = displaysByID[request.displayID] else { continue }
                let displayID = request.displayID
                let size = request.size
                group.addTask {
                    do {
                        let image = try await captureDisplayPreview(display: box.display, size: size)
                        return (displayID, image)
                    } catch {
                        screenshotServiceLogger.error("Failed to capture preview for display \(displayID): \(error.localizedDescription, privacy: .public)")
                        return (displayID, nil)
                    }
                }
            }

            var previews: [CGDirectDisplayID: CGImage] = [:]
            for await (displayID, image) in group {
                if let image {
                    previews[displayID] = image
                }
            }
            return previews
        }
    }

    static func previewImage(size: CGSize, on displayID: CGDirectDisplayID) async throws -> CGImage {
        let content = try await SCShareableContent.current
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenshotError.displayNotFound
        }

        return try await captureDisplayPreview(display: display, size: size)
    }

    private static func captureDisplayPreview(display: SCDisplay, size: CGSize) async throws -> CGImage {
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let scale = max(CGFloat(filter.pointPixelScale), 1)
        let captureRect = pixelAligned(
            clamped(CGRect(origin: .zero, size: size), to: size),
            scale: scale
        )
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = captureRect
        configuration.width = max(Int((captureRect.width * scale).rounded(.toNearestOrAwayFromZero)), 1)
        configuration.height = max(Int((captureRect.height * scale).rounded(.toNearestOrAwayFromZero)), 1)
        configuration.showsCursor = false

        return try await withCheckedThrowingContinuation { continuation in
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) { image, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                guard let image else {
                    continuation.resume(throwing: ScreenshotError.emptyCapture)
                    return
                }

                continuation.resume(returning: image)
            }
        }
    }

    struct PasteboardPayload: Sendable {
        let pngData: Data
        let tiffData: Data?
    }

    static func encodePasteboardPayload(for image: NSImage) throws -> PasteboardPayload {
        guard let pngData = pngData(from: image) else {
            throw ScreenshotError.exportFailed
        }
        return PasteboardPayload(pngData: pngData, tiffData: image.tiffRepresentation)
    }

    static func writePasteboardPayload(
        _ payload: PasteboardPayload,
        pasteboard: NSPasteboard = .general
    ) throws {
        pasteboard.clearContents()
        pasteboard.declareTypes(payload.tiffData == nil ? [.png] : [.png, .tiff], owner: nil)
        guard pasteboard.setData(payload.pngData, forType: .png) else {
            throw ScreenshotError.exportFailed
        }
        if let tiffData = payload.tiffData {
            pasteboard.setData(tiffData, forType: .tiff)
        }
    }

    static func copyToPasteboard(
        _ image: NSImage,
        pasteboard: NSPasteboard = .general
    ) throws {
        let payload = try encodePasteboardPayload(for: image)
        try writePasteboardPayload(payload, pasteboard: pasteboard)
    }

    private static func clamped(_ rect: CGRect, to size: CGSize) -> CGRect {
        let minX = min(max(rect.minX, 0), size.width)
        let minY = min(max(rect.minY, 0), size.height)
        let maxX = min(max(rect.maxX, 0), size.width)
        let maxY = min(max(rect.maxY, 0), size.height)

        return CGRect(
            x: minX,
            y: minY,
            width: max(maxX - minX, 0),
            height: max(maxY - minY, 0)
        )
    }

    private static func pixelAligned(_ rect: CGRect, scale: CGFloat) -> CGRect {
        let minX = floor(rect.minX * scale) / scale
        let minY = floor(rect.minY * scale) / scale
        let maxX = ceil(rect.maxX * scale) / scale
        let maxY = ceil(rect.maxY * scale) / scale

        return CGRect(
            x: minX,
            y: minY,
            width: max(maxX - minX, 0),
            height: max(maxY - minY, 0)
        )
    }

    private static func annotatedImage(
        _ image: NSImage,
        annotations: [ScreenshotAnnotation],
        requestedRect: CGRect,
        captureRect: CGRect
    ) throws -> NSImage {
        let imageSize = image.size
        let scaleX = imageSize.width / max(captureRect.width, 1)
        let scaleY = imageSize.height / max(captureRect.height, 1)
        let lineWidth = max(max(scaleX, scaleY) * 2, 3)
        let sourceRect = CGRect(origin: .zero, size: imageSize)
        let renderedAnnotations = annotations.map {
            renderedAnnotation(
                $0,
                requestedRect: requestedRect,
                captureRect: captureRect,
                scaleX: scaleX,
                scaleY: scaleY
            )
        }

        // Rasterize immediately. Lazy drawing-handler images often fail to encode
        // PNG/TIFF for large annotated crops, so chat apps paste nothing.
        let colorSpace = image.cgImage(forProposedRect: nil, context: nil, hints: nil)?.colorSpace
        return try rasterizedImage(size: imageSize, colorSpace: colorSpace) { targetRect in
            image.draw(
                in: targetRect,
                from: sourceRect,
                operation: .copy,
                fraction: 1,
                respectFlipped: true,
                hints: nil
            )

            NSColor.systemRed.setStroke()
            renderedAnnotations.forEach { annotation in
                switch annotation {
                case .rectangle(let rect):
                    let path = NSBezierPath(rect: rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2))
                    path.lineWidth = lineWidth
                    path.stroke()
                case .text(let text):
                    drawText(text)
                }
            }
        }
    }

    private static func rasterizedImage(
        size: CGSize,
        colorSpace: CGColorSpace? = nil,
        draw: (CGRect) -> Void
    ) throws -> NSImage {
        let width = max(Int(size.width.rounded(.toNearestOrAwayFromZero)), 1)
        let height = max(Int(size.height.rounded(.toNearestOrAwayFromZero)), 1)
        let resolvedColorSpace: CGColorSpace = {
            if let colorSpace, colorSpace.model == .rgb {
                return colorSpace
            }
            return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: resolvedColorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw ScreenshotError.exportFailed
        }

        // Match NSImage(flipped: true): y = 0 is the top edge. The flipped
        // flag alone does not change the CGContext CTM, so flip it explicitly.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer {
            NSGraphicsContext.restoreGraphicsState()
        }

        draw(CGRect(x: 0, y: 0, width: width, height: height))
        guard let cgImage = context.makeImage() else {
            throw ScreenshotError.exportFailed
        }

        return NSImage(cgImage: cgImage, size: CGSize(width: width, height: height))
    }

    private static func pngData(from image: NSImage) -> Data? {
        if let bitmap = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first,
           let pngData = bitmap.representation(using: .png, properties: [:]) {
            return pngData
        }

        var proposedRect = NSRect(origin: .zero, size: image.size)
        if let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) {
            let bitmap = NSBitmapImageRep(cgImage: cgImage)
            if let pngData = bitmap.representation(using: .png, properties: [:]) {
                return pngData
            }
        }

        guard
            let tiffData = image.tiffRepresentation,
            let bitmap = NSBitmapImageRep(data: tiffData)
        else {
            return nil
        }

        return bitmap.representation(using: .png, properties: [:])
    }

    private static func renderedAnnotation(
        _ annotation: ScreenshotAnnotation,
        requestedRect: CGRect,
        captureRect: CGRect,
        scaleX: CGFloat,
        scaleY: CGFloat
    ) -> RenderedScreenshotAnnotation {
        switch annotation.content {
        case .rectangle(let rect):
            let displayRect = rect.offsetBy(dx: requestedRect.minX, dy: requestedRect.minY)
            return .rectangle(
                CGRect(
                    x: (displayRect.minX - captureRect.minX) * scaleX,
                    y: (displayRect.minY - captureRect.minY) * scaleY,
                    width: displayRect.width * scaleX,
                    height: displayRect.height * scaleY
                )
            )
        case .text(let text):
            let displayOrigin = CGPoint(
                x: requestedRect.minX + text.origin.x,
                y: requestedRect.minY + text.origin.y
            )
            return .text(
                RenderedTextAnnotation(
                    text: text.text,
                    origin: CGPoint(
                        x: (displayOrigin.x - captureRect.minX) * scaleX,
                        y: (displayOrigin.y - captureRect.minY) * scaleY
                    ),
                    fontSize: 18 * min(scaleX, scaleY)
                )
            )
        }
    }

    private static func drawText(_ annotation: RenderedTextAnnotation) {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byWordWrapping

        let font = NSFont.systemFont(
            ofSize: max(annotation.fontSize, 12),
            weight: .semibold
        )
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.systemRed,
            .paragraphStyle: paragraphStyle,
            .shadow: textShadow()
        ]
        let attributedString = NSAttributedString(string: annotation.text, attributes: attributes)
        let proposedSize = CGSize(width: 360 * max(annotation.fontSize / 18, 1), height: CGFloat.greatestFiniteMagnitude)
        let measuredSize = attributedString.boundingRect(
            with: proposedSize,
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).integral.size
        let rect = CGRect(
            origin: annotation.origin,
            size: CGSize(
                width: max(measuredSize.width + 10, 1),
                height: max(measuredSize.height + 6, 1)
            )
        )

        attributedString.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    private static func textShadow() -> NSShadow {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.white.withAlphaComponent(0.92)
        shadow.shadowBlurRadius = 1.8
        shadow.shadowOffset = .zero
        return shadow
    }
}

private enum RenderedScreenshotAnnotation {
    case rectangle(CGRect)
    case text(RenderedTextAnnotation)
}

private struct RenderedTextAnnotation {
    var text: String
    var origin: CGPoint
    var fontSize: CGFloat
}

enum ScreenshotError: LocalizedError {
    case displayNotFound
    case emptySelection
    case emptyCapture
    case exportFailed

    var errorDescription: String? {
        switch self {
        case .displayNotFound:
            L10n.string("The selected screen could not be found.")
        case .emptySelection:
            L10n.string("The screenshot selection is empty.")
        case .emptyCapture:
            L10n.string("Unable to capture the selected area.")
        case .exportFailed:
            L10n.string("Unable to copy the image. Try selecting a smaller area.")
        }
    }
}
