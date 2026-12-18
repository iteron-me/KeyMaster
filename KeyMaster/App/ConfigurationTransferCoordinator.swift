import AppKit
import UniformTypeIdentifiers

@MainActor
final class ConfigurationTransferCoordinator {
    private let appState: AppState
    private let archiveService: ConfigurationArchiveService

    init(
        appState: AppState,
        archiveService: ConfigurationArchiveService = ConfigurationArchiveService()
    ) {
        self.appState = appState
        self.archiveService = archiveService
    }

    func exportConfiguration() {
        withPausedShortcuts {
            NSApp.activate(ignoringOtherApps: true)

            let panel = NSSavePanel()
            panel.title = L10n.string("Export KeyMaster Configuration")
            panel.message = L10n.string("The exported file contains all shortcuts, URLs, commands, and action history.")
            panel.nameFieldStringValue = ConfigurationArchiveService.defaultBaseFileName()
            panel.allowedContentTypes = [Self.configurationContentType]
            panel.canCreateDirectories = true
            panel.isExtensionHidden = false

            guard panel.runModal() == .OK, let url = panel.url else {
                return
            }

            do {
                try archiveService.write(appState.configurationSnapshot(), to: url)
                showInformationAlert(
                    title: L10n.string("Configuration Exported"),
                    message: L10n.string("Your complete KeyMaster configuration was saved to \(url.lastPathComponent).")
                )
            } catch {
                showErrorAlert(title: L10n.string("Export Failed"), error: error)
            }
        }
    }

    func importConfiguration() {
        withPausedShortcuts {
            NSApp.activate(ignoringOtherApps: true)

            let panel = NSOpenPanel()
            panel.title = L10n.string("Import KeyMaster Configuration")
            panel.message = L10n.string("Choose a KeyMaster configuration file to replace the current configuration.")
            panel.allowedContentTypes = Self.configurationImportContentTypes
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            panel.canChooseFiles = true

            guard panel.runModal() == .OK, let url = panel.url else {
                return
            }

            do {
                let configuration = try archiveService.configuration(from: url)

                guard confirmConfigurationReplacement(configuration) else {
                    return
                }

                try appState.replaceConfiguration(with: configuration)
                showInformationAlert(
                    title: L10n.string("Configuration Imported"),
                    message: L10n.string("Imported \(configuration.rules.count) shortcut rules and \(historyItemCount(in: configuration)) history items.")
                )
            } catch {
                showErrorAlert(title: L10n.string("Import Failed"), error: error)
            }
        }
    }

    private func withPausedShortcuts(_ body: () -> Void) {
        appState.setShortcutCaptureActive(true)
        defer { appState.setShortcutCaptureActive(false) }
        body()
    }

    private func confirmConfigurationReplacement(_ configuration: KeyMasterConfiguration) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.string("Replace Current Configuration?")
        alert.informativeText = L10n.string("This will replace all current shortcut rules and action history with \(configuration.rules.count) rules and \(historyItemCount(in: configuration)) history items from the selected file.")
        alert.addButton(withTitle: L10n.string("Replace Configuration"))
        alert.addButton(withTitle: L10n.string("Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func historyItemCount(in configuration: KeyMasterConfiguration) -> Int {
        configuration.actionHistory.webItems.count
            + configuration.actionHistory.commandItems.count
    }

    private func showInformationAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L10n.string("OK"))
        alert.runModal()
    }

    private func showErrorAlert(title: String, error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: L10n.string("OK"))
        alert.runModal()
    }

    private static let configurationContentType = UTType(
        exportedAs: "app.keymaster.mac.configuration",
        conformingTo: .json
    )

    private static let configurationImportContentTypes: [UTType] = {
        guard let filenameContentType = UTType(
            filenameExtension: ConfigurationArchiveService.fileExtension
        ) else {
            return [configurationContentType]
        }
        return [configurationContentType, filenameContentType]
    }()
}
