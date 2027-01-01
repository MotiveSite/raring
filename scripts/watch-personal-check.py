#!/usr/bin/env python3
"""Check Personal reads against independent invented observations and loopback replies.

Watch shell, heavy pool: python3 scripts/watch-personal-check.py [--device DEVICE] [--mode MODE] [EVIDENCE_DIR]
Already inside watch-isolated.sh --private: python3 scripts/watch-personal-check.py
"""
import hashlib
import importlib
import json
import os
import re
import shlex
import subprocess
import sys
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread
from time import monotonic_ns
from xml.etree import ElementTree

fixture = importlib.import_module('personal-fixtures')
ROOT = Path(__file__).resolve().parent.parent
DEVICE = os.environ.get('WATCH_TEST_DEVICE', 'fenix9prosolar47mm')
APP_ID = 'd19821b3941b4ed6b00dfba91d68ef4c'
MODES = ('reference', 'fitness-age', 'history', 'oversize', *fixture.MORNING_MODES, 'opening', 'mismatch', 'weekly',
         'controls', 'controls-resume', 'integration')
# The background memory gate, the same with the other saved leads, and the check of its measurement.
MEMORY_MODES = ('memory', 'memory-leads', 'memory-controls')
LAST = fixture.WATCH_DAYS - 1
FOREGROUND_HEAP = 768 * 1024
FAILURE = r'Error:|Watchdog Tripped|[Oo]ut [Oo][Ff] [Mm]emory|[Mm]emory error|PERSONAL FAIL'
TOKEN_PATH = '/personalapitoken-service/personal-api/personal-api-key/token'


def require(ok, message):
    if not ok:
        raise ValueError(message)


@dataclass(frozen=True)
class Request:
    source: str
    method: str
    target: str
    authorization: str
    first: int = LAST
    last: int = LAST


def read_request(source, first, last, *, today=fixture.WATCH_TODAY):
    origin = today - LAST * fixture.DAY
    start, end = origin + first * fixture.DAY, origin + last * fixture.DAY
    paths = {
        'sleep': f'/sleep-service/sleep/dailySleepSummariesByDate?startDate={start}&endDate={end}',
        'hrv': f'/hrv-service/hrv/daily/{start}/{end}',
        'hr': f'/wellness-service/wellness/dailyHeartRate?date={start}',
        'age': f'/fitnessage-service/fitnessage/v2/{end}',
        'vo2': f'/metrics-service/metrics/maxmet/daily/{start}/{end}?sport=RUNNING',
        'weight': f'/weight-service/weight/range/{start}/{end}?includeAll=false',
    }
    return Request(source, 'GET', paths[source], 'Bearer ' + fixture.WATCH_TOKEN, first, last)


def requests(mode, *, today=fixture.WATCH_TODAY):
    if mode in ('reference', 'fitness-age', 'controls', 'controls-resume'):
        return []
    token = Request('token', 'POST', TOKEN_PATH, 'ApiKey ' + fixture.API_KEY)
    if mode == 'weekly':
        return [token, read_request('age', LAST, LAST)]
    if mode in ('history', 'oversize'):
        windows = ([(0, 4), (0, 1)] + [(n, n) for n in range(LAST + 1)] if mode == 'oversize' else
                   [(n, n + 4) for n in range(0, LAST + 1, 5)])
        months = [tuple((d - fixture.WATCH_ORIGIN).days for d in bounds) for bounds in fixture.watch_months()]
        return [token] + [read_request('sleep', first, last) for first, last in windows] + [
            read_request('hrv', n, n + 29) for n in (0, 30)] + [
            read_request('hr', n, n) for n in fixture.watch_heart_dates()] + [
            read_request('age', n, n) for n in (LAST, LAST - 30)] + [
            read_request('vo2', first, last) for first, last in months] + [
            read_request('weight', max(LAST - back - 13, LAST - 99), LAST - back) for back in range(0, 100, 14)]
    # Check both independent inputs for today. If sleep hasn't arrived, skip yesterday.
    if mode == 'morning-recommendation':
        return [token, *[read_request(kind, LAST, LAST, today=today) for kind in ('sleep', 'hrv')]]
    result = [token] + [read_request(kind, i, i, today=today)
                        for i in (LAST, LAST - 1) for kind in ('sleep', 'hrv')]
    if mode == 'opening':
        result.append(read_request('age', LAST, LAST))
    elif mode == 'mismatch':
        # Sync now reads the recent weights after the nights.
        result.append(read_request('weight', LAST - 14, LAST, today=today))
    else:
        result.append(read_request('weight', LAST, LAST, today=today))
    return result


