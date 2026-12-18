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

    private var inFlightTasks: [String: Task<NSImage?, Never>] = [:]

    func cachedIcon(forBundleIdentifier bundleIdentifier: String) -> NSImage? {
        cache.object(forKey: bundleIdentifier as NSString)
    }

    func cachedIcon(for app: InstalledApp) -> NSImage {
        cachedIcon(forBundleIdentifier: app.bundleIdentifier) ?? Self.placeholderIcon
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
            cache.setObject(loaded, forKey: bundleIdentifier as NSString)
            return loaded
        }
        return Self.placeholderIcon
    }

    func icon(
        for app: InstalledApp,
        completion: @escaping (NSImage) -> Void
    ) {
        if let cached = cachedIcon(forBundleIdentifier: app.bundleIdentifier) {
            completion(cached)
            return
        }
        Task {
            let image = await loadIcon(forBundleIdentifier: app.bundleIdentifier, path: app.url.path)
            completion(image)
        }
    }

    func icon(
        forBundleIdentifier bundleIdentifier: String,
        completion: @escaping (NSImage) -> Void
    ) {
        if let cached = cachedIcon(forBundleIdentifier: bundleIdentifier) {
            completion(cached)
            return
        }
        Task {
            let image = await loadIcon(forBundleIdentifier: bundleIdentifier, path: nil)
            completion(image)
        }
    }

    static let placeholderIcon: NSImage = {
        NSImage(systemSymbolName: "app", accessibilityDescription: nil)
            ?? NSImage(size: NSSize(width: 32, height: 32))
    }()
}

/// Reusable async app-icon view that cancels stale loads cleanly on bundleIdentifier changes.
struct AppIconView: View {
    let bundleIdentifier: String
    var path: String?
    let size: CGFloat

    @State private var image: NSImage?

    var body: some View {
        let displayImage = image
            ?? AppIconCache.shared.cachedIcon(forBundleIdentifier: bundleIdentifier)
            ?? AppIconCache.placeholderIcon

        Image(nsImage: displayImage)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .task(id: bundleIdentifier) {
                if let cached = AppIconCache.shared.cachedIcon(forBundleIdentifier: bundleIdentifier) {
                    image = cached
                    return
                }
                image = await AppIconCache.shared.loadIcon(
                    forBundleIdentifier: bundleIdentifier,
                    path: path
                )
            }
    }
}
