import Foundation

enum AppSupportStorage {
    static let directoryName = "KeyMaster"

    static func baseDirectoryURL(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent(directoryName, isDirectory: true)
    }

    static func fileURL(named fileName: String, fileManager: FileManager = .default) -> URL {
        baseDirectoryURL(fileManager: fileManager).appendingPathComponent(fileName)
    }
}
