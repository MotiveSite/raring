import Toybox.Lang;
import Toybox.Test;
import Toybox.Time;

(:debug)
function finishStress(r) {
    r.endInput();
    var done = r.step();
    while (done == false) { done = r.step(); }
    Test.assert(done == true);
    return r;
}

(:debug)
function stressHour(now, values, reverse) {
    var read = new Stress.Read(now, 0, false);
    for (var n = 0; n < values.size(); n++) {
        var i = reverse ? values.size() - 1 - n : n;
        read.sample(now - 180 * (values.size() - 1 - i), values[i]);
    }
    return finishStress(read);
}

(:test)
function stressUsesTheSameCurrentBandWithDifferentHistory(logger as Test.Logger) as Boolean {
    var now = 12 * 3600;
    var rising = stressHour(now, [15, null, 31, 34, 36, 39, 41, 45, 49, 53, 55, 58], true);
    var easing = stressHour(now, [86, null, 84, 83, 81, 78, 76, 73, 67, 62, 59, 58], false);
    var steady = stressHour(now, [56, 57, 57, 56, 58, 57, 57, 58, 57, 55, 57, 58], true);
    Test.assert(rising.lastValue == 58 && easing.lastValue == 58 && Stress.band(58).equals("Medium"));
    Test.assert(rising.direction == :rising && easing.direction == :easing && steady.direction == :steady);
    Test.assert(rising.hour.low[rising.hour.x(now - 10 * 180)] == null);
    return true;
}

(:test)
function stressRejectsAStaleSparseOrInterruptedDirection(logger as Test.Logger) as Boolean {
    var now = 12 * 3600;
    var values = [19, 22, 27, 29, 32, 34, 38, 45, 54, 58];
    var r = new Stress.Read(now, 0, false);
    for (var i = 0; i < values.size(); i++) { r.sample(now - 360 - (values.size() - 1 - i) * 180, values[i]); }
    Test.assert(finishStress(r).direction == null);
    r = stressHour(now, [40, 41, null, null, 50, null, null, 53, 55, 58], false);
    Test.assert(r.direction == null && r.lastValue == 58);
    r = new Stress.Read(now, 0, false);
    r.sample(now - 60, 48);
    r.sample(now, 58);
    finishStress(r);
    Test.assert(r.direction == null && r.hour.low[r.hour.x(now - 30)] == null);
    Test.assert(r.hour.connected[r.hour.x(now)] == null);
    return true;
}

(:test)
function stressDurationCountsOnlyDistinctAdjacentCoveredIntervals(logger as Test.Logger) as Boolean {
    var start = 7 * 3600;
    var now = start + 2000;
    var r = new Stress.Read(now, 0, true);
    r.sample(start - 60, 60);
    r.sample(start + 120, 61);
    r.sample(start + 120, 61);
    r.sample(start + 300, 75);
    r.sample(start + 480, 15);
    r.sample(start + 660, 0);
    r.sample(start + 840, -1);
    r.sample(start + 1020, 52);
    r.sample(start + 1020, 53);
    r.sample(start + 1200, 58);
    r.sample(start + 1740, 60);
    r.sample(now + 1, 80);
    finishStress(r);
    Test.assert(r.elevated == 300 && r.covered == 480 && r.lastAt == start + 1740);
    Test.assert(r.hour.samples == 7);
    Test.assert(Stress.value(0) == 0 && Stress.value(101) == null && Stress.value(-1) == null);
    var reordered = new Stress.Read(now, 0, true);
    reordered.sample(start + 360, 60);
    reordered.sample(start + 180, 61);
    reordered.sample(start + 540, 54);
    finishStress(reordered);
    Test.assert(reordered.covered == 0 && reordered.hour.samples == 3 && reordered.lastValue == 54);
    return true;
}

