# Protocol Specification

## 1. Bonjour / mDNS Service Discovery (`_nexlink._tcp`)

- **Service Type**: `_nexlink._tcp` (Android `NsdManager` uses `_nexlink._tcp.`)
- **Domain**: `local.`
- **Protocol Version**: `1`
- **Canonical Spec**: [packages/protocol/service-discovery.json](../packages/protocol/service-discovery.json)

### TXT Record Keys

| Key | Required | Max Length | Description |
|-----|----------|------------|-------------|
| `v` | Yes | 4 | Protocol version integer string (currently `"1"`). |
| `id` | Yes | 64 | Ephemeral random companion identifier (`[A-Za-z0-9-_]`). |
| `plat` | Yes | 16 | Platform identifier (`"android"`). |
| `name` | No | 63 | User-facing device display name. |
| `mfr` | No | 48 | Manufacturer name (e.g., `Xiaomi`). |
| `model` | No | 48 | Hardware model identifier. |
| `os` | No | 24 | OS release version (e.g., `16`). |

### Disallowed TXT Keys

Never advertised and actively stripped on receipt by `ServiceTXTParser`:
`pairingCode`, `secret`, `token`, `adbPort`, `serial`, `imei`.

ADB wireless discovery remains strictly separate from `_nexlink._tcp`.

---

## 2. Authenticated Session Protocol v1 (Milestone 2A)

Canonical spec: [packages/protocol/session-protocol.json](../packages/protocol/session-protocol.json)

### Transport & Framing
- **Server**: Android companion app binds an `SSLServerSocket` (TLS 1.3 preferred, TLS 1.2 fallback) using an `AndroidKeyStore`-backed ECDSA P-256 keypair and self-signed X.509 certificate, and advertises that exact port via `_nexlink._tcp.`.
- **Client**: macOS `TLSSessionTransport` (`Network.framework` `NWConnection` + `NWProtocolTLS.Options`) captures the peer's leaf X.509 certificate SHA-256 fingerprint (`serverCertFingerprint`).
- **Framing**: 4-byte big-endian unsigned payload length followed by a UTF-8 JSON envelope (`maxPayloadBytes = 1 MiB`).

### Channel-Bound Handshake & SAS Pairing

1. **Server → Client (`auth.challenge`)**: sends `deviceId`, `deviceName`, `fingerprint` (`serverCertFingerprint`), and a fresh 32-byte random `nonceBase64`.
2. **Channel Binding Check (Client)**: Mac verifies `claimedFingerprint == observedTlsLeafCertFingerprint`. If a different fingerprint is already pinned for `deviceId` in macOS Keychain, the connection is aborted immediately.
3. **Client Identity & Signature**: Mac signs `nexlink-auth-v1:<serverCertFingerprint>:<nonceBase64>` using its Keychain-stored ECDSA P-256 private key (`SHA256withECDSA`, ASN.1 DER) and sends `auth.response` with its X.509 SubjectPublicKeyInfo DER public key (`publicKeyDerBase64`), `fingerprint = SHA256(publicKeyDer)`, and `signatureDerBase64`.
4. **Signature Verification (Server)**: Android checks `SHA256(publicKeyDer) == fingerprint` and verifies the ASN.1 DER ECDSA signature against the exact `serverCertFingerprint` and `nonceBase64`.
5. **Explicit First-Time Pairing (6-Digit SAS)**:
   - If the Mac's `(deviceId, fingerprint)` is not yet pinned on Android, both devices compute:
     `SAS = bigEndianUInt32(SHA256("nexlink-sas-v1:" + min(fpA, fpB) + ":" + max(fpA, fpB))[0..3]) % 1_000_000` (zero-padded to 6 digits).
   - Both devices display the identical 6-digit code. The user explicitly taps **Allow** (or **Reject**) on Android within 60 seconds.
   - On approval, Android pins the Mac's public key fingerprint and sends `pair.confirm`; macOS pins `serverCertFingerprint` in macOS Keychain and sends `session.hello`.
6. **Authenticated Session**: Android replies `session.ack` (`authenticated: true`, `capabilities: ["ping"]`). Subsequent reconnects with pinned peers authenticate automatically without re-pairing.
7. **Keepalive**: macOS sends `session.ping` every 10 seconds and measures round-trip latency from `session.pong`.

---

## 3. Conceptual Device Model

Canonical schema: [packages/protocol/device.schema.json](../packages/protocol/device.schema.json)

Enumerations:
- `DevicePlatform`: `android`, `macos`, `unknown`
- `ConnectionType`: `usb`, `wifi`, `bonjour`, `unknown`
- `ConnectionState`: `discovered`, `connecting`, `connected`, `unauthorized`, `offline`, `disconnected`, `error`
- `ConnectionLayer`: `discovery`, `adbConnection`, `nexlinkPairing`, `authenticatedSession`
