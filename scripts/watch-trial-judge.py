#!/usr/bin/env python3
"""Judges what a trial's watch held and published against what the invented world should have produced.

    scripts/watch-trial-judge.py TRIAL_ROOT OUT

Copies the trial's evidence into OUT/evidence (nothing under TRIAL_ROOT is written, and no process is
signalled), judges every checkpoint in the copy, and writes OUT/verdict.json. Safe while the trial runs.
Exit 2: the tool failed, or evidence the schedule calls for is missing, partial or unreadable, whatever
else was found. Else 1: an app check failed (known failures included). Else 0: every check passed.

Each check ends `passed`, `failed` or `not checked`. A failure names the known app failure that explains
every one of its problems, or is unexplained. `stored file` evidence is what the simulator wrote to disk,
which is not always what the app reads back; `published` values are the app's own output.
"""
import gzip
import hashlib
import importlib
import json
import re
import shutil
import sys
import time
import traceback
from datetime import date, datetime, timedelta
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
expect = importlib.import_module('watch-expect')
garmin, plan = expect.garmin, expect.plan

# A background pass is due every five minutes; three missed is a stall.
STALE = 960
# A finished workout must be credited after two passes. Checkpoints after a workout come later than this.
GRACE = 600
GOALS = [[1, 2], [1, 150], [1, 20]]
# Local times of day every trial takes a checkpoint.
CHECKPOINTS = ('00:10', '05:00', '08:15', '09:15', '12:00', '16:00', '19:00', '22:00')
# Seconds after a workout ends that its own checkpoint comes, and after the start that the first one does.
AFTER_WORKOUT = 720
SETTLED = 1500
# The supervisor records a checkpoint this late as missed; a running trial may still be writing a newer one.
MISSED = 600
IN_PROGRESS = 300
# Room for the minute the first pass and the newest pass can each differ from the recorded times.
COVER_SLACK = 180
# A trial that never judged one of these has not shown anything.
REQUIRED = ('freshness', 'day coverage', 'Effort', 'workout rows', 'night scored', 'earlier nights')


class Result:
    def __init__(self, name, evidence):
        self.name, self.evidence = name, evidence
        self.problems, self.skipped, self.missing, self.detail = [], [], [], {}
        self.judged = False

    def compare(self, ok, problem, known=None):
        self.judged = True
        if not ok:
            self.problems.append((problem, known))

    def skip(self, reason):
        """A check there is nothing to make yet, or that this trial can't make."""
        self.skipped.append(reason)

    def lack(self, reason):
        """A check the evidence should have allowed: the run is incomplete without it."""
        self.skipped.append(reason)
        self.missing.append(reason)

    def row(self):
        status = 'failed' if self.problems else 'passed' if self.judged and not self.skipped else 'not checked'
        labels = [known for _, known in self.problems]
        known = sorted({k for names in labels if names for k in names}) if self.problems and all(labels) else []
        return {'name': self.name, 'status': status, 'evidence': self.evidence,
                'problems': [p for p, _ in self.problems], 'not_checked': self.skipped,
                'missing_evidence': self.missing,
                'known': [expect.KNOWN[k] for k in known], **self.detail}


def published_fields(published, index):
    parts = published.get(index, '').split('|')
    return parts if len(parts) > 2 else None


