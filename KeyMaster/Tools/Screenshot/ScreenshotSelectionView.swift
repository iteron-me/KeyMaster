import AppKit
import SwiftUI

struct ScreenshotSelectionView: View {
    let screenImage: CGImage?
    let activate: () -> Void
    let copy: (CGRect, [ScreenshotAnnotation]) -> Void
    let pin: (CGRect, [ScreenshotAnnotation]) -> Void
    let cancel: () -> Void

    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    @State private var lockedSelectionRect: CGRect?
    @State private var resizingSelection: SelectionResizeHandle?
    @State private var resizingSelectionStartRect: CGRect?
    @State private var movingSelectionStartRect: CGRect?
    @State private var annotationDragStart: CGPoint?
    @State private var annotationDragCurrent: CGPoint?
    @State private var pendingTextOrigin: CGPoint?
    @State private var pendingText = ""
    @State private var isIgnoringCurrentDrag = false
    @State private var annotationMode: ScreenshotAnnotationMode = .selection
    @State private var annotations: [ScreenshotAnnotation] = []
    @State private var mouseLocation: CGPoint?
    @State private var copiedColorHex: String?
    @State private var isHoveringToolbar = false
    @State private var hoveredToolbarItem: ScreenshotToolbarItem?
    @State private var toolbarBounds = CGRect.zero
    @State private var toolbarItemBounds: [ScreenshotToolbarItem: CGRect] = [:]
    @FocusState private var isTextFieldFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let screenImage {
                    Image(decorative: screenImage, scale: 1)
                        .resizable()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                } else {
                    Color.black
                }

                if let activeRect {
                    selectionOverlay(activeRect, in: proxy.size)
                } else {
                    Color.black.opacity(0.28)
                }

                if showsCustomCrosshair, let mouseLocation {
                    CrosshairCursor(location: mouseLocation)
                        .allowsHitTesting(false)

                    CursorInspector(
                        screenImage: screenImage,
                        location: mouseLocation,
                        canvasSize: proxy.size,
                        copiedColorHex: copiedColorHex
                    )
                    .allowsHitTesting(false)
                }

                ScreenshotShortcutHandlingView(
                    isTextFieldFocused: isTextFieldFocused,
                    cancel: {
                        cancelInteraction()
                    },
                    rectangle: {
                        toggleRectangleAnnotationMode()
                    },
                    text: {
                        toggleTextAnnotationMode()
                    },
                    copy: {
                        if let lockedSelectionRect {
                            ScreenshotCursorKind.arrow.apply()
                            copy(displayRect(fromLocalRect: lockedSelectionRect), annotationsIncludingPendingText())
                            return true
                        }
                        return false
                    },
                    pin: {
                        if let lockedSelectionRect {
                            ScreenshotCursorKind.arrow.apply()
                            pin(displayRect(fromLocalRect: lockedSelectionRect), annotationsIncludingPendingText())
                            return true
                        }
                        return false
                    },
                    copyColor: {
                        copyCurrentColor(in: proxy.size)
                    },
                    undo: {
                        undoLastAnnotation()
                    }
                )
                .frame(width: 0, height: 0)