class PersonalServer(HTTPServer):
    def __init__(self, mode, port=0, *, expected=None):
        super().__init__(('127.0.0.1', port), PersonalHandler)
        self.mode = mode
        self.expected = requests(mode) if expected is None else expected
        self.measurements = []
        self.rejected = 0

    def payload(self, request, position):
        payload = fixture.watch_payload(request.source, request.first, request.last,
                                        mismatch=self.mode == 'mismatch',
                                        recommendation=self.mode == 'morning-recommendation',
                                        structured=self.mode in fixture.MORNING_MODES)
        if self.mode == 'oversize' and position in (1, 2):
            payload[0]['inventedOversizeField'] = 'x' * (1024 * 1024)
        return payload

    def reply(self, request, position):
        if self.mode == 'morning-recommendation' and request.source == 'hrv':
            return 204, 'application/json', b''
        payload = self.payload(request, position)
        content = 'text/plain' if request.source == 'token' else 'application/json'
        wire = (payload if request.source == 'token' else json.dumps(payload, separators=(',', ':'))).encode()
        return 200, content, wire

    def handle_error(self, *_):
        self.rejected += 1

    def get_request(self):
        conn, addr = super().get_request()
        conn.settimeout(10)
        return conn, addr


class PersonalHandler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reject(self, status):
        self.server.rejected += 1
        self.send_response(status)
        self.send_header('Content-Length', '0')
        self.end_headers()

    def send_error(self, code, *_args, **_kwargs):
        self.reject(code)

    def handle_request(self):
        started = monotonic_ns()
        server = self.server
        position = len(server.measurements)
        if position >= len(server.expected):
            self.reject(404)
            return
        request = server.expected[position]
        # A probe repeats the next request, with the same reply, to measure the service's spare memory.
        # The replay's real requests end "probe=0", so that both are the same length.
        target = re.sub(r'[?&]probe=[01]$', '', self.path)
        if (self.command, target) != (request.method, request.target):
            self.reject(404)
            return
        if (self.headers.get_all('Host') != [f'127.0.0.1:{server.server_port}'] or
                self.headers.get_all('Authorization') != [request.authorization]):
            self.reject(401)
            return
        length = self.headers.get('Content-Length', '0')
        if not re.fullmatch(r'[0-9]{1,4}', length) or int(length) > 1024 or self.headers.get('Transfer-Encoding'):
            self.reject(400)
            return
        if self.rfile.read(int(length)) not in (b'', b'{}'):
            self.reject(400)
            return
        status, content_type, wire = server.reply(request, position)
        self.send_response(status)
        self.send_header('Content-Type', content_type)
        self.send_header('Content-Length', str(len(wire)))
        self.end_headers()
        if not self.path.endswith('probe=1'):
            server.measurements.append({'source': request.source, 'bytes': len(wire),
                                        'server_ms': round((monotonic_ns() - started) / 1e6, 3)})
        self.wfile.write(wire)

    do_POST = handle_request
    do_GET = handle_request


