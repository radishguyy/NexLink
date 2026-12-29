# Security Model

## Core Principles

1. **Local-only connectivity**: Discovery uses link-local mDNS (`_nexlink._tcp` on `local.`), local ADB, and local LAN TLS 1.3 sessions. No cloud services are contacted.
2. **Least privilege**: No Android root access is required. The Android companion requests only `INTERNET`, `ACCESS_NETWORK_STATE`, `ACCESS_WIFI_STATE`, and `CHANGE_WIFI_MULTICAST_STATE`.
3. **Zero shell interpolation**: All subprocesses (`adb`, `scrcpy`) execute via `Foundation.Process` with explicit `executableURL` and argument arrays (`[String]`), never `/bin/sh -c`.
4. **Hardware-backed & owner-isolated key storage**:
   - **macOS**: ECDSA P-256 identity keypair and pinned Android peer SHA-256 fingerprints are stored in an owner-only (`0700` directory / `0600` file) identity store under `~/Library/Application Support/NexLink/identity/device_identity.json` (following the same macOS pattern as OpenSSH `~/.ssh/id_ed25519`, ADB `~/.android/adbkey`, and Syncthing). This allows `NexLinkApp`, `dist/NexLink.app`, and `nexlink` CLI to share one identity without triggering repeated legacy macOS `login` Keychain password dialogs on every rebuild. `KeychainStore` remains available for future Developer-ID-signed Data Protection Keychain builds.
   - **Android**: ECDSA P-256 TLS server keypair & X.509 certificate live in `AndroidKeyStore` via `KeystoreIdentity`.
5. **Channel-bound mutual authentication**:
   - The macOS client verifies the TLS leaf certificate SHA-256 matches the challenge's claimed fingerprint and signs `nexlink-auth-v1:<serverCertFingerprint>:<nonceBase64>`, preventing MITM credential forwarding.
   - First-time pairing requires comparing a symmetric 6-digit SAS code derived from both peer fingerprints and explicitly tapping **Allow** on Android.
   - Certificate fingerprint changes for a previously pinned peer trigger `TLSSessionError.certificateFingerprintMismatch` and abort the session.
6. **No plaintext secret persistence**: Wireless ADB pairing codes are never `Codable`, never written to disk, and redacted in `NexLinkLogger` and `WirelessPairingRequest.description`. `TrustedDeviceStore` writes non-secret metadata only with POSIX mode `0600`.
7. **Strict layer separation**: Bonjour discovery and ADB visibility are never conflated with `nexlinkPairing` or `authenticatedSession`.

## Threat Model

| Threat | Mitigation |
|--------|------------|
| Command injection via IP, port, serial, or window title | Strict allow-list validation (`InputValidator`, `MirroringConfig`) + `Process` argument arrays (no shell). |
| LAN MITM / rogue peer spoofing `_nexlink._tcp` | TLS 1.3 encryption + leaf certificate SHA-256 pinning + symmetric 6-digit SAS verification + channel-bound ECDSA challenge signature. |
| Memory exhaustion via malicious TCP peer | `SessionFrameCodec` caps frame length at `1 MiB` (`1_048_576` bytes) and enforces read timeouts. |
| Pairing code leakage via logs or crash dumps | `WirelessPairingRequest` is non-`Codable`, `NexLinkLogger.redactedArguments` scrubs `pair`/`--code`, SwiftUI uses `SecureField`, CLI supports interactive stdin. |
| Unintended ADB port exposure | NexLink never advertises ADB ports on `_nexlink._tcp`, never runs `adb tcpip 5555`, and never enables USB/Wireless debugging silently. |
| Hung subprocess blocking UI or CLI | `ProcessRunner` enforces timeouts, cooperative cancellation, concurrent stdout/stderr draining, and SIGTERM → SIGKILL cleanup. |

## Third-Party Tooling (`scrcpy`)

- NexLink invokes a user-installed local `scrcpy` binary ([Genymobile/scrcpy](https://github.com/Genymobile/scrcpy), **Apache-2.0 License**) rather than bundling opaque binaries in the repository.
- Every mirroring invocation targets an explicit validated serial (`--serial <serial>`) so multiple attached Android devices are never chosen ambiguously.
- Enabling **Read-Only** passes `--no-control` and suppresses `--stay-awake` / `--turn-screen-off`.

## ADB Security Implications

- ADB grants shell and debugging access to the connected Android device. Only authorize trusted Macs, keep Wireless debugging disabled on untrusted public networks, and never disable macOS SIP, Gatekeeper, or firewall protections.