                CursorVisibilityView(isHidden: shouldHideSystemCursor)
                    .frame(width: 0, height: 0)
            }
            .ignoresSafeArea()
            .coordinateSpace(name: "screenshotCanvas")
            .contentShape(Rectangle())
            .gesture(dragGesture(in: proxy.size))
            .simultaneousGesture(tapGesture(in: proxy.size))
            .background {
                ScreenshotMouseTrackingView(onHover: handleHover)
            }
            .onAppear {
                currentCursorKind.apply()
            }
            .onChange(of: currentCursorKind) { _, newCursorKind in
                newCursorKind.apply()
            }
            .onExitCommand {
                if pendingTextOrigin != nil {
                    cancelPendingText()
                    currentCursorKind.apply()
                } else {
                    ScreenshotCursorKind.arrow.apply()
                    cancel()
                }
            }
            .onDisappear {
                ScreenshotCursorKind.arrow.apply()
            }
        }
    }

    private func dragGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .local)
            .onChanged { value in
                handleDragChanged(value, in: size)
            }
            .onEnded { value in
                handleDragEnded(value, in: size)
            }
    }

    private func tapGesture(in size: CGSize) -> some Gesture {
        SpatialTapGesture(coordinateSpace: .local)
            .onEnded { value in
                handleTap(at: clampedPoint(value.location, in: size))
            }
    }

    @ViewBuilder
    private func selectionOverlay(_ rect: CGRect, in size: CGSize) -> some View {
        SelectionMask(rect: rect)
            .fill(.black.opacity(0.42), style: FillStyle(eoFill: true))

        Rectangle()
            .stroke(Color(nsColor: .systemBlue), lineWidth: 2)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)

        ForEach(annotations.indices, id: \.self) { index in
            annotationOverlay(annotations[index], in: rect)
        }

        if let activeAnnotationRect {
            rectangleAnnotationOverlay(activeAnnotationRect, in: rect)
        }

        if pendingTextOrigin != nil {
            pendingTextOverlay(in: rect)
        }

        if lockedSelectionRect != nil {
            selectionResizeHandles(for: rect)
        }

        Text("\(Int(rect.width)) x \(Int(rect.height))")
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(.black.opacity(0.58), in: Capsule())
            .position(x: min(rect.maxX + 42, size.width - 48), y: max(rect.minY - 14, 16))

        if lockedSelectionRect != nil {
            toolbar(for: rect, in: size)
        }
    }

    private func toolbar(for rect: CGRect, in size: CGSize) -> some View {
        let position = toolbarPosition(for: rect, in: size)

        return ZStack {
            toolbarButtons(for: rect)

            if let hoveredToolbarItem {
                Text(hoveredToolbarItem.tooltip)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.72), in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(.white.opacity(0.14), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
                    .offset(x: hoveredToolbarItem.tooltipOffsetX, y: position.y + 60 < size.height ? 40 : -40)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: hoveredToolbarItem)
        .position(position)
    }

    private func toolbarButtons(for rect: CGRect) -> some View {
        HStack(spacing: 6) {
            Button {
                ScreenshotCursorKind.arrow.apply()
                cancel()
            } label: {
                Label(L10n.string("Close"), systemImage: "xmark")
                    .labelStyle(.iconOnly)
            }
            .keyboardShortcut(.cancelAction)
            .buttonStyle(ScreenshotToolbarIconButtonStyle())
            .help(ScreenshotToolbarItem.close.tooltip)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named("screenshotCanvas"))
            } action: {
                toolbarItemBounds[.close] = $0
            }

            Button {
                toggleRectangleAnnotationMode()
            } label: {
                Label(L10n.string("Annotate"), systemImage: "rectangle")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(ScreenshotToolbarIconButtonStyle(isActive: annotationMode == .rectangle))
            .help(ScreenshotToolbarItem.annotate.tooltip)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named("screenshotCanvas"))
            } action: {
                toolbarItemBounds[.annotate] = $0
            }

            Button {
                toggleTextAnnotationMode()
            } label: {
                Label {
                    Text(L10n.string("Text"))
                } icon: {
                    Text(verbatim: "T")
                        .font(.system(size: 16, weight: .semibold, design: .serif))
                }
                .labelStyle(.iconOnly)
            }
            .buttonStyle(ScreenshotToolbarIconButtonStyle(isActive: annotationMode == .text))
            .help(ScreenshotToolbarItem.text.tooltip)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named("screenshotCanvas"))
            } action: {
                toolbarItemBounds[.text] = $0
            }

            Button {
                ScreenshotCursorKind.arrow.apply()
                pin(displayRect(fromLocalRect: rect), annotationsIncludingPendingText())
            } label: {
                Label(L10n.string("Pin"), systemImage: "pin")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(ScreenshotToolbarIconButtonStyle())
            .help(ScreenshotToolbarItem.pin.tooltip)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named("screenshotCanvas"))
            } action: {
                toolbarItemBounds[.pin] = $0
            }

            Button {
                ScreenshotCursorKind.arrow.apply()
                copy(displayRect(fromLocalRect: rect), annotationsIncludingPendingText())
            } label: {
                Label(L10n.string("Copy"), systemImage: "doc.on.doc")
                    .labelStyle(.iconOnly)
            }
            .keyboardShortcut("c", modifiers: .command)
            .buttonStyle(ScreenshotToolbarIconButtonStyle())
            .help(ScreenshotToolbarItem.copy.tooltip)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named("screenshotCanvas"))
            } action: {
                toolbarItemBounds[.copy] = $0
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .named("screenshotCanvas"))
        } action: {
            toolbarBounds = $0
        }
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.28), radius: 12, y: 6)
    }

    private func updateToolbarHover(at location: CGPoint) {
        isHoveringToolbar = lockedSelectionRect != nil
            && (dragStart == nil || isIgnoringCurrentDrag)
            && toolbarBounds.contains(location)
        hoveredToolbarItem = isHoveringToolbar
            ? toolbarItemBounds.first(where: { $0.value.contains(location) })?.key
            : nil
    }

    @ViewBuilder
    private func annotationOverlay(_ annotation: ScreenshotAnnotation, in selectionRect: CGRect) -> some View {
        switch annotation.content {
        case .rectangle(let rect):
            rectangleAnnotationOverlay(rect, in: selectionRect)
        case .text(let text):
            textAnnotationOverlay(text, in: selectionRect)
        }
    }

    private func rectangleAnnotationOverlay(_ annotation: CGRect, in selectionRect: CGRect) -> some View {
        let rect = annotation.offsetBy(dx: selectionRect.minX, dy: selectionRect.minY)

        return Rectangle()
            .stroke(Color(nsColor: .systemRed), lineWidth: 2)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }

    private func textAnnotationOverlay(_ annotation: ScreenshotTextAnnotation, in selectionRect: CGRect) -> some View {
        Text(annotation.text)
            .font(.system(size: Self.annotationTextSize, weight: .semibold))
            .foregroundStyle(Color(nsColor: .systemRed))
            .shadow(color: .white.opacity(0.92), radius: 1.2)
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .fixedSize(horizontal: true, vertical: false)
            .offset(x: annotation.origin.x, y: annotation.origin.y)
            .frame(width: selectionRect.width, height: selectionRect.height, alignment: .topLeading)
            .position(x: selectionRect.midX, y: selectionRect.midY)
            .allowsHitTesting(false)
    }

    private func pendingTextOverlay(in selectionRect: CGRect) -> some View {
        Group {
            if let pendingTextOrigin {
                TextField(L10n.string("Enter text"), text: $pendingText)
                    .font(.system(size: Self.annotationTextSize, weight: .semibold))
                    .foregroundStyle(Color(nsColor: .systemRed))
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .frame(width: Self.textFieldSize.width, height: Self.textFieldSize.height, alignment: .leading)
                    .background(.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color(nsColor: .systemRed).opacity(0.82), lineWidth: 1.5)
                    )
                    .focused($isTextFieldFocused)
                    .onSubmit {
                        commitPendingText()
                    }
                    .offset(x: pendingTextOrigin.x, y: pendingTextOrigin.y)
                    .frame(width: selectionRect.width, height: selectionRect.height, alignment: .topLeading)
                    .position(x: selectionRect.midX, y: selectionRect.midY)
            }
        }
    }

    @discardableResult
    private func toggleRectangleAnnotationMode() -> Bool {
        guard lockedSelectionRect != nil else {
            return false
        }

        commitPendingText()
        annotationMode = annotationMode == .rectangle ? .selection : .rectangle
        currentCursorKind.apply()
        return true
    }

    @discardableResult
    private func toggleTextAnnotationMode() -> Bool {
        guard lockedSelectionRect != nil else {
            return false
        }

        commitPendingText()
        annotationMode = annotationMode == .text ? .selection : .text
        currentCursorKind.apply()
        return true
    }

    private func handleHover(_ phase: HoverPhase) {
        switch phase {
        case .active(let location):
            activate()
            mouseLocation = location
            updateToolbarHover(at: location)
            if copiedColorHex != nil {
                copiedColorHex = nil
            }
            currentCursorKind.apply()
        case .ended:
            mouseLocation = nil
            isHoveringToolbar = false
            hoveredToolbarItem = nil
            ScreenshotCursorKind.arrow.apply()
        }
    }

    private func handleTap(at location: CGPoint) {
        guard
            !isHoveringToolbar,
            annotationMode == .text,
            let lockedSelectionRect,
            lockedSelectionRect.contains(location)
        else {
            return
        }

        commitPendingText()
        pendingTextOrigin = textOrigin(for: location, in: lockedSelectionRect)
        pendingText = ""
        hoveredToolbarItem = nil
        isHoveringToolbar = false

        DispatchQueue.main.async {
            isTextFieldFocused = true
        }
    }

    private func handleDragChanged(_ value: DragGesture.Value, in size: CGSize) {
        let start = clampedPoint(value.startLocation, in: size)
        let location = clampedPoint(value.location, in: size)

        if dragStart == nil {
            dragStart = start
            dragCurrent = nil
            resizingSelection = nil
            resizingSelectionStartRect = nil
            isIgnoringCurrentDrag = false
            mouseLocation = start

            commitPendingText()

            if lockedSelectionRect != nil, toolbarBounds.contains(start) {
                isIgnoringCurrentDrag = true
            } else if let lockedSelectionRect, let resizeHandle = resizeHandle(at: start, in: lockedSelectionRect) {
                resizingSelection = resizeHandle
                resizingSelectionStartRect = lockedSelectionRect
                movingSelectionStartRect = nil
                annotationDragStart = nil
                annotationDragCurrent = nil
                hoveredToolbarItem = nil
                isHoveringToolbar = false
            } else if let lockedSelectionRect, annotationMode == .rectangle, lockedSelectionRect.contains(start) {
                annotationDragStart = clampedPoint(start, in: lockedSelectionRect)
                annotationDragCurrent = clampedPoint(location, in: lockedSelectionRect)
                movingSelectionStartRect = nil
                hoveredToolbarItem = nil
                isHoveringToolbar = false
            } else if let lockedSelectionRect, annotationMode == .text, lockedSelectionRect.contains(start) {
                isIgnoringCurrentDrag = true
                movingSelectionStartRect = nil
                annotationDragStart = nil
                annotationDragCurrent = nil
            } else if let lockedSelectionRect, lockedSelectionRect.contains(start) {
                movingSelectionStartRect = lockedSelectionRect
                annotationDragStart = nil
                annotationDragCurrent = nil
                hoveredToolbarItem = nil
                isHoveringToolbar = false
            } else if annotationMode.isAnnotationTool, lockedSelectionRect != nil {
                isIgnoringCurrentDrag = true
                movingSelectionStartRect = nil
                annotationDragStart = nil
                annotationDragCurrent = nil
            } else {
                movingSelectionStartRect = nil
                annotationDragStart = nil
                annotationDragCurrent = nil
                lockedSelectionRect = nil
                annotations = []
                annotationMode = .selection
            }
        }

        mouseLocation = location

        if isIgnoringCurrentDrag {
            currentCursorKind.apply()
        } else if let annotationDragStart, let lockedSelectionRect {
            self.annotationDragStart = clampedPoint(annotationDragStart, in: lockedSelectionRect)
            annotationDragCurrent = clampedPoint(location, in: lockedSelectionRect)
            ScreenshotCursorKind.crosshair.apply()
        } else if let resizingSelection, let resizingSelectionStartRect {
            updateResizedSelection(resizedRect(
                resizingSelectionStartRect,
                handle: resizingSelection,
                to: location,
                in: size
            ))
            resizingSelection.cursorKind.apply()
        } else if let movingSelectionStartRect {
            let proposedRect = movingSelectionStartRect.offsetBy(
                dx: location.x - start.x,
                dy: location.y - start.y
            )
            lockedSelectionRect = clampedRect(proposedRect, in: size)
            ScreenshotCursorKind.moveActive.apply()
        } else {
            dragCurrent = location
            ScreenshotCursorKind.drawing.apply()
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value, in size: CGSize) {
        let start = clampedPoint(value.startLocation, in: size)
        let location = clampedPoint(value.location, in: size)
        defer {
            dragStart = nil
            dragCurrent = nil
            resizingSelection = nil
            resizingSelectionStartRect = nil
            movingSelectionStartRect = nil
            annotationDragStart = nil
            annotationDragCurrent = nil
            isIgnoringCurrentDrag = false
        }

        mouseLocation = location

        if isIgnoringCurrentDrag {
            currentCursorKind.apply()
            return
        }

        if let annotationDragStart, let lockedSelectionRect {
            let rect = normalizedRect(
                from: annotationDragStart,
                to: clampedPoint(location, in: lockedSelectionRect)
            )

            if rect.width >= 4, rect.height >= 4 {
                annotations.append(
                    ScreenshotAnnotation(
                        content: .rectangle(
                            rect.offsetBy(dx: -lockedSelectionRect.minX, dy: -lockedSelectionRect.minY)
                        )
                    )
                )
            }

            ScreenshotCursorKind.crosshair.apply()
            return
        }

        if let resizingSelection, let resizingSelectionStartRect {
            updateResizedSelection(resizedRect(
                resizingSelectionStartRect,
                handle: resizingSelection,
                to: location,
                in: size
            ))
            resizingSelection.cursorKind.apply()
            return
        }

        if let movingSelectionStartRect {
            let proposedRect = movingSelectionStartRect.offsetBy(
                dx: location.x - start.x,
                dy: location.y - start.y
            )
            lockedSelectionRect = clampedRect(proposedRect, in: size)
            ScreenshotCursorKind.moveHover.apply()
            return
        }

        let localRect = normalizedRect(from: start, to: location)

        guard localRect.width >= 4, localRect.height >= 4 else {
            ScreenshotCursorKind.arrow.apply()
            cancel()
            return
        }

        lockedSelectionRect = localRect
        annotations = []
        annotationMode = .selection
        cancelPendingText()
        ScreenshotCursorKind.moveHover.apply()
    }

    private var currentCursorKind: ScreenshotCursorKind {
        if isHoveringToolbar {
            return .arrow
        }

        if annotationDragStart != nil {
            return .crosshair
        }

        if movingSelectionStartRect != nil {
            return .moveActive
        }

        if let resizingSelection {
            return resizingSelection.cursorKind
        }

        if dragStart != nil {
            return .drawing
        }

        if let lockedSelectionRect, let mouseLocation, let resizeHandle = resizeHandle(at: mouseLocation, in: lockedSelectionRect) {
            return resizeHandle.cursorKind
        }

        if annotationMode == .rectangle, lockedSelectionRect != nil {
            return .crosshair
        }

        if annotationMode == .text, lockedSelectionRect != nil {
            return .text
        }

        if let lockedSelectionRect, let mouseLocation, lockedSelectionRect.contains(mouseLocation) {
            return .moveHover
        }

        return .crosshair
    }

    private var shouldHideSystemCursor: Bool {
        showsCustomCrosshair && mouseLocation != nil
    }

    private var showsCustomCrosshair: Bool {
        currentCursorKind == .crosshair || currentCursorKind == .drawing
    }

    private var activeRect: CGRect? {
        if let lockedSelectionRect {
            return lockedSelectionRect
        }

        guard let dragStart, let dragCurrent else {
            return nil
        }

        return normalizedRect(from: dragStart, to: dragCurrent)
    }

    private var activeAnnotationRect: CGRect? {
        guard let lockedSelectionRect, let annotationDragStart, let annotationDragCurrent else {
            return nil
        }

        return normalizedRect(
            from: annotationDragStart,
            to: annotationDragCurrent
        )
        .offsetBy(dx: -lockedSelectionRect.minX, dy: -lockedSelectionRect.minY)
    }

    private func commitPendingText() {
        guard let pendingTextOrigin else {
            return
        }

        let text = pendingText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            annotations.append(
                ScreenshotAnnotation(
                    content: .text(
                        ScreenshotTextAnnotation(text: text, origin: pendingTextOrigin)
                    )
                )
            )
        }

        cancelPendingText()
    }

    private func cancelPendingText() {
        pendingTextOrigin = nil
        pendingText = ""
        isTextFieldFocused = false
    }

    @discardableResult
    private func copyCurrentColor(in size: CGSize) -> Bool {
        guard lockedSelectionRect == nil, let mouseLocation, let screenImage else {
            return false
        }

        guard let color = screenImage.pixelColor(at: imagePoint(from: mouseLocation, canvasSize: size, in: screenImage)) else {
            return false
        }

        let hex = color.hexString
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(hex, forType: .string)
        copiedColorHex = hex
        return true
    }

    @discardableResult
    private func cancelInteraction() -> Bool {
        if pendingTextOrigin != nil {
            cancelPendingText()
            currentCursorKind.apply()
            return true
        }

        ScreenshotCursorKind.arrow.apply()
        cancel()
        return true
    }

    @discardableResult
    private func undoLastAnnotation() -> Bool {
        if pendingTextOrigin != nil {
            cancelPendingText()
            currentCursorKind.apply()
            return true
        }

        if annotations.popLast() != nil {
            currentCursorKind.apply()
            return true
        } else {
            currentCursorKind.apply()
            return false
        }
    }

    private func annotationsIncludingPendingText() -> [ScreenshotAnnotation] {
        guard
            let pendingTextOrigin,
            !pendingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return annotations
        }

        var currentAnnotations = annotations
        currentAnnotations.append(
            ScreenshotAnnotation(
                content: .text(
                    ScreenshotTextAnnotation(
                        text: pendingText.trimmingCharacters(in: .whitespacesAndNewlines),
                        origin: pendingTextOrigin
                    )
                )
            )
        )
        return currentAnnotations
    }

    private func normalizedRect(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(start.x - end.x),
            height: abs(start.y - end.y)
        )
    }

    private func clampedPoint(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: min(max(point.x, 0), size.width),
            y: min(max(point.y, 0), size.height)
        )
    }

    private func imagePoint(from point: CGPoint, canvasSize: CGSize, in image: CGImage) -> CGPoint {
        CGPoint(
            x: min(max(point.x / max(canvasSize.width, 1) * CGFloat(image.width), 0), CGFloat(image.width - 1)),
            y: min(max(point.y / max(canvasSize.height, 1) * CGFloat(image.height), 0), CGFloat(image.height - 1))
        )
    }

    private func clampedPoint(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, rect.minX), rect.maxX),
            y: min(max(point.y, rect.minY), rect.maxY)
        )
    }

    private func textOrigin(for point: CGPoint, in rect: CGRect) -> CGPoint {
        let localX = point.x - rect.minX
        let localY = point.y - rect.minY

        return CGPoint(
            x: min(max(localX, 0), max(rect.width - Self.textFieldSize.width, 0)),
            y: min(max(localY, 0), max(rect.height - Self.textFieldSize.height, 0))
        )
    }

    private func clampedRect(_ rect: CGRect, in size: CGSize) -> CGRect {
        let width = min(rect.width, size.width)
        let height = min(rect.height, size.height)
        let maxX = max(size.width - width, 0)
        let maxY = max(size.height - height, 0)

        return CGRect(
            x: min(max(rect.minX, 0), maxX),
            y: min(max(rect.minY, 0), maxY),
            width: width,
            height: height
        )
    }

    private func updateResizedSelection(_ rect: CGRect) {
        if let previousRect = lockedSelectionRect, previousRect.origin != rect.origin {
            annotations = annotations.map {
                $0.rebased(from: previousRect.origin, to: rect.origin)
            }
        }
        lockedSelectionRect = rect
    }

    private func resizedRect(
        _ rect: CGRect,
        handle: SelectionResizeHandle,
        to point: CGPoint,
        in size: CGSize
    ) -> CGRect {
        var minX = rect.minX
        var minY = rect.minY
        var maxX = rect.maxX
        var maxY = rect.maxY

        switch handle {
        case .topLeft:
            minX = point.x
            minY = point.y
        case .topRight:
            maxX = point.x
            minY = point.y
        case .bottomLeft:
            minX = point.x
            maxY = point.y
        case .bottomRight:
            maxX = point.x
            maxY = point.y
        }

        minX = min(max(minX, 0), size.width)
        maxX = min(max(maxX, 0), size.width)
        minY = min(max(minY, 0), size.height)
        maxY = min(max(maxY, 0), size.height)

        if maxX - minX < Self.minimumSelectionLength {
            switch handle {
            case .topLeft, .bottomLeft:
                minX = maxX - Self.minimumSelectionLength
            case .topRight, .bottomRight:
                maxX = minX + Self.minimumSelectionLength
            }
        }

        if maxY - minY < Self.minimumSelectionLength {
            switch handle {
            case .topLeft, .topRight:
                minY = maxY - Self.minimumSelectionLength
            case .bottomLeft, .bottomRight:
                maxY = minY + Self.minimumSelectionLength
            }
        }

        if minX < 0 {
            maxX -= minX
            minX = 0
        } else if maxX > size.width {
            minX -= maxX - size.width
            maxX = size.width
        }

        if minY < 0 {
            maxY -= minY
            minY = 0
        } else if maxY > size.height {
            minY -= maxY - size.height
            maxY = size.height
        }

        return CGRect(
            x: minX,
            y: minY,
            width: max(maxX - minX, Self.minimumSelectionLength),
            height: max(maxY - minY, Self.minimumSelectionLength)
        )
    }

    @ViewBuilder
    private func selectionResizeHandles(for rect: CGRect) -> some View {
        ForEach(SelectionResizeHandle.allCases) { handle in
            let position = handle.position(in: rect)
            Circle()
                .fill(Color.white)
                .frame(width: Self.resizeHandleVisibleSize, height: Self.resizeHandleVisibleSize)
                .overlay(
                    Circle()
                        .stroke(Color(nsColor: .systemBlue), lineWidth: 2)
                )
                .shadow(color: .black.opacity(0.32), radius: 3, y: 1)
                .frame(width: Self.resizeHandleHitSize, height: Self.resizeHandleHitSize)
                .contentShape(Circle())
                .position(position)
        }
    }

    private func resizeHandle(at point: CGPoint, in rect: CGRect) -> SelectionResizeHandle? {
        SelectionResizeHandle.allCases.first { handle in
            let position = handle.position(in: rect)
            let hitRect = CGRect(
                x: position.x - Self.resizeHandleHitSize / 2,
                y: position.y - Self.resizeHandleHitSize / 2,
                width: Self.resizeHandleHitSize,
                height: Self.resizeHandleHitSize
            )
            return hitRect.contains(point)
        }
    }

    private func toolbarPosition(for rect: CGRect, in size: CGSize) -> CGPoint {
        let toolbarWidth: CGFloat = 196
        let toolbarHeight: CGFloat = 40
        let bottomY = rect.maxY + toolbarHeight / 2 + 10
        let topY = rect.minY - toolbarHeight / 2 - 10
        let y = bottomY <= size.height - 10 ? bottomY : max(topY, toolbarHeight / 2 + 10)
        let x = min(max(rect.midX, toolbarWidth / 2 + 10), size.width - toolbarWidth / 2 - 10)
        return CGPoint(x: x, y: y)
    }

    private func displayRect(fromLocalRect rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX,
            y: rect.minY,
            width: rect.width,
            height: rect.height
        )
    }

    private static let annotationTextSize: CGFloat = 18
    private static let textFieldSize = CGSize(width: 180, height: 34)
    private static let minimumSelectionLength: CGFloat = 4
    private static let resizeHandleVisibleSize: CGFloat = 10
    private static let resizeHandleHitSize: CGFloat = 26
}

