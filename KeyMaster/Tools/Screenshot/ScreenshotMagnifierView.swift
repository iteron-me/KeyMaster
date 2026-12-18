import AppKit
import CoreGraphics
import QuartzCore
import SwiftUI

struct ScreenshotPixelColor: Equatable {
    var red: UInt8
    var green: UInt8
    var blue: UInt8

    var hexString: String {
        String(format: "#%02X%02X%02X", red, green, blue)
    }
}

/// Caches the frozen display bitmap once per capture session for O(1), zero-allocation pixel color reads.
final class ScreenshotPixelSampler {
    private let image: CGImage?
    private var hasLoadedPixelData = false
    private var pixelData: CFData?
    private var bytePointer: UnsafePointer<UInt8>?
    private var dataLength: Int = 0
    private let width: Int
    private let height: Int
    private let bytesPerRow: Int
    private let bytesPerPixel: Int
    private let pixelFormat: ScreenshotPixelFormat
    private let supportsDirectByteSampling: Bool

    init(image: CGImage?) {
        self.image = image
        guard let image else {
            width = 0
            height = 0
            bytesPerRow = 0
            bytesPerPixel = 0
            pixelFormat = .unknown
            supportsDirectByteSampling = false
            return
        }

        width = image.width
        height = image.height
        bytesPerRow = image.bytesPerRow
        bytesPerPixel = max(image.bitsPerPixel / 8, 1)
        pixelFormat = image.bitmapInfo.screenshotPixelFormat
        let is8BitInteger = image.bitsPerComponent == 8
            && !image.bitmapInfo.contains(.floatComponents)
            && (bytesPerPixel == 3 || bytesPerPixel == 4)
        supportsDirectByteSampling = is8BitInteger && pixelFormat != .unknown
    }

    func pixelColor(at point: CGPoint) -> ScreenshotPixelColor? {
        guard width > 0, height > 0 else { return nil }
        let x = min(max(Int(point.x.rounded(.down)), 0), width - 1)
        let y = min(max(Int(point.y.rounded(.down)), 0), height - 1)

        if supportsDirectByteSampling {
            ensurePixelDataLoaded()
            if let pointer = bytePointer {
                let offset = y * bytesPerRow + x * bytesPerPixel
                if offset + bytesPerPixel <= dataLength {
                    switch (pixelFormat, bytesPerPixel) {
                    case (.rgba, 4):
                        return ScreenshotPixelColor(red: pointer[offset], green: pointer[offset + 1], blue: pointer[offset + 2])
                    case (.bgra, 4):
                        return ScreenshotPixelColor(red: pointer[offset + 2], green: pointer[offset + 1], blue: pointer[offset])
                    case (.argb, 4):
                        return ScreenshotPixelColor(red: pointer[offset + 1], green: pointer[offset + 2], blue: pointer[offset + 3])
                    case (.abgr, 4):
                        return ScreenshotPixelColor(red: pointer[offset + 3], green: pointer[offset + 2], blue: pointer[offset + 1])
                    case (_, 3):
                        return ScreenshotPixelColor(red: pointer[offset], green: pointer[offset + 1], blue: pointer[offset + 2])
                    default:
                        break
                    }
                }
            }
        }

        return sampledSinglePixel(atX: x, y: y)
    }

    private func ensurePixelDataLoaded() {
        guard !hasLoadedPixelData else { return }
        hasLoadedPixelData = true
        if let image, let data = image.dataProvider?.data, let pointer = CFDataGetBytePtr(data) {
            pixelData = data
            bytePointer = pointer
            dataLength = CFDataGetLength(data)
        }
    }

    private func sampledSinglePixel(atX x: Int, y: Int) -> ScreenshotPixelColor? {
        guard let image,
              let cropped = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))
        else {
            return nil
        }

        var pixel = [UInt8](repeating: 0, count: 4)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixel,
                  width: 1,
                  height: 1,
                  bitsPerComponent: 8,
                  bytesPerRow: 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return nil
        }

        context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return ScreenshotPixelColor(red: pixel[0], green: pixel[1], blue: pixel[2])
    }
}

/// GPU-backed magnifier preview using `CALayer.contentsRect` (zero per-frame `CGImage.cropping`).
struct MagnifierPreviewLayerView: NSViewRepresentable {
    let screenImage: CGImage
    let sourceRect: CGRect

    func makeNSView(context: Context) -> MagnifierHostNSView {
        let view = MagnifierHostNSView()
        view.update(image: screenImage, sourceRect: sourceRect)
        return view
    }

    func updateNSView(_ nsView: MagnifierHostNSView, context: Context) {
        nsView.update(image: screenImage, sourceRect: sourceRect)
    }

    final class MagnifierHostNSView: NSView {
        private var currentImage: CGImage?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.magnificationFilter = .nearest
            layer?.minificationFilter = .nearest
            layer?.contentsGravity = .resizeAspectFill
            layer?.masksToBounds = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            nil
        }

        func update(image: CGImage, sourceRect: CGRect) {
            guard let layer else { return }
            let imageWidth = max(CGFloat(image.width), 1)
            let imageHeight = max(CGFloat(image.height), 1)

            // Default macOS CALayer contentsRect has origin (0, 0) at bottom-left,
            // while sourceRect is in top-left image pixel coordinates.
            let unitRect = CGRect(
                x: sourceRect.minX / imageWidth,
                y: 1.0 - (sourceRect.maxY / imageHeight),
                width: sourceRect.width / imageWidth,
                height: sourceRect.height / imageHeight
            )

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if currentImage !== image {
                currentImage = image
                layer.contents = image
            }
            layer.contentsRect = unitRect
            CATransaction.commit()
        }
    }
}

