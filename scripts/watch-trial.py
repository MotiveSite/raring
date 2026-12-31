#!/usr/bin/env python3
"""A real-time, stateful trial of the watch app and Raring Face in the Connect IQ simulator.

    nix develop .#watch -c scripts/watch-trial.py build ROOT
    nix develop .#watch -c scripts/watch-trial.py start ROOT [--hours 48]
    scripts/watch-trial.py status ROOT
    scripts/watch-trial.py stop ROOT

Every checkpoint is judged by scripts/watch-trial-judge.py, and `start` and `status` use its exit codes: 2
when the trial failed or its evidence is incomplete, else 1 when an app check failed, else 0.

`start` stays in the foreground as the trial's supervisor, inside scripts/watch-trial-sandbox.sh and a
memory- and CPU-capped scope. The app is installed, set up once, closed, and never opened again; Raring
Face stays up like a worn watch face, and the simulator runs the app's background service on its own
timer. The Garmin data is invented and served on the sandbox's loopback. Nothing is ever restarted: if the
simulator or a helper dies, the trial records it and ends.

ROOT/events.jsonl marks each event's source: `native` (the simulator did it unprompted), `driven` (the
supervisor fired a simulator menu action), `injected` (an input this trial made up) or `check`.
"""
import argparse
import gzip
import hashlib
import importlib
import json
import os
import re
import select
import shutil
import signal
import subprocess
import sys
import threading
import time
import traceback
from datetime import date, datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

SCRIPTS = Path(__file__).resolve().parent
REPO = SCRIPTS.parent
sys.path.insert(0, str(SCRIPTS))
garmin = importlib.import_module('watch-trial-garmin')
plan = importlib.import_module('watch-trial-plan')
store = importlib.import_module('watch-trial-store')
judge = importlib.import_module('watch-trial-judge')

DEVICE = 'fenix9prosolar47mm'
ZONE = 'America/Toronto'
# The server fault must not begin within this long of a start: setup needs the server.
SETUP_ROOM = 1800
# Long enough for the five-minute background pass: with a workout already finished, the first launch tallies it
# and leaves publishing to the next pass.
FIRST_PUBLISH = 660
ERRORS = re.compile(r'Error:|Out Of Memory|Unexpected Type|Watchdog Tripped|Stack Overflow|Symbol Not Found|'
                    r'Unhandled Exception|Too Many (Objects|Arguments)|Permission Required', re.I)


class Failure(Exception):
    pass


def require(condition, message):
    if not condition:
        raise Failure(message)


def run(command, **kwargs):
    return subprocess.run(command, check=True, **kwargs)


def exited(process, seconds):
    """Waits up to `seconds` for `process` to end: whether it did. Used between looks at a condition."""
    try:
        process.wait(seconds)
    except subprocess.TimeoutExpired:
        return False
    return True


def display_ready(xvfb):
    deadline = time.monotonic() + 30
    while subprocess.run(['xdotool', 'getmouselocation'], capture_output=True, timeout=10).returncode:
        require(not exited(xvfb, 0.2) and time.monotonic() < deadline, 'the private display did not start')


# ---------------------------------------------------------------- build (outside the sandbox)

def credentials(root):
    """A test certificate authority and server certificate in ROOT/tls, and a disposable signing key."""
    tls = root / 'tls'
    quiet = {'stdout': subprocess.DEVNULL, 'stderr': subprocess.DEVNULL}
    run(['openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '30', '-subj', '/CN=Raring trial CA',
         '-addext', 'basicConstraints=critical,CA:TRUE', '-keyout', tls / 'ca.key', '-out', tls / 'ca.pem'], **quiet)
    run(['openssl', 'req', '-newkey', 'rsa:2048', '-nodes', '-subj', f'/CN={garmin.HOST}',
         '-keyout', tls / 'server.key', '-out', tls / 'server.csr'], **quiet)
    (tls / 'server.ext').write_text(f'subjectAltName=DNS:{garmin.HOST}\nextendedKeyUsage=serverAuth\n')
    run(['openssl', 'x509', '-req', '-in', tls / 'server.csr', '-CA', tls / 'ca.pem', '-CAkey', tls / 'ca.key',
         '-CAcreateserial', '-days', '30', '-extfile', tls / 'server.ext', '-out', tls / 'server.pem'], **quiet)
    key = root / 'disposable.der'
    pem = subprocess.run(['openssl', 'genrsa', '4096'], check=True, capture_output=True).stdout
    run(['openssl', 'pkcs8', '-topk8', '-inform', 'PEM', '-outform', 'DER', '-nocrypt', '-out', key], input=pem)
    return key


