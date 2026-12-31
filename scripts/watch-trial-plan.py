"""The invented workouts of a simulator trial, the sensor inputs that carry them, and what they should earn.

The simulator can't be given chosen heart rates, and the saved activities it records come back with no
sport, start or length. So the trial build replaces those two readings through the app's own test hooks
with the schedule here; everything else in the build is release code. `credit` works out what each workout
should earn from the schedule and the watch profile's zones alone, never from the app's tally.
"""
import importlib
from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

garmin = importlib.import_module('watch-trial-garmin')

# Connect IQ Activity sport numbers.
RUNNING, CYCLING, TRAINING = 1, 2, 10
# The simulator's running and cycling zones are [128, 153, 179, 204, 230, 255], which the app rightly uses:
# these land in zone 1, zone 2 and zone 4 of them.
EASY, STEADY, LIFT, HARD = 140, 165, 108, 215
CARDIO_CLASS, STRENGTH_CLASS, UNSURE_CLASS = 1, 2, 3

# [days after the first, hour, minute, name, sport, vouched as strength, fire the completion event,
#  [[minutes, bpm], ...]]
SCHEDULE = [
    (0, 13, 0, 'steady run', RUNNING, False, False, [[40, STEADY]]),
    (0, 17, 30, 'strength', TRAINING, True, True, [[45, LIFT]]),
    (1, 10, 0, 'ride intervals', CYCLING, False, True, [[10, EASY]] + [[4, HARD], [3, EASY]] * 4 + [[6, EASY]]),
    (1, 12, 0, 'training with no completion event', TRAINING, False, False, [[30, LIFT]]),
    (1, 17, 0, 'evening run', RUNNING, False, False, [[35, STEADY]]),
    (2, 8, 30, 'morning run', RUNNING, False, True, [[30, STEADY]]),
    (2, 10, 30, 'second strength', TRAINING, True, True, [[40, LIFT]]),
]


def workouts(first, zone, schedule=SCHEDULE):
    """The schedule as absolute times, for a trial whose first local date is `first`."""
    tz, out = ZoneInfo(zone), []
    for offset, hour, minute, name, sport, vouched, drive, parts in schedule:
        day = first + timedelta(days=offset)
        start = int(datetime(day.year, day.month, day.day, hour, minute, tzinfo=tz).timestamp())
        out.append({'name': name, 'day': str(day), 'start': start, 'seconds': 60 * sum(m for m, _ in parts),
                    'sport': sport, 'vouched': vouched, 'drive': drive, 'parts': parts})
    return out


def bpm(when, work, zone):
    """The invented heart rate at an instant: a workout's, else the day's and night's from the server."""
    for row in work:
        at = row['start']
        for minutes, value in row['parts']:
            if at <= when < at + 60 * minutes:
                return value
            at += 60 * minutes
    local = datetime.fromtimestamp(when, ZoneInfo(zone))
    return garmin.heart_rate(local.date(), local.hour * 3600 + local.minute * 60 + local.second)


def credit(row, zones):
    """[minutes, class, zone 2 minutes, zone 4-5 minutes] for one workout; -1 where zones don't apply.

    `zones` is the profile's [running, cycling] zones, each [floor of zone 1, top of zone 1, ... top of zone 5].
    """
    minutes = row['seconds'] // 60
    if row['sport'] == TRAINING:
        return [minutes, STRENGTH_CLASS if row['vouched'] else UNSURE_CLASS, -1, -1]
    zones = zones[row['sport'] - RUNNING]
    two = sum(m for m, value in row['parts'] if zones[1] < value <= zones[2])
    top = sum(m for m, value in row['parts'] if value > zones[3])
    return [minutes, CARDIO_CLASS, two, top]


def check_rows(work, rows_by_start, zones, asof, grace=900):
    """Compares the app's saved-activity rows with `credit` for every workout finished `grace` s ago.

    Returns (problems, totals); a row is [start, minutes, class, zone 2, zone 4-5, ...].
    """
    problems = []
    totals = {'strength': 0, 'zone2': 0, 'zone45': 0, 'workouts': 0}
    for row in work:
        if row['start'] + row['seconds'] + grace > asof:
            continue
        minutes, cls, two, top = credit(row, zones)
        totals['workouts'] += 1
        totals['strength'] += cls == STRENGTH_CLASS
        totals['zone2'] += max(two, 0)
        totals['zone45'] += max(top, 0)
        found = rows_by_start.get(row['start'])
        if found is None:
            problems.append(f"{row['name']} {row['day']}: not credited")
            continue
        for label, want, got, slack in (('minutes', minutes, found[1], 0), ('class', cls, found[2], 0),
                                        ('zone 2', two, found[3], 1), ('zone 4-5', top, found[4], 1)):
            if abs(want - got) > slack:
                problems.append(f"{row['name']} {row['day']}: {label} {got}, expected {want}")
    known = {row['start'] for row in work}
    problems += [f'unknown activity row at {start}' for start in rows_by_start if start not in known]
    return problems, totals


