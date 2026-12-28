# NexLink

> "Your Android. Your Mac. One connected workspace."

NexLink is a native cross-device connectivity ecosystem connecting Android smartphones with macOS computers — minimal monochrome UI, local-first connectivity, zero unnecessary cloud dependencies, and no Android root access required.

## Active Scope: Milestone 1 — Device Connectivity & Discovery

Milestone 1 establishes a reliable connectivity foundation:

- **ADB Abstraction Layer** (`NexLinkCore`): safe `Process`-based command runner (argument arrays, timeouts, cancellation, no shell interpolation), executable auto-detection & custom path configuration, `adb devices -l` parsing, device property enrichment, and explicit handling of `connected`, `unauthorized`, `offline`, `disconnected`, and server-unavailable states.
- **USB & Wireless ADB Connectivity**: multi-device enumeration, manual IP/port entry, distinct pairing port & connection port handling, wireless pairing (`adb pair`), wireless connection (`adb connect`), disconnection (`adb disconnect`), and non-secret trusted device metadata persistence.
- **Bonjour / mDNS Discovery** (`Network.framework`): local `_nexlink._tcp` discovery strictly separated from ADB wireless discovery, TXT metadata validation, disallowed sensitive key stripping, and device deduplication.
- **Native macOS SwiftUI App** (`apps/macos`): minimal monochrome dashboard (`Overview`, `Devices`, `Connections`, `Settings`) wired to real application state via Swift `Observation`.
- **Local Development CLI** (`nexlink`): `doctor`, `adb version`, `devices [--watch] [--json]`, `wifi pair`, `wifi connect`, `wifi disconnect`, and `diagnostics [--json]`.
- **Android Companion App** (`apps/android`): Kotlin + Jetpack Compose minimal monochrome app exposing device identity, local network diagnostics, and `NsdManager`-based `_nexlink._tcp.` discovery advertisement with minimal permissions.

Future milestones (NOT implemented in Milestone 1): screen mirroring (evaluating [scrcpy](https://github.com/Genymobile/scrcpy), Apache-2.0), remote mouse/keyboard control, virtual webcam (`CoreMediaIO`), bidirectional file transfer, and notification forwarding.

## Target Platforms

- **Desktop**: macOS 14+ (validated on macOS Sequoia 15.8.3, Intel `x86_64`).
- **Mobile**: Android 8.0+ (API 26+, targeting API 35; hardware validation target: Xiaomi Redmi Note 17 Pro 5G / HyperOS 3).

## Monorepo Structure

```text
NexLink/
├── apps/
│   ├── macos/                 # Swift Package (NexLinkCore, NexLinkFeatures, NexLink app, nexlink CLI, Tests)
│   └── android/               # Kotlin + Jetpack Compose companion app (Gradle)
├── packages/
│   ├── protocol/              # Conceptual device & discovery schemas
│   └── design-system/         # Minimal monochrome design tokens
├── infrastructure/
│   ├── scripts/               # Local audit helpers
│   ├── packaging/             # Reserved for future packaging
│   └── ci/                    # Reserved for future CI helpers
├── docs/                      # Architecture, Protocol, Security, Development, Milestone 1 report
├── .github/workflows/         # GitHub Actions CI (macOS Intel + Android)
├── LICENSE                    # MIT
├── CONTRIBUTING.md
└── README.md
```

## Quick Start

### macOS (Swift Package Manager)

```bash
cd apps/macos
swift build
swift test
swift run nexlink doctor
swift run NexLinkApp
```

### Android (requires JDK 17+, Gradle 8.9+, and Android SDK 35)

```bash
cd apps/android
gradle :app:assembleDebug :app:testDebugUnitTest :app:lintDebug
```

See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for setup details and [docs/MILESTONE-1.md](docs/MILESTONE-1.md) for current validation status and physical hardware testing steps.

## License

MIT License — see [LICENSE](LICENSE).
