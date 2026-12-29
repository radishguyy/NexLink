# Milestone 3 — Always-On Companion & Bidirectional Encrypted File Transfer

**Status**: **IMPLEMENTED, UNIT-TESTED & CI-READY (Awaiting physical hardware end-to-end file transfer verification)**

## Implemented Functionality

### Milestone 3A — Android Foreground Service & Seamless Auto-Reconnect
- **Android Foreground Service** (`NexLinkCompanionService`, `foregroundServiceType="dataSync"`):
  - Owns `TlsSessionServer`, `DiscoveryAdvertiser`, and `FileTransferEngine` independently of `MainActivity`, keeping `_nexlink._tcp.` discovery, TLS 1.3 sessions, and active transfers alive across orientation changes, app switching, and screen lock.
  - Process-scoped `NexLinkServiceState` (`StateFlow`) bridges service state to Jetpack Compose UI cleanly.
  - Silent low-priority monochrome notification with **Stop** action and polite runtime `POST_NOTIFICATIONS` request on Android 13+.
- **macOS Auto-Reconnect** (`ConnectionManager`):
  - `autoReconnectPinnedPeers` (enabled by default, configurable in **Settings**) automatically establishes authenticated TLS 1.3 sessions when a pinned companion appears via `_nexlink._tcp.` (with 15s retry backoff, respecting manual **End Session**).

### Milestone 3B — Bidirectional Encrypted File Transfer over TLS 1.3
- **Protocol Extension** ([packages/protocol/session-protocol.json](../packages/protocol/session-protocol.json)):
  - Advertises capability `"files"` alongside `"ping"`.
  - Adds `file.offer`, `file.accept`, `file.reject`, `file.chunk` (`64 KiB` base64 inside v1 JSON framing), `file.complete`, `file.ack`, and `file.cancel`.
- **Single-Reader Multiplexed Session Router**:
  - macOS `TLSSessionTransport` routes `session.ping`/`session.pong`, `peer_unpaired`/`service_stopped`, and `file.*` frames from one reader task with zero contention.
  - Android `TlsSessionServer` synchronizes outbound writes (`outputLock`) so keepalive pongs and file chunks never interleave on the TLS socket.
- **Security & Integrity**:
  - `FileNameSanitizer` parity on Swift & Kotlin blocks path traversal (`../`, `\`), control/NUL chars, and hidden-dot spoofing.
  - Streaming `64 KiB` disk reads/writes (no full-file memory buffering) with incremental SHA-256 verification and atomic `.part` destination promotion (automatic `.part` cleanup on cancel/error/mismatch).
  - Zero Android storage permissions required: outgoing files use `ActivityResultContracts.OpenDocument`, incoming files save to `Downloads/NexLink` via `MediaStore.Downloads` (API 29+).
  - Incoming files from already TLS-paired devices auto-save to `~/Downloads/NexLink` (Mac) and `Downloads/NexLink` (Android) with live progress and **Cancel**.
- **UI & CLI**:
  - macOS **Files** sidebar tab (`FilesView`) with target peer selector, drag-and-drop dropzone, multi-file picker, live speed/progress bar, **Cancel**, and **Reveal in Finder**.
  - Android **Encrypted File Transfer** card (`MainActivity`) with **Send File to Mac**, live progress bars, **Cancel**, and saved path display.
  - CLI `nexlink file send <ip> <tls-port> <file-path>`.

### Milestone 3C — UX & Packaging Polish
- macOS 6-digit SAS pairing prompt now presents as a prominent centered monochrome **modal sheet** in `NexLinkApp` regardless of the active sidebar tab.
- Added [infrastructure/packaging/build-macos-app.sh](../infrastructure/packaging/build-macos-app.sh) to build and ad-hoc sign `dist/NexLink.app` with `NSLocalNetworkUsageDescription` and `NSBonjourServices`.

## Hardware Validation Steps (Xiaomi REDMI Note 17 Pro 5G / HyperOS)

1. **Install updated APK** (screen unlocked):
   ```bash
   adb -s 192.168.1.12:41313 install -r apps/android/app/build/outputs/apk/debug/app-debug.apk
   adb -s 192.168.1.12:41313 shell am start -n com.nexlink.app/.MainActivity
   ```
2. **Background persistence & Auto-Reconnect**:
   - Tap **Start Service** (allow notification permission if prompted).
   - Switch to the home screen or another app; verify the **NexLink Active** notification stays visible and macOS **auto-reconnects** the TLS session.
   - *(HyperOS tip: if HyperOS still suspends long idle background sockets, set **App info → Battery saver → No restrictions** for NexLink.)*
3. **Mac → Android transfer**:
   - Open the **Files** tab in `NexLinkApp` (or `open dist/NexLink.app`) and drag a photo or PDF onto the dropzone.
   - Verify live progress, **Verified** SHA-256 status, and open the received file in Android `Downloads/NexLink`.
4. **Android → Mac transfer**:
   - Tap **Send File to Mac** on Android and pick any photo/file.
   - Verify it saves to `~/Downloads/NexLink/`, shows **Verified**, and **Reveal** highlights it in Finder.
5. **Mid-transfer cancel**:
   - Send a larger file (~30–50 MB) and tap **Cancel** mid-way; verify clean cancellation and no leftover `.nexlink.part` file.
