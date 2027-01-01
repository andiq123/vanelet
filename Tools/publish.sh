#!/bin/bash
# Publish only the exact, tested main commit. The signing key stays on this Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=andiq123/vanelet
sha=$(git rev-parse HEAD)
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
build=$(plutil -extract CFBundleVersion raw Resources/Info.plist)
tag=v$version
if [[ -n $(git status --porcelain) || $(gh api "repos/$repo/commits/main" --jq .sha) != "$sha" ]]; then
  echo "Commit and push a clean main branch first." >&2
  exit 1
fi
if gh release view "$tag" -R "$repo" >/dev/null 2>&1; then
  echo "$tag already exists. Run make bump before the next release." >&2
  exit 1
fi
run=$(gh run list -R "$repo" --workflow build.yml --branch main --commit "$sha" --limit 1 --json databaseId --jq '.[0].databaseId // empty')
[[ -n "$run" ]] || { echo "Wait for the GitHub build to start." >&2; exit 1; }
gh run watch "$run" -R "$repo" --exit-status
mkdir -p build dist
stage=$(mktemp -d build/release.XXXXXXXX)
trap 'rm -r "$stage"' EXIT
git archive "$sha" | tar -x -C "$stage"
make -C "$stage" -j3 test dmg
codesign -dv --verbose=4 "$stage/build/Vanelet.app" 2>&1 | grep -E '^TeamIdentifier=[A-Z0-9]{10}$'
cp "$stage"/dist/Vanelet.dmg{,.sha256} dist/
gh release create "$tag" -R "$repo" --target "$sha" --title "Vanelet $version" \
  --notes "Build $build for Mac16,8 (M4 Pro) only. Experimental fan control using private hardware interfaces. Apple Development signed, without notarization. Gatekeeper may block installation. Open the DMG, drag Vanelet to Applications and launch it there. Smart resumes after cooling. Select Auto to cancel recovery." \
  dist/Vanelet.dmg dist/Vanelet.dmg.sha256
