import AppKit
import CryptoKit
import Foundation
import OSLog

private let updaterLogger = Logger(subsystem: "app.keymaster.mac", category: "AppUpdater")

struct SemVer: Equatable, Comparable, Sendable {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: String?

    init?(parsing raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("v") ? String(trimmed.dropFirst()) : trimmed
        guard !stripped.isEmpty else { return nil }

        let core: Substring
        let prerelease: String?
        if let dashIndex = stripped.firstIndex(of: "-") {
            core = stripped[..<dashIndex]
            let pre = String(stripped[stripped.index(after: dashIndex)...])
            prerelease = pre.isEmpty ? nil : pre
        } else {
            core = Substring(stripped)
            prerelease = nil
        }

        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let major = Int(parts[0]), major >= 0,
              let minor = Int(parts[1]), minor >= 0,
              let patch = Int(parts[2]), patch >= 0
        else {
            return nil
        }

        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil): return false
        case (.some, nil): return true
        case (nil, .some): return false
        case (.some(let l), .some(let r)): return l < r
        }
    }
}

struct UpdateRelease: Equatable, Sendable {
    let tag: String
    let version: String
    let assetName: String
    let downloadURL: URL
    let sha256URL: URL?
}

struct PreparedUpdate: Equatable, Sendable {
    let tag: String
    let version: String
    let stagedAppURL: URL
    let tempDirectoryURL: URL
}

enum AppUpdaterError: LocalizedError {
    case untrustedDownloadURL(String)
    case networkFailure(String)
    case checksumMismatch(expected: String, actual: String)
    case dmgMountFailed(String)
    case extractionFailed(String)
    case targetNotWritable(String)
    case stagedUpdateMissing
    case launchSwapperFailed(String)

    var errorDescription: String? {
        switch self {
        case .untrustedDownloadURL(let url):
            L10n.string("Refusing untrusted download URL: \(url)")
        case .networkFailure(let reason):
            L10n.string("Update network request failed: \(reason)")
        case .checksumMismatch:
            L10n.string("Downloaded update failed SHA-256 verification.")
        case .dmgMountFailed(let reason):
            L10n.string("Unable to mount update disk image: \(reason)")
        case .extractionFailed(let reason):
            L10n.string("Unable to extract KeyMaster.app from update: \(reason)")
        case .targetNotWritable(let path):
            L10n.string("No write permission for \(path). Move KeyMaster.app to /Applications or update manually.")
        case .stagedUpdateMissing:
            L10n.string("The downloaded update is no longer available. Please check for updates and download it again.")
        case .launchSwapperFailed(let reason):
            L10n.string("Unable to launch update installer: \(reason)")
        }
    }
}

enum AppUpdater {
    static let repositorySlug = "iteron-me/KeyMaster"
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/\(repositorySlug)/releases/latest")!
    static let latestReleaseWebURL = URL(string: "https://github.com/\(repositorySlug)/releases/latest")!
    static let expectedAssetSuffix = "-macos-universal.dmg"

