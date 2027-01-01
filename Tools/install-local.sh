#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest=/Applications/Vanelet.app
if [[ -e "$dest" ]]; then
  codesign --verify --deep --strict "$dest"
  team() { codesign -dv --verbose=4 "$1" 2>&1 | grep '^TeamIdentifier='; }
  [[ "$(team "$dest")" = "$(team build/Vanelet.app)" ]]
  [[ "$(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist")" = local.vanelet.app ]]
  if pgrep -x Vanelet > /dev/null; then
    echo "Quit Vanelet before updating." >&2
    exit 1
  fi
fi
stage=$(mktemp -d /Applications/.vanelet.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
ditto --norsrc build/Vanelet.app "$stage/Vanelet.app"
codesign --verify --deep --strict "$stage/Vanelet.app"
if [[ -e "$dest" ]]; then mv "$dest" "$stage/previous"; fi
if ! mv "$stage/Vanelet.app" "$dest"; then
  if [[ -d "$stage/previous" ]]; then mv "$stage/previous" "$dest"; fi
  exit 1
fi