(:test)
function stressHourCanCrossMidnightButDayAndWorkoutWindowsDoNot(logger as Test.Logger) as Boolean {
    var midnight = 4 * Clock.DAY;
    var now = midnight + 180;
    var r = new Stress.Read(now, 0, true);
    r.sample(midnight - 180, 76);
    r.sample(midnight, 68);
    r.sample(midnight + 180, 60);
    finishStress(r);
    Test.assert(r.day == 4 && r.dayFrom == midnight + Stress.DAY_START);
    Test.assert(r.hour.samples == 3 && r.movement.samples == 2);
    Test.assert(r.hour.low[r.hour.x(midnight - 180)] == 76);
    Test.assert(r.movement.low[0] == 68 && r.movement.low[Stress.PLOT_WIDTH] == 60);
    Test.assert(r.movement.low[Stress.PLOT_WIDTH / 2] == 64 && r.movement.connected[Stress.PLOT_WIDTH / 2] == true);
    Test.assert(r.elevated == 0 && r.covered == 0);
    return true;
}

(:test)
function stressFollowsTodayAndKeepsWorkoutAndAimSeparate(logger as Test.Logger) as Boolean {
    var now = 12 * 3600;
    var c = {:now => now, :d => 0, :tz => 0,
        :dd => {"as" => [[now - 300, 4], [now - 100, 1]], "tg" => [40, 54, false], "t" => 14.0, "c" => 1200}};
    var loop = Pages.loop(c);
    Test.assert(loop[loop.indexOf(:today) + 1] == :stress);
    var rows = Stress.workouts(c, now - 120, now - 10);
    Test.assert(rows.size() == 2 && rows[0][1] == now - 60 && rows[1][1] == now - 40);
    var plan = Plan.todayScores(c);
    Test.assert(plan[:lo] == 40 && plan[:hi] == 54 && plan[:e] == Score.exertion(c[:dd]).toNumber());
    return true;
}

(:debug)
function stressSeries(at, tz) {
    var read = new Stress.Read(at, tz, true);
    for (var t = at; t >= at - read.period(); t -= 180) { read.sample(t, 66); }
    return finishStress(read);
}

(:debug)
function assertStressPlot(a, b) {
    Test.assert(a.from == b.from && a.until == b.until && a.samples == b.samples);
    for (var i = 0; i <= Stress.PLOT_WIDTH; i++) {
        Test.assert(a.low[i] == b.low[i] && a.high[i] == b.high[i] && a.connected[i] == b.connected[i]);
    }
}

(:debug)
function assertStressResult(a, b) {
    Test.assert(a.at == b.at && a.lastAt == b.lastAt && a.lastValue == b.lastValue && a.direction == b.direction);
    Test.assert(a.dayFrom == b.dayFrom && a.covered == b.covered && a.elevated == b.elevated);
    assertStressPlot(a.hour, b.hour);
    assertStressPlot(a.movement, b.movement);
}

(:test)
function stressCoverageStartsAtSeven(logger as Test.Logger) as Boolean {
    Test.assertEqual(0, stressSeries(Stress.DAY_START - 60, 0).covered);
    Test.assertEqual(340, stressSeries(Stress.DAY_START + 340, 0).covered);
    return true;
}

(:test)
function stressResultRejectsADifferentDayOffsetOrBackwardsClock(logger as Test.Logger) as Boolean {
    var midnight = Clock.DAY;
    var previous = stressSeries(midnight - 180, 0);
    Test.assert(previous.valid(midnight - 120, 0));
    Test.assert(!previous.valid(midnight + 180, 0));
    Test.assert(!previous.valid(midnight - 120, -3600));
    Test.assert(!previous.valid(midnight - 240, 0));
    return true;
}

(:debug)
class StressRevisionCursor {
    var when;
    var data;
    var at;
    var from;
    var amended;
    var value;

    function next() {
        if (at < from) { return null; }
        if (at == amended && value == :absent) { at -= 180; }
        if (at < from) { return null; }
        when = new Time.Moment(at);
        data = at == amended ? value : 66;
        at -= 180;
        return self;
    }
}

(:debug)
class StressRevisionSession extends Stress.Session {
    var amended;
    var value;