private struct ScreenshotToolbarIconButtonStyle: ButtonStyle {
    var isActive = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(
                Circle()
                    .fill(backgroundColor(isPressed: configuration.isPressed))
            )
            .overlay(
                Circle()
                    .stroke(strokeColor(isPressed: configuration.isPressed), lineWidth: 1)
            )
            .contentShape(Circle())
    }

    private func backgroundColor(isPressed: Bool) -> Color {
        if isActive {
            return Color(nsColor: .systemRed).opacity(isPressed ? 0.42 : 0.34)
        }

        return Color.white.opacity(isPressed ? 0.24 : 0.12)
    }

    private func strokeColor(isPressed: Bool) -> Color {
        if isActive {
            return Color(nsColor: .systemRed).opacity(isPressed ? 0.74 : 0.58)
        }

        return Color.white.opacity(isPressed ? 0.32 : 0.16)
    }
}

private enum ScreenshotToolbarItem: Hashable {
    case close
    case annotate
    case text
    case pin
    case copy

    var tooltip: String {
        switch self {
        case .close:
            return L10n.string("Close (Esc)")
        case .annotate:
            return L10n.string("Rectangle (R)")
        case .text:
            return L10n.string("Text (T)")
        case .pin:
            return L10n.string("Pin (P)")
        case .copy:
            return L10n.string("Copy (Cmd+C)")
        }
    }

