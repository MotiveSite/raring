#!/usr/bin/env python3
"""Run only the checked-in Personal Key fixture, using invented inputs.

nix develop .#watch -c scripts/heavy --memory-gb 3 \
    python3 scripts/watch-personal-key-check.py EVIDENCE_DIR

The default native watch walk retains cropped frames and sanitized results.
With --validation, cases.json lists the ordered validation phases. Each phase builds the same app
identity and basename with a new PersonalKeyInput.phase, runs in its own network
namespace and display, and may inspect or restore the same case's private drive.
A phase declares logicalPosts, ordered loopback posts, settings (empty,
capture, or residue), and the expected accepted key (or none). A capture uses
SDK-written bytes; restore replays those bytes with both simulator processes
stopped. Exit phases emit KEYCHECK done and KEYCHECK stopped; abrupt phases
emit KEYCHECK checkpoint and wait to be killed. KEYCHECK post records each
logical validation POST. Only fixed markers and summarized counts become evidence.
"""

import argparse
import contextlib
from datetime import date, timedelta
import http.server
import importlib.util
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import selectors
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import threading
import time
import types
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / 'watch/raring-app'
FIXTURE = APP / 'tests/personal-key'
DEVICE = 'fenix9prosolar47mm'
BASENAME = 'PERSONAL-KEY-CHECK'
ENTRY = 'PersonalKeyCheck'
FIXTURE_UUID = 'fdc0ab6d118c4d4ca72a6eec7a19766e'
PROPERTY = 'personalKeySubmission'
TOKEN_PATH = '/personalapitoken-service/personal-api/personal-api-key/token'
NAMESPACE = 'http://www.garmin.com/xml/connectiq'
FIXTURE_SYMBOLS = (BASENAME, ENTRY, FIXTURE_UUID, 'PersonalKeyInput', 'tests/personal-key', 'KEYCHECK',
                   'KeyScenarios', 'KeyCheckPort', 'KeyCheckTransport', 'KeyWalk', 'KEYWALK')
LABEL = re.compile(r'[a-z][a-z0-9-]{0,63}\Z')
LIFECYCLE = {'glance-start', 'glance-stop', 'service-start', 'service-stop'}
MARKERS = {b'ready', b'post', b'done', b'stopped', b'checkpoint', b'launch-due', b'opening-continuation'} | {
    marker.encode() for marker in LIFECYCLE}
KEY_NAMES = {'oldKey', 'candidate', 'boundaryKey', 'additionalKey'}
LAB_KEY = r'42-lab-_~\.Z-[0-9a-f]{%d}'
REPLIES = {'ok': 200, 'malformed': 200, 'rejected': 401,
           'forbidden': 403, 'throttled': 429, 'server-error': 500, 'redirect': 302}
FAILURE = re.compile(br'Error:|Watchdog Tripped|Out of Memory|Unhandled Exception', re.I)


class Failure(Exception):
    """A fixed message without output from the simulator or the fixture."""


def require(condition, message):
    if not condition:
        raise Failure(message)


def contains(data, value):
    return any(value.encode(encoding) in data for encoding in ('utf-8', 'utf-16le', 'utf-16be'))


def package_exclusion(package):
    debug = package.with_suffix('.prg.debug.xml')
    require(package.is_file() and package.stat().st_size and debug.is_file() and debug.stat().st_size,
            'missing package or compiler fixture-exclusion evidence')
    for path in (package, debug):
        data = path.read_bytes()
        require(bytes.fromhex(FIXTURE_UUID) not in data and
                not any(contains(data, marker) for marker in FIXTURE_SYMBOLS),
                f'{package.name} contains Personal Key fixture code or resources')


def invent():
    def key(size=18):
        # Random last characters, so the last four tell the keys apart.
        return '42-lab-_~.Z-' + secrets.token_hex(size)

    # The boundary key is 264 characters, the longest the field takes.
    return {'oldKey': key(), 'candidate': key(), 'additionalKey': key(), 'boundaryKey': key(126),
            'token': '.'.join('lab' + secrets.token_hex(8) for _ in range(3))}


def secrets_in(data, values):
    # The SDK can overwrite the active record without truncating its old tail.
    # Scan overlapping random fragments as well as whole values.
    random_parts = [values[name][12:] for name in KEY_NAMES]
    random_parts += [segment[3:] for segment in values['token'].split('.')]
    for part in random_parts:
        if any(contains(data, part[i:i + 12]) for i in range(len(part) - 11)):
            return True
    return False


def checked(path, root, *, exists=True):
    require(path.is_relative_to(root) and path.resolve() == path,
            'scratch path escaped its private directory')
    if exists or path.exists():
        info = path.stat()
        require(info.st_uid == os.getuid() and (path.is_dir() or
                (stat.S_ISREG(info.st_mode) and info.st_nlink == 1)), 'unsafe scratch path')
    return path


def private_dir(path):
    require(checked(path, path).is_dir() and path.stat().st_mode & 0o077 == 0,
            'expected a private directory')
    return path


