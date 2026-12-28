# Milestone 2 — Authenticated TLS Sessions, Unified Device Identity & Screen Mirroring

**Status**: **IMPLEMENTED & UNIT-TESTED (Awaiting physical hardware pairing + mirroring confirmation)**

## Implemented Functionality

### Milestone 2A — Authenticated Pairing & TLS 1.3 Transport
- **Shared Session Protocol** ([packages/protocol/session-protocol.json](../packages/protocol/session-protocol.json)): 4-byte big-endian length-prefixed UTF-8 JSON frames (`1 MiB` cap), channel-bound ECDSA P-256 authentication, and symmetric 6-digit SAS verification.
- **macOS (`NexLinkCore`)**:
  - `SessionProtocol.swift`: `SessionFrameCodec`, `SessionMessage`, `PairingSAS`.
  - `DeviceIdentityManager.swift`: persistent ECDSA P-256 identity keypair and pinned peer SHA-256 certificate fingerprints stored in macOS Keychain (`KeychainStore`).
  - `TLSSessionTransport.swift`: `Network.framework` (`NWConnection` + `NWProtocolTLS.Options`) TLS 1.3 transport conforming to `DeviceTransport` with real framed `send(_:)`, `receive()`, leaf certificate SHA-256 pinning, SAS pairing prompt, and `ping()` RTT measurement.
  - `DeviceRegistry.swift`: unifies simultaneous USB + Wi-Fi ADB attachments sharing `ro.serialno` into one logical device card while preserving separate ADB endpoints and companion TLS endpoints, and overlays `nexlinkPairing` / `authenticatedSession` layers.
- **Android (`apps/android`)**:
  - `PairingCrypto.kt`: cross-platform SHA-256, 6-digit SAS derivation, and ECDSA P-256 X.509 SPKI DER verification.
  - `KeystoreIdentity.kt`: `AndroidKeyStore`-backed ECDSA P-256 TLS server identity + pinned Mac peer storage.
  - `SessionFrameCodec.kt` & `TlsSessionServer.kt`: active TLS `SSLServerSocket` bound on the port advertised via `_nexlink._tcp.`, handling explicit 6-digit SAS approval (60s window), certificate/key pinning, automatic pinned reconnect, and keepalive `session.ping`/`session.pong`.
  - `MainActivity.kt`: monochrome pairing approval modal (**Allow** / **Reject**), live TLS session status, and **Paired Macs** list with **Unpair**.

### Milestone 2B — Screen Mirroring & Remote Input (`scrcpy`)
- **macOS (`NexLinkCore` + `NexLinkFeatures`)**:
  - `ScrcpyExecutableLocator.swift`: auto-detection, custom path validation, and version parsing (`scrcpy 3.3.4`, Apache-2.0).
  - `MirroringConfig.swift`: validated `Process` argument array builder (`--serial`, `--max-size`, `--max-fps`, `--video-bit-rate`, `--stay-awake`, `--turn-screen-off`, `--no-control`, `--always-on-top`, sanitized `--window-title`).
  - `ScrcpySessionManager.swift`: manages active `scrcpy` mirroring subprocesses per explicit serial, with stderr log tailing and clean termination.
  - `MirroringView.swift` & `SettingsView.swift`: native monochrome SwiftUI **Mirroring** sidebar tab, target transport picker (USB vs. Wi-Fi), quality presets, quick **Mirror** button on `DeviceCardView`, and custom `scrcpy` path setting.
- **CLI (`nexlink`)**:
  - `nexlink doctor [--json]` and `nexlink diagnostics [--json]` report `scrcpy` availability and version.
  - `nexlink session connect <ip> <tls-port> [--pair]` performs TLS 1.3 handshake + SAS display + ping RTT.
  - `nexlink mirror <serial> [options]` launches mirroring via the validated `MirroringConfig` argument builder.

## Verified Results

- **macOS `swift build`** (`x86_64`, Swift `6.2.4`): **PASSED** (`18.72s`, 0 errors, 0 warnings).
- **macOS `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`**: **PASSED — 41/41 tests, 0 failures** (`0.303s`):
  - `ADBClientTests` (6), `ADBOutputParserTests` (5), `CLIParserTests` (5), `DeviceRegistryAndDiscoveryTests` (9), `InputValidatorTests` (5), `MirroringTests` (3), `ProcessRunnerTests` (4), `SessionProtocolTests` (4).
- **macOS CLI smoke checks**: `nexlink doctor` and `nexlink doctor --json` detected `ADB 1.0.41 (36.0.2-14143358)`, `scrcpy 3.3.4`, and live `REDMI Note 17 Pro 5G (Android 16)` on `192.168.1.12:41313`.
- **Android Gradle** (`:app:assembleDebug :app:testDebugUnitTest :app:lintDebug --no-daemon` with Temurin JDK 17 + Gradle 8.11.1 + Android SDK 35): **BUILD SUCCESSFUL** (`1m 27s`, all unit tests including cross-platform SAS & ECDSA verification passed, 0 lint errors).

## Hardware Validation Steps (Xiaomi REDMI Note 17 Pro 5G / HyperOS)

1. **Install updated Android APK** (with phone unlocked and HyperOS **Developer options → Install via USB** enabled):
   ```bash
   adb -s 192.168.1.12:41313 install -r apps/android/app/build/outputs/apk/debug/app-debug.apk
   adb -s 192.168.1.12:41313 shell am start -n com.nexlink.app/.MainActivity
   ```
   Confirm the `NexLink` header sits cleanly below the Android 16 status bar.
2. **Test TLS 1.3 Pairing & Session**:
   - Tap **Start Service** in the Android NexLink app (`TLS Listening (:<port>)` + `Advertising`).
   - Launch `cd apps/macos && swift run NexLinkApp`.
   - Click **Pair TLS** on the `REDMI Note 17 Pro 5G` card.
   - Verify the identical **6-digit SAS code** appears on both Mac and phone, then tap **Allow** on Android.
   - Confirm the card gains `Paired` + `Session` badges and shows ping RTT (`ms`), and reconnects automatically without re-pairing on restart.
3. **Test Screen Mirroring & Remote Input**:
   - Open the **Mirroring** tab in `NexLinkApp` (or run `swift run nexlink mirror 192.168.1.12:41313 --max-size 1280 --max-fps 60`).
   - Verify video, mouse clicks/scrolling, keyboard typing, preset toggles, and clean Stop.
   - Connect USB simultaneously and confirm `REDMI Note 17 Pro 5G` unifies into **1 card** with both `USB` and `Wi-Fi` transport indicators and selectable mirroring targets.