    var tooltipOffsetX: CGFloat {
        switch self {
        case .close:
            return -72
        case .annotate:
            return -36
        case .text:
            return 0
        case .pin:
            return 36
        case .copy:
            return 72
        }
    }
}

private enum ScreenshotAnnotationMode {
    case selection
    case rectangle
    case text

    var isAnnotationTool: Bool {
        switch self {
        case .rectangle, .text:
            return true
        case .selection:
            return false
        }
    }
}

private enum SelectionResizeHandle: CaseIterable, Identifiable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    var id: Self { self }

    var cursorKind: ScreenshotCursorKind {
        switch self {
        case .topLeft, .bottomRight:
            return .resizeDiagonalDown
        case .topRight, .bottomLeft:
            return .resizeDiagonalUp
        }
    }

    func position(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft:
            return CGPoint(x: rect.minX, y: rect.minY)
        case .topRight:
            return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomLeft:
            return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomRight:
            return CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }
}

private enum ScreenshotCursorKind: Equatable {
    case arrow
    case crosshair
    case text
    case drawing
    case moveHover
    case moveActive
    case resizeDiagonalDown
    case resizeDiagonalUp

    @MainActor
    func apply() {
        switch self {
        case .arrow:
            NSCursor.arrow.set()
        case .crosshair:
            NSCursor.crosshair.set()
        case .text:
            NSCursor.iBeam.set()
        case .drawing:
            NSCursor.frameResize(position: .topLeft, directions: .all).set()
        case .moveHover:
            NSCursor.openHand.set()
        case .moveActive:
            NSCursor.closedHand.set()
        case .resizeDiagonalDown:
            NSCursor.frameResize(position: .topLeft, directions: .all).set()
        case .resizeDiagonalUp:
            NSCursor.frameResize(position: .topRight, directions: .all).set()
        }
    }
}

