import Foundation

/// Persists non-secret trusted device metadata locally as JSON.
/// Never stores pairing codes, passwords, tokens, or private keys.
public actor TrustedDeviceStore {
    private let fileURL: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(fileURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.fileURL = appSupport
                .appendingPathComponent("NexLink", isDirectory: true)
                .appendingPathComponent("trusted_devices.json", isDirectory: false)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    public func loadAll() -> [TrustedDeviceRecord] {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return []
        }
        do {
            let data = try Data(contentsOf: fileURL)
            return try decoder.decode([TrustedDeviceRecord].self, from: data)
        } catch {
            NexLinkLogger.persistence.error("Failed to load trusted devices: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    public func upsert(_ record: TrustedDeviceRecord) throws {
        var records = loadAll()
        if let index = records.firstIndex(where: { $0.id == record.id }) {
            var existing = records[index]
            existing.name = record.name
            existing.manufacturer = record.manufacturer
            existing.model = record.model
            existing.osVersion = record.osVersion
            existing.preferredHost = record.preferredHost ?? existing.preferredHost
            existing.lastConnectionPort = record.lastConnectionPort ?? existing.lastConnectionPort
            existing.lastConnectionType = record.lastConnectionType
            existing.lastSeen = record.lastSeen
            records[index] = existing
        } else {
            records.append(record)
        }
        try save(records)
    }

    public func remove(id: String) throws {
        var records = loadAll()
        records.removeAll { $0.id == id }
        try save(records)
    }

    private func save(_ records: [TrustedDeviceRecord]) throws {
        let directory = fileURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let data = try encoder.encode(records)
        try data.write(to: fileURL, options: [.atomic])
        // Restrict file permissions to current user (0600).
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
