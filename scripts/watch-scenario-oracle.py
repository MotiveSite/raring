#!/usr/bin/env python3
"""Judges a scripts/watch-scenario.py trace against expectations the app had no part in.

    scripts/watch-scenario-oracle.py ROOT

Expected values come from the invented inputs in ROOT/plan.json and the watch profile the trace prints, with
the documented rules restated in scripts/watch-expect.py (and the weekly goals here). Heart rate the collector
could not have read (older than 6 h at every pass, or never measured) is expected to be unavailable. A failure
that a confirmed app defect explains exactly is labelled as known; it still fails. Writes ROOT/verdict.json;
exit 2 when the trace is incomplete or unreadable or a comparison was never made, whatever else was found,
else 1 when any check fails.
"""
import importlib
import json
import re
import statistics
import sys
import traceback
from datetime import date, timedelta
from pathlib import Path

expect = importlib.import_module('watch-expect')
garmin, plan = expect.garmin, expect.plan
# The closed app looks at a finished night once more this long after, and reads the night before with it.
RECHECK = 2 * 3600
# How long an open may take to read and score what it finds.
OPEN_DRAIN = 15 * 60
CATEGORIES = ('run', 'workout rows', 'weekly goals', 'daily effort', 'lifting points', 'score timing',
              'score inputs', 'score value', 'baseline nights', 'nights imported', 'weight')


def value(word):
    if word == 'null':
        return None
    return float(word) if re.fullmatch(r'-?\d+\.\d+(e-?\d+)?', word) else int(word)


def fields(text):
    return {k: value(v) for k, v in re.findall(r'(\w+)=(null|-?[\d.]+(?:e-?\d+)?)(?=\s|$)', text)}


def parse(lines):
    trace = {'profile': None, 'scores': {}, 'bases': {}, 'weeks': {}, 'days': {}, 'rows': {}, 'weight': {},
             'done': False, 'resumed': 0, 'fails': []}
    for line in lines:
        if not line.startswith('SCEN '):
            continue
        word, _, rest = line[5:].partition(' ')
        if word == 'profile':
            match = re.match(r'rest=(\d+) max=(\d+) zones=\[([\d, ]+)\]', rest)
            trace['profile'] = {'rest': int(match[1]), 'max': int(match[2]),
                                'zones': [int(v) for v in match[3].split(',')]}
        elif word == 'sportzones':
            sport, _, tail = rest.partition(' ')
            trace.setdefault('zones', {})[int(sport)] = json.loads(tail)
        elif word == 'score':
            day, _, tail = rest.partition(' ')
            trace['scores'][int(day)] = fields(tail)
        elif word == 'base':
            day, _, tail = rest.partition(' ')
            trace['bases'][int(day)] = [[value(v) for v in night.split(',')] for night in tail.split(';') if night]
        elif word == 'week':
            day, _, tail = rest.partition(' ')
            match = re.match(r'rows=(\[.*\]) met=(\d+) scored=(\d+) why=(\S+) pct=(\S+) atLeast=(\S+)', tail)
            trace['weeks'][int(day)] = {'rows': json.loads(match[1]), 'met': int(match[2]), 'scored': int(match[3]),
                                        'pct': value(match[5])}
        elif word == 'day':
            day, _, tail = rest.partition(' ')
            trace['days'][int(day)] = fields(tail)
        elif word == 'row':
            day, _, tail = rest.partition(' ')
            row = [float(v) for v in tail.strip('[]').split(',')]
            trace['rows'].setdefault(int(day), []).append(row)
        elif word == 'weight':
            day, _, tail = rest.partition(' ')
            trace['weight'][int(day)] = [float(v) for v in re.findall(r'-?[\d.]+', tail) if v != 'null']
        elif word == 'done':
            trace['done'] = True
        elif word == 'resumed':
            trace['resumed'] += 1
        elif word == 'FAIL':
            trace['fails'].append(rest)
    return trace