private struct CrosshairCursor: View {
    let location: CGPoint

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.black.opacity(0.72))
                .frame(width: 3, height: 31)
            Rectangle()
                .fill(.black.opacity(0.72))
                .frame(width: 31, height: 3)
            Rectangle()
                .fill(.white)
                .frame(width: 1.5, height: 29)
            Rectangle()
                .fill(.white)
                .frame(width: 29, height: 1.5)
            Circle()
                .stroke(.white, lineWidth: 1.5)
                .frame(width: 7, height: 7)
        }
        .shadow(color: .black.opacity(0.42), radius: 2, y: 1)
        .position(location)
    }
}

private struct CursorInspector: View {
    let screenImage: CGImage?
    let location: CGPoint
    let canvasSize: CGSize
    let copiedColorHex: String?

    var body: some View {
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

            Text(pixelColor?.hexString ?? "#------")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: .infinity)

            Text(statusText)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(statusColor)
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
        if let screenImage, let croppedImage = screenImage.cropping(to: previewSourceRect(in: screenImage)) {
            Image(decorative: croppedImage, scale: 1)
                .resizable()
                .interpolation(.none)
                .antialiased(false)
                .aspectRatio(contentMode: .fill)
                .frame(width: Self.previewSize, height: Self.previewSize)
                .clipped()
        } else {
            Color.black.opacity(0.68)
                .overlay(
                    Image(systemName: "eye.slash")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                )
        }
    }

    private var pixelColor: ScreenshotPixelColor? {
        guard let screenImage else {
            return nil
        }

        return screenImage.pixelColor(at: imagePoint(in: screenImage))
    }

    private var statusText: String {
        if copiedColorHex == pixelColor?.hexString {
            return L10n.string("Copied")
        }

        return L10n.string("Press C to copy")
    }

    private var statusColor: Color {
        copiedColorHex == pixelColor?.hexString ? Color(nsColor: .systemGreen) : .white.opacity(0.68)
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

    private func imagePoint(in image: CGImage) -> CGPoint {
        CGPoint(
            x: min(max(location.x / max(canvasSize.width, 1) * CGFloat(image.width), 0), CGFloat(image.width - 1)),
            y: min(max(location.y / max(canvasSize.height, 1) * CGFloat(image.height), 0), CGFloat(image.height - 1))
        )
    }

    private static let previewSize: CGFloat = 78
    private static let previewScale: CGFloat = 6
    private static let containerSize = CGSize(width: 92, height: 128)
    private static let cursorOffset = CGSize(width: 18, height: 20)
    private static let edgePadding: CGFloat = 10
}