def build(mode, build_dir, base_url):
    src = ROOT / 'watch/raring-app'
    manifest = ElementTree.parse(src / 'manifest.xml')
    ns = 'http://www.garmin.com/xml/connectiq'
    app = manifest.find(f'{{{ns}}}application')
    # A different drive identity per mode keeps each comparison's starting state empty.
    identity = 'controls' if mode == 'controls-resume' else mode
    app.set('id', APP_ID[:-2] + f'{MODES.index(identity):02x}')
    app.set('entry', 'PersonalCheck')
    ElementTree.register_namespace('iq', ns)
    manifest.write(build_dir / 'manifest.xml', encoding='unicode')
    (build_dir / 'BuildInfo.mc').write_text(f'import Toybox.Lang;\n(:glance :background) const BUILD_ID = "personal-{mode}";\n'
                                          '(:glance :background) var DEMO as Dictionary or Null = null;\n')
    check = (src / 'tests/PersonalCheck.mc').read_text()
    code, marker, _ = check.partition('\nmodule PersonalFixture {')
    require(marker, 'check fixture module missing')
    has_controls = mode in ('controls', 'controls-resume')
    (build_dir / 'PersonalCheck.mc').write_text(code + '\n' + fixture.monkey_fixture(mode, base_url, has_controls))
    controls = f';{src}/personal/tests/PersonalReadsControls.mc' if has_controls else ''
    jungle = build_dir / 'check.jungle'
    jungle.write_text(f'project.manifest = manifest.xml\nbase.resourcePath = {src}/resources\n'
                      f'base.sourcePath = {src}/source;{ROOT}/watch/shared;BuildInfo.mc;PersonalCheck.mc;'
                      f'{src}/personal/tests/PersonalReadingsCheck.mc{controls}\n'
                      'base.excludeAnnotations = glanceView\n'
                      f'{DEVICE}.excludeAnnotations = $(base.excludeAnnotations);multilineBedtimeReminder\n')
    prg = build_dir / 'PERSONAL-CHECK.prg'
    log_path = build_dir / 'build.log'
    with log_path.open('w') as log:
        result = subprocess.run(['monkeyc', '-f', str(jungle), '-d', DEVICE, '-y', os.environ['CIQ_DEVELOPER_KEY'],
                                 '-o', str(prg), '-r', '-O', '3z'], stdout=log, stderr=subprocess.STDOUT, timeout=90)
    errors = re.findall(r'^ERROR: .*?/([A-Za-z][A-Za-z0-9]*\.mc):(\d+)(?:,\d+)?:', log_path.read_text(), re.M)
    locations = ', '.join(f'{name}:{line}' for name, line in errors)
    require(result.returncode == 0, 'check build failed' + (f' ({locations})' if locations else ''))
    return prg


def only(log, marker):
    hits = list(re.finditer(r'^PERSONAL ' + marker + r'$', log, re.M))
    require(len(hits) == 1, f'expected one PERSONAL {marker} observation')
    return hits[0]


def sanitized_failure(log):
    if 'Watchdog Tripped' in log:
        return 'watchdog tripped'
    if re.search(r'out of memory|memory error', log, re.I):
        return 'allocation error'
    failure = re.search(r'^PERSONAL FAIL (.*)$', log, re.M)
    if failure:
        # Test failures are static labels, never request URLs, headers or bodies.
        label = failure[1]
        if re.fullmatch(r'[A-Za-z0-9 ._()+/-]{1,100}', label) and not any(
                value in label for value in (fixture.API_KEY, fixture.WATCH_TOKEN)):
            return label
    frames = re.findall(r'\((?:[^()\n]*/)?([A-Za-z][A-Za-z0-9]*\.mc):(\d+)\)', log)
    locations = ', '.join(f'{name}:{line}' for name, line in frames[:8])
    return 'simulator reported an error' + (f' ({locations})' if locations else '')


