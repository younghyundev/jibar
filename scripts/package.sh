#!/usr/bin/env bash
# Builds dist/release/Jibar-<version>.zip for Homebrew, for both kinds of Mac, and prints its checksum.
# Signed ad hoc: a development certificate would show its owner's name and is of no use on other Macs.
set -euo pipefail
cd "$(dirname "$0")/.."
version="${1:-}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: scripts/package.sh <version, such as 0.2.0>" >&2; exit 2; }
out="dist/release"
mkdir -p "$out"
scripts/build-app.sh --release "$version" >&2
zip="$out/Jibar-$version.zip"
rm -f "$zip"
ditto -c -k --norsrc --keepParent "$out/Jibar.app" "$zip"
rm -rf "$out/Jibar.app"
echo "$PWD/$zip"
shasum -a 256 "$zip" | cut -d' ' -f1
