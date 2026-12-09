#!/bin/bash
# 릴리스 빌드 후 dist/FanPilot.app 번들을 만든다.
#   FanPilot.app/Contents/MacOS/FanPilotBar   메뉴바 앱
#   FanPilot.app/Contents/Resources/fanpilot  CLI + 데몬
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-$(git describe --tags --always 2>/dev/null | sed 's/^v//' || echo 0.1.0)}"
ARCH_FLAGS=(--arch arm64 --arch x86_64)
if [[ "${UNIVERSAL:-1}" != "1" ]]; then ARCH_FLAGS=(); fi

echo "==> swift build -c release ${ARCH_FLAGS[*]:-}"
swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN="$(swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"

APP=dist/FanPilot.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/FanPilotBar" "$APP/Contents/MacOS/FanPilotBar"
cp "$BIN/fanpilot" "$APP/Contents/Resources/fanpilot"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>FanPilot</string>
  <key>CFBundleDisplayName</key><string>FanPilot</string>
  <key>CFBundleIdentifier</key><string>com.xionwcfm.fanpilot.bar</string>
  <key>CFBundleExecutable</key><string>FanPilotBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

# 애드혹 서명 (Apple Silicon에서 실행에 필요)
codesign --force --sign - "$APP/Contents/Resources/fanpilot"
codesign --force --sign - "$APP"
echo "==> $APP ($(du -sh "$APP" | cut -f1))"