    static var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.0.0"
    }

    static func isNewerVersion(current: String, candidate: String) -> Bool {
        guard let currentVer = SemVer(parsing: current),
              let candidateVer = SemVer(parsing: candidate)
        else {
            return false
        }
        return candidateVer > currentVer
    }

    static func isAllowedDownloadURL(_ url: URL) -> Bool {
        let raw = url.absoluteString
        return raw.hasPrefix("https://github.com/\(repositorySlug)/")
            || raw.hasPrefix("https://objects.githubusercontent.com/")
            || raw.hasPrefix("https://release-assets.githubusercontent.com/")
    }

    static func extractTag(fromReleaseURL url: URL) -> String? {
        let raw = url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = raw.range(of: "/releases/tag/", options: .backwards) else {
            return nil
        }
        let tail = String(raw[range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !tail.isEmpty, !tail.contains("/") else {
            return nil
        }
        return tail
    }

    static func selectRelease(
        fromGitHubJSON data: Data,
        currentVersion: String = AppUpdater.currentVersion
    ) throws -> UpdateRelease? {
        let release = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
        guard !release.draft, !release.prerelease else {
            return nil
        }
        guard isNewerVersion(current: currentVersion, candidate: release.tagName) else {
            return nil
        }

        guard let asset = release.assets.first(where: { asset in
            asset.name.hasSuffix(expectedAssetSuffix)
                && URL(string: asset.browserDownloadURL).map(isAllowedDownloadURL) == true
        }),
        let downloadURL = URL(string: asset.browserDownloadURL)
        else {
            return nil
        }

        let shaName = "\(asset.name).sha256"
        let sha256URL = release.assets.first(where: { candidate in
            candidate.name == shaName
                && URL(string: candidate.browserDownloadURL).map(isAllowedDownloadURL) == true
        }).flatMap { URL(string: $0.browserDownloadURL) }

        let version = release.tagName.hasPrefix("v")
            ? String(release.tagName.dropFirst())
            : release.tagName

        return UpdateRelease(
            tag: release.tagName,
            version: version,
            assetName: asset.name,
            downloadURL: downloadURL,
            sha256URL: sha256URL
        )
    }

    private enum WebCheckOutcome {
        case available(UpdateRelease)
        case upToDate
        case fallbackToAPI
    }

    /// Checks GitHub Releases for a newer version.
    /// Prefers web redirect (avoids GitHub REST API 60 req/hr unauthenticated IP limits) and falls back to REST API.
    static func checkForUpdate(
        currentVersion: String = AppUpdater.currentVersion,
        session: URLSession = .shared
    ) async throws -> UpdateRelease? {
        if let customAPI = ProcessInfo.processInfo.environment["KEYMASTER_UPDATE_API_URL"],
           let customURL = URL(string: customAPI) {
            return try await checkViaRESTAPI(url: customURL, currentVersion: currentVersion, session: session)
        }

        if let outcome = try? await checkViaWebRedirect(currentVersion: currentVersion, session: session) {
            switch outcome {
            case .available(let release):
                return release
            case .upToDate:
                return nil
            case .fallbackToAPI:
                break
            }
        }

        return try await checkViaRESTAPI(
            url: latestReleaseAPIURL,
            currentVersion: currentVersion,
            session: session
        )
    }

    private static func checkViaWebRedirect(
        currentVersion: String,
        session: URLSession
    ) async throws -> WebCheckOutcome {
        var request = URLRequest(url: latestReleaseWebURL, timeoutInterval: 15)
        request.httpMethod = "HEAD"
        request.setValue("KeyMaster/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<400).contains(http.statusCode),
              let finalURL = http.url,
              let tag = extractTag(fromReleaseURL: finalURL)
        else {
            return .fallbackToAPI
        }

        guard isNewerVersion(current: currentVersion, candidate: tag) else {
            return .upToDate
        }

        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let assetName = "KeyMaster-\(version)\(expectedAssetSuffix)"
        guard let downloadURL = URL(string: "https://github.com/\(repositorySlug)/releases/download/\(tag)/\(assetName)"),
              isAllowedDownloadURL(downloadURL),
              await urlExists(downloadURL, currentVersion: currentVersion, session: session)
        else {
            return .fallbackToAPI
        }

        let candidateSHA = URL(string: "\(downloadURL.absoluteString).sha256")
        let sha256URL: URL?
        if let candidateSHA,
           isAllowedDownloadURL(candidateSHA),
           await urlExists(candidateSHA, currentVersion: currentVersion, session: session) {
            sha256URL = candidateSHA
        } else {
            sha256URL = nil
        }

        return .available(
            UpdateRelease(
                tag: tag,
                version: version,
                assetName: assetName,
                downloadURL: downloadURL,
                sha256URL: sha256URL
            )
        )
    }

    private static func checkViaRESTAPI(
        url: URL,
        currentVersion: String,
        session: URLSession
    ) async throws -> UpdateRelease? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("KeyMaster/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw AppUpdaterError.networkFailure("HTTP \(code)")
        }

        return try selectRelease(fromGitHubJSON: data, currentVersion: currentVersion)
    }

    private static func urlExists(
        _ url: URL,
        currentVersion: String,
        session: URLSession
    ) async -> Bool {
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.httpMethod = "HEAD"
        request.setValue("KeyMaster/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            return (200..<400).contains(http.statusCode)
        } catch {
            return false
        }
    }

    static func downloadAndPrepareUpdate(
        _ release: UpdateRelease,
        session: URLSession = .shared
    ) async throws -> PreparedUpdate {
        guard isAllowedDownloadURL(release.downloadURL) else {
            throw AppUpdaterError.untrustedDownloadURL(release.downloadURL.absoluteString)
        }

        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory.appendingPathComponent(
            "keymaster-update-\(release.version)-\(UUID().uuidString)",
            isDirectory: true
        )
        try? fileManager.removeItem(at: tempDir)
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let dmgURL = tempDir.appendingPathComponent(release.assetName)
        do {
            try await downloadFile(from: release.downloadURL, to: dmgURL, session: session)

            if let shaURL = release.sha256URL {
                guard isAllowedDownloadURL(shaURL) else {
                    throw AppUpdaterError.untrustedDownloadURL(shaURL.absoluteString)
                }
                let shaFileURL = tempDir.appendingPathComponent("\(release.assetName).sha256")
                try await downloadFile(from: shaURL, to: shaFileURL, session: session)
                let rawChecksum = try String(contentsOf: shaFileURL, encoding: .utf8)
                try? fileManager.removeItem(at: shaFileURL)

                guard let expectedHex = parseSHA256Hex(from: rawChecksum) else {
                    throw AppUpdaterError.checksumMismatch(expected: "<invalid checksum file>", actual: "")
                }
                let actualHex = try computeSHA256Hex(forFileAt: dmgURL)
                guard actualHex == expectedHex else {
                    throw AppUpdaterError.checksumMismatch(expected: expectedHex, actual: actualHex)
                }
            }

            let stagedAppURL = try await Task.detached(priority: .userInitiated) {
                try Self.extractAppFromDMG(dmgURL: dmgURL, tempDir: tempDir)
            }.value

            return PreparedUpdate(
                tag: release.tag,
                version: release.version,
                stagedAppURL: stagedAppURL,
                tempDirectoryURL: tempDir
            )
        } catch {
            try? fileManager.removeItem(at: tempDir)
            throw error
        }
    }

    static func parseSHA256Hex(from text: String) -> String? {
        guard let token = text.split(whereSeparator: \.isWhitespace).first else {
            return nil
        }
        let hex = token.lowercased()
        guard hex.count == 64, hex.allSatisfy(\.isHexDigit) else {
            return nil
        }
        return hex
    }

    static func computeSHA256Hex(forFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 256 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func downloadFile(
        from url: URL,
        to destination: URL,
        session: URLSession
    ) async throws {
        var request = URLRequest(url: url, timeoutInterval: 300)
        request.setValue("KeyMaster/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (tempFileURL, response) = try await session.download(for: request)
        let fileManager = FileManager.default
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            try? fileManager.removeItem(at: tempFileURL)
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw AppUpdaterError.networkFailure("HTTP \(code)")
        }
        if let finalURL = http.url, !isAllowedDownloadURL(finalURL) {
            try? fileManager.removeItem(at: tempFileURL)
            throw AppUpdaterError.untrustedDownloadURL(finalURL.absoluteString)
        }

        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: tempFileURL, to: destination)
    }

    private static func extractAppFromDMG(dmgURL: URL, tempDir: URL) throws -> URL {
        let fileManager = FileManager.default
        let mountDir = tempDir.appendingPathComponent("mnt", isDirectory: true)
        try fileManager.createDirectory(at: mountDir, withIntermediateDirectories: true)

        let attach = try runProcess(
            "/usr/bin/hdiutil",
            arguments: ["attach", "-nobrowse", "-readonly", "-mountpoint", mountDir.path, dmgURL.path]
        )
        guard attach.exitCode == 0 else {
            throw AppUpdaterError.dmgMountFailed(attach.stderr)
        }

        defer {
            _ = try? runProcess("/usr/bin/hdiutil", arguments: ["detach", "-force", mountDir.path])
            try? fileManager.removeItem(at: dmgURL)
        }

        let sourceApp = mountDir.appendingPathComponent("KeyMaster.app", isDirectory: true)
        let stagedApp = tempDir.appendingPathComponent("KeyMaster.app", isDirectory: true)

        let copy = try runProcess("/usr/bin/ditto", arguments: [sourceApp.path, stagedApp.path])
        let executable = stagedApp.appendingPathComponent("Contents/MacOS/KeyMaster")
        guard copy.exitCode == 0, fileManager.isExecutableFile(atPath: executable.path) else {
            throw AppUpdaterError.extractionFailed(copy.stderr)
        }

        _ = try? runProcess("/usr/bin/xattr", arguments: ["-cr", stagedApp.path])
        return stagedApp
    }

    static func isTranslocatedOrMountedPath(_ url: URL) -> Bool {
        if url.path.hasPrefix("/Volumes/") || url.path == "/Volumes" {
            return true
        }
        return url.pathComponents.contains("AppTranslocation")
    }

    static func selectTargetAppBundleURL(
        currentBundleURL: URL?,
        systemApplicationsURL: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
        userApplicationsURL: URL? = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
        directoryExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
        isWritable: (URL) -> Bool = { isDirectoryWritable($0) }
    ) -> URL {
        if let currentBundleURL,
           currentBundleURL.pathExtension == "app",
           !isTranslocatedOrMountedPath(currentBundleURL) {
            return currentBundleURL
        }

        let systemApp = systemApplicationsURL.appendingPathComponent("KeyMaster.app", isDirectory: true)
        let userApp = userApplicationsURL?.appendingPathComponent("KeyMaster.app", isDirectory: true)

        if directoryExists(systemApp) && isWritable(systemApplicationsURL) {
            return systemApp
        }
        if let userApplicationsURL, let userApp,
           directoryExists(userApp) && isWritable(userApplicationsURL) {
            return userApp
        }
        if isWritable(systemApplicationsURL) {
            return systemApp
        }
        if let userApplicationsURL, let userApp, isWritable(userApplicationsURL) {
            return userApp
        }
        return systemApp
    }

    static func isDirectoryWritable(_ directoryURL: URL) -> Bool {
        let fileManager = FileManager.default
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: directoryURL.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        let probeURL = directoryURL.appendingPathComponent(".keymaster-update-probe-\(ProcessInfo.processInfo.processIdentifier)")
        do {
            try Data().write(to: probeURL)
            try? fileManager.removeItem(at: probeURL)
            return true
        } catch {
            return false
        }
    }

    /// Spawns a detached shell helper that waits for this process to exit, swaps the bundle atomically,
    /// clears quarantine attributes, and relaunches KeyMaster.
    static func spawnApplyAndRestart(prepared: PreparedUpdate) throws {
        let executable = prepared.stagedAppURL.appendingPathComponent("Contents/MacOS/KeyMaster")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw AppUpdaterError.stagedUpdateMissing
        }

        let targetApp = selectTargetAppBundleURL(currentBundleURL: Bundle.main.bundleURL)
        let parentDir = targetApp.deletingLastPathComponent()

        if !isDirectoryWritable(parentDir) {
            throw AppUpdaterError.targetNotWritable(parentDir.path)
        }

        let script = #"""
        OLD_PID="$1"
        STAGED_APP="$2"
        TARGET_APP="$3"
        TEMP_DIR="$4"

        i=0
        while kill -0 "$OLD_PID" 2>/dev/null && [ "$i" -lt 100 ]; do
            sleep 0.1
            i=$((i + 1))
        done

        BACKUP="${TARGET_APP}.old.$$"
        if [ -d "$TARGET_APP" ]; then
            mv "$TARGET_APP" "$BACKUP" || exit 1
        fi

        if mv "$STAGED_APP" "$TARGET_APP"; then
            rm -rf "$BACKUP"
            xattr -cr "$TARGET_APP" 2>/dev/null || true
            rm -rf "$TEMP_DIR"
            open -n "$TARGET_APP"
        else
            if [ -d "$BACKUP" ]; then
                mv "$BACKUP" "$TARGET_APP"
            fi
            exit 1
        fi
        """#

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", script, "keymaster-updater",
            String(ProcessInfo.processInfo.processIdentifier),
            prepared.stagedAppURL.path,
            targetApp.path,
            prepared.tempDirectoryURL.path
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw AppUpdaterError.launchSwapperFailed(error.localizedDescription)
        }
    }

    private static func runProcess(_ executablePath: String, arguments: [String]) throws -> (exitCode: Int32, stderr: String) {
        let process = Process()
        let stderrPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderrPipe
        try process.run()
        // Drain stderr to EOF before waitUntilExit to avoid a pipe buffer deadlock.
        let errorData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let stderr = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (process.terminationStatus, stderr)
    }

    private struct GitHubReleasePayload: Decodable {
        let tagName: String
        let draft: Bool
        let prerelease: Bool
        let assets: [GitHubAssetPayload]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case draft
            case prerelease
            case assets
        }
    }

    private struct GitHubAssetPayload: Decodable {
        let name: String
        let browserDownloadURL: String

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }
}

enum AppUpdateState: Equatable {
    case idle
    case checking
    case available(UpdateRelease)
    case downloading(UpdateRelease)
    case ready(PreparedUpdate)
}

@MainActor
final class UpdateController: ObservableObject {
    static let shared = UpdateController()

    @Published private(set) var state: AppUpdateState = .idle

    private var scheduledTask: Task<Void, Never>?

    func scheduleAutomaticChecks() {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            return
        }

        scheduledTask?.cancel()
        scheduledTask = Task { [weak self] in
            // Delay initial check briefly so startup stays instant.
            try? await Task.sleep(for: .seconds(2))
            while !Task.isCancelled {
                await self?.performSilentCheck()
                try? await Task.sleep(for: .seconds(12 * 60 * 60))
            }
        }
    }

    func performMenuAction() {
        switch state {
        case .idle:
            checkForUpdatesManually()
        case .checking, .downloading:
            break
        case .available(let release):
            promptToDownload(release)
        case .ready(let prepared):
            promptToRestart(prepared)
        }
    }

    func checkForUpdatesManually() {
        guard case .idle = state else { return }
        state = .checking

        Task {
            do {
                if let release = try await AppUpdater.checkForUpdate() {
                    state = .available(release)
                    promptToDownload(release)
                } else {
                    state = .idle
                    showAlert(
                        style: .informational,
                        title: L10n.string("KeyMaster Is Up to Date"),
                        message: L10n.string("KeyMaster v\(AppUpdater.currentVersion) is currently the newest version available.")
                    )
                }
            } catch {
                updaterLogger.error("Manual update check failed: \(error.localizedDescription, privacy: .public)")
                state = .idle
                showAlert(
                    style: .warning,
                    title: L10n.string("Update Check Failed"),
                    message: error.localizedDescription
                )
            }
        }
    }

    func startDownload(for release: UpdateRelease) {
        guard case .available = state else { return }
        state = .downloading(release)

        Task {
            do {
                let prepared = try await AppUpdater.downloadAndPrepareUpdate(release)
                state = .ready(prepared)
                promptToRestart(prepared)
            } catch {
                updaterLogger.error("Update download failed: \(error.localizedDescription, privacy: .public)")
                state = .available(release)
                showAlert(
                    style: .critical,
                    title: L10n.string("Update Failed"),
                    message: error.localizedDescription
                )
            }
        }
    }

    func applyUpdateAndRestart(_ prepared: PreparedUpdate) {
        do {
            try AppUpdater.spawnApplyAndRestart(prepared: prepared)
            NSApp.terminate(nil)
        } catch AppUpdaterError.stagedUpdateMissing {
            state = .idle
            showAlert(
                style: .warning,
                title: L10n.string("Unable to Install Update"),
                message: AppUpdaterError.stagedUpdateMissing.localizedDescription
            )
        } catch {
            updaterLogger.error("Restart update failed: \(error.localizedDescription, privacy: .public)")
            showAlert(
                style: .critical,
                title: L10n.string("Unable to Install Update"),
                message: error.localizedDescription
            )
        }
    }

    private func performSilentCheck() async {
        guard case .idle = state else { return }
        do {
            if let release = try await AppUpdater.checkForUpdate() {
                if case .idle = state {
                    state = .available(release)
                    updaterLogger.info("Update available: \(release.tag, privacy: .public)")
                }
            }
        } catch {
            updaterLogger.debug("Background update check skipped/failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func promptToDownload(_ release: UpdateRelease) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.string("Update Available: \(release.tag)")
        alert.informativeText = L10n.string("KeyMaster \(release.tag) is available (you have v\(AppUpdater.currentVersion)). Download and install it now?")
        alert.addButton(withTitle: L10n.string("Download & Install"))
        alert.addButton(withTitle: L10n.string("Later"))

        if alert.runModal() == .alertFirstButtonReturn {
            startDownload(for: release)
        }
    }

    private func promptToRestart(_ prepared: PreparedUpdate) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.string("Ready to Install \(prepared.tag)")
        alert.informativeText = L10n.string("KeyMaster \(prepared.tag) has been downloaded and verified. Restart now to finish updating.")
        alert.addButton(withTitle: L10n.string("Restart to Update"))
        alert.addButton(withTitle: L10n.string("Later"))

        if alert.runModal() == .alertFirstButtonReturn {
            applyUpdateAndRestart(prepared)
        }
    }

    private func showAlert(style: NSAlert.Style, title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L10n.string("OK"))
        alert.runModal()
    }
}
