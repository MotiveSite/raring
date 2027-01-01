"""Scratch foreground app and native input walk for watch-personal-check.py."""

from base64 import b64decode
from dataclasses import dataclass, replace as replace_value
import hashlib
import html
import importlib
import json
import os
from pathlib import Path
import re
import selectors
import shutil
import signal
import subprocess
import sys
import tempfile
from threading import Event, Thread
from time import monotonic
from xml.etree import ElementTree

key_check = importlib.import_module('watch-personal-key-check')
key_walk = key_check.walk_module()
ROOT = key_check.ROOT
APP = key_check.APP
FIXTURE = importlib.import_module('personal-fixtures')
APP_ID = 'c23780f58af444fab605f6fc4d0f3e65'
BASENAME = key_check.BASENAME
PORT = 22346
CONSUMER_ID = '2bec8b08c7ff4b9fa8e977b9ab09b461'
PUBLICATION_FILE = 'app-publication.json'
THEMES = ('dark', 'light')
# closed-faults and closed-reminder save no choice, so the reminder is on at 60; closed-sleep-trial has saved Off.
STORED_LEADS = {'closed-faults-off': 0, **{f'closed-faults-{lead}': lead for lead in (30, 60, 90)}}
REMINDER_LEADS = {f'closed-reminder-{lead}': lead for lead in (30, 60, 90)}
# Whether the SDK delivers a reply depends on where the heap's free blocks fall, which a prober's reading
# doesn't show: these turns run again with the service holding more, and every size has to deliver.
# 104 B is a size a reply has failed at between those steps. The sizes are the added array's: its header and
# the service's field for it put 48 B more than that in the heap.
LAYOUT_EXTRA = (0, 104, *range(128, 1025, 128))
# Short sequences that end in a measured resume, with every saved choice, -1 for none: a finished morning's
# two-hour recheck, and a morning whose HRV was not ready (204) or failed, at the next pass.
SEQUENCE_NAMES = ('closed-recheck', 'closed-hrv-pending', 'closed-hrv-failed')
SEQUENCE_LEADS = {f'{case}{suffix}': (case, lead) for case in SEQUENCE_NAMES
                  for suffix, lead in (('', -1), ('-off', 0), ('-30', 30), ('-60', 60), ('-90', 90))}
LAYOUT = {f'{case}_{extra}': (case, label, extra)
          for label, cases in (('late-night-sync', ('closed-sleep-trial', 'closed-reminder', *REMINDER_LEADS)),
                               ('resume', ('closed-faults', *STORED_LEADS, *SEQUENCE_LEADS)))
          for case in cases for extra in LAYOUT_EXTRA}
# The standing gate sweeps no saved choice and saved Off. The other leads are swept as well when service,
# reminder or request code changes.
LEAD_LAYOUT = tuple(name for name, (case, _, _) in LAYOUT.items()
                    if case in REMINDER_LEADS or STORED_LEADS.get(case) or SEQUENCE_LEADS.get(case, ('', 0))[1] > 0)
# closed-reminder's late sync catches a sleep reply the measured spare does not: it depends on heap layout.
MEMORY_CASES = ('closed-structured', 'closed-empty-ring', 'closed-faults', 'closed-recommendation', 'closed-reminder',
                *STORED_LEADS, *(name for name, (_, lead) in SEQUENCE_LEADS.items() if lead <= 0),
                *(name for name in LAYOUT if name not in LEAD_LAYOUT))
MEMORY_LEAD_CASES = (*MEMORY_CASES, *(name for name, (_, lead) in SEQUENCE_LEADS.items() if lead > 0), *LEAD_LAYOUT)
# A clean morning, the recheck and both HRV sequences, and the longer sequence of failures: what the probed
# measurement is checked against with memory held in an unprobed service.
CONTROL_CASES = ('closed-structured', *SEQUENCE_NAMES, 'closed-faults')
SERVICE_HEAP = 57_344
# Under load the simulator sometimes restarts without what the previous turn stored, and that turn runs again.
STORE_LOST = "the simulator lost the previous turn's store"
# How a phase ends when the simulator never listened, before any product code ran.
NO_TRANSPORT = 'simulator transport did not start'
# Every reply must be delivered with this much spare; the goal is twice as much.
SPARE_FLOOR = 1024
SPARE_GOAL = 2048


@dataclass(frozen=True)
class Turn:
    label: str
    second: int
    steps: int = 0
    reply: str = ''
    # Measure each reply's spare memory in this turn: the case also runs as `<case>-spare`.
    measure: bool = False
    # The watch still holds a token from an earlier turn, so this one asks for none.
    kept: bool = False


CLOSED = {
    'closed-structured': (Turn('representative', 21600, reply='structured', measure=True), Turn('already-complete', 23400)),
    'closed-no-key': (Turn('no-key', 21600, 20),),
    'closed-competition': (Turn('foreground-held', 21600), Turn('gate-expired', 21721, reply='token-403')),
    # From 04:00 to noon every other five-minute pass asks; at other times of day one in an hour.
    'closed-morning': (
        Turn('night', 10800, reply='token-403'), Turn('within-hour', 13800),
        Turn('morning-start', 14400, reply='token-403'), Turn('within-gap', 14700, 80),
        Turn('next-pass', 15000, 160, 'token-403'), Turn('late-morning', 42900, reply='token-403'),
        Turn('after-noon', 43500, 240), Turn('an-hour-on', 46500, reply='token-403'),
    ),
    'closed-faults': (Turn('throttled', 20400, 20, 'throttle-429'), Turn('backed-off', 22199, 40),
                      Turn('allocation', 22200, 40, 'allocation'), Turn('oversize', 23100, 60, 'oversize', kept=True),
                      Turn('string-bound', 24000, 80, 'string-bound', kept=True),
                      Turn('resume', FIXTURE.BINNING_CLOCK, 100, 'structured', measure=True, kept=True), Turn('settled', 27600)),
    'closed-empty-ring': (Turn('first-pass', FIXTURE.BINNING_CLOCK, reply='structured', measure=True), Turn('settled', 27600)),
    # A sleep recommendation and HTTP 204 for HRV are not measured inputs.
    'closed-recommendation': (Turn('recommendation', 21600, reply='recommendation', measure=True),
                              Turn('not-yet', 22000), Turn('still-waiting', 22500, reply='recommendation', kept=True)),
    # All three expired notification paths occur before the existing two-hour recheck is due.
    'closed-sleep-trial': (Turn('late-night-sync', 19 * 3600 + 2400, reply='structured'),
                          Turn('lead-90-silent', 20 * 3600 + 1800), Turn('lead-60-silent', 21 * 3600),
                          Turn('lead-30-silent', 21 * 3600 + 1800), Turn('verify-silent', 21 * 3600 + 2100)),
    'closed-reminder': (Turn('late-night-sync', 19 * 3600 + 2400, reply='structured'),
                        Turn('before-cue', 21 * 3600 - 300), Turn('registered-cue', 21 * 3600),
                        Turn('still-in-window', 21 * 3600 + 300), Turn('after-cue', 21 * 3600 + 900)),
    'closed-stop-and-settings': (
        Turn('get-401', 21600, reply='get-401'), Turn('token-403', 23400, reply='token-403'),
        Turn('token-401', 25200, reply='token-401'), Turn('stopped', 27000),
        Turn('stopped-with-setting', 28800), Turn('service-after-clear', 30600),
    ),
}
_RESUME = Turn('resume', FIXTURE.BINNING_CLOCK, 100, 'structured', measure=True, kept=True)
SEQUENCES = {
    'closed-recheck': (Turn('morning', FIXTURE.BINNING_CLOCK, 20, 'structured'),
                       replace_value(_RESUME, second=FIXTURE.BINNING_CLOCK + 7200),
                       Turn('settled', FIXTURE.BINNING_CLOCK + 7800)),
    'closed-hrv-pending': (Turn('pending', FIXTURE.BINNING_CLOCK - 600, 20, 'hrv-204'), _RESUME, Turn('settled', 27600)),
    'closed-hrv-failed': (Turn('failed', FIXTURE.BINNING_CLOCK - 600, 20, 'hrv-500'), _RESUME, Turn('settled', 27600)),
}
# The service bins a night's heart rate itself in these: its collector reads minutely samples.
BINNING = ('closed-faults', 'closed-empty-ring')
SLEEP_CASES = ('closed-sleep-trial', 'closed-reminder', *REMINDER_LEADS)
# A case with a measured turn runs again as `<case>-spare`: an image that also holds the prober, which
# measures that turn's replies and leaves every other turn as it is.
CLOSED.update({f'{case}-spare': turns for case, turns in CLOSED.items() if any(turn.measure for turn in turns)})
# A binning case also runs as `<case>-nofeed`: the same image without the test code that feeds the service
# its heart rate. Its `-spare` twin measures the SDK history path; `-feed-spare` measures
# the same traffic with the synthetic iterator resident, without charging the iterator back.
CLOSED.update({f'{case}-nofeed': CLOSED[case] for case in BINNING})
CLOSED.update({f'{case}-feed-spare': CLOSED[case] for case in BINNING})
for case in STORED_LEADS:
    CLOSED[case] = CLOSED[f'{case}-feed-spare'] = CLOSED['closed-faults']
for name, (case, _) in SEQUENCE_LEADS.items():
    CLOSED[name] = CLOSED[f'{name}-feed-spare'] = SEQUENCES[case]
# The same turns as the case it repeats, so that the image differs by the extra bytes alone.
CLOSED.update({name: CLOSED['closed-reminder' if case in REMINDER_LEADS else case]
               for name, (case, _, _) in LAYOUT.items()})


# Cases that show how the temporal event gets registered when the app is not opened as before.
# `install-update` installs a changed package over the first, which only the SDK knows how to name.
INSTALL = {'install-registers': ('install',), 'install-update': ('first', 'changed'),
           'glance-registers': ('glance',), 'glance-keeps-registration': ('glance',)}


def base_case(case):
    return case.partition('_')[0].removesuffix('-feed-spare').removesuffix('-spare').removesuffix('-nofeed')


def scenario(case):
    base = base_case(case)
    if base in SEQUENCE_LEADS:
        return SEQUENCE_LEADS[base][0]
    return 'closed-faults' if base in STORED_LEADS else 'closed-reminder' if base in REMINDER_LEADS else base


def stored_lead(case):
    base = base_case(case)
    return SEQUENCE_LEADS[base][1] if base in SEQUENCE_LEADS else (STORED_LEADS | REMINDER_LEADS).get(base, -1)


def fed(case):
    """Whether the service of a closed case is fed heart rate by test code."""
    return (scenario(case) in (*BINNING, *SEQUENCE_NAMES)
            and case.partition('_')[0] in (base_case(case), f'{base_case(case)}-feed-spare'))


def held_bytes(case):
    """What a direct control, `<case>_hold<bytes>`, holds in its measured turns; 0 for any other case."""
    return int(case.partition('_hold')[2] or 0)


def hold_case(case):
    """Registers a direct control: the unprobed case, its service holding that much more while measured."""
    base = case.partition('_hold')[0]
    if base not in CLOSED or held_bytes(case) <= 0 or held_bytes(case) % 8:
        raise ValueError(f'{case}: not a held-memory control of a closed case')
    CLOSED[case] = CLOSED[base]


def run_turns(case):
    """The turns of a closed case that run: a layout case or a control stops at the turn it repeats."""
    turns = CLOSED[case]
    last = LAYOUT[case][1] if case in LAYOUT else None
    if held_bytes(case):
        last = [turn.label for turn in turns if turn.measure][-1]
    return turns[:[turn.label for turn in turns].index(last) + 1] if last else turns


def turn_settings(case):
    """What the foreground leaves for each turn of the service: its number, clock, steps, whether its replies
    are probed and how much more it holds."""
    return [[index, turn.second, turn.steps, turn.measure and case.endswith('-spare'),
             held_bytes(case) if turn.measure else 0] for index, turn in enumerate(CLOSED.get(case, ()))]


