#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=build/Vanelet.app
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
mkdir -p dist
stage=$(mktemp -d build/dmg.XXXXXXXX)
mount="$PWD/$stage/mount"
cleanup() {
  if mount | grep -Fq " on $mount "; then hdiutil detach "$mount"; fi
  rm -r "$stage"
}
trap cleanup EXIT
mkdir "$stage/image" "$mount"
ditto --norsrc "$app" "$stage/image/Vanelet.app"
ln -s /Applications "$stage/image/Applications"
hdiutil create -quiet -volname "Vanelet $version" -srcfolder "$stage/image" \
  -fs HFS+ -format UDZO "$stage/Vanelet.dmg"
hdiutil verify -quiet "$stage/Vanelet.dmg"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" "$stage/Vanelet.dmg"
codesign --verify --deep --strict "$mount/Vanelet.app"
test "$(readlink "$mount/Applications")" = /Applications
diff -qr "$app" "$mount/Vanelet.app"
hdiutil detach -quiet "$mount"
mv "$stage/Vanelet.dmg" dist/Vanelet.dmg
(cd dist && shasum -a 256 Vanelet.dmg > Vanelet.dmg.sha256)
