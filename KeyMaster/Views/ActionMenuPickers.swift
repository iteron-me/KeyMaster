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

struct BuiltInToolMenuRow: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let systemImage: String
    let isSelected: Bool
    let select: () -> Void
}

struct AppActionPicker: View {
    let selectedBundleIdentifier: String?
    let select: (InstalledApp) -> Void

    @EnvironmentObject private var appState: AppState
    @State private var query = ""

    var body: some View {
        let filteredApps = matchingApps

        VStack(spacing: 7) {
            TextField(L10n.string("Search apps"), text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                        .allowsHitTesting(false)
                }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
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
                                tint: .accentColor,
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
            .contentShape(Rectangle())
            .background(Color.primary.opacity(0.001))
            .frame(height: ActionMenuMetrics.appListHeight)
        }
        .frame(width: ActionMenuMetrics.submenuWidth)
        .padding(ActionMenuMetrics.padding)
        .actionMenuSurface()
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

struct KeyMappingPicker: View {
    let selectedKeyStroke: KeyStroke?
    let select: (KeyStroke) -> Void

    @EnvironmentObject private var appState: AppState
    @StateObject private var captureSession = ShortcutCaptureSession()
    @State private var capturedKeyStroke: KeyStroke?

    private var currentKeyStroke: KeyStroke? {
        capturedKeyStroke ?? selectedKeyStroke
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: toggleCapture) {
                Label(
                    captureSession.isCapturing ? L10n.string("Press Target Keys") : L10n.string("Record Target"),
                    systemImage: "record.circle"
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(ActionMenuPlainButtonStyle(tint: .purple))

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.string("Target"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    ActionKindIcon(kind: .mapping, color: .purple, size: 18)

                    Text(currentKeyStroke?.displayTitle ?? L10n.string("No target key"))
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)

                    Spacer(minLength: 6)
                }
                .padding(.horizontal, 8)
                .frame(height: 36)
                .background(Color.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            Divider()

            CompactTargetKeyboard(
                modifiers: appState.activeModifiers,
                select: { key in
                    capturedKeyStroke = KeyStroke(
                        modifiers: appState.activeModifiers,
                        keyCode: key.keyCode,
                        keyDisplayName: key.label
                    )
                }
            )

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Spacer()

                Button {
                    if let currentKeyStroke {
                        select(currentKeyStroke)
                    }
                } label: {
                    Label(L10n.string("Save"), systemImage: "checkmark")
                        .frame(width: 68)
                }
                .buttonStyle(ActionMenuFormButtonStyle(tint: .purple, role: .primary))
                .disabled(currentKeyStroke == nil)
            }
        }
        .frame(
            width: ActionMenuMetrics.submenuWidth,
            height: ActionMenuMetrics.submenuHeight - ActionMenuMetrics.padding * 2
        )
        .padding(ActionMenuMetrics.padding)
        .actionMenuSurface()
        .onAppear {
            capturedKeyStroke = selectedKeyStroke
        }
        .onChange(of: selectedKeyStroke) { _, newSelectedKeyStroke in
            capturedKeyStroke = newSelectedKeyStroke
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

private struct CompactTargetKeyboard: View {
    let modifiers: Set<ModifierKey>
    let select: (KeyboardKey) -> Void

    private let rows: [[KeyboardKey]] = [
        Array(KeyCatalog.defaultRows[1][1...10]),
        Array(KeyCatalog.defaultRows[2][1...10]),
        Array(KeyCatalog.defaultRows[3][1...10]),
        Array(KeyCatalog.defaultRows[4][7...10])
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(modifiers.isEmpty ? L10n.string("Click a target key") : L10n.string("\(modifiers.displaySymbols) + click"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            ForEach(rows.indices, id: \.self) { rowIndex in
                HStack(spacing: 4) {
                    ForEach(rows[rowIndex]) { key in
                        Button {
                            select(key)
                        } label: {
                            Text(key.targetPickerLabel)
                                .font(.system(size: 9, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.65)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .buttonStyle(.plain)
                        .frame(width: 22, height: 18)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
        }
    }
}

struct CommandActionPicker: View {
    let toolRows: [BuiltInToolMenuRow]
    let commandRows: [HistoryActionMenuRow]
    let saveNewCommand: (String, String) -> Void

    @State private var isAddingCommand = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !toolRows.isEmpty {
                toolList
            }

            HistoryActionPicker(
                emptyTitle: L10n.string("No Command History"),
                addTitle: L10n.string("New Command"),
                valuePlaceholder: L10n.string("Command"),
                iconName: ActionKind.command.systemImage,
                tint: .orange,
                rows: commandRows,
                contentPadding: 0,
                usesSurface: false,
                historyListHeight: ActionMenuMetrics.commandHistoryListHeight,
                externalIsAdding: $isAddingCommand,
                isValid: { name, value in
                    !name.isEmpty && !value.isEmpty
                },
                saveNewItem: saveNewCommand
            )
        }
        .overlay(alignment: .bottom) {
            if isAddingCommand {
                HistoryAddItemCard(
                    title: L10n.string("New Command"),
                    valuePlaceholder: L10n.string("Command"),
                    initialValue: "",
                    iconName: ActionKind.command.systemImage,
                    tint: .orange,
                    isValid: { name, value in !name.isEmpty && !value.isEmpty },
                    cancel: { isAddingCommand = false },
                    save: { name, value in
                        isAddingCommand = false
                        saveNewCommand(name, value)
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .bottom)))
                .zIndex(2)
            }
        }
        .animation(.easeOut(duration: 0.16), value: isAddingCommand)
        .frame(
            width: ActionMenuMetrics.submenuWidth,
            height: ActionMenuMetrics.commandSubmenuHeight(toolCount: toolRows.count)
                - ActionMenuMetrics.padding * 2,
            alignment: .top
        )
        .padding(ActionMenuMetrics.padding)
        .actionMenuSurface()
    }

    private var toolList: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.string("Built-in Tools"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(toolRows) { row in
                    ActionMenuRow(
                        title: row.title,
                        subtitle: row.subtitle,
                        tint: .orange,
                        isSelected: row.isSelected,
                        select: row.select,
                        delete: nil
                    ) { isHovering in
                        Image(systemName: row.systemImage)
                            .font(.system(size: 13, weight: .semibold))
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(isHovering ? .white : .orange)
                    }
                    .help(row.subtitle ?? row.title)
                }
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

struct HistoryActionPicker: View {
    let emptyTitle: String
    let addTitle: String
    let valuePlaceholder: String
    let initialValue: String
    let iconName: String
    let tint: Color
    let rows: [HistoryActionMenuRow]
    let contentPadding: CGFloat
    let usesSurface: Bool
    let historyListHeight: CGFloat
    var externalIsAdding: Binding<Bool>?
    let isValid: (String, String) -> Bool
    let saveNewItem: (String, String) -> Void

    @State private var internalIsAdding = false

    init(
        emptyTitle: String,
        addTitle: String,
        valuePlaceholder: String,
        initialValue: String = "",
        iconName: String,
        tint: Color,
        rows: [HistoryActionMenuRow],
        contentPadding: CGFloat = ActionMenuMetrics.padding,
        usesSurface: Bool = true,
        historyListHeight: CGFloat = ActionMenuMetrics.historyListHeight,
        externalIsAdding: Binding<Bool>? = nil,
        isValid: @escaping (String, String) -> Bool,
        saveNewItem: @escaping (String, String) -> Void
    ) {
        self.emptyTitle = emptyTitle
        self.addTitle = addTitle
        self.valuePlaceholder = valuePlaceholder
        self.initialValue = initialValue
        self.iconName = iconName
        self.tint = tint
        self.rows = rows
        self.contentPadding = contentPadding
        self.usesSurface = usesSurface
        self.historyListHeight = historyListHeight
        self.externalIsAdding = externalIsAdding
        self.isValid = isValid
        self.saveNewItem = saveNewItem
    }

    var body: some View {
        let picker = VStack(spacing: 6) {
            Button {
                if let externalIsAdding {
                    externalIsAdding.wrappedValue = true
                } else {
                    internalIsAdding = true
                }
            } label: {
                Label(addTitle, systemImage: "plus")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(ActionMenuPlainButtonStyle(tint: tint))

            historyList
        }
        .overlay(alignment: .top) {
            if externalIsAdding == nil, internalIsAdding {
                HistoryAddItemCard(
                    title: addTitle,
                    valuePlaceholder: valuePlaceholder,
                    initialValue: initialValue,
                    iconName: iconName,
                    tint: tint,
                    isValid: isValid,
                    cancel: { internalIsAdding = false },
                    save: { name, value in
                        internalIsAdding = false
                        saveNewItem(name, value)
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                .zIndex(1)
            }
        }
        .animation(.easeOut(duration: 0.16), value: internalIsAdding)
        .frame(width: ActionMenuMetrics.submenuWidth)
        .padding(contentPadding)

        if usesSurface {
            picker.actionMenuSurface()
        } else {
            picker
        }
    }

    private var historyList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if rows.isEmpty {
                    ActionMenuEmptyState(title: emptyTitle)
                } else {
                    ForEach(rows) { row in
                        ActionMenuRow(
                            title: row.title,
                            subtitle: row.subtitle,
                            tint: tint,
                            isSelected: row.isSelected,
                            select: row.select,
                            delete: row.delete
                        ) { isHovering in
                            Image(systemName: iconName)
                                .font(.system(size: 13, weight: .semibold))
                                .symbolRenderingMode(.monochrome)
                                .foregroundStyle(isHovering ? .white : tint)
                        }
                        .help(row.subtitle)
                    }
                }
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .contentShape(Rectangle())
        .background(Color.primary.opacity(0.001))
        .defaultScrollAnchor(.top)
        .frame(height: rows.isEmpty ? min(76, historyListHeight) : historyListHeight)
    }
}

private struct HistoryAddItemCard: View {
    let title: String
    let valuePlaceholder: String
    let initialValue: String
    let iconName: String
    let tint: Color
    let isValid: (String, String) -> Bool
    let cancel: () -> Void
    let save: (String, String) -> Void

    private enum AddField: Hashable {
        case name
        case value
    }

    @State private var name = ""
    @State private var value: String
    @FocusState private var focusedField: AddField?

    init(
        title: String,
        valuePlaceholder: String,
        initialValue: String,
        iconName: String,
        tint: Color,
        isValid: @escaping (String, String) -> Bool,
        cancel: @escaping () -> Void,
        save: @escaping (String, String) -> Void
    ) {
        self.title = title
        self.valuePlaceholder = valuePlaceholder
        self.initialValue = initialValue
        self.iconName = iconName
        self.tint = tint
        self.isValid = isValid
        self.cancel = cancel
        self.save = save
        _value = State(initialValue: initialValue)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Label(title, systemImage: iconName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
                Spacer()
            }

            fieldInput(placeholder: L10n.string("Name"), text: $name, field: .name) {
                focusedField = .value
            }

            fieldInput(placeholder: valuePlaceholder, text: $value, field: .value) {
                submit()
            }

            HStack(spacing: 8) {
                Spacer()

                Button(action: cancel) {
                    Text(L10n.string("Cancel"))
                        .frame(width: 58)
                }
                .buttonStyle(ActionMenuFormButtonStyle(tint: tint, role: .secondary))

                Button(action: submit) {
                    Label(L10n.string("Add"), systemImage: "checkmark")
                        .frame(width: 58)
                }
                .buttonStyle(ActionMenuFormButtonStyle(tint: tint, role: .primary))
                .disabled(!canSave)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onAppear {
            DispatchQueue.main.async {
                focusedField = .name
            }
        }
        .onExitCommand(perform: cancel)
    }

    private func fieldInput(
        placeholder: String,
        text: Binding<String>,
        field: AddField,
        onSubmit: @escaping () -> Void
    ) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .focused($focusedField, equals: field)
            .onSubmit(onSubmit)
    }

    private var canSave: Bool {
        isValid(
            name.trimmingCharacters(in: .whitespacesAndNewlines),
            value.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func submit() {
        guard canSave else { return }
        save(
            name.trimmingCharacters(in: .whitespacesAndNewlines),
            value.trimmingCharacters(in: .whitespacesAndNewlines)
        )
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

    private static let modifierKeyCodes: Set<Int> = [54, 55, 56, 58, 59, 60, 61, 62]
}

private extension KeyboardKey {
    var targetPickerLabel: String {
        switch id {
        case "left": "←"
        case "right": "→"
        case "up": "↑"
        case "down": "↓"
        default: label
        }
    }
}
