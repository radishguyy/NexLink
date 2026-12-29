import CryptoKit
import Foundation

/// Pinned peer identity metadata (public SHA-256 certificate pin; non-secret).
public struct PinnedPeerRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: String // Companion device ID
    public let deviceName: String
    public let serverCertFingerprint: String
    public let pairedAt: Date

    public init(id: String, deviceName: String, serverCertFingerprint: String, pairedAt: Date = Date()) {
        self.id = id
        self.deviceName = deviceName
        self.serverCertFingerprint = serverCertFingerprint.lowercased()
        self.pairedAt = pairedAt
    }
}

/// Manages this Mac's persistent ECDSA P-256 identity key and pinned Android peer certificates.
///
/// Uses an owner-only (`0700` directory / `0600` file) identity store under Application Support
/// (following the same macOS CLI/app pattern as OpenSSH `~/.ssh/id_ed25519`, ADB `~/.android/adbkey`,
/// and Syncthing) so unsigned/rebuilt SwiftPM binaries and `nexlink` CLI share one identity without
/// triggering repeated legacy macOS `login` Keychain password dialogs on every rebuild.
public actor DeviceIdentityManager {
    private struct StoredIdentity: Codable {
        var deviceId: String
        var privateKeyBase64: String
        var pinnedPeers: [PinnedPeerRecord]
    }

    private let identityFileURL: URL
    private let fileManager: FileManager
    private var cachedIdentity: StoredIdentity?

    public init(identityFileURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        if let identityFileURL {
            self.identityFileURL = identityFileURL
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.identityFileURL = appSupport
                .appendingPathComponent("NexLink", isDirectory: true)
                .appendingPathComponent("identity", isDirectory: true)
                .appendingPathComponent("device_identity.json", isDirectory: false)
        }
    }

    public func localDeviceId() throws -> String {
        try loadOrCreateIdentity().deviceId
    }

    public func localDisplayName() -> String {
        Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    }

    public func privateKey() throws -> P256.Signing.PrivateKey {
        let state = try loadOrCreateIdentity()
        guard let raw = Data(base64Encoded: state.privateKeyBase64) else {
            throw KeychainError.invalidData
        }
        return try P256.Signing.PrivateKey(rawRepresentation: raw)
    }

    public func publicKeyDerBase64() throws -> String {
        let key = try privateKey()
        return key.publicKey.derRepresentation.base64EncodedString()
    }

    public func localFingerprint() throws -> String {
        let key = try privateKey()
        return PairingSAS.sha256Hex(key.publicKey.derRepresentation)
    }

    /// Signs the channel-bound authentication challenge using ECDSA P-256 (ASN.1 DER output).
    public func signAuthChallenge(serverCertFingerprint: String, nonceBase64: String) throws -> String {
        let key = try privateKey()
        let payload = PairingSAS.authSignaturePayload(
            serverCertFingerprint: serverCertFingerprint,
            nonceBase64: nonceBase64
        )
        let signature = try key.signature(for: payload)
        return signature.derRepresentation.base64EncodedString()
    }

    public func loadPinnedPeers() -> [PinnedPeerRecord] {
        (try? loadOrCreateIdentity().pinnedPeers) ?? []
    }

    public func pinnedPeer(forDeviceId deviceId: String) -> PinnedPeerRecord? {
        loadPinnedPeers().first { $0.id == deviceId }
    }

    public func isPinned(deviceId: String, serverCertFingerprint: String) -> Bool {
        guard let record = pinnedPeer(forDeviceId: deviceId) else { return false }
        return record.serverCertFingerprint.caseInsensitiveCompare(serverCertFingerprint) == .orderedSame
    }

    public func pinPeer(_ record: PinnedPeerRecord) throws {
        var state = try loadOrCreateIdentity()
        state.pinnedPeers.removeAll { $0.id == record.id }
        state.pinnedPeers.append(record)
        try saveIdentity(state)
    }

    public func unpair(deviceId: String) throws {
        var state = try loadOrCreateIdentity()
        state.pinnedPeers.removeAll { $0.id == deviceId }
        try saveIdentity(state)
    }

    private func loadOrCreateIdentity() throws -> StoredIdentity {
        if let cachedIdentity {
            return cachedIdentity
        }

        if fileManager.fileExists(atPath: identityFileURL.path) {
            let data = try Data(contentsOf: identityFileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let decoded = try? decoder.decode(StoredIdentity.self, from: data),
               !decoded.deviceId.isEmpty,
               Data(base64Encoded: decoded.privateKeyBase64) != nil {
                cachedIdentity = decoded
                return decoded
            }
        }

        let newKey = P256.Signing.PrivateKey()
        let fresh = StoredIdentity(
            deviceId: UUID().uuidString.lowercased(),
            privateKeyBase64: newKey.rawRepresentation.base64EncodedString(),
            pinnedPeers: []
        )
        try saveIdentity(fresh)
        return fresh
    }

    private func saveIdentity(_ state: StoredIdentity) throws {
        let directory = identityFileURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        try data.write(to: identityFileURL, options: [.atomic])
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: identityFileURL.path)

        cachedIdentity = state
    }
}
