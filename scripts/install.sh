#!/bin/sh
# Installs BookmarkBridge from GitHub Releases into ~/Applications/BookmarkBridge.
# usage: curl -fsSL <raw URL of this file> | sh   (BOOKMARKBRIDGE_VERSION=vX.Y.Z picks a version)
# The whole script is one brace group, so the shell runs nothing until it has read the last line.
{
set -eu

repo=mjun0812/BookmarkBridge
bundle_id=com.mjun0812.BookmarkBridge

fail() {
  echo "install.sh: $*" >&2
  exit 1
}

[ "$(uname -s)" = Darwin ] || fail "BookmarkBridge runs only on macOS."
if [ -n "${BOOKMARKBRIDGE_VERSION:-}" ]; then
  base="https://github.com/$repo/releases/download/$BOOKMARKBRIDGE_VERSION"
else
  base="https://github.com/$repo/releases/latest/download"
fi
dest="$HOME/Applications/BookmarkBridge"
mkdir -p "$HOME/Applications"
# Inside ~/Applications, so the final moves are renames on the same volume.
staging=$(mktemp -d "$HOME/Applications/.BookmarkBridge-install.XXXXXX")
replaced='' kept=''
# On any exit before the new version is fully in place, the previous app and extension moved aside go back first.
# If one cannot go back, the work folder stays so that nothing of the previous version is deleted.
trap 'if [ -z "$replaced" ]; then
  if [ -e "$staging/old/BookmarkBridge.app" ]; then rm -rf "${dest:?}/BookmarkBridge.app" && mv "$staging/old/BookmarkBridge.app" "$dest/" || kept=1; fi
  if [ -e "$staging/old/ChromeExtension" ]; then rm -rf "${dest:?}/ChromeExtension" && mv "$staging/old/ChromeExtension" "$dest/" || kept=1; fi
fi
if [ -n "$kept" ]; then echo "install.sh: The previous version is kept in $staging/old." >&2; else rm -rf "$staging"; fi' EXIT
# dash runs the EXIT trap only on exit, so a signal is turned into one.
trap 'exit 1' INT TERM HUP

curl -fsSL -o "$staging/BookmarkBridge.zip" "$base/BookmarkBridge.zip" || fail "Could not download $base/BookmarkBridge.zip"
curl -fsSL -o "$staging/BookmarkBridge.zip.sha256" "$base/BookmarkBridge.zip.sha256" || fail "Could not download $base/BookmarkBridge.zip.sha256"
(cd "$staging" && shasum -a 256 -c BookmarkBridge.zip.sha256 >/dev/null) || fail "The download does not match its SHA-256."
ditto -x -k "$staging/BookmarkBridge.zip" "$staging/new"
app="$staging/new/BookmarkBridge/BookmarkBridge.app"
ext="$staging/new/BookmarkBridge/ChromeExtension"
[ -d "$app" ] && [ -f "$ext/manifest.json" ] || fail "The download does not contain BookmarkBridge.app and ChromeExtension."
codesign --force --deep --options runtime -s - "$app" 2>/dev/null || fail "Could not sign BookmarkBridge.app."
codesign --verify --strict --deep "$app" || fail "The signature of BookmarkBridge.app is not valid."

if pgrep -x -U "$(id -u)" BookmarkBridge >/dev/null; then
  # Quitting through Apple Events lets the app quit itself, as its Quit menu item does.
  osascript -e "tell application id \"$bundle_id\" to quit" >/dev/null || fail "Could not quit BookmarkBridge. Choose Quit from its menu, then run this again."
  i=0
  while pgrep -x -U "$(id -u)" BookmarkBridge >/dev/null; do
    i=$((i + 1))
    [ "$i" -le 30 ] || fail "BookmarkBridge did not quit. Choose Quit from its menu, then run this again."
    sleep 1
  done
fi

mkdir -p "$dest" "$staging/old"
[ ! -e "$dest/BookmarkBridge.app" ] || mv "$dest/BookmarkBridge.app" "$staging/old/" || fail "Could not move the previous app aside."
[ ! -e "$dest/ChromeExtension" ] || mv "$dest/ChromeExtension" "$staging/old/" || fail "Could not move the previous extension aside."
mv "$app" "$dest/" || fail "Could not place the new app in $dest."
mv "$ext" "$dest/" || fail "Could not place the new extension in $dest."
replaced=1
version=$(plutil -extract CFBundleShortVersionString raw "$dest/BookmarkBridge.app/Contents/Info.plist")
open "$dest/BookmarkBridge.app"
echo "Installed BookmarkBridge $version in $dest."
echo "Chrome extension: $dest/ChromeExtension"
echo "After an update, allow Full Disk Access for BookmarkBridge again and reload the extension in chrome://extensions."
}