def overlay(work, blanks=()):
    """The Monkey C source that feeds `work` and the invented heart rate to the app.

    `blanks` are [from, to] instants with no heart-rate reading, as when the watch is off the wrist.
    """
    rows = []
    for row in work:
        at, parts = 0, []
        for minutes, value in row['parts']:
            at += 60 * minutes
            parts.append(f'[{at},{value}]')
        rows.append(f"[{row['start']},{row['seconds']},{row['sport']},{str(row['vouched']).lower()},"
                    f"[{','.join(parts)}]]")
    ordinal = date(1970, 1, 1).toordinal()
    return '''// Generated by scripts/watch-trial-plan.py: invented readings for the simulator trial, never a release.
import Toybox.Activity;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.UserProfile;

(:background)
module TrialInputs {
    var work = null;
    var blanks = null;

    function install() {
        work = [''' + ',\n            '.join(rows) + '''];
        blanks = [''' + ', '.join(f'[{a},{b}]' for a, b in blanks) + '''];
        Source.feed = new Lang.Method(TrialInputs, :samples);
        Source.activityFeed = new Lang.Method(TrialInputs, :history);
    }

    function samples(from, now) { return new TrialSamples(from, now); }

    // Saved activities that have finished, newest first.
    function history() {
        var now = Connect.stamp();
        var done = [];
        for (var i = work.size() - 1; i >= 0; i--) {
            var w = work[i];
            if (w[0] + w[1] > now) { continue; }
            done.add(w);
            if (w[3]) { vouch(w); }
        }
        if (Store.get("trialZones") == null) {
            var z = [UserProfile.getHeartRateZones2(Activity.SPORT_RUNNING),
                UserProfile.getHeartRateZones2(Activity.SPORT_CYCLING)];
            Store.put("trialZones", z);
            System.println("TRIAL zones " + z);
        }
        return new TrialHistory(done);
    }

    // The completion event the simulator can't send for a strength session, once.
    function vouch(w) {
        var list = Store.get("cr");
        if (list instanceof Array) {
            for (var i = 0; i < list.size(); i++) {
                if (list[i][1] == Activity.SPORT_TRAINING && list[i][0] >= w[0] && list[i][0] <= w[0] + w[1] + 60) { return; }
            }
        }
        Collect.receipt(Activity.SPORT_TRAINING, Activity.SUB_SPORT_STRENGTH_TRAINING, w[0] + w[1] + 30);
    }

    // The rows of `list` that overlap [from, to], so a sample costs the same however long the schedule is.
    function within(list, from, to, seconds) {
        var out = [];
        for (var i = 0; i < list.size(); i++) {
            var end = seconds ? list[i][0] + list[i][1] : list[i][1];
            if (list[i][0] <= to && end > from) { out.add(list[i]); }
        }
        return out;
    }

    function bpm(t, off, near) {
        for (var i = 0; i < near.size(); i++) {
            var at = t - near[i][0];
            if (at >= 0 && at < near[i][1]) {
                var parts = near[i][4];
                for (var j = 0; j < parts.size(); j++) {
                    if (at < parts[j][0]) { return parts[j][1]; }
                }
            }
        }
        var day = (t + off) / 86400;
        var sec = (t + off) % 86400;
        if (sec >= 10800 && sec < 13200) { return 47 + (day + ''' + str(ordinal) + ''') % 4; }
        if (sec < ''' + str(garmin.WAKE) + ''' || sec >= 82800) { return 56 + sec / 120 % 3; }
        return 68 + sec / 120 % 9;
    }
}

(:background)
class TrialSample {
    var when;
    var data;
    function initialize(t, hr) {
        when = new Time.Moment(t);
        data = hr;
    }
}

// One sample a minute for at most the six hours the simulator's own history holds.
(:background)
class TrialSamples {
    private var _t;
    private var _end;
    private var _off;
    private var _work;
    private var _blanks;
    function initialize(from, now) {
        var first = from < now - 21600 ? now - 21600 : from;
        _t = (first + 59) / 60 * 60;
        _end = now;
        _off = Clock.offset(now);
        _work = TrialInputs.within(TrialInputs.work, _t, now, true);
        _blanks = TrialInputs.within(TrialInputs.blanks, _t, now, false);
    }
    function next() {
        for (var i = 0; i < _blanks.size(); i++) {
            if (_t >= _blanks[i][0] && _t < _blanks[i][1]) { _t = (_blanks[i][1] + 59) / 60 * 60; }
        }
        if (_t > _end) { return null; }
        var s = new TrialSample(_t, TrialInputs.bpm(_t, _off, _work));
        _t += 60;
        return s;
    }
}

(:background)
class TrialActivity {
    var type;
    var startTime;
    var duration;
    function initialize(w) {
        type = w[2];
        startTime = new Time.Moment(w[0]);
        duration = new Time.Duration(w[1]);
    }
}

(:background)
class TrialHistory {
    private var _rows;
    private var _at = 0;
    function initialize(rows) { _rows = rows; }
    function next() {
        if (_at >= _rows.size()) { return null; }
        _at++;
        return new TrialActivity(_rows[_at - 1]);
    }
}
'''
