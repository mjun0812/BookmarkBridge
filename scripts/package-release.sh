#!/bin/sh
# usage: scripts/package-release.sh X.Y.Z
# Builds the Release app with that version and writes BookmarkBridge.zip and its SHA-256 to .build/release.
set -eu
version=${1:-}
# Chrome takes each part only as 0 to 65535 without a leading zero, so a tag it would refuse stops before the build.
if [ -z "$(printf '%s\n' "$version" | grep -E '^(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})$' | awk -F. '$1 <= 65535 && $2 <= 65535 && $3 <= 65535')" ]; then
  echo "usage: package-release.sh X.Y.Z (each part 0 to 65535, without a leading zero)" >&2
  exit 2
fi
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
xcodebuild -version
xcodebuild -project macos/BookmarkBridge.xcodeproj -scheme BookmarkBridge -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath .build/DerivedData \
  -onlyUsePackageVersionsFromResolvedFile MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$version" build
app=.build/DerivedData/Build/Products/Release/BookmarkBridge.app
out=.build/release
rm -rf "$out"
mkdir -p "$out/BookmarkBridge"
ditto "$app" "$out/BookmarkBridge/BookmarkBridge.app"
ditto chrome/extension "$out/BookmarkBridge/ChromeExtension"
jq --arg v "$version" '.version = $v' chrome/extension/manifest.json >"$out/BookmarkBridge/ChromeExtension/manifest.json"
staged="$out/BookmarkBridge/BookmarkBridge.app"
[ "$(plutil -extract CFBundleShortVersionString raw "$staged/Contents/Info.plist")" = "$version" ]
[ "$(jq -r .version "$out/BookmarkBridge/ChromeExtension/manifest.json")" = "$version" ]
for binary in BookmarkBridge BookmarkBridgeNativeHost; do
  [ "$(lipo -archs "$staged/Contents/MacOS/$binary" | tr ' ' '\n' | sort | tr '\n' ' ')" = "arm64 x86_64 " ]
done
codesign --verify --strict --deep "$staged"
cmp LICENSE "$staged/Contents/Resources/LICENSE"
cmp THIRD_PARTY_NOTICES "$staged/Contents/Resources/THIRD_PARTY_NOTICES"
(cd "$out" && ditto -c -k --norsrc --noextattr --noacl --keepParent BookmarkBridge BookmarkBridge.zip && shasum -a 256 BookmarkBridge.zip >BookmarkBridge.zip.sha256)
rm -rf "$out/BookmarkBridge"
