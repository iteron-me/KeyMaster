import AppKit
import ApplicationServices
import SwiftUI

@MainActor
final class ApplicationCommandPaletteController: NSObject, NSWindowDelegate {
    static let shared = ApplicationCommandPaletteController()

    private var window: FloatingPanel?
    private var state: ApplicationCommandPaletteState?
    private var menuSession: ApplicationMenuSession?
    private var scanTask: Task<Void, Never>?
    private var executionTask: Task<Void, Never>?
    private var activationID: UUID?
    private var targetProcessID: pid_t?
    private var paletteTopEdge: CGFloat?
    private let dismissMonitor = PanelDismissMonitor()

    func toggle() {
        window?.isVisible == true ? close() : show()
    }

    func close() {
        scanTask?.cancel()
        executionTask?.cancel()
        scanTask = nil
        executionTask = nil
        activationID = nil
        targetProcessID = nil
        paletteTopEdge = nil
        dismissMonitor.stop()

        let session = menuSession
        menuSession = nil
        Task {
            await session?.clear()
        }

        let window = window
        self.window = nil
        state = nil
        window?.delegate = nil
        window?.orderOut(nil)
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === window else {
            return
        }
        close()
    }

    private func show() {
        let target = captureTarget()
        let fallbackScreen = NSScreen.main ?? NSScreen.screens.first

        guard let target, let screen = target.screen ?? fallbackScreen else {
            return
        }

        let state = ApplicationCommandPaletteState(
            applicationName: target.applicationName,
            applicationIcon: target.applicationIcon
        )
        let window = makeWindow(state: state)
        position(window, on: screen)

        self.state = state
        self.window = window
        targetProcessID = target.processID

        dismissMonitor.start(
            window: window,
            onOutsideClick: { [weak self] in self?.close() },
            onOtherAppActivated: { [weak self] activatedProcessID in
                guard let self,
                      self.executionTask == nil,
                      let targetProcessID = self.targetProcessID,
                      activatedProcessID != targetProcessID
                else {
                    return
                }
                self.close()
            },
            onKeyDown: { [weak self] event in
                self?.handleKeyDown(event) ?? false
            }
        )

        window.orderFrontRegardless()
        window.makeKey()

        guard let processID = target.processID else {
            state.fail(L10n.string("No active app"))
            return
        }

        guard PermissionService().currentStatus().isAccessibilityTrusted else {
            state.fail(L10n.string("Accessibility permission required"))
            return
        }

        startScan(processID: processID)
    }

    private func startScan(processID: pid_t) {
        let activationID = UUID()
        let session = ApplicationMenuSession(processID: processID)
        self.activationID = activationID
        menuSession = session

        scanTask = Task { [weak self] in
            let commands = await session.scan()
            guard !Task.isCancelled, self?.activationID == activationID else {
                return
            }

            self?.state?.finish(commands: commands)
            self?.scanTask = nil
        }
    }

