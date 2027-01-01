#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
plist=Resources/Info.plist
IFS=. read -r major minor patch <<< "$(plutil -extract CFBundleShortVersionString raw "$plist")"
build=$(plutil -extract CFBundleVersion raw "$plist")
case "$1" in
  major) major=$((major+1)); minor=0; patch=0 ;;
  minor) minor=$((minor+1)); patch=0 ;;
  patch) patch=$((patch+1)) ;;
  *) echo "Use PART=major, minor or patch" >&2; exit 1 ;;
esac
plutil -replace CFBundleShortVersionString -string "$major.$minor.$patch" "$plist"
plutil -replace CFBundleVersion -string "$((build+1))" "$plist"
echo "Vanelet $major.$minor.$patch (build $((build+1)))"