def trial_plan(first):
    """What a trial that starts on `first` injects: workouts, late nights and a server fault."""
    zone = ZoneInfo(ZONE)
    work = plan.workouts(first, ZONE)

    def at(offset, hour, minute=0):
        day = first + timedelta(days=offset)
        return int(datetime(day.year, day.month, day.day, hour, minute, tzinfo=zone).timestamp())

    return {
        'zone': ZONE, 'first': str(first), 'workouts': work,
        # HRV two hours behind sleep on the second morning; both late on the third. Others at wake + 30 min.
        'arrivals': {str(first + timedelta(days=1)): {'hrv': at(1, 9)},
                     str(first + timedelta(days=2)): {'sleep': at(2, 8), 'hrv': at(2, 8)}},
        'faults': [{'from': at(0, 23, 30), 'to': at(1, 0, 40), 'status': 503}],
    }


def build(root):
    require(os.environ.get('RARING_WATCH_SHELL') == '1', 'run in the pinned watch shell')
    require(not root.exists(), f'{root} exists; a trial never reuses one')
    for name in ('tls', 'prg', 'src/watch'):
        (root / name).mkdir(parents=True)
    root.chmod(0o700)
    key = credentials(root)

    first = datetime.now(ZoneInfo(ZONE)).date()
    scenario = trial_plan(first)
    work = scenario['workouts']
    (root / 'plan.json').write_text(json.dumps(scenario, indent=1))

    revision = subprocess.check_output(['git', '-C', REPO, 'rev-parse', 'HEAD'], text=True).strip()
    changed = subprocess.check_output(['git', '-C', REPO, 'status', '--porcelain', '--', 'watch'], text=True)
    require(not changed, 'watch/ has uncommitted changes; the trial names an exact revision')

    for name in ('raring-app', 'shared'):
        shutil.copytree(REPO / 'watch' / name, root / 'src/watch' / name, ignore=shutil.ignore_patterns('gen'))
    app = root / 'src/watch/raring-app'
    (app / 'source/TrialInputs.mc').write_text(plan.overlay(work))
    main = app / 'source/RaringApp.mc'
    text = main.read_text()
    for before, after in (
            ('function getServiceDelegate() { return [new RaringService()]; }',
             'function getServiceDelegate() { TrialInputs.install(); return [new RaringService()]; }'),
            ('function getInitialView() { return Launch.open(self); }',
             'function getInitialView() { TrialInputs.install(); return Launch.open(self); }')):
        require(text.count(before) == 1, 'RaringApp.mc no longer matches the trial overlay')
        text = text.replace(before, after)
    main.write_text(text)
    (app / 'gen').mkdir()
    (app / 'gen/BuildInfo.mc').write_text(subprocess.check_output(
        ['bash', SCRIPTS / 'watch-build-info.sh', f'{first} {revision[:7]}+trial', 'null'], text=True))
    run([REPO / 'scripts/heavy', '--memory-gb', '3', 'monkeyc', '-f', 'monkey.jungle', '-d', DEVICE, '-y', key,
         '-o', root / 'prg/RARING-APP.prg', '-r', '-O', '2z', '-w'], cwd=app)
    run([REPO / 'scripts/heavy', '--memory-gb', '3', SCRIPTS / 'watch-build.sh', 'raring-face', DEVICE], cwd=REPO,
        env={**os.environ, 'CIQ_DEVELOPER_KEY': str(key), 'WATCH_BUILD_OUT_DIR': str(root / 'prg')})
    hashes = {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted((root / 'prg').glob('*.prg'))}
    (root / 'build.json').write_text(json.dumps({
        'revision': revision, 'device': DEVICE, 'sdk': subprocess.check_output(['ciq-sdk-home'], text=True).strip(),
        'packages': hashes,
        'app_overlay': 'Source.feed and Source.activityFeed replaced by invented readings; strength completion '
                       'receipts added by the overlay; everything else is release code'}, indent=1))
    print(json.dumps(hashes, indent=1))


