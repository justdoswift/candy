#!/bin/bash
# Build Candy.app with a bundled kiwi agent binary.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
export PATH="$HOME/.zrowui/bin:$HOME/.blood/bin:$HOME/.local/bin:$PATH"

VERSION="$(sed -n 's/^[[:space:]]*version: "\(.*\)"/\1/p' app/package.blood | head -1)"
if [ -z "$VERSION" ]; then echo "cannot read version from app/package.blood" >&2; exit 1; fi

if [ ! -f kiwi/package.blood ]; then
  echo "==> fetching kiwi submodule"
  git submodule update --init --recursive
fi

APP="$ROOT/build/Candy.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bin"

KIWI_HEAD="$(git -C kiwi rev-parse --short HEAD 2>/dev/null || echo unknown)"
echo "==> building bundled kiwi ($KIWI_HEAD)"
( cd kiwi && blood build kiwi.main -o "$APP/Contents/Resources/bin/kiwi" )
printf '%s\n' "$KIWI_HEAD" > "$APP/Contents/Resources/bin/.kiwi-version"

echo "==> building Candy $VERSION"
blood build candy.main -o "$APP/Contents/MacOS/candy"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Candy</string>
    <key>CFBundleDisplayName</key><string>Candy</string>
    <key>CFBundleIdentifier</key><string>dev.candy.app</string>
    <key>CFBundleExecutable</key><string>candy</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

chmod +x "$APP/Contents/MacOS/candy" "$APP/Contents/Resources/bin/kiwi"
if [ "${CANDY_SKIP_SIGN:-0}" != "1" ]; then
  codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
fi
echo "Built $APP ($VERSION, kiwi $KIWI_HEAD)"