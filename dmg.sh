#!/bin/sh
# Packs build/Kinetika.app into build/Kinetika-macOS.dmg and writes its checksum. Run ./build.sh first.
set -eu
cd "$(dirname "$0")"
A=build/Kinetika.app
codesign --verify --deep --strict "$A"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir "$T/Kinetika"
ditto "$A" "$T/Kinetika/Kinetika.app"
ln -s /Applications "$T/Kinetika/Applications"
hdiutil create -quiet -ov -volname Kinetika -srcfolder "$T/Kinetika" -format UDZO build/Kinetika-macOS.dmg
(cd build && shasum -a 256 Kinetika-macOS.dmg > SHA256SUMS && cat SHA256SUMS)