# ---------------------------------------------------------------- supervisor (inside the sandbox)

class Trial:
    def __init__(self, root, hours):
        self.root = root
        self.tmp = root / 'tmp'
        self.plan = json.loads((root / 'plan.json').read_text())
        self.zone = ZoneInfo(self.plan['zone'])
        self.hours = hours
        self.children = []
        self.events = open(root / 'events.jsonl', 'a', buffering=1)
        self.requests = open(root / 'requests.jsonl', 'a', buffering=1)
        self.lock = threading.Lock()
        self.last_request = 0
        self.state = {'status': 'starting', 'checks': {'passed': 0, 'failed': 0, 'not checked': 0},
                      'known_app_failures': 0, 'unexplained_failures': 0, 'publishes': 0, 'stalls': 0, 'driven': 0,
                      'app_errors': 0}
        self.results = []
        self.log_at = {}
        self.simulator = None
        self.keys = json.loads((Path.home() / f'.Garmin/ConnectIQ/Devices/{DEVICE}/simulator.json').read_text())
        work = self.plan['workouts']
        self.world = garmin.World(self.plan['zone'], self.plan['arrivals'], self.plan['faults'],
                                  bpm=lambda when: plan.bpm(when, work, self.plan['zone']))

    def local(self, when):
        return datetime.fromtimestamp(when, self.zone)

    def event(self, source, kind, **detail):
        now = int(time.time())
        row = {'at': now, 'local': self.local(now).isoformat(timespec='seconds'), 'source': source, 'kind': kind,
               **detail}
        with self.lock:
            self.events.write(json.dumps(row, default=str) + '\n')
        return row

    def save_state(self, **changes):
        self.state.update(changes, heartbeat=int(time.time()))
        temp = self.root / 'state.json.new'
        temp.write_text(json.dumps(self.state, indent=1))
        temp.replace(self.root / 'state.json')

    def record_request(self, row):
        self.last_request = time.time()
        with self.lock:
            self.requests.write(json.dumps(row) + '\n')

    def spawn(self, name, command, **kwargs):
        log = open(self.root / f'{name}.log', 'ab')
        child = subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT, start_new_session=True, **kwargs)
        self.children.append((name, child))
        return child

    def wait(self, predicate, seconds, message):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            require(self.simulator is None or self.simulator.poll() is None, 'simulator exited during ' + message)
            require(not (self.root / 'stop').exists(), 'stop requested during ' + message)
            if value := predicate():
                return value
            exited(self.simulator, 0.5)
        raise Failure('timed out: ' + message)

    def frame(self):
        return run(['import', '-window', 'root', '-crop', '480x620+0+0', 'rgb:-'], capture_output=True,
                   timeout=30).stdout

    def still(self, seconds=15):
        """Waits until the screen has held one picture for a second."""
        deadline = time.monotonic() + seconds
        shown, since = self.frame(), time.monotonic()
        while time.monotonic() < deadline:
            current = self.frame()
            if current != shown:
                shown, since = current, time.monotonic()
            elif time.monotonic() - since >= 1:
                return

    # ---- the simulator's window

    def window_ready(self):
        return self.simulator is not None and any(n == 'xvfb' and c.poll() is None for n, c in self.children)

    def window(self, name='^CIQ Simulator'):
        found = subprocess.run(['xdotool', 'search', '--onlyvisible', '--name', name], capture_output=True,
                               text=True, timeout=10).stdout.split()
        return found[0] if found else None

    def tap(self, x, y):
        # The press has a length, or the simulator drops it.
        run(['xdotool', 'mousemove', str(x), str(y), 'sleep', '0.3', 'mousedown', '1', 'sleep', '0.15',
             'mouseup', '1'], timeout=10)
        self.still()

    def key(self, name):
        run(['xdotool', 'key', name], timeout=10)
        self.still()

    def button(self, name):
        spot = next(k['location'] for k in self.keys['keys'] if k['id'] == name)
        self.tap(1 + spot['x'] + spot['width'] // 2, 26 + spot['y'] + spot['height'] // 2)

    def screenshot(self, path):
        run(['import', '-window', 'root', '-crop', '480x620+0+0', str(path)], timeout=30)

    def fire_activity_completed(self):
        """Simulation > Background Events > Raring > Activity Completed Event, as verified by hand.

        The simulator always reports a treadmill run, so this vouches for no strength session.
        """
        before = len(store.storage(self.tmp).get('cr') or [])
        self.tap(160, 12)
        self.tap(214, 155)
        require(self.window('^Background Events'), 'the Background Events dialog did not open')
        self.tap(337, 323)
        self.key('Up')
        self.key('Return')
        self.tap(200, 256)
        for _ in range(8):
            self.key('Down')
        self.key('Return')
        self.tap(300, 369)
        deadline = time.monotonic() + 20
        while time.monotonic() < deadline:
            rows = store.storage(self.tmp).get('cr') or []
            if len(rows) > before or (rows and rows[-1][0] >= time.time() - 30):
                return True
            exited(self.simulator, 1)
        if self.window('^Background Events'):
            self.tap(209, 369)
        return False

    # ---- one-time setup: the only times the app is ever in front

    def close_app(self, monkeydo):
        for _ in range(4):
            if monkeydo.poll() is not None:
                return
            self.button('esc')
            exited(monkeydo, 4)
        # File > Kill App
        self.tap(20, 12)
        self.tap(75, 62)
        self.wait(lambda: monkeydo.poll() is not None, 60, 'closing the app')

    def setup(self):
        run(['xauth', '-q', 'add', ':100', 'MIT-MAGIC-COOKIE-1', os.urandom(16).hex()], timeout=10)
        xvfb = self.spawn('xvfb', ['Xvfb', ':100', '-auth', os.environ['XAUTHORITY'], '-screen', '0',
                                   '1280x1024x24', '-nolisten', 'tcp', '-nolisten', 'unix'])
        garmin.serve(self.world, self.root / 'tls', self.record_request, time.time)
        config = Path.home() / '.Garmin/ConnectIQ/simulator.ini'
        config.write_text('Glance=0\n')
        logs = store.apps_dir(self.tmp) / 'LOGS'
        logs.mkdir(parents=True)
        app_log = logs / 'RARING-APP.TXT'
        app_log.touch()
        display_ready(xvfb)
        self.simulator = self.spawn('sim', ['simulator'], cwd=self.root)

        def listening():
            return any(line.split()[1].endswith(':04D2') and line.split()[3] == '0A'
                       for line in Path('/proc/net/tcp').read_text().splitlines()[1:])

        self.wait(listening, 180, 'the simulator transport')
        prg = self.root / 'prg'
        self.event('driven', 'install', package='RARING-APP.prg')
        first = self.spawn('app', ['monkeydo', prg / 'RARING-APP.prg', DEVICE], cwd=self.root)
        self.wait(lambda: 'PUBLISH 2' in app_log.read_text(errors='replace'), FIRST_PUBLISH,
                  'the first launch')
        self.still()
        self.tap(208, 391)
        if not store.storage(self.tmp).get('rv'):
            for name in ('down', 'down', 'down', 'enter'):
                self.button(name)
        self.wait(lambda: store.storage(self.tmp).get('rv'), 30, 'accepting the weekly goals')
        self.event('driven', 'goals accepted', goals=store.storage(self.tmp).get('gl'))
        self.screenshot(self.root / 'setup-1-goals-kept.png')
        self.close_app(first)
        self.still()
        self.screenshot(self.root / 'setup-2-closed.png')

        settings = store.apps_dir(self.tmp) / 'SETTINGS/RARING-APP.SET'
        settings.unlink(missing_ok=True)
        run([sys.executable, '-B', SCRIPTS / 'personal-key-settings', settings],
            input=garmin.API_KEY + '\n', text=True, stdout=subprocess.DEVNULL, timeout=30)
        self.event('injected', 'synthetic key written to the closed app settings')

        check = importlib.import_module('watch-personal-check')
        launcher = self.root / 'launcher'
        launcher.mkdir()
        os.environ['WATCH_PRIVATE_CIQ_FHS'] = os.environ['WATCH_TRIAL_CIQ_FHS']
        env = dict(os.environ)
        check.cold_launcher(env, launcher, 'RARING-APP')
        self.event('driven', 'open once to import history')
        # The package alone: monkeydo would push a settings file beside it, which the cold launcher refuses.
        shutil.copyfile(prg / 'RARING-APP.prg', launcher / 'RARING-APP.prg')
        second = self.spawn('app', [launcher / 'monkeydo', launcher / 'RARING-APP.prg', DEVICE], env=env,
                            cwd=launcher)
        # Unexplained: this cold reopen shows the first-run goals although they are stored, and the import waits
        # until Keep this week is tapped again.
        def importing():
            values = store.storage(self.tmp)
            return values.get('personalHistory') or values.get('historyImported')

        deadline = time.monotonic() + 180
        while not importing():
            require(time.monotonic() < deadline and not exited(second, 0), 'the history import did not start')
            self.still()
            self.screenshot(self.root / 'setup-3-reopened.png')
            self.tap(208, 391)
            self.event('driven', 'tapped Keep this week after the cold reopen')
            exited(second, 5)
        self.wait(lambda: store.storage(self.tmp).get('historyImported') and time.time() - self.last_request > 45,
                  1200, 'the history import')
        self.screenshot(self.root / 'setup-4-imported.png')
        self.close_app(second)
        self.event('driven', 'app closed; it is not opened again')

        self.event('driven', 'install and show Raring Face', package='RARING-FACE.prg')
        face_log = self.root / 'face.log'
        self.spawn('face', ['monkeydo', prg / 'RARING-FACE.prg', DEVICE], cwd=self.root)
        self.wait(lambda: face_log.exists() and 'RaringFace' in face_log.read_text(errors='replace'), 180,
                  'the face')
        self.still()
        require(store.storage(self.tmp).get('personalKey'), 'installing the face lost the app storage')
        self.screenshot(self.root / 'setup-5-face.png')

    # ---- checks

    def checkpoint(self, label):
        now = int(time.time())
        values = store.storage(self.tmp)
        published = store.publications(self.tmp)
        folder = self.root / 'checkpoints' / f'{self.local(now):%Y%m%d-%H%M}-{label}'
        folder.mkdir(parents=True, exist_ok=True)
        self.screenshot(folder / 'face.png')
        kept = json.loads(json.dumps(
            {k: v for k, v in values.items() if k not in ('personalKey', 'personalToken', 'hb')}, default=list))
        (folder / 'asof.json').write_text(json.dumps({'asof': now}))
        with gzip.open(folder / 'storage.json.gz', 'wt') as out:
            json.dump(kept, out)
        (folder / 'publications.json').write_text(json.dumps(published, ensure_ascii=False, indent=1))
        try:
            runs, first = judge.passes(judge.event_rows(self.root / 'events.jsonl'), now)
            rows = judge.judge(self.plan, runs, first, kept, published, now)
        except Exception as error:
            # The evidence is saved, so it can be rescored; the trial goes on and ends as a tool failure.
            self.event('check', 'judge failed', checkpoint=label, error=f'{type(error).__name__}: {error}')
            return
        for row in rows:
            self.results.append(row)
            self.event('check', row['name'], checkpoint=label, **{k: v for k, v in row.items() if k != 'name'})
        _, summary = judge.summarise(self.results)
        self.save_state(checks=summary['checks'], known_app_failures=summary['known_app_failures'],
                        unexplained_failures=summary['unexplained_failures'])

    def conclude(self):
        """Writes ROOT/verdict.json and returns the trial's exit code."""
        app, tool = judge.incidents(judge.event_rows(self.root / 'events.jsonl'), self.state)
        now = time.time()
        gaps = judge.half_written(self.root, self.plan, self.state, now) + judge.checkpoint_gaps(
            self.plan, self.state, [f.name for f in judge.complete_folders(self.root)[0]], now)
        code, summary = judge.summarise(self.results, app, tool, self.state['status'] == 'completed', gaps)
        (self.root / 'verdict.json').write_text(json.dumps({**summary, 'results': self.results}, indent=1))
        self.save_state(verdict=summary['verdict'], exit_code=code)
        print(json.dumps(summary, indent=1))
        return code

    # ---- the long wait

    def schedule(self):
        start, end = self.state['start'], self.state['end']
        due = [(when, 'checkpoint', label) for when, label in judge.scheduled(self.plan, start, end)]
        for i, row in enumerate(self.plan['workouts']):
            finish = row['start'] + row['seconds']
            self.event('injected', 'workout scheduled', name=row['name'], start=self.local(row['start']).isoformat(),
                       minutes=row['seconds'] // 60, sport=row['sport'], vouched=row['vouched'], drive=row['drive'])
            if row['drive']:
                due.append((finish + 60, 'drive', i))
        for name, rows in self.plan['arrivals'].items():
            self.event('injected', 'late night data', day=name,
                       arrives={k: self.local(v).isoformat() for k, v in rows.items()})
        for fault in self.plan['faults']:
            self.event('injected', 'server fault window', status=fault['status'],
                       start=self.local(fault['from']).isoformat(), end=self.local(fault['to']).isoformat())
        return sorted((d for d in due if start < d[0] < end), key=lambda d: d[0])

    def scan_logs(self):
        logs = [self.root / n for n in ('sim.log', 'app.log', 'face.log')]
        logs += list((store.apps_dir(self.tmp) / 'LOGS').glob('*'))
        for path in logs:
            size = path.stat().st_size if path.exists() else 0
            seen = self.log_at.get(path, 0)
            if size < seen:
                seen = 0
            if size > seen:
                with open(path, 'rb') as handle:
                    handle.seek(seen)
                    text = handle.read(1 << 20).decode(errors='replace')
                for line in text.splitlines():
                    if ERRORS.search(line):
                        self.state['app_errors'] += 1
                        if self.state['app_errors'] <= 200:
                            self.event('native', 'error line', file=path.name, line=line[:300])
            # The simulator's own logs are bounded here; the app bounds its file itself.
            if path.parent == self.root and size > 5_000_000:
                shutil.copyfile(path, path.with_suffix('.log.1'))
                os.truncate(path, 0)
                size = 0
            self.log_at[path] = size

    def health(self):
        rss = 0
        for status in Path('/proc').glob('[0-9]*/status'):
            try:
                match = re.search(r'VmRSS:\s+(\d+)', status.read_text())
            except OSError:
                continue
            rss += int(match[1]) if match else 0
        used = sum(p.stat().st_size for p in self.root.rglob('*') if p.is_file())
        return {'memory_mb': rss // 1024, 'disk_mb': used // (1 << 20)}

    def loop(self):
        start = int(time.time())
        self.state.update(status='running', start=start, end=start + int(self.hours * 3600),
                          start_local=self.local(start).isoformat(),
                          end_local=self.local(start + int(self.hours * 3600)).isoformat())
        due = self.schedule()
        published = store.publications(self.tmp)
        last_publish, driven_at = time.time(), 0
        stalled = False
        next_health = 0
        watched = {'sim', 'xvfb'}
        self.event('driven', 'trial running', end=self.state['end_local'])
        # An action due just before the end still runs.
        while time.time() < self.state['end'] or due:
            if (self.root / 'stop').exists():
                self.save_state(status='stopped on request')
                return
            for name, child in self.children:
                if name in watched and child.poll() is not None:
                    self.event('native', 'process died', process=name, code=child.returncode)
                    raise Failure(f'{name} exited with {child.returncode}; not restarted')
            now = time.time()
            current = store.publications(self.tmp)
            if current and current != published:
                published = current
                self.state['publishes'] += 1
                self.event('driven' if now - driven_at < 30 else 'native', 'published', values=current,
                           **({'after_gap_s': int(now - last_publish)} if stalled else {}))
                last_publish, stalled = now, False
            elif not stalled and now - last_publish > judge.STALE:
                stalled = True
                self.state['stalls'] += 1
                self.event('native', 'stall: no background publish', seconds=int(now - last_publish))
            while due and due[0][0] <= now:
                when, action, argument = due.pop(0)
                if now - when > 600:
                    self.event('check', 'missed action', action=action, argument=argument, late_s=int(now - when))
                elif action == 'drive':
                    row = self.plan['workouts'][argument]
                    driven_at = time.time()
                    ok = self.fire_activity_completed()
                    self.state['driven'] += ok
                    self.event('driven', 'activity completed event' if ok else 'activity completed event FAILED',
                               workout=row['name'])
                    driven_at = time.time()
                else:
                    self.checkpoint(argument)
            if now >= next_health:
                next_health = now + 60
                self.scan_logs()
                self.save_state(last_publish=int(last_publish), last_request=int(self.last_request),
                                next_action=[self.local(due[0][0]).isoformat(), due[0][1], due[0][2]] if due else None,
                                **self.health())
            exited(self.simulator, 3)
        self.save_state(status='completed')

    def close(self):
        for _, child in reversed(self.children):
            if child.poll() is None:
                os.killpg(child.pid, signal.SIGTERM)
        deadline = time.monotonic() + 20
        for _, child in reversed(self.children):
            try:
                child.wait(max(1, deadline - time.monotonic()))
            except subprocess.TimeoutExpired:
                os.killpg(child.pid, signal.SIGKILL)
                child.wait()


def supervise(root, hours):
    require(os.environ.get('WATCH_TRIAL_ROOT') == str(root), 'run through `start`, inside the sandbox')
    require(not (root / 'events.jsonl').exists(), 'this root already ran; trials are not restarted')
    os.environ.update(DISPLAY=':100', XAUTHORITY=str(root / 'Xauthority'))
    (root / 'Xauthority').touch(mode=0o600)
    trial = Trial(root, hours)

    def interrupted(number, _):
        raise Failure(f'supervisor got signal {number}')

    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGHUP, signal.SIG_IGN)
    try:
        trial.save_state()
        trial.setup()
        trial.loop()
        return trial.conclude()
    except BaseException as error:
        trial.save_state(status='failed', error=f'{type(error).__name__}: {error}', verdict='tool failure',
                         exit_code=2)
        trial.event('native', 'trial failed', error=f'{type(error).__name__}: {error}')
        if trial.window_ready():
            trial.screenshot(root / 'failure.png')
        traceback.print_exc()
        return 2
    finally:
        trial.event('driven', 'trial ended', status=trial.state['status'])
        trial.close()


# ---------------------------------------------------------------- control (outside the sandbox)

def room_for_setup(data, now):
    for fault in data['faults']:
        until = datetime.fromtimestamp(fault['to'], ZoneInfo(data['zone']))
        require(not fault['from'] - SETUP_ROOM <= now < fault['to'],
                f'setup would run into the injected server fault; start after {until:%H:%M}')


def start(root, hours):
    require(os.environ.get('RARING_WATCH_SHELL') == '1', 'run in the pinned watch shell')
    require((root / 'build.json').exists(), 'build first')
    require(not (root / 'events.jsonl').exists(), 'this root already ran; trials are not restarted')
    room_for_setup(json.loads((root / 'plan.json').read_text()), time.time())
    # The scope, the namespaces and the sandbox all exec, so this stays the process to watch.
    (root / 'host.pid').write_text(str(os.getpid()))
    os.execvp('systemd-run', [
        'systemd-run', '--user', '--scope', '--quiet', '--collect', '-p', 'MemoryMax=4G', '-p', 'MemorySwapMax=0',
        '-p', 'CPUQuota=200%', '--', 'nice', '-n', '10', str(SCRIPTS / 'watch-trial-sandbox.sh'), str(root),
        'python3', str(SCRIPTS / 'watch-trial.py'), 'run', str(root), '--hours', str(hours)])


def status(root):
    state = json.loads((root / 'state.json').read_text()) if (root / 'state.json').exists() else {}
    dead = judge.liveness(root, state)
    age = int(time.time() - state['heartbeat']) if 'heartbeat' in state else None
    print(json.dumps({'supervisor_pid': judge.alive(root), 'heartbeat_age_s': age, **state}, indent=1))
    failed, incidents, judged, gaps = [], [], False, []
    if state.get('start'):
        data = json.loads((root / 'plan.json').read_text())
        now = time.time()
        gaps = judge.half_written(root, data, state, now) + judge.checkpoint_gaps(
            data, state, [f.name for f in judge.complete_folders(root)[0]], now)
    if (root / 'events.jsonl').exists():
        rows = judge.event_rows(root / 'events.jsonl')
        judged = any(r['source'] == 'check' for r in rows)
        failed = [r for r in rows if r['source'] == 'check'
                  and (r.get('status') == 'failed' or r.get('passed') is False)]
        app, tool = judge.incidents(rows, state)
        incidents = app + tool
        print(f'-- {len(failed)} failed checks; latest:')
        for row in failed[-8:]:
            label = 'known app failure' if row.get('known') else 'unexplained'
            print(row['local'], row['kind'], row.get('checkpoint'), f'({label})', row.get('problems', [])[:2])
        print('-- latest events:')
        for row in rows[-6:]:
            print(row['local'], row['source'], row['kind'], row.get('status', ''))
    for incident in incidents:
        print('incident:', incident)
    for gap in gaps:
        print('INCOMPLETE:', gap)
    if dead:
        print(f'TOOL FAILURE: {dead}')
    if dead or gaps or not state or state.get('status') == 'failed':
        return 2
    if 'exit_code' in state:
        return state['exit_code']
    if not judged:
        print('INCOMPLETE: nothing judged yet')
        return 2
    return 1 if failed or incidents else 0


def stop(root):
    pid = judge.alive(root)
    if pid is None:
        print('not running')
        return
    handle = os.pidfd_open(pid)
    (root / 'stop').touch()
    if select.select([handle], [], [], 120)[0]:
        print('stopped')
        return
    raise Failure(f'still running; supervisor pid {pid}')


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('command', choices=('build', 'start', 'run', 'status', 'stop'))
    parser.add_argument('root', type=Path)
    parser.add_argument('--hours', type=float, default=48)
    args = parser.parse_args()
    root = args.root.resolve()
    try:
        if args.command == 'build':
            build(root)
        elif args.command == 'start':
            start(root, args.hours)
        elif args.command == 'run':
            return supervise(root, args.hours)
        elif args.command == 'status':
            return status(root)
        else:
            stop(root)
    except Failure as error:
        print(f'watch trial: {error}', file=sys.stderr)
        return 2
    return 0


if __name__ == '__main__':
    sys.exit(main())