private struct ScreenshotPixelColor {
    var red: UInt8
    var green: UInt8
    var blue: UInt8

    var hexString: String {
        String(format: "#%02X%02X%02X", red, green, blue)
    }
}

private extension CGImage {
    func pixelColor(at point: CGPoint) -> ScreenshotPixelColor? {
        let x = min(max(Int(point.x.rounded(.down)), 0), width - 1)
        let y = min(max(Int(point.y.rounded(.down)), 0), height - 1)

        guard
            let dataProvider,
            let data = dataProvider.data,
            let pointer = CFDataGetBytePtr(data)
        else {
            return sampledPixelColor(atX: x, y: y)
        }

        let bytesPerPixel = max(bitsPerPixel / 8, 1)
        let offset = y * bytesPerRow + x * bytesPerPixel
        guard offset + min(bytesPerPixel, 4) <= CFDataGetLength(data) else {
            return sampledPixelColor(atX: x, y: y)
        }

        switch (bitmapInfo.pixelFormat, bytesPerPixel) {
        case (.rgba, 4...):
            return ScreenshotPixelColor(red: pointer[offset], green: pointer[offset + 1], blue: pointer[offset + 2])
        case (.bgra, 4...):
            return ScreenshotPixelColor(red: pointer[offset + 2], green: pointer[offset + 1], blue: pointer[offset])
        case (.argb, 4...):
            return ScreenshotPixelColor(red: pointer[offset + 1], green: pointer[offset + 2], blue: pointer[offset + 3])
        case (.abgr, 4...):
            return ScreenshotPixelColor(red: pointer[offset + 3], green: pointer[offset + 2], blue: pointer[offset + 1])
        case (_, 3):
            return ScreenshotPixelColor(red: pointer[offset], green: pointer[offset + 1], blue: pointer[offset + 2])
        default:
            return sampledPixelColor(atX: x, y: y)
        }
    }