@contextlib.contextmanager
def process(args, *, env=None, cwd=None, stdout=subprocess.DEVNULL):
    with subprocess.Popen(args, env=env, cwd=cwd, stdout=stdout, stderr=subprocess.STDOUT,
                          stdin=subprocess.DEVNULL, start_new_session=True) as child:
        try:
            yield child
        finally:
            # The SDK FHS wrapper and its children share this new process group.
            try:
                os.killpg(child.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            child.wait()


def run(args, *, timeout=20, env=None, cwd=None, stdout=subprocess.DEVNULL, message):
    with process(args, env=env, cwd=cwd, stdout=stdout) as child:
        require(child.wait(timeout=timeout) == 0, message)


def ip_json(*args):
    return json.loads(subprocess.check_output(['ip', '-j', *args], stderr=subprocess.DEVNULL, timeout=10))


def assert_network(outside):
    require(os.stat('/proc/self/ns/net').st_ino != outside, 'network namespace not private')
    interfaces = ip_json('address', 'show')
    addresses = {a['local'] for scope in interfaces for a in scope['addr_info']}
    require(len(interfaces) == 1 and interfaces[0]['ifname'] == 'lo' and
            {'UP', 'LOOPBACK'} <= set(interfaces[0]['flags']) and
            {'127.0.0.1'} <= addresses <= {'127.0.0.1', '::1'},
            'network namespace is not loopback-only')
    for family in ('-4', '-6'):
        for entry in ip_json(family, 'route', 'show', 'table', 'all'):
            destination = entry.get('dst', 'default')
            # Linux installs an IPv4 broadcast route for the loopback subnet.
            require(entry.get('dev') == 'lo' and 'gateway' not in entry and destination != 'default'
                    and ipaddress.ip_network(destination, strict=False).network_address.is_loopback,
                    'network namespace has a non-loopback route')


def assert_display(root):
    require(re.fullmatch(r':[0-9]+', os.environ.get('DISPLAY', '')),
            'private display missing')
    auth = checked(Path(os.environ['XAUTHORITY']), root)
    require(auth.is_file() and auth.stat().st_size and auth.stat().st_mode & 0o077 == 0,
            'private display authorization missing')
    run(['xdotool', 'getdisplaygeometry'], message='private display unavailable')


def profile(root, walk=False):
    home = root / 'home'
    temp = root / 'tmp'
    runtime = root / 'runtime'
    for path in (home, temp, runtime, root / 'cache', root / 'config', root / 'share', root / 'state'):
        path.mkdir(mode=0o700)
    garmin = home / '.Garmin/ConnectIQ'
    garmin.mkdir(parents=True)
    # Copy device definitions, not the SDK manager settings, profiles or keys.
    definition = Path.home() / '.Garmin/ConnectIQ/Devices' / DEVICE
    require(definition.is_dir() and not definition.is_symlink() and
            not any(p.is_symlink() for p in definition.rglob('*')),
            'pinned device definition missing or contains links')
    shutil.copytree(definition, garmin / 'Devices' / DEVICE)
    if walk:
        # Vector fonts are SDK inputs too; the native Dashboard needs them to draw.
        source = definition.parents[1] / 'Fonts'
        fonts = garmin / 'Fonts'
        fonts.mkdir()
        config = json.loads((definition / 'simulator.json').read_text())
        names = {font['filename'] for group in config['fonts'] for font in group['fonts']}
        for name in names:
            require(re.fullmatch(r'[a-zA-Z0-9_-]+', name), 'unexpected SDK font name')
            for suffix in ('.ttf', '.md5'):
                font = source / (name + suffix)
                require(font.resolve() == font and font.is_file(), 'missing pinned SDK device font')
                shutil.copyfile(font, fonts / font.name)
    (garmin / 'simulator.ini').write_text('UseHttpsRequirements=0\n')
    key = root / 'developer.der'
    env = {'PATH': os.environ['PATH'], 'HOME': str(home), 'TMPDIR': str(temp),
           'XDG_CACHE_HOME': str(root / 'cache'), 'XDG_CONFIG_HOME': str(root / 'config'),
           'XDG_DATA_HOME': str(root / 'share'), 'XDG_STATE_HOME': str(root / 'state'),
           'XDG_RUNTIME_DIR': str(runtime), 'CIQ_DEVELOPER_KEY': str(key),
           'TZ': 'UTC', 'LC_ALL': 'C.UTF-8', 'PYTHONDONTWRITEBYTECODE': '1',
           'DBUS_SESSION_BUS_ADDRESS': 'disabled:', 'DBUS_SYSTEM_BUS_ADDRESS': 'disabled:',
           'GIO_USE_VFS': 'local', 'XDG_SESSION_TYPE': 'x11'}
    run(['openssl', 'genrsa', '-out', str(root / 'developer.pem'), '4096'], env=env,
        message='disposable signing key generation failed')
    run(['openssl', 'pkcs8', '-topk8', '-inform', 'PEM', '-outform', 'DER', '-nocrypt',
         '-in', str(root / 'developer.pem'), '-out', str(key)], env=env,
        message='disposable signing key conversion failed')
    (root / 'developer.pem').unlink()
    return env


class TokenServer(http.server.HTTPServer):
    def __init__(self, phase, values):
        self.expected = phase['posts']
        self.walk = phase.get('walk')
        self.values = values
        self.posts = 0
        self.gets = []
        self.unexpected = 0
        self.post_received = threading.Event()
        self.reply_ready = threading.Event()
        if self.walk is None:
            self.reply_ready.set()
        super().__init__(('127.0.0.1', 0), TokenHandler)

    def get_request(self):
        connection, addr = super().get_request()
        connection.settimeout(5)
        return connection, addr

    def handle_error(self, *_):
        self.unexpected += 1


class TokenHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def send_error(self, code, *_args, **_kwargs):
        self.server.unexpected += 1
        self.reply(code, b'')

    def reply(self, code, body, redirect=False, content_type='text/plain'):
        self.send_response(code)
        self.send_header('Content-Type', content_type)
        self.send_header('Content-Length', str(len(body)))
        if redirect:
            self.send_header('Location', '/unexpected-redirect')
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        server = self.server
        if self.path != TOKEN_PATH or server.posts >= len(server.expected):
            return self.send_error(404)
        expected = server.expected[server.posts]
        if self.headers.get_all('Authorization') != ['ApiKey ' + server.values[expected['key']]]:
            return self.send_error(401)
        if self.headers.get_all('Transfer-Encoding') or self.headers.get_all('Content-Length') not in (None, ['0']):
            return self.send_error(400)
        reply = expected['reply']
        body = server.values['token'].encode() if reply == 'ok' else b''
        if reply == 'malformed':
            body = b'not-a-token'
        server.posts += 1
        server.post_received.set()
        if not server.reply_ready.wait(55):
            return self.send_error(504)
        try:
            self.reply(REPLIES[reply], body, redirect=reply == 'redirect')
        except (BrokenPipeError, ConnectionResetError):
            if not server.walk or server.walk['opening'] != 'close':
                raise

    def do_GET(self):
        server = self.server
        expected = ordinary_wire(server.walk) if server.walk else []
        if len(server.gets) >= len(expected):
            return self.send_error(404)
        label, path, code, body = expected[len(server.gets)]
        if self.path != path or self.headers.get_all('Authorization') != ['Bearer ' + server.values['token']]:
            return self.send_error(404)
        server.gets.append(label)
        self.reply(code, body, content_type='application/json')


def ordinary_wire(walk):
    today = date(2026, 12, 16)
    yesterday = today - timedelta(days=1)
    def days(day):
        return [
            (f'/sleep-service/sleep/dailySleepSummariesByDate?startDate={day}&endDate={day}', 200, b'[]'),
            (f'/hrv-service/hrv/daily/{day}/{day}', 200, b'{"hrvSummaries":[]}'),
        ]
    routes = {
        'history-read': [(f'/sleep-service/sleep/dailySleepSummariesByDate?startDate={today - timedelta(days=59)}'
                          f'&endDate={today - timedelta(days=55)}', 500, b'{}')],
        # Opening checks both of today's inputs before deciding whether to catch up yesterday.
        # Sync now reads the recent weights after the nights.
        'sync-read': days(today) + days(yesterday) + [(
            f'/weight-service/weight/range/{today - timedelta(days=14)}/{today}?includeAll=false',
            200, b'{"dailyWeightSummaries":[]}')],
        'opening-read': days(today),
    }
    return [(label, *request) for label in walk['ordinary'] for request in routes[label]]


def assert_fixture_manifest(fixture):
    manifest = fixture / 'manifest.xml'
    parser = ElementTree.parse(manifest)
    app = parser.find(f'{{{NAMESPACE}}}application')
    production = [ElementTree.parse(path).find(f'{{{NAMESPACE}}}application').get('id')
                  for path in (APP / 'manifest.xml', ROOT / 'watch/raring-face/manifest.xml')]
    require(app is not None and app.get('entry') == ENTRY and app.get('type') == 'watch-app' and
            app.get('id') == FIXTURE_UUID and FIXTURE_UUID not in production,
            'fixture must have its own application identity')
    resources = [ElementTree.parse(APP / 'resources/settings/settings.xml').getroot()]
    properties = [node for tree in resources for node in tree.iter('property')]
    settings = [node for tree in resources for node in tree.iter('setting')]
    # The sideload file still supplies property 0; all other settings are help text.
    require(properties[0].get('id') == PROPERTY and properties[0].get('type') == 'string' and
            properties[0].text in ('', None), 'product must declare the empty key property first')
    editable = [setting for setting in settings if setting.find('settingConfig').get('readonly') != 'true']
    require(len(editable) == 1 and editable[0].get('propertyKey') == '@Properties.' + PROPERTY,
            'product must declare one writable setting')
    field = editable[0].find('settingConfig')
    require(field.get('type') == 'password' and field.get('maxLength') == '265',
            'product must declare one bounded password field')
    return manifest


def walk_module():
    path = ROOT / 'scripts/watch-personal-key-walk.py'
    spec = importlib.util.spec_from_file_location('personal_key_walk', path)
    walk = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(walk)
    return walk


def replace_host(path, old, new):
    source = path.read_text()
    require(source.count(old) == 1, 'production walk hook changed')
    path.write_text(source.replace(old, new))


def walk_source(directory, manifest, walk):
    source = directory / 'source'
    shutil.copytree(APP / 'source', source, dirs_exist_ok=True)
    # The simulator raises onAppInstall on every launch; keep that background turn out of the key walk.
    replace_host(source / 'RaringApp.mc', 'function onAppInstall()', 'function wasInstalled()')
    replace_host(source / 'RaringApp.mc', 'function onAppUpdate() as Void { onAppInstall(); }',
                 'function wasUpdated() as Void { wasInstalled(); }')
    replace_host(source / 'Menu.mc', 'function garmin() { return PersonalAppHost.openAccount(_menu); }',
                 'function garmin() { return KeyWalk.current.openAccount(); }')
    replace_host(source / 'MainView.mc', '        PersonalAppHost.opening(t);',
                 '        KeyWalk.current.arbitrate();')
    scratch_manifest = directory / 'manifest.xml'
    tree = ElementTree.parse(manifest)
    tree.find(f'{{{NAMESPACE}}}application').set('entry', 'KeyWalkApp')
    ElementTree.register_namespace('iq', NAMESPACE)
    tree.write(scratch_manifest, encoding='unicode')
    fields = {key: walk[key] for key in ('seed', 'delivery', 'result', 'busy', 'opening', 'closedFile')}
    fields['accepted'] = walk['accepted']
    control = directory / 'KeyWalkInput.mc'
    control.write_text('module KeyWalkInput {\n' + '\n'.join(
        f'    const {key} = {json.dumps(value)};' for key, value in fields.items()) + '\n}\n')
    return source, scratch_manifest, control


def build(directory, fixture, values, phase, port):
    manifest = assert_fixture_manifest(fixture)
    fields = {**values, 'phase': phase['phase'], 'baseUrl': f'http://127.0.0.1:{port}'}
    lines = [f'    const {name} = {json.dumps(value)};' for name, value in fields.items()]
    generated = directory / 'PersonalKeyInput.mc'
    generated.write_text('(:glance :background)\nmodule PersonalKeyInput {\n' + '\n'.join(lines) + '\n}\n')
    info = directory / 'BuildInfo.mc'
    info.write_text('import Toybox.Lang;\n(:glance :background) const BUILD_ID = "personal-key-check";\n'
                    '(:glance :background) var DEMO as Dictionary or Null = null;\n')
    files = [fixture / name for name in ('PersonalKeyCheck.mc', 'KeyScenarios.mc')]
    source = APP / 'source'
    if phase.get('walk'):
        walk = {**phase['walk'], 'accepted': phase['accepted']}
        source, manifest, control = walk_source(directory, manifest, walk)
        files += [control, *sorted(fixture.glob('KeyWalk*.mc'))]
    paths = (source, ROOT / 'watch/shared', info, generated, *files)
    jungle = directory / 'check.jungle'
    excluded = 'glanceView'
    if phase['phase'] != 'passive-lifecycle':
        excluded += ';keyCheckGlance'
    jungle.write_text(f'project.manifest = {manifest}\n'
                      f'base.resourcePath = {APP}/resources;{fixture}/resources\n'
                      f'base.sourcePath = {";".join(map(str, paths))}\n'
                      f'base.excludeAnnotations = {excluded}\n'
                      f'{DEVICE}.excludeAnnotations = $(base.excludeAnnotations);multilineBedtimeReminder\n')
    prg = directory / f'{BASENAME}.prg'
    with tempfile.TemporaryFile() as diagnostics:
        try:
            run(['monkeyc', '-f', str(jungle), '-d', DEVICE, '-y', os.environ['CIQ_DEVELOPER_KEY'],
                 '-o', str(prg), '-O', '3z'], timeout=90, cwd=directory, stdout=diagnostics,
                message='fixture compilation failed')
        except Failure:
            diagnostics.seek(0)
            for row in diagnostics.read().splitlines():
                error = re.search(rb'\b(KeyWalk\w*|KeyView|KeyFlow|Menu|MainView)\.mc:(\d+(?:,\d+)?): ([\x20-\x7e]{1,160})$', row)
                if b'ERROR' in row and error and not secrets_in(error[0], values):
                    raise Failure('compiler: ' + error[0].decode('ascii')) from None
            raise
    return prg


def wait_for_listener(sim):
    deadline = time.monotonic() + 120
    while time.monotonic() < deadline and sim.poll() is None:
        sockets = subprocess.check_output(['ss', '-H', '-ltn', 'sport', '=', ':1234'], timeout=5)
        if sockets:
            return
        # There is no SDK readiness event until its transport starts listening.
        threading.Event().wait(0.05)
    if sim.poll() is not None:
        raise SimulatorNotStarted()
    raise Failure('simulator transport did not start')


def simulator_window():
    windows = subprocess.check_output(['xdotool', 'search', '--onlyvisible', '--name', '^CIQ Simulator'],
                                      text=True, timeout=5).split()
    require(len(windows) == 1, 'fixture simulator window not found')
    return windows[0]


def close_app():
    # File → Kill App runs onStop without sending Back to the current view.
    window = simulator_window()
    for x, y in (('20', '12'), ('75', '62')):
        run(['xdotool', 'mousemove', '--window', window, x, y, 'click', '1'],
            message='fixture did not close')


def simulator_markers(prg, phase, settled, driver=None, simulator_env=None):
    expected = {'kill': b'checkpoint', 'exit': b'stopped'}[phase['stop']]
    # The simulator sometimes exits silently while starting, before the app is
    # loaded; nothing has run then, so only that start is attempted again.
    for attempt in range(3):
        try:
            return run_simulator(prg, phase, expected, settled, driver, simulator_env)
        except SimulatorNotStarted:
            continue
    raise Failure('simulator exited before its transport started')


class SimulatorNotStarted(Exception):
    pass


def run_simulator(prg, phase, expected, settled, driver, simulator_env):
    with process(['simulator'], cwd=prg.parent, env=simulator_env) as sim:
        wait_for_listener(sim)
        with process(['monkeydo', str(prg), DEVICE], cwd=prg.parent, stdout=subprocess.PIPE) as app:
            with selectors.DefaultSelector() as select:
                select.register(app.stdout, selectors.EVENT_READ)
                deadline = time.monotonic() + 60
                lines = []
                pending = b''
                while True:
                    remaining = deadline - time.monotonic()
                    require(remaining > 0 and select.select(remaining), 'fixture observation timed out')
                    chunk = os.read(app.stdout.fileno(), 8192)
                    if not chunk:
                        require(expected == b'stopped' and app.wait(timeout=5) == 0,
                                'fixture stopped before its terminal marker')
                        break
                    pending += chunk
                    require(len(pending) <= 32768, 'overlong fixture output')
                    while b'\n' in pending:
                        line, pending = pending.split(b'\n', 1)
                        line = line.rstrip(b'\r')
                        label = re.fullmatch(rb'(?:Background: )?Key assertion: ([a-z0-9 ,\'/-]{1,90})', line)
                        if label:
                            # A fixed fixture label, never a value.
                            raise Failure('assertion: ' + label.group(1).decode('ascii'))
                        require(not FAILURE.search(line), 'simulator reported an error')
                        foreground = not line.startswith(b'Background: ')
                        marker = line.removeprefix(b'Background: ')
                        if marker.startswith(b'KEYWALK '):
                            observation = marker.removeprefix(b'KEYWALK ').decode('ascii')
                            require(driver is not None and LABEL.fullmatch(observation), 'unexpected walk event')
                            driver.event(observation)
                        if marker.startswith(b'KEYCHECK '):
                            marker = marker.removeprefix(b'KEYCHECK ')
                            require(marker in MARKERS, 'fixture sent a failure or unknown marker')
                            if foreground or marker != b'stopped':
                                lines.append(marker)
                            if marker == b'glance-start':
                                require(phase['phase'] == 'passive-lifecycle' and lines.count(marker) == 1,
                                        'unexpected glance or service lifecycle')
                                close_app()
                        require(len(lines) <= 256, 'too many fixture markers')
                    if expected == b'checkpoint' and expected in lines:
                        # Kill the simulator, not its client: detaching monkeydo first
                        # can let the app close normally and write its setting.
                        os.killpg(sim.pid, signal.SIGKILL)
                        sim.wait(timeout=5)
                        break
                other_terminal = b'stopped' if expected == b'checkpoint' else b'checkpoint'
                terminal = (lines and lines[-1] == expected and lines.count(expected) == 1 and
                            other_terminal not in lines and lines.count(b'done') == int(expected == b'stopped'))
                if driver is not None and not terminal:
                    last = driver.observed[-1] if driver.observed else 'boot'
                    raise Failure('walk stopped after ' + last)
                require(terminal, 'invalid fixture terminal sequence')
                require(lines.count(b'post') == phase['logicalPosts'], 'unexpected logical POST count')
                if driver is not None:
                    driver.finished()
                markers = [line.decode('ascii') for line in lines]
                if expected == b'stopped':
                    # The simulator writes storage after the app has stopped; killing
                    # it first can drop the last writes. Wait for the stored state.
                    deadline = time.monotonic() + 30
                    while not settled():
                        require(time.monotonic() < deadline, 'fixture storage was not written')
                        threading.Event().wait(0.05)
                require([m for m in markers if m in LIFECYCLE] == phase.get('lifecycle', []),
                        'unexpected glance or service lifecycle')
                return markers


def store_path(root, suffix):
    # SDK 9.3.0 places its virtual drive under TMPDIR and names stores by PRG.
    temp = private_dir(root / 'tmp')
    folder = 'SETTINGS' if suffix == 'SET' else 'DATA'
    path = checked(temp / 'com.garmin.connectiq/GARMIN/APPS' / folder / f'{BASENAME}.{suffix}',
                   temp, exists=False)
    if path.exists():
        return checked(path, temp)
    return None


def setting_value(data):
    if not data:
        return b''
    # SDK 9.3.0 .SET: length-delimited name/string pairs followed by metadata.
    # Bytes beyond those active records may still contain a previous value.
    end = 8 + int.from_bytes(data[4:8], 'big')
    error = 'unknown fixture settings file format'
    require(data[:4] == bytes.fromhex('abcdabcd') and data[end:end + 4] == bytes.fromhex('da7ada7a') and
            end + 8 + int.from_bytes(data[end + 4:end + 8], 'big') <= len(data), error)
    pairs = {}
    pos = 8
    while pos < end:
        pair = []
        for _ in range(2):
            size = int.from_bytes(data[pos:pos + 2], 'big')
            pos += 2
            require(size > 0 and pos + size <= end and data[pos + size - 1] == 0, error)
            pair.append(data[pos:pos + size - 1])
            pos += size
        key, value = pair
        require(key not in pairs, error)
        pairs[key] = value
    require(PROPERTY.encode() in pairs, error)
    return pairs[PROPERTY.encode()]


def stores_written(root, phase, values):
    accepted = phase['accepted']
    # A walk that closes on the phone screen is followed by a closed delivery,
    # which needs the settings file the simulator writes at stop.
    waiting = phase.get('walk', {}).get('delivery') == 'wait'
    if waiting and store_path(root, 'SET') is None:
        return False
    if accepted == 'none':
        return True
    path = store_path(root, 'DAT')
    return contains(path.read_bytes() if path else b'', values[accepted])


def inspect_stores(root, phase, values):
    result = {}
    settings = store_path(root, 'SET')
    stored_setting = settings.read_bytes() if settings else b''
    value = setting_value(stored_setting)
    if phase.get('settings') in ('capture', 'residue'):
        key = values[phase.get('settingsKey', 'candidate')]
        require(value == key.encode(), 'serialized invented submission not found')
        require(not secrets_in(stored_setting.replace(value, b'', 1), values),
                'extra invented credential or token in fixture settings')
        if phase['settings'] == 'capture':
            with checked(root / 'seed.set', root, exists=False).open('xb') as snapshot:
                snapshot.write(stored_setting)
        result['settings'] = phase['settings']
    else:
        require(not value, 'fixture setting was not cleared')
        result['settings'] = 'empty-with-residue' if secrets_in(stored_setting, values) else 'empty'
    dat = store_path(root, 'DAT')
    data = dat.read_bytes() if dat else b''
    if phase['stop'] == 'exit' and phase.get('walk', {}).get('ordinary'):
        # The walk asserts the live bearer slot is empty at stop. The SDK can
        # keep deleted value bytes in its object file, as it does for settings.
        result['bearer_file_residue'] = contains(data, values['token'])
        for encoding in ('utf-8', 'utf-16le', 'utf-16be'):
            data = data.replace(values['token'].encode(encoding), b'')
    for ext in ('IDX', 'IMT'):
        path = store_path(root, ext)
        if path:
            data += b'\0' + path.read_bytes()
    accepted = phase['accepted']
    if accepted != 'none':
        encodings = [values[accepted].encode(encoding) for encoding in ('utf-8', 'utf-16le', 'utf-16be')]
        require(sum(data.count(encoded) for encoded in encodings) == 1,
                'expected exactly one accepted key in fixture storage')
        data = data.replace(next(encoded for encoded in encodings if encoded in data), b'', 1)
    require(not secrets_in(data, values), 'extra invented credential or token in fixture storage')
    result['accepted'] = accepted
    return result


def key_settings():
    """The settings script's own code, loaded without writing bytecode beside it."""
    path = ROOT / 'scripts/personal-key-settings'
    module = types.ModuleType('personal_key_settings')
    exec(compile(path.read_text(), str(path), 'exec'), module.__dict__)
    return module


def closed_settings(root, values, kind):
    """The settings file for one closed delivery and the value it must read back as.

    A file the script accepts (a new key, or the key already in use) is made by
    running scripts/personal-key-settings itself. An
    over-limit key is a value the script won't write, so it uses its
    serializer, after checking that it would refuse it.
    """
    script = ROOT / 'scripts/personal-key-settings'
    settings = key_settings()
    if kind in ('correct', 'same'):
        key = values['oldKey' if kind == 'same' else 'candidate']
        target = checked(root / 'delivery.SET', root, exists=False)
        done = subprocess.run([sys.executable, '-B', str(script), str(target)], input=f'{key}\n',
                              capture_output=True, text=True, timeout=30)
        require(done.returncode == 0 and key not in done.stdout + done.stderr,
                'settings script failed')
        data = checked(target, root).read_bytes()
        target.unlink()
        return data, key
    value = {'over-limit': values['candidate'].ljust(settings.FIELD_LIMIT, 'x')}[kind]
    require(settings.submission(value)[0] is None, 'settings script would accept a refused value')
    return settings.serialize(value), value


def save_while_closed(root, values, kind='correct'):
    target = store_path(root, 'SET')
    require(target is not None, 'fixture settings target missing')
    require(setting_value(target.read_bytes()) == b'', 'closed delivery requires an empty property')
    data, expected = closed_settings(root, values, kind)
    require(setting_value(data) == expected.encode(), 'closed delivery did not read back')
    target.write_bytes(data)


def phase_worker():
    root = private_dir(Path.cwd())
    outside = int(os.environ.pop('PERSONAL_KEY_PARENT_NET'))
    assert_network(outside)
    assert_display(root)
    require(Path.home() == private_dir(root / 'home') and Path(os.environ['TMPDIR']) == private_dir(root / 'tmp')
            and Path(os.environ['CIQ_DEVELOPER_KEY']) == checked(root / 'developer.der', root),
            'private simulator profile missing')
    cache = private_dir(root / 'cache')
    require(Path(os.environ['XDG_CACHE_HOME']) == cache, 'private SDK cache missing')
    sdk = Path(subprocess.check_output(['ciq-sdk-home'], text=True, stderr=subprocess.DEVNULL,
                                       timeout=30).strip())
    require(checked(sdk, cache).is_dir(), 'private SDK copy missing')
    phase, values = json.loads(checked(root / 'control.json', root).read_bytes())
    require(set(values) == KEY_NAMES | {'token'} and
            all(re.fullmatch(LAB_KEY % 36, values[name]) for name in KEY_NAMES - {'boundaryKey'}) and
            re.fullmatch(LAB_KEY % 252, values['boundaryKey']) and
            re.fullmatch(r'lab[0-9a-f]{16}(\.lab[0-9a-f]{16}){2}', values['token']),
            'fixture only accepts generated lab inputs')
    directory = root / 'build'
    directory.mkdir(mode=0o700, exist_ok=True)
    checked(directory, root)
    if phase.get('restore'):
        target = store_path(root, 'SET')
        require(target is not None, 'fixture settings target missing')
        target.write_bytes(checked(root / 'seed.set', root).read_bytes())
    walk = phase.get('walk')
    if walk and walk['closedFile']:
        save_while_closed(root, values, walk['closedFile'])
    with TokenServer(phase, values) as server:
        prg = build(directory, FIXTURE, values, phase, server.server_port)
        driver = None
        simulator_env = None
        if walk:
            module = walk_module()
            clock = os.environ.get('CIQ_FAKETIME', '')
            require(re.fullmatch(r'/nix/store/[^/]+-libfaketime-[^/]+/lib/libfaketime\.so\.1', clock)
                    and Path(clock).is_file(), 'pinned simulator clock missing')
            simulator_env = {**os.environ, 'LD_PRELOAD': clock, 'FAKETIME': '@' + module.CLOCKS[walk['theme']]}
            driver = module.WalkDriver(phase, root, server, require, run, simulator_window, close_app)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            markers = simulator_markers(prg, phase, lambda: stores_written(root, phase, values), driver, simulator_env)
        finally:
            server.reply_ready.set()
            server.shutdown()
            worker.join()
        require(server.unexpected == 0 and server.posts == len(phase['posts']), 'unexpected loopback traffic')
        if walk:
            require(server.gets == [entry[0] for entry in ordinary_wire(walk)], 'missing ordinary loopback request')
    result = {'phase': phase['phase'], 'markers': markers, 'logical_posts': phase['logicalPosts'],
              'loopback_posts': server.posts, 'unexpected_routes': server.unexpected,
              'simulator_stop': phase['stop'], **inspect_stores(root, phase, values)}
    if walk:
        result.update(walk=driver.observed, ordinary_loopback=server.gets, theme=walk['theme'],
                      delivery=walk['delivery'], closed_settings=walk['closedFile'],
                      opening_due_at_launch='launch-due' in markers,
                      opening_continuations=markers.count('opening-continuation'),
                      frames=sorted(path.name for path in driver.frames.iterdir()))
        if 'intent' in driver.observed:
            result['simulated_phone_intent'] = 'https://connect.garmin.com/app/settings/personalApiToken'
    checked(root / 'phase-result.json', root, exists=False).write_text(json.dumps(result))


def read_cases(mode):
    if mode == 'walk':
        cases = list(walk_module().cases())
    else:
        source = FIXTURE / 'cases.json'
        require(source.is_file(), 'fixture cases.json is missing')
        cases = json.loads(source.read_text()).get(mode)
    require(isinstance(cases, list) and cases, 'fixture has no cases for the requested mode')
    names = set()
    for case in cases:
        name = case['name']
        phases = case['phases']
        require(LABEL.fullmatch(name) and name not in names and phases, 'invalid or duplicate fixture case')
        require(not any(p['settings'] == 'residue' for p in phases) or phases[-1]['settings'] == 'empty',
                'interrupted settings residue must be followed by a clear check')
        names.add(name)
        for phase in phases:
            require(LABEL.fullmatch(phase['phase']) and phase['stop'] in ('exit', 'kill') and
                    phase['settings'] in ('empty', 'capture', 'residue') and
                    phase.get('settingsKey', 'candidate') in KEY_NAMES and
                    phase['accepted'] in KEY_NAMES | {'none'} and type(phase['logicalPosts']) is int and
                    0 <= phase['logicalPosts'] <= 100 and isinstance(phase['posts'], list) and
                    len(phase['posts']) <= phase['logicalPosts'] and
                    set(phase.get('lifecycle', [])) <= LIFECYCLE, 'invalid fixture phase')
            for request in phase['posts']:
                require(request['key'] in KEY_NAMES and request['reply'] in REPLIES, 'invalid loopback expectation')
    return cases


def launch_phase(root, env, phase, values):
    checked(root / 'control.json', root, exists=False).write_text(json.dumps((phase, values)))
    result = checked(root / 'phase-result.json', root, exists=False)
    result.unlink(missing_ok=True)
    runner = str(Path(__file__).resolve())
    # Xvfb also writes socket and lock names to /tmp, independently of TMPDIR.
    # Give it a private mount while preserving the case's drive between phases.
    cmd = ['unshare', '-rn', '--pid', '--fork', '--kill-child', '--mount-proc', 'bash', '-eu', '-c',
           'exec 3<"$PWD"; mount -t tmpfs -o mode=1777,nosuid,nodev,noexec tmpfs /tmp; '
           'mkdir -- "$PWD"; mount --no-canonicalize --bind /proc/self/fd/3 "$PWD"; exec 3<&-; '
           'ip link set lo up; exec unshare --map-user="$1" --map-group="$2" "${@:3}"',
           'bash', str(os.getuid()), str(os.getgid()),
           'xvfb-run', '-a', '-s', '-screen 0 1280x1024x24 -nolisten tcp',
           sys.executable, '-B', runner, '--phase-worker']
    # The worker runs in a separate PID namespace: killing its init on an outer
    # timeout also kills SDK processes that have created their own process groups.
    child_env = {**env, 'PERSONAL_KEY_PARENT_NET': str(os.stat('/proc/self/ns/net').st_ino)}
    if phase.get('walk'):
        child_env['CIQ_FAKETIME'] = os.environ.get('CIQ_FAKETIME', '')
    with process(cmd, env=child_env, cwd=root, stdout=subprocess.PIPE) as child:
        output, _ = child.communicate(timeout=200)
        status = child.returncode
    if status:
        # The worker emits only a fixed diagnostic. Never echo arbitrary child output.
        error = output.decode('ascii', errors='ignore').splitlines()
        safe = {'fixture compilation failed', 'simulator transport did not start',
                'simulator exited before its transport started',
                'fixture stopped before its terminal marker', 'fixture observation timed out',
                'simulator reported an error', 'fixture sent a failure or unknown marker',
                'invalid fixture terminal sequence', 'private SDK copy missing', 'fixture settings target missing',
                'network namespace not private', 'network namespace is not loopback-only',
                'network namespace has a non-loopback route', 'private display missing',
                'private display authorization missing', 'private display unavailable',
                'private simulator profile missing', 'private SDK cache missing',
                'scratch path escaped its private directory', 'unsafe scratch path',
                'unexpected glance or service lifecycle', 'fixture simulator window not found', 'fixture did not close',
                'fixture only accepts generated lab inputs', 'production walk hook changed', 'pinned simulator clock missing',
                'unexpected simulator window size', 'watch display did not reach the next frame',
                'walk must render the 260 pixel watch display', 'watch did not render the requested theme',
                'native watch button did not respond', 'unexpected walk event', 'walk ended before its expected observations',
                'checking did not make its loopback request',
                'closed delivery requires an empty property', 'closed delivery did not read back',
                'settings script failed', 'settings script would accept a refused value',
                'missing ordinary loopback request',
                'unexpected logical POST count', 'unexpected loopback traffic', 'fixture storage was not written',
                'serialized invented submission not found', 'unknown fixture settings file format',
                'fixture setting was not cleared', 'extra invented credential or token in fixture settings',
                'expected exactly one accepted key in fixture storage',
                'extra invented credential or token in fixture storage'}
        message = next((line for line in error if line in safe or re.fullmatch(
            r"assertion: [a-z0-9 ,'/-]{1,90}|(?:expected walk event|walk stopped after) [a-z-]+|"
            r"compiler: (?:KeyWalk\w*|KeyView|KeyFlow|Menu|MainView)\.mc:[0-9,]+: [ -~]{1,160}", line)),
                       'private phase failed before producing a sanitized result')
        raise Failure(f'{phase["phase"]}: {message}')
    data = checked(result, root).read_bytes()
    require(not secrets_in(data, values), 'fixture value found in phase result')
    return json.loads(data)


def write_evidence(directory, data, frames):
    directory = directory.absolute()
    require(not directory.is_symlink() and directory.resolve() == directory,
            'evidence directory must not use symbolic links')
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    require(not any(directory.iterdir()), 'evidence directory must be fresh')
    for path, image in frames.items():
        target = directory / path
        target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        with target.open('xb') as frame:
            frame.write(image)
    with (directory / 'summary.json').open('xb') as report:
        report.write(data)


def run_cases(out, mode, selected=None):
    require(os.environ.get('RARING_HEAVY_SLOT') not in (None, '', 'noslot'), 'run under scripts/heavy')
    require(shutil.which('ciq-sdk-home') and shutil.which('monkeydo'), 'enter the pinned watch shell')
    out = out.absolute()
    require(out.resolve() == out and (not out.exists() or (out.is_dir() and not any(out.iterdir()))),
            'evidence directory must be fresh and not use symbolic links')
    data = []
    values_used = []
    tail_phases = 0
    frames = {}
    cases = read_cases(mode)
    if selected is not None:
        cases = [case for case in cases if case['name'] == selected]
        require(cases, 'no fixture case with that name in this mode')
    for case in cases:
        values = invent()
        values_used.append(values)
        # Do not inherit a host TMPDIR, SDK cache, developer key, display, or proxy.
        with tempfile.TemporaryDirectory(prefix='raring-personal-key-', dir='/tmp') as scratch:
            root = private_dir(Path(scratch).resolve())
            env = profile(root, mode == 'walk')
            phases = [launch_phase(root, env, phase, values) for phase in case['phases']]
            for result in phases:
                for filename in result.get('frames', []):
                    require(re.fullmatch(r'[0-9]{2}-[a-z-]+\.png', filename), 'invalid walk frame name')
                    path = Path(result['phase']) / filename
                    image = checked(root / 'frames' / path, root).read_bytes()
                    require(not secrets_in(image, values), 'invented credential found in frame')
                    frames[Path(case['name']) / path] = image
        # The SDK overwrites the settings file in place, so bytes of a consumed
        # value can outlive an empty property. That is a finding about the
        # simulator file, not a pass or fail of this flow; it is reported
        # separately and keeps real entry unavailable.
        tails = sum(phase['settings'] == 'empty-with-residue' for phase in phases)
        tail_phases += tails
        data.append({'case': case['name'], 'passed': True, 'settings_file_tail_phases': tails, 'phases': phases})
        print(f'KEYCHECK pass {case["name"]}', flush=True)
    summary = (json.dumps({'mode': mode, 'passed': True, 'settings_file_tail_phases': tail_phases,
                           'real_entry_ready': False, 'cases': data}, indent=2) + '\n').encode()
    require(not any(secrets_in(summary, values) for values in values_used),
            'invented value found in retained evidence')
    write_evidence(out, summary, frames)
    print(f'KEYCHECK settings-file-tail phases {tail_phases}', flush=True)


def stop(_sig, _frame):
    raise KeyboardInterrupt


def main():
    os.umask(0o077)
    sys.dont_write_bytecode = True
    for sig in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, stop)
    if sys.argv[1:] == ['--phase-worker']:
        phase_worker()
        return
    if len(sys.argv) == 3 and sys.argv[1] == '--exclude-package':
        package_exclusion(Path(sys.argv[2]))
        return
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('evidence', type=Path)
    parser.add_argument('--validation', action='store_true')
    parser.add_argument('--case', help='run one named fixture case')
    args = parser.parse_args()
    run_cases(args.evidence, 'validation' if args.validation else 'walk', args.case)


if __name__ == '__main__':
    try:
        main()
    except Failure as error:
        print(error, file=sys.stderr)
        sys.exit(1)
    except (OSError, ValueError, TypeError, KeyError, ElementTree.ParseError, subprocess.SubprocessError):
        print('Private fixture infrastructure failed; no raw output retained.', file=sys.stderr)
        sys.exit(1)
    except KeyboardInterrupt:
        print('Private fixture run interrupted.', file=sys.stderr)
        sys.exit(130)
