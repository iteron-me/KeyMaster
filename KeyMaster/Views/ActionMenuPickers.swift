import AppKit
import SwiftUI

struct HistoryActionMenuRow: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let isSelected: Bool
    let select: () -> Void
    let delete: (() -> Void)?
}

struct AppActionPicker: View {
    let selectedBundleIdentifier: String?
    let select: (InstalledApp) -> Void

    @EnvironmentObject private var appState: AppState
    @State private var query = ""

    var body: some View {
        let filteredApps = matchingApps

        VStack(spacing: 8) {
            ActionMenuSearchField(placeholder: L10n.string("Search apps"), text: $query)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if filteredApps.isEmpty {
                        ActionMenuEmptyState(
                            title: appState.installedApps.isEmpty
                                ? L10n.string("Loading Apps...")
                                : L10n.string("No Apps Found")
                        )
                    } else {
                        ForEach(filteredApps) { app in
                            ActionMenuRow(
                                title: app.name,
                                subtitle: nil,
                                isSelected: app.bundleIdentifier == selectedBundleIdentifier,
                                select: { select(app) }
                            ) { _ in
                                AppIconView(
                                    bundleIdentifier: app.bundleIdentifier,
                                    path: app.url.path,
                                    size: 18
                                )
                            }
                            .help(app.name)
                        }
                    }
                }
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var matchingApps: [InstalledApp] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else {
            return appState.installedApps
        }
        return appState.installedApps.filter {
            $0.name.localizedCaseInsensitiveContains(trimmedQuery)
                || $0.bundleIdentifier.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }
}

struct BuiltInActionsPicker: View {
    let currentAction: KeyAction?
    let select: (KeyAction) -> Void

    @State private var query = ""

    private struct ActionItem: Identifiable {
        let id: String
        let title: String
        let subtitle: String?
        let systemImage: String
        let action: KeyAction
    }

    var body: some View {
        let tools = filtered(toolItems)
        let windows = filtered(windowItems)

        VStack(spacing: 8) {
            ActionMenuSearchField(placeholder: L10n.string("Search actions"), text: $query)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if !tools.isEmpty {
                        ActionMenuSectionLabel(title: L10n.string("Built-in Tools"))
                        ForEach(tools) { item in
                            actionRow(item)
                        }
                    }

                    if !windows.isEmpty {
                        ActionMenuSectionLabel(title: L10n.string("Window Management"))
                        ForEach(windows) { item in
                            actionRow(item)
                        }
                    }

                    if tools.isEmpty && windows.isEmpty {
                        ActionMenuEmptyState(title: L10n.string("No matching actions"))
                    }
                }
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func actionRow(_ item: ActionItem) -> some View {
        ActionMenuRow(
            title: item.title,
            subtitle: item.subtitle,
            isSelected: isSelected(item.action),
            select: { select(item.action) }
        ) { isHovered in
            Image(systemName: item.systemImage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isHovered ? .white : Color.accentColor)
        }
    }

    private func isSelected(_ action: KeyAction) -> Bool {
        guard let currentAction else { return false }
        switch (currentAction, action) {
        case (.lockScreen, .lockScreen):
            return true
        case (.runTool(let lhs), .runTool(let rhs)):
            return lhs.toolID == rhs.toolID && lhs.configuration == rhs.configuration
        default:
            return false
        }
    }

    private func filtered(_ items: [ActionItem]) -> [ActionItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items.filter { item in
            item.title.localizedCaseInsensitiveContains(trimmed)
                || (item.subtitle?.localizedCaseInsensitiveContains(trimmed) == true)
        }
    }

    private var toolItems: [ActionItem] {
        let registered = ToolRegistry.shared.tools.map { tool in
            ActionItem(
                id: tool.id,
                title: tool.title,
                subtitle: tool.subtitle,
                systemImage: tool.systemImage,
                action: .runTool(tool.defaultInvocation)
            )
        }
        let lock = ActionItem(
            id: "builtin.lockScreen",
            title: KeyAction.lockScreenDisplayTitle,
            subtitle: nil,
            systemImage: "lock.fill",
            action: .lockScreen
        )
        return registered + [lock]
    }

    private var windowItems: [ActionItem] {
        WindowManagementOperation.allCases.map { operation in
            ActionItem(
                id: "window.\(operation.rawValue)",
                title: operation.title,
                subtitle: nil,
                systemImage: operation.systemImage,
                action: .runTool(operation.invocation)
            )
        }
    }
}

struct AdvancedActionPicker: View {
    let selectedKeyStroke: KeyStroke?
    let commandRows: [HistoryActionMenuRow]
    let saveKeyStroke: (KeyStroke) -> Void
    let saveNewCommand: (String, String) -> Void

