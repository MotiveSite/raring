#!/usr/bin/env python3
"""Both simulator judges pass a watch that matches the invented world and fail every deliberate error.

The accelerated oracle and the trial judge are given synthetic evidence built from the expectations, then one
value at a time is made wrong. Each comparison needs a control here: a judge that stops comparing must fail
this test.
"""
import contextlib
import copy
import gzip
import importlib
import io
import json
import subprocess
import sys
from datetime import date, datetime, timedelta
from pathlib import Path
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.dont_write_bytecode = True
scenario = importlib.import_module('watch-scenario')
oracle = importlib.import_module('watch-scenario-oracle')
judge = importlib.import_module('watch-trial-judge')
trial = importlib.import_module('watch-trial')
expect = importlib.import_module('watch-expect')
garmin, plan = expect.garmin, expect.plan

REST, MAX = 40, 185
BOUNDS = [128, 153, 179, 204, 230, 255]
ZONES = {plan.RUNNING: BOUNDS, plan.CYCLING: BOUNDS}


def text(v):
    return 'null' if v is None else str(v)


# ---------------------------------------------------------------- the accelerated oracle

def matching_trace(data):
    truth = oracle.Scenario(data)
    first = truth.number(truth.first)
    lines = [f'SCEN profile rest={REST} max={MAX} zones=[93, 111, 130, 148, 167, 185]']
    lines += [f'SCEN sportzones {sport} {zones}' for sport, zones in ZONES.items()]
    lines += ['SCEN resumed 0'] * sum(e[1] == 'restart' for e in data['events'])
    rows = truth.rows(ZONES, REST, MAX)
    effort = truth.tally(truth.runs[0] - expect.KEPT_HR, data['end'], REST, MAX, truth.runs)
    for day in range(first, first + data['days']):
        when = truth.day(day)
        held = [truth.held(when, kind) for kind in ('sleep', 'hrv')]
        sleep, hrv, need, low, _ = truth.night(when)
        if None not in held and max(held) < data['end']:
            at = max(held) + 300
            score = truth.score(None, when, at)[0]
            nights = [truth.expected_night(when - timedelta(days=back), at) for back in range(expect.NIGHTS, 0, -1)]
            lines.append(f'SCEN score {day} at={at} rc={score} hv={hrv} rh={low} sl={sleep} nd={need}')
            lines.append(f'SCEN base {day} ' + ''.join(','.join(map(text, n)) + ';' for n in nights))
        has_sleep, has_hrv = (truth.held(when, kind) is not None for kind in ('sleep', 'hrv'))
        t, c = effort.get(day, [0.0, 0])
        points = expect.lifting((w['seconds'] // 60, truth.vouched(w)) for w in data['workouts']
                                if truth.local(w['start']).date() == when)
        lines.append(f'SCEN day {day} t={t:.6f} c={c} lf={points:.2f} rc=null hv={text(hrv if has_hrv else None)} '
                     f'rh={text(low if has_sleep else None)} sl={text(sleep if has_sleep else None)} '
                     f'nd={text(need if has_sleep else None)}')
        lines += [f'SCEN row {day} [{r[0]}, {r[1]}, {r[2]}, {r[3]}, {r[4]}, {r[5]}, {r[6]:.6f}, 1]'
                  for r in rows.get(day, [])]
        if when not in truth.world.missing and when.toordinal() % 3 != 1:
            lines.append(f'SCEN weight {day} [{garmin.weight_grams(when)}, 214]')
    for ws in range(first, first + data['days'], 7):
        result = oracle.weekly(data, rows, ws)
        lines.append(f'SCEN week {ws} rows={result} met=0 scored=3 why=null pct=0 atLeast=false')
    return lines + ['SCEN done']


def scenario_verdict(data, lines):
    with TemporaryDirectory() as folder:
        root = Path(folder)
        (root / 'plan.json').write_text(json.dumps(data))
        (root / 'trace.log').write_text('\n'.join(lines))
        with contextlib.redirect_stdout(io.StringIO()):
            code = oracle.judge(root)
        return code, json.loads((root / 'verdict.json').read_text())


def edited(lines, match, edit):
    """`lines` with `edit` applied to the first line `match` accepts; None drops it, a list replaces it."""
    index = next(i for i, line in enumerate(lines) if match(line))
    new = edit(lines[index])
    return lines[:index] + (new if isinstance(new, list) else [] if new is None else [new]) + lines[index + 1:]


def field(name, change):
    """Changes `name=value` in a trace line; `change` takes the number."""
    def edit(line):
        words = line.split(' ')
        index = next(i for i, word in enumerate(words) if word.startswith(name + '='))
        old = words[index].split('=')[1]
        words[index] = f'{name}={change(None if old == "null" else float(old)) if callable(change) else change}'
        return ' '.join(words)
    return edit


def column(index, delta):
    """Adds `delta` to one value of a `[...]` row."""
    def edit(line):
        head, _, tail = line.partition('[')
        values = json.loads('[' + tail)
        values[index] += delta
        return head + json.dumps(values)
    return edit


def number(delta):
    return lambda old: int(old + delta)


def check_scenario():
    data = json.loads(json.dumps(scenario.scenario(35)))
    lines = matching_trace(data)
    code, verdict = scenario_verdict(data, lines)
    assert code == 0 and verdict['passed'], verdict['failures']
    assert set(verdict['checks'].values()) == {'passed'}, verdict['checks']
    truth = oracle.Scenario(data)
    first = truth.number(truth.first)

    def starts(prefix):
        return lambda line: line.startswith(prefix)

    day = starts(f'SCEN day {first + 2} ')
    score = starts(f'SCEN score {first + 2} ')
    row = starts('SCEN row')
    week = starts('SCEN week')
    weight = starts('SCEN weight')
    no_reading = first + 22
    late = first + 16
    controls = [
        ('run', starts('SCEN done'), lambda line: None),
        ('run', starts('SCEN done'), lambda line: [line, 'SCEN FAIL something broke']),
        ('run', starts('SCEN resumed'), lambda line: None),
        ('workout rows', row, lambda line: None),
        ('workout rows', row, lambda line: [line, line]),
        ('workout rows', row, lambda line: [line, line.replace('[', '[1', 1)]),
        *[('workout rows', row, column(index, delta)) for index, delta in
          ((1, 1), (2, 1), (3, 5), (4, 5), (5, -10), (6, 3.0))],
        ('weekly goals', week, lambda line: None),
        *[('weekly goals', week, lambda line, i=i: line.replace('rows=[[0, ' if i == 0 else ', [1, ',
                                                              'rows=[[0, 9' if i == 0 else ', [1, 9', 1))
          for i in (0, 1)],
        ('daily effort', day, field('t', lambda old: old + 9)),
        ('daily effort', day, field('c', number(-600))),
        ('daily effort', starts(f'SCEN day {first + 4} '), field('t', '0.500000')),
        ('lifting points', day, field('lf', lambda old: old + 1)),
        ('score timing', score, lambda line: None),
        ('score timing', score, field('at', number(-3600))),
        ('score timing', score, field('at', number(9000))),
        ('score timing', starts(f'SCEN day {no_reading} '),
         lambda line: [line, f'SCEN score {no_reading} at={data["end"]} rc=50 hv=60 rh=48 sl=420 nd=470']),
        *[('score inputs', score, field(name, number(3))) for name in ('sl', 'hv', 'nd', 'rh')],
        ('score value', score, field('rc', number(7))),
        ('baseline nights', starts(f'SCEN base {first + 2} '),
         lambda line: line.rsplit(';', 3)[0] + ';'),
        *[('nights imported', day, field(name, 'null')) for name in ('hv', 'sl', 'nd', 'rh')],
        ('weight', weight, lambda line: None),
        ('weight', weight, column(0, 1)),
        ('weight', starts(f'SCEN day {no_reading} '), lambda line: [line, f'SCEN weight {no_reading} [1, 214]']),
    ]
    for n, (category, match, edit) in enumerate(controls):
        code, verdict = scenario_verdict(data, edited(lines, match, edit))
        assert code and verdict['checks'][category] == 'failed', (n, category, verdict['checks'])
        assert category in verdict['unexplained_failures'], (n, category, verdict['known_app_failures'])

    # An incomplete trace says so, and nothing it did not compare reads as passed.
    code, verdict = scenario_verdict(data, lines[:-1])
    assert code == 2 and verdict['checks']['weight'] == 'not checked', verdict['checks']
    with TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()), \
            contextlib.redirect_stderr(io.StringIO()):
        root = Path(folder)
        # A comparison never made outranks a failure; a cut-off trace or a missing plan is no finding.
        assert oracle.report(root, data, {'weight': [('wrong', None)]}, {'run', 'weight'}, {}) == 2
        assert oracle.main(root) == 2
        (root / 'plan.json').write_text(json.dumps(data))
        (root / 'trace.log').write_text('\n'.join(lines) + '\nSCEN row 5 [1, x')
        assert oracle.main(root) == 2

    # A night that arrived a day late is held from the next open, not from when Garmin had it.
    when = truth.day(late)
    opened = truth.held(when, 'sleep')
    assert opened == next(t for t in truth.opens if t >= truth.ready(when, ('sleep',))) > truth.ready(when)
    closed = copy.deepcopy(data)
    closed['events'] = [e for e in closed['events'] if e[1] != 'open']
    assert oracle.Scenario(closed).held(when, 'sleep') is None
    away = copy.deepcopy(data)
    away['away'].append([opened, opened + 60])
    assert oracle.Scenario(away).held(when, 'sleep') > opened
    # One that is there before the next day's night is taken along by the closed read of that night.
    early = copy.deepcopy(data)
    early['arrivals'][str(when)] = dict.fromkeys(('sleep', 'hrv'), truth.midnight(when) + 86400 + 3600)
    taken = oracle.Scenario(early)
    assert taken.held(when, 'sleep') == taken.due(when + timedelta(days=1), ('sleep',))
    # The first import reads 60 dates, setup day among them.
    assert truth.held(truth.first - timedelta(days=59), 'sleep') and not truth.held(truth.first - timedelta(days=60), 'sleep')

    # A build that loses the late night, counts it before it could have read it, or counts more nights than it
    # holds, fails.
    def fails(changed, *categories):
        code, verdict = scenario_verdict(data, changed)
        assert code == 1 and all(c in verdict['unexplained_failures'] for c in categories), verdict['failures']
        assert not verdict['known_app_failures'], verdict['known_app_failures']

    lost = edited(lines, starts(f'SCEN score {late} '), lambda line: None)
    for name in ('hv', 'sl', 'nd', 'rh'):
        lost = edited(lost, starts(f'SCEN day {late} '), field(name, 'null'))
    fails(lost, 'score timing', 'nights imported')
    extra = ','.join(map(text, truth.expected_night(when, opened))) + ';'
    fails(edited(lines, starts(f'SCEN base {late + 2} '), lambda line: line + extra), 'baseline nights')
    fails(edited(lines, starts(f'SCEN base {first} '), lambda line: line + '55,48,420,470;'), 'baseline nights')
    # Scored days late, its oldest prior nights have left the watch.
    oldest = when - timedelta(days=60)
    assert truth.expected_night(oldest, truth.midnight(when) + 43200)[0] and not truth.expected_night(oldest, opened)[0]
    fails(edited(lines, starts(f'SCEN base {late} '), lambda line: line + '55,48,420,470;'), 'baseline nights')

    # A fixed defect is no excuse; the collector's known one still fails under its own label.
    when = truth.day(first + 2)
    at = truth.ready(when) + 300
    sleep, hrv, need, low, _ = truth.night(when)
    for day_index in range(first, first + data['days']):
        when = truth.day(day_index)
        ready = truth.ready(when)
        if ready is None:
            continue
        at = ready + 300
        nights = [truth.expected_night(when - timedelta(days=back), at) for back in range(59, 0, -1)]
        sleep, hrv, need, low, _ = truth.night(when)
        short = expect.recovery([hrv, low, sleep, need], nights)
        if short != truth.score(None, when, at)[0]:
            break
    fails(edited(lines, starts(f'SCEN score {day_index} '), field('rc', short)), 'score value')
    # An app that drops what precedes each pass's first reading fails, as no known failure.
    t, c = dropped(truth, truth.runs[0] - expect.KEPT_HR, truth.runs)[first + 2]
    fails(edited(edited(lines, day, field('t', f'{t:.6f}')), day, field('c', c)), 'daily effort')