def observations(mode, log):
    require(not re.search(FAILURE, log, re.I), sanitized_failure(log))
    done = only(log, f'done {mode}')
    samples = list(re.finditer(r'^PERSONAL sample (\w+) (\d+)$', log, re.M))
    expected_samples = [r.source for r in requests(mode)] + ['completion']
    require(len(re.findall(r'^PERSONAL sample\b', log, re.M)) == len(samples)
            and [m[1] for m in samples] == expected_samples, 'missing or out-of-order heap samples')
    used = [int(m[2]) for m in samples]
    require(all(0 < size < FOREGROUND_HEAP for size in used), 'foreground heap sample outside limit')
    require(samples[-1].end() < done.start(), 'completion sample must precede done marker')
    replies = list(re.finditer(r'^PERSONAL reply (\w+) (\d+) (-?\d+)$', log, re.M))
    expected_replies = [(r.source, -402 if mode == 'oversize' and i in (1, 2) else
                         204 if mode == 'morning-recommendation' and r.source == 'hrv' else 200)
                        for i, r in enumerate(requests(mode))]
    require(len(re.findall(r'^PERSONAL reply\b', log, re.M)) == len(replies)
            and [(m[1], int(m[3])) for m in replies] == expected_replies,
            'missing, out-of-order or unsuccessful Garmin reply')
    require(all(sample.end() < reply.start() < following.start()
                for sample, reply, following in zip(samples[:-1], replies, samples[1:])), 'reply sample order differs')
    summary = {'sampled_foreground_heap_bytes': max(used),
               'max_request_to_callback_ms': max((int(m[2]) for m in replies), default=0),
               'sdk_allocation_failures': sum(int(m[3]) in (-402, -403) for m in replies)}
    if mode == 'controls':
        require(only(log, 'readings controls 28').end() < done.start(), 'missing mapper controls')
    age_cases = list(re.finditer(r'^PERSONAL age case ([\w-]+)$', log, re.M))
    if mode == 'fitness-age':
        require([m[1] for m in age_cases] == [name for name, *_ in fixture.watch_age_cases()]
                and age_cases[-1].end() < done.start(), 'Fitness Age controls missing or out of order')
        summary['fitness_age_cases'] = len(age_cases)
    else:
        require(not age_cases, 'unexpected Fitness Age controls')
    indices = (list(range(LAST + 1)) if mode in ('reference', 'history', 'oversize') else [LAST - 1, LAST]
               if mode in (*fixture.MORNING_MODES, 'mismatch', 'opening') else [])
    days = {}
    day_matches = list(re.finditer(r'^PERSONAL day (\d+) (\S+) (\S+) (\S+) (\S+)$', log, re.M))
    require(len(re.findall(r'^PERSONAL day\b', log, re.M)) == len(day_matches)
            and [int(m[1]) for m in day_matches] == indices
            and (not indices or day_matches[-1].end() < done.start()), 'daily results missing or out of order')
    for m in day_matches:
        index = int(m[1])
        wanted = fixture.mode_expected(mode, index)
        fields = ','.join(str(wanted.get(k, '-')) for k in fixture.WATCH_FIELDS)
        require(m[2] == fields, f'normalized night differs at index {index}')
        days[index] = m.groups()[1:]
    if indices:
        recovery, debt, bedtime = days[LAST][1:]
        recommendation = mode == 'morning-recommendation'
        # The comparison fixture has neither a schedule nor confirmed local starts.
        require(debt == ('-' if recommendation else '11.2500') and bedtime == '-', 'final debt or bedtime differs')
        require(recovery == '-' if recommendation else re.fullmatch(r'\d+', recovery), 'Recovery availability differs')
    if mode in ('reference', 'history', 'oversize'):
        slot = fixture.RECOMMENDATION_SLOT
        require(days[slot][1:] == ('-', '-', '-'), 'recommendation-only slot has wrong derived fields')
        require(days[slot - 1][2] == '10.7251' and days[slot + 1][2] == '4.5000',
                'debt was not reset across the recommendation-only slot')
    fitness, fallback = None, None
    if mode in ('reference', 'history', 'oversize', 'weekly', 'opening'):
        fitness_mark = only(log, r'fitness ([\d,]+) ([\d,]+|-)')
        fitness = fitness_mark.groups()
        require(fitness_mark.end() < done.start(), 'fitness observed after completion')
    if mode == 'reference':
        fallback_mark = only(log, r'fallback (\d+)')
        require(fallback_mark.end() < done.start(), 'reference fallback observed after completion')
        fallback = int(fallback_mark[1])
    if mode in ('history', 'oversize'):
        require(only(log, 'wake text refused').end() < done.start(), 'missing text wake refusal')
        require(only(log, 'injection detected').end() < done.start(), 'missing injected HRV difference')
        require(only(log, 'nested wake ignored').end() < done.start(), 'missing undated wake control')
        summary['nested_wake_ignored'] = True
    if mode in ('history', 'oversize', *fixture.MORNING_MODES, 'mismatch', 'opening'):
        nights = only(log, r'nights (\d+) (\d+)')
        require(nights.end() < day_matches[0].start(), 'job completed after observing the stored days')
        summary.update(nights=int(nights[1]), progress=int(nights[2]))
    return days, fitness, fallback, summary


