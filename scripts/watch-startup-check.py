#!/usr/bin/env python3
"""Time native input and real page draws on a populated, private CIQ simulator."""

import argparse
from collections import deque
import importlib
from io import BytesIO
import json
import os
from pathlib import Path
import re
import selectors
import shutil
import subprocess
from time import monotonic_ns
from xml.etree import ElementTree

from PIL import Image

runner = importlib.import_module('watch-personal-check')
key_check = importlib.import_module('watch-personal-key-check')
APP = key_check.APP
DEVICES = ('fenix9prosolar47mm', 'fenix9pro47mm')
WALK = (('down', 'today'), ('down', 'stress'), ('up', 'today'), ('up', 'dashboard'),
        ('up', 'bigger'), ('swipe-down', 'trends'), ('swipe-down', 'week'), ('up', 'sleep'),
        ('up', 'stress'), ('up', 'today'), ('up', 'dashboard'),
        ('tap', 'week'), ('down', 'trends'), ('down', 'bigger'), ('down', 'dashboard'))
UP_FIRST = (('up', 'bigger'), ('down', 'dashboard'), *WALK)
# Generous ceilings to detect a stall, not a simulator-to-watch latency target.
MOVE_LIMIT_MS = 250
FIRST_INPUT_LIMIT_MS = 100


