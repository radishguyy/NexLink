# Milestone 4 — Android Camera Streaming & Virtual Webcam Workflow

**Status**: **IMPLEMENTED & UNIT-TESTED (Awaiting physical hardware streaming check)**

## Implemented Functionality

### Protocol & Binary Media Channel
- [packages/protocol/camera-protocol.json](../packages/protocol/camera-protocol.json):
  - Control messages over the authenticated TLS 1.3 session (`capabilities: ["ping", "files", "camera"]`): `camera.start`, `camera.ready`, `camera.update`, `camera.stop`, `camera.error`.
  - Dedicated TLS 1.3 binary media socket authenticated with the exact pinned Android certificate + 24-byte one-time `mediaToken`.
  - Binary frame format: `[4B big-endian length][1B flags (config/keyframe)][8B big-endian ptsUs][raw H.264 Annex-B payload]` (`2 MiB` max frame limit).

### Android CameraX + Hardware H.264 (`apps/android`)
- `CameraStreamCodec.kt`: pure binary frame codec matching macOS `CameraFrameCodec` byte-for-byte.
- `H264CameraStreamer.kt`: binds Jetpack **CameraX** `Preview` directly to `MediaCodec.createInputSurface()` (`video/avc`, hardware H.264, zero CPU pixel conversion), adapting encoder dimensions to CameraX's negotiated surface resolution, with live **Back ↔ Front** lens switching and **Torch** control.
- `NexLinkCompanionService.kt` (`LifecycleService`, `foregroundServiceType="dataSync|camera"`): promotes to `camera` foreground service type only while streaming and when runtime `CAMERA` permission is granted, and immediately stops camera hardware if the Mac disconnects or the user taps **Stop Camera**.
- `MainActivity.kt`: monochrome **Camera Streaming (H.264 → Mac)** card with explicit **Grant Camera Permission** button and **Stop Camera** privacy kill-switch.

### macOS VideoToolbox Decoder & Native Camera UI (`apps/macos`)
- `CameraModels.swift`: `CameraConfig`, `CameraFrameCodec`, and `H264AnnexBParser` (`0x00000001` / `0x000001` NAL unit splitting).
- `H264VideoDecoder.swift`: Apple **`VideoToolbox` (`VTDecompressionSession`)** hardware decoder (Intel QuickSync `x86_64` + Apple Silicon, zero FFmpeg dependencies) producing `IOSurface`-backed `CVPixelBuffer` + `CMSampleBuffer` frames.
- `CameraSessionManager.swift`: TLS 1.3 media client, frame broadcaster (`CameraFrameBroadcaster` ready to feed both UI layers and any future CoreMediaIO `CMIOExtension` sink), live FPS/resolution/Mbps telemetry, and optional `scrcpy 3.3.4 --video-source=camera` launcher.
- `CameraView.swift` & `NexLinkApp.swift`:
  - Native monochrome **Camera** tab with hardware-accelerated `AVSampleBufferDisplayLayer` preview, Lens/Resolution/FPS/Bitrate/Torch/Mirror controls.
  - **Clean Window** (`"NexLink Camera"`, 16:9 resizable pop-out window) ready for **OBS Virtual Camera** window capture on free Personal Apple IDs (where macOS Sequoia restricts `com.apple.system_extension.cmio` activation without disabling SIP).

## Hardware Validation Steps (Xiaomi REDMI Note 17 Pro 5G)

1. Open **NexLink** on Android, tap **Grant Camera Permission**, and ensure **Start Service** is active.
2. Launch `open dist/NexLink.app` (or `cd apps/macos && swift run NexLinkApp`).
3. Confirm the TLS session auto-connects, open the **Camera** tab, and click **Start Camera**.
4. Verify live `720p` / `1080p` @ `30fps` hardware-decoded video, switch **Back ↔ Front**, toggle **Torch** and **Mirror Horizontally**, and verify **Stop Camera** on either Mac or Android releases the camera immediately.
5. For Zoom / Google Meet / Discord / Chrome webcam use without a paid Apple Developer account: click **Clean Window** to open `"NexLink Camera"`, capture it in **OBS Studio** (`Window Capture`), and click **Start Virtual Camera**.
