import Foundation
import OSLog

private let ruleStoreLogger = Logger(subsystem: "app.keymaster.mac", category: "KeyRuleStore")

protocol KeyRuleStore {
    func loadRules() throws -> [KeyRule]
    func saveRules(_ rules: [KeyRule]) throws
    func loadActionHistory() throws -> KeyActionHistory
    func saveActionHistory(_ history: KeyActionHistory) throws
}

extension KeyRuleStore {
    func loadActionHistory() throws -> KeyActionHistory {
        KeyActionHistory()
    }

    func saveActionHistory(_ history: KeyActionHistory) throws {}
}

struct FileKeyRuleStore: KeyRuleStore {
    private static let legacyApplicationSupportName = "Key" + "Flow"
    private static let rulesFileName = "rules.json"
    private static let actionHistoryFileName = "action-history.json"

    private let fileURL: URL
    private let historyFileURL: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(
        fileURL: URL = FileKeyRuleStore.defaultFileURL(),
        fileManager: FileManager = .default
    ) {
        let historyFileURL = fileURL
            .deletingLastPathComponent()
            .appendingPathComponent(Self.actionHistoryFileName)

        if fileURL.standardizedFileURL == Self.defaultFileURL().standardizedFileURL {
            Self.migrateLegacyFilesIfNeeded(
                rulesFileURL: fileURL,
                historyFileURL: historyFileURL,
                fileManager: fileManager
            )
        }

        self.fileURL = fileURL
        self.historyFileURL = historyFileURL
        self.fileManager = fileManager

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    func loadRules() throws -> [KeyRule] {
        try load(from: fileURL, defaultValue: [])
    }

    func saveRules(_ rules: [KeyRule]) throws {
        try save(rules, to: fileURL)
    }

    func loadActionHistory() throws -> KeyActionHistory {
        try load(from: historyFileURL, defaultValue: KeyActionHistory())
    }

    func saveActionHistory(_ history: KeyActionHistory) throws {
        try save(history, to: historyFileURL)
    }

    private func load<T: Decodable>(from url: URL, defaultValue: T) throws -> T {
        guard fileManager.fileExists(atPath: url.path) else {
            return defaultValue
        }
        let data = try Data(contentsOf: url)
        return try decoder.decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, to url: URL) throws {
        let directoryURL = url.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directoryURL.path) {
            try fileManager.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true
            )
        }
        let data = try encoder.encode(value)
        try data.write(to: url, options: [.atomic])
    }

    private static func defaultFileURL() -> URL {
        AppSupportStorage.fileURL(named: rulesFileName)
    }

    private static func applicationSupportDirectory() -> URL {
        AppSupportStorage.baseDirectoryURL().deletingLastPathComponent()
    }

    private static func migrateLegacyFilesIfNeeded(
        rulesFileURL: URL,
        historyFileURL: URL,
        fileManager: FileManager
    ) {
        let legacyDirectoryURL = applicationSupportDirectory()
            .appendingPathComponent(legacyApplicationSupportName, isDirectory: true)
        let legacyRulesFileURL = legacyDirectoryURL
            .appendingPathComponent(rulesFileName)
        let legacyHistoryFileURL = legacyDirectoryURL
            .appendingPathComponent(actionHistoryFileName)

        copyLegacyFileIfNeeded(
            from: legacyRulesFileURL,
            to: rulesFileURL,
            fileManager: fileManager
        )
        copyLegacyFileIfNeeded(
            from: legacyHistoryFileURL,
            to: historyFileURL,
            fileManager: fileManager
        )
    }

    private static func copyLegacyFileIfNeeded(
        from legacyFileURL: URL,
        to destinationFileURL: URL,
        fileManager: FileManager
    ) {
        guard fileManager.fileExists(atPath: legacyFileURL.path),
              !fileManager.fileExists(atPath: destinationFileURL.path)
        else {
            return
        }

        do {
            try fileManager.createDirectory(
                at: destinationFileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try fileManager.copyItem(at: legacyFileURL, to: destinationFileURL)
        } catch {
            ruleStoreLogger.error("Failed to migrate legacy configuration: \(error.localizedDescription, privacy: .public)")
        }
    }
}