    @EnvironmentObject private var appState: AppState
    @StateObject private var captureSession = ShortcutCaptureSession()
    @State private var capturedKeyStroke: KeyStroke?

    private var currentKeyStroke: KeyStroke? {
        capturedKeyStroke ?? selectedKeyStroke
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                ActionMenuSectionLabel(title: L10n.string("Send Keystroke"))
                    .padding(.top, -4)

                HStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "keyboard")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.accentColor)

                        Text(
                            captureSession.isCapturing
                                ? L10n.string("Press Target Keys...")
                                : (currentKeyStroke?.displayTitle ?? L10n.string("Not set"))
                        )
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(captureSession.isCapturing ? Color.accentColor : (currentKeyStroke == nil ? .secondary : .primary))
                        .lineLimit(1)

                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .background(
                        captureSession.isCapturing ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.055),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                captureSession.isCapturing ? Color.accentColor : Color.primary.opacity(0.09),
                                lineWidth: 1
                            )
                            .allowsHitTesting(false)
                    }

                    Button(captureSession.isCapturing ? L10n.string("Cancel") : L10n.string("Record")) {
                        toggleCapture()
                    }
                    .buttonStyle(ActionMenuCompactButtonStyle(role: .secondary))

                    if let currentKeyStroke, !captureSession.isCapturing {
                        Button(L10n.string("Save")) {
                            saveKeyStroke(currentKeyStroke)
                        }
                        .buttonStyle(ActionMenuCompactButtonStyle(role: .primary))
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                ActionMenuSectionLabel(title: L10n.string("Shell Commands"))
                    .padding(.top, -4)

                HistoryActionPicker(
                    emptyTitle: L10n.string("No Command History"),
                    addTitle: L10n.string("New Command"),
                    valuePlaceholder: L10n.string("Command"),
                    iconName: "terminal",
                    rows: commandRows,
                    isValid: { name, value in !name.isEmpty && !value.isEmpty },
                    saveNewItem: saveNewCommand
                )
            }
            .frame(maxHeight: .infinity)
        }
        .onAppear {
            capturedKeyStroke = selectedKeyStroke
        }
        .onChange(of: selectedKeyStroke) { _, newValue in
            capturedKeyStroke = newValue
            captureSession.stop()
        }
        .onDisappear {
            captureSession.stop()
        }
    }

    private func toggleCapture() {
        if captureSession.isCapturing {
            captureSession.stop()
        } else {
            captureSession.start(appState: appState) { keyStroke in
                capturedKeyStroke = keyStroke
            }
        }
    }
}

struct HistoryActionPicker: View {
    let emptyTitle: String
    let addTitle: String
    let valuePlaceholder: String
    var initialValue = ""
    let iconName: String
    let rows: [HistoryActionMenuRow]
    let isValid: (String, String) -> Bool
    let saveNewItem: (String, String) -> Void

    @State private var isAdding = false

