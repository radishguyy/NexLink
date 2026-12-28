# Security Model

## Core Principles

1. **Local-only connectivity**: Discovery uses link-local mDNS (`_nexlink._tcp` on `local.`) and local ADB. No cloud services are contacted.
2. **Least privilege**: No Android root access is required. The Android companion requests only `INTERNET`, `ACCESS_NETWORK_STATE`, `ACCESS_WIFI_STATE`, and `CHANGE_WIFI_MULTICAST_STATE`.
3. **Zero shell interpolation**: All subprocesses execute via `Foundation.Process` with explicit `executableURL` and argument arrays (`[String]`), never `/bin/sh -c`.
4. **Input validation**: Hosts (IPv4/IPv6/RFC 1123 subset), TCP ports (`1...65535`), 6-digit pairing codes, and ADB serials are strictly validated via `InputValidator`.
5. **No plaintext secret persistence**: Pairing codes are never `Codable`, never written to disk, and redacted in `NexLinkLogger` and `WirelessPairingRequest.description`.
6. **File permissions**: `TrustedDeviceStore` stores non-secret metadata only, with POSIX mode `0600`.
7. **Keychain readiness**: `KeychainStore` wraps macOS Security framework with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` for future Milestone 2 session credentials.
8. **Separation of trust**: Bonjour discovery and ADB visibility are never conflated with an authenticated NexLink session.

## Threat Model (Milestone 1)

| Threat | Mitigation |
|--------|------------|
| Command injection via IP, port, or serial input | Strict allow-list validation + `Process` argument arrays (no shell). |
| Pairing code leakage via logs or crash dumps | `WirelessPairingRequest` is non-`Codable`, custom description redacts code, `NexLinkLogger.redactedArguments` scrubs `pair` and `--code`, SwiftUI uses `SecureField` and clears state after pairing, CLI supports interactive stdin input. |
| Malicious mDNS peer spoofing TXT fields | Strict TXT parser checks protocol version, ID charset/length, platform enum, and strips disallowed sensitive keys. |
| Unintended ADB port exposure | NexLink never advertises ADB ports on `_nexlink._tcp`, never runs `adb tcpip 5555`, and never enables USB/Wireless debugging silently. |
| Hung subprocess blocking UI or CLI | `ProcessRunner` enforces timeouts, cooperative cancellation, concurrent stdout/stderr draining, and SIGTERM -> SIGKILL cleanup. |

## ADB Security Implications

- ADB grants powerful shell and debugging capabilities on the connected Android device.
- Only authorize trusted Macs when prompted on Android.
- On untrusted/public Wi-Fi networks, keep Android **Wireless debugging** disabled.
- NexLink never disables macOS Gatekeeper, SIP, or firewall protections.
- NexLink never runs `adb` against public internet addresses intentionally; wireless pairing is intended strictly for private local networks.

## Limitations (Milestone 1)

- End-to-end TLS-authenticated NexLink application sessions are not yet implemented (scheduled for Milestone 2).
- `nexlink wifi pair --code <6-digits>` accepts the code via CLI flag for scripting; omitting `--code` is preferred interactively so the code is not visible in process arguments (`ps`).
