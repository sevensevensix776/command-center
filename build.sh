#!/usr/bin/env bash
# Build "Command Center.app" with swiftc (no Xcode project). macOS 14+. LSUIElement keeps it out of the Dock.
# Output: $CC_APP, default bin/Command Center.app. The executable is Contents/MacOS/command-center.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
APP="${CC_APP:-bin/Command Center.app}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -parse-as-library -target "$(uname -m)-apple-macos14.0" Sources/*.swift -o "$APP/Contents/MacOS/command-center"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>io.github.commandcenter</string>
  <key>CFBundleName</key><string>Command Center</string>
  <key>CFBundleDisplayName</key><string>Command Center</string>
  <key>CFBundleExecutable</key><string>command-center</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PL
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "built $APP"
