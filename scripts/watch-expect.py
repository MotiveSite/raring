"""What the invented world should produce, worked out without the app's code.

The inputs are a trial or scenario plan and the watch profile; the rules are the documented ones restated
here: saved-activity credit, weighted minutes by heart-rate reserve with a sample speaking for at most
120 s, Exertion, and Recovery against the nights before. scripts/watch-scenario-oracle.py and
scripts/watch-trial-judge.py judge the app against these.
"""
import bisect
import importlib
import math
import statistics
from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

garmin = importlib.import_module('watch-trial-garmin')
plan = importlib.import_module('watch-trial-plan')

EPOCH = date(1970, 1, 1).toordinal()
# The watch's heart-rate history reaches back this far, and a sample speaks for no longer than this.
KEPT_HR = 6 * 3600
HOLD = 120
ACTIVITIES_PER_RUN = 2
COVER_PCT = 60
RECEIPT_SLACK = 7200
# The documented baseline: the last 60 nights, excluding the current one.
NIGHTS = 60
CALIBRATING = 14
# App failures already confirmed in review. They are still failures; the label only says which one explains
# the difference.
KNOWN = {'pass': 'each collector pass drops the time before its first reading',
         'late': 'a night that syncs on a later day is never imported',
         '59': '59 prior nights are kept, 60 are documented'}


def weight(bpm, rest, high):
    """Weighted minutes one minute at `bpm` earns."""
    x = (bpm - rest) / (high - rest)
    for floor, points in ((0.9, 5), (0.8, 4), (0.7, 3), (0.6, 2), (0.5, 1), (0.3, 0.25)):
        if x >= floor:
            return points
    return 0


def exertion(weighted, points=0.0):
    return min(100.0, 100.0 * math.log(1.0 + max(weighted, 0.0)) / math.log(1.0 + 1018.0) + points)


def recovery(tonight, nights):
    """The documented Recovery score of `tonight` [hv, rh, sl, nd] against the prior `nights`, or None."""
    def baseline(values, floor):
        mid = statistics.median(values)
        return mid, max(1.4826 * statistics.median(abs(v - mid) for v in values), floor)

    hrvs = [math.log(n[0]) for n in nights if n[0]]
    rests = [n[1] for n in nights if n[1] is not None]
    if len(hrvs) < CALIBRATING:
        return None
    hrv = baseline(hrvs, 0.03)
    rest = baseline(rests, 1.0) if len(rests) >= CALIBRATING else None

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
    if len(scored) < CALIBRATING or raw(tonight) is None:
        return None
    offset = math.log(65 / 35) - statistics.median(scored)
    return math.floor(100 / (1 + math.exp(-(raw(tonight) + offset))) + 0.5)