    private func sampledPixelColor(atX x: Int, y: Int) -> ScreenshotPixelColor? {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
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

        context.translateBy(x: CGFloat(-x), y: CGFloat(y - height + 1))
        context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ScreenshotPixelColor(red: pixel[0], green: pixel[1], blue: pixel[2])
    }
}

private enum ScreenshotPixelFormat {
    case rgba
    case bgra
    case argb
    case abgr
    case unknown
}

private extension CGBitmapInfo {
    var pixelFormat: ScreenshotPixelFormat {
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
        default:
            return .unknown
        }
    }
}

private struct ScreenshotMouseTrackingView: NSViewRepresentable {
    var onHover: (HoverPhase) -> Void

    func makeNSView(context: Context) -> ScreenshotMouseTrackingNSView {
        let view = ScreenshotMouseTrackingNSView()
        view.onHover = onHover
        return view
    }

    func updateNSView(_ nsView: ScreenshotMouseTrackingNSView, context: Context) {
        nsView.onHover = onHover
    }

    static func dismantleNSView(_ nsView: ScreenshotMouseTrackingNSView, coordinator: ()) {
        nsView.onHover = nil
    }
}

// Keep the custom cursor tied to AppKit mouse events rather than SwiftUI hover
// delivery, which can stop updating in borderless screenshot windows.
final class ScreenshotMouseTrackingNSView: NSView {
    var onHover: ((HoverPhase) -> Void)?
    private var mouseTrackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func updateTrackingAreas() {
        if let mouseTrackingArea {
            removeTrackingArea(mouseTrackingArea)
        }
        super.updateTrackingAreas()

        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        mouseTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        onHover?(.active(convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        onHover?(.ended)
    }
}

private struct CursorVisibilityView: NSViewRepresentable {
    var isHidden: Bool

    func makeNSView(context: Context) -> CursorVisibilityNSView {
        let view = CursorVisibilityNSView()
        view.setHidden(isHidden)
        return view
    }

    func updateNSView(_ nsView: CursorVisibilityNSView, context: Context) {
        nsView.setHidden(isHidden)
    }

    static func dismantleNSView(_ nsView: CursorVisibilityNSView, coordinator: ()) {
        nsView.restoreCursorIfNeeded()
    }
}

private final class CursorVisibilityNSView: NSView {
    private var isCursorHidden = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            restoreCursorIfNeeded()
        }
    }

