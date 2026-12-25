#!/usr/bin/env bash
# Builds dist/release/Jibar-<version>.zip for Homebrew, for both kinds of Mac, and prints its checksum.
# Signed ad hoc: a development certificate would show its owner's name and is of no use on other Macs.
set -euo pipefail
cd "$(dirname "$0")/.."
version="${1:-}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: scripts/package.sh <version, such as 0.2.0>" >&2; exit 2; }
out="dist/release"
mkdir -p "$out"
scripts/check-words.py >&2
scripts/build-app.sh --release "$version" >&2
# Only 1 says that it looked and found none. In the C locale, or bytes before a path can hide it.
named=0
LC_ALL=C grep -rqaF -e /Users/ -e "$HOME" -e "$PWD" "$out/Jibar.app" || named=$?
[[ $named == 1 ]] || { echo "the app names a folder of this Mac, or could not be searched" >&2; exit 1; }
zip="$out/Jibar-$version.zip"
rm -f "$zip"
ditto -c -k --norsrc --keepParent "$out/Jibar.app" "$zip"
rm -rf "$out/Jibar.app"
echo "$PWD/$zip"
shasum -a 256 "$zip" | cut -d' ' -f1