class Scenario(expect.Truth):
    """The invented world of one scenario and every moment the collector ran in it."""

    def __init__(self, data):
        super().__init__(data)
        self.first = date.fromisoformat(data['first'])
        passes = [t for t in range(data['first_pass'], data['end'] + 1, 300)
                  if not any(a <= t < b for a, b in data['off'])]
        self.runs = sorted(passes + [e[0] for e in data['events'] if e[1] in ('receipt', 'open')])
        unreachable = data.get('away', []) + [[f['from'], f['to']] for f in data.get('faults', [])]
        self.opens = [e[0] for e in data['events']
                      if e[1] == 'open' and not any(a <= e[0] < b for a, b in unreachable)]

    def held(self, day, kind):
        """When the app first holds `kind` of the night ending on `day`, or None if it never reads it."""
        # The first import reads NIGHTS dates, the day of setup among them.
        if day <= self.first - timedelta(days=expect.NIGHTS):
            return None
        ready = self.ready(day, (kind,))
        if ready is None or self.local(ready).date() <= day:
            return ready
        # A night that arrives on a later day is read by an open, from two days before setup on. Closed, only
        # the read of the next day's night takes it along: when that first finds sleep, and at its one recheck.
        after = day + timedelta(days=1)
        found, complete = self.due(after, ('sleep',)), self.due(after)
        closed = [t for t in (found, None if complete is None else complete + RECHECK)
                  if t is not None and self.local(t).date() == after]
        opens = [t for t in self.opens if day >= self.first - timedelta(days=2)
                 and 0 < (self.local(t).date() - day).days < expect.NIGHTS]
        return min((t for t in closed + opens if t >= ready), default=None)

    def expected_night(self, day, by, drop_late=False):
        # The watch keeps today and NIGHTS dates before it: an older night is gone when a late one is scored.
        if day < self.local(by).date() - timedelta(days=expect.NIGHTS):
            return [None] * 4
        sleep, hrv, need, low, _ = self.night(day)

        def has(kind):
            at = self.held(day, kind)
            return at is not None and at <= by

        slept = has('sleep')
        return [hrv if has('hrv') else None, low if slept else None, sleep if slept else None,
                need if slept else None]

    def score(self, got, day, by):
        # The failures the shared rules can name here are fixed, so a difference is unexplained.
        documented, labels = super().score(got, day, by)
        return documented, [] if labels == [] else None

    def vouched(self, work):
        receipt = work.get('receipt')
        return (work['sport'] == plan.TRAINING and receipt is not None
                and receipt <= work['start'] + work['seconds'] + expect.RECEIPT_SLACK)

    def rows(self, zones, rest, high):
        """{day number: rows [start, minutes, class, zone 2, zone 4-5, coverage %, weighted]}."""
        read, out = self.read_by(self.runs), {}
        for work in self.data['workouts']:
            if work['start'] not in read:
                continue
            day = self.number(self.local(work['start']).date())
            out.setdefault(day, []).append(
                self.row(work, zones, read[work['start']], self.vouched(work), rest, high))
        return out


def weekly(data, rows, ws):
    """[[goal, done, target, status], ...] of the week starting on day `ws`: 0 met, 1 missed, 2 unread."""
    kept = [r for d in range(ws, ws + 7) for r in rows.get(d, [])]
    out = []
    for goal, (_, target) in enumerate(data['goals']):
        if goal == 0:
            done = sum(r[2] == plan.STRENGTH_CLASS for r in kept)
            unread = sum(r[2] == plan.UNSURE_CLASS for r in kept)
        else:
            minutes = [r[goal + 2] for r in kept if r[2] == plan.CARDIO_CLASS]
            done = sum(m for m in minutes if m >= 0)
            unread = sum(m < 0 for m in minutes)
        out.append([goal, done, target, 0 if done >= target else 2 if unread else 1])
    return out