    var body: some View {
        VStack(spacing: 8) {
            if isAdding {
                HistoryAddItemCard(
                    title: addTitle,
                    valuePlaceholder: valuePlaceholder,
                    initialValue: initialValue,
                    iconName: iconName,
                    isValid: isValid,
                    cancel: { isAdding = false },
                    save: { name, value in
                        isAdding = false
                        saveNewItem(name, value)
                    }
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        if rows.isEmpty {
                            ActionMenuEmptyState(title: emptyTitle)
                        } else {
                            ForEach(rows) { row in
                                ActionMenuRow(
                                    title: row.title,
                                    subtitle: row.subtitle,
                                    isSelected: row.isSelected,
                                    select: row.select,
                                    delete: row.delete
                                ) { isHovered in
                                    Image(systemName: iconName)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(isHovered ? .white : Color.accentColor)
                                }
                                .help(row.subtitle)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(maxHeight: .infinity)

                Button {
                    isAdding = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text(addTitle)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(ActionMenuCompactButtonStyle(role: .secondary))
            }
        }
    }
}

private struct HistoryAddItemCard: View {
    let title: String
    let valuePlaceholder: String
    let initialValue: String
    let iconName: String
    let isValid: (String, String) -> Bool
    let cancel: () -> Void
    let save: (String, String) -> Void

    @State private var name = ""
    @State private var value = ""
    @FocusState private var focusedField: Field?

    private enum Field {
        case name
        case value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: iconName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)

                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))

                Spacer()
            }

            plainField(L10n.string("Name"), text: $name, field: .name)
                .onSubmit { focusedField = .value }

            plainField(valuePlaceholder, text: $value, field: .value)
                .onSubmit(submitIfValid)

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Spacer()
                Button(L10n.string("Cancel"), action: cancel)
                    .buttonStyle(ActionMenuCompactButtonStyle(role: .secondary))

                Button(L10n.string("Save"), action: submitIfValid)
                    .buttonStyle(ActionMenuCompactButtonStyle(role: .primary))
                    .disabled(!canSave)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .onAppear {
            value = initialValue
            DispatchQueue.main.async {
                focusedField = .name
            }
        }
        .onExitCommand(perform: cancel)
    }

    private func plainField(
        _ placeholder: String,
        text: Binding<String>,
        field: Field
    ) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        focusedField == field ? Color.accentColor : Color.primary.opacity(0.10),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            }
            .focused($focusedField, equals: field)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedValue: String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        isValid(trimmedName, trimmedValue)
    }

    private func submitIfValid() {
        guard canSave else { return }
        save(trimmedName, trimmedValue)
    }
}

@MainActor
private final class ShortcutCaptureSession: ObservableObject {
    @Published private(set) var isCapturing = false

    private nonisolated(unsafe) var monitor: Any?
    private weak var appState: AppState?
    private var captureToken: UUID?

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        if let appState, let captureToken {
            Task { @MainActor in
                appState.endShortcutCapture(captureToken)
            }
        }
    }

    func start(appState: AppState, onCapture: @escaping @MainActor (KeyStroke) -> Void) {
        stop()
        self.appState = appState
        captureToken = appState.beginShortcutCapture()
        isCapturing = true

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53, ModifierLayerMonitor.modifiers(from: event.modifierFlags).isEmpty {
                self.stop()
                return nil
            }
            guard let keyStroke = KeyStroke(event: event) else {
                return event
            }
            self.stop()
            onCapture(keyStroke)
            return nil
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if let captureToken, let appState {
            self.captureToken = nil
            appState.endShortcutCapture(captureToken)
        }
        if isCapturing {
            isCapturing = false
        }
    }
}

private extension KeyStroke {
    init?(event: NSEvent) {
        let keyCode = Int(event.keyCode)
        guard !Self.modifierKeyCodes.contains(keyCode) else {
            return nil
        }

        self.init(
            modifiers: ModifierLayerMonitor.modifiers(from: event.modifierFlags),
            keyCode: keyCode,
            keyDisplayName: KeyCatalog.displayName(forKeyCode: keyCode)
        )
    }

    private static let modifierKeyCodes: Set<Int> = [55, 54, 59, 62, 58, 61, 56, 60]
}
