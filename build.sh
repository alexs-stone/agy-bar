#!/usr/bin/env bash
set -euo pipefail

# Single-architecture build: defaults to uname -m, never a universal binary.
# Override with BUILD_ARCH=arm64 or BUILD_ARCH=x86_64. Tests execute that
# architecture too, so cross-architecture builds need a compatible runtime.
# Keep the compiler, binary checks, and Info.plist on the same fixed minimum.
export MACOSX_DEPLOYMENT_TARGET=14.0
BUILD_ARCH="${BUILD_ARCH-$(uname -m)}"
case "$BUILD_ARCH" in
  arm64|x86_64) ;;
  *) echo "error: unsupported BUILD_ARCH '$BUILD_ARCH'; use arm64 or x86_64" >&2; exit 1 ;;
esac

verify_binary() {
  local binary="$1" actual_arch build_info minos platform
  [ -f "$binary" ] || { echo "error: missing binary: $binary" >&2; return 1; }
  actual_arch="$(xcrun lipo -archs "$binary")"
  if [ "$actual_arch" != "$BUILD_ARCH" ]; then
    echo "error: $binary architecture '$actual_arch'; expected only $BUILD_ARCH" >&2
    return 1
  fi
  build_info="$(xcrun vtool -show-build "$binary")"
  minos="$(awk '$1 == "minos" { print $2 }' <<< "$build_info")"
  platform="$(awk '$1 == "platform" { print $2 }' <<< "$build_info")"
  if [ "$platform" != "MACOS" ] || { [ "$minos" != "$MACOSX_DEPLOYMENT_TARGET" ] && [ "$minos" != "$MACOSX_DEPLOYMENT_TARGET.0" ]; }; then
    echo "error: $binary platform '$platform', minos '$minos'; expected MACOS $MACOSX_DEPLOYMENT_TARGET" >&2
    return 1
  fi
  echo "==> Verified $binary: $actual_arch, macOS $minos"
}

# Used by CI to validate the executable extracted from the release archive.
if [ "$#" -ne 0 ]; then
  if [ "$#" -eq 2 ] && [ "$1" = "--verify-binary" ]; then
    verify_binary "$2"
    exit 0
  fi
  echo "Usage: [BUILD_ARCH=arm64|x86_64] $0 [--verify-binary PATH]" >&2
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="AgyBar"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
MACOS_DIR="$APP_BUNDLE/Contents/MacOS"
RESOURCES_DIR="$APP_BUNDLE/Contents/Resources"

APP_SOURCES=("$ROOT_DIR"/Sources/*.swift)
RUNTIME_SOURCES=()
for source in "${APP_SOURCES[@]}"; do
  if [ "${source##*/}" != "AppMain.swift" ]; then
    RUNTIME_SOURCES+=("$source")
  fi
done
SWIFT_FLAGS=(-O -swift-version 5 -parse-as-library
  -target "$BUILD_ARCH-apple-macosx$MACOSX_DEPLOYMENT_TARGET"
  -framework AppKit -framework SwiftUI -framework Combine)

echo "==> Target: $BUILD_ARCH, macOS $MACOSX_DEPLOYMENT_TARGET (single architecture)"
echo "==> 1. Running Swift parser unit tests..."
mkdir -p "$BUILD_DIR"
swiftc "${SWIFT_FLAGS[@]}" \
  "${RUNTIME_SOURCES[@]}" \
  "$ROOT_DIR/Tests/ParsersTests.swift" \
  -o "$BUILD_DIR/ParsersTests"
verify_binary "$BUILD_DIR/ParsersTests"
"$BUILD_DIR/ParsersTests"

echo "==> 2. Running Swift state integration tests..."
swiftc "${SWIFT_FLAGS[@]}" \
  "${RUNTIME_SOURCES[@]}" \
  "$ROOT_DIR/Tests/StateTests.swift" \
  -o "$BUILD_DIR/StateTests"
verify_binary "$BUILD_DIR/StateTests"
"$BUILD_DIR/StateTests"

echo "==> 3. Compiling macOS menu bar app ($APP_NAME)..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

swiftc "${SWIFT_FLAGS[@]}" \
  "${APP_SOURCES[@]}" \
  -o "$MACOS_DIR/$APP_NAME"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>AgyBar</string>
  <key>CFBundleIdentifier</key>
  <string>com.agybar.app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleDisplayName</key>
  <string>Agy Bar</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleName</key>
  <string>Agy Bar</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.2.2</string>
  <key>CFBundleVersion</key>
  <string>10</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MACOSX_DEPLOYMENT_TARGET</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

ICON_SRC="$ROOT_DIR/Resources/AppIcon-1024.png"
if [ -f "$ICON_SRC" ]; then
  ICONSET="$BUILD_DIR/AppIcon.iconset"
  rm -rf "$ICONSET"
  mkdir -p "$ICONSET"
  sips -z 16 16     "$ICON_SRC" --out "$ICONSET/icon_16x16.png"      >/dev/null
  sips -z 32 32     "$ICON_SRC" --out "$ICONSET/icon_16x16@2x.png"   >/dev/null
  sips -z 32 32     "$ICON_SRC" --out "$ICONSET/icon_32x32.png"      >/dev/null
  sips -z 64 64     "$ICON_SRC" --out "$ICONSET/icon_32x32@2x.png"   >/dev/null
  sips -z 128 128   "$ICON_SRC" --out "$ICONSET/icon_128x128.png"    >/dev/null
  sips -z 256 256   "$ICON_SRC" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
  sips -z 256 256   "$ICON_SRC" --out "$ICONSET/icon_256x256.png"    >/dev/null
  sips -z 512 512   "$ICON_SRC" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
  sips -z 512 512   "$ICON_SRC" --out "$ICONSET/icon_512x512.png"    >/dev/null
  sips -z 1024 1024 "$ICON_SRC" --out "$ICONSET/icon_512x512@2x.png" >/dev/null
  iconutil -c icns "$ICONSET" -o "$RESOURCES_DIR/AppIcon.icns"
  rm -rf "$ICONSET"
fi

codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"
verify_binary "$MACOS_DIR/$APP_NAME"

SIZE=$(du -sh "$APP_BUNDLE" | awk '{print $1}')
echo "==> Done! Built $APP_BUNDLE ($SIZE, $BUILD_ARCH, macOS $MACOSX_DEPLOYMENT_TARGET)"