def phases(case):
    if case in INSTALL:
        return [(phase, ()) for phase in INSTALL[case]]
    arm = ('dashboard:start', 'menu:account', 'unconnected:start', 'phone:close')
    complete = ('checking:reply', 'key-accepted', 'progress', 'history-count', 'all-read:close')
    if case == 'fresh-install':
        return [('fresh-install', ('goals:keep', 'dashboard:start', 'menu:account', 'unconnected:close'))]
    if case == 'first-save-open':
        return [('open', (*arm[:-1], 'phone:deliver', *complete))]
    if case == 'first-save-closed':
        return [('arm', arm), ('cold-save', complete)]
    if case == 'history-and-renewal':
        return [('interrupt-import', (*arm[:-1], 'phone:deliver', *complete[:3], 'history-point:kill')),
                ('resume-import', ('dashboard:start', 'menu:account', 'history-error:start', 'retry-age:start', 'history-stopped:close')),
                ('renew-import', ('dashboard:start', 'menu:account', 'stopped:start', 'phone:deliver', 'checking:reply',
                                  'rejected:back', 'stopped-again:start', 'phone:deliver', 'checking:reply', 'saved:back',
                                  'all-read:back', 'menu:start', 'all-read-again:back', 'connected:start', 'history-denied:start', 'history-throttled:start', 'history-error:back',
                                  'history-dismissed:back', 'menu:start', 'connected:renew', 'renew-phone:back',
                                  'renew-cancelled:back', 'menu:sync', 'synced:close'))]
    if case == 'sync-stop-renewal':
        return [('sync-stop-renewal', ('dashboard:start', 'menu:start', 'sync-held:account', 'connected:start',
                                      'history-denied', 'history-stopped:start', 'phone:deliver', 'checking:reply',
                                      'saved', 'import:back', 'resumed:close'))]
    if case == 'missed-night':
        return [('missed-night', ('dashboard:start', 'menu:account', 'connected:renew', 'phone:deliver',
                                  'checking:reply', 'saved', 'import:back', 'caught-up:close'))]
    if case == 'foreground-weekly':
        return [('weekly', ('weekly:close',))]
    if case == 'history-across-midnight':
        # Killed between the two dates of a night's window, then resumed.
        return [('interrupt-midnight', ('history-point:kill',)), ('resume-midnight', ('midnight-filled:close',))]
    if case == 'fill-on-open':
        return [('fill', ('filled:close',)), ('fill-reopen', ('quiet:close',)), ('fill-third', ('quiet:close',))]
    if case == 'gate-and-results':
        renew = ('connected:renew', 'phone:deliver')
        return [('gate', ('dashboard:start', 'menu:account', *renew, 'same-key:back', *renew, 'busy-gap:back',
                          *renew, 'checking:reply', 'busy-throttle:close')),
                ('gate-reopen', ('dashboard:start', 'menu:account', *renew, 'checking:reply', 'unfinished:back',
                                 *renew, 'checking:reply', 'unfinished:back', *renew, 'unfinished:back',
                                 *renew, 'checking:reply', 'unfinished:back', *renew, 'busy-held:back',
                                 *renew, 'held-check:back', *renew, 'checking:reply', 'unfinished:close'))]
    if case == 'gate-competition':
        return [('competition', (*arm[:-1], 'phone:deliver', 'checking:reply', 'saved:back',
                                 'menu:sync', 'synced:close')),
                ('competition-reopen', ('import-resumed:close',))]
    if case == 'isolation':
        return [('isolate', ('dashboard:start', 'menu:account', 'unconnected:close'))]
    if case == 'app-publication':
        return [('publication', ('published:close',)), ('publication-glance', ('glance-fresh',))]
    if case == 'closed-stop-and-settings':
        return [(turn.label, ()) for turn in CLOSED[case][:-1]] + [
            ('glance-residue', ('glance-passive',)), ('foreground-clear', ('cleared:close',)),
            ('glance-cleared', ('glance-passive',)), ('service-after-clear', ())]
    raise ValueError('unknown foreground walk')


# The dates read for the nights 51, 52, 55, 56, 57 and 58 of `fill-on-open` (night n touches dates n - 1 and n):
# nights 56 and 57 have windows of 12 h and 24 h, the most pairs a reply callback has to bin.
FILL_DATES = (50, 51, 52, 54, 55, 56, 57, 58)
# These phases answer their token request without waiting for a key walk.
SELF_STARTED = ('resume-import', 'weekly', 'competition-reopen', 'interrupt-midnight', 'resume-midnight', 'fill', 'fill-reopen')


def case_requests(runner, phase):
    ordered = runner.requests('history')
    token = ordered[0]
    new_token = replace_value(token, authorization='ApiKey ' + FIXTURE.RENEWAL_KEY)
    age = next(i for i, request in enumerate(ordered) if request.source == 'age')
    if phase in ('fresh-install', 'arm', 'isolate', 'publication', 'publication-glance', 'glance-residue', 'foreground-clear', 'glance-cleared'):
        return [], {}
    if phase == 'interrupt-import':
        return [token, *ordered[:2]], {}
    if phase == 'resume-import':
        pending = [token, ordered[2], token, *ordered[2:age + 1], token]
        return pending, {1: (500, None), len(pending) - 2: (500, None),
                         len(pending) - 1: (401, None)}
    if phase == 'renew-import':
        renewed = [new_token, new_token, new_token, *ordered[age:]]
        reads = [new_token, ordered[1], ordered[2], new_token, ordered[2]]
        return [*renewed, *reads, new_token, *runner.requests('mismatch')[1:]], {
            0: (401, None), len(renewed) + 2: (429, None), len(renewed) + 4: (500, None)}
    if phase == 'sync-stop-renewal':
        return [token, new_token, new_token, ordered[2]], {0: (401, None), 3: (500, None)}
    if phase == 'missed-night':
        last = runner.LAST
        # The night that ends today reads the two dates its window touches.
        return [new_token, new_token, *(runner.read_request(kind, last, last) for kind in ('sleep', 'hrv')),
                *(runner.read_request('hr', n, n) for n in (last - 1, last)), *ordered[age:age + 2],
                *(request for request in ordered if request.source == 'weight')], {}
    if phase == 'interrupt-midnight':
        return [token, *(runner.read_request('hr', n, n) for n in (runner.LAST - 2, runner.LAST - 1))], {}
    if phase == 'resume-midnight':
        # The token held from the interrupted launch serves the resumed one.
        # The import ends with its weight dates.
        return [*(runner.read_request('hr', n, n) for n in (runner.LAST - 1, runner.LAST)), *ordered[age:age + 2],
                *(request for request in ordered if request.source == 'weight')], {}
    if phase == 'fill':
        # Night 58 is missing, so its sleep and HRV come first. Then nights 51, 52, 55, 56, 57 and 58, oldest first:
        # night 52 has no estimate and a date two nights share is read once.
        return [token, runner.read_request('sleep', 58, 58), runner.read_request('hrv', 58, 58),
                *(runner.read_request('hr', n, n) for n in FILL_DATES)], {}
    if phase == 'fill-reopen':
        # Opening reads the recent weights, then every older date not yet read.
        last = runner.LAST
        return [runner.read_request('weight', last - 14, last), *(
            runner.read_request('weight', max(first - 13, last - 99), first)
            for first in range(last - 15, last - 100, -14))], {}
    if phase == 'fill-third':
        return [], {}
    if phase == 'weekly':
        return [new_token, runner.requests('weekly')[1]], {}
    if phase == 'gate':
        return [new_token], {0: (429, None)}
    if phase == 'gate-reopen':
        return [new_token] * 4, {0: (500, None), 1: (403, None), 3: (403, None)}
    if phase == 'competition':
        return [token, *runner.requests('mismatch')], {}
    if phase == 'competition-reopen':
        return ordered[1:], {}
    return [token, *ordered], {}


def replace(source, before, after):
    if source.count(before) != 1:
        raise ValueError('private foreground overlay anchor changed')
    return source.replace(before, after)


def overlay(name, source, case=None):
    def patch(before, after):
        nonlocal source
        source = replace(source, before, after)

    registered = ('var r = Background.getTemporalEventRegisteredTime();\n        System.println("APP %s registered=" + '
                  '(r == null ? "none" : r instanceof Time.Moment ? "moment " + r.value() : "duration " + r.value()) + '
                  '" activity=" + Background.getActivityCompletedEventRegistered());')
    if name == 'RaringApp.mc' and case in INSTALL:
        # The shipped install handlers stay as they are; the cases only report around them.
        patch('        Background.exit(null);\n    }\n\n    function onAppUpdate() as Void { onAppInstall(); }',
              '        ' + registered % 'install' + '\n        Background.exit(null);\n    }\n\n'
              '    function onAppUpdate() as Void { System.println("APP update"); onAppInstall(); }')
        patch('function onStop(state as Dictionary or Null) as Void { if (_exit != null) { _exit.invoke(); } }',
              'function onStop(state as Dictionary or Null) as Void { System.println("APP stop"); if (_exit != null) { _exit.invoke(); } }')
        # What the scheduled service turns do is the shipped code; these lines only mark where a turn starts and ends.
        patch('    function onTemporalEvent() as Void {\n', '    function onTemporalEvent() as Void {\n        System.println("APP service temporal start");\n')
        patch('false, true)) { finishTemporal(); }', 'false, true)) { System.println("APP service temporal done"); finishTemporal(); }')
        patch('(activity as { :sport as Activity.Sport, :subSport as Activity.SubSport }) as Void {\n',
              '(activity as { :sport as Activity.Sport, :subSport as Activity.SubSport }) as Void {\n        System.println("APP service activity start");\n')
        patch('        Collect.run(now);\n        Background.exit(null);', '        Collect.run(now);\n        System.println("APP service activity done");\n        Background.exit(null);')
        if case == 'glance-registers':
            # Only the glance registers in this case: the app was never installed or updated.
            patch('function onAppInstall()', 'function wasInstalled()')
            patch('function onAppUpdate() as Void { System.println("APP update"); onAppInstall(); }', 'function wasUpdated() as Void { }')
    elif name == 'Glance.mc' and case in INSTALL:
        patch('{ Background.registerForTemporalEvent(', '{ System.println("APP glance registers temporal"); Background.registerForTemporalEvent(')
        patch('{ Background.registerForActivityCompletedEvent(); }\n',
              '{ System.println("APP glance registers activity"); Background.registerForActivityCompletedEvent(); }\n        ' + registered % 'glance' + '\n')
    elif name == 'RaringApp.mc':
        if case in LAYOUT and LAYOUT[case][2]:
            patch('class RaringService extends System.ServiceDelegate {\n',
                  'class RaringService extends System.ServiceDelegate {\n'
                  f'    private var _extra = new [{LAYOUT[case][2]}]b;\n')
        adapter = 'PersonalServiceTransport' if case in CLOSED else 'PersonalPassiveTransport'
        patch('function getServiceDelegate() { return [new RaringService()]; }',
              f'function getServiceDelegate() {{ Connect.transport = new {adapter}(); return [new RaringService()]; }}')
        if case == 'app-publication':
            # The first pass, before the app has opened and with the weekly review due, reads the synthetic day.
            patch('    function collectTemporal(now) {\n        Collect.run(now);\n    }',
                  '''    function collectTemporal(now) {
        Source.feed = method(:noPulse);
        Source.activityFeed = method(:noActivities);
        Source.stepsFeed = 0;
        Source.scheduleFeed = [null, null];
        if (Store.get("sn") == null) {
            Store.putDay(Clock.day(now, Clock.offset(now)), {"c" => 10000, "t" => 6.0, "s" => 0, "rc" => 72, "mu" => 1, "eu" => 1});
        }
        Collect.run(now);
    }

    function noPulse(from, now) { return null; }
    function noActivities() { return null; }''')
        if case not in ('app-publication', 'closed-stop-and-settings'):
            patch('function getGlanceView() { return [new RaringGlance()]; }',
                  'function getGlanceView() { Connect.transport = new PersonalPassiveTransport(); return [new RaringGlance()]; }')
        if case in CLOSED:
            patch('        if (!PersonalReads.morning(now, method(:onMorning), false, true)) { finishTemporal(); }',
                  '        if (!PersonalReads.morning(now, method(:onMorning), false, true)) {\n'
                  '            finishTemporal(null, 0);\n        }')
            patch('function onMorning(code, nights) as Void { finishTemporal(); }',
                  'function onMorning(code, nights) as Void { finishTemporal(code, nights); }')
            patch('    function finishTemporal() {\n        Remind.check(Time.now().value());',
                  '    function finishTemporal(code, nights) {\n        Remind.check(Connect.clock);\n'
                  '        PersonalServiceProbe.finish(code, nights);')
            patch('        var now = Time.now().value();\n        collectTemporal(now);',
                  '        var now = PersonalServiceProbe.begin();\n        collectTemporal(now);\n        PersonalServiceProbe.collected(now);')
            patch('    function collectTemporal(now) {\n        Collect.run(now);\n    }',
                  '    function collectTemporal(now) {\n        Collect.run(now);\n        PersonalServiceProbe.heap("collector");\n    }')
            # The install turn's five-minute registration conflicts with these cases' own controlled deadline.
            # Only the two names change; image_parity() holds the service image to the shipped one.
            patch('function onAppInstall()', 'function wasInstalled()')
            patch('function onAppUpdate() as Void { onAppInstall(); }', 'function wasUpdated() as Void { wasInstalled(); }')
        else:
            # Foreground cases do not drive the registered service's clock.
            patch('        if (!PersonalReads.morning(now, method(:onMorning), false, true)) { finishTemporal(); }',
                  '        Background.exit(null);')
            # The simulator raises onAppInstall on every launch; its service turn would race the foreground being watched.
            patch('function onAppInstall()', 'function wasInstalled()')
            patch('function onAppUpdate() as Void { onAppInstall(); }', 'function wasUpdated() as Void { wasInstalled(); }')
    elif name == 'Launch.mc':
        patch('        Store.keep = true;', '        Connect.transport = new PersonalCheckTransport();\n        Store.keep = true;')
        patch('        PersonalAppHost.enter();', '        PersonalAppCases.prepare();\n        PersonalAppHost.enter();')
        patch('new Lang.Method(PersonalAppHost, :exit)', 'new Lang.Method(PersonalAppCases, :close)')
        if case in INSTALL:
            # The app only reports what is registered when it opens; the wake under test is never this one.
            patch('import Toybox.Lang;\n', 'import Toybox.Lang;\nimport Toybox.System;\n')
            registration = '        ' + registered % 'launch' + '\n'
            if case == 'install-update':
                registration = '''        if (BUILD_ID.equals("personal-app-changed")) {
            var prefs = Store.get("sleepCue");
            PersonalAppCases.require(prefs instanceof Array && prefs[0] == 90 && prefs[1] == 21 * 60 &&
                Store.get("br") == 1 && Store.get("bm") == 20802 && Store.get(Remind.SETTINGS) == null &&
                Remind.settings()[0] == 90 && Remind.settings()[1] == 21 * 60,
                "update changed saved bedtime state or lost the saved lead");
            System.println("APP kept bedtime preferences");
        } else {
            Store.put("sleepCue", [90, 21 * 60]);
            Store.put("br", 1);
            Store.put("bm", 20802);
        }
''' + registration
            patch('        Background.registerForTemporalEvent(new Time.Duration(5 * 60));\n', registration)
            patch('        if (Background has :registerForActivityCompletedEvent) { Background.registerForActivityCompletedEvent(); }\n', '')
        if case in CLOSED:
            # Register the controlled alarm after the foreground fixture has prepared storage.
            patch('        Background.registerForTemporalEvent(new Time.Duration(5 * 60));\n', '')
            patch('        PersonalAppCases.prepare();',
                  f'        PersonalAppCases.prepare();\n        var turn = Store.get("fixtureTurn");\n'
                  f'        Background.registerForTemporalEvent(new Time.Moment('
                  f'Time.now().value() + (turn == null || turn < {len(CLOSED[case])} ? 10 : 300)));')
            if base_case(case) in SLEEP_CASES:
                patch('        return Nav.first();', '        return [new PersonalSleepSetup(), new WatchUi.BehaviorDelegate()];')
                patch('import Toybox.Time;', 'import Toybox.Time;\nimport Toybox.WatchUi;')
    elif name == 'Glance.mc' and case == 'closed-stop-and-settings':
        # The glance's five-minute registration conflicts with the foreground's controlled deadline here.
        patch('        if (Background.getTemporalEventRegisteredTime() == null) { Background.registerForTemporalEvent(new Time.Duration(5 * 60)); }\n', '')
        patch('        var w = dc.getWidth();', '        System.println("APP glance-passive");\n        var w = dc.getWidth();')
    elif name == 'Glance.mc' and case == 'app-publication':
        patch('        var w = dc.getWidth();', '''        if (g[:rec] == 72 && g[:e] == 31) { System.println("APP glance-fresh"); }
        else if (g[:rec] == 72 && g[:e] == 28) { System.println("APP glance-pass"); }
        // The first pass races this draw; draw again until it has stored its summary.
        else if (SnapText.get() == null) { WatchUi.requestUpdate(); }
        var w = dc.getWidth();''')
    elif name == 'Snap.mc' and case == 'app-publication':
        source = 'import Toybox.StringUtil;\nimport Toybox.System;\n' + source
        patch('Complications.updateComplication(id, {:value => value});', '''if (id < 2) {
                    var encoded = StringUtil.convertEncodedString(value, {
                        :fromRepresentation => StringUtil.REPRESENTATION_STRING_PLAIN_TEXT,
                        :toRepresentation => StringUtil.REPRESENTATION_STRING_BASE64,
                        :encoding => StringUtil.CHAR_ENCODING_UTF8});
                    System.println("APP-WIRE " + id + " " + encoded);
                }''')
    elif name == 'Account.mc':
        patch('function port() { return new PersonalAppPort(); }',
              'function port() { return PersonalAppCases.port(); }')
    elif name == 'Pages.mc':
        patch('    function onShow() {\n        if (!pushed)',
              '    function onShow() {\n        PersonalAppCases.watch();\n        if (!pushed)')
        patch('    function onUpdate(screen) {\n        var dc = Draw.begin(screen);\n        if (results)',
              '    function onUpdate(screen) {\n        PersonalAppCases.watch();\n        var dc = Draw.begin(screen);\n        if (results)')
    elif name == 'Source.mc':
        patch('        try { return UserProfile.getProfile().vo2maxRunning; } catch (e instanceof Lang.Exception) { return null; }',
              '        return null;')
    elif name == 'KeyView.mc':
        patch('return evt.getKey() == WatchUi.KEY_ENTER && _view.start();',
              'return PersonalAppCases.input(evt) || (evt.getKey() == WatchUi.KEY_ENTER && _view.start());')
    return source