def build(root, device, mode, workload):
    source = root / 'source'
    shutil.copytree(APP / 'source', source)
    patch = key_check.replace_host
    patch(source / 'RaringApp.mc', 'function onAppInstall()', 'function wasInstalled()')
    patch(source / 'RaringApp.mc', 'function onAppUpdate() as Void { onAppInstall(); }',
          'function wasUpdated() as Void { wasInstalled(); }')
    # Only the foreground uses the fixture clock and the private transport.
    patch(source / 'RaringApp.mc', '        collectTemporal(now);\n        if (!PersonalReads.morning(now, method(:onMorning), false, true)) { Background.exit(null); }',
          '        Background.exit(null);')
    patch(source / 'Launch.mc', '        PersonalAppHost.enter();',
          '        StartupCheck.prepare();\n        PersonalAppHost.enter();')
    patch(source / 'RaringApp.mc', 'if (Store.keep) { PersonalAppHost.exit(); }',
          'if (Store.keep) { StartupCheck.close(); }')
    patch(source / 'Launch.mc', '        return Nav.first();',
          '        var entry = Nav.first();\n        StartupCheck.trace("initial-view");\n        return entry;')
    patch(source / 'Pages.mc', '    function turn(d) {',
          '    function turn(d) {\n        StartupCheck.input("turn " + d);')
    patch(source / 'Pages.mc', '    function tap(x, y) {\n        if (id',
          '    function tap(x, y) {\n        StartupCheck.input("tap");\n        if (id')
    patch(source / 'Pages.mc', '    function onUpdate(screen) {\n        var c',
          '    function onUpdate(screen) {\n        StartupCheck.trace("draw-begin " + StartupCheck.page(id));\n        var c')
    # This is the last draw operation, not a simulator screenshot or a host-side timing estimate.
    patch(source / 'Pages.mc', '        if (DEMO != null) {\n            var stats',
          '        StartupCheck.trace("draw " + StartupCheck.page(id));\n        if (DEMO != null) {\n            var stats')
    patch(source / 'MainView.mc', '    function step() as Void {',
          '    function step() as Void {\n        StartupCheck.trace("catch-begin");')
    patch(source / 'MainView.mc', '            Log.line("ERR catch-up " + e.getErrorMessage());',
          '            StartupCheck.trace("catch-error " + e.getErrorMessage());\n'
          '            Log.line("ERR catch-up " + e.getErrorMessage());')
    nav = source / 'MainView.mc'
    nav_source = nav.read_text()
    work = next(call for call in ('_collection.step(t)', '_collection.step(now())', 'Collect.run(now())')
                if call in nav_source)
    patch(nav, f'            done = {work};',
          f'            done = {work};\n            StartupCheck.trace("catch-end");\n'
          '            if (done) { StartupCheck.caughtUp(); }')
    patch(source / 'Account.mc', '        _opened = true;',
          '        _opened = true;\n        StartupCheck.trace("opening");')
    patch(source / 'Account.mc', '        Menu.refresh();\n    }\n\n    function weeklyDone',
          '        StartupCheck.openingDone(code);\n        Menu.refresh();\n    }\n\n    function weeklyDone')
    patch(source / 'Collect.mc', '        var done = read[1];',
          '        var done = read[1];\n        System.println("STARTUP " + System.getTimer() + " beats " + (now - from) + " " + (now - cursor));')
    patch(source / 'Collect.mc', '        var list = Source.activities(now);',
          '        System.println("STARTUP " + System.getTimer() + " activity-scan-begin");\n'
          '        var list = Source.activities(now);\n'
          '        System.println("STARTUP " + System.getTimer() + " activity-scan-end");')
    if work != 'Collect.run(now())':
        patch(nav, '    function step(now) {',
              '    function step(now) {\n        StartupCheck.trace("slice " + StartupCheck.slice(_phase));')
    # The profiling overlay is built only in private scratch.
    manifest = root / 'manifest.xml'
    tree = ElementTree.parse(APP / 'manifest.xml')
    tree.find(f'{{{key_check.NAMESPACE}}}application').set('id', 'b12b38a6f4244873a687780fb30bd427')
    ElementTree.register_namespace('iq', key_check.NAMESPACE)
    tree.write(manifest, encoding='unicode')
    (source / 'BuildInfo.mc').write_text('import Toybox.Lang;\n(:glance :background) const BUILD_ID = "startup-check";\n'
                                       '(:glance :background) var DEMO as Dictionary or Null = null;\n'
                                       f'const STARTUP_OFFLINE = {json.dumps(mode == "offline")};\n'
                                       f'const STARTUP_STRESS = {json.dumps(workload == "stress")};\n')
    replies = [runner.fixture.monkey_literal(runner.fixture.watch_payload(r.source, r.first, r.last,
                structured=True)) for r in runner.requests('morning')[1:]]
    (source / 'StartupReplies.mc').write_text('module StartupReplies {\n'
        '    function get(index) {\n        switch (index) {\n' + '\n'.join(
            f'            case {i}: return {body};' for i, body in enumerate(replies)) +
        '\n        }\n        return null;\n    }\n}\n')
    fixture = APP / 'tests/StartupCheck.mc'
    jungle = root / 'app.jungle'
    jungle.write_text(f'project.manifest = {manifest}\nbase.resourcePath = {APP}/resources\n'
                      f'base.sourcePath = {source};{key_check.ROOT}/watch/shared;{fixture}\n'
                      f'{device}.excludeAnnotations = glanceView;multilineBedtimeReminder\n')
    prg = root / 'STARTUP-CHECK.prg'
    command = ['monkeyc', '-f', str(jungle), '-d', device, '-y', os.environ['CIQ_DEVELOPER_KEY'], '-r', '-O', '2z', '-o', str(prg)]
    subprocess.run(command, check=True, timeout=90, stdout=subprocess.DEVNULL)
    return prg


