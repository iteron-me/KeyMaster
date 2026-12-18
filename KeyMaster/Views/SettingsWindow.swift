import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private var window: NSWindow?
    private nonisolated(unsafe) var languageObserver: NSObjectProtocol?

    override init() {
        super.init()
        languageObserver = NotificationCenter.default.addObserver(
            forName: LanguageSettings.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.window?.title = L10n.string("KeyMaster Settings")
            }
        }
    }

    deinit {
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
    }

    func show(appState: AppState, transferCoordinator: ConfigurationTransferCoordinator) {
        appState.refreshPermissions()
        let window = window ?? makeWindow(appState: appState, transferCoordinator: transferCoordinator)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }
        window?.delegate = nil
        window = nil
    }

    private func makeWindow(
        appState: AppState,
        transferCoordinator: ConfigurationTransferCoordinator
    ) -> NSWindow {
        let view = KeyMasterSettingsView(
            appState: appState,
            transferCoordinator: transferCoordinator
        )
        let controller = NSHostingController(rootView: AnyView(view.appLanguage()))
        controller.view.frame = NSRect(origin: .zero, size: Self.windowSize)
        controller.view.autoresizingMask = [.width, .height]

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.windowSize),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.string("KeyMaster Settings")
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = controller
        AppearanceSettings.shared.apply(to: window)
        window.center()
        window.collectionBehavior = [.managed, .canJoinAllSpaces]

        self.window = window
        return window
    }

    private static let windowSize = NSSize(width: 460, height: 472)
}