def service_probe(case):
    if case not in CLOSED:
        return ''
    source = '''import Toybox.Lang;
import Toybox.System;
(:background)
module PersonalServiceProbe {
    // Whether the transport measures this turn's replies.
    var measuring = false;
    // A direct control's extra memory.
    var held = null;
    var _started;
    function begin() {
        _started = System.getTimer();
        var index = Store.get("fixtureTurn");
        if (index == null) { index = 0; }
        // The foreground left this turn's settings, so the number of turns isn't part of this image.
        var turn = Store.get("fixtureNext");
        if (!(turn instanceof Array) || turn[0] != index) { System.println("PERSONAL FAIL no settings for this turn"); }
        Store.put("fixtureTurn", index + 1);
        Source.stepsFeed = turn[2];
        measuring = turn[3];
        if (turn[4] > 0) { held = new [turn[4]]b; }
        var now = 1797379200 + turn[1];
        Connect.clock = now;
        System.println("SERVICE entry " + index + " " + System.getSystemStats().usedMemory);
        return now;
    }
    function heap(stage) {
        var used = System.getSystemStats().usedMemory;
        System.println("SERVICE heap " + stage + " " + used);
    }
    function collected(now) {
        var cs = Store.get("cs");
        var snap = Store.get("sn");
        if (cs == null || cs["at"] == null || cs["at"] > now || snap == null || snap["t"] != now) {
            System.println("PERSONAL FAIL temporal collection did not persist");
        }
        System.println("SERVICE collected " + System.getSystemStats().usedMemory);
    }
    function finish(code, nights) {
        var used = System.getSystemStats().usedMemory;
        var elapsed = System.getTimer() - _started;
        System.println("SERVICE finish " + (Store.get("fixtureTurn") - 1) + " " + (code == null ? "declined" : code) + " " + nights + " " + elapsed + " " + used);
    }
}
'''
    if fed(case):
        # The watch's history iterator hands out a sample object and a moment for each minute. This
        # one is both iterator and sample, so the case's image carries as little of its own as it can.
        dip = FIXTURE.BINNING_DIP
        source = replace(source, 'import Toybox.System;\n', f'''import Toybox.System;
import Toybox.Time;
(:background)
class PersonalNightIter {{
    var when;
    var data;
    private var _t;
    private var _to;
    function initialize(from, to) {{
        _t = (from + 59) / 60 * 60 - 60;
        _to = to;
    }}
    function next() {{
        _t += 60;
        if (_t >= _to) {{ return null; }}
        when = new Time.Moment(_t);
        data = _t >= {dip[0]} && _t < {dip[1]} ? 57 : 66;
        return self;
    }}
}}

''')
        source = replace(source, '    function heap(stage) {', '''    function minutely(from, now) { return new PersonalNightIter(from, now); }
    function heap(stage) {''')
        source = replace(source, '        Source.stepsFeed = turn[2];', '''        Source.stepsFeed = turn[2];
        Source.feed = new Lang.Method(PersonalServiceProbe, :minutely);''')
    if base_case(case) in SLEEP_CASES:
        source = replace(source, '        Connect.clock = now;', '''        Connect.clock = now;
        Source.scheduleFeed = [1797379200 + 23 * 3600, 1797379200 + 30 * 3600];''')
    return source


def measured_second(case):
    """Seconds on the clock of the turn that completes the night the service bins."""
    return SEQUENCES['closed-recheck'][1].second if scenario(case) == 'closed-recheck' else FIXTURE.BINNING_CLOCK


def previous_collection(case):
    """Seconds on the clock where the first collector pass of a closed case starts."""
    # The foreground's own pass reads up to 14,280 s, so a long first pass starts after that.
    return FIXTURE.BINNING_CLOCK - 11520 if base_case(case) == 'closed-empty-ring' else CLOSED[case][0].second - 300


def ring_functions(case):
    """The ring a closed case starts with (null for none), where it ends, and what the passes must make of it."""
    base = scenario(case)
    if base in ('closed-faults', *SEQUENCE_NAMES):
        ring, top, estimate, end = FIXTURE.overnight_binning(previous_collection(case), measured_second(case))
    elif base == 'closed-empty-ring':
        ring, top, estimate, end = None, 0, None, FIXTURE.overnight_binning(previous_collection(case))[3]
    else:
        ring, top = FIXTURE.overnight_seed()[:2]
        estimate, end = None, 0
    literal = 'null' if ring is None else FIXTURE.monkey_literal(ring) + 'b'
    return (f'    function ring() {{ return {literal}; }}\n    function top() {{ return {top}; }}\n'
            f'    function estimate() {{ return {FIXTURE.monkey_literal(estimate)}; }}\n'
            f'    function endTop() {{ return {end}; }}\n'
            f'    function fed() {{ return {json.dumps(fed(case))}; }}\n')


def build(directory, runner, case, theme, build_id='personal-app'):
    source = directory / 'source'
    source.mkdir()
    for path in sorted((APP / 'source').glob('*.mc')):
        (source / path.name).write_text(overlay(path.name, path.read_text(), case))
    tree = ElementTree.parse(APP / 'manifest.xml')
    app = tree.find(f'{{{key_check.NAMESPACE}}}application')
    app.set('id', APP_ID)
    ElementTree.register_namespace('iq', key_check.NAMESPACE)
    tree.write(directory / 'manifest.xml', encoding='unicode')
    (source / 'BuildInfo.mc').write_text(f'import Toybox.Lang;\n(:glance :background) const BUILD_ID = "{build_id}";\n'
                                         '(:glance :background) var DEMO as Dictionary or Null = null;\n')
    transport = FIXTURE.personal_transport((APP / 'tests/PersonalCheck.mc').read_text())
    transport += '''(:background :glance)
class PersonalPassiveTransport {
    function invoke(url, params, options, callback) {
        System.println("PERSONAL FAIL account request in a passive context");
        callback.invoke(Communications.UNKNOWN_ERROR, null);
    }
}
'''
    (source / 'PersonalTransport.mc').write_text(transport + 'module PersonalFixture {\n'
                                                 + '    var requested = null;\n    var replied = null;\n'
                                                 + f'    function baseUrl() {{ return "http://127.0.0.1:{PORT}"; }}\n'
                                                 + f'    function scenario() {{ return {json.dumps(scenario(case))}; }}\n'
                                                 + f'    function storedLead() {{ return {stored_lead(case)}; }}\n'
                                                 + f'    function turns() {{ return {FIXTURE.monkey_literal(turn_settings(case))}; }}\n'
                                                 + ring_functions(case)
                                                 + f'    function previousCollection() {{ return {1797379200 + previous_collection(case) if case in CLOSED else 0}; }}\n'
                                                 + f'    function key() {{ return {json.dumps(FIXTURE.API_KEY)}; }}\n'
                                                 + f'    function renewal() {{ return {json.dumps(FIXTURE.RENEWAL_KEY)}; }}\n'
                                                 + f'    function token() {{ return {json.dumps(FIXTURE.WATCH_TOKEN)}; }}\n'
                                                 + '''    function authorized(exchange, header) {
        if (!exchange) { return ("Bearer " + token()).equals(header); }
        return ("ApiKey " + key()).equals(header) || ("ApiKey " + renewal()).equals(header);
    }
}
''')
    if case in CLOSED:
        (source / 'PersonalServiceTransport.mc').write_text(
            FIXTURE.personal_transport((APP / 'tests/PersonalCheck.mc').read_text(), background_port=PORT,
                                       measure_spare=case.endswith('-spare'), replay=True))
        (source / 'PersonalServiceProbe.mc').write_text(service_probe(case))
    expected = ['module PersonalExpected {', '    function day(i) {', '        switch (i) {']
    expected.extend(f'            case {i}: return {FIXTURE.monkey_literal(FIXTURE.watch_expected(i))};'
                    for i in (17, 19, 23, 24, 25))
    expected.extend(['        }', '        switch (i % 7) {'])
    expected.extend(f'            case {i}: return {FIXTURE.monkey_literal(FIXTURE.watch_expected(i))};' for i in range(7))
    seed = FIXTURE.overnight_seed()
    expected.extend(['        }', '        return {};', '    }', f'    function rh(i) {{ return i == {seed[2]} ? {seed[3]} : null; }}',
                     '    // Raring\'s estimate from Garmin\'s all-day heart rate, and the sleep window, of each night.',
                     f'    function heart(i) {{ return {FIXTURE.monkey_literal([FIXTURE.watch_heart(i) if "sl" in FIXTURE.watch_expected(i) else None for i in range(FIXTURE.WATCH_DAYS)])}[i]; }}',
                     f'    function window(i) {{ return {FIXTURE.monkey_literal([list(FIXTURE.watch_window(i)) if "sl" in FIXTURE.watch_expected(i) else None for i in range(FIXTURE.WATCH_DAYS)])}[i]; }}',
                     '    function fitness() { return '
                     + FIXTURE.monkey_literal({k: list(v) for k, v in FIXTURE.watch_fitness().items()}) + '; }', '}'])
    (source / 'PersonalExpected.mc').write_text('\n'.join(expected) + '\n')
    paths = [source, ROOT / 'watch/shared', APP / 'personal/tests/PersonalAppCases.mc']
    jungle = directory / 'app.jungle'
    excluded = '' if case in ('app-publication', 'closed-stop-and-settings', 'glance-registers', 'glance-keeps-registration') else 'glanceView'
    resources = f'{APP}/resources'
    if (APP / f'resources-{runner.DEVICE}').is_dir():
        resources += f';{APP}/resources-{runner.DEVICE}'
    annotations = f'base.excludeAnnotations = {excluded}\n' if excluded else ''
    jungle.write_text(f'project.manifest = manifest.xml\nbase.resourcePath = {resources}\n'
                      f'base.sourcePath = {";".join(map(str, paths))}\n' + annotations)
    prg = directory / f'{BASENAME}.prg'
    flags = ['-r', '-O', '2z', '--build-stats', '0'] if case in CLOSED else []
    with tempfile.TemporaryFile() as log:
        result = subprocess.run(['monkeyc', '-f', str(jungle), '-d', runner.DEVICE, '-y', os.environ['CIQ_DEVELOPER_KEY'],
                                 '-o', str(prg), *flags], stdout=log, stderr=subprocess.STDOUT, timeout=90)
        log.seek(0)
        report = log.read().decode('utf-8', errors='replace')
        if case in CLOSED:
            # The compiler's size of the service image the spare was measured in.
            image = re.search(r'(?m)^  Background:\n(?:    .*\n){3}', report)
            build.image = image_sizes(report)
            build.image_bytes = build.image['total'] if build.image else None
            build.functions = None
            if result.returncode == 0:
                build.functions = background_functions(prg.with_suffix('.prg.debug.xml'))
            if 'WATCH_PRIVATE_EVIDENCE' in os.environ and result.returncode == 0:
                evidence = Path(os.environ['WATCH_PRIVATE_EVIDENCE'])
                (evidence / f'{case}-{theme}-image.txt').write_text(image[0] if image else '')
        if result.returncode:
            diagnostics = report.splitlines()
            safe = [re.sub(r'/(?:[^/ :]+/)+([^/ :]+)', r'\1', line)[:240] for line in diagnostics
                    if line.startswith('ERROR') and not any(value in line for value in (
                        FIXTURE.API_KEY, FIXTURE.WATCH_TOKEN))]
            raise ValueError('foreground build failed ' + '; '.join(safe[:12]))
    return prg


