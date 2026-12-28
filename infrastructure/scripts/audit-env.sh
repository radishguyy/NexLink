#!/usr/bin/env bash
set -euo pipefail

echo "=== NexLink Environment Audit ==="
echo "Date:     $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
echo "macOS:    $(sw_vers -productVersion 2>/dev/null || echo 'N/A')"
echo "Arch:     $(uname -m)"
echo "Git:      $(git --version 2>/dev/null || echo 'MISSING')"
echo "Swift:    $(swift --version 2>/dev/null | head -n 1 || echo 'MISSING')"
echo "DevDir:   $(xcode-select -p 2>/dev/null || echo 'MISSING')"
echo "ADB:      $(which adb 2>/dev/null || echo 'MISSING')"
if command -v adb >/dev/null 2>&1; then
  adb version | sed 's/^/          /'
fi
echo "scrcpy:   $(which scrcpy 2>/dev/null || echo 'MISSING')"
echo "Java:     $(/usr/bin/java -version 2>&1 | head -n 1 || echo 'MISSING')"
echo "Gradle:   $(which gradle 2>/dev/null || echo 'MISSING')"
echo "ANDROID_HOME:     ${ANDROID_HOME:-UNSET}"
echo "ANDROID_SDK_ROOT: ${ANDROID_SDK_ROOT:-UNSET}"
