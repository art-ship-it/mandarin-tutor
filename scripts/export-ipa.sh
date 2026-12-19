#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TEAM_ID="${DEVELOPMENT_TEAM:-}"

if [[ ! "$TEAM_ID" =~ ^[A-Z0-9]{10}$ ]]; then
    echo "Set DEVELOPMENT_TEAM to your 10-character Apple Developer Team ID." >&2
    exit 2
fi

BUILD_ID="$(date +%Y%m%d-%H%M%S)-$$"
OUTPUT_ROOT="${OUTPUT_ROOT:-$PROJECT_ROOT/build/ipa}"
BUILD_DIR="$OUTPUT_ROOT/$BUILD_ID"
ARCHIVE_PATH="$BUILD_DIR/MandarinTutor.xcarchive"
EXPORT_PATH="$BUILD_DIR/export"
OPTIONS_PATH="$BUILD_DIR/ExportOptions.plist"

mkdir -p "$BUILD_DIR"
cat > "$OPTIONS_PATH" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>development</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>teamID</key>
    <string>$TEAM_ID</string>
</dict>
</plist>
PLIST

xcodebuild \
    -project "$PROJECT_ROOT/MandarinTutor.xcodeproj" \
    -scheme MandarinTutor \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$ARCHIVE_PATH" \
    -derivedDataPath "$BUILD_DIR/DerivedData" \
    DEVELOPMENT_TEAM="$TEAM_ID" \
    CODE_SIGN_STYLE=Automatic \
    -allowProvisioningUpdates \
    -allowProvisioningDeviceRegistration \
    archive

xcodebuild \
    -exportArchive \
    -archivePath "$ARCHIVE_PATH" \
    -exportOptionsPlist "$OPTIONS_PATH" \
    -exportPath "$EXPORT_PATH" \
    -allowProvisioningUpdates

IPA_PATH="$(find "$EXPORT_PATH" -maxdepth 1 -type f -name '*.ipa' -print -quit)"
if [[ -z "$IPA_PATH" ]]; then
    echo "Xcode completed without producing an IPA in $EXPORT_PATH." >&2
    exit 1
fi

printf 'IPA exported to: %s\n' "$IPA_PATH"