def image_sizes(report):
    """The compiler's Background code, data and total bytes from a build report, or None."""
    image = re.search(r'(?m)^  Background:\n    Code: (\d+) bytes\n    Data: (\d+) bytes\n    Total: (\d+) bytes', report)
    return image and dict(zip(('code', 'data', 'total'), map(int, image.groups())))


def production_image(root, runner):
    """The service image of the shipped app, built here the way the closed cases are: the same flags, the
    unmodified sources. Built once per run."""
    if not hasattr(production_image, 'cached'):
        directory = root / 'production-image'
        directory.mkdir(mode=0o700)
        # The shipped project itself, from a copy that holds only what git tracks of the app and its shared code.
        for name in ('raring-app', 'shared'):
            shutil.copytree(ROOT / 'watch' / name, directory / 'watch' / name,
                            ignore=shutil.ignore_patterns('gen', 'tests', 'build'))
        (directory / 'watch/raring-app/gen').mkdir()
        (directory / 'watch/raring-app/gen/BuildInfo.mc').write_text(
            'import Toybox.Lang;\n(:glance :background) const BUILD_ID = "personal-app";\n'
            '(:glance :background) var DEMO as Dictionary or Null = null;\n')
        with tempfile.TemporaryFile() as log:
            result = subprocess.run(['monkeyc', '-f', str(directory / 'watch/raring-app/monkey.jungle'), '-d', runner.DEVICE,
                                     '-y', os.environ['CIQ_DEVELOPER_KEY'], '-o', str(directory / 'production.prg'),
                                     '-r', '-O', '2z', '--build-stats', '0'],
                                    stdout=log, stderr=subprocess.STDOUT, timeout=120)
            log.seek(0)
            report = log.read().decode('utf-8', errors='replace')
        runner.require(result.returncode == 0 and image_sizes(report),
                       'production image did not build: ' + ' | '.join(re.sub(r'/(?:[^/ :]+/)+([^/ :]+)', r'\1', line)[:200]
                                                                        for line in report.splitlines() if 'ERROR' in line)[:600])
        production_image.cached = (image_sizes(report), background_functions(directory / 'production.prg.debug.xml'))
    return production_image.cached


# What a closed case's service image may do differently from the shipped one. The foreground's install
# handlers are renamed so their registration cannot collide with the case's controlled deadline; the
# handlers keep their size, and onAppUpdate, their one call site, differs only in the name it calls.
# The simulator has no profile to read VO2 max from, so Source.vo2 is replaced, and the case leaves
# the glance view out, as every package of the case does. Everything else is the shipped code, or
# larger: the case wraps the service entry points (onTemporalEvent, onMorning, collectTemporal,
# getServiceDelegate) in probe calls and its transport, which only adds bytes.
RENAMED = {'RaringApp.onAppInstall': 'RaringApp.wasInstalled', 'RaringApp.onAppUpdate': 'RaringApp.wasUpdated'}
REPLACED = {'Source.vo2'}
LEFT_OUT = {'RaringApp.getGlanceView'}
SECTIONS = ('code', 'data', 'total')


def valid_sections(image):
    return (isinstance(image, dict) and all(type(image.get(section)) is int and image[section] > 0 for section in SECTIONS)
            and image['total'] == image['code'] + image['data'])


def image_parity(production, measured):
    """Holds a closed case's service image to be at least the shipped one, in every section and function.

    The totals add up and each section of the case's image is at least the shipped one's, so a heap byte
    measured with the case is no cheaper than with the shipped code. Every function the app ships is in the
    case's image at least as large; the renamed install handlers are equal, with none left under its shipped
    name. Only the replaced and left-out functions are exempt. Returns the figures to keep; raises on any
    other difference or a missing report."""
    image, shipped = production
    built, functions = measured
    if not valid_sections(image) or not valid_sections(built) or not shipped or not functions:
        raise ValueError('the shipped or the case image has no valid size report')
    smaller_sections = {section: [built[section], image[section]] for section in SECTIONS if built[section] < image[section]}
    if smaller_sections:
        raise ValueError(f'the case image is smaller than the shipped one (case, shipped) in {smaller_sections}')
    # The renamed symbols are checked as they are, before any name is mapped back, and an install handler
    # under its shipped name next to its renamed twin is a collision.
    wrong_rename = sorted(name for name, case_name in RENAMED.items()
                          if name in functions or shipped.get(name) is None or functions.get(case_name) != shipped[name])
    if wrong_rename:
        raise ValueError(f'the case image differs from the shipped one in {wrong_rename}')
    shipped_name = {case_name: name for name, case_name in RENAMED.items()}
    renamed = {shipped_name.get(name, name): size for name, size in functions.items()}
    exempt = REPLACED | LEFT_OUT
    missing = sorted(name for name in set(shipped) - set(renamed) if name not in LEFT_OUT)
    replaced_missing = sorted(REPLACED - set(renamed))
    smaller = sorted(name for name, size in shipped.items() if name in renamed and name not in exempt and renamed[name] < size)
    if missing or replaced_missing or smaller:
        raise ValueError('the case image differs from the shipped one in '
                         f'{sorted(set(missing + replaced_missing + smaller))}')
    larger = {name: [size, renamed[name]] for name, size in shipped.items() if name in renamed and renamed[name] > size}
    replaced = {name: [shipped[name], renamed[name]] for name in sorted(REPLACED) if name in shipped and renamed[name] != shipped[name]}
    added = {name: size for name, size in renamed.items() if name not in shipped}
    return {'shipped_image': image, 'case_image': built,
            'larger_functions': larger, 'replaced_functions': replaced,
            'left_out_functions': {name: shipped[name] for name in sorted(LEFT_OUT) if name in shipped},
            'test_only_functions': len(added), 'test_only_function_bytes': sum(added.values()),
            'renamed_handlers_equal': all(renamed[name] == shipped[name] for name in RENAMED)}


def background_functions(debug_xml):
    """{function: bytes} of the code the service image holds, from a build's debug.xml."""
    text = debug_xml.read_text() if isinstance(debug_xml, Path) else debug_xml
    background = {(html.unescape(owner or module), html.unescape(symbol)) for owner, module, symbol in re.findall(
        r'<annotationEntry annotation="background" class="([^"]*)" module="([^"]*)" symbol="([^"]*)"', text)}
    sizes = {}
    for tag in re.finditer(r'<functionEntry [^>]*>', text):
        attributes = dict(re.findall(r'(\w+)="([^"]*)"', tag.group(0)))
        parent, name = html.unescape(attributes.get('parent', '')), html.unescape(attributes['name'])
        if (parent, name) in background and 'startPc' in attributes and 'endPc' in attributes:
            sizes[f'{parent}.{name}'] = sizes.get(f'{parent}.{name}', 0) + int(attributes['endPc']) - int(attributes['startPc']) + 1
    return sizes


def package_parts(prg):
    return [prg.read_bytes(), prg.with_suffix('.prg.debug.xml').read_bytes()]


def exclude(prg, markers):
    for part in package_parts(prg):
        if any(key_check.contains(part, value) for value in markers):
            raise ValueError(f'forbidden code in {prg.name}')


def failure_summary(runner, failure, observed):
    location = 'background' if any(line.startswith('Background:') for line in failure) else 'foreground'
    log = '\n'.join(failure)
    frames = ', '.join(re.findall(r'\b\w+\.mc:\d+', log)[:6])
    detail = ' '.join(line[:150] for line in failure if re.match(r'^(?:Background: )?(?:Error|Details):', line)
                      and not any(value in line for value in (FIXTURE.API_KEY, FIXTURE.RENEWAL_KEY, FIXTURE.WATCH_TOKEN)))
    return (f'{location}: {runner.sanitized_failure(log)} after ' + (observed[-1] if observed else 'launch')
            + (f' ({frames})' if frames else '') + (' ' + detail if detail else ''))


def simulator_glance(home, enabled):
    config = home / '.Garmin/ConnectIQ/simulator.ini'
    lines = [line for line in config.read_text().splitlines() if not line.startswith('Glance=')]
    config.write_text('\n'.join([*lines, f'Glance={int(enabled)}']) + '\n')


def launch_from_glance(window):
    # The SDK's Settings → Glance Launch Mode → Launch in Normal Mode
    # reopens the same app; simulated watch buttons do not switch modes.
    key_check.run(['xdotool', 'mousemove', '--window', window, '79', '12', 'click', '1',
                   'mousemove', '--window', window, '280', '512', 'key', 'Right', 'Return'],
                  message='SDK did not launch the app from its glance')


