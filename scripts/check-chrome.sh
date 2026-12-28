#!/bin/bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo 'usage: scripts/check-chrome.sh /absolute/path/to/Google Chrome for Testing' >&2
  exit 2
fi

cd "$(dirname "$0")/.."
chrome="$1"
tmp="$(mktemp -d)"
session="bookmarkbridge-$(basename "$tmp" | tr '[:upper:]' '[:lower:]' | tr -cd '[:alnum:]-')"
profile="$tmp/profile"
extension="$PWD/Probes/BrowserIntegration/chrome-extension"
host=com.mjun0812.bookmarkbridge_probe

browser() {
  agent-browser --session "$session" "$@"
}
cleanup() {
  if browser close >/dev/null; then
    rm -rf -- "$tmp"
  else
    echo "Chrome cleanup failed; test files remain at $tmp" >&2
  fi
}
trap cleanup EXIT

extension_id="$(jq -r .key "$extension/manifest.json" | base64 -D | shasum -a 256 | cut -c 1-32 | tr '0-9a-f' 'a-p')"
origin="chrome-extension://$extension_id/"
mkdir -p "$profile/NativeMessagingHosts"
swiftc Probes/BrowserIntegration/NativeHost.swift -o "$tmp/NativeHost"

browser --executable-path "$chrome" --profile "$profile" --extension "$extension" \
  --args '--disable-background-networking,--disable-sync,--no-first-run' open "${origin}probe.html" >&2
browser wait --text 'Read bookmark tree' >&2

probe() {
  browser find role button click --name 'Read bookmark tree' >&2
  browser wait --fn 'document.querySelector("pre").textContent.startsWith("{")' >&2
  browser get text pre
}

register() {
  jq -n --arg path "$tmp/NativeHost" --arg host "$host" --arg origin "$1" \
    '{name: $host, description: "BookmarkBridge Browser Probe", path: $path, type: "stdio", allowed_origins: [$origin]}' \
    > "$profile/NativeMessagingHosts/$host.json"
}

probe | jq -e '.ok == false and (.error | test("native messaging host not found"; "i"))' >&2
register "chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/"
probe | jq -e '.ok == false and (.error | test("access.*forbidden"; "i"))' >&2
register "$origin"

# The seed runs only in this throwaway Chrome profile. The extension has a read-only probe.
browser eval --stdin >&2 <<'JS'
(async () => {
  const [root] = await chrome.bookmarks.getTree();
  const bar = root.children.find((node) => node.folderType === "bookmarks-bar");
  const folder = await chrome.bookmarks.create({ parentId: bar.id, title: "Sample Folder" });
  const url = "https://bookmarkbridge.example/guide?lang=en";
  await chrome.bookmarks.create({ parentId: folder.id, title: "Guide A", url });
  const child = await chrome.bookmarks.create({ parentId: folder.id, title: "Subfolder" });
  await chrome.bookmarks.create({ parentId: child.id, title: "Copy of Guide A", url });
  await chrome.bookmarks.create({
    parentId: folder.id,
    title: "Guide B",
    url: "https://bookmarkbridge.example/guide#part",
  });
  return "Sample bookmarks created";
})()
JS

for pass in 1 2 3; do
  probe > "$tmp/result.json"
  jq -e --arg origin "$origin" '
    .ok
      and .ping.type == "pong"
      and .ping.origin == $origin
      and .snapshot.type == "snapshotReceived"
      and .snapshot.origin == $origin
      and .snapshot.requestId != .ping.requestId
      and (.snapshot.requestSHA256 | test("^[0-9a-f]{64}$"))
      and .snapshot.nodeCount == ([.nodes[] | recurse(.children[]?)] | length)
      and .snapshot.bookmarkCount == 3
      and ([.nodes[] | recurse(.children[]?) | select(has("url")) | .syncing] == [false, false, false])
      and (.nodes[0].children | map(select(.folderType == "bookmarks-bar")) | .[0].children[0]
        | .title == "Sample Folder"
          and ([.children[].title] == ["Guide A", "Subfolder", "Guide B"])
          and .children[0].url == "https://bookmarkbridge.example/guide?lang=en"
          and .children[1].children[0].url == .children[0].url
          and .children[1].children[0].id != .children[0].id
          and .children[2].url == "https://bookmarkbridge.example/guide#part")
  ' "$tmp/result.json" >&2
  jq -S .nodes "$tmp/result.json" > "$tmp/tree-$pass.json"
done

cmp "$tmp/tree-1.json" "$tmp/tree-2.json"
cmp "$tmp/tree-1.json" "$tmp/tree-3.json"
cat "$tmp/tree-1.json"
