#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="GoogleCreditsBar"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
MACOS_DIR="$APP_BUNDLE/Contents/MacOS"
RESOURCES_DIR="$APP_BUNDLE/Contents/Resources"

echo "==> 1. Running native Swift unit tests..."
mkdir -p "$BUILD_DIR"
swiftc -O -swift-version 5 \
  -parse-as-library \
  "$ROOT_DIR/Sources/Models.swift" \
  "$ROOT_DIR/Sources/Parsers.swift" \
  "$ROOT_DIR/Tests/ParsersTests.swift" \
  -o "$BUILD_DIR/ParsersTests"
"$BUILD_DIR/ParsersTests"

echo "==> 2. Compiling native macOS menu bar app ($APP_NAME)..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

swiftc -O -swift-version 5 \
  -parse-as-library \
  -framework AppKit \
  -framework SwiftUI \
  -framework WebKit \
  -framework Combine \
  "$ROOT_DIR/Sources/Models.swift" \
  "$ROOT_DIR/Sources/Parsers.swift" \
  "$ROOT_DIR/Sources/LocalCLIProbe.swift" \
  "$ROOT_DIR/Sources/WebSyncEngine.swift" \
  "$ROOT_DIR/Sources/MenuBarViews.swift" \
  "$ROOT_DIR/Sources/AppMain.swift" \
  -o "$MACOS_DIR/$APP_NAME"

cat > "$APP_BUNDLE/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>GoogleCreditsBar</string>
  <key>CFBundleIdentifier</key>
  <string>com.googlecreditsbar.app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>GoogleCreditsBar</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

SIZE=$(du -sh "$APP_BUNDLE" | awk '{print $1}')
echo "==> Done! Built $APP_BUNDLE ($SIZE)"
