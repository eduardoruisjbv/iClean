#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
app="$temp/iClean.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
swiftc -O -target arm64-apple-macosx26.0 App.swift Scan.swift -o "$app/MacOS/iClean"
xcrun actool Shine.icon --compile "$app/Resources" --app-icon Shine --platform macosx --minimum-deployment-target 26.0 --output-partial-info-plist "$temp/icons.plist"
cat > "$app/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>iClean</string>
<key>CFBundleName</key><string>iClean</string>
<key>CFBundleIdentifier</key><string>io.github.eduardoruisjbv.iClean</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconName</key><string>Shine</string>
<key>CFBundleIconFile</key><string>Shine</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
codesign --force --sign - "$temp/iClean.app"
ditto "$temp/iClean.app" iClean.app
xattr -cr iClean.app
codesign --verify --strict iClean.app
