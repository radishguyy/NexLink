import CryptoKit
import XCTest
@testable import NexLinkCore

final class SessionProtocolTests: XCTestCase {
    func testFrameCodecHandlesFragmentedAndCoalescedReads() throws {
        let msg1 = SessionMessage(type: .sessionPing, timestampMs: 1_700_000_000_000)
        let msg2 = SessionMessage(type: .sessionPong, timestampMs: 1_700_000_000_042)

        let frame1 = try SessionFrameCodec.encodeMessage(msg1)
        let frame2 = try SessionFrameCodec.encodeMessage(msg2)
        var combined = Data()
        combined.append(frame1)
        combined.append(frame2)

        var codec = SessionFrameCodec()
        var decoded: [SessionMessage] = []

        // Feed 3 bytes at a time to exercise arbitrary TCP fragmentation + coalescing.
        var offset = combined.startIndex
        while offset < combined.endIndex {
            let end = combined.index(offset, offsetBy: 3, limitedBy: combined.endIndex) ?? combined.endIndex
            let extracted = try codec.appendAndExtractFrames(Data(combined[offset..<end]))
            for payload in extracted {
                decoded.append(try SessionFrameCodec.decodeMessage(from: payload))
            }
            offset = end
        }

        XCTAssertEqual(codec.bufferedByteCount, 0)
        XCTAssertEqual(decoded, [msg1, msg2])
    }

    func testFrameCodecRejectsEmptyAndOversizedFrames() {
        XCTAssertThrowsError(try SessionFrameCodec.encodeFrame(payload: Data()))
        let oversized = Data(repeating: 0x41, count: SessionFrameCodec.maxPayloadBytes + 1)
        XCTAssertThrowsError(try SessionFrameCodec.encodeFrame(payload: oversized))

        // Craft wire header claiming > 1 MiB.
        var codec = SessionFrameCodec()
        var badHeader = UInt32(SessionFrameCodec.maxPayloadBytes + 5).bigEndian
        let headerData = withUnsafeBytes(of: &badHeader) { Data($0) }
        XCTAssertThrowsError(try codec.appendAndExtractFrames(headerData))
    }

    func testPairingSASIsSymmetricAndMatchesCrossPlatformVector() {
        let fpA = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        let fpB = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

        let codeAB = PairingSAS.computeCode(fingerprintA: fpA, fingerprintB: fpB)
        let codeBA = PairingSAS.computeCode(fingerprintA: fpB, fingerprintB: fpA)
        let codeUpper = PairingSAS.computeCode(fingerprintA: fpA.uppercased(), fingerprintB: fpB)

        XCTAssertEqual(codeAB.count, 6)
        XCTAssertEqual(codeAB, codeBA)
        XCTAssertEqual(codeAB, codeUpper)

        // Compute expected cross-platform vector directly so Android test checks the exact same string.
        let digest = Array(SHA256.hash(data: Data("nexlink-sas-v1:\(fpA):\(fpB)".utf8)))
        let raw = (UInt32(digest[0]) << 24) | (UInt32(digest[1]) << 16) | (UInt32(digest[2]) << 8) | UInt32(digest[3])
        let expected = String(format: "%06u", raw % 1_000_000)
        XCTAssertEqual(codeAB, expected)
    }

    func testECDSAChallengeSignatureRoundTrip() throws {
        let key = P256.Signing.PrivateKey()
        let derPub = key.publicKey.derRepresentation
        let importedPub = try P256.Signing.PublicKey(derRepresentation: derPub)

        let payload = PairingSAS.authSignaturePayload(
            serverCertFingerprint: "0123456789abcdef",
            nonceBase64: "dGVzdC1ub25jZQ=="
        )
        let derSig = try key.signature(for: payload).derRepresentation
        let parsedSig = try P256.Signing.ECDSASignature(derRepresentation: derSig)

        XCTAssertTrue(importedPub.isValidSignature(parsedSig, for: payload))
    }

    func testDeviceIdentityManagerPersistsWithOwnerOnlyPermissionsAndNoKeychainPrompt() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("identity/device_identity.json")

        let manager = DeviceIdentityManager(identityFileURL: fileURL)
        let id1 = try await manager.localDeviceId()
        let fp1 = try await manager.localFingerprint()

        try await manager.pinPeer(PinnedPeerRecord(id: "peer-1", deviceName: "Redmi", serverCertFingerprint: "abc123"))

        // Verify strict 0600 file permissions (owner-only).
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(perms, 0o600)

        // Reload from fresh instance and verify stable identity + pinned peer without Keychain prompts.
        let reloaded = DeviceIdentityManager(identityFileURL: fileURL)
        let id2 = try await reloaded.localDeviceId()
        let fp2 = try await reloaded.localFingerprint()
        let isPinned = await reloaded.isPinned(deviceId: "peer-1", serverCertFingerprint: "abc123")

        XCTAssertEqual(id1, id2)
        XCTAssertEqual(fp1, fp2)
        XCTAssertTrue(isPinned)
    }
}
