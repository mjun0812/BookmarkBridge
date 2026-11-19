#!/bin/bash
set -euo pipefail
if [[ $# -ne 1 ]]; then
  echo 'usage: scripts/check-app.sh path/to/BookmarkBridge.app' >&2
  exit 2
fi
python3 - "$1" <<'PY'
import json, os, pathlib, sqlite3, subprocess, sys, tempfile, time

app = pathlib.Path(sys.argv[1]).resolve()
executable = app / 'Contents/MacOS/BookmarkBridge'
with tempfile.TemporaryDirectory(prefix='bbsmoke-', dir='/tmp') as directory:
    environment = dict(os.environ, BOOKMARKBRIDGE_HOME=directory)
    process = subprocess.Popen([str(executable), '--sample'], env=environment,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        database = pathlib.Path(directory) / 'observations.sqlite'
        deadline = time.monotonic() + 10
        while True:
            if process.poll() is not None:
                raise SystemExit('Sample app exited before acquiring both trees')
            if database.exists():
                with sqlite3.connect(f'file:{database}?mode=ro', uri=True) as connection:
                    try:
                        rows = connection.execute('SELECT source, profile, payload FROM observations').fetchall()
                    except sqlite3.OperationalError:
                        rows = []
                if len(rows) == 2:
                    snapshots = {source: (profile, json.loads(payload)) for source, profile, payload in rows}
                    assert snapshots['safari'][0] == snapshots['chrome'][0] == 'sample'
                    assert len(snapshots['safari'][1]['current']['nodes']) == 9
                    assert len(snapshots['chrome'][1]['current']['nodes']) == 8
                    print('Sample app launched and acquired Safari (9) and Chrome (8) nodes in isolated storage')
                    break
            if time.monotonic() >= deadline:
                raise SystemExit('Sample app did not acquire both trees within 10 seconds')
            time.sleep(0.05)
    finally:
        process.terminate()
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
PY
