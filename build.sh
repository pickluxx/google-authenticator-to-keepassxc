#!/bin/bash
# Baut "TOTP-Import.app" für Apple Silicon und Intel. Benötigt nur die Xcode Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
APP="TOTP-Import.app"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/$APP/Contents/MacOS"
cat > "$WORK/$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.totp-import</string>
<key>CFBundleName</key><string>TOTP-Import</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleExecutable</key><string>TOTP-Import</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.5</string>
<key>CFBundleVersion</key><string>6</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSCameraUsageDescription</key><string>Reads the export QR codes from Google Authenticator. Images are not stored.</string>
</dict></plist>
P
# Hardened Runtime (--options runtime) verhindert, dass andere Programme Code in die App einschleusen.
# Sandbox ohne Netzwerkrecht: macOS selbst verhindert, dass die App Daten versendet.
cat > "$WORK/entitlements.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.security.app-sandbox</key><true/>
<key>com.apple.security.device.camera</key><true/>
<key>com.apple.security.files.user-selected.read-write</key><true/>
</dict></plist>
P
for ARCH in arm64 x86_64; do
  swiftc -O -swift-version 5 -parse-as-library -target "$ARCH-apple-macosx14.0" \
    -o "$WORK/bin-$ARCH" Sources/*.swift
done
lipo -create "$WORK/bin-arm64" "$WORK/bin-x86_64" -output "$WORK/$APP/Contents/MacOS/TOTP-Import"
cp -R Resources "$WORK/$APP/Contents/Resources"
codesign --force --options runtime --sign - --entitlements "$WORK/entitlements.plist" "$WORK/$APP"
rm -rf "$APP"
ditto "$WORK/$APP" "$APP"
echo "Fertig: $PWD/$APP"
