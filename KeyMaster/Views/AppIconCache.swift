import AppKit
import SwiftUI

@MainActor
final class AppIconCache {
    static let shared = AppIconCache()

    private let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 256
        return cache
    }()

    private var missingBundleIdentifiers: Set<String> = []
    private var inFlightTasks: [String: Task<NSImage?, Never>] = [:]

    func cachedIcon(forBundleIdentifier bundleIdentifier: String) -> NSImage? {
        if let cached = cache.object(forKey: bundleIdentifier as NSString) {
            return cached
        }
        if missingBundleIdentifiers.contains(bundleIdentifier) {
            return Self.placeholderIcon
        }
        return nil
    }

    func loadIcon(forBundleIdentifier bundleIdentifier: String, path: String? = nil) async -> NSImage {
        if let cached = cachedIcon(forBundleIdentifier: bundleIdentifier) {
            return cached
        }

        let task: Task<NSImage?, Never>
        if let existing = inFlightTasks[bundleIdentifier] {
            task = existing
        } else {
            let newTask = Task.detached(priority: .utility) { () -> NSImage? in
                let resolvedPath = path ?? NSWorkspace.shared
                    .urlForApplication(withBundleIdentifier: bundleIdentifier)?
                    .path
                guard let resolvedPath else { return nil }
                return NSWorkspace.shared.icon(forFile: resolvedPath)
            }
            inFlightTasks[bundleIdentifier] = newTask
            task = newTask
        }

        let loaded = await task.value
        inFlightTasks[bundleIdentifier] = nil

        if let loaded {
            missingBundleIdentifiers.remove(bundleIdentifier)
            cache.setObject(loaded, forKey: bundleIdentifier as NSString)
            return loaded
        }
        missingBundleIdentifiers.insert(bundleIdentifier)
        return Self.placeholderIcon
    }

    static let placeholderIcon: NSImage = {
        NSImage(systemSymbolName: "app", accessibilityDescription: nil)
            ?? NSImage(size: NSSize(width: 32, height: 32))
    }()
}

/// Reusable async app-icon view that cancels stale loads cleanly on bundleIdentifier changes
/// and never flashes a previous bundle's icon when SwiftUI reuses the view identity.
struct AppIconView: View {
    let bundleIdentifier: String
    var path: String?
    let size: CGFloat

    @State private var loaded: (bundleIdentifier: String, image: NSImage)?

    var body: some View {
        let displayImage = (loaded?.bundleIdentifier == bundleIdentifier ? loaded?.image : nil)
            ?? AppIconCache.shared.cachedIcon(forBundleIdentifier: bundleIdentifier)
            ?? AppIconCache.placeholderIcon

        Image(nsImage: displayImage)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .task(id: bundleIdentifier) {
                if let cached = AppIconCache.shared.cachedIcon(forBundleIdentifier: bundleIdentifier) {
                    loaded = (bundleIdentifier, cached)
                    return
                }
                let resolved = await AppIconCache.shared.loadIcon(
                    forBundleIdentifier: bundleIdentifier,
                    path: path
                )
                guard !Task.isCancelled else { return }
                loaded = (bundleIdentifier, resolved)
            }
    }
}