# ---------------------------------------------------------------- the trial judge

FIRST = date(2027, 3, 8)


def dropped(truth, first, runs):
    """{day number: [weighted minutes, covered seconds]} of a defective app, for the checks to catch: each run
    drops what precedes the first reading it reads. `first` is where the first run begins."""
    out, cursor = {}, first
    for now in runs:
        start = max(cursor, now - expect.KEPT_HR)
        while start < now:
            day = truth.local(start).date()
            end = min(truth.midnight(day + timedelta(days=1)), now)
            minutes = truth.samples(start, end)
            row = out.setdefault(truth.number(day), [0.0, 0])
            for n, m in enumerate(minutes):
                seconds = min((minutes[n + 1] if n + 1 < len(minutes) else end) - m, expect.HOLD)
                row[0] += expect.weight(truth.bpm(m), REST, MAX) * seconds / 60
                row[1] += seconds
            if end == now:
                cursor = min(minutes[-1] + expect.HOLD, end) if minutes else start
                break
            start = cursor = end
    return out


def watch(data, asof, first_pass, drops=False):
    """(runs, storage, publications) of an app that holds exactly what the invented world earns at `asof`."""
    truth = expect.Truth(data)
    runs = list(range(first_pass, asof + 1, 300))
    if runs[-1] != asof:
        runs.append(asof)
    today = truth.local(asof).date()
    values = {'gl': judge.GOALS, 'rv': {'wk': 0, 'set': judge.GOALS}, 'cs': {'at': asof},
              'ls': {'rest': str(REST), 'max': str(MAX)}, 'trialZones': [BOUNDS, BOUNDS]}
    begin = first_pass - expect.KEPT_HR
    tally = (dropped(truth, begin, runs) if drops else truth.tally(begin, asof, REST, MAX))
    days = {n: {'t': t, 'c': c, 'lf': 0.0} for n, (t, c) in tally.items()}
    for back in range(expect.NIGHTS + 1):
        day = today - timedelta(days=back)
        if truth.ready(day) is None or truth.due(day) > asof:
            continue
        hv, rh, sl, nd = truth.expected_night(day, truth.due(day))
        days.setdefault(truth.number(day), {}).update(hv=hv, rh=rh, sl=sl, nd=nd, ss=truth.night(day)[4])
    read = truth.read_by(runs)
    for w in data['workouts']:
        if w['start'] not in read:
            continue
        record = days.setdefault(truth.number(truth.local(w['start']).date()), {})
        row = truth.row(w, ZONES, read[w['start']], w['vouched'], REST, MAX)
        record.setdefault('as', []).append(row)
        record['aw'] = record.get('aw', 0) + row[6]
        record['lf'] = record.get('lf', 0) + expect.lifting([(row[1], w['vouched'])])
    record = days.setdefault(truth.number(today), {})
    if truth.due(today) <= asof:
        record['rc'] = truth.score(None, today, asof)[0]
    elif truth.due(today, ('sleep',)) <= asof:
        sleep, _, need, low, score = truth.night(today)
        record.update(sl=sleep, nd=need, rh=low, ss=score)
    day = truth.local(first_pass).date()
    while day < today:
        if truth.ready(day) is not None and truth.due(day) <= asof:
            days.setdefault(truth.number(day), {})['rc'] = truth.score(None, day, truth.due(day))[0]
        day += timedelta(days=1)
    effort = int(expect.exertion(record.get('t', 0), record.get('lf', 0)))
    shown = '—' if record.get('rc') is None else record['rc']
    values.update({f'd{n}': v for n, v in days.items()})
    values['weightHistory'] = {'days': {
        str(truth.number(d)): [garmin.weight_grams(d), 214] if d.toordinal() % 3 != 1 else []
        for d in (today - timedelta(days=back) for back in range(1, 15))}}
    band = '—' if shown == '—' else ['red', 'amber', 'green'][(shown >= 34) + (shown >= 67)]
    return runs, values, {0: f'1|{asof}|{shown}|{band}|X:{effort},—,—,—|—',
                          1: f'1|{asof}|{effort}|—|—|R:{shown}|—|—|—|—|—|—|—'}