def walk(runner, root, prg, server, theme, phase_name, steps, cold):
    key_walk.FRAMES |= {'progress', 'history-count', 'history-error', 'history-denied', 'history-throttled',
                        'history-dismissed', 'history-stopped', 'published'}
    phase = {'phase': phase_name, 'walk': {'theme': theme, 'steps': steps}}
    driver = key_walk.WalkDriver(phase, root, server, runner.require, key_check.run,
                                key_check.simulator_window, key_check.close_app)
    wall_clock = f'{FIXTURE.WATCH_TODAY} 08:00:00'
    env = {**os.environ, 'TMPDIR': str(root / 'tmp'), 'HOME': str(root / 'home'),
           'XDG_CACHE_HOME': str(Path.home() / '.cache')}
    sim_env = {**env, 'LD_PRELOAD': os.environ['CIQ_FAKETIME'], 'FAKETIME': '@' + wall_clock}
    if cold:
        restart = root / phase_name
        restart.mkdir(mode=0o700)
        runner.cold_launcher(env, restart, BASENAME)
    packets = {}
    glance_phase = phase_name in ('publication', 'publication-glance', 'glance-residue', 'foreground-clear', 'glance-cleared')
    if glance_phase:
        simulator_glance(root / 'home', True)
        logs = root / 'tmp/com.garmin.connectiq/GARMIN/APPS/LOGS'
        logs.mkdir(parents=True, exist_ok=True)
        glance_log = logs / f'{BASENAME}.TXT'
        glance_log.write_bytes(b'')
    with key_check.process(['simulator'], env=sim_env, cwd=prg.parent) as sim:
        key_check.wait_for_listener(sim)
        with key_check.process(['monkeydo', str(prg), runner.DEVICE], env=env,
                               cwd=prg.parent, stdout=subprocess.PIPE) as app:
            if glance_phase:
                expected = {'publication': 'glance-pass', 'publication-glance': 'glance-fresh'}.get(phase_name, 'glance-passive')
                result = subprocess.run([os.environ['WATCH_SIM_WAIT_FOR'], '--log', str(glance_log), '--until',
                                         f'APP {expected}|{runner.FAILURE}', '--pid', str(sim.pid), '--timeout', '20'],
                                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                observed = glance_log.read_text(errors='replace')
                runner.require(not re.search(runner.FAILURE, observed, re.I), runner.sanitized_failure(observed))
                runner.require(result.returncode == 0 and f'APP {expected}' in observed, f'{expected}: SDK glance did not draw')
                if phase_name in ('publication-glance', 'glance-residue', 'glance-cleared'):
                    driver.event(expected)
                    return driver
                launch_from_glance(driver.win)
            with selectors.DefaultSelector() as poll:
                poll.register(app.stdout, selectors.EVENT_READ)
                deadline = monotonic() + 90
                pending = b''
                failure = []
                while True:
                    left = deadline - monotonic()
                    if left <= 0 or not poll.select(left):
                        if failure:
                            raise ValueError(failure_summary(runner, failure, driver.observed))
                        raise ValueError('foreground observation timed out after ' + (driver.observed[-1] if driver.observed else 'launch'))
                    chunk = os.read(app.stdout.fileno(), 8192)
                    if failure and not chunk:
                        raise ValueError(failure_summary(runner, failure, driver.observed))
                    runner.require(chunk, 'foreground stopped before terminal observation')
                    pending += chunk
                    while b'\n' in pending:
                        raw, pending = pending.split(b'\n', 1)
                        line = raw.rstrip(b'\r').decode('utf-8', errors='replace')
                        if failure or re.search(runner.FAILURE, line, re.I):
                            if line.startswith('PERSONAL FAIL '):
                                raise ValueError(runner.sanitized_failure(line))
                            failure.append(line)
                            deadline = min(deadline, monotonic() + 3)
                            continue
                        if phase_name == 'publication' and line.startswith('APP-WIRE '):
                            _, component, encoded = line.split(' ', 2)
                            value = b64decode(encoded, validate=True).decode('utf-8')
                            packets.setdefault(value.split('|')[1], {})[component] = value
                            continue
                        if not line.startswith('APP '):
                            continue
                        label = line[4:]
                        if glance_phase and label.startswith('glance-'):
                            continue
                        if label == 'foreground-exit':
                            runner.require(not driver.steps, 'foreground stopped before ' + (driver.steps[0] if driver.steps else 'completion'))
                            if phase_name == 'publication':
                                captures = [[packet.get('0'), packet.get('1')] for packet in packets.values()]
                                verify_publication(runner, captures)
                                (root / PUBLICATION_FILE).write_text(json.dumps(captures) + '\n')
                            return driver
                        _, _, action = driver.steps[0].partition(':') if driver.steps else ('', '', '')
                        driver.event(label)
                        if action == 'deliver':
                            driver.press('down')
                        elif action == 'kill':
                            os.killpg(sim.pid, signal.SIGKILL)
                            sim.wait(timeout=5)
                            driver.finished()
                            return driver
                        if label == 'checking':
                            server.replied.wait(5)
                            server.post_received.clear()
                            server.replied.clear()
                            server.reply_ready.clear()
                        elif label == 'history-denied' and phase_name == 'sync-stop-renewal':
                            server.sync_rejection_ready.set()
                        elif label == 'progress':
                            server.progress_ready.set()
                        elif label == 'history-count':
                            server.count_ready.set()


def launch(runner, root, case, theme, phase):
    if theme not in THEMES or phase not in dict(phases(case)):
        raise ValueError('unknown foreground phase')
    scratch = key_check.private_dir(root / f'{case}-{theme}')
    temp = key_check.private_dir(scratch / 'tmp')
    prg = key_check.checked(scratch / f'{BASENAME}.prg', scratch)
    cold = phase != phases(case)[0][0]
    before = runner.installed_hash(temp, BASENAME) if cold else None
    if cold:
        runner.require(all(key_check.store_path(scratch, ext) for ext in ('DAT', 'IDX')),
                       'cold restart lost the private drive')
    if phase == 'cold-save':
        key_check.save_while_closed(scratch, {'candidate': FIXTURE.API_KEY})

    class Server(runner.PersonalServer):
        def __init__(self):
            super().__init__('history', PORT)
            self.expected, self.responses = case_requests(runner, phase)
            self.post_received = Event()
            self.reply_ready = Event()
            self.replied = Event()
            self.progress_ready = Event()
            self.count_ready = Event()
            self.sync_rejection_ready = Event()

        def reply(self, request, position):
            ready = None
            if phase == 'sync-stop-renewal' and position == 0:
                ready = self.sync_rejection_ready
            elif (phase == 'gate-reopen' or (phase in ('renew-import', 'sync-stop-renewal') and position == 1) or
                    (position == 0 and phase not in SELF_STARTED)):
                self.post_received.set()
                ready = self.reply_ready
            elif position == 2 and phase in ('open', 'cold-save', 'interrupt-import'):
                ready = self.progress_ready
            elif position == 3 and phase in ('open', 'cold-save'):
                ready = self.count_ready
            if ready is not None and not ready.wait(20):
                self.rejected += 1
                return 500, 'text/plain', b''
            if ready == self.reply_ready:
                self.replied.set()
            if position in self.responses:
                status, body = self.responses[position]
                content = 'text/plain' if request.source == 'token' else 'application/json'
                wire = body if isinstance(body, str) else json.dumps(body) if body is not None else ''
                return status, content, wire.encode()
            return super().reply(request, position)

    with Server() as server:
        worker = Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            driver = walk(runner, scratch, prg, server, theme, phase, dict(phases(case))[phase], cold)
        except key_check.Failure as error:
            raise ValueError(str(error)) from None
        finally:
            server.reply_ready.set()
            server.progress_ready.set()
            server.count_ready.set()
            server.sync_rejection_ready.set()
            server.shutdown()
            worker.join()
        runner.require(not server.rejected and len(server.measurements) == len(server.expected),
                       'foreground request list differs')
        runner.require(not cold or before == runner.installed_hash(temp, BASENAME), 'cold restart reinstalled the app')
        setting = key_check.store_path(scratch, 'SET')
        allowed = [b'']
        if phase == 'glance-residue':
            allowed = [FIXTURE.API_KEY.encode()]
        value = key_check.setting_value(setting.read_bytes()) if setting is not None else None
        runner.require(value in allowed, 'setting differs at foreground stop boundary')
        return {'requests': len(server.measurements), 'events': driver.observed, 'cold_restart': cold,
                'setting_empty': value == b''}


def closed_walk(runner, scratch, prg, server, case, index, turn):
    simulator_glance(scratch / 'home', False)
    env = {**os.environ, 'TMPDIR': str(scratch / 'tmp'), 'HOME': str(scratch / 'home'),
           'XDG_CACHE_HOME': str(Path.home() / '.cache')}
    sdk_clock = '08:00:00'
    if scenario(case) in BINNING or turn.label == 'registered-cue':
        # SensorHistory measures the requested duration back from SDK time, not the fixture clock.
        seconds = turn.second
        sdk_clock = f'{seconds // 3600:02d}:{seconds // 60 % 60:02d}:{seconds % 60:02d}'
    sim_env = {**env, 'LD_PRELOAD': os.environ['CIQ_FAKETIME'], 'FAKETIME': f'@{FIXTURE.WATCH_TODAY} {sdk_clock}'}
    if index:
        launcher = scratch / turn.label
        launcher.mkdir(mode=0o700)
        runner.cold_launcher(env, launcher, BASENAME)
    logs = scratch / 'tmp/com.garmin.connectiq/GARMIN/APPS/LOGS'
    logs.mkdir(parents=True, exist_ok=True)
    app_log = logs / f'{BASENAME}.TXT'
    app_log.write_bytes(b'')
    with (scratch / 'sdk.log').open('wb') as sdk_log, \
            key_check.process(['simulator'], env=sim_env, cwd=prg.parent, stdout=sdk_log) as sim:
        key_check.wait_for_listener(sim)
        with key_check.process(['monkeydo', str(prg), runner.DEVICE], env=env,
                               cwd=prg.parent, stdout=subprocess.PIPE) as app, selectors.DefaultSelector() as poll:
            poll.register(app.stdout, selectors.EVENT_READ)
            lines = []
            pending = b''

            def wait(pattern, message, seconds=30):
                nonlocal pending
                deadline = monotonic() + seconds
                while True:
                    if b'\n' not in pending:
                        left = deadline - monotonic()
                        runner.require(left > 0 and poll.select(left), message)
                        chunk = os.read(app.stdout.fileno(), 8192)
                        runner.require(chunk, message + ' (SDK console closed)')
                        pending += chunk
                        runner.require(len(pending) <= 65536, 'overlong private SDK output')
                        continue
                    raw, pending = pending.split(b'\n', 1)
                    line = raw.decode('utf-8', errors='replace').rstrip('\r')
                    lines.append(line)
                    if re.search(runner.FAILURE, line, re.I):
                        drive = app_log.read_text(errors='replace')
                        diagnostic = lines[-1:] + pending.decode('utf-8', errors='replace').splitlines()
                        stages = re.findall(r'(?m)^(?:APP [a-z-]+|RUN at=|SERVICE entry|PUBLISH \d+)', drive)
                        raise ValueError(failure_summary(runner, diagnostic, stages))
                    found = re.fullmatch(pattern, line)
                    if found:
                        return found

            info = Path(env['HOME']) / f'.Garmin/ConnectIQ/Devices/{runner.DEVICE}/simulator.json'
            keys = json.loads(info.read_text())['keys']

            def press(name):
                key = next(k['location'] for k in keys if k['id'] == name)
                key_check.run(['xdotool', 'mousemove', '--window', key_check.simulator_window(),
                               str(1 + key['x'] + key['width'] // 2), str(26 + key['y'] + key['height'] // 2),
                               'click', '1'], message='closed fixture button failed')

            wait(r'APP (?:dashboard|cleared|sleep-setup)', 'closed fixture did not open')
            cursor = app_log.stat().st_size
            if turn.label == 'service-after-clear':
                key_check.close_app()
            else:
                press('esc')
            wait(r'APP foreground-exit', 'foreground did not close')
            started = monotonic()
            terminal = rf'SERVICE finish {index} (declined|-?\d+) (\d+) (\d+) (\d+)'
            result = subprocess.run([os.environ['WATCH_SIM_WAIT_FOR'], '--log', str(app_log),
                                     '--until', f'SERVICE finish {index} |{runner.FAILURE}', '--pid', str(sim.pid), '--timeout', '30'],
                                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            with app_log.open('rb') as log:
                log.seek(cursor)
                observed = log.read().decode('utf-8', errors='replace')
            sdk = (scratch / 'sdk.log').read_text(errors='replace')
            crash = '\n'.join(path.read_text(errors='replace') for path in logs.glob('CIQ_LOG.*'))
            diagnostics = observed + '\n' + sdk + '\n' + crash
            stages = re.findall(r'(?m)^(SERVICE (?:entry|collected|reply)|RUN |OBS [a-z_]+|PUBLISH [0-2]|REMIND [a-z]+)', observed)
            telemetry = re.findall(r'(?m)^SERVICE (?:entry|heap|collected|reply|spare) [a-z0-9 -]+$', observed)
            context = ', '.join(telemetry) + f'; {len(server.measurements)} wire replies'
            if re.search(runner.FAILURE, diagnostics, re.I):
                error = runner.sanitized_failure(diagnostics)
                raise ValueError(f'{turn.label}: {error}; {context}; after {stages[-1] if stages else "launch"}')
            entry = re.search(rf'SERVICE entry ({index}) (\d+)', observed)
            collected = re.search(r'SERVICE collected (\d+)', observed)
            finish = re.search(terminal, observed)
            entries = re.findall(r'(?m)^SERVICE entry (\d+) \d+$', observed)
            runner.require(entry or all(int(ran) >= index for ran in entries),
                           f'{turn.label}: {STORE_LOST}: turns {entries} ran instead of {index}')
            runner.require(entry, f'{turn.label}: no registered temporal event for turn {index} (wait {result.returncode}, '
                           f'observed turns {entries})')
            runner.require(collected, f'{turn.label}: no temporal collection (wait {result.returncode}, '
                           f'{context}; after {stages[-1] if stages else "launch"})')
            runner.require(result.returncode == 0 and finish, f'{turn.label}: scheduled morning result never arrived '
                           f'(wait {result.returncode}; {context})')
            elapsed = int(finish[3])
            rows = server.measurements
            sizes = [row['bytes'] for row in rows]
            replies = re.findall(r'(?m)^SERVICE reply (\w+) (-?\d+) (\d+)$', observed)
            runner.require([source for source, _, _ in replies] == [row['source'] for row in rows],
                           f'{turn.label}: missing SDK callbacks')
            codes = [int(code) for _, code, _ in replies]
            sent = len(re.findall(r'^REMIND sent$', observed, re.M))
            if base_case(case) in SLEEP_CASES:
                runner.require(sent == (1 if turn.label == 'registered-cue' else 0),
                               f'{turn.label}: expected a single cue only in the registered slot')
            want = {'get-401': '401', 'token-403': '403', 'token-401': '401', 'structured': '200',
                    'recommendation': '200', 'string-bound': '-400', 'allocation': '-403',
                    'throttle-429': '429', 'hrv-204': '200', 'hrv-500': '500'}.get(turn.reply, 'declined')
            if turn.reply == 'oversize':
                runner.require(len(codes) == 2 - turn.kept and codes[:-1] == [200] * (1 - turn.kept)
                               and codes[-1] in (-400, -402, -403),
                               f'{turn.label}: SDK did not refuse the oversize sleep reply: {codes}')
                want = str(codes[-1])
            elif turn.reply == 'string-bound':
                runner.require(codes == [200] * (2 - turn.kept), f'{turn.label}: oversized string did not reach the decoder: {codes}')
            runner.require(finish[1] == want, f'{turn.label}: scheduled morning result never arrived ({context}; '
                           f'finish {finish[1]}, {finish[4]} B)' if want != 'declined' else f'{turn.label}: unexpected morning job')
            collector = re.findall(r'SERVICE heap collector (\d+)', observed)
            runner.require(len(collector) == 1, 'missing collector heap sample')
            samples = [int(entry[2]), int(collector[0]), int(collected[1]),
                       *(int(used) for _, _, used in replies), int(finish[4])]
            if turn.reply == 'structured':
                bounds = FIXTURE.STRUCTURED_MORNING_BODY_MIN[int(turn.kept):]
                runner.require(len(sizes) == len(bounds) and all(size >= lower for size, lower in zip(sizes, bounds))
                               and int(finish[2]) == 2, 'representative two-night job differs')
            elif turn.reply in ('hrv-204', 'hrv-500'):
                # 204 still reads yesterday and keeps both nights; a failure keeps today's sleep and stops.
                count, nights = {'hrv-204': (5, 2), 'hrv-500': (3, 1)}[turn.reply]
                runner.require(len(rows) == count - turn.kept and int(finish[2]) == nights,
                               f'{turn.label}: made {len(rows)} requests and kept {finish[2]} nights')
            else:
                count = {'oversize': 2, 'string-bound': 2, 'allocation': 2, 'get-401': 2,
                         'recommendation': 3}.get(turn.reply, int(bool(turn.reply))) - turn.kept
                runner.require(len(rows) == count and int(finish[2]) == 0, 'unexpected temporal replies')
            runner.require(0 <= elapsed < 30000 and monotonic() - started < 30, f'{turn.label}: service exceeded 30 seconds')
            if turn.reply == 'structured':
                runner.require(all(0 < used < SERVICE_HEAP for used in samples), f'{turn.label}: sampled service heap {samples}')
            summary = {'requests': len(rows), 'body_bytes': sizes, 'result': finish[1],
                       'nights': int(finish[2]), 'elapsed_ms': elapsed, 'sampled_heap_bytes': samples,
                       'sdk_reply_codes': codes, 'reply_kinds': [source for source, _, _ in replies],
                       'reply_used_bytes': [int(used) for _, _, used in replies]}
            if base_case(case) in SLEEP_CASES:
                summary['bedtime_reminders_sent'] = sent
            # What the service logged after each reply: free heap once its callback had the reply.
            summary['free_after_reply_bytes'] = free_observations(runner, turn.label, observed, codes, turn.measure)
            if 'WATCH_PRIVATE_EVIDENCE' in os.environ:
                service = '\n'.join(re.findall(r'(?m)^(?:SERVICE [a-z]+ [a-z0-9 -]+|NET personal .+? status=-?\d+ ms=\d+ free=\d+)$', observed)) + '\n'
                scan_evidence(service.encode())
                evidence = Path(os.environ['WATCH_PRIVATE_EVIDENCE'])
                (evidence / f'{scratch.name}-{turn.label}-service.txt').write_text(service)

            if re.search(r'(?m)^SERVICE spare ', observed):
                probes = re.findall(r'(?m)^SERVICE spare (\w+) (-?\d+) (\d+) (-?\d+|last|heap)$', observed)
                runner.require([probe[0] for probe in probes] == [row['source'] for row in rows],
                               f'{turn.label}: spare measurements {probes} differ from the replies')
                summary['probes'] = [[int(ballast), int(used), stop] for _, ballast, used, stop in probes]
            return summary


def free_observations(runner, label, observed, codes, measured):
    """The free heap the service logged after each reply, in callback order. A measured turn must show exactly
    one, with that reply's status, between each reply and the next reply or the service finish, and none after
    the finish; only those values are returned."""
    if not measured:
        return [int(value) for value in re.findall(r'(?m)^NET personal .+? status=-?\d+ ms=\d+ free=(\d+)$', observed)]
    lines = re.findall(r'(?m)^(?:SERVICE (reply) \w+ (-?\d+) \d+|NET personal .+? status=(-?\d+) ms=\d+ free=(\d+)|SERVICE (finish) .*)$', observed)
    groups, finished, stray = [], False, []
    for reply, code, status, value, finish in lines:
        if finish:
            finished = True
        elif reply and not finished:
            groups.append((int(code), []))
        elif status and finished:
            stray.append(int(status))
        elif status:
            if not groups:
                groups.append((None, []))
            groups[-1][1].append((int(status), int(value)))
    runner.require([code for code, _ in groups] == codes and not stray
                   and all([status for status, _ in seen] == [code] for code, seen in groups),
                   f'{label}: the delivered replies {codes} do not each have exactly one matching free= observation '
                   f'after them: {[(code, [status for status, _ in seen]) for code, seen in groups]}'
                   + (f', and {len(stray)} after the finish' if stray else ''))
    return [seen[0][1] for _, seen in groups]


def launch_closed(runner, root, case, theme, phase):
    scratch = key_check.private_dir(root / f'{case}-{theme}')
    prg = key_check.checked(scratch / f'{BASENAME}.prg', scratch)
    turns = {turn.label: (index, turn) for index, turn in enumerate(CLOSED[case])}
    runner.require(phase in turns, 'unknown closed temporal turn')
    index, turn = turns[phase]
    digest = runner.installed_hash(scratch / 'tmp', BASENAME) if index else None
    morning = runner.requests('morning')

    class Server(runner.PersonalServer):
        def __init__(self):
            super().__init__('morning-recommendation' if turn.reply == 'recommendation' else 'morning', PORT)
            size = (len(morning) if turn.reply == 'structured' else
                    {'oversize': 2, 'string-bound': 2, 'allocation': 2, 'get-401': 2,
                     'recommendation': 3, 'hrv-204': 5, 'hrv-500': 3}.get(turn.reply, int(bool(turn.reply))))
            self.expected = morning[int(turn.kept):size]

        def payload(self, request, position):
            payload = super().payload(request, position)
            if turn.label == 'late-night-sync' and request.source == 'sleep':
                day = FIXTURE.watch_day(request.last)
                payload[0]['sleepWindowConfirmed'] = True
                payload[0]['nextSleepNeed'].update(actual=480, calendarDate=str(day + FIXTURE.DAY),
                                                   recommendedBedtimeStartMins=1300, recommendedBedtimeEndMins=1320)
            return payload

        def reply(self, request, position):
            sleep = 0 if turn.kept else 1
            if turn.reply in ('oversize', 'string-bound') and position == sleep:
                payload = FIXTURE.watch_payload(request.source, request.first, request.last)
                # The smaller reply reaches the parser; the larger must be refused by the SDK.
                payload[0]['inventedOversizeField'] = 'x' * (1024 * 1024 if turn.reply == 'oversize' else 513)
                return 200, 'application/json', json.dumps(payload, separators=(',', ':')).encode()
            if turn.reply.startswith('hrv-') and position == sleep + 1:
                return int(turn.reply[-3:]), 'application/json', b''
            if turn.reply == 'allocation' and position == sleep:
                return 507, 'text/plain', b''
            if turn.reply == 'get-401' and position == sleep:
                return 401, 'text/plain', b''
            if turn.reply in ('token-401', 'token-403', 'throttle-429'):
                return int(turn.reply[-3:]), 'text/plain', b''
            return super().reply(request, position)

    with Server() as server:
        worker = Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            results = closed_walk(runner, scratch, prg, server, case, index, turn)
        except key_check.Failure as error:
            raise ValueError(str(error)) from None
        finally:
            server.shutdown()
            worker.join()
        runner.require(not server.rejected and len(server.measurements) == len(server.expected),
                       'registered service request list differs')
        runner.require(not index or digest == runner.installed_hash(scratch / 'tmp', BASENAME), 'cold restart reinstalled the app')
        setting = key_check.store_path(scratch, 'SET')
        runner.require(setting is not None, 'closed turn did not preserve the settings store')
        value = key_check.setting_value(setting.read_bytes())
        expected = FIXTURE.API_KEY.encode() if phase == 'stopped-with-setting' else b''
        runner.require(value == expected, 'registered service changed the active setting')
        return results | {'cold_restart': bool(index), 'setting_empty': value == b''}


# Simulation > Background Events lists the event types in a fixed order; this is the position of each one used here.
BACKGROUND_EVENTS = {'Activity Completed Event': 8}


def raise_background_event(kind):
    """Has the SDK deliver one background event to the app it last ran, as its Simulation menu does."""
    window = key_check.simulator_window()
    key_check.run(['xdotool', 'mousemove', '--window', window, '162', '12', 'click', '1',
                   'mousemove', '--window', window, '204', '162', 'click', '1'], message='SDK Background Events menu did not open')
    dialog = subprocess.check_output(['xdotool', 'search', '--sync', '--onlyvisible', '--name', '^Background Events$'],
                                     text=True, timeout=20).split()[-1]
    downs = ['Down'] * BACKGROUND_EVENTS[kind]
    key_check.run(['xdotool', 'mousemove', '--window', dialog, '225', '48', 'click', '1', 'key', '--delay', '80', *downs, 'Return',
                   'mousemove', '--window', dialog, '189', '162', 'click', '1'], message=f'SDK did not raise a {kind}')


def launch_install(runner, root, case, theme, phase):
    """Opens the package the way an install does, and reads what the app logged about its registration.

    The simulator always starts the app, so the cases take the foreground's own registration out; what
    the log shows registered is the install handler's or the glance's. Where a case says a registration
    wakes the service, a real scheduled turn has to start and finish after it, and an activity completion
    the SDK raises has to reach the service too."""
    scratch = key_check.private_dir(root / f'{case}-{theme}')
    prg = key_check.checked((scratch / 'changed' if phase == 'changed' else scratch) / f'{BASENAME}.prg', scratch)
    glance = case.startswith('glance')
    simulator_glance(scratch / 'home', glance)
    env = {**os.environ, 'TMPDIR': str(scratch / 'tmp'), 'HOME': str(scratch / 'home'),
           'XDG_CACHE_HOME': str(Path.home() / '.cache')}
    sim_env = {**env, 'LD_PRELOAD': os.environ['CIQ_FAKETIME'], 'FAKETIME': f'@{FIXTURE.WATCH_TODAY} 08:00:00'}
    logs = scratch / 'tmp/com.garmin.connectiq/GARMIN/APPS/LOGS'
    logs.mkdir(parents=True, exist_ok=True)
    app_log = logs / f'{BASENAME}.TXT'
    app_log.write_bytes(b'')
    last = 'glance' if glance else 'launch'
    wakes = case in ('install-registers', 'glance-registers')
    if phase == 'changed':
        # A watch takes a new build over the old one and keeps its storage; monkeydo's install would unlink the
        # storage. Put the new build where the first was and start it without a push.
        installed = key_check.checked(scratch / 'tmp/com.garmin.connectiq/GARMIN/APPS/MEDIA' / f'{BASENAME}.PRG', scratch)
        kept = scratch / 'tmp/com.garmin.connectiq/GARMIN/APPS/DATA/MEDIA/OBJSTORE'
        runner.require(any(kept.rglob('*.cmp')), f'{case}: the first phase left no storage to update over')
        runner.require(runner.installed_hash(scratch / 'tmp', BASENAME) != hashlib.sha256(prg.read_bytes()).hexdigest(),
                       f'{case}: the changed package is the one already installed')
        shutil.copyfile(prg, installed)
        shutil.copyfile(prg.with_suffix('.prg.debug.xml'), installed.with_name(f'{BASENAME}.PRG.DEBUG.XML'))
        restart = scratch / f'update-{phase}'
        restart.mkdir(mode=0o700)
        runner.cold_launcher(env, restart, BASENAME)

    def wait(pattern, timeout, pid):
        return subprocess.run([os.environ['WATCH_SIM_WAIT_FOR'], '--log', str(app_log), '--until', f'{pattern}|{runner.FAILURE}',
                               '--pid', str(pid), '--timeout', str(timeout)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode

    waits = {}
    with (scratch / f'sdk-{phase}.log').open('wb') as sdk_log, \
            key_check.process(['simulator'], env=sim_env, cwd=prg.parent, stdout=sdk_log) as sim:
        key_check.wait_for_listener(sim)
        with key_check.process(['monkeydo', str(prg), runner.DEVICE], env=env, cwd=prg.parent):
            waits['registration'] = wait(f'APP {last} registered=', 40, sim.pid)
            if case == 'install-update' and phase == 'first':
                # The app has to end properly for the SDK to keep its storage for the update.
                key_check.close_app()
                waits['stop'] = wait('APP stop', 30, sim.pid)
            if wakes:
                waits['temporal'] = wait('APP service temporal done', 60, sim.pid)
                raise_background_event('Activity Completed Event')
                waits['activity'] = wait('APP service activity done', 40, sim.pid)
            observed = app_log.read_text(errors='replace')
    diagnostics = '\n'.join([observed, (scratch / f'sdk-{phase}.log').read_text(errors='replace'),
                             *(path.read_text(errors='replace') for path in logs.glob('CIQ_LOG.*'))])
    runner.require(not re.search(runner.FAILURE, diagnostics, re.I), runner.sanitized_failure(diagnostics))
    events = re.findall(r'(?m)^APP ((?:install|launch|glance) registered=\S+(?: \d+)? activity=\w+|update)$', observed)
    seen = f'(waits {waits}, events {events})'
    runner.require(all(code == 0 for code in waits.values()), f'{case}/{phase}: the log never showed what the case waits for {seen}')
    if case == 'install-update' and phase == 'changed':
        runner.require('APP kept bedtime preferences' in observed, 'update did not verify saved bedtime preferences')
    registers = re.findall(r'(?m)^APP glance registers (temporal|activity)$', observed)
    started = [e for e in events if e.split()[0] in ('install', 'update')]
    both = 'registered=duration 300 activity=true'
    if case == 'glance-registers':
        runner.require(events == [f'glance {both}'] and registers == ['temporal', 'activity'],
                       f'{case}: opening only the glance did not register both wakes {seen}')
    elif case == 'glance-keeps-registration':
        runner.require(events == [f'install {both}', f'glance {both}'] and not registers,
                       f'{case}: the glance registered again over what the install made {seen}')
    else:
        # SDK 9.3.0's simulator raises onAppInstall at every start, also for a changed build over kept storage, and
        # never onAppUpdate; that is what this holds it to.
        runner.require(started == [e for e in events if e.startswith('install ')] and len(started) == 1,
                       f'{case}/{phase}: expected onAppInstall once and no onAppUpdate {seen}')
        runner.require(f'install {both}' in events and f'launch {both}' in events,
                       f'{case}/{phase}: install left the wakes unregistered when the app opened {seen}')
    if wakes:
        for turn in ('temporal', 'activity'):
            runner.require(re.search(rf'registered=duration 300 activity=true\n(?:.*\n)*?APP service {turn} start\n(?:.*\n)*?APP service {turn} done\n', observed),
                           f'{case}: no service turn for the {turn} wake started and finished after the registration {seen}')
    return {'requests': 0, 'events': events, 'service_turns': ['temporal', 'activity'] if wakes else []}


def verify_publication(runner, captures):
    runner.require(isinstance(captures, list) and len(captures) == 2, 'expected two published pairs')
    for pair, at, exertion in zip(captures, (1797408000, 1797408030), (28, 31)):
        runner.require(isinstance(pair, list) and len(pair) == 2 and all(isinstance(v, str) for v in pair),
                       'expected the two app complication strings')
        rec, exe = pair
        # The seeded day has a kept Recovery and no learned aim. Collection
        # credits 0.4 weighted minutes per 1000 steps in the refreshed pair.
        for value, expected in ((rec, f'1|{at}|72|green|X:{exertion},—,—,—|—'),
                                (exe, f'1|{at}|{exertion}|—|—|R:72|—|—|—|—|—|—|—')):
            fields = [i for i, (actual, want) in enumerate(zip(value.split('|'), expected.split('|'), strict=False))
                      if actual != want]
            runner.require(value == expected, f'app publication differed from seeded day (fields {fields})')


def consumer_fixture(runner, root, raw, output=None):
    fixture = Path(raw)
    runner.require(fixture in (root / f'app-publication-{theme}' / PUBLICATION_FILE for theme in THEMES),
                   'fixture not generated in private publication scratch')
    try:
        fixture = key_check.checked(fixture, root)
        runner.require(fixture.is_file() and fixture.stat().st_size <= 1024, 'invalid private publication fixture')
        data = fixture.read_bytes()
        scan_evidence(data)
        captures = json.loads(data)
        verify_publication(runner, captures)
        if output is None:
            return
        directory = consumer_scratch(runner, root, Path(output))
    except (key_check.Failure, FileNotFoundError, json.JSONDecodeError, UnicodeDecodeError):
        raise ValueError('invalid private publication fixture or scratch') from None
    manifest = ElementTree.parse(ROOT / 'watch/raring-face/manifest.xml')
    manifest.find(f'{{{key_check.NAMESPACE}}}application').set('id', CONSUMER_ID)
    ElementTree.register_namespace('iq', key_check.NAMESPACE)
    manifest.write(directory / 'manifest.xml', encoding='unicode')
    (directory / 'CompanionWire.mc').write_text(
        'module CompanionWire { const VALUES = ' + json.dumps(captures[0], ensure_ascii=False) + '; }\n'
        'module PrivateCompanion {\n'
        f'    const REFRESH = {json.dumps(captures[1], ensure_ascii=False)};\n'
        '    const STAMP = 1797408000;\n    const RECOVERY = 72;\n    const EXERTION = 28;\n}\n')


def consumer_scratch(runner, root, directory):
    runner.require(directory.parent == root and re.fullmatch(r'face-consumer\.[A-Za-z0-9]+', directory.name),
                   'consumer package must stay in private scratch')
    return key_check.private_dir(directory)


def consumer_tests(runner, root, path):
    prg = Path(path)
    try:
        runner.require(prg.name == 'tests.prg', 'unexpected consumer package name')
        consumer_scratch(runner, root, prg.parent)
        key_check.checked(prg, root)
        exclude(prg, (*key_check.FIXTURE_SYMBOLS, 'PersonalServiceTransport', 'personal.connectapi.garmin.com'))
        runner.require(any(key_check.contains(data, CONSUMER_ID) or bytes.fromhex(CONSUMER_ID) in data
                           for data in package_parts(prg)), 'private face identity missing')
        # A watch of its own: the suite's earlier launches leave Raring installed on theirs, publishing to the face.
        watch = prg.parent / 'watch'
        watch.mkdir(mode=0o700)
        env = {**os.environ, 'TMPDIR': str(watch)}
        with key_check.process(['simulator'], env=env, cwd=prg.parent) as sim, tempfile.TemporaryFile() as log:
            key_check.wait_for_listener(sim)
            result = subprocess.run(['monkeydo', str(prg), runner.DEVICE, '-t'], cwd=prg.parent, env=env,
                                    stdout=log, stderr=subprocess.STDOUT, timeout=90)
            log.seek(0)
            data = log.read()
        scan_evidence(data)
        output = data.decode(errors='replace')
        summary = re.search(r'^(PASSED|FAILED) \(passed=([0-9]+), failed=([0-9]+), errors=([0-9]+)\)$', output, re.M)
        executed = 'Executing test faceUsesPrivateAppPublication...' in output
        failure = re.search(runner.FAILURE, output, re.I) is not None
        runner.require(not failure and summary and summary[1] == 'PASSED' and executed,
                       f'private face consumer did not pass (exit {result.returncode}; case ran: {executed}; '
                       f'SDK error: {failure}' + (f'; {summary[0]})' if summary else ')'))
        print('private face consumer: passed', flush=True)
    except (key_check.Failure, subprocess.TimeoutExpired):
        raise ValueError('private face consumer did not finish') from None


def scan_evidence(data):
    markers = (FIXTURE.API_KEY, FIXTURE.RENEWAL_KEY, FIXTURE.WATCH_TOKEN)
    if any(key_check.contains(data, marker) for marker in markers):
        raise ValueError('invented credential found in retained evidence')


def isolation_preflight(runner):
    # Run outside the sandbox, where the real launcher checks caller overrides.
    check = [sys.executable, str(Path(runner.__file__).resolve())]
    isolate = ['scripts/watch-isolated.sh', '--private', '--', 'true']
    app_error = 'Personal simulator check: '
    private_error = 'private watch isolation: '
    for name, command, overrides, status, message in (
        ('non-private context', [*check, '--foreground-phase', 'isolation', 'light', 'isolate'], {}, 1,
         app_error + 'launch requires private watch isolation and the heavy pool'),
        ('caller HOME', isolate, {'HOME': '/dev/null/not-a-home'}, 2,
         private_error + 'caller HOME override is not allowed'),
        ('caller signing key', isolate, {'CIQ_DEVELOPER_KEY': '/dev/null/not-a-key.der'}, 2,
         private_error + 'caller signing key override is not allowed'),
        # Without the override guard, the extra arguments still prevent launch.
        ('caller URL', [*check, '--mode', 'integration', 'unused', 'unused'], {'WATCH_PERSONAL_URL': 'http://127.0.0.1:1'}, 1,
         app_error + 'caller Personal override is not allowed'),
        ('caller network', [*isolate, '--network'], {}, 2, private_error + '--network is not allowed'),
        ('non-private face consumer', ['scripts/watch-face-tests.sh', '--private-consumer', '/outside.json'], {}, 2,
         'Private consumer requires isolated scratch and one generated fixture'),
    ):
        try:
            result = subprocess.run(command, env={**os.environ, **overrides}, capture_output=True, text=True, timeout=20)
        except subprocess.TimeoutExpired:
            raise ValueError(f'isolation preflight: {name} did not refuse promptly') from None
        runner.require((result.returncode, result.stdout, result.stderr) == (status, '', message + '\n'),
                       f'isolation preflight: {name} did not refuse as expected')
        print(f'isolation preflight: {name} refused (exit {status})', flush=True)


def consumer_refusals(runner, root):
    consumer = ['scripts/watch-face-tests.sh', '--private-consumer']
    fixture = root / 'app-publication-light' / PUBLICATION_FILE
    for command, env, message in (
        ([*consumer, str(fixture)], {'HOME': '/outside'}, 'launch requires private watch isolation'),
        ([*consumer, str(fixture)], {'CIQ_DEVELOPER_KEY': '/outside.der'}, 'launch requires private watch isolation'),
        ([*consumer, str(root / '..' / PUBLICATION_FILE)], {}, 'fixture not generated in private publication scratch'),
        (['scripts/watch-isolated.sh', *consumer, str(fixture)], {}, 'cannot enter ordinary isolation from the private context'),
    ):
        refused = subprocess.run(command, env={**os.environ, **env}, capture_output=True, text=True, timeout=20)
        runner.require(refused.returncode != 0 and refused.stdout == '' and message in refused.stderr,
                       'private consumer isolation refusal did not hold')
    print('private face consumer: four isolation refusals', flush=True)


def isolation_packages(root, private_prg):
    menu = importlib.import_module('watch-menu-check')
    markers = (*key_check.FIXTURE_SYMBOLS, APP_ID, 'PersonalAppCases',
               'PersonalExpected', 'PersonalCheckTransport', 'PersonalServiceTransport', 'PersonalServiceProbe', 'PersonalNightIter',
               'PersonalPassiveTransport', 'PersonalFixture', '127.0.0.1:22346')
    for name in menu.PACKAGES:
        exclude(menu.build(root / 'ordinary-packages', name), markers)
    try:
        exclude(private_prg, markers)
    except ValueError:
        pass
    else:
        raise ValueError('package scanner missed its private positive control')
    for encoding in ('utf-8', 'utf-16le', 'utf-16be'):
        try:
            scan_evidence(FIXTURE.RENEWAL_KEY.encode(encoding))
        except ValueError:
            continue
        raise ValueError('credential scanner missed its positive control')


def run_case(runner, root, config, case, theme, twin=None):
    label = f'{case}-{theme}'
    scratch = root / label
    scratch.mkdir(mode=0o700)
    (scratch / 'tmp').mkdir(mode=0o700)
    home = scratch / 'home' / '.Garmin/ConnectIQ'
    home.mkdir(mode=0o700, parents=True)
    for resource in ('Devices', 'Fonts'):
        (home / resource).symlink_to(config.parent / resource, target_is_directory=True)
    shutil.copyfile(config, home / config.name)
    prg = build(scratch, runner, case, theme)
    if case == 'install-update':
        changed = scratch / 'changed'
        changed.mkdir(mode=0o700)
        build(changed, runner, case, theme, 'personal-app-changed')
    image_bytes = getattr(build, 'image_bytes', None)
    parity = (image_parity(production_image(root, runner), (build.image, build.functions))
              if case in CLOSED and case not in LAYOUT else None)
    if case == 'isolation':
        isolation_packages(root, prg)
        consumer_refusals(runner, root)
    result_by_phase = {}
    for phase, _ in ([(turn.label, ()) for turn in run_turns(case)] if case in CLOSED and case != 'closed-stop-and-settings' else phases(case)):
        cmd = ['unshare', '-rn', 'bash', '-c',
               'ip link set lo up && exec unshare --map-user="$1" --map-group="$2" "${@:3}"', '_',
               str(os.getuid()), str(os.getgid()), sys.executable, str(Path(runner.__file__).resolve()),
               '--foreground-phase', case, theme, phase]
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=125)
        runner.require(result.returncode == 0, f'{label}/{phase}: ' + result.stderr.strip()[-400:])
        result_by_phase[phase] = json.loads(result.stdout)
        shown = result_by_phase[phase].get('events') if case in INSTALL else f'{result_by_phase[phase]["requests"]} replies'
        print(f'{label}/{phase}: {shown}', flush=True)
    if case.endswith('-spare'):
        settle_spare(runner, label, case, result_by_phase, twin)
    elif scenario(case) in BINNING:
        # What the compiler says this unprobed image's service holds, kept beside the measured charge.
        for turn in run_turns(case):
            result_by_phase[turn.label]['service_image_bytes'] = image_bytes
    if parity:
        for turn in CLOSED[case]:
            if turn.measure:
                result_by_phase[turn.label]['image_parity'] = parity
    if case == 'app-publication':
        command = ['scripts/watch-face-tests.sh', '--private-consumer', str(scratch / PUBLICATION_FILE)]
        consumer = subprocess.run(command, capture_output=True, text=True, timeout=130)
        runner.require((consumer.returncode, consumer.stdout) == (0, 'private face consumer: passed\n'),
                       f'{label}: private consumer failed (exit {consumer.returncode}): ' + consumer.stderr.strip()[:240])
        result_by_phase['publication']['face_consumer'] = True
    for frame in (scratch / 'frames').glob('*/*.png'):
        scan_evidence(frame.read_bytes())
    print(f'{label}: passed', flush=True)
    return result_by_phase


# How a run ends when the service ran out of memory, rather than the harness failing.
OUT_OF_MEMORY = re.compile(r'finish -40[23]\b|[Oo]ut [Oo]f [Mm]emory|[Mm]emory [Ee]rror')
UNMEASURABLE = 'less spare than the prober can measure'
# What the SDK adds to a held byte array; a control reports what it really held.
HELD_HEADER = 24


def settle_spare(runner, label, case, results, twin):
    """Hold every measured reply to the floor.

    A reply's spare is what the probed service had in use as its largest delivered probe arrived, less what
    the same turn of the case run without the prober (`twin`) had in use as the real reply arrived: the
    ballast, its header and the prober itself, as measured. Both builds use the same heart-rate source, so
    the synthetic iterator's cost is never part of it. A probe still being delivered at the last size leaves
    more than that. One refused with an empty ballast has less than the prober can measure, which says
    nothing about the floor: that raises UNMEASURABLE."""
    for turn in CLOSED[case]:
        if not turn.measure:
            continue
        measured, plain = results[turn.label], twin[turn.label]
        where = f'{label}/{turn.label}'
        runner.require('probes' in measured, f'{where}: no spare was measured')
        same = ('reply_kinds', 'sdk_reply_codes', 'body_bytes')
        runner.require(all(measured[key] == plain[key] for key in same) and
                       len(measured['probes']) == len(plain['reply_used_bytes']) > 0,
                       f'{where}: the probed and unprobed turns did not see the same replies')
        spare, more = [], []
        for (ballast, used, stop), real, kind in zip(measured['probes'], plain['reply_used_bytes'], plain['reply_kinds']):
            runner.require(stop in ('last', 'heap', '-402', '-403'),
                           f'{where}: a {kind} probe was refused for a reason other than memory ({stop})')
            if ballast < 0:
                raise ValueError(f'{where}: a {kind} reply has {UNMEASURABLE} ({used - real} B)')
            spare.append(used - real)
            more.append(stop in ('last', 'heap'))
        measured['reply_spare_bytes'] = spare
        measured['spare_is_a_lower_bound'] = more
        measured['minimum_spare_bytes'] = min(spare)
        measured['unprobed_reply_used_bytes'] = plain['reply_used_bytes']
        # What the prober itself holds at each real reply, which the figures above already include.
        measured['prober_resident_bytes'] = [used - real for used, real in
                                             zip(measured['reply_used_bytes'], plain['reply_used_bytes'])]
        shown = ', '.join(f'{kind} {value}{"+" if bound else ""}' for kind, value, bound in
                          zip(plain['reply_kinds'], spare, more))
        goal = ('met' if min(spare) >= SPARE_GOAL else
                'unknown' if any(bound and value < SPARE_GOAL for value, bound in zip(spare, more)) else 'not met')
        print(f'{where}: spare per reply [{shown}] in {FIXTURE.SPARE_STEP} B steps (+ means at least; prober resident '
              f'{measured["prober_resident_bytes"]} B); floor {SPARE_FLOOR}, goal {SPARE_GOAL} {goal}', flush=True)
        if min(spare) < SPARE_FLOOR:
            raise ValueError(f'{where}: a reply has less than {SPARE_FLOOR} B spare: {spare}')


def held_control(runner, root, config, case, plain, held):
    """Whether the unprobed service delivers every reply while holding `held` bytes more in its measured
    turn: what it held at each reply beyond its twin, or None when it ran out of memory."""
    name = f'{case}_hold{held}'
    hold_case(name)
    try:
        results = run_stored_case(runner, root, config, name, 'light', None)
    except ValueError as error:
        if not OUT_OF_MEMORY.search(str(error)):
            raise
        scan_evidence(str(error).encode())
        print(f'{name}: ran out of memory: {str(error)[:300]}', flush=True)
        shutil.rmtree(root / f'{name}-light', ignore_errors=True)
        return None
    label = run_turns(name)[-1].label
    shutil.rmtree(root / f'{name}-light', ignore_errors=True)
    return [used - real for used, real in zip(results[label]['reply_used_bytes'], plain[label]['reply_used_bytes'])]


def controls(runner, root, cases=CONTROL_CASES):
    """Checks the probed spare against memory held in the unprobed service: for each case, the most it can
    hold and still deliver everything, and the least it cannot, in 8 B steps. Fails unless the probed figure
    is exactly what direct delivery holds (a lower bound may not exceed it), and when nothing made a control
    run out."""
    measured = suite(runner, root, cases=cases)
    config = Path.home() / '.Garmin/ConnectIQ/simulator.ini'
    summary, failed = {}, []
    for case in cases:
        twin = f'{case}-nofeed-light' if scenario(case) in BINNING and not fed(case) else f'{case}-light'
        probed_name = f'{case}-feed-spare-light' if fed(case) else f'{case}-spare-light'
        plain, probed = measured.get(f'{case}-light'), measured.get(probed_name)
        label = [turn.label for turn in CLOSED[case] if turn.measure][-1]
        if not plain or not probed or 'minimum_spare_bytes' not in probed.get(label, {}):
            failed.append(f'{case}: no measurement to check')
            continue
        spare = probed[label]['minimum_spare_bytes']
        passed, refused = None, None
        try:
            held = max(8, (spare - 96) // 8 * 8)
            while passed is None or refused is None or refused - passed[0] > 8:
                if passed and refused:
                    held = (passed[0] + refused) // 16 * 8
                extra = held_control(runner, root, config, case, plain, held)
                if extra is None:
                    refused = held
                    if passed is None:
                        runner.require(held > 8, f'{case}: ran out of memory with nothing held')
                        held = max(8, held - 256)
                else:
                    passed = held, min(extra)
                    held += 192
                    runner.require(held < 16_384, f'{case}: no held size ran out of memory')
        except (ValueError, subprocess.TimeoutExpired) as error:
            failed.append(f'{case}: control inconclusive: {error}')
            continue
        summary[case] = {'probed_spare': spare, 'held_and_delivered': passed[1], 'held_and_refused': passed[1] + refused - passed[0]}
        print(f'{case}/{label}: probed spare {spare}; unprobed service delivered holding {passed[1]} B more and ran out '
              f'holding {passed[1] + refused - passed[0]} B more (difference {spare - passed[1]} B)', flush=True)
        entry = probed[label]
        at_least = entry.get('checked_by') or any(
            more for value, more in zip(entry['reply_spare_bytes'], entry['spare_is_a_lower_bound']) if value == spare)
        if spare > passed[1] or not at_least and spare != passed[1]:
            failed.append(f'{case}: the probed spare is {spare} and direct delivery holds {passed[1]}')
    measured['controls'] = summary
    for problem in failed:
        print(f'control failed: {problem}', flush=True)
        measured[problem] = {'passed': False}
    return measured


def floor_control(runner, root, config, case, plain):
    """The floor, delivered directly: the unprobed service has to finish the case, every reply delivered and
    processed, while holding SPARE_FLOOR more in its measured turns. Returns None if it doesn't."""
    try:
        extra = held_control(runner, root, config, case, plain, SPARE_FLOOR - HELD_HEADER)
        if extra is None or min(extra) < SPARE_FLOOR:
            return None
    except (ValueError, subprocess.TimeoutExpired) as error:
        scan_evidence(str(error).encode())
        print(f'{case}: the held control failed: {error}', flush=True)
        return None
    print(f'{case}: delivered directly while the unprobed service held {min(extra)} B more', flush=True)
    return {turn.label: {'requests': 0, 'minimum_spare_bytes': SPARE_FLOOR, 'checked_by': 'held control'}
            for turn in CLOSED[case] if turn.measure}


def expand(cases):
    """The cases and twins to run, in order. A `-spare` case is measured against its baseline, which has
    to be selected too: select the baseline, which runs its spare twin."""
    names = []
    for case in cases:
        if case.endswith('-spare'):
            if base_case(case) not in cases:
                raise ValueError(f'{case}: its baseline {base_case(case)} is not selected, so nothing would be measured')
            # Its baseline's expansion runs it, after that baseline, wherever it was listed.
            continue
        names.extend(name for name in (case, f'{case}-nofeed', f'{case}-spare', f'{case}-feed-spare')
                     if (name in CLOSED or name == case) and name not in names)
    return names


# The cases whose result comes from a second run.
RETRIED = []


def run_stored_case(runner, root, config, case, theme, twin):
    """Run a case, and once more from scratch if the simulator didn't start or lost its store between turns."""
    try:
        return run_case(runner, root, config, case, theme, twin)
    except ValueError as error:
        if STORE_LOST not in str(error) and not str(error).endswith(NO_TRANSPORT):
            raise
        scan_evidence(str(error).encode())
        print(f'{case}-{theme}: {error}; running the case again', flush=True)
        shutil.rmtree(root / f'{case}-{theme}', ignore_errors=True)
        RETRIED.append(f'{case}-{theme}')
        return run_case(runner, root, config, case, theme, twin)


def suite(runner, root, cases=('fresh-install', *(case for case in CLOSED if not case.endswith(('-spare', '-nofeed')) and case not in LAYOUT),
                               'app-publication',
                               'first-save-open', 'first-save-closed',
                               'history-and-renewal', 'sync-stop-renewal', 'missed-night', 'history-across-midnight', 'fill-on-open',
                               'foreground-weekly', 'gate-and-results',
                               'gate-competition', 'isolation', *INSTALL)):
    config = Path.home() / '.Garmin/ConnectIQ/simulator.ini'
    if not config.exists():
        config.write_text('UseHttpsRequirements=0\n')
    results = {}
    retried = len(RETRIED)
    for case in expand(cases):
        for theme in THEMES if case in ('first-save-open', 'first-save-closed', 'history-and-renewal', 'sync-stop-renewal',
                                       'gate-and-results', 'app-publication') else ('light',):
            label = f'{case}-{theme}'
            try:
                bad = (None, {'passed': False})
                base = base_case(case)
                baseline = f'{base}-nofeed-{theme}' if scenario(case) in BINNING and not fed(case) else f'{base}-{theme}'
                if case.endswith('-spare'):
                    if baseline not in results:
                        raise ValueError(f'{label}: its baseline {baseline} has no result, so nothing would be measured')
                    if results[baseline] in bad:
                        continue
                results[label] = run_stored_case(runner, root, config, case, theme, results.get(baseline))
                # The probe times one delivery at a time; the floor also has to hold for the whole case.
                if case.endswith('-spare') and fed(case) == fed(base) and not floor_control(
                        runner, root, config, base, results[f'{base}-{theme}']):
                    raise ValueError(f'{label}: the unprobed service does not deliver while holding {SPARE_FLOOR} B more')
            except (ValueError, subprocess.TimeoutExpired) as error:
                message = str(error) if isinstance(error, ValueError) else 'private case timed out'
                scan_evidence(message.encode())
                unprobed = results.get(f'{base_case(case)}-{theme}')
                if (case.endswith('-spare') and unprobed not in (None, {'passed': False}) and
                        (UNMEASURABLE in message or OUT_OF_MEMORY.search(message))):
                    print(f'{label}: the prober could not measure: {message}', flush=True)
                    checked = floor_control(runner, root, config, base_case(case), unprobed)
                    if checked:
                        print(f'{label}: at least {SPARE_FLOOR} B spare, not measured further; goal {SPARE_GOAL} not met',
                              flush=True)
                        results[label] = checked
                        continue
                print(f'{label}: failed: {message}', flush=True)
                results[label] = {'passed': False}
    results['retried_after_a_simulator_fault'] = RETRIED[retried:]
    if RETRIED[retried:]:
        print(f'passed or failed on a second run, not cleanly: {", ".join(RETRIED[retried:])}', flush=True)
    results['requests'] = sum(phase['requests'] for case in results.values() if isinstance(case, dict)
                              for phase in case.values() if isinstance(phase, dict))
    return results