    private func execute(commandID: UUID) {
        guard executionTask == nil,
              let state,
              let command = state.command(withID: commandID),
              let session = menuSession,
              let activationID
        else {
            return
        }

        guard command.isEnabled else {
            state.fail(L10n.string("Command unavailable"))
            return
        }

        window?.resignKey()
        if let targetProcessID,
           let targetApplication = NSRunningApplication(processIdentifier: targetProcessID) {
            targetApplication.activate()
        }
        executionTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(40))
            } catch {
                return
            }
            guard !Task.isCancelled, self?.activationID == activationID else {
                return
            }

            let succeeded = await session.perform(commandID: commandID)
            guard !Task.isCancelled, self?.activationID == activationID else {
                return
            }

            self?.executionTask = nil
            if succeeded {
                self?.close()
            } else {
                self?.state?.fail(L10n.string("Command unavailable"))
                NSApp.activate(ignoringOtherApps: true)
                self?.window?.orderFrontRegardless()
                self?.window?.makeKey()
            }
        }
    }

    private func makeWindow(state: ApplicationCommandPaletteState) -> FloatingPanel {
        let view = ApplicationCommandPaletteView(
            state: state,
            execute: { [weak self] commandID in self?.execute(commandID: commandID) },
            resize: { [weak self] height in self?.resizeWindow(to: height) }
        )
        let controller = FloatingPanel.makeTransparentHostingController(
            rootView: view,
            size: Self.initialContentSize
        )
        let window = FloatingPanel(contentRect: NSRect(origin: .zero, size: Self.initialContentSize))
        window.delegate = self
        window.contentViewController = controller
        window.hasShadow = true
        window.level = .floating
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.transient, .canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return window
    }

    private func position(_ window: NSWindow, on screen: NSScreen) {
        let visibleFrame = screen.visibleFrame
        let size = window.frame.size
        let preferredTop = visibleFrame.minY + visibleFrame.height * Self.verticalPositionRatio
        let top = min(
            max(
                preferredTop,
                visibleFrame.minY + ApplicationCommandPaletteMetrics.maxContentHeight + Self.screenPadding
            ),
            visibleFrame.maxY - Self.screenPadding
        )
        let minX = visibleFrame.minX + Self.screenPadding
        let maxX = max(minX, visibleFrame.maxX - size.width - Self.screenPadding)
        let origin = NSPoint(
            x: min(max(visibleFrame.midX - size.width / 2, minX), maxX),
            y: top - size.height
        )
        window.setFrame(NSRect(origin: origin, size: size), display: false)
        paletteTopEdge = top
    }

    private func resizeWindow(to height: CGFloat) {
        guard let window,
              let paletteTopEdge,
              abs(window.frame.height - height) > 0.5
        else {
            return
        }

        var frame = window.frame
        frame.origin.y = ApplicationCommandPaletteMetrics.originY(
            topEdge: paletteTopEdge,
            height: height
        )
        frame.size.height = height
        window.setFrame(frame, display: true)
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let disallowedModifiers = event.modifierFlags.intersection([.command, .option, .control])
        guard disallowedModifiers.isEmpty,
              let command = ApplicationCommandPaletteKeyCommand(keyCode: event.keyCode)
        else {
            return false
        }

        switch command {
        case .execute:
            if let selectedID = state?.selectedID {
                execute(commandID: selectedID)
            }
        case .moveSelection(let offset):
            state?.moveSelection(by: offset)
        case .close:
            close()
        }
        return true
    }

    private func captureTarget() -> ApplicationCommandTarget? {
        guard let application = AccessibilityService.frontmostInspectableApplication() else {
            return ApplicationCommandTarget(
                processID: nil,
                applicationName: L10n.string("App Commands"),
                applicationIcon: NSImage(
                    systemSymbolName: "command.square",
                    accessibilityDescription: L10n.string("App Commands")
                ) ?? NSImage(),
                screen: NSScreen.main
            )
        }

        let processID = application.processIdentifier
        let targetScreen = AccessibilityService.focusedWindowFrame(for: processID)
            .flatMap { DisplayGeometry.screenContaining(quartzRect: $0) }
            ?? AccessibilityService.topmostWindowBounds(for: processID)
            .flatMap { DisplayGeometry.screenContaining(quartzRect: $0) }
            ?? NSScreen.main

        return ApplicationCommandTarget(
            processID: processID,
            applicationName: application.localizedName ?? L10n.string("Application"),
            applicationIcon: application.icon ?? NSImage(),
            screen: targetScreen
        )
    }

    private static let initialContentSize = NSSize(
        width: ApplicationCommandPaletteMetrics.width,
        height: ApplicationCommandPaletteMetrics.searchHeight
    )
    private static let screenPadding: CGFloat = 12
    private static let verticalPositionRatio: CGFloat = 0.68
}

enum ApplicationCommandPaletteMetrics {
    static let width: CGFloat = 640
    static let searchHeight: CGFloat = 66
    static let rowHeight: CGFloat = 64
    static let statusHeight: CGFloat = 58
    static let resultsPadding: CGFloat = 8
    static let dividerHeight: CGFloat = 1
    static let maxVisibleResults = 8
    static let maxContentHeight = searchHeight
        + dividerHeight
        + CGFloat(maxVisibleResults) * rowHeight
        + resultsPadding

    static func contentHeight(hasQuery: Bool, resultCount: Int) -> CGFloat {
        guard hasQuery else {
            return searchHeight
        }
        let resultsHeight = resultCount > 0
            ? CGFloat(min(resultCount, maxVisibleResults)) * rowHeight + resultsPadding
            : statusHeight
        return searchHeight + dividerHeight + resultsHeight
    }

    static func originY(topEdge: CGFloat, height: CGFloat) -> CGFloat {
        topEdge - height
    }
}

enum ApplicationCommandPaletteKeyCommand: Equatable {
    case execute
    case moveSelection(Int)
    case close

    init?(keyCode: UInt16) {
        switch keyCode {
        case 36, 76:
            self = .execute
        case 125:
            self = .moveSelection(1)
        case 126:
            self = .moveSelection(-1)
        case 53:
            self = .close
        default:
            return nil
        }
    }
}

@MainActor
private final class ApplicationCommandPaletteState: ObservableObject {
    enum Phase: Equatable {
        case scanning
        case ready
        case failed(String)
    }

    let applicationName: String
    let applicationIcon: NSImage
    @Published var query = "" {
        didSet {
            if case .failed = phase, !commands.isEmpty {
                phase = .ready
            }
            refreshResults()
        }
    }
    @Published private(set) var results: [ApplicationMenuCommand] = []
    @Published private(set) var selectedID: UUID?
    @Published private(set) var phase: Phase = .scanning
    private var commands: [ApplicationMenuCommand] = []

    init(applicationName: String, applicationIcon: NSImage) {
        self.applicationName = applicationName
        self.applicationIcon = applicationIcon
    }

    func finish(commands: [ApplicationMenuCommand]) {
        self.commands = commands
        phase = commands.isEmpty ? .failed(L10n.string("No menu commands found")) : .ready
        refreshResults()
    }

    func fail(_ message: String) {
        phase = .failed(message)
    }

    func command(withID id: UUID) -> ApplicationMenuCommand? {
        results.first { $0.id == id }
    }

    func select(_ id: UUID) {
        selectedID = id
    }