def statuses(data, asof, first_pass, snapshot):
    runs, values, published = snapshot
    return {r['name']: r for r in judge.judge(data, runs, first_pass, values, published, asof)}


def check_trial():
    data = json.loads(json.dumps(trial.trial_plan(FIRST)))
    truth = expect.Truth(data)
    work = data['workouts']
    first_pass = work[0]['start'] - 900
    last = max(w['start'] + w['seconds'] for w in work)
    asof = last + judge.AFTER_WORKOUT
    good = watch(data, asof, first_pass)
    found = statuses(data, asof, first_pass, good)
    assert {n: r['status'] for n, r in found.items()} == {
        **{n: 'passed' for n in found}, 'weekly goals': 'not checked'}, found
    assert found['workout rows']['due'] == len(work)
    code, summary = judge.summarise(list(found.values()))
    assert code == 0 and summary['verdict'] == 'passed' and summary['never_judged'] == ['weekly goals'], summary

    today = truth.local(asof).date()
    key = f'd{truth.number(today)}'
    with_row = next(k for k, v in good[1].items() if k.startswith('d') and v.get('as'))
    with_strength = next(k for k, v in good[1].items() if k.startswith('d') and v.get('lf'))
    past = f'd{truth.number(today - timedelta(days=5))}'

    def wrong(name, change, status='failed', known=None):
        runs, values, published = copy.deepcopy(good)
        change(values, published)
        row = statuses(data, asof, first_pass, (runs, values, published))[name]
        assert row['status'] == status, (name, row)
        assert row['known'] == ([expect.KNOWN[k] for k in known] if known else []), (name, row)

    def put(record, name, delta):
        return lambda v, p: v[record].__setitem__(name, v[record][name] + delta)

    def cell(index, delta):
        def change(v, p):
            v[with_row]['as'][0][index] += delta
        return change

    def publish(index, position, value):
        def change(v, p):
            parts = p[index].split('|')
            parts[position] = str(value) if position != 1 else str(int(parts[1]) + value)
            p[index] = '|'.join(parts)
        return change

    for index in (0, 1):
        wrong('freshness', publish(index, 1, -judge.STALE - 1))
        wrong('freshness', lambda v, p, i=index: p.pop(i))
    wrong('freshness', lambda v, p: v['cs'].__setitem__('at', asof - judge.STALE - 1))
    wrong('goals stored', lambda v, p: v.__setitem__('gl', [[1, 3], [1, 150], [1, 20]]))
    wrong('goals stored', lambda v, p: v.__setitem__('rv', {'set': [[1, 2], [0, 150], [1, 20]]}))
    for index, delta in ((1, 1), (2, 1), (3, 3), (4, 3), (5, -10), (6, 3.0)):
        wrong('workout rows', cell(index, delta))
    wrong('workout rows', lambda v, p: v[with_row]['as'].pop(0))
    wrong('workout rows', lambda v, p: v[with_row]['as'].append(v[with_row]['as'][0]))
    wrong('workout rows', lambda v, p: v[with_row]['as'].append([1, 10, 1, 0, 0, 100, 0.0, 1]))
    wrong('workout rows', lambda v, p: v.pop('trialZones'), status='not checked')
    wrong('workout rows', lambda v, p: v.pop('ls'), status='not checked')
    wrong('day coverage', put(key, 'c', -600))
    wrong('day coverage', put(key, 't', 9.0))
    wrong('lifting points', put(with_strength, 'lf', 1.0))
    wrong('day holds its workouts', lambda v, p: v[with_row].__setitem__('t', v[with_row]['aw'] - 5))
    wrong('Effort', publish(1, 2, int(good[2][1].split('|')[2]) - 3))
    wrong('Effort', publish(1, 2, '—'))
    for name in ('sl', 'hv', 'nd', 'ss', 'rh'):
        wrong('night scored', put(key, name, 3))
    wrong('night scored', put(key, 'rc', 9))
    wrong('night scored', publish(0, 2, 1))

    def both(v, p):
        v[key]['rc'] += 9
        publish(0, 2, v[key]['rc'])(v, p)

    wrong('night scored', both)
    for name in ('hv', 'sl', 'nd', 'rh'):
        wrong('earlier nights', put(past, name, 3))
    wrong('earlier nights', lambda v, p: v[past].pop('hv'))
    oldest = f'd{truth.number(today - timedelta(days=expect.NIGHTS))}'
    wrong('earlier nights', lambda v, p: v.pop(oldest), known=['59'])
    wrong('weight', lambda v, p: next(x for x in v['weightHistory']['days'].values() if x).__setitem__(0, 1))
    wrong('weight', lambda v, p: next(x for x in v['weightHistory']['days'].values() if not x).extend([1, 1]))
    wrong('weight', lambda v, p: v.pop('weightHistory'), status='not checked')

    # A workout is judged at the checkpoint that follows it, so a missing row cannot wait unseen.
    for w in work:
        at = w['start'] + w['seconds'] + judge.AFTER_WORKOUT
        runs, values, published = watch(data, at, first_pass)
        for record in values.values():
            if isinstance(record, dict) and record.get('as'):
                record['as'] = [r for r in record['as'] if r[0] != w['start']]
        row = statuses(data, at, first_pass, (runs, values, published))['workout rows']
        assert row['status'] == 'failed' and f"{w['name']} {w['day']}: not credited" in row['problems'], (w, row)

    # A trial started after workouts ended judges what the first pass could still read of them.
    late_start = work[1]['start'] + work[1]['seconds'] + 3000
    found = statuses(data, late_start + 1500, late_start, watch(data, late_start + 1500, late_start))
    assert found['workout rows']['status'] == 'passed' and found['workout rows']['due'] == 2, found

    # An app that drops what precedes each pass's first reading fails, as no known failure.
    found = statuses(data, asof, first_pass + 17, watch(data, asof, first_pass + 17, drops=True))
    for name in ('day coverage', 'day holds its workouts'):
        assert found[name]['status'] == 'failed' and not found[name]['known'], found[name]

    # Before the night arrives there is no score, but the sleep that has arrived is held.
    morning = truth.world.arrivals[FIRST + timedelta(days=1)]['hrv'] - 1800
    early = watch(data, morning, first_pass)

    def at_morning(change):
        runs, values, published = copy.deepcopy(early)
        change(values, published)
        return statuses(data, morning, first_pass, (runs, values, published))['no score before the night arrives']

    assert at_morning(lambda v, p: None)['status'] == 'passed', at_morning(lambda v, p: None)
    assert at_morning(lambda v, p: p.__setitem__(0, p[0].replace('|—|—|X', '|70|green|X')))['status'] == 'failed'
    second = f'd{truth.number(FIRST + timedelta(days=1))}'
    for name in ('sl', 'nd', 'ss', 'rh'):
        assert at_morning(lambda v, p, n=name: v[second].pop(n))['status'] == 'failed', name

    def unrecorded(v, p):
        row = copy.deepcopy(next(v[k]['as'] for k in v if k.startswith('d') and v[k].get('as'))[-1])
        row[0] += 7
        next(v[k]['as'] for k in v if k.startswith('d') and v[k].get('as')).append(row)

    row = altered(data, asof, first_pass, good, unrecorded)['workout rows']
    assert row['status'] == 'failed' and any('nobody recorded' in p for p in row['problems']), row

    check_publications(data, asof, first_pass, good)
    check_midnight(data, first_pass)
    check_exit_codes(data, asof, first_pass, good)
    check_supervisor(data, asof, first_pass, good)
    check_evidence(data, asof, first_pass, good)


