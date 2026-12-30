#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/cache dist
stage="$(mktemp -d "$PWD/build/.package.XXXXXXXX")"
# Only the DMG and checksum should outlive this build.
trap 'rm -rf -- "$stage"' EXIT
app="$stage/disk/墨页.app"
version="$(plutil -extract CFBundleShortVersionString raw InkNotes/Info.plist)"
name="Moye-$version-arm64.dmg"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp InkNotes/Info.plist "$app/Contents/"
cp InkNotes/Release/InkNotes.icns "$app/Contents/Resources/"
ditto InkNotes/Typeset "$app/Contents/Resources/Typeset"
xcrun --sdk macosx swiftc -O -j 4 -target arm64-apple-macosx14.0 \
  -module-cache-path "$PWD/build/cache" InkNotes/*.swift -o "$app/Contents/MacOS/InkNotes"
codesign --force --sign - --timestamp=none --entitlements InkNotes/Release/InkNotes.entitlements "$app"
codesign --verify --strict --verbose=2 "$app"
ln -s /Applications "$stage/disk/Applications"
hdiutil create -quiet -volname "墨页 $version" -srcfolder "$stage/disk" -format UDZO -fs HFS+ "$stage/$name"
hdiutil verify -quiet "$stage/$name"
mv "$stage/$name" "dist/$name"
(cd dist && shasum -a 256 "$name" > "$name.sha256" && shasum -a 256 -c "$name.sha256")
