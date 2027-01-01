#!/bin/bash
# Build Candy.app (SwiftUI + CandyKit) and bundle a kiwi binary.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

VERSION="$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' Sources/Candy/ComposerView.swift | head -1)"
if [ -z "$VERSION" ]; then echo "cannot read version" >&2; exit 1; fi

APP="$ROOT/build/Candy.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bin"

echo "==> building Candy $VERSION (release)"
swift build -c release --product Candy
BIN_DIR="$(swift build -c release --show-bin-path)"
cp "$BIN_DIR/Candy" "$APP/Contents/MacOS/Candy"
if [ -d "$BIN_DIR/Candy_Candy.bundle" ]; then
  cp -R "$BIN_DIR/Candy_Candy.bundle" "$APP/Contents/Resources/"
else
  echo "warning: Candy_Candy.bundle missing from $BIN_DIR" >&2
fi

KIWI_SRC="${KIWI_BIN_SOURCE:-}"
if [ -z "$KIWI_SRC" ]; then
  for cand in "$ROOT/../kiwi/build/kiwi" "$HOME/Documents/coolweb/kiwi/build/kiwi" "$(command -v kiwi 2>/dev/null || true)"; do
    if [ -n "$cand" ] && [ -x "$cand" ]; then KIWI_SRC="$cand"; break; fi
  done
fi
if [ -z "$KIWI_SRC" ] || [ ! -x "$KIWI_SRC" ]; then
  echo "warning: no kiwi binary found (set KIWI_BIN_SOURCE); app will look on PATH" >&2
  KIWI_HEAD="unknown"
else
  cp "$KIWI_SRC" "$APP/Contents/Resources/bin/kiwi"
  chmod +x "$APP/Contents/Resources/bin/kiwi"
  KIWI_HEAD="$("$KIWI_SRC" --version 2>/dev/null | head -1 || true)"
  if [ -z "$KIWI_HEAD" ]; then KIWI_HEAD="kiwi"; fi
fi
printf '%s\n' "$KIWI_HEAD" > "$APP/Contents/Resources/bin/.kiwi-version"

# App icon from the bundled Sweet mark (iconset -> icns).
ICON_SRC="$ROOT/Sources/Candy/Resources/sweet.png"
if [ -f "$ICON_SRC" ] && command -v iconutil >/dev/null 2>&1; then
  ICONSET="$(mktemp -d)/Candy.iconset"
  mkdir -p "$ICONSET"
  for sz in 16 32 64 128 256 512 1024; do
    sips -z "$sz" "$sz" "$ICON_SRC" --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null 2>&1 || true
  done
  # iconutil wants the exact names
  cp "$ICONSET/icon_16x16.png" "$ICONSET/icon_16x16.png" 2>/dev/null || true
  cp "$ICONSET/icon_32x32.png" "$ICONSET/icon_16x16@2x.png" 2>/dev/null || true
  cp "$ICONSET/icon_32x32.png" "$ICONSET/icon_32x32.png" 2>/dev/null || true
  cp "$ICONSET/icon_64x64.png" "$ICONSET/icon_32x32@2x.png" 2>/dev/null || true
  cp "$ICONSET/icon_128x128.png" "$ICONSET/icon_128x128.png" 2>/dev/null || true
  cp "$ICONSET/icon_256x256.png" "$ICONSET/icon_128x128@2x.png" 2>/dev/null || true
  cp "$ICONSET/icon_256x256.png" "$ICONSET/icon_256x256.png" 2>/dev/null || true
  cp "$ICONSET/icon_512x512.png" "$ICONSET/icon_256x256@2x.png" 2>/dev/null || true
  cp "$ICONSET/icon_512x512.png" "$ICONSET/icon_512x512.png" 2>/dev/null || true
  cp "$ICONSET/icon_1024x1024.png" "$ICONSET/icon_512x512@2x.png" 2>/dev/null || true
  rm -f "$ICONSET"/icon_64x64.png "$ICONSET"/icon_1024x1024.png
  if iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns" 2>/dev/null; then
    echo "==> icon: AppIcon.icns"
  fi
  rm -rf "$(dirname "$ICONSET")"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Candy</string>
    <key>CFBundleDisplayName</key><string>Candy</string>
    <key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>zh-Hans</string>
    </array>
    <key>CFBundleIdentifier</key><string>dev.candy.app</string>
    <key>CFBundleExecutable</key><string>Candy</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSDocumentsFolderUsageDescription</key><string>Candy 需要在项目文件夹中读写代码、运行 kiwi 命令。</string>
    <key>NSDesktopFolderUsageDescription</key><string>Candy 需要在桌面文件夹中读写项目与截图。</string>
    <key>NSDownloadsFolderUsageDescription</key><string>Candy 需要在下载文件夹中读取你下载的文件。</string>
</dict>
</plist>
PLIST

chmod +x "$APP/Contents/MacOS/Candy"

SIGN_ID="${CANDY_SIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ] && [ "${CANDY_SKIP_SIGN:-0}" != "1" ]; then
  # Prefer a stable Developer ID identity when present so macOS TCC grants
  # (Documents/Desktop folder access) persist across rebuilds; ad-hoc signing
  # changes the cdhash every build and makes TCC re-prompt each time.
  if security find-identity -v -p codesigning 2>/dev/null | grep -q "Developer ID Application: Peng Ge (6SUWJ2JVNM)"; then
    SIGN_ID="Developer ID Application: Peng Ge (6SUWJ2JVNM)"
  fi
fi
if [ "${CANDY_SKIP_SIGN:-0}" != "1" ]; then
  if [ -n "$SIGN_ID" ]; then
    echo "==> signing with $SIGN_ID"
    codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP/Contents/Resources/bin/kiwi" || true
    codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
  else
    codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
  fi
fi

if [ "${CANDY_NOTARIZE:-0}" = "1" ] && [ -n "$SIGN_ID" ]; then
  echo "==> notarizing"
  ZIP="$ROOT/build/Candy-${VERSION}.zip"
  ditto -c -k --keepParent "$APP" "$ZIP"
  xcrun notarytool submit "$ZIP" --keychain-profile justwrite-notary --wait --output-format json
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
fi

if [ "${CANDY_ZIP:-0}" = "1" ]; then
  ZIP="$ROOT/build/Candy-${VERSION}.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  echo "Built $ZIP"
fi

if [ "${CANDY_DMG:-0}" = "1" ]; then
  DMG="$ROOT/build/Candy-${VERSION}.dmg"
  rm -f "$DMG"
  STAGE="$(mktemp -d)"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "Candy" -srcfolder "$STAGE" -format UDZO -ov "$DMG" >/dev/null
  rm -rf "$STAGE"
  if [ -n "$SIGN_ID" ]; then
    codesign --force --sign "$SIGN_ID" "$DMG"
    if [ "${CANDY_NOTARIZE:-0}" = "1" ]; then
      xcrun notarytool submit "$DMG" --keychain-profile justwrite-notary --wait --output-format json
      xcrun stapler staple "$DMG"
      xcrun stapler validate "$DMG"
    fi
  fi
  echo "Built $DMG"
fi

echo "Built $APP ($VERSION, kiwi $KIWI_HEAD)"