def altered(data, asof, first_pass, good, change):
    runs, values, published = copy.deepcopy(good)
    change(values, published)
    return statuses(data, asof, first_pass, (runs, values, published))


def part(published, index, position, value):
    words = published[index].split('|')
    words[position] = str(value)
    published[index] = '|'.join(words)


def check_publications(data, asof, first_pass, good):
    truth = expect.Truth(data)
    today = truth.local(asof).date()
    effort = good[2][1].split('|')[2]
    for index, position, value in ((1, 1, asof - 1), (0, 3, 'blue'), (1, 5, 'R:1'), (0, 4, 'X:1,—,—,—'),
                                   (0, 4, f'X:{effort},1,—,—'), (0, 4, f'X:{effort},—,1,—'),
                                   (0, 4, f'X:{effort},—,—,1')):
        row = altered(data, asof, first_pass, good,
                      lambda v, p: part(p, index, position, value))['published values agree']
        assert row['status'] == 'failed' and not row['known'], (index, position, value, row)
    row = altered(data, asof, first_pass, good, lambda v, p: p.pop(0))['published values agree']
    assert row['status'] == 'not checked' and row['missing_evidence'], row

    # A publication is stale past 960 s.
    for age, status in ((960, 'passed'), (961, 'failed')):
        def older(v, p):
            for index in (0, 1):
                part(p, index, 1, asof - age)
        row = altered(data, asof, first_pass, good, older)['freshness']
        assert row['status'] == status, (age, row)

    # A workout filed under another day, and an earlier day's score changed or lost.
    record = next(k for k, v in good[1].items() if k.startswith('d') and v.get('as'))
    other = f'd{truth.number(today - timedelta(days=5))}'

    def moved(v, p):
        v[other]['as'] = [v[record]['as'].pop(0)]

    row = altered(data, asof, first_pass, good, moved)['workout rows']
    assert row['status'] == 'failed' and 'filed under' in row['problems'][0], row
    yesterday = f'd{truth.number(today - timedelta(days=1))}'
    for change in (lambda v, p: v[yesterday].__setitem__('rc', v[yesterday]['rc'] + 9),
                   lambda v, p: v[yesterday].pop('rc')):
        row = altered(data, asof, first_pass, good, change)['earlier scores']
        assert row['status'] == 'failed' and not row['known'], row

    # A night that synced on a later day is the known loss, and only that.
    lost = json.loads(json.dumps(data))
    second = FIRST + timedelta(days=1)
    lost['arrivals'][str(second)] = dict.fromkeys(('sleep', 'hrv'), truth.midnight(second) + 34 * 3600)
    snapshot = watch(lost, asof, first_pass)
    snapshot[1][f'd{expect.Truth(lost).number(second)}'].pop('rc', None)
    row = statuses(lost, asof, first_pass, snapshot)['earlier scores']
    assert row['known'] == [expect.KNOWN['late']], row


