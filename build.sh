#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
app="$temp/iClean.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
mkdir -p "$app/Library/LaunchAgents"
cp io.github.eduardoruisjbv.iClean.maintenance.plist "$app/Library/LaunchAgents/"
swiftc -O -target arm64-apple-macosx26.0 Background.swift App.swift Scan.swift Organizer.swift main.swift -o "$app/MacOS/iClean"
xcrun actool "$PWD/Slate.icon" --compile "$app/Resources" --app-icon Slate --platform macosx --minimum-deployment-target 26.0 --output-partial-info-plist "$temp/icons.plist"
cat > "$app/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>NSAppleEventsUsageDescription</key><string>Review Open at Login apps and remove only confirmed startup entries with System Events.</string>
<key>CFBundleExecutable</key><string>iClean</string>
<key>CFBundleName</key><string>iClean</string>
<key>CFBundleIdentifier</key><string>io.github.eduardoruisjbv.iClean</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconName</key><string>Slate</string>
<key>CFBundleIconFile</key><string>Slate</string>
<key>CFBundleVersion</key><string>8</string>
<key>CFBundleShortVersionString</key><string>0.2.0</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
codesign --force --sign - "$temp/iClean.app"
ditto "$temp/iClean.app" iClean.app
xattr -cr iClean.app
codesign --verify --strict iClean.app || { xattr -cr iClean.app; codesign --verify --strict iClean.app; }
