#!/usr/bin/env bash
# Builds dist/Jibar.app. Signed with this Mac's own code-signing identity when there is one:
# the Keychain then remembers "Always Allow" across rebuilds. Otherwise signed ad hoc.
# With --release <version>, as package.sh calls it: dist/release/Jibar.app for both kinds of Mac, signed ad hoc. Only this one updates itself.
set -euo pipefail
cd "$(dirname "$0")/.."
build=(swift build -c release --product JiraApp)
case "${1:-}" in
  "") version="$(git describe --tags --abbrev=0 2>/dev/null | sed s/^v// || true)" app="dist/Jibar.app" release="false"
      version="${version:-0.0.0}"
      identity=$(security find-identity -v -p codesigning | awk '/^ *[0-9]+\)/ { print $2; exit }') ;;
  --release) version="${2:?version missing}" app="dist/release/Jibar.app" identity="-" release="true"
      build+=(--arch arm64 --arch x86_64) ;;
  *) echo "usage: scripts/build-app.sh [--release <version>]" >&2; exit 2 ;;
esac
"${build[@]}"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp -R Resources/AppIcon.icns Resources/en.lproj "$app/Contents/Resources/"
scripts/write-korean.py "$app/Contents/Resources"
cp "$("${build[@]}" --show-bin-path)/JiraApp" "$app/Contents/MacOS/JiraApp"
# Debug symbols name the folders of the Mac it was built on, its user's name among them.
if [[ "$release" == true ]]; then strip -S -x "$app/Contents/MacOS/JiraApp"; fi
# The identifier stays that of the app's first name: the Keychain item, settings and permissions hang on it.
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.jira-app</string>
<key>CFBundleName</key><string>Jibar</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleExecutable</key><string>JiraApp</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>NSHumanReadableCopyright</key><string>Unofficial app. Not affiliated with Atlassian.</string>
<key>JibarRelease</key><$release/>
<key>LSMinimumSystemVersion</key><string>15.0</string>
</dict></plist>
PLIST
codesign --force --options runtime --sign "${identity:--}" "$app"
codesign --verify --strict "$app"
echo "$PWD/$app"