    fileprivate func setHidden(_ shouldHide: Bool) {
        guard shouldHide != isCursorHidden else {
            return
        }

        if shouldHide {
            NSCursor.hide()
            isCursorHidden = true
        } else {
            NSCursor.unhide()
            isCursorHidden = false
        }
    }

    fileprivate func restoreCursorIfNeeded() {
        setHidden(false)
    }

    deinit {
        if isCursorHidden {
            NSCursor.unhide()
        }
    }
}

private struct ScreenshotShortcutHandlingView: NSViewRepresentable {
    var isTextFieldFocused: Bool
    var cancel: () -> Bool
    var rectangle: () -> Bool
    var text: () -> Bool
    var copy: () -> Bool
    var pin: () -> Bool
    var copyColor: () -> Bool
    var undo: () -> Bool

    func makeNSView(context: Context) -> ShortcutHandlingNSView {
        let view = ShortcutHandlingNSView()
        view.handlers = context.coordinator
        return view
    }

    func updateNSView(_ nsView: ShortcutHandlingNSView, context: Context) {
        context.coordinator.isTextFieldFocused = isTextFieldFocused
        context.coordinator.cancel = cancel
        context.coordinator.rectangle = rectangle
        context.coordinator.text = text
        context.coordinator.copy = copy
        context.coordinator.pin = pin
        context.coordinator.copyColor = copyColor
        context.coordinator.undo = undo
    }

    static func dismantleNSView(_ nsView: ShortcutHandlingNSView, coordinator: Coordinator) {
        nsView.removeMonitor()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            isTextFieldFocused: isTextFieldFocused,
            cancel: cancel,
            rectangle: rectangle,
            text: text,
            copy: copy,
            pin: pin,
            copyColor: copyColor,
            undo: undo
        )
    }

    final class Coordinator {
        var isTextFieldFocused: Bool
        var cancel: () -> Bool
        var rectangle: () -> Bool
        var text: () -> Bool
        var copy: () -> Bool
        var pin: () -> Bool
        var copyColor: () -> Bool
        var undo: () -> Bool

        init(
            isTextFieldFocused: Bool,
            cancel: @escaping () -> Bool,
            rectangle: @escaping () -> Bool,
            text: @escaping () -> Bool,
            copy: @escaping () -> Bool,
            pin: @escaping () -> Bool,
            copyColor: @escaping () -> Bool,
            undo: @escaping () -> Bool
        ) {
            self.isTextFieldFocused = isTextFieldFocused
            self.cancel = cancel
            self.rectangle = rectangle
            self.text = text
            self.copy = copy
            self.pin = pin
            self.copyColor = copyColor
            self.undo = undo
        }

        @discardableResult
        func handle(_ event: NSEvent) -> Bool {
            guard event.type == .keyDown else {
                return false
            }

            if event.keyCode == Self.escapeKeyCode {
                return cancel()
            }

            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if modifiers == .command, let character = event.charactersIgnoringModifiers?.lowercased() {
                switch character {
                case "c":
                    return copy()
                case "z":
                    return undo()
                default:
                    break
                }
            }

            guard !isTextFieldFocused, modifiers.isEmpty else {
                return false
            }

            switch event.charactersIgnoringModifiers?.lowercased() {
            case "c":
                return copyColor()
            case "p":
                return pin()
            case "r":
                return rectangle()
            case "t":
                return text()
            default:
                return false
            }
        }

        private static let escapeKeyCode: UInt16 = 53
    }
}

private final class ShortcutHandlingNSView: NSView {
    weak var handlers: ScreenshotShortcutHandlingView.Coordinator?
    private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else {
            removeMonitor()
            return
        }

        guard monitor == nil else {
            return
        }

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handlers?.handle(event) == true ? nil : event
        }
    }

    fileprivate func removeMonitor() {
        guard let monitor else {
            return
        }

        NSEvent.removeMonitor(monitor)
        self.monitor = nil
    }
}

private struct SelectionMask: Shape {
    let rect: CGRect

    func path(in frame: CGRect) -> Path {
        var path = Path()
        path.addRect(frame)
        path.addRect(rect)
        return path
    }
}
