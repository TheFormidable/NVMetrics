#!/bin/bash
# nvg/Build.command: NVMetrics for the xnu-nvg driver, read only: builds "NVMetrics NVG.app" in ~/Applications and
# opens it (--sin-abrir: builds and reads once, opens nothing). No sudo, no service, writes nothing to the GPU. Needs xcrun (clang, swiftc) and xnu-nvg's NVML (xnvg cuda).
set -euo pipefail
H=$(cd "$(dirname "$0")" && pwd); R=$(cd "$H/.." && pwd); B=$(mktemp -d); trap 'rm -rf "$B"' EXIT
"$H/test.sh"
APP="$HOME/Applications/NVMetrics NVG.app"
C="$B/app/Contents"; mkdir -p "$C/MacOS" "$C/Resources" "$B/src"
cp "$R/sources/NVMetrics/app/Sources/"*.swift "$B/src/"; cp "$R/app/"*.swift "$B/src/"   # as build_package.sh overlays them
xcrun clang -arch x86_64 -mmacosx-version-min=14.0 -std=c11 -O2 -Wall -Wextra -Werror "$H/nvmetrics_nvml.c" -o "$C/Resources/nvmetrics-agent"
xcrun swiftc -module-cache-path "$B/modules" -O -swift-version 5 -target x86_64-apple-macos14.0 -parse-as-library \
  -o "$C/MacOS/NVMetrics" "$B/src/"*.swift
cat > "$C/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>NVMetrics NVG</string>
  <key>CFBundleIdentifier</key><string>org.nvmetrics.nvg</string>
  <key>CFBundleExecutable</key><string>NVMetrics</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.17.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$C/Resources/nvmetrics-agent"; codesign --force --sign - "$B/app"
mkdir -p "$HOME/Applications"; rm -rf "$APP"; mv "$B/app" "$APP"
echo "--- una lectura:"; "$APP/Contents/Resources/nvmetrics-agent" watch 500 </dev/null | head -1 || true
[ "${1:-}" = --sin-abrir ] || open "$APP"
