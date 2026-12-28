# Contributing to NexLink

Thank you for contributing to NexLink!

## Scope & Principles

- Work incrementally against the active milestone (currently **Milestone 1: Device Connectivity & Discovery**).
- Keep the visual identity strictly **minimal monochrome** (black, white, neutral grays) with native platform controls.
- Maintain **Intel (`x86_64`) macOS** compatibility on all dependencies and code paths.
- Never require Android root access, disable macOS security protections, or store pairing codes/secrets in plaintext.
- Always execute subprocesses with argument arrays (never shell interpolation).

## Local Checks

### macOS (Swift Package Manager)

```bash
cd apps/macos
swift build
swift test
swift run nexlink doctor
```

### Android (requires JDK 17+ and Android SDK)

```bash
cd apps/android
./gradlew :app:assembleDebug :app:testDebugUnitTest :app:lintDebug
```

## Pull Request Checklist

1. Code compiles cleanly under Swift 6 strict concurrency (no new warnings).
2. Unit tests cover parsing, validation, and state transitions without requiring physical hardware.
3. Any hardware-dependent behavior is explicitly marked as validated or awaiting hardware validation.
4. No secrets, pairing codes, or hardcoded mock devices exist in production code paths.
5. Documentation (`docs/`) is updated if protocol, architecture, or CLI flags change.

## License

By contributing, you agree that your contributions will be licensed under the [MIT License](LICENSE).
