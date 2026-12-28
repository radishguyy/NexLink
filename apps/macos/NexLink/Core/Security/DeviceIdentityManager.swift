import CryptoKit
import Foundation

/// Pinned peer identity stored securely in macOS Keychain (non-secret metadata + SHA-256 cert pin).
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

/// Manages this Mac's persistent ECDSA P-256 identity key and pinned Android peer certificates in Keychain.
/// Never writes private keys to plaintext files.
public actor DeviceIdentityManager {
    private static let privateKeyAccount = "macos.identity.p256.private"
    private static let deviceIdAccount = "macos.identity.deviceId"
    private static let pinnedPeersAccount = "macos.identity.pinnedPeers"

    private let keychain: KeychainStore
    private var cachedPrivateKey: P256.Signing.PrivateKey?
    private var cachedDeviceId: String?

    public init(keychain: KeychainStore = KeychainStore()) {
        self.keychain = keychain
    }

    public func localDeviceId() throws -> String {
        if let cachedDeviceId {
            return cachedDeviceId
        }
        if let data = try keychain.retrieve(forAccount: Self.deviceIdAccount),
           let id = String(data: data, encoding: .utf8),
           !id.isEmpty {
            cachedDeviceId = id
            return id
        }
        let generated = UUID().uuidString.lowercased()
        try keychain.store(data: Data(generated.utf8), forAccount: Self.deviceIdAccount)
        cachedDeviceId = generated
        return generated
    }

    public func localDisplayName() -> String {
        Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    }

    public func privateKey() throws -> P256.Signing.PrivateKey {
        if let cachedPrivateKey {
            return cachedPrivateKey
        }
        if let raw = try keychain.retrieve(forAccount: Self.privateKeyAccount) {
            let loaded = try P256.Signing.PrivateKey(rawRepresentation: raw)
            cachedPrivateKey = loaded
            return loaded
        }
        let created = P256.Signing.PrivateKey()
        try keychain.store(data: created.rawRepresentation, forAccount: Self.privateKeyAccount)
        cachedPrivateKey = created
        return created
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
        guard let data = try? keychain.retrieve(forAccount: Self.pinnedPeersAccount) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([PinnedPeerRecord].self, from: data)) ?? []
    }

    public func pinnedPeer(forDeviceId deviceId: String) -> PinnedPeerRecord? {
        loadPinnedPeers().first { $0.id == deviceId }
    }

    public func isPinned(deviceId: String, serverCertFingerprint: String) -> Bool {
        guard let record = pinnedPeer(forDeviceId: deviceId) else { return false }
        return record.serverCertFingerprint.caseInsensitiveCompare(serverCertFingerprint) == .orderedSame
    }

    public func pinPeer(_ record: PinnedPeerRecord) throws {
        var peers = loadPinnedPeers().filter { $0.id != record.id }
        peers.append(record)
        try savePinnedPeers(peers)
    }

    public func unpair(deviceId: String) throws {
        let peers = loadPinnedPeers().filter { $0.id != deviceId }
        try savePinnedPeers(peers)
    }

    private func savePinnedPeers(_ peers: [PinnedPeerRecord]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(peers)
        try keychain.store(data: data, forAccount: Self.pinnedPeersAccount)
    }
}
