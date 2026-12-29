# Development Guide

## Required Tools

### macOS App & CLI
- macOS 14+ (Intel `x86_64` or Apple Silicon; validated on macOS Sequoia 15.8.3 `x86_64`).
- Xcode Command Line Tools (Swift 6.0+). On this environment: Swift 6.2.4 at `/Library/Developer/CommandLineTools` (Xcode 26.0 is also present at `/Applications/Xcode.app`).
- Android platform-tools (`adb`), e.g. via Homebrew: `brew install --cask android-platform-tools`.

### Android Companion App
- JDK 17+ (`JAVA_HOME` configured).
- Gradle 8.9+.
- Android SDK Platform 35 + Build Tools 35.

> **Note**: Native SwiftUI macOS builds cannot be performed on Linux runners. CI uses `macos-15-intel` for Swift and `ubuntu-latest` for Android.

## Local Build & Test Commands

### Environment Audit
```bash
bash infrastructure/scripts/audit-env.sh
```

### macOS
```bash
cd apps/macos
swift build
swift test
# Note: if `xcode-select -p` points to Command Line Tools (no XCTest), run:
# DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
swift run nexlink doctor
swift run nexlink diagnostics --json
swift run NexLinkApp
```

### CLI Reference

```bash
nexlink doctor [--json] [--adb <path>] [--scrcpy <path>]
nexlink adb version [--json] [--adb <path>]
nexlink devices [--watch] [--json] [--adb <path>]
nexlink wifi pair <ip> <pairing-port> [--code <6-digits>] [--adb <path>]
nexlink wifi connect <ip> <connection-port> [--adb <path>]
nexlink wifi disconnect <serial> [--adb <path>]
nexlink session connect <ip> <tls-port> [--pair]
nexlink file send <ip> <tls-port> <file-path>
nexlink mirror <serial> [--max-size <0|1080|1280|1600>] [--max-fps <30|60>] [--bit-rate <4M|8M|12M|16M>] [--stay-awake] [--turn-screen-off] [--read-only] [--always-on-top] [--adb <path>] [--scrcpy <path>]
nexlink diagnostics [--json] [--adb <path>] [--scrcpy <path>]
```

### Packaging `NexLink.app` (macOS)
```bash
bash infrastructure/packaging/build-macos-app.sh
open dist/NexLink.app
```

Exit codes: `0` success, `1` runtime/connectivity failure, `2` invalid CLI usage/validation error.

### Android
```bash
cd apps/android
JAVA_HOME=~/.local/tools/jdk17/Contents/Home \
  ANDROID_HOME=~/Library/Android/sdk \
  ~/.local/tools/gradle/gradle-8.11.1/bin/gradle \
  :app:assembleDebug :app:testDebugUnitTest :app:lintDebug --no-daemon
```

## Troubleshooting

- **ADB not found**: Install Android platform-tools or set a custom path in the NexLink Settings view or via `nexlink --adb /path/to/adb`.
- **Device shows `unauthorized`**: Unlock the Android phone and accept the "Allow USB debugging?" / "Allow wireless debugging on this network?" prompt.
- **Wireless `adb connect` fails**: Confirm you used the **connection port** shown under Wireless debugging (not the ephemeral **pairing port** from the pairing dialog), and that both devices share the same Wi-Fi subnet without client isolation.
- **Bonjour discovery shows nothing on Android**: Ensure Wi-Fi is connected (mDNS does not run over cellular), verify the companion app is showing `Advertising`, and ensure your router allows multicast/mDNS traffic between clients.
- **Android build missing locally**: If `java`, `gradle`, or `ANDROID_HOME` are missing locally, either authorize installing them or push to GitHub so `.github/workflows/ci.yml` executes the Android build/test/lint job.
