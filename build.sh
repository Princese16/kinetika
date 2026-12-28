#!/bin/sh
# Builds build/Kinetika.app. Needs only the Command Line Tools (no Xcode).
#
# Signing: by default the app is signed "ad hoc" (no certificate). macOS then treats every new build
# as a different app and asks for the permissions again. To keep them between builds, use your own
# code signing certificate from the keychain:
#   KINETIKA_SIGN_IDENTITY="My Certificate" ./build.sh
set -eu
cd "$(dirname "$0")"
VERSION=0.1.9
BUILD=${KINETIKA_BUILD:-10}
ID=${KINETIKA_SIGN_IDENTITY:--}
[ "$(uname -m)" = arm64 ] || { echo "Kinetika needs a Mac with Apple silicon." >&2; exit 1; }

swift build -c release --product Kinetika
swift build -c release --product KinetikaFixture
B=.build/release
A=build/Kinetika.app
R="$A/Contents/Resources"
rm -rf "$A"
mkdir -p "$A/Contents/MacOS" "$R/TestWindow.app/Contents/MacOS"
cp "$B/Kinetika" "$A/Contents/MacOS/Kinetika"
cp Resources/Kinetika.icns LICENSE NOTICE.md Resources/test-letter.html "$R/"
# Licences of the library that is built in.
cp .build/checkouts/FluidAudio/LICENSE "$R/FluidAudio-LICENSE.txt"
cp -R .build/checkouts/FluidAudio/ThirdPartyLicenses "$R/FluidAudio-ThirdPartyLicenses"
# Local symbols hold the builder's folder names; the app does not need them.
strip -S -x "$A/Contents/MacOS/Kinetika"

# The texts of the permission questions, one file per language.
LANGS=""
for f in Resources/Permissions/*.strings; do
  l=$(basename "$f" .strings)
  mkdir -p "$R/$l.lproj"
  cp "$f" "$R/$l.lproj/InfoPlist.strings"
  plutil -lint -s "$R/$l.lproj/InfoPlist.strings"
  LANGS="$LANGS<string>$l</string>"
done

cat > "$A/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.kinetika-mac.app</string>
<key>CFBundleName</key><string>Kinetika</string>
<key>CFBundleExecutable</key><string>Kinetika</string>
<key>CFBundleIconFile</key><string>Kinetika</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array>$LANGS</array>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSHumanReadableCopyright</key><string>Beta. MIT License, Kinetika contributors.</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
<key>NSLocalNetworkUsageDescription</key><string>Only used when you connect an AI that runs on another computer in your network.</string>
<key>NSDownloadsFolderUsageDescription</key><string>So that Kinetika notices when a file you made a rule about has finished downloading.</string>
<key>NSCameraUsageDescription</key><string>The camera turns on only when you ask Kinetika to look at something, and turns off right after. The photo is sent to the AI service you chose.</string>
<key>NSMicrophoneUsageDescription</key><string>Kinetika listens for your requests while it is on. Speech is recognised on this Mac. If you add a Google key and turn on the more accurate voice, your speech is sent to Google.</string>
</dict></plist>
P
# The small test window used by the self-check.
F="$R/TestWindow.app"
cp "$B/KinetikaFixture" "$F/Contents/MacOS/TestWindow"
strip -S -x "$F/Contents/MacOS/TestWindow"
cat > "$F/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.kinetika-mac.testwindow</string>
<key>CFBundleName</key><string>TestWindow</string>
<key>CFBundleExecutable</key><string>TestWindow</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P

[ "$ID" != - ] || echo "Signing ad hoc: after every new build macOS will ask for the permissions again (see README)."
codesign --force --sign "$ID" "$F"
codesign --force --sign "$ID" "$A"
codesign --verify --deep --strict "$A"
echo "Ready: $A"
