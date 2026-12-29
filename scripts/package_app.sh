#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
bin_dir="$(swift build -c release --show-bin-path)"
mkdir -p dist
stage="$(mktemp -d dist/.macpulse.XXXXXXXX)"
app="$stage/MacPulse.app"
destination=dist/MacPulse.app
cleanup_package_stage() {
    if [[ -d "$stage/previous.app" && ! -e "$destination" ]]; then
        mv "$stage/previous.app" "$destination" || return 1
    fi
    rm -rf "$stage"
}
trap cleanup_package_stage EXIT
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin_dir/MacPulse" "$app/Contents/MacOS/MacPulse"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>com.macpulse.app</string>
    <key>CFBundleExecutable</key>
    <string>MacPulse</string>
    <key>CFBundleName</key>
    <string>MacPulse</string>
    <key>CFBundleDisplayName</key>
    <string>MacPulse</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSDesktopFolderUsageDescription</key>
    <string>Storage scans your Desktop for large files and duplicates when you start a scan.</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>Storage scans Documents for large files and duplicates when you start a scan.</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>Storage scans Downloads for large files and duplicates when you start a scan.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>MacPulse uses System Events to show your login items and enable or disable items you select.</string>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist"

# Sign the staged copy so a failed build or signing step preserves the previous app.
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict --verbose=2 "$app"
entitlements="$(codesign --display --entitlements - --xml "$app")"
if [[ "$entitlements" == *com.apple.security.app-sandbox* ]]; then
    echo "Unexpected App Sandbox entitlement. Packaging stopped." >&2
    exit 1
fi

if [[ -e "$destination" || -L "$destination" ]]; then
    if [[ -L "$destination" || "$(plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist")" != com.macpulse.app ]]; then
        echo "Refusing to replace an unrecognized bundle at $destination." >&2
        exit 1
    fi
    mv "$destination" "$stage/previous.app"
fi
mv "$app" "$destination"
echo "Built $destination ($(lipo -archs "$destination/Contents/MacOS/MacPulse")). Ad-hoc signature verified. App Sandbox off."

cat <<'DISTRIBUTION'

Local test
  open dist/MacPulse.app

Optional direct distribution from the repository root
  1. Install a Developer ID Application certificate issued through the G2
     intermediate and its private key in Keychain. Select full Xcode.
     List identities and replace the placeholder with your exact identity.

  security find-identity -v -p codesigning
  IDENTITY='Developer ID Application: Your Name (TEAMID)'
  codesign --force --sign "$IDENTITY" --options runtime --timestamp \
    --entitlements scripts/DeveloperID.entitlements dist/MacPulse.app
  codesign --verify --deep --strict --verbose=2 dist/MacPulse.app

  2. Store notarization credentials once. Follow the interactive prompts.
     Submit a ZIP and wait for an Accepted result before proceeding.

  xcrun notarytool store-credentials MacPulse-notary
  ditto -c -k --keepParent dist/MacPulse.app dist/MacPulse-submit.zip
  xcrun notarytool submit dist/MacPulse-submit.zip --keychain-profile MacPulse-notary --wait

  3. Staple the ticket to the app, verify Gatekeeper acceptance and make
     a fresh distribution ZIP containing the stapled app.

  xcrun stapler staple dist/MacPulse.app
  xcrun stapler validate dist/MacPulse.app
  spctl --assess --type execute --verbose=4 dist/MacPulse.app
  ditto -c -k --keepParent dist/MacPulse.app dist/MacPulse-1.0.0.zip
DISTRIBUTION
