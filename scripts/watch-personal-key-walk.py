"""Native watch walk expectations and input driver for watch-personal-key-check.py."""

from io import BytesIO
import json
from pathlib import Path
import subprocess
import time

from PIL import Image


NOW = 1797408000  # 2026-12-16 08:00 UTC
CLOCKS = {'light': '2026-12-16 08:00:00', 'dark': '2026-12-16 23:00:00'}
FRAMES = {'dashboard', 'menu', 'unconnected', 'connected', 'connected-again', 'stopped', 'stopped-again',
          'phone', 'checking', 'saved', 'rejected', 'unfinished', 'busy-gap', 'busy-held', 'busy-throttle'}


def phase(name, steps, *, seed='new', delivery='open', result='', accepted='none',
          reply=None, busy='', opening='', ordinary=(), closed_file='', theme='light'):
    return {'phase': name, 'stop': 'exit', 'settings': 'empty', 'accepted': accepted,
            'logicalPosts': int(reply is not None),
            'posts': [{'key': 'candidate', 'reply': reply}] if reply else [],
            'walk': {'steps': steps, 'seed': seed, 'delivery': delivery, 'result': result,
                     'busy': busy, 'opening': opening, 'ordinary': ordinary,
                     'closedFile': closed_file, 'theme': theme}}


def cases():
    enter = ['dashboard:start', 'menu:account']
    setup = [*enter, 'unconnected:start', 'intent']
    renew = [*enter, 'connected:renew', 'intent']
    stopped = [*enter, 'stopped:start', 'intent']
    save = ['checking:reply', 'saved:close']
    for theme in ('light', 'dark'):
        def case(p):
            yield {'name': p['phase'] + '-' + theme, 'phases': [p]}

        yield from case(phase('setup-open', [*setup, *save], accepted='candidate',
                              reply='ok', result='saved', theme=theme))
        yield from case(phase('cancel-setup', [*setup, 'phone:back', 'unconnected:close'], delivery='back', theme=theme))
        yield from case(phase('early-renewal', [*renew, *save], seed='accepted',
                              accepted='candidate', reply='ok', result='saved', theme=theme))
        yield from case(phase('expired-renewal', [*stopped, 'checking:reply', 'rejected:back', 'stopped-again:close'],
                              seed='stopped', accepted='oldKey', reply='rejected', result='rejected', theme=theme))
        yield from case(phase('failed-commit', [*renew, 'checking:reply', 'unfinished:close'], seed='accepted',
                              accepted='oldKey', reply='ok', result='unfinished', theme=theme))
        yield from case(phase('gap', [*renew, 'busy-gap:close'], seed='accepted',
                              accepted='oldKey', busy='gap', result='busy', theme=theme))
        yield from case(phase('held-foreground', [*renew, 'foreground-held', 'busy-held:close'], seed='accepted',
                              accepted='oldKey', busy='foreground', result='busy', theme=theme))
        yield from case(phase('throttle-reply', [*renew, 'checking:reply', 'busy-throttle:close'], seed='accepted',
                              accepted='oldKey', busy='reply', reply='throttled', result='busy', theme=theme))
        yield {'name': 'closed-setup-' + theme, 'phases': [
            phase('wait-for-phone', [*setup, 'phone:close'], delivery='wait', theme=theme),
            phase('setup-closed', ['dashboard', *save], seed='keep', delivery='closed', accepted='candidate',
                  reply='ok', result='saved', closed_file='correct', theme=theme),
        ]}

    # A key over the limit, delivered while the app is closed, is refused
    # without a request; the correct file after it validates and commits.
    yield {'name': 'closed-refusals', 'phases': [
        phase('wait-for-phone', [*setup, 'phone:close'], delivery='wait'),
        phase('refused-over-limit', ['dashboard', 'unfinished:close'], seed='keep',
              delivery='closed', closed_file='over-limit'),
        phase('setup-closed', ['dashboard', *save], seed='keep', delivery='closed', accepted='candidate',
              reply='ok', result='saved', closed_file='correct'),
    ]}
    # A delivered copy of the key in use makes no request, and the account still names it.
    yield {'name': 'same-key-closed', 'phases': [
        phase('renew-before-close', [*renew, 'phone:close'], seed='accepted', delivery='wait', accepted='oldKey'),
        phase('same-key-closed', [*enter, 'connected:close'], seed='keep', delivery='closed', accepted='oldKey',
              closed_file='same'),
    ]}

    yield {'name': 'expired-renewal-saved', 'phases': [
        phase('expired-renewal-saved', [*stopped, 'checking:reply', 'saved:back', 'connected-again:close'],
              seed='stopped', accepted='candidate', reply='ok', result='saved'),
        phase('expired-renewal-reopens', [*enter, 'connected:close'], seed='keep',
              delivery='none', accepted='candidate'),
    ]}
    yield {'name': 'held-background', 'phases': [
        phase('held-background', [*renew, 'background-held', 'busy-held:close'], seed='accepted',
              accepted='oldKey', busy='background', result='busy'),
    ]}
    yield {'name': 'existing-backoff', 'phases': [
        phase('existing-backoff', [*renew, 'busy-throttle:close'], seed='accepted', accepted='oldKey',
              busy='prethrottle', result='busy'),
    ]}
    yield {'name': 'read-again-and-sync-now', 'phases': [
        phase('read-and-sync', [*enter, 'connected:start', 'history-read', 'history-done:back',
                               'menu:sync', 'sync-read', 'sync-done:close'],
              seed='accepted', delivery='none', accepted='oldKey', ordinary=('history-read', 'sync-read')),
    ]}
    for control in ('continue', 'cancel', 'deny', 'throttle', 'close', 'competing', 'not-due'):
        launch_seed = phase('renew-before-close', [*renew, 'phone:close'], seed='accepted',
                            delivery='wait', accepted='oldKey')
        if control == 'deny':
            launch = phase('launch-denies', ['dashboard', 'busy-gap:close'], seed='keep', delivery='closed',
                           accepted='oldKey', busy='gap', result='busy', opening=control, closed_file='correct')
        elif control == 'close':
            launch = phase('launch-closes', ['dashboard', 'checking:close'], seed='keep', delivery='closed',
                           accepted='oldKey', reply='ok', opening=control, closed_file='correct')
        elif control == 'cancel':
            launch = phase('launch-cancels', ['dashboard', 'checking:reply', 'cancelled:close'],
                           seed='keep', delivery='closed', accepted='oldKey', reply='ok', opening=control, closed_file='correct')
        elif control == 'throttle':
            launch = phase('launch-throttles', ['dashboard', 'checking:reply', 'busy-throttle:close'],
                           seed='keep', delivery='closed', accepted='oldKey', reply='throttled', busy='reply',
                           result='busy', opening=control, closed_file='correct')
        else:
            read = {'continue': ('opening-read',), 'competing': ('history-read',), 'not-due': ()}[control]
            launch = phase('launch-' + control, ['dashboard', 'checking:reply', *read, 'saved:close'], seed='keep',
                           delivery='closed', accepted='candidate', reply='ok', result='saved', opening=control,
                           ordinary=read, closed_file='correct')
        phases = [launch_seed, launch]
        if control == 'close':
            # The check was cut off with nothing to resume; the account still names the old key.
            phases.append(phase('interrupted-reopen', [*enter, 'connected:close'], seed='keep',
                                delivery='closed', accepted='oldKey'))
        yield {'name': 'opening-' + control, 'phases': phases}


