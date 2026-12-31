#!/usr/bin/env python3
"""Judges a scripts/watch-scenario.py trace against expectations the app had no part in.

    scripts/watch-scenario-oracle.py ROOT

Expected values come from the invented inputs in ROOT/plan.json and the watch profile the trace prints,
with the documented rules restated here: saved-activity and goal credit, weighted minutes by heart-rate
reserve with a sample speaking for at most 120 s, Recovery against a 60-night baseline, and the weekly goals.
Heart rate the collector could not have read (older than 6 h at every pass, or never measured) is expected
to be unavailable. Writes ROOT/verdict.json; exit 1 when any check fails.
"""
import importlib
import json
import math
import re
import statistics
import sys
from datetime import date, datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

garmin = importlib.import_module('watch-trial-garmin')
plan = importlib.import_module('watch-trial-plan')

EPOCH = date(1970, 1, 1).toordinal()
KEPT_HR = 6 * 3600
HOLD = 120
ACTIVITIES_PER_RUN = 2
COVER_PCT = 60
RECEIPT_SLACK = 7200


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


class Truth:
    """What the invented world held, and when the watch could read it."""

    def __init__(self, data):
        self.data = data
        self.zone = ZoneInfo(data['zone'])
        self.first = date.fromisoformat(data['first'])
        self.world = garmin.World(data['zone'], data['arrivals'], data['faults'], missing=data['missing'])
        off = data['off']
        passes = [t for t in range(data['first_pass'], data['end'] + 1, 300)
                  if not any(a <= t < b for a, b in off)]
        extra = [e[0] for e in data['events'] if e[1] in ('receipt', 'open')]
        # Every moment the collector ran.
        self.runs = sorted(passes + extra)

    def number(self, day):
        return day.toordinal() - EPOCH

    def day(self, number):
        return date.fromordinal(number + EPOCH)

    def local(self, when):
        return datetime.fromtimestamp(when, self.zone)

    def stamp(self, when):
        return f'{self.local(when):%a %m-%d %H:%M}'

    def blank(self, minute):
        return any(a <= minute < b for a, b in self.data['blanks'])

    def bpm(self, when):
        return plan.bpm(when, self.data['workouts'], self.data['zone'])

    def rows(self, zones):
        """{day number: rows [start, minutes, class, zone 2, zone 4-5]} as each activity is first read."""
        work = self.data['workouts']
        read, out = set(), {}
        for now in self.runs:
            if len(read) == len(work):
                break
            due = sorted((w for w in work if w['start'] + w['seconds'] <= now and w['start'] not in read),
                         key=lambda w: -w['start'])[:ACTIVITIES_PER_RUN]
            for w in due:
                read.add(w['start'])
                minutes = [m for m in range(w['start'], w['start'] + w['seconds'], 60)
                           if m >= now - KEPT_HR and not self.blank(m)]
                if w['sport'] == plan.TRAINING:
                    receipt = w['receipt']
                    vouched = receipt is not None and receipt <= w['start'] + w['seconds'] + RECEIPT_SLACK
                    cls, two, top = plan.STRENGTH_CLASS if vouched else plan.UNSURE_CLASS, -1, -1
                else:
                    cls, two, top = plan.CARDIO_CLASS, -1, -1
                    if len(minutes) * 60 * 100 // w['seconds'] >= COVER_PCT:
                        bounds = zones[w['sport']]
                        two = sum(1 for m in minutes if bounds[1] < self.bpm(m) <= bounds[2])
                        top = sum(1 for m in minutes if self.bpm(m) > bounds[3])
                day = self.number(self.local(w['start']).date())
                out.setdefault(day, []).append([w['start'], w['seconds'] // 60, cls, two, top])
        return out

    def effort(self, rest, high):
        """{day: [weighted minutes, covered seconds]} for the heart rate some run could still read."""
        out, at, i = {}, self.runs[0] - KEPT_HR, 0
        minute = (at + 59) // 60 * 60
        while minute < self.data['end']:
            while i < len(self.runs) and self.runs[i] < minute:
                i += 1
            if i == len(self.runs):
                break
            if self.runs[i] - KEPT_HR <= minute and not self.blank(minute):
                row = out.setdefault(self.number(self.local(minute).date()), [0.0, 0])
                row[0] += weight(self.bpm(minute), rest, high)
                row[1] += 60
            minute += 60
        return out

    def effort_window_by_window(self, rest, high):
        """The same, but dropping what precedes the first reading of each run's window.

        Not a rule: a model of one suspected defect, used only to say whether it explains a mismatch.
        """
        out, cursor = {}, None
        for now in self.runs:
            start = now - KEPT_HR if cursor is None or cursor < now - KEPT_HR else cursor
            while start < now:
                day = self.local(start).date()
                midnight = int(datetime(day.year, day.month, day.day, tzinfo=self.zone).timestamp()) + 86400
                end = min(midnight, now)
                minutes = [m for m in range((start + 59) // 60 * 60, end, 60) if not self.blank(m)]
                row = out.setdefault(self.number(day), [0.0, 0])
                for n, m in enumerate(minutes):
                    seconds = min((minutes[n + 1] if n + 1 < len(minutes) else end) - m, HOLD)
                    row[0] += weight(self.bpm(m), rest, high) * seconds / 60
                    row[1] += seconds
                if end == now:
                    cursor = min(minutes[-1] + HOLD, end) if minutes else start
                    break
                start = end
        return out

    def night(self, day):
        """(sleep minutes, HRV, need, overnight resting heart rate) as the watch should hold them."""
        row = garmin.night(day)
        return row['sleep_s'] // 60, row['hrv'], row['need_min'], garmin.low_heart(day)

    def ready(self, day):
        """When both readings of `day` could first be fetched, or None if never."""
        arrivals = self.world.arrivals.get(day, {})
        if day in self.world.missing or any(k in arrivals and arrivals[k] is None for k in ('sleep', 'hrv')):
            return None
        at = max(arrivals.get(k, garmin.epoch(day, garmin.night(day)['wake_s'], self.zone) + self.world.delay)
                 for k in ('sleep', 'hrv'))
        moved = True
        while moved:
            moved = False
            for a, b in self.data['away']:
                if a <= at < b:
                    at, moved = b, True
            for fault in self.data['faults']:
                if fault['from'] <= at < fault['to']:
                    at, moved = fault['to'], True
        return at


def weight(bpm, rest, high):
    """Weighted minutes one minute at `bpm` earns."""
    x = (bpm - rest) / (high - rest)
    for floor, points in ((0.9, 5), (0.8, 4), (0.7, 3), (0.6, 2), (0.5, 1), (0.3, 0.25)):
        if x >= floor:
            return points
    return 0


def recovery(tonight, nights):
    """The documented Recovery score of `tonight` [hv, rh, sl, nd] against the prior `nights`, or None."""
    def baseline(values, floor):
        mid = statistics.median(values)
        return mid, max(1.4826 * statistics.median(abs(v - mid) for v in values), floor)

    hrvs = [math.log(n[0]) for n in nights if n[0]]
    rests = [n[1] for n in nights if n[1] is not None]
    if len(hrvs) < 14:
        return None
    hrv = baseline(hrvs, 0.03)
    rest = baseline(rests, 1.0) if len(rests) >= 14 else None

    def clamp(x, lo, hi):
        return min(max(x, lo), hi)

    def raw(night):
        hv, rh, sl, nd = night
        if not hv or sl is None or not nd:
            return None
        total = 0.55 * clamp((math.log(hv) - hrv[0]) / hrv[1], -3, 3)
        total += 0.20 * clamp((clamp(sl / nd, 0.5, 1.1) - 1) / 0.1, -3, 3)
        weights = 0.75
        if rest and rh is not None:
            total -= 0.15 * clamp((rh - rest[0]) / rest[1], -3, 3)
            weights += 0.15
        return total / weights

    scored = [r for r in map(raw, nights) if r is not None]
    if len(scored) < 14 or raw(tonight) is None:
        return None
    offset = math.log(65 / 35) - statistics.median(scored)
    return math.floor(100 / (1 + math.exp(-(raw(tonight) + offset))) + 0.5)


def judge(root):
    data = json.loads((root / 'plan.json').read_text())
    trace = parse((root / 'trace.log').read_text(errors='replace').splitlines())
    truth = Truth(data)
    failures = {}

    def fail(category, message):
        failures.setdefault(category, []).append(message)

    for message in trace['fails']:
        fail('run', message)
    if not trace['done'] or trace['profile'] is None:
        fail('run', 'the trace is incomplete')
        return report(root, data, failures, {})
    restarts = sum(e[1] == 'restart' for e in data['events'])
    if trace['resumed'] != restarts:
        fail('run', f"resumed {trace['resumed']} times, expected {restarts}")

    profile = trace['profile']
    first = truth.number(truth.first)
    days = range(first, first + data['days'])
    names = {w['start']: f"{w['name']} {w['day']}" for w in data['workouts']}
    counted = {'days': data['days'], 'workouts': len(data['workouts'])}

    rows = truth.rows(trace['zones'])
    for day in sorted(set(rows) | set(trace['rows'])):
        want = {r[0]: r for r in rows.get(day, [])}
        got = {int(r[0]): r for r in trace['rows'].get(day, [])}
        for start, row in want.items():
            if start not in got:
                fail('workout rows', f'{names[start]}: not credited')
                continue
            for label, index in (('minutes', 1), ('class', 2), ('zone 2 min', 3), ('zone 4-5 min', 4)):
                if row[index] != got[start][index]:
                    fail('workout rows', f'{names[start]}: {label} {got[start][index]:.0f}, expected {row[index]}')
        for start in got.keys() - want.keys():
            fail('workout rows', f'day {truth.day(day)}: a row nobody recorded, at {truth.stamp(start)}')

    weeks = {}
    for ws in range(first, first + data['days'], 7):
        kept = [r for d in range(ws, ws + 7) for r in rows.get(d, [])]
        result = []
        for goal, (_, target) in enumerate(data['goals']):
            if goal == 0:
                done = sum(r[2] == plan.STRENGTH_CLASS for r in kept)
                unread = sum(r[2] == plan.UNSURE_CLASS for r in kept)
            else:
                minutes = [r[goal + 2] for r in kept if r[2] == plan.CARDIO_CLASS]
                done = sum(m for m in minutes if m >= 0)
                unread = sum(m < 0 for m in minutes)
            status = 0 if done >= target else 2 if unread else 1
            result.append([goal, done, target, status])
        weeks[str(truth.day(ws))] = result
        got = trace['weeks'].get(ws)
        if got is None:
            fail('weekly goals', f'week of {truth.day(ws)}: never reported')
        elif got['rows'] != result:
            fail('weekly goals', f"week of {truth.day(ws)}: [goal, done, target, status] {got['rows']}, "
                                 f'expected {result}')
    counted['weeks'] = weeks

    effort = truth.effort(profile['rest'], profile['max'])
    modelled = truth.effort_window_by_window(profile['rest'], profile['max'])
    shortfall = []
    for day in days:
        want = effort.get(day, [0.0, 0])
        got = trace['days'].get(day, {})
        t, c = got.get('t') or 0, got.get('c') or 0
        if want[1]:
            shortfall.append(1 - c / want[1])
        if abs(t - want[0]) > max(1.0, 0.02 * want[0]) or abs(c - want[1]) > max(120, 0.02 * want[1]):
            model = modelled.get(day, [0.0, 0])
            explains = abs(t - model[0]) <= 0.5 and abs(c - model[1]) <= 60
            fail('daily effort', f'{truth.day(day)}: weighted minutes {t:.1f} / covered {c} s, expected '
                                 f'{want[0]:.1f} / {want[1]} s' +
                                 (f' (matches the window-start model {model[0]:.1f} / {model[1]:.0f})'
                                  if explains else ' (unexplained)'))
    counted['mean_coverage_shortfall'] = round(statistics.mean(shortfall), 3) if shortfall else None

    latency = {}
    for day in days:
        when = truth.day(day)
        ready = truth.ready(when)
        got = trace['scores'].get(day)
        if ready is None or ready >= data['end']:
            if got and ready is None:
                fail('score timing', f"{when}: scored {got['rc']} although a reading never arrived")
            continue
        if got is None:
            fail('score timing', f'{when}: never scored, though both readings were readable from {truth.stamp(ready)}')
            continue
        delay = got['at'] - ready
        latency[str(when)] = round(delay / 60)
        hour = truth.local(ready).hour
        # Closed, the app asks every other pass from 04:00 to 12:00 and hourly otherwise.
        bound = (15 if 4 <= hour < 12 else 65) * 60 + (1800 if any(
            f['status'] == 429 and f['from'] <= ready <= f['to'] for f in data['faults']) else 0)
        if delay < 0:
            fail('score timing', f'{when}: scored {-delay // 60} min before both readings existed')
        elif delay > bound:
            fail('score timing', f"{when}: scored {delay // 60} min after the readings were readable "
                                 f"({truth.stamp(ready)} to {truth.stamp(got['at'])})")
        sleep, hrv, need, low = truth.night(when)
        for label, want, slack in (('sl', sleep, 0), ('hv', hrv, 0), ('nd', need, 0), ('rh', low, 1)):
            if got[label] is None or abs(got[label] - want) > slack:
                fail('score inputs', f'{when}: {label}={got[label]}, expected {want}')
        nights = trace['bases'].get(day, [])
        expected = recovery([got['hv'], got['rh'], got['sl'], got['nd']], nights)
        if expected != got['rc']:
            fail('score value', f"{when}: Recovery {got['rc']}, the documented formula gives {expected} "
                                f'over the {len(nights)} nights the watch held')
        # The formula names 60 prior nights; the watch keeps 60 days of summaries, today's included.
        known = sum(1 for back in range(1, 60)
                    if (ready_at := truth.ready(when - timedelta(days=back))) is not None and ready_at <= got['at'])
        held = sum(night[0] is not None for night in nights)
        if held != known:
            fail('baseline nights', f'{when}: scored over {held} of the {known} nights readable by then')
    counted['scored'] = len(latency)
    counted['minutes_from_readable_to_score'] = latency

    for day in days:
        when = truth.day(day)
        ready = truth.ready(when)
        got = trace['days'].get(day, {})
        if ready is not None and ready < data['end'] - 86400 and (got.get('hv') is None or got.get('sl') is None):
            fail('nights imported', f'{when}: delivered {truth.stamp(ready)}, never stored')

    for day in days:
        when = truth.day(day)
        weighed = when not in truth.world.missing and when.toordinal() % 3 != 1
        got = trace['weight'].get(day)
        if weighed and (not got or got[0] != garmin.weight_grams(when)):
            fail('weight', f'{when}: weigh-in {garmin.weight_grams(when)} g, watch holds {got}')
        elif not weighed and got:
            fail('weight', f'{when}: no weigh-in, watch holds {got}')
    return report(root, data, failures, counted)


def report(root, data, failures, counted):
    verdict = {'mutant': data.get('mutant'), 'passed': not failures, 'counted': counted, 'failures': failures}
    (root / 'verdict.json').write_text(json.dumps(verdict, indent=1))
    for category, messages in failures.items():
        print(f'{category}: {len(messages)} failed')
        for message in messages[:6]:
            print(f'  {message}')
    print('PASS' if not failures else 'FAIL', f"scored {counted.get('scored')} of {data['days']} days")
    return 1 if failures else 0


if __name__ == '__main__':
    sys.exit(judge(Path(sys.argv[1]).resolve()))
