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
function stressSeries(read, last, amend, omit) {
    for (var t = last; t >= read.at - read.period(); t -= 180) {
        var i = t / 180;
        if (i % 37 == 0 || t == omit) { continue; }
        var v = i % 43 == 0 ? null : i % 17 < 8 ? 65 + i % 13 : 35 + i % 13;
        read.sample(t, v);
        if (t == amend) { read.sample(t, v == null ? 50 : null); }
    }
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
function stressRefreshReusesDayCoverageAndRebuildsTheRollingPlots(logger as Test.Logger) as Boolean {
    var at = 16 * 3600;
    var previous = stressSeries(new Stress.Read(at, 0, true), at, null, null);
    var next = new Stress.Read(at + 370, 0, true);
    next.reuse(previous);
    Test.assert(next.period() == 370 + Stress.CADENCE_MAX);
    stressSeries(next, at + 360, at, null);
    var fresh = stressSeries(new Stress.Read(at + 370, 0, true), at + 360, at, null);
    assertStressResult(next, fresh);
    Test.assert(previous.at == at && previous.lastAt == at);
    return true;
}

(:test)
function stressRefreshRecomputesTheCadenceBoundaryAtSeven(logger as Test.Logger) as Boolean {
    var at = Stress.DAY_START - 60;
    var previous = stressSeries(new Stress.Read(at, 0, true), at, null, null);
    var next = new Stress.Read(at + 400, 0, true);
    next.reuse(previous);
    stressSeries(next, at + 360, null, null);
    var fresh = stressSeries(new Stress.Read(at + 400, 0, true), at + 360, null, null);
    assertStressResult(next, fresh);
    Test.assert(previous.covered == 0 && next.covered > 0);
    return true;
}

(:test)
function stressRefreshRejectsADifferentDayOffsetOrBackwardsClock(logger as Test.Logger) as Boolean {
    var midnight = Clock.DAY;
    var previous = stressSeries(new Stress.Read(midnight - 180, 0, true), midnight - 180, null, null);
    var readings = [new Stress.Read(midnight + 180, 0, true), new Stress.Read(midnight - 120, -3600, true),
        new Stress.Read(midnight - 240, 0, true)];
    for (var i = 0; i < readings.size(); i++) {
        var r = readings[i];
        var fullPeriod = r.period();
        Test.assert(!previous.valid(r.at, r.tz));
        r.reuse(previous);
        Test.assert(r.period() == fullPeriod);
    }
    return true;
}

(:test)
function stressRefreshRestartsWhenTheOverlapDisappearsOrIsNotOrdered(logger as Test.Logger) as Boolean {
    var at = 16 * 3600;
    var previous = new Stress.Read(at, 0, true);
    previous.sample(at, 66);
    previous.sample(at - 180, 71);
    finishStress(previous);
    var next = new Stress.Read(at + 360, 0, true);
    next.reuse(previous);
    next.sample(at + 360, 39);
    next.sample(at + 180, 40);
    next.endInput();
    Test.assert(next.step() == :restart);
    next = new Stress.Read(at + 360, 0, true);
    next.reuse(previous);
    next.sample(at, 66);
    next.sample(at + 360, 39);
    next.endInput();
    Test.assert(next.step() == :restart);
    return true;
}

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
