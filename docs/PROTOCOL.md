# Protocol Specification (Milestone 1)

Milestone 1 defines local discovery metadata and conceptual device models only. It does **not** implement the final encrypted application wire protocol (scheduled for Milestone 2).

## Bonjour / mDNS Service Discovery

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
| `os` | No | 24 | OS release version (e.g., `15`). |

### Disallowed TXT Keys

The following keys must **never** be advertised and are actively stripped on receipt by `ServiceTXTParser`:

`pairingCode`, `secret`, `token`, `adbPort`, `serial`, `imei`

ADB wireless discovery remains strictly separate from `_nexlink._tcp`.

## Conceptual Device Model

Canonical schema: [packages/protocol/device.schema.json](../packages/protocol/device.schema.json)

```json
{
  "id": "adb:EXAMPLE01",
  "name": "Redmi Note 17 Pro 5G",
  "manufacturer": "Xiaomi",
  "model": "25090RA98G",
  "platform": "android",
  "osVersion": "Android 15",
  "connectionType": "usb",
  "connectionState": "connected",
  "lastSeen": "2026-12-29T00:00:00Z"
}
```

### Enumerations

- `DevicePlatform`: `android`, `macos`, `unknown`
- `ConnectionType`: `usb`, `wifi`, `bonjour`, `unknown`
- `ConnectionState`: `discovered`, `connecting`, `connected`, `unauthorized`, `offline`, `disconnected`, `error`

## Wireless Pairing Model (Milestone 1 vs. Future)

- **Milestone 1 (ADB Wireless Debugging)**: Pairing uses Android's built-in `adb pair <ip>:<pairing-port> <code>`, followed by a separate `adb connect <ip>:<connection-port>`. NexLink strictly distinguishes pairing port and connection port and never persists the pairing code.
- **Milestone 2+ (Native NexLink Session)**: Explicit user-approved pairing with mutual authentication, TLS 1.3 transport, and credential storage in macOS Keychain / Android Keystore.