def judge(root):
    data = json.loads((root / 'plan.json').read_text())
    trace = parse((root / 'trace.log').read_text(errors='replace').splitlines())
    truth = Scenario(data)
    failures, compared = {}, set()

    def compare(category, ok, message, known=None):
        compared.add(category)
        if not ok:
            failures.setdefault(category, []).append((message, known))

    for message in trace['fails']:
        compare('run', False, message)
    complete = trace['done'] and trace['profile'] is not None
    compare('run', complete, 'the trace is incomplete')
    if not complete:
        return report(root, data, failures, compared, {})
    restarts = sum(e[1] == 'restart' for e in data['events'])
    compare('run', trace['resumed'] == restarts, f"resumed {trace['resumed']} times, expected {restarts}")

    rest_hr, max_hr = trace['profile']['rest'], trace['profile']['max']
    first = truth.number(truth.first)
    days = range(first, first + data['days'])
    names = {w['start']: f"{w['name']} {w['day']}" for w in data['workouts']}
    counted = {'days': data['days'], 'workouts': len(data['workouts'])}

    rows = truth.rows(trace['zones'], rest_hr, max_hr)
    for day in sorted(set(rows) | set(trace['rows'])):
        want = {r[0]: r for r in rows.get(day, [])}
        got = {int(r[0]): r for r in trace['rows'].get(day, [])}
        compare('workout rows', len(got) == len(trace['rows'].get(day, [])), f'{truth.day(day)}: a row twice')
        for start, row in want.items():
            compare('workout rows', start in got, f'{names[start]}: not credited')
            if start not in got:
                continue
            for label, index, slack in (('minutes', 1, 0), ('class', 2, 0), ('zone 2 min', 3, 1),
                                        ('zone 4-5 min', 4, 1), ('coverage %', 5, 2), ('weighted', 6, 0.5)):
                compare('workout rows', abs(row[index] - got[start][index]) <= slack,
                        f'{names[start]}: {label} {got[start][index]:g}, expected {row[index]:g}')
        for start in got.keys() - want.keys():
            compare('workout rows', False, f'{truth.day(day)}: a row nobody recorded, at {truth.stamp(start)}')

    weeks = {}
    for ws in range(first, first + data['days'], 7):
        result = weekly(data, rows, ws)
        weeks[str(truth.day(ws))] = result
        got = trace['weeks'].get(ws)
        compare('weekly goals', got is not None, f'week of {truth.day(ws)}: never reported')
        if got is not None:
            compare('weekly goals', got['rows'] == result, f"week of {truth.day(ws)}: [goal, done, target, "
                                                           f"status] {got['rows']}, expected {result}")
    counted['weeks'] = weeks

    begin = truth.runs[0] - expect.KEPT_HR
    effort = truth.tally(begin, data['end'], rest_hr, max_hr, truth.runs)
    modelled = truth.window_tally(begin, truth.runs, rest_hr, max_hr)
    shortfall = []
    for day in days:
        (want_t, want_c), (model_t, model_c) = effort.get(day, [0.0, 0]), modelled.get(day, [0.0, 0])
        got = trace['days'].get(day, {})
        t, c = got.get('t') or 0, got.get('c') or 0
        if want_c:
            shortfall.append(1 - c / want_c)
        known = ['pass'] if abs(t - model_t) <= min(0.5, expect.slack(model_t, 0)) and abs(c - model_c) <= 60 else None
        compare('daily effort', abs(t - want_t) <= (min(max(1.0, 0.005 * want_t), 0.05 * want_t) + 0.01),
                f'{truth.day(day)}: weighted minutes {t:.1f}, expected {want_t:.1f}', known)
        compare('daily effort', abs(c - want_c) <= 120,
                f'{truth.day(day)}: covered {c} s, expected {want_c} s', known)
        points = expect.lifting((w['seconds'] // 60, truth.vouched(w)) for w in data['workouts']
                                if truth.local(w['start']).date() == truth.day(day))
        compare('lifting points', abs((got.get('lf') or 0) - points) <= 0.01,
                f"{truth.day(day)}: lifting points {got.get('lf') or 0}, expected {points:.2f}")
    counted['mean_coverage_shortfall'] = round(statistics.mean(shortfall), 3) if shortfall else None

    latency = {}
    for day in days:
        when = truth.day(day)
        ready = truth.ready(when)
        got = trace['scores'].get(day)
        held = [truth.held(when, kind) for kind in ('sleep', 'hrv')]
        held = None if None in held else max(held)
        if held is None or held >= data['end']:
            if held is None:
                compare('score timing', got is None,
                        f"{when}: scored {got and got['rc']} although the app never reads both")
            continue
        compare('score timing', got is not None,
                f'{when}: never scored, though the app could read both readings from {truth.stamp(held)}')
        if got is None:
            continue
        delay = got['at'] - ready
        latency[str(when)] = round(delay / 60)
        compare('score timing', delay >= 0, f'{when}: scored {-delay // 60} min before both readings existed')
        compare('score timing', got['at'] <= (truth.due(when) if held == ready else held + OPEN_DRAIN),
                f"{when}: scored {delay // 60} min after the readings were readable "
                f"({truth.stamp(ready)} to {truth.stamp(got['at'])})")
        sleep, hrv, need, low, _ = truth.night(when)
        for label, want, slack in (('sl', sleep, 0), ('hv', hrv, 0), ('nd', need, 0), ('rh', low, 1)):
            compare('score inputs', got[label] is not None and abs(got[label] - want) <= slack,
                    f'{when}: {label}={got[label]}, expected {want}')
        documented, labels = truth.score(got['rc'], when, got['at'])
        compare('score value', got['rc'] == documented,
                f"{when}: Recovery {got['rc']}, the documented formula gives {documented}", labels or None)

        counted_nights = sum(night[0] is not None for night in trace['bases'].get(day, []))
        readable = sum(truth.expected_night(when - timedelta(days=back), got['at'])[0] is not None
                       for back in range(1, expect.NIGHTS + 1))
        compare('baseline nights', counted_nights == readable,
                f'{when}: scored over {counted_nights} of the {readable} nights the app held by then')
    counted['scored'] = len(latency)
    counted['minutes_from_readable_to_score'] = latency

    for day in days:
        when = truth.day(day)
        got = trace['days'].get(day, {})
        sleep, hrv, need, low, _ = truth.night(when)
        for field, kind, want, slack in (('hv', 'hrv', hrv, 0), ('sl', 'sleep', sleep, 0),
                                         ('nd', 'sleep', need, 0), ('rh', 'sleep', low, 1)):
            at = truth.held(when, kind)
            if at is None or at >= data['end'] - 86400:
                continue
            compare('nights imported', got.get(field) is not None and abs(got[field] - want) <= slack,
                    f'{when}: {field}={got.get(field)}, expected {want}, readable from {truth.stamp(at)}')

    for day in days:
        when = truth.day(day)
        weighed = when not in truth.world.missing and when.toordinal() % 3 != 1
        got = trace['weight'].get(day)
        want = garmin.weight_grams(when) if weighed else None
        compare('weight', (got[0] if got else None) == want,
                f'{when}: weight {got[0] if got else None} g, expected {want}')
    return report(root, data, failures, compared, counted)


def report(root, data, failures, compared, counted):
    known = {c: sum(bool(k) for _, k in rows) for c, rows in failures.items()}
    verdict = {
        'mutant': data.get('mutant'), 'passed': not failures and compared == set(CATEGORIES),
        'checks': {c: 'failed' if c in failures else 'passed' if c in compared else 'not checked'
                   for c in CATEGORIES},
        'known_app_failures': {c: sorted({expect.KNOWN[k] for _, names in rows for k in names or ()})
                               for c, rows in failures.items() if known[c]},
        'unexplained_failures': {c: [m for m, k in rows if not k] for c, rows in failures.items()
                                 if known[c] < len(rows)},
        'counted': counted, 'failures': {c: [m for m, _ in rows] for c, rows in failures.items()}}
    (root / 'verdict.json').write_text(json.dumps(verdict, indent=1))
    for category, status in verdict['checks'].items():
        rows = failures.get(category, [])
        note = f': {len(rows)} failed, {known[category]} of them known app failures' if rows else ''
        print(f'{status:11} {category}{note}')
        for message, _ in [r for r in rows if not r[1]][:6] or rows[:3]:
            print(f'              {message}')
    complete = 'run' not in failures and compared == set(CATEGORIES)
    print('PASS' if verdict['passed'] else 'FAIL', f"scored {counted.get('scored')} of {data['days']} days")
    return 0 if verdict['passed'] else 1 if complete else 2


def main(root):
    try:
        return judge(root)
    except Exception as error:
        # Never exit 1, which would read as a finding about the app.
        traceback.print_exc()
        print(f'watch scenario oracle: unusable evidence: {type(error).__name__}: {error}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main(Path(sys.argv[1]).resolve()))