def check_midnight(data, first_pass):
    """Where the truth is zero, nothing but zero passes, and yesterday's publication is stale."""
    truth = expect.Truth(data)
    midnight = truth.midnight(FIRST + timedelta(days=1))
    asof = midnight + 700
    good = watch(data, asof, first_pass)
    found = statuses(data, asof, first_pass, good)
    assert found['Effort']['status'] == 'passed' and found['Effort']['expected'] == [0, 0], found['Effort']
    for wrong in (1, 13):
        row = altered(data, asof, first_pass, good, lambda v, p: part(p, 1, 2, wrong))['Effort']
        assert row['status'] == 'failed' and not row['known'], (wrong, row)
    second = f'd{truth.number(FIRST + timedelta(days=1))}'
    row = altered(data, asof, first_pass, good, lambda v, p: v[second].__setitem__('t', 0.5))['day coverage']
    assert row['status'] == 'failed' and not row['known'], row

    def yesterdays(v, p):
        for index in (0, 1):
            part(p, index, 1, midnight - 100)

    row = altered(data, asof, first_pass, good, yesterdays)['freshness']
    assert row['status'] == 'failed', row


def check_exit_codes(data, asof, first_pass, good):
    rows = list(statuses(data, asof, first_pass, good).values())
    bad = copy.deepcopy(rows)
    bad[0]['status'] = 'failed'
    for args, code, verdict in (((rows,), 0, 'passed'), ((bad,), 1, 'failed'), ((rows, ['1 stall']), 1, 'failed'),
                                ((rows, [], ['dead']), 2, 'tool failure'), ((bad, [], ['dead']), 2, 'tool failure'),
                                ((rows, [], [], False), 2, 'incomplete'), ((bad, [], [], False), 2, 'incomplete'),
                                ((bad, [], [], True, ['gone']), 2, 'incomplete'), (([],), 2, 'incomplete')):
        got, summary = judge.summarise(*args)
        assert (got, summary['verdict']) == (code, verdict), (args[1:], got, summary)

    # Evidence the judge should have had and lacks outranks a failure too.
    for change in (lambda v, p: v.pop('trialZones'), lambda v, p: v.pop('ls'), lambda v, p: v.pop('cs'),
                   lambda v, p: p.pop(1), lambda v, p: v.pop('weightHistory'),
                   lambda v, p: next(r for k, r in v.items() if k.startswith('d')).__setitem__('s', 500)):
        found = list(altered(data, asof, first_pass, good, change).values())
        code, summary = judge.summarise(found)
        assert code == 2 and summary['incomplete_because'], summary

    app, tool = judge.incidents([{'kind': k} for k in ('stall: no background publish', 'error line', 'process died',
                                                        'missed action', 'judge failed',
                                                        'activity completed event FAILED')], {})
    assert (len(app), len(tool)) == (2, 4), (app, tool)

    # The 48 hours from a midday start take 25 checkpoints.
    start = expect.Truth(data).midnight(FIRST) + 12 * 3600 + 48 * 60
    due = judge.scheduled(data, start, start + 48 * 3600)
    assert len(due) == 25 and (due[0][1], due[-1][1]) == ('settled', 'final'), due
    # A running trial may still be writing its newest one.
    state = {'status': 'running', 'start': start, 'end': start + 48 * 3600}
    assert judge.checkpoint_gaps(data, state, [], due[0][0] + judge.IN_PROGRESS - 1) == []
    assert len(judge.checkpoint_gaps(data, state, [], due[0][0] + judge.IN_PROGRESS)) == 1
    assert len(judge.checkpoint_gaps(data, {**state, 'status': 'completed'}, [], start)) == 25
    assert len(judge.checkpoint_gaps(data, {**state, 'status': 'failed', 'heartbeat': due[2][0]}, [], 0)) == 3
    assert judge.checkpoint_gaps(data, {'status': 'completed'}, [], 0)

    # A start that would run setup into the server fault is refused.
    fault = data['faults'][0]
    for now, refused in ((fault['from'] - trial.SETUP_ROOM - 1, False), (fault['from'] - trial.SETUP_ROOM, True),
                         (fault['to'] - 1, True), (fault['to'], False)):
        try:
            trial.room_for_setup(data, now)
        except trial.Failure:
            assert refused, now
        else:
            assert not refused, now
    # With a workout already finished, the first publish waits for the next background pass.
    assert trial.FIRST_PUBLISH >= 2 * 300