class Truth:
    """What the invented world held, when the watch could read it, and what that should earn.

    `data` is a plan: zone, workouts, arrivals, faults, and where used missing, away and blanks.
    """

    def __init__(self, data):
        self.data = data
        self.zone = ZoneInfo(data['zone'])
        self.world = garmin.World(data['zone'], data.get('arrivals'), data.get('faults', ()),
                                  missing=data.get('missing', ()))

    def number(self, day):
        return day.toordinal() - EPOCH

    def day(self, number):
        return date.fromordinal(number + EPOCH)

    def local(self, when):
        return datetime.fromtimestamp(when, self.zone)

    def midnight(self, day):
        return int(datetime(day.year, day.month, day.day, tzinfo=self.zone).timestamp())

    def stamp(self, when):
        return f'{self.local(when):%a %m-%d %H:%M}'

    def blank(self, minute):
        return any(a <= minute < b for a, b in self.data.get('blanks', ()))

    def bpm(self, when):
        return plan.bpm(when, self.data['workouts'], self.data['zone'])

    def night(self, day):
        """(sleep minutes, HRV, need, overnight resting heart rate, sleep score) as the watch should hold them."""
        row = garmin.night(day)
        return row['sleep_s'] // 60, row['hrv'], row['need_min'], garmin.low_heart(day), row['score']

    def ready(self, day, kinds=('sleep', 'hrv')):
        """When all `kinds` of `day` could first be fetched, or None if never."""
        arrivals = self.world.arrivals.get(day, {})
        if day in self.world.missing or any(k in arrivals and arrivals[k] is None for k in kinds):
            return None
        at = max(arrivals.get(k) or garmin.epoch(day, garmin.night(day)['wake_s'], self.zone) + self.world.delay
                 for k in kinds)
        moved = True
        while moved:
            moved = False
            for a, b in self.data.get('away', ()):
                if a <= at < b:
                    at, moved = b, True
            for fault in self.data.get('faults', ()):
                if fault['from'] <= at < fault['to']:
                    at, moved = fault['to'], True
        return at

    def due(self, day, kinds=('sleep', 'hrv')):
        """When a closed app should hold `kinds` of `day`: it asks every other pass 04:00-12:00, else hourly."""
        ready = self.ready(day, kinds)
        if ready is None:
            return None
        limited = any(f['status'] == 429 and f['from'] <= ready <= f['to'] for f in self.data.get('faults', ()))
        return ready + (15 if 4 <= self.local(ready).hour < 12 else 65) * 60 + (1800 if limited else 0)

    def late(self, day, kinds=('sleep', 'hrv')):
        """Whether `kinds` became readable only on a later day than the night's: the app's known loss."""
        ready = self.ready(day, kinds)
        return ready is not None and self.local(ready).date() > day

    def expected_night(self, day, by, drop_late=False):
        """[HRV, resting HR, sleep, need] of the night ending on `day` as readable at `by`."""
        sleep, hrv, need, low, _ = self.night(day)

        def has(kind):
            ready = self.ready(day, (kind,))
            return ready is not None and ready <= by and not (drop_late and self.late(day, (kind,)))

        slept = has('sleep')
        return [hrv if has('hrv') else None, low if slept else None, sleep if slept else None,
                need if slept else None]

    def score(self, got, day, by):
        """(the documented Recovery of `day`, [] if `got` is it, else the known failures that give `got`, else None)."""
        sleep, hrv, need, low, _ = self.night(day)

        def over(window, drop_late):
            nights = [self.expected_night(day - timedelta(days=back), by, drop_late)
                      for back in range(window, 0, -1)]
            return recovery([hrv, low, sleep, need], nights)

        documented = over(NIGHTS, False)
        if got == documented:
            return documented, []
        for window, drop_late, labels in ((NIGHTS - 1, False, ['59']), (NIGHTS, True, ['late']),
                                          (NIGHTS - 1, True, ['59', 'late'])):
            if got is not None and over(window, drop_late) == got:
                return documented, labels
        return documented, None

    def samples(self, first, upto):
        """The minutes in [first, upto) that have a reading."""
        return [m for m in range((first + 59) // 60 * 60, upto, 60) if not self.blank(m)]

    def tally(self, first, upto, rest, high, runs=None):
        """{day number: [weighted minutes, covered seconds]} of one uninterrupted pass over [first, upto).

        With `runs`, a minute no run could still read is left out.
        """
        minutes = self.samples(first, upto)
        if runs is not None:
            def readable(m):
                i = bisect.bisect_right(runs, m)
                return i < len(runs) and runs[i] - KEPT_HR <= m
            minutes = [m for m in minutes if readable(m)]
        out = {}
        for n, m in enumerate(minutes):
            day = self.local(m).date()
            end = min(self.midnight(day + timedelta(days=1)), upto)
            seconds = min((minutes[n + 1] if n + 1 < len(minutes) else end) - m, end - m, HOLD)
            row = out.setdefault(self.number(day), [0.0, 0])
            row[0] += weight(self.bpm(m), rest, high) * seconds / 60
            row[1] += seconds
        return out

    def window_tally(self, first, runs, rest, high):
        """The same readings, but each run drops what precedes the first one it reads.

        Not a rule: a model of one known defect of the app, used only to say whether it explains a shortfall.
        `first` is where the first run begins.
        """
        out, cursor = {}, first
        for now in runs:
            start = max(cursor, now - KEPT_HR)
            while start < now:
                day = self.local(start).date()
                end = min(self.midnight(day + timedelta(days=1)), now)
                minutes = self.samples(start, end)
                row = out.setdefault(self.number(day), [0.0, 0])
                for n, m in enumerate(minutes):
                    seconds = min((minutes[n + 1] if n + 1 < len(minutes) else end) - m, HOLD)
                    row[0] += weight(self.bpm(m), rest, high) * seconds / 60
                    row[1] += seconds
                if end == now:
                    cursor = min(minutes[-1] + HOLD, end) if minutes else start
                    break
                start = cursor = end
        return out

    def read_by(self, runs):
        """{start: the pass that reads it}: each pass reads at most two finished workouts not yet read, newest first."""
        read = {}
        for now in runs:
            due = sorted((w for w in self.data['workouts']
                          if w['start'] + w['seconds'] <= now and w['start'] not in read), key=lambda w: -w['start'])
            for w in due[:ACTIVITIES_PER_RUN]:
                read[w['start']] = now
        return read

    def row(self, work, zones, read_at, vouched, rest, high):
        """[start, minutes, class, zone 2 min, zone 4-5 min, coverage %, weighted] for a workout read at `read_at`.

        `zones` is {sport: [floor of zone 1, top of zone 1, ... top of zone 5]}; None leaves both zone values None.
        """
        start, seconds = work['start'], work['seconds']
        upto = start + seconds
        minutes = self.samples(max(start, read_at - KEPT_HR), upto)
        spans = [(m, min((minutes[n + 1] if n + 1 < len(minutes) else upto) - m, HOLD))
                 for n, m in enumerate(minutes)]
        covered = sum(s for _, s in spans) * 100 // seconds
        weighted = sum(weight(self.bpm(m), rest, high) * s / 60 for m, s in spans)
        two = top = -1
        if work['sport'] == plan.TRAINING:
            cls = plan.STRENGTH_CLASS if vouched else plan.UNSURE_CLASS
        else:
            cls = plan.CARDIO_CLASS
            if zones is None:
                two = top = None
            elif covered >= COVER_PCT:
                bounds = zones[work['sport']]
                two = (sum(s for m, s in spans if bounds[1] < self.bpm(m) <= bounds[2]) + 30) // 60
                top = (sum(s for m, s in spans if self.bpm(m) > bounds[3]) + 30) // 60
        return [start, (seconds + 30) // 60, cls, two, top, covered, weighted]


def slack(weighted, share):
    """Rounding room around a tally of weighted minutes: none around a true zero."""
    return min(max(1.5, share * weighted), 0.05 * weighted) + 0.01


def lifting(rows):
    """Exertion points of the strength sessions among `rows`, each (minutes, vouched as strength)."""
    return sum(4.0 * min(minutes / 45.0, 2.0) for minutes, vouched in rows if vouched)
