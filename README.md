# NexLink

> "Your Android. Your Mac. One connected workspace."

NexLink is a native cross-device connectivity ecosystem connecting Android smartphones with macOS computers — minimal monochrome UI, local-first connectivity, zero unnecessary cloud dependencies, and no Android root access required.

## Current Milestones

### Milestone 1 — Device Connectivity & Discovery (Validated)
- Safe `Process`-based ADB abstraction layer (auto-detection, custom path, multi-device enumeration, `getprop` enrichment, `unauthorized`/`offline`/server-unavailable states).
- USB & Wireless ADB workflows (distinct pairing vs. connection ports, non-secret `TrustedDeviceStore`).
- Bonjour / mDNS (`_nexlink._tcp`) discovery via `Network.framework` (macOS) and `NsdManager` (Android) with IPv4-preferred resolution and deduplication.
- Minimal monochrome SwiftUI app (`NexLinkApp`), Jetpack Compose Android companion, and `nexlink` CLI.

### Milestone 2 — Authenticated TLS Sessions, Unified Cards & Screen Mirroring (Validated)
- **Authenticated Pairing & TLS 1.3 Session Transport**: `TLSSessionTransport` (`Network.framework`) + `DeviceIdentityManager` (macOS Keychain ECDSA P-256) ↔ Android `TlsSessionServer` (`AndroidKeyStore` ECDSA P-256 TLS server), channel-bound signatures, symmetric 6-digit SAS verification, certificate pinning, bidirectional unpair sync, and keepalive ping/pong RTT.
- **Unified Multi-Transport Device Cards**: merges simultaneous USB + Wi-Fi ADB attachments for the same physical device (`ro.serialno`) into one logical card while keeping ADB endpoints and companion TLS ports separate.
- **Screen Mirroring & Remote Input (`scrcpy`, Apache-2.0)**: `ScrcpyExecutableLocator`, `MirroringConfig`, `ScrcpySessionManager`, native SwiftUI `Mirroring` tab, and `nexlink mirror <serial>` CLI command.

### Milestone 3 — Always-On Companion & Bidirectional Encrypted File Transfer (Implemented)
- **Android Foreground Service (`NexLinkCompanionService`)**: runs TLS 1.3 server, `_nexlink._tcp.` discovery, and file transfers in a persistent `dataSync` foreground service across app switching and screen lock, paired with automatic TLS reconnect for pinned peers on macOS.
- **Bidirectional File Transfer over TLS 1.3**: streaming `64 KiB` chunks with incremental SHA-256 verification, atomic `.part` writes, path-traversal sanitization, native **Files** tab (drag-and-drop + Reveal in Finder), Android document picker + `MediaStore.Downloads` (zero broad storage permissions), and `nexlink file send` CLI.
- **macOS Packaging & UX**: centered 6-digit SAS pairing modal and `infrastructure/packaging/build-macos-app.sh` to generate `dist/NexLink.app`.

### Milestone 4 — Android Camera Streaming & Virtual Webcam Workflow (Implemented)
- **Android CameraX + Hardware H.264 (`H264CameraStreamer`)**: streams hardware-encoded H.264 over a dedicated TLS 1.3 media channel (`camera.*` control + binary Annex-B frames) with live front/back lens switching, torch toggle, and an explicit on-device **Stop Camera** privacy kill-switch.
- **macOS VideoToolbox Hardware Decoder (`H264VideoDecoder`)**: decodes H.264 natively into `CVPixelBuffer`/`CMSampleBuffer` frames on Intel `x86_64` QuickSync with zero FFmpeg dependency, feeding the native **Camera** tab, a clean 16:9 **"NexLink Camera"** pop-out window (for OBS Virtual Camera in Zoom/Meet/Chrome/Discord on free Apple IDs), and an optional `scrcpy --video-source=camera` launcher.

Future milestones (NOT implemented yet): Android notification sync, clipboard sharing, and paid-team signed CoreMediaIO `CMIOExtension` activation.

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
