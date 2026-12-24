#!/usr/bin/env bash
# Builds dist/Jibar.app. Signed with this Mac's own code-signing identity when there is one:
# the Keychain then remembers "Always Allow" across rebuilds. Otherwise signed ad hoc.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product JiraApp
app="dist/Jibar.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/JiraApp" "$app/Contents/MacOS/JiraApp"
# The identifier stays that of the app's first name: the Keychain item, settings and permissions hang on it.
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.jira-app</string>
<key>CFBundleName</key><string>Jibar</string>
<key>CFBundleExecutable</key><string>JiraApp</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleDevelopmentRegion</key><string>ko</string>
<key>NSHumanReadableCopyright</key><string>Unofficial app. Not affiliated with Atlassian.</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
</dict></plist>
PLIST
identity=$(security find-identity -v -p codesigning | awk '/^ *[0-9]+\)/ { print $2; exit }')
codesign --force --options runtime --sign "${identity:--}" "$app"
codesign --verify --strict "$app"
echo "$PWD/$app"