def compare_runs(results):
    baseline, fitness, fallback, _ = results['reference']
    history, imported_fitness, _, _ = results['history']
    require(history == baseline and imported_fitness == fitness, 'history differs from reference observations')
    require(results['oversize'][:2] == (baseline, fitness), 'narrow-window history differs from reference observations')
    for index in (LAST - 1, LAST):
        require(results['morning'][0][index] == results['opening'][0][index] == baseline[index],
                'two-day update differs from reference')
    mismatch = results['mismatch'][0][LAST]
    require(mismatch[2:] == baseline[LAST][2:] and mismatch[1] == str(fallback),
            'baseline-only need did not match the reference Recovery fallback')
    return {'history_matches_reference': True, 'morning_matches_reference': True,
            'injected_difference_detected': True, 'baseline_only_fallback_matches_reference': True}


def private_root():
    root = Path(os.environ.get('WATCH_PRIVATE_ROOT', '/'))
    require(root != Path('/') and root.is_absolute() and root.resolve() == root
            and Path.home() == root / 'home' and Path(os.environ.get('TMPDIR', '/')) == root / 'tmp'
            and Path(os.environ.get('CIQ_DEVELOPER_KEY', '/')) == root / 'developer.der'
            and Path(os.environ.get('XAUTHORITY', '/')) == root / 'Xauthority'
            and os.environ.get('WATCH_SIM_ISOLATED') == os.environ.get('WATCH_SIM_DISPLAY') == '1'
            and os.environ.get('WATCH_SIM_WAIT_FOR') and os.environ.get('RARING_HEAVY_SLOT'),
            'launch requires private watch isolation and the heavy pool')
    links = subprocess.check_output(['ip', '-o', 'link', 'show'], text=True, timeout=5).splitlines()
    require(len(links) == 1 and re.match(r'^\d+: lo:', links[0]), 'unexpected network interface')
    return root


