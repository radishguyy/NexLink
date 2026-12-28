# Architecture

## Overview

NexLink Milestone 1 separates connectivity, discovery, state management, CLI tooling, and native UI into small, focused Swift 6 and Kotlin modules.

```mermaid
flowchart LR
  subgraph macOS["macOS (Swift 6 / x86_64)"]
    UI["NexLink SwiftUI App\n(NexLinkFeatures + App)"]
    CLI["nexlink CLI"]
    CM["ConnectionManager\n(@Observable @MainActor)"]
    REG["DeviceRegistry\n(Deduplication & Lifecycle)"]
    ADB["ADBClient + ADBOutputParser\n+ ProcessRunner"]
    BNJ["BonjourBrowser\n(Network.framework _nexlink._tcp)"]
    STORE["TrustedDeviceStore\n(Non-secret JSON)"]
  end

  subgraph Android["Android Companion (Kotlin / Compose)"]
    ACT["MainActivity"]
    ID["DeviceIdentity"]
    ADV["DiscoveryAdvertiser\n(NsdManager _nexlink._tcp.)"]
  end

  UI --> CM
  CM --> REG
  CM --> ADB
  CM --> BNJ
  CM --> STORE
  CLI --> ADB
  ADV -.->|mDNS local network| BNJ
```

## Architectural Adjustment Note

To satisfy Swift Package Manager's requirement against nested/overlapping target source roots while keeping the requested directory tree intact, `apps/macos/Package.swift` defines non-overlapping targets:

- `NexLinkCore` (`NexLink/Core`) — Models, ADB, Transport, Discovery, Security, Persistence, Logging, State.
- `NexLinkFeatures` (`NexLink/Features`) — Native monochrome SwiftUI views.
- `NexLinkApp` (`NexLink/App`) — `@main` macOS GUI executable (renamed from `NexLink` to avoid case-insensitive APFS collisions with the `nexlink` CLI binary).
- `NexLinkCLI` (`CLI`) — Local development CLI executable (`nexlink` product).
- `NexLinkCoreTests` / `NexLinkCLITests` (`Tests/...`) — Unit test suites.

## Four Distinct Connectivity Layers

NexLink explicitly separates connectivity stages using `ConnectionLayer` so ADB enumeration is **never** presented as an authenticated NexLink session:

1. `discovery` — Device observed via Bonjour/mDNS (`_nexlink._tcp`) only.
2. `adbConnection` — Device enumerated or connected via ADB (USB or wireless ADB).
3. `nexlinkPairing` — Explicit user-approved NexLink pairing (Milestone 2+).
4. `authenticatedSession` — TLS-authenticated NexLink application session (Milestone 2+).

## Transport Abstraction

```swift
public protocol DeviceTransport: Sendable {
    var transportType: ConnectionType { get }
    func connect() async throws
    func disconnect() async
    func send(_ data: Data) async throws
    func receive() -> AsyncThrowingStream<Data, Error>
}
```

- `ADBTransport` — Verifies device attachment and state (`connected`, `unauthorized`, `offline`) over ADB without conflating it with a framed NexLink session.
- `WiFiTransport` — Wraps wireless ADB connect/disconnect using validated `WirelessEndpoint` values.
- Framed payload `send(_:)` and `receive()` intentionally return `TransportError.unsupportedOperation` in Milestone 1 until Milestone 2 introduces the encrypted session protocol.

## Multi-Device & Lifecycle Handling

- No code assumes a single connected Android device; all enumerations return arrays keyed by stable logical ID (`adb:<serial>` or `nexlink:<ephemeralId>`).
- `DeviceRegistry` deduplicates ADB and Bonjour entries when they share a resolved local host IP, enriching metadata without hiding active layers.
- Unplugged ADB devices transition to `disconnected` (preserving visibility for reconnection) and recover cleanly to `connected` when reattached.
- Disappeared Bonjour-only services are removed immediately.

## Future Open-Source Integration (`scrcpy`)

For Milestone 2 screen mirroring, NexLink plans to evaluate integrating [Genymobile/scrcpy](https://github.com/Genymobile/scrcpy) (Apache-2.0 license). The local development environment already has `scrcpy 3.3.4` installed via Homebrew. Before bundling any binaries or source, license notices, distribution obligations, and Intel `x86_64` dynamic library dependencies must be audited.
