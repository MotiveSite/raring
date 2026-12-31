#!/usr/bin/env python3
"""The scenario oracle passes a trace that matches the invented world and reports each deliberate error."""
import contextlib
import importlib
import io
import json
import sys
from datetime import timedelta
from pathlib import Path
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.dont_write_bytecode = True
scenario = importlib.import_module('watch-scenario')
oracle = importlib.import_module('watch-scenario-oracle')
garmin, plan = scenario.garmin, scenario.plan

REST, MAX = 40, 185
ZONES = {plan.RUNNING: [128, 153, 179, 204, 230, 255], plan.CYCLING: [128, 153, 179, 204, 230, 255]}


def matching_trace(data):
    truth = oracle.Truth(data)
    first = truth.number(truth.first)
    lines = [f'SCEN profile rest={REST} max={MAX} zones=[93, 111, 130, 148, 167, 185]']
    lines += [f'SCEN sportzones {sport} {zones}' for sport, zones in ZONES.items()]
    lines += ['SCEN resumed 0'] * sum(e[1] == 'restart' for e in data['events'])
    rows = truth.rows(ZONES)
    effort = truth.effort(REST, MAX)
    for day in range(first, first + data['days']):
        when = truth.day(day)
        ready = truth.ready(when)
        sleep, hrv, need, low = truth.night(when)
        nights = [truth.night(when - timedelta(days=back)) for back in range(59, 0, -1)]
        nights = [[n[1], n[3], n[0], n[2]] for n in nights]
        score = oracle.recovery([hrv, low, sleep, need], nights)
        lines.append(f'SCEN score {day} at={ready + 300} rc={score} hv={hrv} rh={low} sl={sleep} nd={need}')
        lines.append(f'SCEN base {day} ' + ''.join(f'{a},{b},{c},{d};' for a, b, c, d in nights))
        t, c = effort.get(day, [0.0, 0])
        lines.append(f'SCEN day {day} t={t:.6f} c={c} lf=null rc={score} hv={hrv} rh={low} sl={sleep} nd={need}')
        lines += [f'SCEN row {day} [{r[0]}, {r[1]}, {r[2]}, {r[3]}, {r[4]}, 100]' for r in rows.get(day, [])]
        if when.toordinal() % 3 != 1:
            lines.append(f'SCEN weight {day} [{garmin.weight_grams(when)}, 214]')
    for ws in range(first, first + data['days'], 7):
        kept = [r for d in range(ws, ws + 7) for r in rows.get(d, [])]
        result = []
        for goal, (_, target) in enumerate(data['goals']):
            values = [int(r[2] == plan.STRENGTH_CLASS) if goal == 0 else r[goal + 2] for r in kept
                      if goal == 0 or r[2] == plan.CARDIO_CLASS]
            unread = sum(r[2] == plan.UNSURE_CLASS for r in kept) if goal == 0 else sum(v < 0 for v in values)
            done = sum(v for v in values if v > 0)
            result.append([goal, done, target, 0 if done >= target else 2 if unread else 1])
        lines.append(f'SCEN week {ws} rows={result} met=0 scored=3 why=null pct=0 atLeast=false')
    return lines + ['SCEN done']


def judged(data, lines):
    with TemporaryDirectory() as folder:
        root = Path(folder)
        (root / 'plan.json').write_text(json.dumps(data))
        (root / 'trace.log').write_text('\n'.join(lines))
        with contextlib.redirect_stdout(io.StringIO()):
            oracle.judge(root)
        return json.loads((root / 'verdict.json').read_text())['failures']


def changed(lines, prefix, edit):
    out = list(lines)
    index = next(i for i, line in enumerate(out) if line.startswith(prefix))
    out[index] = edit(out[index])
    return [line for line in out if line is not None]


def main():
    nights = [[55 + i % 9, 47 + i % 4, 420, 470] for i in range(59)]
    assert oracle.recovery([59, 48, 420, 470], nights) is not None
    assert oracle.recovery([59, 48, 420, 470], nights[:13]) is None
    # A night at every median scores the documented 65.
    assert oracle.recovery([59, 48, 420, 470], [[59, 48, 420, 470]] * 30) == 65
    assert [oracle.weight(b, 40, 140) for b in (69, 70, 90, 100, 110, 120, 130)] == [0, 0.25, 1, 2, 3, 4, 5]

    data = json.loads(json.dumps(scenario.scenario(14)))
    lines = matching_trace(data)
    assert judged(data, lines) == {}, judged(data, lines)
    for category, prefix, edit in (
            ('workout rows', 'SCEN row', lambda line: None),
            ('score value', 'SCEN score', lambda line: line.replace(' rc=', ' rc=1')),
            ('score timing', 'SCEN score', lambda line: None),
            ('daily effort', 'SCEN day', lambda line: line.replace(' c=', ' c=1')),
            ('weekly goals', 'SCEN week', lambda line: line.replace('rows=[[0, ', 'rows=[[0, 9')),
            ('weight', 'SCEN weight', lambda line: None),
            ('run', 'SCEN done', lambda line: None)):
        found = judged(data, changed(lines, prefix, edit))
        assert category in found, (category, found)
    print('watch scenario oracle: ok')


if __name__ == '__main__':
    main()
