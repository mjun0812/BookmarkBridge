#!/bin/bash
set -euo pipefail

if [[ $# -gt 1 || ($# -eq 1 && "$1" != "--permissions") ]]; then
  echo 'usage: scripts/check-safari.sh [--permissions]' >&2
  exit 2
fi

cd "$(dirname "$0")/.."
fixture="$PWD/P0/fixtures/safari-bookmarks.plist"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT

swiftc P0/SafariReader.swift -o "$tmp/SafariReader"
plutil -convert binary1 -o "$tmp/fixture.plist" "$fixture"
"$tmp/SafariReader" tree "$fixture" > "$tmp/tree.json"
"$tmp/SafariReader" tree "$tmp/fixture.plist" > "$tmp/tree-binary.json"
cmp "$tmp/tree.json" "$tmp/tree-binary.json"

jq -e '
  .children as $roots
  | ($roots | map(.title)) == ["BookmarksBar", "BookmarksMenu", "Root Bookmark"]
    and $roots[1].children == []
    and ($roots[0].children[0].children
      | (map(.id) == ["5", "6", "8"])
        and .[0].url == "https://bookmarkbridge.example/guide?lang=en"
        and .[1].children[0].url == .[0].url
        and .[1].children[0].id != .[0].id
        and .[2].url == "https://bookmarkbridge.example/guide#part")
' "$tmp/tree.json"

"$tmp/SafariReader" summary "$fixture" | jq -e '
  . == {bookmarks: 4, folders: 5, maxDepth: 4, skippedProxies: 1,
        skippedReadingLists: 1, skippedUnknown: 1}
'
if "$tmp/SafariReader" summary /dev/null > "$tmp/invalid.out" 2> "$tmp/invalid.err"; then
  echo 'SafariReader accepted an invalid plist' >&2
  exit 1
fi
test ! -s "$tmp/invalid.out"

# The standalone Safari writer tool is built by hand from this file list (docs/p3-safari-plist-verification.md),
# so nothing else notices when one of the files starts to depend on the sync layer.
xcrun swiftc -swift-version 6 -warnings-as-errors -parse-as-library \
  Core/AcquisitionError.swift Core/Models.swift Core/Message.swift \
  Core/DiffEngine.swift Core/Parsers.swift Core/SafariWriter.swift \
  P3/SafariWriterCLI.swift -o "$tmp/SafariWriter"

if [[ $# -eq 0 ]]; then
  exit 0
fi

live="$HOME/Library/Safari/Bookmarks.plist"
echo 'CLI / live'
if before="$(shasum -a 256 "$live")"; then
  for pass in 1 2 3; do
    "$tmp/SafariReader" summary "$live" > "$tmp/live-$pass.json"
  done
  cmp "$tmp/live-1.json" "$tmp/live-2.json"
  cmp "$tmp/live-1.json" "$tmp/live-3.json"
  test "$before" = "$(shasum -a 256 "$live")"
  cat "$tmp/live-1.json"
else
  "$tmp/SafariReader" summary "$live" || true
fi

cat > "$tmp/sandbox.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict><key>com.apple.security.app-sandbox</key><true/></dict>
</plist>
PLIST

for style in plain sandbox; do
  bundle="$tmp/SafariReader-$style.app"
  mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
  cp "$tmp/SafariReader" "$bundle/Contents/MacOS/"
  cp "$fixture" "$bundle/Contents/Resources/fixture.plist"
  cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>SafariReader</string>
  <key>CFBundleIdentifier</key><string>com.mjun0812.bookmarkbridge.reader-p0-$style</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSBackgroundOnly</key><true/>
</dict>
</plist>
PLIST

  sign=(codesign --force --sign -)
  if [[ "$style" == sandbox ]]; then
    sign+=(--entitlements "$tmp/sandbox.plist")
  fi
  "${sign[@]}" "$bundle"
  codesign --verify --strict "$bundle"
  for input in "$bundle/Contents/Resources/fixture.plist" "$live"; do
    echo "$style / $(basename "$input")"
    touch "$tmp/app.out" "$tmp/app.err"
    open -g -n -W --stdout "$tmp/app.out" --stderr "$tmp/app.err" "$bundle" --args summary "$input"
    if [[ "$input" != "$live" ]]; then
      jq -e '.bookmarks == 4 and .folders == 5' "$tmp/app.out"
    fi
    if [[ ! -s "$tmp/app.out" && ! -s "$tmp/app.err" ]]; then
      echo 'The app produced neither a summary nor an error' >&2
      exit 1
    fi
    cat "$tmp/app.out" "$tmp/app.err"
    rm "$tmp/app.out" "$tmp/app.err"
  done
done
