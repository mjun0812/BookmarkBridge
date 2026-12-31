#!/bin/bash
set -euo pipefail
usage='usage: scripts/verify-app.sh start path/to/BookmarkBridge.app | safari tree.plist | chrome tree.json [--poll] | status | stop'
case "${1:-}" in
  start | safari) [[ $# -eq 2 ]] || { echo "$usage" >&2; exit 2; } ;;
  chrome) [[ $# -eq 2 || ($# -eq 3 && "$3" == --poll) ]] || { echo "$usage" >&2; exit 2; } ;;
  status | stop | resend) [[ $# -eq 1 ]] || { echo "$usage" >&2; exit 2; } ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
scripts="$(cd "$(dirname "$0")" && pwd)"
exec python3 - "$scripts/$(basename "$0")" "$(dirname "$scripts")" "$@" <<'PY'
import fcntl, hashlib, json, os, pathlib, shutil, signal, sqlite3, stat, struct, subprocess, sys, time, urllib.parse, uuid

script, repository, command, *arguments = sys.argv[1:]
repository = pathlib.Path(repository)
# A fixed place lets every subcommand find the instance without arguments, and keeps the socket path within the system limit.
home = pathlib.Path('/tmp/bookmarkbridge-verify')
safari_file = home / 'Bookmarks.plist'
chrome_file = home / 'chrome.json'
instance_file = home / 'instance.json'
last_send_file = home / 'last-chrome-send.json'
chrome_user_data = home / 'Chrome'
chrome_launch_file = home / 'chrome-launch.json'
database = home / 'observations.sqlite'
defaults_suite = 'com.mjun0812.BookmarkBridge.isolated.' + hashlib.sha256(str(home).encode()).hexdigest()[:16]
# A new installation ID on each send would look like another profile's extension, which the app refuses.
installation_id = '6F1D4A52-3C1B-4E8E-9A57-6D0C8F2B7E41'
extension_id = 'hgimejephbekmgjfehlmgafofnamihog'
# Any failure, such as a missing file or broken JSON, ends with one line of reason and status 1 instead of a traceback.
sys.excepthook = lambda kind, error, trace: print(f'verify-app.sh {command}: {kind.__name__}: {error}', file=sys.stderr)


def fail(message):
    print(message, file=sys.stderr)
    sys.exit(1)


def emit(value):
    print(json.dumps(value, separators=(',', ':')))


def write_json(path, value):
    partial = path.with_name(path.name + '.partial')
    partial.write_text(json.dumps(value))
    partial.replace(path)


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def command_line(pid):
    result = subprocess.run(['ps', '-p', str(pid), '-o', 'command='], capture_output=True, text=True)
    return result.stdout.strip() if result.returncode == 0 else None


def alive(pid):
    # When start cleans up after a failure, the processes it stopped stay as its unreaped children until it exits.
    result = subprocess.run(['ps', '-p', str(pid), '-o', 'stat='], capture_output=True, text=True)
    return result.returncode == 0 and not result.stdout.strip().startswith('Z')


def own_home():
    """Whether the verification place exists. Every local user can write to /tmp, so a place someone else made is never trusted."""
    if not os.path.lexists(home):
        return False
    info = home.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid():
        fail(f'{home} is not a directory you own. Inspect it and remove it yourself.')
    return True


def instance():
    if not own_home() or not instance_file.exists():
        fail('The verification instance is not running. Run scripts/verify-app.sh start first.')
    return json.loads(instance_file.read_text())


def observations():
    counts = {'safari': None, 'chrome': None}
    if not database.exists():
        return counts
    try:
        with sqlite3.connect(f'file:{database}?mode=ro', uri=True) as connection:
            rows = connection.execute('SELECT source, profile, payload FROM observations').fetchall()
    except sqlite3.OperationalError:
        return counts
    for source, profile, payload in rows:
        # The app keeps Chrome reads per extension installation.
        if (source, profile) in {('safari', 'default'), ('chrome', installation_id)}:
            counts[source] = len(json.loads(payload)['current']['nodes'])
    return counts


def write_chrome_profile():
    """Writes the files the app reads Chrome profiles from: one profile with the extension, so the app pairs with it on its own."""
    (chrome_user_data / 'Default').mkdir(parents=True)
    write_json(chrome_user_data / 'Local State', {'profile': {'info_cache': {'Default': {'name': 'Verification'}}}})
    installed = {'location': 4, 'path': str(repository / 'chrome/extension')}
    write_json(chrome_user_data / 'Default' / 'Secure Preferences', {'extensions': {'settings': {extension_id: installed}}})


def deliver(app, fields, what):
    """Sends a message through the Native Host inside the app, the same path and framing the extension uses."""
    message = json.dumps({'protocolVersion': 1, 'requestId': str(uuid.uuid4()).upper(), 'installationID': installation_id,
                          'executionProtocol': 3, **fields}).encode()
    result = subprocess.run([str(pathlib.Path(app) / 'Contents/MacOS/BookmarkBridgeNativeHost'), f'chrome-extension://{extension_id}/'],
                            input=struct.pack('=I', len(message)) + message, capture_output=True,
                            env=dict(os.environ, BOOKMARKBRIDGE_HOME=str(home)), timeout=30)
    if result.returncode != 0 or len(result.stdout) < 4:
        raise RuntimeError(f'The Native Host did not deliver {what}: {result.stderr.decode().strip()}')
    return json.loads(result.stdout[4:4 + struct.unpack('=I', result.stdout[:4])[0]])


def pair(app):
    """Answers the pairing page the app would have opened in Chrome, with the token it recorded instead of opening Chrome."""
    deadline = time.monotonic() + 10
    while not chrome_launch_file.exists():
        if time.monotonic() >= deadline:
            raise RuntimeError('BookmarkBridge did not start pairing with Chrome within 10 seconds.')
        time.sleep(0.05)
    launch = json.loads(chrome_launch_file.read_text())
    token = urllib.parse.parse_qs(urllib.parse.urlsplit(launch['url']).query)['token'][0]
    response = deliver(app, {'type': 'pair', 'pairingToken': token}, 'the pairing token')
    if not response['accepted']:
        raise RuntimeError(f'BookmarkBridge rejected the pairing: {response.get("error")}')


def send_chrome(app, source, kind):
    """Sends the tree in `source` through the Native Host inside the app.
    The resender and the chrome subcommand both send and record, so one waits for the other.
    The tree is read only after the lock, so a resend that waited never sends a tree older than the one just sent."""
    with open(home / 'chrome.lock', 'w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        tree = json.loads(pathlib.Path(source).read_text())
        response = deliver(app, {'type': kind, 'payload': {'nodes': tree}}, 'the Chrome tree')
        write_json(chrome_file, tree)
        write_json(last_send_file, {'at': int(time.time()), 'type': kind, 'accepted': response['accepted']})
        return response


if command == 'start':
    app = pathlib.Path(arguments[0]).resolve()
    executable = app / 'Contents/MacOS/BookmarkBridge'
    if not executable.exists() or not (app / 'Contents/MacOS/BookmarkBridgeNativeHost').exists():
        fail(f'{app} is not a built BookmarkBridge.app with BookmarkBridgeNativeHost inside it.')
    if subprocess.run(['pgrep', '-x', 'BookmarkBridge'], capture_output=True).returncode == 0:
        fail('BookmarkBridge is running. Quit it from its menu before starting the verification instance.')
    if os.path.lexists(home):
        fail(f'{home} is left from an earlier verification. Run scripts/verify-app.sh stop first.')
    home.mkdir(mode=0o700)
    state = {'app': str(app), 'executable': str(executable)}
    try:
        shutil.copyfile(repository / 'macos/Tests/Fixtures/verify-safari-baseline.plist', safari_file)
        write_chrome_profile()
        subprocess.run(['defaults', 'delete', defaults_suite], capture_output=True)
        state['startedAt'] = int(time.time())
        process = subprocess.Popen([str(executable)], start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                   env=dict(os.environ, BOOKMARKBRIDGE_HOME=str(home), BOOKMARKBRIDGE_SAFARI_BOOKMARKS=str(safari_file),
                                            # Calculator stands in for Safari, so starting and quitting it never touches the person's Safari.
                                            BOOKMARKBRIDGE_SAFARI_APP='com.apple.calculator'))
        state['pid'] = process.pid
        write_json(instance_file, state)
        deadline = time.monotonic() + 10
        while not (home / 'bridge.sock').exists():
            if process.poll() is not None or time.monotonic() >= deadline:
                raise RuntimeError('BookmarkBridge did not open its socket within 10 seconds.')
            time.sleep(0.05)
        pair(app)
        response = send_chrome(app, repository / 'macos/Tests/Fixtures/verify-chrome-baseline.json', 'snapshot')
        if not response['accepted']:
            raise RuntimeError(f'BookmarkBridge rejected the baseline Chrome tree: {response.get("error")}')
        resender = subprocess.Popen([script, 'resend'], start_new_session=True, stdin=subprocess.DEVNULL,
                                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        state['resenderPid'] = resender.pid
        write_json(instance_file, state)
        deadline = time.monotonic() + 10
        while None in observations().values():
            if process.poll() is not None or time.monotonic() >= deadline:
                raise RuntimeError('BookmarkBridge did not save both reads within 10 seconds.')
            time.sleep(0.05)
    except Exception as error:
        subprocess.run([script, 'stop'], capture_output=True)
        fail(f'Could not start the verification instance: {error}')
    emit({'home': str(home), 'pid': state['pid'], 'safariFile': str(safari_file), 'safariSHA256': sha256(safari_file),
          'defaultsSuite': defaults_suite, 'observations': observations()})
elif command == 'safari':
    instance()
    partial = home / 'Bookmarks.plist.partial'
    shutil.copyfile(arguments[0], partial)
    partial.replace(safari_file)
    emit({'safariFile': str(safari_file), 'safariSHA256': sha256(safari_file)})
elif command == 'chrome':
    emit(send_chrome(instance()['app'], arguments[0], 'applyPoll' if arguments[1:] == ['--poll'] else 'snapshot'))
elif command == 'status':
    if not own_home() or not instance_file.exists():
        emit({'running': False})
        sys.exit(0)
    state = json.loads(instance_file.read_text())
    emit({'running': command_line(state['pid']) == state['executable'], 'pid': state['pid'], 'home': str(home),
          'safariFile': str(safari_file), 'safariSHA256': sha256(safari_file), 'defaultsSuite': defaults_suite,
          'startedAt': state['startedAt'], 'observations': observations(),
          'lastChromeSend': json.loads(last_send_file.read_text()) if last_send_file.exists() else None})
elif command == 'stop':
    state = json.loads(instance_file.read_text()) if own_home() and instance_file.exists() else {}
    # A recorded ID is stopped only while it still belongs to what start launched.
    for pid, expected, kill in [(state.get('resenderPid'), f'{script} {repository} resend', os.killpg),
                                (state.get('pid'), state.get('executable'), os.kill)]:
        if pid is None or command_line(pid) is None or expected not in command_line(pid):
            continue
        kill(pid, signal.SIGTERM)
        deadline = time.monotonic() + 5
        while alive(pid) and time.monotonic() < deadline:
            time.sleep(0.05)
        if alive(pid):
            kill(pid, signal.SIGKILL)
            while alive(pid):
                time.sleep(0.05)
    shutil.rmtree(home, ignore_errors=True)
    # Only this storage's settings: other test setups with BOOKMARKBRIDGE_HOME use domains of their own.
    subprocess.run(['defaults', 'delete', defaults_suite], capture_output=True)
    emit({'stopped': True})
elif command == 'resend':
    # Keeps the Chrome read from going stale, as the extension does. A read never advances an approved sync.
    state = instance()
    while True:
        for _ in range(60):
            if not home.exists() or not alive(state['pid']):
                sys.exit(0)
            time.sleep(1)
        try:
            send_chrome(state['app'], chrome_file, 'snapshot')
        except (OSError, RuntimeError, ValueError, KeyError, subprocess.SubprocessError):
            # The instance may be stopping; the checks above end the loop once it is gone.
            continue
PY