    func moveSelection(by offset: Int) {
        guard !results.isEmpty else {
            selectedID = nil
            return
        }

        let currentIndex = selectedID.flatMap { id in results.firstIndex { $0.id == id } } ?? 0
        let nextIndex = min(max(currentIndex + offset, 0), results.count - 1)
        selectedID = results[nextIndex].id
    }

    private func refreshResults() {
        results = ApplicationMenuSearch.results(for: query, in: commands, limit: 80)
        if !results.contains(where: { $0.id == selectedID }) {
            selectedID = results.first?.id
        }
    }
}

private struct ApplicationCommandPaletteView: View {
    @ObservedObject var state: ApplicationCommandPaletteState
    let execute: (UUID) -> Void
    let resize: (CGFloat) -> Void
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchField
            if hasQuery {
                Rectangle()
                    .fill(Color.primary.opacity(0.10))
                    .frame(height: 1)
                    .padding(.horizontal, 18)
                resultArea
            }
        }
        .frame(width: ApplicationCommandPaletteMetrics.width, height: contentHeight, alignment: .top)
        .background {
            paletteShape
                .fill(.regularMaterial)
                .overlay {
                    paletteShape.fill(Color(nsColor: .windowBackgroundColor).opacity(0.42))
                }
        }
        .overlay {
            paletteShape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        }
        .clipShape(paletteShape)
        .onAppear {
            resize(contentHeight)
            DispatchQueue.main.async {
                searchFocused = true
            }
        }
        .onChange(of: contentHeight) { _, height in
            DispatchQueue.main.async {
                resize(height)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.secondary)

            TextField(L10n.string("Search menu commands"), text: $state.query)
                .textFieldStyle(.plain)
                .font(.system(size: 20))
                .focused($searchFocused)

            trailingStatus
        }
        .padding(.horizontal, 18)
        .frame(height: ApplicationCommandPaletteMetrics.searchHeight)
    }

    private var resultArea: some View {
        Group {
            if state.results.isEmpty {
                HStack(spacing: 8) {
                    if case .scanning = state.phase {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(statusMessage ?? L10n.string("No matching commands"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            Spacer(minLength: 4)
                            ForEach(state.results) { command in
                                commandRow(command)
                                    .id(command.id)
                            }
                            Spacer(minLength: 4)
                        }
                    }
                    .onChange(of: state.selectedID) { _, selectedID in
                        guard let selectedID else { return }
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(selectedID, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: resultAreaHeight)
    }

    private func commandRow(_ command: ApplicationMenuCommand) -> some View {
        let isSelected = command.id == state.selectedID
        let selectionShape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        return Button {
            state.select(command.id)
            execute(command.id)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(command.title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text(command.pathLabel)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if let shortcut = command.shortcut {
                    Text(shortcut)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.primary.opacity(0.72))
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 28)
                        .background {
                            Capsule()
                                .fill(Color.primary.opacity(isSelected ? 0.08 : 0.055))
                        }
                        .overlay {
                            Capsule()
                                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                        }
                }
            }
            .padding(.horizontal, 14)
            .frame(
                maxWidth: .infinity,
                minHeight: ApplicationCommandPaletteMetrics.rowHeight - 6,
                maxHeight: ApplicationCommandPaletteMetrics.rowHeight - 6
            )
            .background {
                if isSelected {
                    selectionShape.fill(Color.primary.opacity(0.11))
                }
            }
            .contentShape(selectionShape)
            .padding(.horizontal, 8)
            .frame(height: ApplicationCommandPaletteMetrics.rowHeight)
            .opacity(command.isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(command.title)
        .accessibilityValue(command.isEnabled ? command.pathLabel : L10n.string("Unavailable"))
    }

    private var statusMessage: String? {
        switch state.phase {
        case .scanning:
            L10n.string("Reading menus...")
        case .failed(let message):
            message
        case .ready:
            !state.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && state.results.isEmpty ? L10n.string("No matching commands") : nil
        }
    }

    @ViewBuilder
    private var trailingStatus: some View {
        if case .scanning = state.phase {
            ProgressView()
                .controlSize(.small)
        }

        if case .failed(let message) = state.phase {
            Text(message)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.red)
                .lineLimit(1)
        } else {
            Image(nsImage: state.applicationIcon)
                .resizable()
                .scaledToFit()
                .frame(width: 24, height: 24)

            Text(state.applicationName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var hasQuery: Bool {
        !state.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var resultAreaHeight: CGFloat {
        contentHeight
            - ApplicationCommandPaletteMetrics.searchHeight
            - ApplicationCommandPaletteMetrics.dividerHeight
    }

    private var contentHeight: CGFloat {
        ApplicationCommandPaletteMetrics.contentHeight(
            hasQuery: hasQuery,
            resultCount: state.results.count
        )
    }

    private var paletteShape: RoundedRectangle {
        RoundedRectangle(
            cornerRadius: 8,
            style: .continuous
        )
    }
}

private struct ApplicationCommandTarget {
    let processID: pid_t?
    let applicationName: String
    let applicationIcon: NSImage
    let screen: NSScreen?
}
