#!/bin/bash
set -euo pipefail
if [[ $# -ne 2 || "$1" != /* || "$2" != /* ]]; then
  echo 'usage: scripts/register-native-host.sh /absolute/path/to/BookmarkBridgeNativeHost /absolute/path/to/NativeMessagingHosts' >&2
  exit 2
fi
if [[ ! -x "$1" ]]; then
  echo 'Native Host executable not found; build the shared Xcode scheme first.' >&2
  exit 1
fi
umask 077
mkdir -p "$2"
python3 - "$1" "$2" <<'PY'
import json, pathlib, sys
path = pathlib.Path(sys.argv[2]) / 'com.mjun0812.bookmarkbridge.json'
if path.exists():
    raise SystemExit('Registration already exists; inspect or remove it before registering again.')
path.write_text(json.dumps({
    'name': 'com.mjun0812.bookmarkbridge',
    'description': 'Bookmark snapshots and approved Chrome changes for BookmarkBridge',
    'path': sys.argv[1],
    'type': 'stdio',
    'allowed_origins': ['chrome-extension://hgimejephbekmgjfehlmgafofnamihog/'],
}, indent=2) + '\n')
print(path)
PY
