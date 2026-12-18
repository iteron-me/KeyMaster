import Foundation

struct InstalledApp: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let bundleIdentifier: String
    let url: URL
}

struct AppDiscoveryService: Sendable {
    func installedApps() -> [InstalledApp] {
        // Higher-priority roots come first; earlier entries win on duplicate bundle IDs.
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true)
        ]

        var appsByBundleIdentifier: [String: InstalledApp] = [:]

        for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.localizedNameKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else {
                continue
            }

            for case let url as URL in enumerator where url.pathExtension == "app" {
                registerApp(at: url, into: &appsByBundleIdentifier)
            }
        }

        // Finder lives in CoreServices rather than /System/Applications.
        let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true)
        if FileManager.default.fileExists(atPath: finderURL.path) {
            registerApp(at: finderURL, into: &appsByBundleIdentifier)
        }

        return appsByBundleIdentifier.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func registerApp(at url: URL, into appsByBundleIdentifier: inout [String: InstalledApp]) {
        guard let info = infoDictionary(forAppAt: url),
              let bundleIdentifier = info["CFBundleIdentifier"] as? String,
              !bundleIdentifier.isEmpty,
              appsByBundleIdentifier[bundleIdentifier] == nil
        else {
            return
        }

        appsByBundleIdentifier[bundleIdentifier] = InstalledApp(
            id: bundleIdentifier,
            name: Self.displayName(forAppAt: url, infoDictionary: info),
            bundleIdentifier: bundleIdentifier,
            url: url
        )
    }

    private func infoDictionary(forAppAt url: URL) -> [String: Any]? {
        let infoPlistURL = url.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else {
            return nil
        }
        return plist
    }

    private static func displayName(forAppAt url: URL, infoDictionary: [String: Any]) -> String {
        if let localized = try? url.resourceValues(forKeys: [.localizedNameKey]).localizedName,
           let displayName = normalizedDisplayName(localized) {
            return displayName
        }

        if let displayName = normalizedDisplayName(FileManager.default.displayName(atPath: url.path)) {
            return displayName
        }

        for key in displayNameKeys {
            if let value = infoDictionary[key] as? String,
               let displayName = normalizedDisplayName(value) {
                return displayName
            }
        }

        return url.deletingPathExtension().lastPathComponent
    }

    private static func normalizedDisplayName(_ name: String) -> String? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            return nil
        }

        if trimmedName.localizedCaseInsensitiveCompare("CFBundleDisplayName") == .orderedSame
            || trimmedName.localizedCaseInsensitiveCompare("CFBundleName") == .orderedSame {
            return nil
        }

        if trimmedName.hasSuffix(".app") {
            return String(trimmedName.dropLast(4))
        }

        return trimmedName
    }

    private static let displayNameKeys = [
        "CFBundleDisplayName",
        "CFBundleName"
    ]
}