    function readHistory(period) {
        var cursor = new StressRevisionCursor();
        cursor.at = Nav.now();
        cursor.from = cursor.at - period;
        cursor.amended = amended;
        cursor.value = value;
        return cursor;
    }

    function refresh(at, tz, held) {
        Nav.clock = at;
        start(at, tz, :stressToday);
        for (var i = 0; pending && i < 24; i++) {
            if (held != null) { Test.assert(result == held); }
            step();
        }
        Test.assert(!pending && result.at == at);
        stop();
        return result;
    }
}

(:debug)
function stressRevision(kind) {
    var priorClock = Nav.clock;
    var session = new StressRevisionSession();
    try {
        var at = local(Calendar.civil(2027, 1, 19), 8, 30);
        var tz = Clock.offset(at);
        session.amended = at - (kind == :late ? 180 : kind == :insert ? 3600 : 4320);
        session.value = kind == :late ? null : kind == :insert ? :absent : 66;
        var previous = session.refresh(at, tz, null);
        session.value = kind == :correct ? 26 : 66;
        var next = session.refresh(at + 180, tz, previous);
        var fresh = new Stress.Read(at + 180, tz, true);
        fresh.attach(session.readHistory(fresh.period()), false);
        var state = fresh.step();
        while (state == false) { state = fresh.step(); }
        Test.assertEqual(true, state);
        assertStressResult(next, fresh);
        Test.assert(next.covered != previous.covered + 180);
        return true;
    } finally { session.stop(); Nav.clock = priorClock; }
}

(:test)
function stressRefreshIncludesALateValue(logger as Test.Logger) as Boolean { return stressRevision(:late); }

(:test)
function stressRefreshIncludesAnInsertedRow(logger as Test.Logger) as Boolean { return stressRevision(:insert); }

(:test)
function stressRefreshIncludesAnOlderCorrection(logger as Test.Logger) as Boolean { return stressRevision(:correct); }

(:debug)
class StressCursor {
    var when;
    var data;
    var samples = 0;
    var late;
    private var _at;
    private var _from;

    function initialize(at, period) { _at = at; _from = at - period; }

    function next() {
        if (_at < _from) {
            if (late == null) { return null; }
            when = new Time.Moment(late);
            data = 33;
            late = null;
            return self;
        }
        when = new Time.Moment(_at);
        data = samples % 13 < 7 ? 60 : 41;
        samples++;
        _at -= 180;
        return self;
    }
}

(:test)
function stressFinishesTheHourBeforeReadingTheDay(logger as Test.Logger) as Boolean {
    var at = 23 * 3600;
    var cold = new Stress.Read(at, 0, true);
    var cursor = new StressCursor(at, cold.period());
    cold.attach(cursor, true);
    Test.assert(cold.step() == false && cursor.samples == 23);
    Test.assert(cold.step() == :hour && cursor.samples == 23);
    var early = cold.preview;
    Test.assert(!early.wide && early.hour.samples == 21 && early.lastAt == at && early.lastValue == 60);
    var done = cold.step();
    while (done == false) { done = cold.step(); }
    Test.assert(done == true && cursor.samples > 300 && cold.hour == early.hour && cold.sameHour(early));
    var full = new Stress.Read(at, 0, true);
    full.attach(new StressCursor(at, full.period()), false);
    done = full.step();
    while (done == false) { done = full.step(); }
    Test.assert(done == true);
    assertStressResult(cold, full);
    return true;
}

(:test)
function stressCorrectsTheHourIfHistoryViolatesNewestFirst(logger as Test.Logger) as Boolean {
    var at = 23 * 3600;
    var cold = new Stress.Read(at, 0, true);
    var cursor = new StressCursor(at, cold.period());
    cursor.late = at - 10;
    cold.attach(cursor, true);
    Test.assert(cold.step() == false && cold.step() == :hour);
    var early = cold.preview;
    var done = cold.step();
    while (done == false) { done = cold.step(); }
    Test.assert(done == true && !cold.sameHour(early) && cold.hour.samples == early.hour.samples + 1);
    return true;
}
