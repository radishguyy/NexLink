# Milestone 1 — Device Connectivity & Discovery

**Status**: **COMPLETE (Pending `wifi pair` 6-digit code manual run & git commit/CI)** — macOS core, SwiftUI app, CLI (32/32 unit tests passing on Intel `x86_64`), Android companion app build/install/lint, and physical Xiaomi REDMI Note 17 Pro 5G (`2607DRA18G`, Android 16 / HyperOS) USB, wireless ADB, and Bonjour discovery deduplication validated.

## Implemented Functionality

### macOS (`apps/macos`)
- **Shared conceptual device model & enums**: `Device`, `DevicePlatform`, `ConnectionType`, `ConnectionState`, `ConnectionLayer` aligned with [packages/protocol/device.schema.json](../packages/protocol/device.schema.json).
- **Safe subprocess execution**: `ProcessRunner` using `Foundation.Process` with argument arrays, timeouts, cooperative cancellation, concurrent stdout/stderr draining, and no shell interpolation.
- **ADB abstraction layer**: `ADBExecutableLocator`, `ADBOutputParser`, `ADBClient`, `ADBError`, supporting auto-detection, custom paths, `adb version`, `adb devices -l`, multi-device enumeration, `getprop` enrichment, `unauthorized`/`offline`/server-unavailable states, and error/timeout handling.
- **Wireless ADB workflows**: distinct pairing port & connection port models (`WirelessEndpoint`, non-`Codable` `WirelessPairingRequest`), `adb pair`, `adb connect`, `adb disconnect`, and `TrustedDeviceStore` (non-secret JSON metadata, mode `0600`).
- **Bonjour / mDNS discovery**: `BonjourBrowser` (`Network.framework` `NWBrowser` on `_nexlink._tcp`), `ServiceTXTParser` (strips disallowed sensitive keys), and `DeviceRegistry` (deduplication + disconnect/reconnect lifecycle).
- **Transport abstractions**: `DeviceTransport`, `ADBTransport`, `WiFiTransport`.
- **Security foundations**: `InputValidator`, `KeychainStore`, `NexLinkLogger` with pairing-code redaction.
- **Native SwiftUI macOS UI**: minimal monochrome dashboard (`OverviewView`, `DevicesView`, `ConnectionsView`, `SettingsView`, `AddDeviceSheet`, `DeviceCardView`) wired to `@Observable @MainActor ConnectionManager`. Zero hardcoded production devices.
- **Local development CLI (`nexlink`)**: `doctor`, `adb version`, `devices [--watch] [--json]`, `wifi pair`, `wifi connect`, `wifi disconnect`, `diagnostics [--json]`.

### Android (`apps/android`)
- Kotlin + Jetpack Compose minimal monochrome companion app (`MainActivity`, `NexLinkTheme`, `DeviceIdentity`, `NetworkDiagnostics`, `DiscoveryAdvertiser`).
- Advertises `_nexlink._tcp.` via Android `NsdManager` using minimal TXT records (`v`, `id`, `name`, `plat`, `mfr`, `model`, `os`) and an ephemeral UUID.
- Requests only minimal network/multicast permissions (no camera, storage, notification, or location permissions).
- JUnit 4 unit test (`DeviceIdentityTest`).

### Repository, CI & Docs
- Monorepo layout, MIT `LICENSE`, `.gitignore`, `CONTRIBUTING.md`, JSON schemas (`packages/protocol`), monochrome tokens (`packages/design-system`).
- GitHub Actions workflow (`.github/workflows/ci.yml`) for `macos-15-intel` and `ubuntu-latest`.
- Documentation: `README.md`, `ARCHITECTURE.md`, `PROTOCOL.md`, `SECURITY.md`, `DEVELOPMENT.md`, `MILESTONE-1.md`.

## Verified Results

- **`swift build`** (macOS 15.8.3, `x86_64`, Swift 6.2.4): **PASSED** (`NexLinkCore`, `NexLinkFeatures`, `NexLinkApp`, `nexlink`).
- **`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`**: **PASSED** — **32/32 tests executed, 0 failures** in 0.268s (`ADBClientTests`: 6, `ADBOutputParserTests`: 5, `CLIParserTests`: 4, `DeviceRegistryAndDiscoveryTests`: 8, `InputValidatorTests`: 5, `ProcessRunnerTests`: 4).
- **CLI smoke tests** (against real `/usr/local/bin/adb` 36.0.2-14143358): **PASSED** (`--help`, `doctor`, `doctor --json`, `adb version`, `devices`, `devices --json`, `diagnostics --json`, invalid-IP exit code `2`).
- **macOS GUI (`swift run NexLinkApp`)**: **PASSED** — renders Overview (`ADB Ready 1.0.41`, `Discovery Listening _nexlink._tcp`), connected USB & Wi-Fi devices, and deduplicated `Discovery` + `ADB` badges (`CONNECTED: 2`, `0 available`).
- **Physical Android USB debugging (`REDMI Note 17 Pro 5G`, `2607DRA18G`, Android 16 / HyperOS, serial `6b293430`)**: **PASSED** — authorized, full metadata displayed, unplug/replug verified.
- **Wireless ADB (`nexlink wifi`)**: **PASSED** — `adb mdns services` discovered `_adb-tls-connect._tcp` on `192.168.1.12:41313`; `connect`, `disconnect`, and reconnect succeeded.
- **Android companion build, install & discovery** (local Eclipse Temurin JDK `17.0.21.1`, Gradle `8.11.1`, Android SDK 35): **PASSED** — `gradle :app:assembleDebug :app:testDebugUnitTest :app:lintDebug --no-daemon` succeeded; APK (`app-debug.apk`, 9.0M) installed and launched; `_nexlink._tcp.` verified via `dns-sd` and deduplicated in `NexLinkApp`.
- **Config validation**: JSON schemas, `.github/workflows/ci.yml` YAML, and `infrastructure/scripts/audit-env.sh` syntax all **PASSED**.