private struct KeyMasterSettingsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var updateController = UpdateController.shared
    @ObservedObject private var appearanceSettings = AppearanceSettings.shared
    let transferCoordinator: ConfigurationTransferCoordinator

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var screenRecordingGranted = CGPreflightScreenCaptureAccess()
    @State private var selectedLanguage = LanguageSettings.shared.language
    @State private var launchError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                generalSection
                permissionsSection
                backupAndUpdatesSection
            }
            .padding(20)
        }
        .frame(width: 460, height: 472, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear(perform: refreshStatuses)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshStatuses()
        }
    }

    private var generalSection: some View {
        SettingsSection(title: L10n.string("General")) {
            SettingsRow(
                icon: "circle.lefthalf.filled",
                title: L10n.string("Appearance"),
                subtitle: nil
            ) {
                HStack(spacing: 2) {
                    ForEach(AppAppearance.allCases) { option in
                        let isSelected = appearanceSettings.appearance == option
                        Button {
                            appearanceSettings.appearance = option
                        } label: {
                            Text(option.title)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? .white : .secondary)
                                .padding(.horizontal, 9)
                                .frame(height: 24)
                                .background {
                                    if isSelected {
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(Color.accentColor)
                                    }
                                }
                                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }

            SettingsDivider()

            SettingsRow(
                icon: "sunrise.fill",
                title: L10n.string("Launch at Login"),
                subtitle: launchError
            ) {
                Toggle("", isOn: Binding(
                    get: { launchAtLogin },
                    set: { setLaunchAtLogin($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            SettingsDivider()

            SettingsRow(
                icon: "globe",
                title: L10n.string("Language"),
                subtitle: nil
            ) {
                HStack(spacing: 2) {
                    ForEach(AppLanguage.allCases, id: \.self) { language in
                        Button {
                            selectedLanguage = language
                            LanguageSettings.shared.language = language
                        } label: {
                            Text(language.title)
                                .font(.system(size: 11.5, weight: selectedLanguage == language ? .semibold : .medium))
                                .foregroundStyle(selectedLanguage == language ? .white : .secondary)
                                .padding(.horizontal, 9)
                                .frame(height: 24)
                                .background {
                                    if selectedLanguage == language {
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(Color.accentColor)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private var permissionsSection: some View {
        SettingsSection(title: L10n.string("Permissions")) {
            SettingsRow(
                icon: "accessibility",
                title: L10n.string("Accessibility"),
                subtitle: L10n.string("Required for global shortcuts, window control, and navigation.")
            ) {
                PermissionStatusControl(
                    isGranted: appState.permissionStatus.isAccessibilityTrusted,
                    action: appState.requestAccessibilityPermission
                )
            }

            SettingsDivider()

            SettingsRow(
                icon: "keyboard.badge.eye",
                title: L10n.string("Input Monitoring"),
                subtitle: L10n.string("Required to detect global keyboard triggers.")
            ) {
                PermissionStatusControl(
                    isGranted: appState.permissionStatus.canListenToEvents,
                    action: appState.requestInputMonitoringPermission
                )
            }

            SettingsDivider()

            SettingsRow(
                icon: "camera.viewfinder",
                title: L10n.string("Screen Recording"),
                subtitle: L10n.string("Optional, used only for Area Screenshot.")
            ) {
                PermissionStatusControl(
                    isGranted: screenRecordingGranted,
                    action: {
                        _ = CGRequestScreenCaptureAccess()
                        PermissionService.openScreenRecordingSettings()
                    }
                )
            }
        }
    }

    private var backupAndUpdatesSection: some View {
        SettingsSection(title: L10n.string("Configuration & Updates")) {
            SettingsRow(
                icon: "externaldrive",
                title: L10n.string("Backup & Restore"),
                subtitle: L10n.string("\(appState.rules.count) rules configured locally")
            ) {
                HStack(spacing: 6) {
                    SettingsActionButton(title: L10n.string("Import")) {
                        transferCoordinator.importConfiguration()
                    }
                    SettingsActionButton(title: L10n.string("Export")) {
                        transferCoordinator.exportConfiguration()
                    }
                }
            }

            SettingsDivider()

            SettingsRow(
                icon: "arrow.triangle.2.circlepath",
                title: L10n.string("Version \(AppUpdater.currentVersion)"),
                subtitle: updateStatusSubtitle
            ) {
                SettingsActionButton(
                    title: updateActionTitle,
                    isProminent: isUpdateActionProminent,
                    isDisabled: isUpdateActionDisabled
                ) {
                    updateController.performMenuAction()
                }
            }
        }
    }

    private var updateStatusSubtitle: String {
        switch updateController.state {
        case .idle: L10n.string("Automatic update checks enabled")
        case .checking: L10n.string("Checking GitHub Releases...")
        case .available(let release): L10n.string("Update available: \(release.tag)")
        case .downloading(let release): L10n.string("Downloading \(release.tag)...")
        case .ready(let prepared): L10n.string("\(prepared.tag) ready to install")
        }
    }

    private var updateActionTitle: String {
        switch updateController.state {
        case .idle: L10n.string("Check")
        case .checking: L10n.string("Checking...")
        case .available: L10n.string("Download")
        case .downloading: L10n.string("Downloading...")
        case .ready: L10n.string("Restart")
        }
    }

    private var isUpdateActionProminent: Bool {
        switch updateController.state {
        case .available, .ready: true
        case .idle, .checking, .downloading: false
        }
    }

    private var isUpdateActionDisabled: Bool {
        switch updateController.state {
        case .checking, .downloading: true
        case .idle, .available, .ready: false
        }
    }

    private func refreshStatuses() {
        appState.refreshPermissions()
        launchAtLogin = SMAppService.mainApp.status == .enabled
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
        selectedLanguage = LanguageSettings.shared.language
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                if service.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                } else {
                    try service.register()
                }
            } else {
                try service.unregister()
            }
            launchAtLogin = service.status == .enabled
            launchError = nil
        } catch {
            launchAtLogin = service.status == .enabled
            launchError = error.localizedDescription
        }
    }
}

private struct SettingsSection<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content
            }
            .background(
                colorScheme == .dark
                    ? Color.white.opacity(0.055)
                    : Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct SettingsRow<Accessory: View>: View {
    let icon: String
    let title: String
    let subtitle: String?
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 10)

            accessory
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

private struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.07))
            .frame(height: 1)
            .padding(.leading, 42)
    }
}

private struct PermissionStatusControl: View {
    let isGranted: Bool
    let action: () -> Void

    var body: some View {
        if isGranted {
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                Text(L10n.string("Granted"))
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(.green)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Color.green.opacity(0.11), in: Capsule())
        } else {
            SettingsActionButton(title: L10n.string("Grant"), isProminent: true, action: action)
        }
    }
}

private struct SettingsActionButton: View {
    let title: String
    var isProminent = false
    var isDisabled = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isProminent ? .white : .primary)
                .padding(.horizontal, 10)
                .frame(height: 25)
                .background {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            isProminent
                                ? Color.accentColor.opacity(isHovered ? 0.90 : 1)
                                : Color.primary.opacity(isHovered ? 0.11 : 0.07)
                        )
                }
                .overlay {
                    if !isProminent {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.5 : 1)
        .onHover { isHovered = $0 }
    }
}
