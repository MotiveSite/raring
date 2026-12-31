#!/usr/bin/env python3
"""Five invented weeks replayed through the watch app's own entry points, faster than real time.

    nix develop .#watch -c scripts/watch-scenario.py ROOT [--days 35] [--mutant NAME]

A test-only build (watch/raring-app/tests/ScenarioCheck.mc) runs the app's collector and morning read every
five simulated minutes in the Connect IQ simulator, over real HTTPS to the invented Garmin server, with real
app restarts. scripts/watch-scenario-oracle.py then judges the trace in ROOT/trace.log against expectations
worked out from the invented inputs and the documented rules. `--mutant` builds the app with a deliberate
error, which the oracle must report.
"""
import argparse
import importlib
import json
import os
import shutil
import signal
import subprocess
import sys
import time
from datetime import date, datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

SCRIPTS = Path(__file__).resolve().parent
REPO = SCRIPTS.parent
sys.path.insert(0, str(SCRIPTS))
garmin = importlib.import_module('watch-trial-garmin')
plan = importlib.import_module('watch-trial-plan')
trial = importlib.import_module('watch-trial')
oracle = importlib.import_module('watch-scenario-oracle')
require, run, Failure = trial.require, trial.run, trial.Failure

ZONE, DEVICE = trial.ZONE, trial.DEVICE
FIRST = date(2027, 1, 4)  # a Monday
EPOCH = date(1970, 1, 1).toordinal()
GOALS = [[1, 2], [1, 150], [1, 20]]
STRENGTH_SUB = 20

MUTANTS = {
    # Sunday's workouts stop counting toward the week's goals.
    'sunday-dropped': ('source/Goals.mc', """        var unread = 0;
        for (var d = ws; d < ws + 7; d++) {""", """        var unread = 0;
        for (var d = ws; d < ws + 6; d++) {"""),
    # A typical morning scores 60 instead of the documented 65.
    'recovery-offset': ('source/Score.mc', 'Math.ln(65.0 / 35.0)', 'Math.ln(60.0 / 40.0)'),
}

E, S, H, L = plan.EASY, plan.STEADY, plan.HARD, plan.LIFT
INTERVALS = [[10, E]] + [[4, H], [3, E]] * 4 + [[6, E]]
RUN, BIKE, LIFT = plan.RUNNING, plan.CYCLING, plan.TRAINING
# [day, hour, minute, name, sport, completion event minutes after the save or None, [[minutes, bpm], ...]]
WORKOUTS = [
    (1, 7, 0, 'run', RUN, 0, [[40, S]]), (2, 18, 0, 'strength', LIFT, 0, [[45, L]]),
    (3, 12, 0, 'intervals', BIKE, 0, INTERVALS), (5, 10, 0, 'long ride', BIKE, 0, [[90, S]]),
    (6, 23, 40, 'run across Sunday midnight', RUN, 0, [[45, S]]),
    (8, 7, 0, 'run', RUN, 0, [[40, S]]), (9, 18, 0, 'strength without completion event', LIFT, None, [[45, L]]),
    (10, 17, 30, 'strength, completion event late', LIFT, 35, [[40, L]]),
    (11, 17, 0, 'intervals', BIKE, 0, INTERVALS), (12, 9, 0, 'short run', RUN, 0, [[30, S]]),
    # The background does not run from 09:30 to 17:00 on day 15.
    (15, 10, 0, 'run in a background gap', RUN, None, [[30, S]]),
    (15, 12, 0, 'ride in a background gap', BIKE, None, [[30, S]]),
    (15, 14, 0, 'second run in a background gap', RUN, None, [[20, S]]),
    (17, 18, 0, 'strength', LIFT, 0, [[45, L]]),
    (23, 18, 0, 'strength', LIFT, 0, [[45, L]]), (24, 12, 0, 'intervals', BIKE, 0, INTERVALS),
    (26, 9, 0, 'long run', RUN, 0, [[75, S]]),
    (29, 7, 0, 'run', RUN, 0, [[40, S]]), (30, 18, 0, 'strength', LIFT, 0, [[45, L]]),
    (31, 12, 0, 'intervals', BIKE, 0, INTERVALS), (33, 10, 0, 'long ride', BIKE, 0, [[90, S]]),
    (34, 16, 0, 'run', RUN, 0, [[30, S]]),
]