class Walk:
    def __init__(self, device):
        self.win = key_check.simulator_window()
        info = Path.home() / f'.Garmin/ConnectIQ/Devices/{device}/simulator.json'
        config = json.loads(info.read_text())
        self.rect = config['display']['location']
        self.buttons = {key['id']: key['location'] for key in config['keys']}

    def move(self, x, y):
        return ['mousemove', '--window', self.win, str(x), str(y)]

    def pixels(self, previous=None):
        r = self.rect
        x, y = 1 + r['x'], 26 + r['y']
        bounds = (x, y, x + r['width'], y + r['height'])
        stable = None
        until = monotonic_ns() + 3_000_000_000
        while monotonic_ns() < until:
            raw = subprocess.check_output(['import', '-window', self.win, 'png:-'], timeout=3)
            with Image.open(BytesIO(raw)) as image:
                runner.require(image.width >= bounds[2] and image.height >= bounds[3], 'unexpected simulator window size')
                frame = image.convert('RGB').crop(bounds).tobytes()
            if frame == stable and frame != previous:
                return frame
            stable = frame
        raise ValueError('simulator display did not reach a different stable frame')

    def send(self, action):
        if action in self.buttons:
            pos = self.buttons[action]
            events = self.move(1 + pos['x'] + pos['width'] // 2, 26 + pos['y'] + pos['height'] // 2)
        else:
            rect = self.rect
            x, y = 1 + rect['x'], 26 + rect['y']
            if action == 'tap':
                events = self.move(x + rect['width'] * 65 // 100, y + rect['height'] * 65 // 100)
            else:
                cx = x + rect['width'] // 2
                events = self.move(cx, y + rect['height'] // 4) + ['mousedown', '1'] + self.move(cx, y + rect['height'] * 3 // 4)
                events += ['mouseup', '1']
        if not action.startswith('swipe'):
            events += ['mousedown', '1', 'mouseup', '1']
        sent = monotonic_ns()
        subprocess.run(['xdotool', *events], check=True, timeout=3)
        return sent


def exercise(root, prg, device, phase, mode, profile_only, first_swipe, interrupt=None):
    env = os.environ.copy()
    cold = phase == 'reopen'
    cut = interrupt if not cold else None
    opening_expected = not cold or interrupt is not None
    if cold:
        runner.cold_launcher(env, root, prg.stem)
    sim_env = {**env, 'LD_PRELOAD': os.environ['CIQ_FAKETIME'], 'FAKETIME': '@2026-12-16 12:00:00'}
    with (root / f'{phase}.sim.log').open('w+') as sim_log, \
            key_check.process(['simulator'], env=sim_env, cwd=root, stdout=sim_log) as sim:
        key_check.wait_for_listener(sim)
        with key_check.process(['monkeydo', str(prg), device], env=env, cwd=root, stdout=subprocess.PIPE) as app:
            with selectors.DefaultSelector() as poll:
                poll.register(app.stdout, selectors.EVENT_READ)
                deadline = monotonic_ns() + 45_000_000_000
                pending = b''
                trace, moves = [], []
                messages = deque(maxlen=12)
                walk = frame = sent = started = None
                stage = 'early'
                steps = list(UP_FIRST if mode == 'offline' or first_swipe else WALK)
                if first_swipe:
                    steps[0] = ('swipe-down', 'bigger')
                caught = requested = closing = False
                slice_name = None
                matching_slices = 0
                opening_done = not opening_expected
                page = 'dashboard'
                first_input_ms = None
                while poll.select(max(0, (deadline - monotonic_ns()) / 1e9)):
                    chunk = os.read(app.stdout.fileno(), 8192)
                    if not chunk:
                        break
                    pending += chunk
                    while b'\n' in pending:
                        raw, pending = pending.split(b'\n', 1)
                        line = raw.rstrip(b'\r').decode(errors='replace')
                        if re.search(runner.FAILURE, line, re.I):
                            raise ValueError(f'{line}\n{pending.decode(errors="replace")[:1200]}\n{trace[-12:]}')
                        if not line.startswith('STARTUP '):
                            messages.append(line)
                            continue
                        _, t, event = line.split(' ', 2)
                        t = int(t)
                        trace.append([t, event])
                        if event == 'closed':
                            if cut:
                                runner.require(closing and not caught, 'did not close during catch-up')
                                _, remaining, workout = next(line.split() for _, line in trace if line.startswith('saved '))
                                runner.require((int(remaining) == 0) == (cut != 'heart rate')
                                               and int(workout) == (cut == 'activity tally'),
                                               'closed outside the intended partially saved state')
                            elif not profile_only:
                                runner.require(first_input_ms <= FIRST_INPUT_LIMIT_MS, f'first input was not early: {first_input_ms} ms')
                                runner.require(moves[0]['before_caught_up'], 'first input did not turn a page during catch-up')
                                runner.require(not opening_expected or any(m['pending'] for m in moves), 'no page turned with Garmin pending')
                                runner.require(max(m['host_ms'] for m in moves) <= MOVE_LIMIT_MS, 'a page turn stalled')
                            return {'trace': trace, 'moves': moves, 'first_input_after_draw_ms': first_input_ms}
                        if event.startswith('catch-error'):
                            raise ValueError(f'{event}: {trace[-12:]}')
                        if event == 'caught-up':
                            caught = True
                        if cut:
                            if event == 'draw dashboard' and walk is None:
                                walk = Walk(device)
                            if event.startswith('slice '):
                                slice_name = event.removeprefix('slice ')
                            # The first scan callback only opens the iterator.
                            if event == 'catch-end' and slice_name == cut:
                                matching_slices += 1
                                if matching_slices == (2 if cut == 'activity scan' else 1):
                                    runner.require(walk is not None, 'no dashboard to close')
                                    closing = True
                                    walk.send('esc')
                            continue
                        if event == 'request 1':
                            requested = True
                        if event.startswith('opening-done '):
                            opening_done = True
                        if event.startswith(('turn ', 'tap')) and sent is not None:
                            if started is not None:
                                raise ValueError('one gesture reached the delegate more than once')
                            started = t
                        if event.startswith('draw '):
                            drawn = event.removeprefix('draw ')
                            if walk is None and drawn == 'dashboard':
                                first_draw = monotonic_ns()
                                walk = Walk(device)
                                sent = walk.send(steps[0][0])
                                first_input_ms = round((sent - first_draw) / 1e6, 1)
                                continue
                            if drawn != page:
                                if sent is None or drawn != steps[0][1] or started is None:
                                    raise ValueError(f'unexpected page {drawn} after {page}')
                                action, page = steps.pop(0)
                                draw_ms = (monotonic_ns() - sent) / 1e6
                                try:
                                    frame = walk.pixels(frame)
                                except ValueError as error:
                                    raise ValueError(f'{stage} {action} to {drawn}: {error}') from error
                                moves.append({'page': drawn, 'action': action, 'stage': stage, 'before_caught_up': not caught,
                                              'pending': requested and not opening_done, 'host_ms': round(draw_ms, 1),
                                              'visible_ms': round((monotonic_ns() - sent) / 1e6, 1),
                                              'delegate_to_draw_ms': t - started})
                                started = None
                                sent = walk.send(steps[0][0]) if steps else None
                        if not steps and stage == 'early' and caught and (not opening_expected or requested):
                            stage = 'repeat'
                            steps = list(WALK)
                            sent = walk.send(steps[0][0])
                        if not steps and stage == 'repeat' and opening_done and not closing:
                            closing = True
                            walk.send('esc')
                sim_log.seek(0)
                simulator = deque((line.rstrip() for line in sim_log), maxlen=12)
                raise ValueError(f'{device}/{phase} stopped after {len(moves)} moves: {trace[-24:]}\n'
                                 f'monkeydo ({app.poll()}): {list(messages)}\n'
                                 f'simulator ({sim.poll()}): {list(simulator)}')


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument('device', choices=DEVICES)
    args.add_argument('mode', choices=('offline', 'pending'))
    args.add_argument('--workload', choices=('ordinary', 'stress'), default='stress')
    args.add_argument('--profile-only', action='store_true', help='measure an older build without enforcing early-work overlap')
    args.add_argument('--first-swipe', action='store_true', help='swipe down rather than pressing a button at first draw')
    args.add_argument('--interrupt', choices=('heart rate', 'activity scan', 'activity tally'),
                      help='close the first launch during this slice, then walk the reopened app')
    options = args.parse_args()
    if options.interrupt and (options.workload != 'stress' or options.profile_only):
        args.error('--interrupt requires the stress workload and normal checks')
    root = runner.private_root() / 'startup-check'
    root.mkdir()
    prg = build(root, options.device, options.mode, options.workload)
    result = {}
    for phase in ('launch', 'reopen'):
        result[phase] = exercise(root, prg, options.device, phase, options.mode, options.profile_only,
                                 options.first_swipe, options.interrupt)
        runner.require(result[phase]['trace'][0][1] == phase, 'reopen did not preserve installed history')
    summary = json.dumps(result, indent=2)
    if 'WATCH_PRIVATE_EVIDENCE' in os.environ:
        (Path(os.environ['WATCH_PRIVATE_EVIDENCE']) / 'startup.json').write_text(summary + '\n')
    print(summary)


if __name__ == '__main__':
    main()
