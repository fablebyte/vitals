#!/bin/bash
# Build Vitals.app with the Command Line Tools toolchain (no Xcode project needed).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/Vitals.app"
EXEC="$APP/Contents/MacOS/Vitals"
CACHE="$ROOT/.modulecache"
SOURCES=( "$ROOT"/Sources/Vitals/*.swift )

# The default CLT SDK (26.5) refuses to build with the installed 6.3.3 compiler;
# the 15.4 SDK on the same machine is compatible and targets macOS 13+.
SDK="${SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk}"
if [ ! -d "$SDK" ]; then
  SDK="$(xcrun --show-sdk-path)"
fi

echo "→ SDK      $SDK"
echo "→ sources  ${#SOURCES[@]} files"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$CACHE"

build_arch() {
  local target="$1"
  local output="$2"
  swiftc \
    -O -whole-module-optimization \
    -swift-version 5 \
    -sdk "$SDK" \
    -module-cache-path "$CACHE" \
    -target "$target" \
    "${SOURCES[@]}" \
    -o "$output"
}

if [ "${UNIVERSAL:-0}" = "1" ]; then
  echo "→ arch     arm64 + x86_64 (universal)"
  build_arch "arm64-apple-macos13.0" "$BUILD/Vitals-arm64"
  build_arch "x86_64-apple-macos13.0" "$BUILD/Vitals-x86_64"
  lipo -create "$BUILD/Vitals-arm64" "$BUILD/Vitals-x86_64" -output "$EXEC"
  rm -f "$BUILD/Vitals-arm64" "$BUILD/Vitals-x86_64"
else
  echo "→ arch     $(uname -m)"
  build_arch "$(uname -m)-apple-macos13.0" "$EXEC"
fi

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "→ built    $APP"