struct CursorInspector: View {
    let screenImage: CGImage?
    let pixelSampler: ScreenshotPixelSampler
    let location: CGPoint
    let canvasSize: CGSize
    let copiedColorHex: String?

    var body: some View {
        let color = sampledColor
        let isCopied = color != nil && copiedColorHex == color?.hexString

        VStack(spacing: 6) {
            magnifiedPreview
                .frame(width: Self.previewSize, height: Self.previewSize)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(.white.opacity(0.72), lineWidth: 1)
                )
                .overlay(
                    CrosshairCursor(location: CGPoint(x: Self.previewSize / 2, y: Self.previewSize / 2))
                        .scaleEffect(0.52)
                )

            Text(color?.hexString ?? "#------")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: .infinity)

            Text(isCopied ? L10n.string("Copied") : L10n.string("Press C to copy"))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(isCopied ? Color(nsColor: .systemGreen) : .white.opacity(0.68))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        }
        .padding(6)
        .frame(width: Self.containerSize.width, height: Self.containerSize.height)
        .background(.black.opacity(0.74), in: RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.36), radius: 10, y: 4)
        .position(position)
    }

    @ViewBuilder
    private var magnifiedPreview: some View {
        if let screenImage {
            MagnifierPreviewLayerView(
                screenImage: screenImage,
                sourceRect: previewSourceRect(in: screenImage)
            )
            .frame(width: Self.previewSize, height: Self.previewSize)
        } else {
            Color.black.opacity(0.68)
                .overlay(
                    Image(systemName: "eye.slash")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                )
        }
    }

    private var sampledColor: ScreenshotPixelColor? {
        guard let screenImage else { return nil }
        return pixelSampler.pixelColor(at: imagePoint(in: screenImage))
    }

    private var position: CGPoint {
        let preferred = CGPoint(
            x: location.x + Self.cursorOffset.width + Self.containerSize.width / 2,
            y: location.y + Self.cursorOffset.height + Self.containerSize.height / 2
        )
        var x = preferred.x
        var y = preferred.y

        if x + Self.containerSize.width / 2 > canvasSize.width - Self.edgePadding {
            x = location.x - Self.cursorOffset.width - Self.containerSize.width / 2
        }
        if y + Self.containerSize.height / 2 > canvasSize.height - Self.edgePadding {
            y = location.y - Self.cursorOffset.height - Self.containerSize.height / 2
        }

        return CGPoint(
            x: min(max(x, Self.containerSize.width / 2 + Self.edgePadding), canvasSize.width - Self.containerSize.width / 2 - Self.edgePadding),
            y: min(max(y, Self.containerSize.height / 2 + Self.edgePadding), canvasSize.height - Self.containerSize.height / 2 - Self.edgePadding)
        )
    }

    private func previewSourceRect(in image: CGImage) -> CGRect {
        let center = imagePoint(in: image)
        let sourceSize = Self.previewSize / Self.previewScale
        let maxX = max(CGFloat(image.width) - sourceSize, 0)
        let maxY = max(CGFloat(image.height) - sourceSize, 0)

        return CGRect(
            x: min(max(center.x - sourceSize / 2, 0), maxX),
            y: min(max(center.y - sourceSize / 2, 0), maxY),
            width: sourceSize,
            height: sourceSize
        ).integral
    }

    static func imagePoint(from point: CGPoint, canvasSize: CGSize, in image: CGImage) -> CGPoint {
        CGPoint(
            x: min(max(point.x / max(canvasSize.width, 1) * CGFloat(image.width), 0), CGFloat(image.width - 1)),
            y: min(max(point.y / max(canvasSize.height, 1) * CGFloat(image.height), 0), CGFloat(image.height - 1))
        )
    }

    private func imagePoint(in image: CGImage) -> CGPoint {
        Self.imagePoint(from: location, canvasSize: canvasSize, in: image)
    }

    private static let previewSize: CGFloat = 78
    private static let previewScale: CGFloat = 6
    private static let containerSize = CGSize(width: 92, height: 128)
    private static let cursorOffset = CGSize(width: 18, height: 20)
    private static let edgePadding: CGFloat = 10
}

private enum ScreenshotPixelFormat {
    case rgba
    case bgra
    case argb
    case abgr
    case unknown
}

private extension CGBitmapInfo {
    var screenshotPixelFormat: ScreenshotPixelFormat {
        let alphaInfo = CGImageAlphaInfo(rawValue: rawValue & CGBitmapInfo.alphaInfoMask.rawValue)
        let byteOrder = intersection(.byteOrderMask)

        switch (byteOrder, alphaInfo) {
        case (.byteOrder32Little, .premultipliedFirst), (.byteOrder32Little, .first), (.byteOrder32Little, .noneSkipFirst):
            return .bgra
        case (.byteOrder32Little, .premultipliedLast), (.byteOrder32Little, .last), (.byteOrder32Little, .noneSkipLast):
            return .abgr
        case (.byteOrder32Big, .premultipliedFirst), (.byteOrder32Big, .first), (.byteOrder32Big, .noneSkipFirst):
            return .argb
        case (.byteOrder32Big, .premultipliedLast), (.byteOrder32Big, .last), (.byteOrder32Big, .noneSkipLast):
            return .rgba
        case ([], .premultipliedFirst), ([], .first), ([], .noneSkipFirst):
            return .argb
        case ([], .premultipliedLast), ([], .last), ([], .noneSkipLast):
            return .rgba
        default:
            return .unknown
        }
    }
}