### Fixes Applied During Hardware Validation

1. **Bonjour ↔ Wireless ADB deduplication** (`BonjourBrowser.swift`, `DeviceRegistry.swift`):
   - Preferred IPv4 in `NWConnection` endpoint resolution (with dual-stack fallback on failure) and guarded stale connection cancellation callbacks.
   - Added host normalization (`normalizeHost`, unwrapping `::ffff:` IPv4-mapped IPv6, stripping `[...]`, zone IDs `%en0`, and trailing dots), unambiguous metadata fallback for unresolved/link-local IPv6 hosts, and market-name preservation (`REDMI Note 17 Pro 5G` over `Xiaomi 2607DRA18G`).
   - Verified on physical hardware (`CONNECTED: 2`, `0 available`, Wi-Fi card displays both `Discovery` and `ADB` badges).
2. **Android edge-to-edge status bar inset** (`MainActivity.kt`):
   - Added `safeDrawingPadding()` inside `CompanionScreen` so the `NexLink` header no longer overlaps the system status bar on Android 15/16.

## Known Limitations

1. **Wireless pairing code flow not yet manually exercised**: `nexlink wifi pair <ip> <pairing-port>` with a 6-digit code was skipped during hardware testing because the Mac was already USB-authorized.
2. **Separate USB & Wi-Fi cards for the same physical device**: `DeviceRegistry` keys ADB entries by `adb:<serial>`, so connecting the same phone over USB and wireless ADB simultaneously displays 2 `Connected Devices` cards (expected in Milestone 1).
3. **CLI XCTest requires full Xcode**: `/Library/Developer/CommandLineTools` does not ship `XCTest`; running `swift test` locally requires `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` (or switching `xcode-select`).
4. **Milestone 1 transport scope**: `DeviceTransport.send(_:)` and `receive()` intentionally return `TransportError.unsupportedOperation` until Milestone 2 introduces authenticated TLS framing.
5. **macOS `.app` bundle & signing**: SwiftPM builds the `NexLinkApp` executable binary cleanly; packaging as a signed/notarized `.app` bundle is deferred to later packaging work.
6. **Android local toolchain notes**: Homebrew `openjdk@17` no longer supports Intel `x86_64`; local builds use Temurin JDK 17 (`~/.local/tools/jdk17/Contents/Home`), Gradle 8.11.1 (`~/.local/tools/gradle/gradle-8.11.1`), and Android SDK (`~/Library/Android/sdk`). On HyperOS, **Developer options → Install via USB** must be enabled for `adb install`.

## Physical Hardware Validation Steps (Xiaomi Redmi Note 17 Pro 5G / HyperOS 3)

### 1. USB Debugging Verification
1. On the phone, enable **Settings → About phone → tap OS version / Build number** to unlock Developer Options.
2. Enable **Settings → Additional settings → Developer options → USB debugging**.
3. Connect the phone to the Mac with a data-capable USB cable.
4. Run `cd apps/macos && swift run nexlink devices`.
   - Confirm the device initially appears as `unauthorized`.
5. Unlock the phone and accept the **Allow USB debugging?** prompt.
6. Re-run `swift run nexlink devices --json` and launch `swift run NexLinkApp`.
   - Verify manufacturer (`Xiaomi`), model, Android version, `usb` transport, and `connected` state.
7. Unplug the cable → confirm state transitions to `disconnected`; plug back in → confirm recovery to `connected`.

### 2. Wireless Debugging Verification
1. Connect both Mac and phone to the same private Wi-Fi network.
2. On the phone, enable **Developer options → Wireless debugging**.
3. Tap **Pair device with pairing code** and note the IP, **pairing port**, and 6-digit code.
4. Run `swift run nexlink wifi pair <ip> <pairing-port>` and enter the 6-digit code when prompted.
5. Return to the main **Wireless debugging** screen and note the **connection port** (different from the pairing port).
6. Run `swift run nexlink wifi connect <ip> <connection-port>`.
7. Confirm the device appears under `swift run nexlink devices` with `wifi` transport and `connected` state.
8. Test disconnecting with `swift run nexlink wifi disconnect <ip>:<connection-port>`.

### 3. Android Companion Bonjour Discovery Verification
1. Build and install `apps/android` (after installing JDK 17 + Android SDK or downloading the artifact from GitHub Actions CI).
2. Open **NexLink** on the phone and tap **Start Advertising**.
3. Confirm status shows `Advertising (NexLink-...:<port>)` and a valid local Wi-Fi IPv4 address.
4. Launch `swift run NexLinkApp` on the Mac and verify the device appears under `Discovery` (`_nexlink._tcp`) without duplicating the wireless ADB entry when on the same IP.
