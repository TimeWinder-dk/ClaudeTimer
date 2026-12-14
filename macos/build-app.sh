#!/bin/bash
# Bygger ClaudeTimer.app til macOS. Med --install lægges den i ~/Applications og startes.
#   ./macos/build-app.sh            -> macos/build/ClaudeTimer.app
#   ./macos/build-app.sh --install  -> ~/Applications/ClaudeTimer.app (afslutter en kørende udgave først)
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
VERSION="$(sed -n 's:.*<Version>\(.*\)</Version>.*:\1:p' "$ROOT/src/ClaudeTimer/ClaudeTimer.csproj" | head -1)"
BUILD="$HERE/build"
APP="$BUILD/ClaudeTimer.app"

cd "$HERE"
swift build -c release --product ClaudeTimer
BIN="$(swift build -c release --show-bin-path)/ClaudeTimer"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ClaudeTimer"

# Ikon fra Windows-appens logo.
ICONSET="$BUILD/ClaudeTimer.iconset"
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
for size in 16 32 128 256; do
  sips -z $size $size "$ROOT/src/ClaudeTimer/Logo/Logo.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double "$ROOT/src/ClaudeTimer/Logo/Logo.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/ClaudeTimer.icns"
rm -rf "$ICONSET"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>ClaudeTimer</string>
  <key>CFBundleDisplayName</key><string>ClaudeTimer</string>
  <key>CFBundleIdentifier</key><string>dk.timewinder.claudetimer</string>
  <key>CFBundleExecutable</key><string>ClaudeTimer</string>
  <key>CFBundleIconFile</key><string>ClaudeTimer</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>CFBundleDevelopmentRegion</key><string>da</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Ad hoc-signatur, så macOS accepterer appen lokalt (ikke notariseret).
codesign --force --deep --sign - "$APP"
echo "Bygget: $APP (version $VERSION)"

if [[ "${1:-}" == "--install" ]]; then
  TARGET="$HOME/Applications/ClaudeTimer.app"
  mkdir -p "$HOME/Applications"
  osascript -e 'tell application id "dk.timewinder.claudetimer" to quit' >/dev/null 2>&1 || true
  pkill -x ClaudeTimer >/dev/null 2>&1 || true
  rm -rf "$TARGET"
  cp -R "$APP" "$TARGET"
  open "$TARGET"
  echo "Installeret og startet: $TARGET"
fi