def scenario(days=35):
    zone = ZoneInfo(ZONE)

    def at(offset, hour, minute=0, second=0):
        day = FIRST + timedelta(days=offset)
        return int(datetime(day.year, day.month, day.day, hour, minute, second, tzinfo=zone).timestamp())

    def day(offset):
        return str(FIRST + timedelta(days=offset))

    end = at(days, 12)
    work = []
    for offset, hour, minute, name, sport, receipt, parts in WORKOUTS:
        if offset >= days:
            continue
        start = at(offset, hour, minute)
        work.append({'name': name, 'day': day(offset), 'start': start, 'sport': sport, 'parts': parts,
                     'seconds': 60 * sum(m for m, _ in parts),
                     'receipt': None if receipt is None else start + 60 * sum(m for m, _ in parts) + 20 + 60 * receipt})
    arrivals = {day(8): {'hrv': at(8, 13)}, day(16): {'sleep': at(17, 10), 'hrv': at(17, 10)},
                day(30): {'hrv': None}}
    data = {
        'zone': ZONE, 'first': str(FIRST), 'days': days, 'goals': GOALS, 'workouts': work, 'arrivals': arrivals,
        'missing': [day(22)],
        'away': [[at(9, 22), at(10, 11)], [at(27, 0), at(27, 20)]],
        'faults': [{'from': at(12, 6), 'to': at(12, 9, 30), 'status': 503},
                   {'from': at(19, 6, 30), 'to': at(19, 7, 30), 'status': 429}],
        'off': [[at(15, 9, 30), at(15, 17)]],
        'blanks': [[at(21, 22), at(22, 22)]],
        # An arbitrary offset from the minute, as a real temporal event has.
        'first_pass': at(0, 6, 5, 17), 'end': end,
    }
    events = [[at(0, 6), 'setup', None], [end, 'end', None]]
    events += [[w['receipt'], 'receipt', [w['sport'], STRENGTH_SUB if w['sport'] == LIFT else 0]]
               for w in work if w['receipt'] is not None]
    for week in range(1, days // 7 + 1):
        events += [[at(7 * week, 8), 'open', None], [at(7 * week, 8, 30), 'week', FIRST.toordinal() - EPOCH + 7 * week - 7]]
    for offset, hour, minute, second in ((3, 6, 50, 0), (12, 7, 20, 0), (21, 0, 0, 30), (23, 18, 20, 0), (29, 7, 10, 0)):
        if offset < days:
            events.append([at(offset, hour, minute, second), 'restart', None])
    data['events'] = sorted((e for e in events if e[0] <= end), key=lambda e: e[0])
    return data


def world(data):
    work = data['workouts']

    def bpm(when):
        if any(a <= when < b for a, b in data['blanks']):
            return None
        return plan.bpm(when, work, data['zone'])

    return garmin.World(data['zone'], data['arrivals'], data['faults'], missing=data['missing'], bpm=bpm)


def monkey(value):
    if value is None:
        return 'null'
    if isinstance(value, str):
        return f'"{value}"'
    if isinstance(value, list):
        return '[' + ', '.join(monkey(v) for v in value) + ']'
    return str(value)


def data_source(data):
    first = FIRST.toordinal() - EPOCH
    return f'''// Generated by scripts/watch-scenario.py.
import Toybox.Lang;

module ScenarioData {{
    const KEY = "{garmin.API_KEY}";
    const FIRST = {data['first_pass']};
    const FIRST_DAY = {first};
    function goals() {{ return {monkey(data['goals'])}; }}
    function off() {{ return {monkey(data['off'])}; }}
    function away() {{ return {monkey(data['away'])}; }}
    function events() {{ return {monkey(data['events'])}; }}
}}
'''


def build(root, days, mutant):
    require(os.environ.get('RARING_WATCH_SHELL') == '1', 'run in the pinned watch shell')
    require(not root.exists(), f'{root} exists; a run never reuses one')
    for name in ('tls', 'src/watch'):
        (root / name).mkdir(parents=True)
    root.chmod(0o700)
    key = trial.credentials(root)
    data = scenario(days)
    (root / 'plan.json').write_text(json.dumps({**data, 'mutant': mutant}, indent=1))

    for name in ('raring-app', 'shared'):
        shutil.copytree(REPO / 'watch' / name, root / 'src/watch' / name, ignore=shutil.ignore_patterns('gen'))
    app = root / 'src/watch/raring-app'
    if mutant:
        path, before, after = MUTANTS[mutant]
        text = (app / path).read_text()
        require(text.count(before) == 1, f'the {mutant} mutant no longer matches {path}')
        (app / path).write_text(text.replace(before, after))
    rows = [{**w, 'vouched': False} for w in data['workouts']]
    (app / 'gen').mkdir()
    (app / 'gen/TrialInputs.mc').write_text(plan.overlay(rows, data['blanks']))
    (app / 'gen/ScenarioData.mc').write_text(data_source(data))
    (app / 'gen/BuildInfo.mc').write_text(subprocess.check_output(
        ['bash', SCRIPTS / 'watch-build-info.sh', 'scenario', 'null'], text=True))
    manifest = (app / 'manifest.xml').read_text()
    require(manifest.count('entry="RaringApp"') == 1, 'the manifest no longer matches')
    (app / 'scenario.xml').write_text(manifest.replace('entry="RaringApp"', 'entry="ScenarioCheck"'))
    jungle = (app / 'monkey.jungle').read_text()
    jungle = jungle.replace('manifest.xml', 'scenario.xml').replace('source;gen;../shared',
                                                                    'source;gen;../shared;tests/ScenarioCheck.mc')
    (app / 'scenario.jungle').write_text(jungle)
    run([REPO / 'scripts/heavy', '--memory-gb', '6', 'monkeyc', '-f', 'scenario.jungle', '-d', DEVICE, '-y', key,
         '-o', root / 'SCENARIO.prg', '-w'], cwd=app)


def drive(root):
    """Inside the sandbox: the simulator, the server, and the app relaunched at each scripted restart."""
    require(os.environ.get('WATCH_TRIAL_ROOT') == str(root), 'run inside the sandbox')
    os.environ.update(DISPLAY=':100', XAUTHORITY=str(root / 'Xauthority'))
    (root / 'Xauthority').touch(mode=0o600)
    data = json.loads((root / 'plan.json').read_text())
    children = []

    def spawn(name, command, mode='ab'):
        child = subprocess.Popen(command, stdout=open(root / f'{name}.log', mode), stderr=subprocess.STDOUT,
                                 start_new_session=True, cwd=root)
        children.append(child)
        return child

    def finish(child):
        if child.poll() is None:
            os.killpg(child.pid, signal.SIGTERM)
            try:
                child.wait(20)
            except subprocess.TimeoutExpired:
                os.killpg(child.pid, signal.SIGKILL)
                child.wait()

    def listening():
        return any(line.split()[1].endswith(':04D2') and line.split()[3] == '0A'
                   for line in Path('/proc/net/tcp').read_text().splitlines()[1:])

    try:
        run(['xauth', '-q', 'add', ':100', 'MIT-MAGIC-COOKIE-1', os.urandom(16).hex()], timeout=10)
        spawn('xvfb', ['Xvfb', ':100', '-auth', os.environ['XAUTHORITY'], '-screen', '0', '1280x1024x24',
                       '-nolisten', 'tcp', '-nolisten', 'unix'])
        requests = open(root / 'requests.jsonl', 'a', buffering=1)
        garmin.serve(world(data), root / 'tls', lambda row: requests.write(json.dumps(row) + '\n'), time.time)
        (Path.home() / '.Garmin/ConnectIQ/simulator.ini').write_text('Glance=0\n')
        time.sleep(1)
        simulator = spawn('sim', ['simulator'])
        deadline = time.monotonic() + 180
        while not listening():
            require(simulator.poll() is None and time.monotonic() < deadline, 'the simulator did not start')
            time.sleep(0.5)

        trace = open(root / 'trace.log', 'a', buffering=1)
        deadline = time.monotonic() + 3600
        launches = 0
        while True:
            launches += 1
            app = spawn('app', ['monkeydo', root / 'SCENARIO.prg', DEVICE], mode='wb')
            seen, quiet = 0, time.monotonic()
            verdict = None
            while verdict is None:
                time.sleep(0.5)
                with open(root / 'app.log', 'rb') as handle:
                    handle.seek(seen)
                    chunk = handle.read()
                chunk = chunk[:chunk.rfind(b'\n') + 1]
                seen += len(chunk)
                for line in chunk.decode(errors='replace').splitlines():
                    trace.write(line + '\n')
                    if line.startswith('SCEN restart'):
                        verdict = 'restart'
                    elif line.startswith('SCEN done'):
                        verdict = 'done'
                    elif line.startswith('SCEN FAIL') or trial.ERRORS.search(line) and not line.startswith(('LOG', 'SCEN')):
                        raise Failure(f'the app failed: {line}')
                if chunk:
                    quiet = time.monotonic()
                elif verdict is None:
                    require(app.poll() is None, 'the app ended without finishing')
                    require(time.monotonic() - quiet < 300, 'no output for 300 s')
                require(simulator.poll() is None, 'the simulator exited')
                require(time.monotonic() < deadline, 'the scenario did not finish within an hour')
            finish(app)
            if verdict == 'done':
                break
            time.sleep(2)
        print(f'scenario finished after {launches} launches')
    finally:
        for child in reversed(children):
            finish(child)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('root', type=Path)
    parser.add_argument('--days', type=int, default=35, choices=range(7, 36, 7))
    parser.add_argument('--mutant', choices=MUTANTS)
    parser.add_argument('--inside', action='store_true', help=argparse.SUPPRESS)
    args = parser.parse_args()
    root = args.root.resolve()
    try:
        if args.inside:
            drive(root)
            return 0
        build(root, args.days, args.mutant)
        started = time.monotonic()
        run(['systemd-run', '--user', '--scope', '--quiet', '--collect', '-p', 'MemoryMax=4G', '-p',
             'MemorySwapMax=0', '-p', 'CPUQuota=200%', '--', 'nice', '-n', '10',
             str(SCRIPTS / 'watch-trial-sandbox.sh'), str(root), 'python3', str(Path(__file__).resolve()), str(root),
             '--inside'], env={'XDG_RUNTIME_DIR': f'/run/user/{os.getuid()}', **os.environ})
        print(f'simulated {args.days} days in {time.monotonic() - started:.0f} s')
        return oracle.judge(root)
    except (Failure, subprocess.CalledProcessError) as error:
        print(f'watch scenario: {error}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