class WalkDriver:
    def __init__(self, phase, root, server, require, run, window, close):
        self.steps = list(phase['walk']['steps'])
        self.require = require
        self.run = run
        self.close = close
        self.server = server
        self.window = window
        self._window = None
        self.config = json.loads((Path.home() / '.Garmin/ConnectIQ/Devices/fenix9prosolar47mm/simulator.json').read_text())
        self.frames = root / 'frames' / phase['phase']
        self.frames.mkdir(mode=0o700, parents=True)
        self.last = None
        self.observed = []
        self.theme = phase['walk']['theme']

    @property
    def win(self):
        if self._window is None:
            self._window = self.window()
        return self._window

    def frame(self, before=None):
        rect = self.config['display']['location']
        x, y = 1 + rect['x'], 26 + rect['y']
        bounds = (x, y, x + rect['width'], y + rect['height'])
        until = time.monotonic() + 8
        previous = None
        while time.monotonic() < until:
            raw = subprocess.check_output(['import', '-window', self.win, 'png:-'],
                                          timeout=5, stderr=subprocess.DEVNULL)
            with Image.open(BytesIO(raw)) as image:
                self.require(image.width >= bounds[2] and image.height >= bounds[3], 'unexpected simulator window size')
                frame = image.convert('RGB').crop(bounds)
            pixels = frame.tobytes()
            if pixels == previous and pixels != before:
                return frame
            previous = pixels
        self.require(False, 'watch display did not reach the next frame')

    def press(self, name):
        pos = next(key['location'] for key in self.config['keys'] if key['id'] == name)
        x, y = 1 + pos['x'] + pos['width'] // 2, 26 + pos['y'] + pos['height'] // 2
        self.run(['xdotool', 'mousemove', '--window', self.win, str(x), str(y), 'click', '1'],
                 message='native watch button did not respond')

    def event(self, label):
        self.require(bool(self.steps), 'unexpected walk event')
        stage, _, action = self.steps.pop(0).partition(':')
        self.require(label == stage, f'expected walk event {stage}')
        self.observed.append(label)
        if stage == 'checking':
            self.require(self.server.post_received.wait(10), 'checking did not make its loopback request')
        if stage in FRAMES and (stage != 'dashboard' or action):
            frame = self.frame(self.last)
            self.require(frame.size == (260, 260), 'walk must render the 260 pixel watch display')
            if stage != 'menu':
                paper = (0, 0, 0)
                self.require(sum(pixel == paper for pixel in frame.getdata()) > 20000,
                             'watch did not render the requested theme')
            frame.save(self.frames / f'{len(self.observed):02}-{stage}.png')
            self.last = frame.tobytes()
        if action in ('account', 'sync'):
            # Menu2 provides no focus event or getter. Observe every native row change.
            # Garmin account is below Sync now, This morning, I'm sick and Bedtime reminder.
            for _ in range(4):
                self.press('down' if action == 'account' else 'up')
                self.last = self.frame(self.last).tobytes()
            self.press('enter')
        elif action == 'keep':
            # The goals screen opens on the first goal, and "Keep this week" is below the three.
            for _ in range(3):
                self.press('down')
                self.last = self.frame(self.last).tobytes()
            self.press('enter')
        elif action == 'renew':
            self.press('down')
            self.last = self.frame(self.last).tobytes()
            self.press('enter')
        elif action == 'start':
            self.press('enter')
        elif action == 'back':
            self.press('esc')
        elif action == 'reply':
            self.server.reply_ready.set()
        elif action == 'close':
            self.close()

    def finished(self):
        self.require(not self.steps, 'walk ended before its expected observations')