def close_app(device, window, log, pid):
    private_root()
    info = Path.home() / f'.Garmin/ConnectIQ/Devices/{device}/simulator.json'
    esc = next(key['location'] for key in json.loads(info.read_text())['keys'] if key['id'] == 'esc')
    subprocess.run(['xdotool', 'mousemove', '--window', window, str(1 + esc['x'] + esc['width'] // 2),
                    str(26 + esc['y'] + esc['height'] // 2), 'click', '1'], check=True, timeout=10)
    subprocess.run([os.environ['WATCH_SIM_WAIT_FOR'], '--log', log, '--until', '^PERSONAL closed$',
                    '--pid', pid, '--timeout', '15'], check=True, stdout=subprocess.DEVNULL)


def installed_hash(temp=None, basename='PERSONAL-CHECK'):
    temp = Path(os.environ['TMPDIR']) if temp is None else temp
    prg = temp / 'com.garmin.connectiq/GARMIN/APPS/MEDIA' / f'{basename}.PRG'
    return hashlib.sha256(prg.read_bytes()).hexdigest()


def cold_launcher(env, workdir, basename='PERSONAL-CHECK'):
    # SDK 9.3.0's normal monkeydo install unlinks the object store. Keep its
    # console handling, but start the existing private package without pushes.
    sdk = Path(subprocess.check_output(['ciq-sdk-home'], text=True).strip())
    shell = workdir / 'shell'
    shell.write_text(r'''#!/bin/bash
if [[ $3 == push ]]; then
    case ${5//\"/} in
        0:/GARMIN/APPS/@PACKAGE@.prg|0:/GARMIN/APPS/@PACKAGE@.PRG|0:/GARMIN/Debug/@PACKAGE@.PRG.DEBUG.XML) exit 0;;
        *) echo 'Unexpected push during private restart' >&2; exit 1;;
    esac
fi
exec '''.replace('@PACKAGE@', basename) + shlex.quote(str(sdk / 'bin/shell')) + ' "$@"\n')
    launcher = workdir / 'monkeydo'
    launcher.write_text('#!/usr/bin/env bash\nexec ' + shlex.join([
        os.environ['WATCH_PRIVATE_CIQ_FHS'], 'java', '-classpath', str(sdk / 'bin/monkeybrains.jar'),
        'com.garmin.monkeybrains.monkeydodeux.MonkeyDoDeux']) + ' -f "$1" -d "$2" -s ' + shlex.quote(str(shell)) + '\n')
    for path in (shell, launcher):
        path.chmod(0o700)
    env['PATH'] = str(workdir) + ':' + env['PATH']


def launch(mode):
    require(mode in MODES, 'unknown check mode')
    root = private_root()
    require(mode != 'integration', 'run integration through the private foreground suite')
    # Preserve device and transport settings the SDK saves between launches.
    config = Path.home() / '.Garmin/ConnectIQ/simulator.ini'
    if not config.exists():
        config.write_text('UseHttpsRequirements=0\n')
    with PersonalServer(mode) as server, TemporaryDirectory(prefix=f'personal-{mode}-', dir=root) as temporary:
        workdir = Path(temporary)
        if mode in ('controls', 'controls-resume'):
            package = root / 'restart'
            if mode == 'controls':
                package.mkdir()
                build(mode, package, f'http://127.0.0.1:{server.server_port}')
            prg = package / 'PERSONAL-CHECK.prg'
        else:
            prg = build(mode, workdir, f'http://127.0.0.1:{server.server_port}')
        worker = Thread(target=server.serve_forever, daemon=True)
        worker.start()
        started = monotonic_ns()
        try:
            log_path = workdir / 'sim.log'
            env = {**os.environ, 'WATCH_SIM_TIME': f'{fixture.WATCH_TODAY} 08:00:00',
                   'WATCH_SIM_READY': f'^PERSONAL done {mode}$|{FAILURE}'}
            if mode in ('controls', 'controls-resume'):
                env.pop('WATCH_SIM_TIME')
                env['WATCH_SIM_READY'] = f'^PERSONAL done controls(-resume)?$|{FAILURE}'
                env.update(WATCH_SIM_WALK=str(Path(__file__).resolve()), WATCH_PERSONAL_CLOSE='1')
            if mode == 'controls-resume':
                require(installed_hash() == (package / 'installed.sha').read_text(), 'cold restart package changed')
                storage = Path(os.environ['TMPDIR']) / 'com.garmin.connectiq/GARMIN/APPS/DATA'
                for ext in ('DAT', 'IDX'):
                    path = storage / f'PERSONAL-CHECK.{ext}'
                    require(path.is_file() and path.stat().st_size > 0, 'cold restart object store missing')
                cold_launcher(env, workdir)
            with log_path.open('w') as log:
                result = subprocess.run(['scripts/watch-sim.sh', str(prg), DEVICE, str(workdir / 'final.png')],
                                        env=env, stdout=log, stderr=subprocess.STDOUT, timeout=135)
        finally:
            server.shutdown()
            worker.join()
        log = log_path.read_text(errors='replace')
        require(not re.search(FAILURE, log, re.I), sanitized_failure(log))
        if result.returncode and 'Simulator transport never started' in log:
            raise ValueError('simulator transport never started')
        observed = ', '.join(re.findall(r'^PERSONAL done ([a-z-]+)$', log, re.M))
        require(result.returncode == 0, f'simulator exited {result.returncode}' + (f' (observed {observed})' if observed else ''))
        require(server.rejected == 0, f'rejected {server.rejected} unexpected requests after {len(server.measurements)} accepted')
        require(len(server.measurements) == len(server.expected), 'simulator did not complete the ordered request list')
        results = observations(mode, log)
        if mode in ('controls', 'controls-resume'):
            require(observed == mode and only(log, 'closed').start() > only(log, f'done {mode}').end(),
                    'unexpected controls completion or close order')
            if mode == 'controls':
                (package / 'installed.sha').write_text(installed_hash())
            else:
                require(installed_hash() == (package / 'installed.sha').read_text(), 'cold restart reinstalled the app')
        results[3].update(requests=len(server.measurements),
                          wire_body_bytes=sum(row['bytes'] for row in server.measurements),
                          max_response_body_bytes=max((row['bytes'] for row in server.measurements), default=0),
                          elapsed_ms=(monotonic_ns() - started) // 1_000_000)
        if mode in fixture.MORNING_MODES:
            sizes = [row['bytes'] for row in server.measurements]
            if mode == 'morning':
                bounds = fixture.MORNING_BODY_MIN
                require(len(sizes) == len(bounds) and all(size >= lower for size, lower in zip(sizes, bounds)),
                        'representative replies no longer exercise the measured sizes')
            results[3]['representative_reply_bytes'] = sizes
        return results


def private_main(mode=None):
    require(mode is None or mode in MODES or mode in MEMORY_MODES, 'unknown check mode')
    results = {}
    comparison = {}
    integration_error = None
    selected = MODES if mode is None else ('controls', 'controls-resume') if mode == 'controls' else (mode,)
    root = private_root()
    for name in selected:
        if name == 'integration' or name in MEMORY_MODES:
            if mode is None:
                comparison.update(compare_runs(results))
                print('independent reader comparisons: passed', flush=True)
            app = importlib.import_module('watch-personal-app')
            runner = sys.modules[__name__]
            cases = {'memory': app.MEMORY_CASES, 'memory-leads': app.MEMORY_LEAD_CASES}.get(name)
            if name == 'memory-controls':
                measurements = app.controls(runner, root)
            else:
                measurements = app.suite(runner, root) if cases is None else app.suite(runner, root, cases=cases)
            failed = [case for case, checks in measurements.items() if checks == {'passed': False}]
            if failed:
                integration_error = ValueError(f'{name} cases failed: ' + ', '.join(failed))
            results[name] = {}, None, None, measurements
            print(f'{name}: {measurements["requests"]} replies', flush=True)
            continue
        # The SDK doesn't retry a bind on the last simulator's TIME_WAIT port.
        # Keep the private drive, but use fresh loopback transport per launch.
        try:
            result = subprocess.run(['unshare', '-rn', 'bash', '-c',
                                     'ip link set lo up && exec unshare --map-user="$1" --map-group="$2" "${@:3}"',
                                     '_', str(os.getuid()), str(os.getgid()),
                                     'python3', str(Path(__file__).resolve()), '--launch', name],
                                    check=True, stdout=subprocess.PIPE, text=True, timeout=235)
        except subprocess.TimeoutExpired as error:
            raise ValueError(f'{name}: timed out') from error
        except subprocess.CalledProcessError as error:
            raise ValueError(f'{name}: private launch exited {error.returncode}') from error
        days, fitness, fallback, measurements = json.loads(result.stdout)
        results[name] = {int(i): tuple(row) for i, row in days.items()}, fitness, fallback, measurements
        print(f'{name}: {results[name][3]["requests"]} replies, '
              f'{results[name][3]["sampled_foreground_heap_bytes"]} bytes sampled heap', flush=True)
    comparison.update((name, values[3]) for name, values in results.items())
    summary = json.dumps(comparison, indent=2) + '\n'
    importlib.import_module('watch-personal-app').scan_evidence(summary.encode())
    if 'WATCH_PRIVATE_EVIDENCE' in os.environ:
        (Path(os.environ['WATCH_PRIVATE_EVIDENCE']) / 'summary.json').write_text(summary)
    if integration_error is not None:
        raise integration_error


def main():
    global DEVICE
    args = sys.argv[1:]
    if os.environ.get('WATCH_PERSONAL_CLOSE') == '1' and len(args) == 4:
        close_app(*args)
        return
    if len(args) == 2 and args[0] == '--launch':
        print(json.dumps(launch(args[1])))
        return
    if args and args[0] in ('--consumer-fixture', '--consumer-tests'):
        root = private_root()
        part = importlib.import_module('watch-personal-app')
        if args[0] == '--consumer-fixture' and len(args) in (2, 3):
            part.consumer_fixture(sys.modules[__name__], root, *args[1:])
        elif args[0] == '--consumer-tests' and len(args) == 2:
            part.consumer_tests(sys.modules[__name__], root, args[1])
        else:
            raise ValueError('invalid private consumer arguments')
        return
    if len(args) == 4 and args[0] == '--foreground-phase':
        root = private_root()
        part = importlib.import_module('watch-personal-app')
        if part.held_bytes(args[1]):
            part.hold_case(args[1])
        if args[1] in part.CLOSED and args[2] == 'light' and any(turn.label == args[3] for turn in part.CLOSED[args[1]]):
            print(json.dumps(part.launch_closed(sys.modules[__name__], root, args[1], args[2], args[3])))
        elif args[1] in part.INSTALL:
            print(json.dumps(part.launch_install(sys.modules[__name__], root, args[1], args[2], args[3])))
        else:
            print(json.dumps(part.launch(sys.modules[__name__], root, args[1], args[2], args[3])))
        return
    require(not any(name.startswith('WATCH_PERSONAL_') for name in os.environ), 'caller Personal override is not allowed')
    device = []
    if args and args[0] == '--device':
        require(len(args) >= 2 and args[1] in ('fenix9prosolar47mm', 'fr970'), 'choose Solar or fr970 for the check')
        device, args = args[:2], args[2:]
        DEVICE = os.environ['WATCH_TEST_DEVICE'] = device[1]
    mode = None
    if len(args) >= 2 and args[0] == '--mode':
        mode, args = args[1], args[2:]
    if 'WATCH_PRIVATE_ROOT' in os.environ:
        require(not args, 'set evidence on watch-isolated.sh --private')
        private_main(mode)
        return
    require(len(args) <= 1, 'expected at most one evidence directory')
    if mode in (None, 'integration', *MEMORY_MODES):
        importlib.import_module('watch-personal-app').isolation_preflight(sys.modules[__name__])
    options = []
    if args:
        out = Path(args[0])
        require(out.is_absolute() and out == out.resolve(), 'evidence must be a canonical absolute directory')
        out.mkdir(parents=True, exist_ok=True)
        options = ['--evidence', str(out)]
    command = ['scripts/watch-isolated.sh', '--private', *options, '--', 'python3', str(Path(__file__).resolve())]
    os.execv(command[0], command + device + (['--mode', mode] if mode is not None else []))


if __name__ == '__main__':
    os.chdir(ROOT)
    try:
        main()
    except ValueError as error:
        sys.exit(f'Personal simulator check: {error}')