def judge(data, runs, first_pass, values, published, asof):
    """The check results for one snapshot taken at `asof`.

    `data` is the trial plan, `runs` the times of the app's passes as far as they are known, `first_pass` the
    first of them, `values` the app's storage file and `published` its complications.
    """
    truth = expect.Truth(data)
    work = data['workouts']
    today = truth.local(asof).date()
    number = truth.number(today)
    out = []

    def check(name, evidence):
        out.append(Result(name, evidence))
        return out[-1]

    days = {int(k[1:]): v for k, v in values.items() if re.fullmatch(r'd\d+', k) and isinstance(v, dict)}
    record = days.get(number, {})
    zones = values.get('trialZones')
    zones = {plan.RUNNING: zones[0], plan.CYCLING: zones[1]} if zones else None
    rest, high = None, None
    logged = values.get('ls') or {}
    if 'rest' in logged and 'max' in logged:
        rest, high = int(logged['rest']), int(logged['max'])

    fresh = check('freshness', 'published')
    stamps = {}
    for index, label in ((0, 'Recovery'), (1, 'Exertion')):
        parts = published_fields(published, index)
        fresh.compare(parts is not None, f'no {label} publication')
        if parts:
            stamps[index] = int(parts[1])
            fresh.compare(asof - stamps[index] <= STALE, f'{label} publication is {asof - stamps[index]} s old')
            # Two passes after midnight nothing from yesterday may still be showing.
            if asof - truth.midnight(today) > GRACE:
                fresh.compare(truth.local(stamps[index]).date() == today,
                              f'{label} publication is from {truth.local(stamps[index]).date()}')
    cursor = (values.get('cs') or {}).get('at')
    fresh.compare(cursor is not None and asof - cursor <= STALE, f'heart rate is read up to {cursor}, {asof} now')

    agree = check('published values agree', 'published')
    one, two = published_fields(published, 0), published_fields(published, 1)
    if one is None or two is None:
        agree.lack('a publication is missing')
    else:
        shown = one[2]
        band = '—' if shown == '—' else ['red', 'amber', 'green'][(int(shown) >= 34) + (int(shown) >= 67)]
        extra = one[4][2:].split(',')
        agree.compare(one[1] == two[1], f'the two publications are from {one[1]} and {two[1]}')
        agree.compare(one[3] == band, f'Recovery {shown} is published as {one[3]}, expected {band}')
        agree.compare(two[5] == f'R:{shown}', f'Recovery is published as {shown} and as {two[5]}')
        agree.compare(extra[:3] == two[2:5], f'Effort and its aim are published as {extra[:3]} and {two[2:5]}')
        flag = {'true': '1', 'false': '0'}.get(two[11], two[11])
        agree.compare(extra[3] == flag, f'the provisional flag is published as {extra[3]} and {two[11]}')

    stored = check('goals stored', 'stored file')
    stored.compare(values.get('gl') == GOALS, f"goals {values.get('gl')}, expected {GOALS}")
    kept = values.get('rv') or {}
    stored.compare(kept.get('set') == GOALS, f"the week's goals {kept.get('set')}, expected {GOALS}")

    # Workouts.
    due = [w for w in work if w['start'] + w['seconds'] + GRACE <= asof]
    finished = [w for w in work if w['start'] + w['seconds'] <= asof]
    read_by = truth.read_by(runs)
    rows_check = check('workout rows', 'stored file')
    held = {}
    for key, record_day in days.items():
        for row in record_day.get('as') or []:
            rows_check.compare(row[0] not in held, f'two rows for the workout at {truth.stamp(row[0])}')
            held[row[0]] = row
            rows_check.compare(key == truth.number(truth.local(row[0]).date()),
                               f'the workout of {truth.stamp(row[0])} is filed under {truth.day(key)}')
    names = {w['start']: f"{w['name']} {w['day']}" for w in work}
    for start in held.keys() - names.keys():
        rows_check.compare(False, f'a row nobody recorded, at {truth.stamp(start)}')
    if not due:
        rows_check.skip('no workout has been finished long enough')
    elif rest is None:
        rows_check.lack('the app stored no resting and maximum heart rate')
    expected_rows = {}
    for w in due if rest is not None else []:
        start, name = w['start'], names[w['start']]
        want = truth.row(w, zones, read_by.get(start, max(first_pass, start + w['seconds'])), w['vouched'],
                         rest, high)
        expected_rows[start] = want
        got = held.get(start)
        rows_check.compare(got is not None, f'{name}: not credited')
        if got is None:
            continue
        for label, index, slack in (('minutes', 1, 0), ('class', 2, 0), ('zone 2 min', 3, 1),
                                    ('zone 4-5 min', 4, 1), ('coverage %', 5, 2), ('weighted', 6, 0.5)):
            if want[index] is None:
                rows_check.lack(f'{name}: {label}, no zones stored')
                continue
            rows_check.compare(abs(want[index] - got[index]) <= slack,
                               f'{name}: {label} {got[index]:g}, expected {want[index]:g}')
    rows_check.detail['due'] = len(due)

    weekly = check('weekly goals', 'none')
    weekly.skip('the app works the week out when it is shown and stores no result; the rows it uses are judged')

    # Day totals and Effort, against one uninterrupted tally of the invented heart rate.
    coverage = check('day coverage', 'stored file')
    lifting = check('lifting points', 'stored file')
    holds = check('day holds its workouts', 'stored file')
    effort = check('Effort', 'published')
    pass_known = {}

    def lifting_of(day, rows):
        return expect.lifting((w['seconds'] // 60, w['sport'] == plan.TRAINING and w['vouched']) for w in rows
                              if truth.local(w['start']).date() == truth.day(day))

    if rest is None or cursor is None:
        for result in (coverage, effort):
            result.lack('the app has not read any heart rate')
    else:
        begin = first_pass - expect.KEPT_HR
        want = truth.tally(begin, cursor, rest, high)
        model = truth.window_tally(begin, [r for r in runs if r <= cursor] or [cursor], rest, high)
        steps = any(days.get(d, {}).get('s') for d in want)
        for day in sorted(want):
            got = days.get(day, {})
            t, c = got.get('t') or 0, got.get('c') or 0
            (want_t, want_c), (model_t, model_c) = want[day], model.get(day, [0.0, 0])
            explained = abs(c - model_c) <= COVER_SLACK and abs(t - model_t) <= expect.slack(model_t, 0.01)
            pass_known[day] = ['pass'] if explained else None
            coverage.compare(abs(c - want_c) <= COVER_SLACK,
                             f'{truth.day(day)}: covered {c} s, expected {want_c} s', pass_known[day])
            if steps:
                coverage.lack(f'{truth.day(day)}: steps were seen, which the expected weighted minutes leave out')
            else:
                coverage.compare(abs(t - want_t) <= expect.slack(want_t, 0.005),
                                 f'{truth.day(day)}: weighted {t:.1f}, expected {want_t:.1f}', pass_known[day])
            coverage.detail.setdefault('days', {})[str(truth.day(day))] = {
                'weighted': round(t, 1), 'expected_weighted': round(want_t, 1), 'covered_s': c,
                'expected_covered_s': want_c}

        parts = published_fields(published, 1)
        if parts is None:
            effort.lack('no Exertion publication')
        elif steps:
            effort.lack('steps were seen, which the expected Effort leaves out')
        else:
            at = int(parts[1])
            day = truth.number(truth.local(at).date())
            tallied = truth.tally(begin, at, rest, high).get(day, [0.0, 0])[0]
            modelled = truth.window_tally(begin, [r for r in runs if r <= at] or [at], rest, high)
            modelled = modelled.get(day, [0.0, 0])[0]
            low = lifting_of(day, [w for w in work if w['start'] + w['seconds'] + GRACE <= at])
            most = lifting_of(day, [w for w in work if w['start'] + w['seconds'] <= at])

            def between(weighted, share):
                room = expect.slack(weighted, share) if weighted else 0
                return (int(expect.exertion(weighted - room, low)),
                        int(expect.exertion(weighted + room, most)))

            floor, ceiling = between(tallied, 0.005)
            got = None if parts[2] == '—' else int(parts[2])
            a, b = between(modelled, 0.01)
            effort.compare(got is not None and floor <= got <= ceiling,
                           f'{truth.day(day)}: published Effort {parts[2]}, expected '
                           f'{floor}' + (f' to {ceiling}' if ceiling != floor else ''),
                           ['pass'] if got is not None and a <= got <= b else None)
            effort.detail.update(published=got, expected=[floor, ceiling])

    for day, got in sorted(days.items()):
        if day < truth.number(truth.local(first_pass).date()):
            continue
        rows = [w for w in finished if w['start'] in held]
        expected_points = lifting_of(day, [w for w in rows if w['start'] + w['seconds'] + GRACE <= asof])
        most = lifting_of(day, finished)
        points = got.get('lf') or 0
        lifting.compare(expected_points - 0.01 <= points <= most + 0.01,
                        f'{truth.day(day)}: lifting points {points:.2f}, expected {expected_points:.2f}')
        if got.get('aw'):
            holds.compare((got.get('t') or 0) >= got['aw'] - 0.5,
                          f"{truth.day(day)}: the day holds {got.get('t') or 0:.1f} weighted minutes, its "
                          f"workouts alone {got['aw']:.1f}", pass_known.get(day))
    if not holds.judged:
        holds.skip('no day holds a workout yet')

    # Tonight's score.
    night = check('night scored', 'stored file and published')
    parts = published_fields(published, 0)
    shown = parts[2] if parts else None
    sleep, hrv, need, low, score = truth.night(today)
    due_at = truth.due(today)
    if due_at is not None and asof >= due_at:
        for field, want, slack in (('sl', sleep, 0), ('hv', hrv, 0), ('nd', need, 0), ('ss', score, 0),
                                   ('rh', low, 1)):
            got = record.get(field)
            night.compare(got is not None and abs(got - want) <= slack, f'{field}={got}, expected {want}')
        got = record.get('rc')
        documented, labels = truth.score(got, today, asof)
        night.compare(got == documented, f'{today}: Recovery {got}, the documented formula gives {documented}',
                      labels or None)
        night.compare(shown == ('—' if got is None else str(got)), f'Recovery stored {got}, published {shown}')
        night.detail.update(recovery=got, expected=documented)
    elif truth.ready(today, ('hrv',)) is None or truth.ready(today, ('hrv',)) > asof:
        night.name = 'no score before the night arrives'
        night.compare(record.get('rc') is None and shown in (None, '—'),
                      f"Recovery {record.get('rc')}, published {shown}, before HRV arrived")
        slept = truth.due(today, ('sleep',))
        if slept is not None and asof >= slept:
            for field, want, slack in (('sl', sleep, 0), ('nd', need, 0), ('ss', score, 0), ('rh', low, 1)):
                got = record.get(field)
                night.compare(got is not None and abs(got - want) <= slack,
                              f'{field}={got} while HRV is late, expected {want}')
    else:
        night.skip('the night has arrived but the app is not yet due to have read it')

    # The scores of the trial's earlier days, which stay as they were saved.
    scores = check('earlier scores', 'stored file')
    day = truth.local(first_pass).date()
    while day < today:
        due_at = truth.due(day)
        if due_at is not None and due_at <= asof:
            got = days.get(truth.number(day), {}).get('rc')
            documented, labels = truth.score(got, day, due_at)
            if got is None and truth.late(day):
                labels = ['late']
            scores.compare(got == documented, f'{day}: Recovery {got}, the documented formula gives {documented}',
                           labels or None)
        day += timedelta(days=1)
    if not scores.judged:
        scores.skip('no earlier day of this trial is due yet')

    # The nights the score is measured against.
    earlier = check('earlier nights', 'stored file')
    absent = []
    for back in range(1, expect.NIGHTS + 1):
        day = today - timedelta(days=back)
        hv, rh, sl, nd = truth.expected_night(day, (truth.due(day) or 0) if truth.ready(day) else asof)
        if truth.ready(day) is not None and truth.due(day) > asof:
            continue
        got = days.get(truth.number(day), {})
        for field, want, slack in (('hv', hv, 0), ('sl', sl, 0), ('nd', nd, 0), ('rh', rh, 1)):
            if want is None:
                continue
            value = got.get(field)
            if value is None:
                absent.append((day, field))
            else:
                earlier.compare(abs(value - want) <= slack, f'{day}: {field}={value}, expected {want}')
    for day in sorted({d for d, _ in absent}):
        fields = ' '.join(f for d, f in absent if d == day)
        known = ['59'] if day == today - timedelta(days=expect.NIGHTS) else ['late'] if truth.late(day) else None
        earlier.compare(False, f'{day}: {fields} not held', known)

    weight = check('weight', 'stored file')
    history = (values.get('weightHistory') or {}).get('days')
    if not history:
        weight.lack('no weight history stored yet')
    for key, got in (history or {}).items():
        day = truth.day(int(key))
        weighed = day.toordinal() % 3 != 1
        if day >= today:
            continue
        want = garmin.weight_grams(day) if weighed else None
        weight.compare((got[0] if got else None) == want,
                       f'{day}: weight {got[0] if got else None} g, expected {want}')

    return [result.row() for result in out]


def summarise(results, app=(), tool=(), complete=True, gaps=()):
    """(exit code, summary) of every check result of a trial and of what else went wrong.

    `app` and `tool` are incidents outside the checks; `complete` is False for a trial that ended early;
    `gaps` is evidence that is missing or unreadable. A tool failure or a gap outranks any app failure.
    """
    count = {'passed': 0, 'failed': 0, 'not checked': 0}
    failed, known, unexplained = {}, 0, 0
    for row in results:
        count[row['status']] += 1
        if row['status'] == 'failed':
            known += bool(row['known'])
            unexplained += not row['known']
            failed.setdefault(row['name'], set()).update(row['known'] or ['unexplained'])
    judged = {r['name'] for r in results if r['status'] != 'not checked'}
    never = sorted({r['name'] for r in results} - judged)
    missing = [name for name in REQUIRED if name not in judged]
    why = list(gaps) + sorted({f"{r['name']}: {m}" for r in results for m in r.get('missing_evidence', ())})
    why += [f'never judged: {name}' for name in missing]
    if not complete:
        why.append('the trial ended early or never reported')
    if tool:
        code, verdict = 2, 'tool failure'
    elif why:
        code, verdict = 2, 'incomplete'
    elif failed or app:
        code, verdict = 1, 'failed'
    else:
        code, verdict = 0, 'passed'
    return code, {'verdict': verdict, 'checks': count, 'known_app_failures': known,
                  'unexplained_failures': unexplained,
                  'failed_checks': {k: sorted(v) for k, v in failed.items()},
                  'incomplete_because': why, 'never_judged': never,
                  'app_incidents': list(app), 'tool_incidents': list(tool)}


def scheduled(data, start, end):
    """[(epoch, label)] of every checkpoint a trial running from `start` to `end` takes."""
    zone = expect.ZoneInfo(data['zone'])
    first = date.fromisoformat(data['first'])
    due = [(start + SETTLED, 'settled'), (end - 60, 'final')]
    due += [(w['start'] + w['seconds'] + AFTER_WORKOUT, f'after-workout-{i}') for i, w in enumerate(data['workouts'])]
    for offset in range(int((end - start) // 86400) + 3):
        day = first + timedelta(days=offset)
        for clock in CHECKPOINTS:
            hour, minute = map(int, clock.split(':'))
            when = datetime(day.year, day.month, day.day, hour, minute, tzinfo=zone).timestamp()
            due.append((int(when), clock.replace(':', '')))
    return sorted((d for d in due if start < d[0] < end), key=lambda d: d[0])


def checkpoint_gaps(data, state, names, now):
    """What the schedule says should be there by `now` and the complete checkpoint folders `names` lack."""
    start, end = state.get('start'), state.get('end')
    if start is None or end is None:
        return ['the trial never reached its checkpoints']
    zone = expect.ZoneInfo(data['zone'])
    have = [(datetime.strptime(n[:13], '%Y%m%d-%H%M').replace(tzinfo=zone).timestamp(), n[14:]) for n in names]
    status = state.get('status')
    if status == 'running':
        until = min(now - IN_PROGRESS, end)
    else:
        until = end if status == 'completed' else min(state.get('heartbeat', start), end)
    return [f'no checkpoint {label} at {datetime.fromtimestamp(due, zone):%m-%d %H:%M}'
            for due, label in scheduled(data, start, end)
            # Folder names carry the minute, not the second.
            if due <= until and not any(name == label and -60 <= at - due <= MISSED + 60 for at, name in have)]


def complete_folders(root):
    """(complete, partial) checkpoint folders: one is complete once its last file is written."""
    complete, partial = [], []
    if (root / 'checkpoints').exists():
        for folder in sorted((root / 'checkpoints').iterdir()):
            whole = (folder / 'publications.json').exists() and (folder / 'storage.json.gz').exists()
            (complete if whole else partial).append(folder)
    return complete, partial


# ---------------------------------------------------------------- evidence

def event_rows(path):
    """The rows of an events file; a last line still being written is left out."""
    rows = []
    for line in path.read_text(errors='replace').split('\n')[:-1]:
        rows.append(json.loads(line))
    return rows


def passes(events, asof):
    """(pass times known up to `asof`, the first of them) from a trial's events."""
    install = next((e['at'] for e in events if e['kind'] == 'install'), None)
    if install is None:
        return [], None
    runs = {install}
    for row in events:
        if row['kind'] == 'published' and row['at'] <= asof:
            for text in row['values'].values():
                parts = text.split('|')
                if len(parts) > 2 and parts[1].isdigit():
                    runs.add(int(parts[1]))
    return sorted(runs), install


def incidents(events, state):
    """(app, tool): what went wrong outside the checks."""
    def counted(kinds):
        out = []
        for kind, label in kinds:
            if number := sum(e['kind'] == kind for e in events):
                out.append(f'{number} {label}')
        return out

    app = counted((('stall: no background publish', 'stalls of the background publish'),
                   ('error line', 'error lines in the app or simulator logs')))
    tool = counted((('process died', 'dead processes'), ('activity completed event FAILED', 'driven events failed'),
                    ('missed action', 'missed actions'), ('judge failed', 'checkpoints the judge could not read')))
    if state.get('status') == 'failed':
        tool.append(f"the trial failed: {state.get('error')}")
    return app, tool


def load_checkpoint(folder, events, zone):
    """(asof, storage values, publications) of one checkpoint folder."""
    stamp, label = folder.name[:13], folder.name[14:]
    when = datetime.strptime(stamp, '%Y%m%d-%H%M').replace(tzinfo=zone)
    meta = folder / 'asof.json'
    if meta.exists():
        asof = json.loads(meta.read_text())['asof']
    else:
        rows = [e for e in events if e['source'] == 'check' and e.get('checkpoint') == label
                and abs(e['at'] - when.timestamp()) < 120]
        asof = rows[0]['at'] if rows else int(when.timestamp()) + 59
    with gzip.open(folder / 'storage.json.gz', 'rt') as handle:
        values = json.load(handle)
    published = {int(k): v for k, v in json.loads((folder / 'publications.json').read_text()).items()}
    return asof, values, published


def copy_evidence(root, out):
    """Copies what is judged and returns {name: sha256}; the copy is left read-only."""
    target = out / 'evidence'
    target.mkdir(parents=True)
    for name in ('events.jsonl', 'plan.json', 'state.json', 'build.json'):
        if (root / name).exists():
            shutil.copyfile(root / name, target / name)
    for folder in complete_folders(root)[0]:
        shutil.copytree(folder, target / 'checkpoints' / folder.name)
    hashes = {}
    for path in sorted(p for p in target.rglob('*') if p.is_file()):
        hashes[str(path.relative_to(target))] = hashlib.sha256(path.read_bytes()).hexdigest()
        path.chmod(0o400)
    return hashes


def alive(root):
    """The supervisor's pid if that process still belongs to this trial."""
    try:
        pid = int((root / 'host.pid').read_text())
        command = Path(f'/proc/{pid}/cmdline').read_bytes()
    except (OSError, ValueError):
        return None
    return pid if str(root).encode() in command else None


def liveness(root, state):
    """None if the trial is as its state says, else what is wrong with it."""
    if state.get('status') not in ('starting', 'running'):
        return None
    if alive(root) is None:
        return f"the supervisor is gone though the trial last said {state['status']}"
    age = int(time.time()) - state.get('heartbeat', 0)
    if state['status'] == 'running' and age > 300:
        return f'no heartbeat for {age} s'
    return None


def half_written(root, data, state, now):
    """Partial checkpoint folders, but for one a running trial may be writing."""
    zone = expect.ZoneInfo(data['zone'])
    out = []
    for folder in complete_folders(root)[1]:
        at = datetime.strptime(folder.name[:13], '%Y%m%d-%H%M').replace(tzinfo=zone).timestamp()
        if state.get('status') != 'running' or now - at > IN_PROGRESS:
            out.append(f'checkpoint {folder.name} is half written')
    return out


def rescore(root, out):
    state_now = json.loads((root / 'state.json').read_text()) if (root / 'state.json').exists() else {}
    now = time.time()
    dead = liveness(root, state_now)
    hashes = copy_evidence(root, out)
    evidence = out / 'evidence'
    data = json.loads((evidence / 'plan.json').read_text())
    zone = expect.ZoneInfo(data['zone'])
    events = event_rows(evidence / 'events.jsonl')
    checkpoints, results, gaps = {}, [], []
    folders = sorted((evidence / 'checkpoints').glob('*'))
    for folder in folders:
        try:
            asof, values, published = load_checkpoint(folder, events, zone)
            runs, first = passes(events, asof)
            if first is None:
                raise ValueError('the events record no install')
            rows = judge(data, runs, first, values, published, asof)
        except Exception as error:
            # Damaged evidence can fail anywhere in the reading; the rest is still judged.
            gaps.append(f'checkpoint {folder.name} is unreadable: {type(error).__name__}: {error}')
            continue
        checkpoints[folder.name] = rows
        results += rows
    gaps += half_written(root, data, state_now, now)
    gaps += checkpoint_gaps(data, state_now, [f.name for f in folders], now)
    app, tool = incidents(events, state_now)
    if dead:
        tool.append(dead)
    code, summary = summarise(results, app, tool, state_now.get('status') in ('starting', 'running', 'completed'),
                              gaps)
    verdict = {**summary, 'trial_status': state_now.get('status'), 'supervisor_pid': alive(root),
               'judged_checkpoints': list(checkpoints), 'evidence_sha256': hashes, 'checkpoints': checkpoints}
    (out / 'verdict.json').write_text(json.dumps(verdict, indent=1))
    for name, rows in checkpoints.items():
        print(f'-- {name}')
        for row in rows:
            note = '; '.join(row['problems'][:3] or row['not_checked'][:2])
            if len(row['problems']) > 3:
                note += f"; {len(row['problems']) - 3} more"
            label = ' [known]' if row['known'] else ''
            print(f"   {row['status']:11} {row['name']}{label}" + (f': {note}' if note else ''))
    print(json.dumps(summary, indent=1))
    print(f"trial status {state_now.get('status')}, supervisor pid {alive(root)}; {out / 'verdict.json'}")
    return code


def main():
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    root, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    if out.exists() or out.is_relative_to(root):
        print('watch trial judge: OUT must be a new folder outside the trial', file=sys.stderr)
        return 2
    if not (root / 'events.jsonl').exists():
        print(f'watch trial judge: {root} holds no trial', file=sys.stderr)
        return 2
    try:
        return rescore(root, out)
    except Exception as error:
        # Never exit 1, which would read as a finding about the app.
        traceback.print_exc()
        print(f'watch trial judge: unusable evidence: {type(error).__name__}: {error}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