def window(asof):
    """A short trial around `asof` whose schedule holds only a few checkpoints."""
    return {'status': 'completed', 'start': asof - judge.SETTLED, 'end': asof + 100}


def write_events(root, first_pass, last, tail=''):
    events = [{'at': first_pass, 'local': '-', 'source': 'driven', 'kind': 'install'}]
    events += [{'at': at, 'local': '-', 'source': 'native', 'kind': 'published', 'values': {'0': f'1|{at}|50'}}
               for at in range(first_pass + 300, last + 1, 300)]
    (root / 'events.jsonl').write_text(''.join(json.dumps(e) + '\n' for e in events) + tail)


def quietly(function, *args):
    with contextlib.redirect_stdout(io.StringIO()) as printed, contextlib.redirect_stderr(io.StringIO()):
        return function(*args), printed.getvalue()


def check_supervisor(data, asof, first_pass, good):
    """The supervisor's own schedule, checkpoints and verdict, with only the simulator's files and screen replaced."""
    real = trial.store.storage, trial.store.publications, trial.time.time
    with TemporaryDirectory() as folder:
        root = Path(folder)
        (root / 'plan.json').write_text(json.dumps(data))
        write_events(root, first_pass, asof + 100)
        run = trial.Trial.__new__(trial.Trial)
        run.root, run.tmp, run.plan, run.zone = root, root, data, expect.ZoneInfo(data['zone'])
        run.events, run.lock = open(root / 'events.jsonl', 'a', buffering=1), trial.threading.Lock()
        run.results, run.state = [], {**window(asof), 'status': 'running'}
        run.screenshot = lambda path: path.write_bytes(b'')
        due = run.schedule()
        checkpoints = [(when, label) for when, kind, label in due if kind == 'checkpoint']
        assert checkpoints == judge.scheduled(data, run.state['start'], run.state['end']), due
        try:
            for when, label in checkpoints:
                snapshot = watch(data, when, first_pass)
                trial.store.storage = lambda tmp: {**snapshot[1], 'personalKey': 'kept out of the evidence'}
                trial.store.publications = lambda tmp: snapshot[2]
                trial.time.time = lambda: when
                run.checkpoint(label)
            run.state['status'] = 'completed'
            trial.time.time = lambda: run.state['end']
            code, printed = quietly(run.conclude)
            assert code == 0, printed
            saved = sorted((root / 'checkpoints').iterdir())[0]
            assert 'kept out' not in gzip.open(saved / 'storage.json.gz', 'rt').read()
            (saved / 'publications.json').unlink()
            assert quietly(run.conclude)[0] == 2
        finally:
            trial.store.storage, trial.store.publications, trial.time.time = real
            run.events.close()


