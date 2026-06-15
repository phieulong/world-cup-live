#!/bin/bash
# Build WorldCupLive and assemble a runnable macOS .app bundle.
set -e
cd "$(dirname "$0")"

APP="WorldCup Live"
BUNDLE_ID="com.bnk.worldcuplive"
DIST="dist"
APPDIR="$DIST/$APP.app"

echo "▶︎ Building (release)…"
swift build -c release

BIN=$(swift build -c release --show-bin-path)/WorldCupLive

echo "▶︎ Assembling $APPDIR …"
rm -rf "$APPDIR"
mkdir -p "$APPDIR/Contents/MacOS" "$APPDIR/Contents/Resources"
cp "$BIN" "$APPDIR/Contents/MacOS/WorldCupLive"

# App icon: render the 1024 master if missing, then build the multi-resolution
# .icns (what Finder/Dock/Spotlight read) from it via iconutil.
echo "▶︎ Building app icon …"
[ -f icon_1024.png ] || swift make_icon.swift icon_1024.png
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for spec in "16:16x16" "32:16x16@2x" "32:32x32" "64:32x32@2x" \
            "128:128x128" "256:128x128@2x" "256:256x256" "512:256x256@2x" \
            "512:512x512" "1024:512x512@2x"; do
    px="${spec%%:*}"; name="${spec##*:}"
    sips -z "$px" "$px" icon_1024.png --out "$ICONSET/icon_${name}.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APPDIR/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

cat > "$APPDIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$APP</string>
    <key>CFBundleDisplayName</key><string>$APP</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleVersion</key><string>1.0</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleExecutable</key><string>WorldCupLive</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIconName</key><string>AppIcon</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.sports</string>
</dict>
</plist>
PLIST

# Ad-hoc sign so notifications + network work without Gatekeeper friction.
codesign --force --deep --sign - "$APPDIR" 2>/dev/null || echo "  (codesign skipped)"

echo "✅ Done: $APPDIR"
echo "   Run:  open \"$APPDIR\""
