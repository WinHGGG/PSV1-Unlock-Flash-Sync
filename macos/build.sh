#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$SCRIPT_DIR/build/Release"
APP_DIR="$BUILD_DIR/V1BootDisk.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

RUN_TEST=0
ARCH_MODE="universal"
SNAPSHOT_PATH=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --test)
      RUN_TEST=1
      shift
      ;;
    --arch)
      ARCH_MODE="${2:-}"
      shift 2
      ;;
    --snapshot)
      SNAPSHOT_PATH="${2:-}"
      shift 2
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
done

SRC_FILES=(
  "$SCRIPT_DIR/src/Fingerprints.swift"
  "$SCRIPT_DIR/src/Model.swift"
  "$SCRIPT_DIR/src/MacPtp.swift"
  "$SCRIPT_DIR/src/CameraSession.swift"
  "$SCRIPT_DIR/src/Controller.swift"
  "$SCRIPT_DIR/src/App.swift"
  "$SCRIPT_DIR/src/Main.swift"
)

CORE_FILES=(
  "$SCRIPT_DIR/src/Fingerprints.swift"
  "$SCRIPT_DIR/src/Model.swift"
  "$SCRIPT_DIR/src/MacPtp.swift"
  "$SCRIPT_DIR/src/CameraSession.swift"
  "$SCRIPT_DIR/src/Controller.swift"
  "$SCRIPT_DIR/src/App.swift"
)

FRAMEWORKS=(
  -framework AppKit
  -framework ImageCaptureCore
  -framework CryptoKit
  -framework Foundation
)

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

compile_slice() {
  local target="$1"
  local out="$2"
  shift 2
  swiftc -O -swift-version 5 -target "$target" "${FRAMEWORKS[@]}" "$@" -o "$out"
}

case "$ARCH_MODE" in
  universal)
    ARM_BIN="$BUILD_DIR/V1BootDisk-arm64"
    X86_BIN="$BUILD_DIR/V1BootDisk-x86_64"
    compile_slice "arm64-apple-macosx12.0" "$ARM_BIN" "${SRC_FILES[@]}"
    compile_slice "x86_64-apple-macosx12.0" "$X86_BIN" "${SRC_FILES[@]}"
    lipo -create "$ARM_BIN" "$X86_BIN" -output "$MACOS_DIR/V1BootDisk"
    rm -f "$ARM_BIN" "$X86_BIN"
    ;;
  arm64)
    compile_slice "arm64-apple-macosx12.0" "$MACOS_DIR/V1BootDisk" "${SRC_FILES[@]}"
    ;;
  x86_64)
    compile_slice "x86_64-apple-macosx12.0" "$MACOS_DIR/V1BootDisk" "${SRC_FILES[@]}"
    ;;
  *)
    echo "Invalid --arch: $ARCH_MODE (expected universal, arm64, or x86_64)" >&2
    exit 2
    ;;
esac

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>V1BootDisk</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>io.github.winhggg.v1bootdisk</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>PowerShot V1 BootDisk</string>
  <key>CFBundleDisplayName</key>
  <string>PowerShot V1 BootDisk</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0-rc.1</string>
  <key>CFBundleVersion</key>
  <string>1.0.0</string>
  <key>LSMinimumSystemVersion</key>
  <string>12.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

# Generate AppIcon.icns from src/app.ico if available.
ICO_SRC="$REPO_ROOT/src/app.ico"
if [[ -f "$ICO_SRC" ]]; then
  ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
  BASE_PNG="$BUILD_DIR/icon_base.png"
  rm -rf "$ICONSET_DIR" "$BASE_PNG"
  if sips -s format png "$ICO_SRC" --out "$BASE_PNG" >/dev/null 2>&1; then
    mkdir -p "$ICONSET_DIR"
    for sz in 16 32 128 256 512; do
      sips -z "$sz" "$sz" "$BASE_PNG" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null 2>&1 || true
      sz2=$((sz * 2))
      sips -z "$sz2" "$sz2" "$BASE_PNG" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null 2>&1 || true
    done
    iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns" >/dev/null 2>&1 || true
  fi
  rm -rf "$ICONSET_DIR" "$BASE_PNG"
fi

codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

if [[ "$RUN_TEST" -eq 1 ]]; then
  HOST_ARCH="$(uname -m)"
  TEST_BIN="$BUILD_DIR/Offline"
  compile_slice "${HOST_ARCH}-apple-macosx12.0" "$TEST_BIN" "${CORE_FILES[@]}" "$SCRIPT_DIR/tests/Offline.swift"
  if [[ -n "$SNAPSHOT_PATH" ]]; then
    "$TEST_BIN" --snapshot "$SNAPSHOT_PATH"
  else
    "$TEST_BIN"
  fi
fi

shasum -a 256 "$MACOS_DIR/V1BootDisk"