def check_evidence(data, asof, first_pass, good):
    """Rescoring a whole trial, then one with each part of its evidence missing or damaged."""
    with TemporaryDirectory() as folder:
        root = Path(folder) / 'trial'
        root.mkdir()
        (root / 'plan.json').write_text(json.dumps(data))
        state = window(asof)
        # The last line is still being written.
        write_events(root, first_pass, state['end'], '{"half')
        zone = expect.ZoneInfo(data['zone'])
        for when, label in judge.scheduled(data, state['start'], state['end']):
            snapshot = watch(data, when, first_pass)
            checkpoint = root / f'checkpoints/{datetime.fromtimestamp(when, zone):%Y%m%d-%H%M}-{label}'
            checkpoint.mkdir(parents=True, exist_ok=True)
            (checkpoint / 'asof.json').write_text(json.dumps({'asof': when}))
            with gzip.open(checkpoint / 'storage.json.gz', 'wt') as out:
                json.dump(snapshot[1], out)
            (checkpoint / 'publications.json').write_text(json.dumps(snapshot[2]))
        saved = sorted((root / 'checkpoints').iterdir())
        assert len(saved) > 1, saved

        def set_state(**values):
            (root / 'state.json').write_text(json.dumps(values))

        def files():
            return {str(p.relative_to(root)): p.read_bytes() for p in root.rglob('*') if p.is_file()}

        runs = iter(range(100))

        def rescore():
            out = Path(folder) / f'out{next(runs)}'
            code, _ = quietly(judge.rescore, root, out)
            return code, json.loads((out / 'verdict.json').read_text())

        set_state(**state, exit_code=0)
        before = files()
        code, verdict = rescore()
        assert code == 0 and files() == before, verdict['incomplete_because']
        assert quietly(trial.status, root)[0] == 0

        def damaged(path, content, reason):
            kept = path.read_bytes()
            if content is None:
                path.unlink()
            else:
                path.write_bytes(content)
            code, verdict = rescore()
            path.write_bytes(kept)
            assert code == 2 and any(reason in why for why in verdict['incomplete_because']), (reason, verdict)
            return verdict

        storage = saved[0] / 'storage.json.gz'
        verdict = damaged(storage, storage.read_bytes()[:40], 'unreadable')
        assert len(verdict['judged_checkpoints']) == len(saved) - 1, verdict['judged_checkpoints']
        damaged(saved[0] / 'publications.json', b'{"0": "1|', 'unreadable')
        damaged(storage, gzip.compress(b'{"d1": {"as": [[]]}}'), 'unreadable')
        damaged(storage, None, 'half written')
        damaged(root / 'events.jsonl', b'', 'no install')
        damaged(root / 'state.json', None, 'never reached')
        gone = saved[0].rename(Path(folder) / 'aside')
        code, verdict = rescore()
        assert code == 2 and any('no checkpoint' in why for why in verdict['incomplete_because']), verdict
        code, printed = quietly(trial.status, root)
        assert code == 2 and 'no checkpoint' in printed, printed
        gone.rename(saved[0])
        for broken, content in (('plan.json', None), ('state.json', b'{"status"'), ('events.jsonl', b'{bad\n')):
            path = root / broken
            kept = path.read_bytes()
            path.unlink() if content is None else path.write_bytes(content)
            real = sys.argv
            sys.argv = ['judge', str(root), str(Path(folder) / f'out{next(runs)}')]
            try:
                assert quietly(judge.main)[0] == 2, broken
            finally:
                sys.argv = real
                path.write_bytes(kept)

        # A stopped trial is incomplete whatever it found.
        set_state(**{**state, 'status': 'stopped on request', 'heartbeat': state['end']})
        assert rescore()[0] == 2
        # A supervisor that is gone while the trial still says running is a failed tool, not a running trial.
        (root / 'host.pid').write_text('999999999')
        set_state(**{**state, 'status': 'running', 'heartbeat': 0})
        code, printed = quietly(trial.status, root)
        assert code == 2 and 'supervisor is gone' in printed, printed
        assert rescore()[0] == 2
        set_state(**{**state, 'status': 'failed', 'error': 'x'}, exit_code=2)
        assert quietly(trial.status, root)[0] == 2
        # A trial with nothing judged has not passed.
        (root / 'events.jsonl').write_text('')
        set_state(status='starting')
        waiting = [sys.executable, '-c', 'import sys; sys.stdin.read()', str(root)]
        with subprocess.Popen(waiting, stdin=subprocess.PIPE) as supervisor:
            (root / 'host.pid').write_text(str(supervisor.pid))
            code, printed = quietly(trial.status, root)
            assert code == 2 and 'nothing judged' in printed, printed


def main():
    nights = [[55 + i % 9, 47 + i % 4, 420, 470] for i in range(59)]
    assert expect.recovery([59, 48, 420, 470], nights) is not None
    assert expect.recovery([59, 48, 420, 470], nights[:13]) is None
    # A night at every median scores the documented 65.
    assert expect.recovery([59, 48, 420, 470], [[59, 48, 420, 470]] * 30) == 65
    assert [expect.weight(b, 40, 140) for b in (69, 70, 90, 100, 110, 120, 130)] == [0, 0.25, 1, 2, 3, 4, 5]
    check_scenario()
    check_trial()
    print('watch scenario and trial judges: ok')


if __name__ == '__main__':
    main()
