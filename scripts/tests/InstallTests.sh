#!/bin/sh
# Runs scripts/install.sh against a release zip in a temporary HOME, with curl, pgrep, osascript, open, and sleep
# replaced, so it never quits or opens the real app and never touches the real ~/Applications.
# usage: sh scripts/tests/InstallTests.sh <directory with BookmarkBridge.zip and BookmarkBridge.zip.sha256>
set -eu
[ $# -eq 1 ] && [ -f "$1/BookmarkBridge.zip" ] || { echo "usage: InstallTests.sh <directory with BookmarkBridge.zip>" >&2; exit 2; }
assets=$(cd "$1" && pwd)
version=$(unzip -p "$assets/BookmarkBridge.zip" BookmarkBridge/ChromeExtension/manifest.json | jq -er .version)
release_url="https://github.com/mjun0812/BookmarkBridge/releases/download/v$version"
script="$(cd "$(dirname "$0")/.." && pwd)/install.sh"
status=0

ok() { echo "ok: $*"; }
ng() { echo "NG: $*"; status=1; }

for shell in /bin/sh /bin/dash; do
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  mkdir -p "$work/bin" "$work/home" "$work/bad"
  cp "$assets/BookmarkBridge.zip" "$work/bad/"
  echo "0000000000000000000000000000000000000000000000000000000000000000  BookmarkBridge.zip" >"$work/bad/BookmarkBridge.zip.sha256"
  echo "$assets" >"$work/source"
  cat >"$work/bin/curl" <<EOF
#!/bin/sh
out= url=
while [ \$# -gt 0 ]; do case \$1 in -o) out=\$2; shift 2 ;; -*) shift ;; *) url=\$1; shift ;; esac; done
echo "\$url" >>"$work/curl.log"
case \$url in
  https://github.com/mjun0812/BookmarkBridge/releases/latest/download/* | $release_url/*)
    cp "\$(cat "$work/source")/\${url##*/}" "\$out" ;;
  *) exit 22 ;;
esac
EOF
  printf '#!/bin/sh\n[ -f "%s/running" ]\n' "$work" >"$work/bin/pgrep"
  printf '#!/bin/sh\necho "$*" >>"%s/osascript.log"\n[ -f "%s/stuck" ] || rm -f "%s/running"\n' "$work" "$work" "$work" >"$work/bin/osascript"
  printf '#!/bin/sh\necho "$*" >>"%s/open.log"\n' "$work" >"$work/bin/open"
  printf '#!/bin/sh\n' >"$work/bin/sleep"
  chmod +x "$work/bin/"*
  dest="$work/home/Applications/BookmarkBridge"
  echo "== $shell"

  # first install
  if env HOME="$work/home" PATH="$work/bin:$PATH" "$shell" <"$script" >"$work/install.log"; then ok "first install succeeds"; else ng "first install succeeds"; fi
  if [ -d "$dest/BookmarkBridge.app" ] && [ -f "$dest/ChromeExtension/manifest.json" ]; then ok "app and extension placed"; else ng "app and extension placed"; fi
  if codesign --verify --strict --deep "$dest/BookmarkBridge.app"; then ok "signature valid"; else ng "signature valid"; fi
  if ! xattr -r "$dest" | grep -q com.apple.quarantine; then ok "no quarantine"; else ng "no quarantine"; fi
  if [ ! -f "$work/osascript.log" ]; then ok "no quit when not running"; else ng "no quit when not running"; fi
  if grep -qx "$dest/BookmarkBridge.app" "$work/open.log"; then ok "opens the placed app"; else ng "opens the placed app"; fi
  if grep -qx https://github.com/mjun0812/BookmarkBridge/releases/latest/download/BookmarkBridge.zip "$work/curl.log"; then ok "downloads the latest"; else ng "downloads the latest"; fi
  if [ "$(ls -A "$work/home/Applications")" = BookmarkBridge ]; then ok "no work files left"; else ng "no work files left"; fi

  # update a running app to a chosen version
  touch "$dest/BookmarkBridge.app/old-marker" "$dest/ChromeExtension/old-marker" "$work/running"
  if env HOME="$work/home" PATH="$work/bin:$PATH" BOOKMARKBRIDGE_VERSION="v$version" "$shell" <"$script" >"$work/update.log"; then ok "update succeeds"; else ng "update succeeds"; fi
  if grep -qF 'application id "com.mjun0812.BookmarkBridge" to quit' "$work/osascript.log"; then ok "asks the app to quit"; else ng "asks the app to quit"; fi
  if [ ! -e "$dest/BookmarkBridge.app/old-marker" ] && [ ! -e "$dest/ChromeExtension/old-marker" ] && [ -d "$dest/BookmarkBridge.app" ] && [ -f "$dest/ChromeExtension/manifest.json" ]; then ok "replaced"; else ng "replaced"; fi
  if grep -Fqx "$release_url/BookmarkBridge.zip" "$work/curl.log"; then ok "downloads the chosen version"; else ng "downloads the chosen version"; fi
  for phase in install update; do
    if grep -Fqx "Installed BookmarkBridge $version in $dest." "$work/$phase.log" && grep -qF "$dest/ChromeExtension" "$work/$phase.log"; then
      ok "$phase prints version and extension"
    else
      ng "$phase prints version and extension"
    fi
  done

  # the app does not quit
  touch "$dest/BookmarkBridge.app/old-marker" "$dest/ChromeExtension/old-marker" "$work/running" "$work/stuck"
  if env HOME="$work/home" PATH="$work/bin:$PATH" "$shell" <"$script" >/dev/null 2>&1; then ng "fails when the app keeps running"; else ok "fails when the app keeps running"; fi
  if [ -e "$dest/BookmarkBridge.app/old-marker" ] && [ -e "$dest/ChromeExtension/old-marker" ]; then ok "keeps the previous version when the app keeps running"; else ng "keeps the previous version when the app keeps running"; fi
  rm -f "$work/running" "$work/stuck" "$work/osascript.log"

  # SHA-256 mismatch
  echo "$work/bad" >"$work/source"
  touch "$work/running"
  if env HOME="$work/home" PATH="$work/bin:$PATH" "$shell" <"$script" >/dev/null 2>&1; then ng "fails on a SHA-256 mismatch"; else ok "fails on a SHA-256 mismatch"; fi
  if [ ! -f "$work/osascript.log" ]; then ok "no quit on a SHA-256 mismatch"; else ng "no quit on a SHA-256 mismatch"; fi
  if [ -e "$dest/BookmarkBridge.app/old-marker" ] && [ -e "$dest/ChromeExtension/old-marker" ]; then ok "keeps the previous version on a SHA-256 mismatch"; else ng "keeps the previous version on a SHA-256 mismatch"; fi
  if [ "$(ls -A "$work/home/Applications")" = BookmarkBridge ]; then ok "no work files left on a SHA-256 mismatch"; else ng "no work files left on a SHA-256 mismatch"; fi
  rm -f "$work/running"
  echo "$assets" >"$work/source"

  # a version without a release
  if env HOME="$work/home" PATH="$work/bin:$PATH" BOOKMARKBRIDGE_VERSION="v$version-missing" "$shell" <"$script" >/dev/null 2>&1; then ng "fails on an unknown version"; else ok "fails on an unknown version"; fi
  if [ -e "$dest/BookmarkBridge.app/old-marker" ] && [ -e "$dest/ChromeExtension/old-marker" ]; then ok "keeps the previous version on an unknown version"; else ng "keeps the previous version on an unknown version"; fi

  # a failure after the previous app is moved aside puts it back
  chflags uchg "$dest/ChromeExtension"
  if env HOME="$work/home" PATH="$work/bin:$PATH" "$shell" <"$script" >/dev/null 2>&1; then ng "fails when the previous extension cannot be moved"; else ok "fails when the previous extension cannot be moved"; fi
  chflags nouchg "$dest/ChromeExtension"
  if [ -e "$dest/BookmarkBridge.app/old-marker" ] && [ -e "$dest/ChromeExtension/old-marker" ]; then ok "puts back the previous version after a failure"; else ng "puts back the previous version after a failure"; fi
  if [ "$(ls -A "$work/home/Applications")" = BookmarkBridge ]; then ok "no work files left after a failure"; else ng "no work files left after a failure"; fi

  # an interruption after the previous version is moved aside puts it back
  cat >"$work/bin/mv" <<EOF
#!/bin/sh
/bin/mv "\$@" || exit
[ "\$1" != "$dest/ChromeExtension" ] || kill -TERM "\$PPID"
EOF
  chmod +x "$work/bin/mv"
  if env HOME="$work/home" PATH="$work/bin:$PATH" "$shell" <"$script" >/dev/null 2>&1; then ng "stops when interrupted"; else ok "stops when interrupted"; fi
  rm -f "$work/bin/mv"
  if [ -e "$dest/BookmarkBridge.app/old-marker" ] && [ -e "$dest/ChromeExtension/old-marker" ]; then ok "puts back the previous version after an interruption"; else ng "puts back the previous version after an interruption"; fi
  if [ "$(ls -A "$work/home/Applications")" = BookmarkBridge ]; then ok "no work files left after an interruption"; else ng "no work files left after an interruption"; fi

  # a download cut off halfway runs nothing
  rm -rf "$work/home/Applications" "$work/curl.log"
  size=$(wc -c <"$script")
  if head -c $((size / 2)) "$script" | env HOME="$work/home" PATH="$work/bin:$PATH" "$shell" >/dev/null 2>&1; then ng "a cut-off script fails"; else ok "a cut-off script fails"; fi
  if [ ! -e "$work/home/Applications" ] && [ ! -f "$work/curl.log" ]; then ok "a cut-off script does nothing"; else ng "a cut-off script does nothing"; fi

  rm -rf "$work"
done
exit "$status"
